import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';

/// Admin-password storage for the vendor 30-minute gate.
///
/// Only a salted SHA-256 hash is stored, in `flutter_secure_storage`
/// (Android: EncryptedSharedPreferences; iOS: Keychain) — never the
/// password itself, never in Firebase, never in logs. The salt is random
/// per install, so the stored hash cannot be compared against a
/// precomputed table.
///
/// There is no password recovery here by design: forgetting it requires
/// the Google owner re-authentication flow in the Settings screen,
/// which clears the hash after proving owner identity.
class AdminPasswordService {
  static const _hashKey = 'admin_password_hash_v1';
  static const _saltKey = 'admin_password_salt_v1';

  final FlutterSecureStorage _storage;

  AdminPasswordService({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  /// True when an admin password has been set on this install.
  Future<bool> hasPassword() async {
    final hash = await _storage.read(key: _hashKey);
    final salt = await _storage.read(key: _saltKey);
    return hash != null &&
        hash.isNotEmpty &&
        salt != null &&
        salt.isNotEmpty;
  }

  /// Sets (or replaces) the admin password. Throws when the password is
  /// shorter than [kMinAdminPasswordLength].
  Future<void> setPassword(String password) async {
    if (password.length < kMinAdminPasswordLength) {
      throw Exception(
        'Admin password must be at least $kMinAdminPasswordLength characters.',
      );
    }
    final salt = generateAdminPasswordSalt();
    final hash = hashAdminPassword(password, salt);
    await _storage.write(key: _saltKey, value: salt);
    await _storage.write(key: _hashKey, value: hash);
  }

  /// True when [password] matches the stored hash. False when no password
  /// is set or the stored values are unreadable — never throws for a
  /// wrong password, so a wrong attempt simply refuses the action.
  Future<bool> verify(String password) async {
    try {
      final salt = await _storage.read(key: _saltKey);
      final hash = await _storage.read(key: _hashKey);
      if (salt == null || salt.isEmpty || hash == null || hash.isEmpty) {
        return false;
      }
      return verifyAdminPassword(password, salt, hash);
    } catch (_) {
      return false;
    }
  }

  /// Changes the password; the current password must verify first.
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (!await verify(currentPassword)) {
      throw Exception('Current admin password is incorrect.');
    }
    await setPassword(newPassword);
  }

  /// Removes the stored hash/salt. Called ONLY after the Google owner
  /// re-authentication flow proves owner identity (forgot-password path).
  Future<void> clearPassword() async {
    await _storage.delete(key: _hashKey);
    await _storage.delete(key: _saltKey);
  }
}
