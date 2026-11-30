import 'package:flutter_test/flutter_test.dart';
import 'package:digiid/services/auth_service.dart';

void main() {
  test('authentication requires a validated Cognito session', () {
    final auth = AuthService();

    expect(auth.isAuthenticated, isFalse);
    expect(auth.idToken, isNull);
    expect(auth.accessToken, isNull);
  });
}
