import 'dart:async';

import 'package:intl/intl.dart';

import 'package:ssmart_pos_admin/core/app_settings.dart';
import 'package:ssmart_pos_admin/core/backup_trigger_bus.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Automatic Drive backups: after every sale (debounced) and once a
/// day when the app is opened or brought back to the foreground.
///
/// The scheduler holds no UI and never throws: every path is guarded,
/// and [DriveBackupService.runAutoBackup] itself never throws or
/// prompts. Wiring: the dashboard binds the [FirebaseService] on
/// init, registers [notifySaleSaved] on the trigger bus, and calls
/// [maybeNightly] on launch and on resume; [FirebaseService] fires
/// the bus after each sale write.
///
/// "Nightly" honestly means "the first time the app runs on a new
/// day": a foreground app cannot run at midnight on its own, and no
/// background worker is bundled for this. Combined with the
/// after-sale trigger, the newest snapshot is never more than a day
/// old while the shop is trading.
class DriveBackupScheduler {
  static FirebaseService? _service;
  static Timer? _debounce;

  /// Bind the service the auto-backups snapshot from. Called from
  /// the dashboard; the dashboard outlives every sale screen, so the
  /// binding stays valid for the whole session.
  static void bind(FirebaseService service) {
    _service = service;
    BackupTriggerBus.onSaleSaved = notifySaleSaved;
  }

  static void unbind() {
    _service = null;
    BackupTriggerBus.onSaleSaved = null;
    _debounce?.cancel();
    _debounce = null;
  }

  /// A sale was saved. Waits 90 quiet seconds (a burst of sales at
  /// the till becomes one backup) and then runs a silent backup if
  /// the after-sale switch is on. Safe to call from the sale flow:
  /// synchronous, guarded, never throws.
  static void notifySaleSaved() {
    try {
      if (_service == null) return;
      _debounce?.cancel();
      _debounce = Timer(const Duration(seconds: 90), () async {
        try {
          final service = _service;
          if (service == null || DemoMode.isDemo) return;
          if (!await AppBackupSettings.autoAfterSale()) return;
          await DriveBackupService.runAutoBackup(service, 'sale');
        } catch (_) {
          // Auto-backup must never surface an error.
        }
      });
    } catch (_) {
      // Never throw into the sale flow.
    }
  }

  /// Once-a-day run, attempted at most once per calendar day. The
  /// attempt is recorded before running, so a silent skip (no Drive
  /// grant yet) does not retry on every dashboard rebuild.
  static Future<void> maybeNightly() async {
    try {
      final service = _service;
      if (service == null || DemoMode.isDemo) return;
      if (!await AppBackupSettings.autoNightly()) return;
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      if (await AppBackupSettings.lastNightlyAttemptDay() == today) return;
      await AppBackupSettings.setLastNightlyAttemptDay(today);
      await DriveBackupService.runAutoBackup(service, 'nightly');
    } catch (_) {
      // Auto-backup must never surface an error.
    }
  }
}
