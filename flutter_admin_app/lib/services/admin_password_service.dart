import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';

/// The phone's secure storage (iOS Keychain / Android
/// EncryptedSharedPreferences) refused a read, write or delete.
///
/// This is NOT "no password set" and NOT "wrong password": the stored
/// hash simply could not be reached. Callers must surface it visibly
/// and refuse the gated action — silently treating it as no password
/// would open the setup sheet and let anyone replace the password,
/// and letting it throw uncaught made Undo/Edit taps look completely
/// dead (2026-12-17: "Undo doesnt do anything").
class AdminPasswordStorageException implements Exception {
  const AdminPasswordStorageException();

  /// Plain-words message for the user, with the working next step.
  static const String userMessage =
      'Could not read the admin password stored on this phone, so '
      'nothing was changed. Close and reopen the app, then try again. '
      'If it still fails, reset the admin password from Settings '
      '(Google owner check).';

  @override
  String toString() => userMessage;
}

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
///
/// Every storage failure throws [AdminPasswordStorageException] so the
/// gate can show it and refuse safely; no method here lets a raw
/// platform exception escape into a tap handler.
class AdminPasswordService {
  static const _hashKey = 'admin_password_hash_v1';
  static const _saltKey = 'admin_password_salt_v1';

  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String value) _write;
  final Future<void> Function(String key) _delete;

  AdminPasswordService({
    FlutterSecureStorage? storage,
    // Injectable storage primitives, for tests: a throwing read/write/
    // delete must be provable without a real Keychain.
    Future<String?> Function(String key)? readValue,
    Future<void> Function(String key, String value)? writeValue,
    Future<void> Function(String key)? deleteValue,
  })  : _read = readValue ??
            ((key) =>
                (storage ?? const FlutterSecureStorage()).read(key: key)),
        _write = writeValue ??
            ((key, value) => (storage ?? const FlutterSecureStorage())
                .write(key: key, value: value)),
        _delete = deleteValue ??
            ((key) =>
                (storage ?? const FlutterSecureStorage()).delete(key: key));

  /// True when an admin password has been set on this install.
  /// Throws [AdminPasswordStorageException] when the stored values
  /// cannot be read — that is never reported as "no password".
  Future<bool> hasPassword() async {
    try {
      final hash = await _read(_hashKey);
      final salt = await _read(_saltKey);
      return hash != null &&
          hash.isNotEmpty &&
          salt != null &&
          salt.isNotEmpty;
    } catch (_) {
      throw const AdminPasswordStorageException();
    }
  }

  /// Sets (or replaces) the admin password. Throws when the password is
  /// shorter than [kMinAdminPasswordLength], and
  /// [AdminPasswordStorageException] when the hash cannot be stored.
  Future<void> setPassword(String password) async {
    if (password.length < kMinAdminPasswordLength) {
      throw Exception(
        'Admin password must be at least $kMinAdminPasswordLength characters.',
      );
    }
    final salt = generateAdminPasswordSalt();
    final hash = hashAdminPassword(password, salt);
    try {
      await _write(_saltKey, salt);
      await _write(_hashKey, hash);
    } catch (_) {
      throw const AdminPasswordStorageException();
    }
  }

  /// True when [password] matches the stored hash. False when no
  /// password is set or the password is wrong. Throws
  /// [AdminPasswordStorageException] when the stored values cannot be
  /// read, so the prompt can say so instead of "wrong password".
  Future<bool> verify(String password) async {
    final String? salt;
    final String? hash;
    try {
      salt = await _read(_saltKey);
      hash = await _read(_hashKey);
    } catch (_) {
      throw const AdminPasswordStorageException();
    }
    if (salt == null || salt.isEmpty || hash == null || hash.isEmpty) {
      return false;
    }
    return verifyAdminPassword(password, salt, hash);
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
  /// Throws [AdminPasswordStorageException] when the delete is refused.
  Future<void> clearPassword() async {
    try {
      await _delete(_hashKey);
      await _delete(_saltKey);
    } catch (_) {
      throw const AdminPasswordStorageException();
    }
  }
}
