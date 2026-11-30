const test = require('node:test');
const assert = require('node:assert/strict');
const {
  ApiAuthorizationError,
  CognitoSessionError,
  createAuthManager
} = require('./auth_manager.js');

function makeSession({
  valid = true,
  sub = 'user-123',
  accessSub = sub,
  emailVerified = 'true',
  suffix = 'one'
} = {}) {
  return {
    isValid: () => valid,
    getIdToken: () => ({
      payload: {
        token_use: 'id',
        sub,
        email: 'person@example.test',
        email_verified: emailVerified
      },
      getJwtToken: () => `id-token-${suffix}`
    }),
    getAccessToken: () => ({
      payload: { token_use: 'access', sub: accessSub },
      getJwtToken: () => `access-token-${suffix}`
    }),
    getRefreshToken: () => ({ getToken: () => `refresh-token-${suffix}` })
  };
}

function makeUser({ session = makeSession(), refreshedSession = makeSession({ suffix: 'two' }), delay = 0 } = {}) {
  return {
    getSessionCalls: 0,
    refreshCalls: 0,
    signOutCalls: 0,
    getSession(callback) {
      this.getSessionCalls++;
      setTimeout(() => {
        if (session.isValid()) callback(null, session);
        else this.refreshSession(session.getRefreshToken(), callback);
      }, delay);
    },
    refreshSession(_token, callback) {
      this.refreshCalls++;
      setTimeout(() => callback(null, refreshedSession), delay);
    },
    signOut() {
      this.signOutCalls++;
    }
  };
}

test('unauthenticated restore does not create a session or authorize a request', async () => {
  const manager = createAuthManager({ getCurrentUser: () => null });

  assert.equal(await manager.restore(), null);
  assert.equal(manager.isAuthenticated, false);
  await assert.rejects(manager.getAuthorizationToken(), CognitoSessionError);
  let fetchCalls = 0;
  await assert.rejects(
    manager.apiFetch('/profile', {}, async () => {
      fetchCalls++;
      return new Response('{}', { status: 200 });
    }),
    CognitoSessionError
  );
  assert.equal(fetchCalls, 0);
});

test('restores a Cognito session and uses its ID token as the API bearer token', async () => {
  const user = makeUser();
  const manager = createAuthManager({ getCurrentUser: () => user });

  await manager.restore();

  assert.equal(manager.isAuthenticated, true);
  assert.equal(manager.identity.sub, 'user-123');
  assert.equal(await manager.getAuthorizationToken(), 'id-token-one');
});

test('a successful Cognito login establishes the supplied user and session', async () => {
  const user = makeUser();
  const manager = createAuthManager({ getCurrentUser: () => null });

  manager.acceptSession(user, makeSession(), 'login@example.test');

  assert.equal(manager.isAuthenticated, true);
  assert.deepEqual(manager.identity, {
    sub: 'user-123',
    email: 'person@example.test'
  });
  assert.equal(await manager.getAuthorizationToken(), 'id-token-one');
});

test('simultaneous initial requests share one session restoration operation', async () => {
  const user = makeUser({ delay: 10 });
  const manager = createAuthManager({ getCurrentUser: () => user });

  const tokens = await Promise.all([
    manager.getAuthorizationToken(),
    manager.getAuthorizationToken(),
    manager.getAuthorizationToken()
  ]);

  assert.deepEqual(tokens, ['id-token-one', 'id-token-one', 'id-token-one']);
  assert.equal(user.getSessionCalls, 1);
});

test('expired stored tokens refresh during page session restoration', async () => {
  const user = makeUser({
    session: makeSession({ valid: false }),
    refreshedSession: makeSession({ suffix: 'renewed' })
  });
  const manager = createAuthManager({ getCurrentUser: () => user });

  await manager.restore();

  assert.equal(manager.isAuthenticated, true);
  assert.equal(await manager.getAuthorizationToken(), 'id-token-renewed');
  assert.equal(user.refreshCalls, 1);
});

test('a 401 refreshes once and retries with the new ID token', async () => {
  const user = makeUser({ delay: 10 });
  const manager = createAuthManager({ getCurrentUser: () => user });
  await manager.restore();
  const sent = [];
  let requestCount = 0;

  const response = await manager.apiFetch('/profile', {}, async (_url, options) => {
    sent.push(options.headers.Authorization);
    requestCount++;
    return new Response('{}', { status: requestCount === 1 ? 401 : 200 });
  });

  assert.equal(response.status, 200);
  assert.deepEqual(sent, ['Bearer id-token-one', 'Bearer id-token-two']);
  assert.equal(user.refreshCalls, 1);
  assert.equal(manager.isAuthenticated, true);
});

test('parallel 401 responses share one token refresh', async () => {
  const user = makeUser({ delay: 10 });
  const manager = createAuthManager({ getCurrentUser: () => user });
  await manager.restore();
  let requestCount = 0;
  const fetchImpl = async () => {
    requestCount++;
    return new Response('{}', { status: requestCount <= 2 ? 401 : 200 });
  };

  const responses = await Promise.all([
    manager.apiFetch('/profile', {}, fetchImpl),
    manager.apiFetch('/documents', {}, fetchImpl)
  ]);

  assert.deepEqual(responses.map(response => response.status), [200, 200]);
  assert.equal(user.refreshCalls, 1);
});

test('logout during an in-flight refresh cannot restore the cleared session', async () => {
  const user = makeUser();
  const manager = createAuthManager({ getCurrentUser: () => user });
  await manager.restore();
  let finishRefresh;
  let signalRefreshStarted;
  const refreshStarted = new Promise(resolve => { signalRefreshStarted = resolve; });
  user.refreshSession = (_token, callback) => {
    finishRefresh = () => callback(null, makeSession({ suffix: 'late' }));
    signalRefreshStarted();
  };
  let requestCount = 0;
  const request = manager.apiFetch('/profile', {}, async () => {
    requestCount++;
    return new Response('{}', { status: requestCount === 1 ? 401 : 200 });
  });

  await refreshStarted;
  manager.clear();
  finishRefresh();

  await assert.rejects(request, CognitoSessionError);
  assert.equal(manager.isAuthenticated, false);
  assert.equal(user.signOutCalls, 1);
  assert.equal(requestCount, 1);
});

test('a failed refresh clears the session and requires login', async () => {
  const user = makeUser();
  user.refreshSession = (_token, callback) => callback(new Error('refresh denied'));
  const manager = createAuthManager({ getCurrentUser: () => user });
  await manager.restore();

  await assert.rejects(
    manager.apiFetch('/profile', {}, async () => new Response('{}', { status: 401 })),
    CognitoSessionError
  );
  assert.equal(manager.isAuthenticated, false);
  assert.equal(user.signOutCalls, 1);
});

test('a 403 reports authorization denial without signing out', async () => {
  const user = makeUser();
  const manager = createAuthManager({ getCurrentUser: () => user });
  await manager.restore();

  await assert.rejects(
    manager.apiFetch('/profile', {}, async () =>
      new Response(JSON.stringify({ error: 'Forbidden for this resource' }), { status: 403 })
    ),
    error => error instanceof ApiAuthorizationError &&
      error.status === 403 &&
      error.message === 'Forbidden for this resource'
  );
  assert.equal(manager.isAuthenticated, true);
  assert.equal(user.signOutCalls, 0);
});

test('a network failure does not invalidate a valid Cognito session', async () => {
  const user = makeUser();
  const manager = createAuthManager({ getCurrentUser: () => user });
  await manager.restore();

  await assert.rejects(
    manager.apiFetch('/profile', {}, async () => {
      throw new Error('network offline');
    }),
    /network offline/
  );
  assert.equal(manager.isAuthenticated, true);
  assert.equal(user.signOutCalls, 0);
});

test('unverified or mismatched token pairs cannot establish a session', async () => {
  for (const session of [
    makeSession({ emailVerified: 'false' }),
    makeSession({ accessSub: 'different-user' })
  ]) {
    const user = makeUser({ session });
    const manager = createAuthManager({ getCurrentUser: () => user });

    await assert.rejects(manager.restore(), CognitoSessionError);
    assert.equal(manager.isAuthenticated, false);
    assert.equal(user.signOutCalls, 1);
  }
});

test('logout clears the stored Cognito session and current identity', async () => {
  const user = makeUser();
  const manager = createAuthManager({ getCurrentUser: () => user });
  await manager.restore();

  manager.clear();

  assert.equal(manager.isAuthenticated, false);
  assert.equal(manager.identity, null);
  assert.equal(user.signOutCalls, 1);
});
