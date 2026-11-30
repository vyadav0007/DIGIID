import 'package:amazon_cognito_identity_dart_2/cognito.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digiid/constants/config.dart';

class _SecureCognitoStorage extends CognitoStorage {
  _SecureCognitoStorage(this._storage);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> getItem(String key) => _storage.read(key: key);

  @override
  Future<void> setItem(String key, dynamic value) async {
    if (value == null) {
      await removeItem(key);
    } else {
      await _storage.write(key: key, value: value.toString());
    }
  }

  @override
  Future<void> removeItem(String key) => _storage.delete(key: key);

  @override
  Future<void> clear() => _storage.deleteAll();
}

class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;

  AuthService._internal()
    : _cognitoStorage = _SecureCognitoStorage(const FlutterSecureStorage()) {
    _userPool = CognitoUserPool(
      DigiConfig.userPoolId,
      DigiConfig.clientId,
      storage: _cognitoStorage,
    );
  }

  final CognitoStorage _cognitoStorage;
  late final CognitoUserPool _userPool;
  CognitoUser? _cognitoUser;
  CognitoUserSession? _session;
  String? _currentUserEmail;
  String? _currentUserId;

  String? get idToken =>
      isAuthenticated ? _session?.getIdToken().getJwtToken() : null;
  String? get accessToken =>
      isAuthenticated ? _session?.getAccessToken().getJwtToken() : null;
  String? get currentUserEmail => _currentUserEmail;
  String? get currentUserId => _currentUserId;
  bool get isAuthenticated =>
      _session?.isValid() == true &&
      _currentUserId != null &&
      _currentUserEmail != null;

  Future<bool> initSession() async {
    try {
      final user = await _userPool.getCurrentUser();
      if (user == null) {
        await _clearState();
        return false;
      }

      final session = await _getSession(user);
      if (session == null || !session.isValid()) {
        await user.signOut();
        await _clearState();
        return false;
      }
      final attributes = await user.getUserAttributes();
      final payload = session.getIdToken().decodePayload();
      String? email;
      bool? verified;
      for (final attribute in attributes ?? <CognitoUserAttribute>[]) {
        if (attribute.name == 'email') email = attribute.value;
        if (attribute.name == 'email_verified') {
          verified = attribute.value?.toLowerCase() == 'true';
        }
      }
      email ??= payload['email']?.toString();
      verified ??=
          payload['email_verified'] == true ||
          payload['email_verified']?.toString().toLowerCase() == 'true';
      final subject = payload['sub']?.toString();
      if (email == null || subject == null || !verified) {
        await user.signOut();
        await _clearState();
        return false;
      }

      _cognitoUser = user;
      _session = session;
      _currentUserEmail = email;
      _currentUserId = subject;
      return true;
    } catch (_) {
      await _clearState();
      return false;
    }
  }

  Future<CognitoUserPoolData> signUp(
    String email,
    String password,
    String name,
  ) {
    return _userPool.signUp(
      email.trim(),
      password,
      userAttributes: [AttributeArg(name: 'name', value: name.trim())],
    );
  }

  Future<bool> confirmSignUp(String email, String code) async {
    final user = CognitoUser(email.trim(), _userPool, storage: _cognitoStorage);
    return user.confirmRegistration(code.trim());
  }

  Future<void> resendConfirmationCode(String email) async {
    final user = CognitoUser(email.trim(), _userPool, storage: _cognitoStorage);
    await user.resendConfirmationCode();
  }

  Future<CognitoUserSession> signIn(String email, String password) async {
    final normalizedEmail = email.trim();
    final user = CognitoUser(
      normalizedEmail,
      _userPool,
      storage: _cognitoStorage,
    );
    final session = await user.authenticateUser(
      AuthenticationDetails(username: normalizedEmail, password: password),
    );
    if (session == null || !session.isValid()) {
      await user.signOut();
      throw StateError('Cognito did not return a valid session.');
    }

    final payload = session.getIdToken().decodePayload();
    final subject = payload['sub']?.toString();
    final verified =
        payload['email_verified'] == true ||
        payload['email_verified']?.toString().toLowerCase() == 'true';
    if (subject == null || !verified) {
      await user.signOut();
      throw StateError('Verify your email address before signing in.');
    }

    _cognitoUser = user;
    _session = session;
    _currentUserEmail = normalizedEmail;
    _currentUserId = subject;
    return session;
  }

  Future<void> requestPasswordReset(String email) async {
    final user = CognitoUser(email.trim(), _userPool, storage: _cognitoStorage);
    await user.forgotPassword();
  }

  Future<void> confirmPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    final user = CognitoUser(email.trim(), _userPool, storage: _cognitoStorage);
    await user.confirmPassword(code.trim(), newPassword);
  }

  Future<bool> ensureValidSession() async {
    if (_cognitoUser == null) return initSession();
    try {
      final session = await _getSession(_cognitoUser!);
      if (session == null || !session.isValid()) {
        await _clearState();
        return false;
      }
      final payload = session.getIdToken().decodePayload();
      final verified =
          payload['email_verified'] == true ||
          payload['email_verified']?.toString().toLowerCase() == 'true';
      if (payload['sub']?.toString() != _currentUserId || !verified) {
        await signOut();
        return false;
      }
      _session = session;
      _currentUserEmail = payload['email']?.toString() ?? _currentUserEmail;
      return true;
    } catch (_) {
      await _clearState();
      return false;
    }
  }

  Future<CognitoUserSession?> _getSession(CognitoUser user) async {
    try {
      return await user.getSession();
    } catch (_) {
      final refreshToken = await _cognitoStorage.getItem(
        '${user.keyPrefix}.refreshToken',
      );
      if (refreshToken == null || refreshToken.isEmpty) rethrow;
      return user.getTokensFromRefreshToken(CognitoRefreshToken(refreshToken));
    }
  }

  Future<void> signOut() async {
    try {
      await _cognitoUser?.signOut();
    } finally {
      await _clearState();
    }
  }

  Future<void> _clearState() async {
    _session = null;
    _cognitoUser = null;
    _currentUserEmail = null;
    _currentUserId = null;
    await _cognitoStorage.clear();
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove('digiid_email');
    await preferences.remove('digiid_sub');
    await preferences.remove('digiid_jwt');
  }
}
