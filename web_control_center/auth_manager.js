(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  if (root) root.DigiAuthManager = api;
})(typeof globalThis === 'undefined' ? this : globalThis, function () {
  class CognitoSessionError extends Error {}
  class ApiAuthorizationError extends Error {
    constructor(message, status) {
      super(message);
      this.name = 'ApiAuthorizationError';
      this.status = status;
    }
  }

  function createAuthManager(userPool, onStateChange = () => {}) {
    if (!userPool || typeof userPool.getCurrentUser !== 'function') {
      throw new TypeError('A Cognito User Pool is required.');
    }

    let activeUser = null;
    let activeSession = null;
    let refreshPromise = null;
    let identity = null;
    let generation = 0;

    function notify() {
      onStateChange({
        authenticated: Boolean(activeUser && activeSession && identity),
        sub: identity?.sub || null,
        email: identity?.email || null
      });
    }

    function validateSession(session) {
      if (!session || !session.isValid()) {
        throw new CognitoSessionError('Cognito session is invalid or expired.');
      }

      const idToken = session.getIdToken();
      const accessToken = session.getAccessToken();
      const idClaims = idToken?.payload;
      const accessClaims = accessToken?.payload;
      if (
        !idClaims ||
        !accessClaims ||
        idClaims.token_use !== 'id' ||
        accessClaims.token_use !== 'access' ||
        !idClaims.sub ||
        idClaims.sub !== accessClaims.sub ||
        String(idClaims.email_verified).toLowerCase() !== 'true'
      ) {
        throw new CognitoSessionError(
          'Cognito returned an incomplete or unverified session.'
        );
      }

      return {
        sub: idClaims.sub,
        email: idClaims.email || ''
      };
    }

    function acceptSession(user, session, fallbackEmail = '') {
      const claims = validateSession(session);
      generation++;
      refreshPromise = null;
      activeUser = user;
      activeSession = session;
      identity = {
        sub: claims.sub,
        email: claims.email || fallbackEmail
      };
      notify();
      return session;
    }

    function clearSession(user = activeUser) {
      generation++;
      refreshPromise = null;
      activeUser = null;
      activeSession = null;
      identity = null;
      notify();
      if (user && typeof user.signOut === 'function') user.signOut();
    }

    function getSession(user = activeUser || userPool.getCurrentUser()) {
      if (!user) {
        clearSession(null);
        return Promise.reject(
          new CognitoSessionError('Sign in with Cognito before using DIGIID data.')
        );
      }
      if (refreshPromise) return refreshPromise;
      if (user === activeUser && activeSession?.isValid()) {
        return Promise.resolve(activeSession);
      }

      const requestGeneration = generation;
      const operation = new Promise((resolve, reject) => {
        user.getSession((error, session) => {
          if (error) reject(error);
          else resolve(session);
        });
      })
        .then(session => {
          if (generation !== requestGeneration) {
            throw new CognitoSessionError('Cognito session changed during restoration.');
          }
          return acceptSession(user, session, identity?.email || '');
        })
        .catch(error => {
          if (generation === requestGeneration) clearSession(user);
          throw new CognitoSessionError(
            error?.message || 'Cognito session could not be restored.'
          );
        });
      return trackRefresh(operation);
    }

    async function restore() {
      const user = userPool.getCurrentUser();
      if (!user) {
        clearSession(null);
        return null;
      }
      return getSession(user);
    }

    async function refresh() {
      if (refreshPromise) return refreshPromise;
      const session = await getSession();
      if (refreshPromise) return refreshPromise;
      const user = activeUser;
      const refreshToken = session.getRefreshToken();
      if (!user || !refreshToken) {
        clearSession(user);
        throw new CognitoSessionError('Cognito refresh credentials are unavailable.');
      }

      const requestGeneration = generation;
      const operation = new Promise((resolve, reject) => {
        user.refreshSession(refreshToken, (error, refreshedSession) => {
          if (error) reject(error);
          else resolve(refreshedSession);
        });
      })
        .then(refreshedSession => {
          if (generation !== requestGeneration) {
            throw new CognitoSessionError('Cognito session changed during refresh.');
          }
          return acceptSession(user, refreshedSession, identity?.email || '');
        })
        .catch(error => {
          if (generation === requestGeneration) clearSession(user);
          throw new CognitoSessionError(
            error?.message || 'Cognito session refresh failed.'
          );
        });
      return trackRefresh(operation);
    }

    function trackRefresh(operation) {
      const tracked = operation.finally(() => {
        if (refreshPromise === tracked) refreshPromise = null;
      });
      refreshPromise = tracked;
      return tracked;
    }

    async function getAuthorizationToken() {
      const session = await getSession();
      return session.getIdToken().getJwtToken();
    }

    async function apiFetch(url, options = {}, fetchImpl = globalThis.fetch) {
      if (typeof fetchImpl !== 'function') {
        throw new TypeError('A fetch implementation is required.');
      }
      const requestWithToken = token => fetchImpl(url, {
        ...options,
        headers: {
          'Content-Type': 'application/json',
          ...(options.headers || {}),
          Authorization: `Bearer ${token}`
        }
      });

      let response = await requestWithToken(await getAuthorizationToken());
      if (response.status === 401) {
        let renewedSession;
        try {
          renewedSession = await refresh();
        } catch (error) {
          clearSession();
          throw new CognitoSessionError('Your Cognito session expired. Sign in again.');
        }
        response = await requestWithToken(renewedSession.getIdToken().getJwtToken());
        if (response.status === 401) {
          clearSession();
          throw new CognitoSessionError('Your Cognito session was rejected. Sign in again.');
        }
      }
      if (response.status === 403) {
        let message = 'Your authenticated session is not authorized for this operation.';
        try {
          const data = await response.json();
          if (data?.error) message = data.error;
        } catch (_) {}
        throw new ApiAuthorizationError(message, 403);
      }
      return response;
    }

    return {
      apiFetch,
      acceptSession,
      clear: user => clearSession(user || activeUser),
      getAuthorizationToken,
      get identity() {
        return identity ? { ...identity } : null;
      },
      get isAuthenticated() {
        return Boolean(activeUser && activeSession && identity);
      },
      refresh,
      restore
    };
  }

  return { ApiAuthorizationError, CognitoSessionError, createAuthManager };
});
