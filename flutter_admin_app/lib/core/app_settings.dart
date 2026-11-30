import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// App-level backup preferences, persisted in secure storage like the
/// other phone settings (printer settings, demo-mode flag). Both
/// auto-backup switches default ON: the user asked for automatic
/// backups, and the switches exist to turn them off, not on.
class AppBackupSettings {
  static const String _afterSaleKey = 'sspos_backup_auto_sale';
  static const String _nightlyKey = 'sspos_backup_auto_nightly';
  static const String _nightlyAttemptKey = 'sspos_backup_nightly_attempt';
  static final _storage = FlutterSecureStorage();

  static Future<bool> autoAfterSale() => _readFlag(_afterSaleKey);

  static Future<bool> autoNightly() => _readFlag(_nightlyKey);

  static Future<void> setAutoAfterSale(bool value) =>
      _writeFlag(_afterSaleKey, value);

  static Future<void> setAutoNightly(bool value) =>
      _writeFlag(_nightlyKey, value);

  /// The calendar day (yyyy-MM-dd) the nightly attempt last ran. The
  /// nightly backup is attempted at most once per day, whether it
  /// succeeded or silently skipped for lack of a Drive grant.
  static Future<String?> lastNightlyAttemptDay() async {
    try {
      return await _storage.read(key: _nightlyAttemptKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> setLastNightlyAttemptDay(String day) async {
    try {
      await _storage.write(key: _nightlyAttemptKey, value: day);
    } catch (_) {
      // Best-effort only.
    }
  }

  static Future<bool> _readFlag(String key) async {
    try {
      final value = await _storage.read(key: key);
      // Unset means ON (the default); only an explicit '0' turns off.
      return value != '0';
    } catch (_) {
      return true;
    }
  }

  static Future<void> _writeFlag(String key, bool value) async {
    try {
      await _storage.write(key: key, value: value ? '1' : '0');
    } catch (_) {
      // Best-effort only; the in-memory toggle in the UI already moved.
    }
  }
}
