import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Collapsed state for the dashboard's two long sections (v2.7.103):
/// the Daily Closing card and the Daily Statement. Each header folds
/// its section away and back; the choice persists across restarts,
/// per section, in secure storage like the other phone settings
/// (printer settings, backup switches, demo-mode flag).
///
/// Both sections start EXPANDED: unset means expanded, and only an
/// explicit '1' collapses — so nothing changes for the user until
/// they fold something away themselves.
class DashboardSectionPrefs {
  static const String _closingKey =
      'sspos_dashboard_closing_collapsed';
  static const String _statementKey =
      'sspos_dashboard_statement_collapsed';
  static final _storage = FlutterSecureStorage();

  static Future<bool> closingCollapsed() => _readFlag(_closingKey);

  static Future<bool> statementCollapsed() => _readFlag(_statementKey);

  static Future<void> setClosingCollapsed(bool value) =>
      _writeFlag(_closingKey, value);

  static Future<void> setStatementCollapsed(bool value) =>
      _writeFlag(_statementKey, value);

  static Future<bool> _readFlag(String key) async {
    try {
      final value = await _storage.read(key: key);
      // Unset means expanded (the default); only an explicit '1'
      // collapses.
      return value == '1';
    } catch (_) {
      return false;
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
