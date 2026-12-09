import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:ssmart_pos_admin/core/brain/brain_morning_brief.dart';

/// When the morning brief was last shown (v2.7.129): the date is
/// stored in secure storage like the other phone settings (the
/// section-collapse prefs, printer settings, backup switches), as
/// yyyy-MM-dd. The dashboard records the date when the brief first
/// appears, so a restart the same morning never shows it twice —
/// the card shows at most once per day. Unset means never shown.
///
/// Best-effort only: a failed read means "never shown", a failed
/// write leaves the in-memory session flag to stop a second show.
class MorningBriefPrefs {
  static const String _lastShownKey =
      'sspos_morning_brief_last_shown';
  static final _storage = FlutterSecureStorage();

  static Future<String?> lastShown() async {
    try {
      return await _storage.read(key: _lastShownKey);
    } catch (_) {
      return null;
    }
  }

  static Future<void> markShown(DateTime day) async {
    try {
      await _storage.write(
        key: _lastShownKey,
        value: morningBriefDateKey(day),
      );
    } catch (_) {
      // Best-effort only; the in-memory session flag already moved.
    }
  }
}
