import 'dart:async';

import 'package:intl/intl.dart';

import 'package:ssmart_pos_admin/core/app_settings.dart';
import 'package:ssmart_pos_admin/core/backup_trigger_bus.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/utils/closing_backup_debounce.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// Automatic Drive backups: after every sale (debounced) and once a
/// day when the app is opened or brought back to the foreground, plus
/// after a Daily Closing is saved (one-hour debounce, Phase 4).
///
/// The scheduler holds no UI and never throws: every path is guarded,
/// and [DriveBackupService.runAutoBackup] itself never throws or
/// prompts. Wiring: the dashboard binds the [FirebaseService] on
/// init, registers [notifySaleSaved] and [notifyClosingSaved] on the
/// trigger bus, and calls [maybeNightly] on launch and on resume;
/// [FirebaseService] fires the bus after each sale write and after
/// each Daily Closing save.
///
/// "Nightly" honestly means "the first time the app runs on a new
/// day": a foreground app cannot run at midnight on its own, and no
/// background worker is bundled for this. Combined with the
/// after-sale trigger, the newest snapshot is never more than a day
/// old while the shop is trading.
///
/// The closing trigger runs immediately (a closing save is a single
/// event, not a burst at the till, so there is no quiet period to
/// wait for), fire-and-forget: saving a closing never blocks, fails,
/// or slows down because a backup failed or the device is offline.
/// The one-hour debounce is persisted (see AppBackupSettings), so it
/// holds across restarts; a manual backup is a separate path and is
/// never debounced. When the silent run is skipped or fails — no
/// Drive grant yet, or offline — it is retried a bounded number of
/// times (see closing_backup_debounce.dart); the header backup time
/// updates when the run succeeds, because
/// [DriveBackupStatus.statusChanged] notifies the header cluster.
class DriveBackupScheduler {
  static FirebaseService? _service;
  static Timer? _debounce;

  /// Retry timer for an outstanding closing-triggered backup whose
  /// silent run was skipped or failed. Null when no retry is owed.
  static Timer? _closingRetryTimer;

  /// Retries already spent on the outstanding closing trigger.
  static int _closingRetriesUsed = 0;

  /// A closing debounce decision + run is already in flight. Set
  /// synchronously in [notifyClosingSaved] so two closing saves in
  /// the same instant cannot both pass the debounce check before
  /// either records the trigger time.
  static bool _closingCheckInFlight = false;

  /// Bind the service the auto-backups snapshot from. Called from
  /// the dashboard; the dashboard outlives every sale screen, so the
  /// binding stays valid for the whole session.
  static void bind(FirebaseService service) {
    _service = service;
    BackupTriggerBus.onSaleSaved = notifySaleSaved;
    BackupTriggerBus.onClosingSaved = notifyClosingSaved;
  }

  static void unbind() {
    _service = null;
    BackupTriggerBus.onSaleSaved = null;
    BackupTriggerBus.onClosingSaved = null;
    _debounce?.cancel();
    _debounce = null;
    _closingRetryTimer?.cancel();
    _closingRetryTimer = null;
    _closingRetriesUsed = 0;
    _closingCheckInFlight = false;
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

  /// A Daily Closing was saved. Fire-and-forget: the debounce
  /// decision and the backup run happen asynchronously, so the
  /// closing save itself is never delayed. Synchronous, guarded,
  /// never throws.
  static void notifyClosingSaved() {
    try {
      if (_service == null) return;
      // A retry is already owed for an earlier trigger inside the
      // debounce window: the new save adds nothing, and the pending
      // retry already covers it.
      if (_closingRetryTimer != null) return;
      if (_closingCheckInFlight) return;
      _closingCheckInFlight = true;
      unawaited(
        _maybeRunClosingBackup().whenComplete(
          () => _closingCheckInFlight = false,
        ),
      );
    } catch (_) {
      // Never throw into the closing flow.
    }
  }

  /// Decides (one-hour debounce) and runs one silent closing backup.
  /// The trigger time is recorded before running, so a burst of
  /// closing saves inside the hour collapses to one trigger even if
  /// the first run is still in flight.
  static Future<void> _maybeRunClosingBackup() async {
    try {
      final service = _service;
      if (service == null || DemoMode.isDemo) return;
      // The closing trigger shares the auto-backup switch with the
      // after-sale trigger: turning automatic backups off turns this
      // off too. There is no separate closing switch.
      if (!await AppBackupSettings.autoAfterSale()) return;
      final lastTriggered = parseClosingBackupTriggerTime(
        await AppBackupSettings.lastClosingBackupTrigger(),
      );
      if (!shouldTriggerClosingBackup(
        lastTriggeredAt: lastTriggered,
        now: DateTime.now(),
      )) {
        return;
      }
      await AppBackupSettings.setLastClosingBackupTrigger(DateTime.now());
      _closingRetriesUsed = 0;
      final ran = await _runClosingBackup(service);
      if (!ran) _scheduleClosingRetry(service);
    } catch (_) {
      // Auto-backup must never surface an error.
    }
  }

  /// One silent closing backup attempt. Returns true when a snapshot
  /// was uploaded; false when the run was skipped (no Drive grant,
  /// offline) or failed — the caller decides about a retry.
  static Future<bool> _runClosingBackup(FirebaseService service) async {
    try {
      if (DemoMode.isDemo) return true;
      final result =
          await DriveBackupService.runAutoBackup(service, 'closing');
      return result != null;
    } catch (_) {
      return false;
    }
  }

  /// Schedules one bounded retry of the outstanding closing trigger.
  /// The retry bypasses the one-hour debounce (it belongs to a
  /// trigger that already passed it) and re-checks the switch and the
  /// binding each time, so turning auto-backup off, or leaving the
  /// dashboard, stops the retries. A retry that succeeds ends the
  /// chain; the last failed retry drops the trigger.
  static void _scheduleClosingRetry(FirebaseService service) {
    if (!shouldRetryClosingBackup(retriesUsed: _closingRetriesUsed)) return;
    _closingRetryTimer?.cancel();
    _closingRetryTimer = Timer(closingBackupRetryDelay, () async {
      _closingRetryTimer = null;
      try {
        _closingRetriesUsed++;
        final current = _service;
        if (current == null || DemoMode.isDemo) return;
        if (!await AppBackupSettings.autoAfterSale()) return;
        final ran = await _runClosingBackup(current);
        if (!ran) _scheduleClosingRetry(current);
      } catch (_) {
        // Auto-backup must never surface an error.
      }
    });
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
