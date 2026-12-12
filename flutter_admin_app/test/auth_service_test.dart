import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';

/// Auth error messages (v2.7.199 auth audit): the sign-in errors must
/// never tell anyone whether an email has an account here. The old
/// mapping said "No account found with this email address" for an
/// unknown email and "Incorrect password" for a wrong one — that
/// distinction is user enumeration. Both now share one generic
/// message, the same as Firebase's merged `invalid-credential`.
void main() {
  group('AuthService.messageForAuthCode', () {
    test('user-not-found and wrong-password share one generic message', () {
      const generic =
          'Invalid email or password. Please check your credentials.';
      expect(AuthService.messageForAuthCode('user-not-found', null),
          generic);
      expect(AuthService.messageForAuthCode('wrong-password', null),
          generic);
      expect(AuthService.messageForAuthCode('invalid-credential', null),
          generic);
    });

    test('the shared message names neither the email nor the password', () {
      final message =
          AuthService.messageForAuthCode('user-not-found', null);
      expect(message, isNot(contains('No account found')));
      expect(message, isNot(contains('Incorrect password')));
    });

    test('other codes keep their own plain-words messages', () {
      expect(AuthService.messageForAuthCode('invalid-email', null),
          'Invalid email address format.');
      expect(AuthService.messageForAuthCode('user-disabled', null),
          'This account has been disabled.');
      expect(AuthService.messageForAuthCode('too-many-requests', null),
          'Too many failed attempts. Please try again later.');
    });

    test('an unknown code falls back to the provider message', () {
      expect(
        AuthService.messageForAuthCode('mystery-code', 'Provider says X'),
        'Provider says X',
      );
      expect(
        AuthService.messageForAuthCode('mystery-code', null),
        'Authentication failed. Please try again.',
      );
    });
  });
}
