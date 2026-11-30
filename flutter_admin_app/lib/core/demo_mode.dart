import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Test/demo mode: a sandboxed namespace for checking the app without
/// touching real shop data.
///
/// When ON, every [FirebasePaths] value resolves under `demo/`, so all
/// reads and writes land in the `demo` node of the same Realtime
/// Database and the root nodes are never read or written. Licensing
/// paths deliberately do NOT go through here and always stay real.
///
/// The flag is an in-memory static, persisted in secure storage so it
/// survives restarts until the user explicitly exits test mode. It is
/// loaded once in main() before runApp, so it is settled before any
/// service is created. An empty, missing or corrupt stored value means
/// OFF (real mode): demo mode is opt-in, never the default.
class DemoMode {
  static const String _storageKey = 'sspos_demo_mode';
  static final _storage = FlutterSecureStorage();

  static bool _isDemo = false;

  /// Whether test mode is currently on.
  static bool get isDemo => _isDemo;

  /// Path prefix applied to every data node while test mode is on.
  /// Empty in real mode, so real-mode paths are byte-identical to before.
  static String get prefix => _isDemo ? 'demo/' : '';

  /// Load the persisted flag. Never throws: any storage failure (or a
  /// value that is not exactly '1') settles to OFF.
  static Future<void> load() async {
    try {
      final value = await _storage.read(key: _storageKey);
      _isDemo = value == '1';
    } catch (_) {
      _isDemo = false;
    }
  }

  /// Turn test mode on or off and persist the choice. The in-memory flag
  /// is updated first and is authoritative for the session; persistence
  /// is best-effort (a storage failure must never block entering or
  /// leaving test mode, and must never silently flip the session flag).
  static Future<void> setDemo(bool value) async {
    _isDemo = value;
    try {
      if (value) {
        await _storage.write(key: _storageKey, value: '1');
      } else {
        await _storage.delete(key: _storageKey);
      }
    } catch (_) {
      // Best-effort only; the in-memory flag above already took effect.
    }
  }
}
