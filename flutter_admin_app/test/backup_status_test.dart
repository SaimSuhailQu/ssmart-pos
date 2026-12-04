import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/backup_status.dart';

/// Age-aware Drive backup badge thresholds and compact sync-age labels
/// (Phase 1): green only under 24h, amber 24–72h, red over 72h or on
/// a failed most-recent attempt. A 4-day-old backup must never be
/// fresh. The widget maps [BackupHealth] to colours/icons; these
/// tests pin the pure mapping itself.
void main() {
  final now = DateTime(2026, 12, 5, 12);

  group('backupHealth', () {
    test('under 24h is fresh', () {
      expect(
        backupHealth(
          lastSuccess: now.subtract(const Duration(hours: 1)),
          lastFailure: null,
          now: now,
        ),
        BackupHealth.fresh,
      );
      expect(
        backupHealth(
          lastSuccess: now.subtract(const Duration(hours: 23, minutes: 59)),
          lastFailure: null,
          now: now,
        ),
        BackupHealth.fresh,
      );
    });

    test('24h to 72h is aging', () {
      expect(
        backupHealth(
          lastSuccess: now.subtract(const Duration(hours: 24)),
          lastFailure: null,
          now: now,
        ),
        BackupHealth.aging,
      );
      expect(
        backupHealth(
          lastSuccess: now.subtract(const Duration(hours: 72)),
          lastFailure: null,
          now: now,
        ),
        BackupHealth.aging,
      );
    });

    test('over 72h is stale, including a 4-day-old backup', () {
      expect(
        backupHealth(
          lastSuccess: now.subtract(
            const Duration(hours: 72, minutes: 1),
          ),
          lastFailure: null,
          now: now,
        ),
        BackupHealth.stale,
      );
      expect(
        backupHealth(
          lastSuccess: now.subtract(const Duration(days: 4)),
          lastFailure: null,
          now: now,
        ),
        BackupHealth.stale,
      );
    });

    test('a failure newer than the last success is failed', () {
      expect(
        backupHealth(
          lastSuccess: now.subtract(const Duration(hours: 1)),
          lastFailure: now.subtract(const Duration(minutes: 30)),
          now: now,
        ),
        BackupHealth.failed,
      );
    });

    test('a failure with no success at all is failed', () {
      expect(
        backupHealth(
          lastSuccess: null,
          lastFailure: now.subtract(const Duration(hours: 1)),
          now: now,
        ),
        BackupHealth.failed,
      );
    });

    test('an old failure superseded by a later success does not fail', () {
      expect(
        backupHealth(
          lastSuccess: now.subtract(const Duration(hours: 1)),
          lastFailure: now.subtract(const Duration(days: 2)),
          now: now,
        ),
        BackupHealth.fresh,
      );
    });

    test('no success and no failure is never', () {
      expect(
        backupHealth(lastSuccess: null, lastFailure: null, now: now),
        BackupHealth.never,
      );
    });

    test('a future-dated success (clock skew) reads fresh, not stale', () {
      expect(
        backupHealth(
          lastSuccess: now.add(const Duration(hours: 1)),
          lastFailure: null,
          now: now,
        ),
        BackupHealth.fresh,
      );
    });
  });

  group('syncAgeLabel', () {
    test('no last sync: Live when online, Never synced when offline', () {
      expect(
        syncAgeLabel(lastOnlineAt: null, isOnline: true, now: now),
        'Live',
      );
      expect(
        syncAgeLabel(lastOnlineAt: null, isOnline: false, now: now),
        'Never synced',
      );
    });

    test('under a minute: Live when online', () {
      expect(
        syncAgeLabel(
          lastOnlineAt: now.subtract(const Duration(seconds: 30)),
          isOnline: true,
          now: now,
        ),
        'Live',
      );
    });

    test('compact minute / hour / day ages', () {
      expect(
        syncAgeLabel(
          lastOnlineAt: now.subtract(const Duration(minutes: 23)),
          isOnline: true,
          now: now,
        ),
        '23m',
      );
      expect(
        syncAgeLabel(
          lastOnlineAt: now.subtract(const Duration(hours: 2)),
          isOnline: false,
          now: now,
        ),
        '2h',
      );
      expect(
        syncAgeLabel(
          lastOnlineAt: now.subtract(const Duration(days: 3)),
          isOnline: false,
          now: now,
        ),
        '3d',
      );
    });

    test('labels stay short: never a clock time that can clip', () {
      for (final age in [
        const Duration(minutes: 5),
        const Duration(hours: 5),
        const Duration(days: 2),
      ]) {
        final label = syncAgeLabel(
          lastOnlineAt: now.subtract(age),
          isOnline: true,
          now: now,
        );
        expect(label.length, lessThanOrEqualTo(4));
        expect(label, isNot(contains(':')));
      }
    });
  });
}
