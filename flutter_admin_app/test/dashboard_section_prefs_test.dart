import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/dashboard_section_prefs.dart';

/// Collapsed state for the dashboard's Daily Closing card and Daily
/// Statement section (v2.7.103): both start expanded, each folds
/// independently, and the choice survives a restart. Secure storage
/// has no platform implementation in tests, so the channel is mocked
/// with an in-memory map — reads return what was written, and an
/// unwritten key reads as nothing stored.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Map<String, String> stored;

  setUp(() {
    stored = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      final args = call.arguments as Map?;
      final key = args?['key'] as String?;
      switch (call.method) {
        case 'read':
          return stored[key];
        case 'write':
          stored[key ?? ''] = args?['value'] as String? ?? '';
          return null;
        case 'delete':
          stored.remove(key);
          return null;
        default:
          return null;
      }
    });
  });

  test('both sections start expanded when nothing is stored', () async {
    expect(await DashboardSectionPrefs.closingCollapsed(), isFalse);
    expect(await DashboardSectionPrefs.statementCollapsed(), isFalse);
  });

  test('each section folds independently and round-trips', () async {
    await DashboardSectionPrefs.setClosingCollapsed(true);
    expect(await DashboardSectionPrefs.closingCollapsed(), isTrue);
    expect(await DashboardSectionPrefs.statementCollapsed(), isFalse);

    await DashboardSectionPrefs.setStatementCollapsed(true);
    expect(await DashboardSectionPrefs.closingCollapsed(), isTrue);
    expect(await DashboardSectionPrefs.statementCollapsed(), isTrue);

    await DashboardSectionPrefs.setClosingCollapsed(false);
    expect(await DashboardSectionPrefs.closingCollapsed(), isFalse);
    expect(await DashboardSectionPrefs.statementCollapsed(), isTrue);
  });

  test('an unexpected stored value reads as expanded', () async {
    await channel.invokeMethod('write', {
      'key': 'sspos_dashboard_closing_collapsed',
      'value': 'yes',
    });
    expect(await DashboardSectionPrefs.closingCollapsed(), isFalse);
  });
}
