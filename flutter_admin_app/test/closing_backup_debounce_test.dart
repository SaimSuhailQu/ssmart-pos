import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/utils/closing_backup_debounce.dart';

/// Phase 4, item 1: the one-hour debounce and bounded retry that gate
/// the silent Drive backup fired after a Daily Closing is saved, plus
/// the header-refresh signal raised when a backup outcome is
/// recorded. The scheduler's timers and secure storage are not
/// exercised here — only the pure decisions and the notifier they
/// feed, which is everything testable without a device.
void main() {
  group('shouldTriggerClosingBackup', () {
    final now = DateTime(2026, 12, 5, 12, 0);

    test('never triggered before: triggers', () {
      expect(
        shouldTriggerClosingBackup(lastTriggeredAt: null, now: now),
        isTrue,
      );
    });

    test('save within the hour of the last trigger: skips', () {
      expect(
        shouldTriggerClosingBackup(
          lastTriggeredAt: now.subtract(const Duration(minutes: 59)),
          now: now,
        ),
        isFalse,
      );
      expect(
        shouldTriggerClosingBackup(
          lastTriggeredAt: now,
          now: now,
        ),
        isFalse,
      );
    });

    test('save exactly one hour after the last trigger: triggers', () {
      expect(
        shouldTriggerClosingBackup(
          lastTriggeredAt: now.subtract(closingBackupDebounce),
          now: now,
        ),
        isTrue,
      );
    });

    test('save past the hour: triggers', () {
      expect(
        shouldTriggerClosingBackup(
          lastTriggeredAt:
              now.subtract(const Duration(hours: 1, minutes: 1)),
          now: now,
        ),
        isTrue,
      );
    });

    test('trigger time in the future (clock moved back): skips', () {
      expect(
        shouldTriggerClosingBackup(
          lastTriggeredAt: now.add(const Duration(minutes: 10)),
          now: now,
        ),
        isFalse,
      );
    });

    test('debounce window is one hour', () {
      expect(closingBackupDebounce, const Duration(hours: 1));
    });
  });

  group('shouldRetryClosingBackup', () {
    test('retries while under the cap', () {
      expect(shouldRetryClosingBackup(retriesUsed: 0), isTrue);
      expect(
        shouldRetryClosingBackup(
          retriesUsed: closingBackupMaxRetries - 1,
        ),
        isTrue,
      );
    });

    test('stops at the cap: no endless polling while offline', () {
      expect(
        shouldRetryClosingBackup(retriesUsed: closingBackupMaxRetries),
        isFalse,
      );
      expect(
        shouldRetryClosingBackup(retriesUsed: closingBackupMaxRetries + 5),
        isFalse,
      );
    });

    test('retry delay is fifteen minutes', () {
      expect(closingBackupRetryDelay, const Duration(minutes: 15));
    });
  });

  group('parseClosingBackupTriggerTime', () {
    test('parses a stored ISO-8601 timestamp', () {
      expect(
        parseClosingBackupTriggerTime('2026-12-05T10:30:00.000'),
        DateTime(2026, 12, 5, 10, 30),
      );
    });

    test('null, empty, and corrupt values settle to never triggered', () {
      expect(parseClosingBackupTriggerTime(null), isNull);
      expect(parseClosingBackupTriggerTime(''), isNull);
      expect(parseClosingBackupTriggerTime('not-a-date'), isNull);
    });
  });

  group('DriveBackupStatus.statusChanged', () {
    test('bumps when a backup success is recorded', () async {
      final before = DriveBackupStatus.statusChanged.value;
      await DriveBackupStatus.saveSuccess('ssmart-pos-backup-test.json');
      expect(DriveBackupStatus.statusChanged.value, before + 1);
    });

    test('bumps when a backup failure is recorded', () async {
      final before = DriveBackupStatus.statusChanged.value;
      await DriveBackupStatus.recordFailure('test failure');
      expect(DriveBackupStatus.statusChanged.value, before + 1);
    });
  });
}
