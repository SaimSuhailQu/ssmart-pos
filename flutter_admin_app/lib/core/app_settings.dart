import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// App-level backup preferences, persisted in secure storage like the
/// other phone settings (printer settings, demo-mode flag). Both
/// auto-backup switches default ON: the user asked for automatic
/// backups, and the switches exist to turn them off, not on.
class AppBackupSettings {
  static const String _afterSaleKey = 'sspos_backup_auto_sale';
  static const String _nightlyKey = 'sspos_backup_auto_nightly';
  static const String _nightlyAttemptKey = 'sspos_backup_nightly_attempt';
  static const String _closingTriggerKey =
      'sspos_backup_last_closing_trigger';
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

  /// When a closing-triggered backup was last triggered (ISO-8601),
  /// or null when none has been triggered. The one-hour closing
  /// debounce anchors on the trigger, not on success: a closing save
  /// within an hour of the last trigger skips re-triggering even if
  /// that trigger's run was still retrying. Read through the pure
  /// [parseClosingBackupTriggerTime] helper; a corrupt value reads
  /// as "never triggered".
  static Future<String?> lastClosingBackupTrigger() async {
    try {
      return await _storage.read(key: _closingTriggerKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> setLastClosingBackupTrigger(DateTime at) async {
    try {
      await _storage.write(
        key: _closingTriggerKey,
        value: at.toIso8601String(),
      );
    } catch (_) {
      // Best-effort only: the in-memory debounce below still holds
      // for this session, and the next save re-checks.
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
