/// Age-aware Drive backup health and compact sync-age labels for the
/// dashboard header status cluster.
///
/// Pure Dart, no Flutter imports, so the thresholds are unit-testable
/// without a widget harness (see test/backup_status_test.dart). The
/// widget maps [BackupHealth] to colours/icons; it owns no thresholds.
///
/// Backup thresholds (v2.7.50 Phase 1): a backup is GREEN only while
/// it is under 24h old. 24–72h is AMBER (aging), over 72h is RED
/// (stale) — a 4-day-old backup must never show a green checkmark.
/// A failed most-recent attempt is RED too: the last failure counts
/// only when it is newer than the last success, so an old failure
/// superseded by a later success does not condemn the badge. A
/// failure with no success at all is RED (failed), and no success
/// and no failure is [BackupHealth.never].
enum BackupHealth {
  /// Last success under 24h old, no newer failure.
  fresh,

  /// Last success 24–72h old, no newer failure.
  aging,

  /// Last success over 72h old, no newer failure.
  stale,

  /// The most recent backup attempt failed (or failed with no
  /// success ever recorded).
  failed,

  /// No backup has ever succeeded or failed on this phone.
  never,
}

/// The backup health for a stored [DriveBackupStatus]-style pair of
/// timestamps. [now] is injectable for tests and defaults to
/// [DateTime.now] when omitted.
BackupHealth backupHealth({
  required DateTime? lastSuccess,
  required DateTime? lastFailure,
  DateTime? now,
}) {
  final at = now ?? DateTime.now();
  if (lastSuccess == null && lastFailure == null) return BackupHealth.never;
  // The most recent attempt failed: a failure newer than the last
  // success (or the only attempt on record).
  if (lastFailure != null &&
      (lastSuccess == null || lastFailure.isAfter(lastSuccess))) {
    return BackupHealth.failed;
  }
  // lastSuccess is non-null here (the both-null case returned above,
  // and a failure-only case returned failed).
  final age = at.difference(lastSuccess!);
  if (age < const Duration(hours: 24)) return BackupHealth.fresh;
  if (age <= const Duration(hours: 72)) return BackupHealth.aging;
  return BackupHealth.stale;
}

/// The header cluster's compact sync-age text: the time since the
/// last confirmed online moment, short enough that it can never
/// clip in the trailing slot ("Synced 23:43" used to clip to
/// "Synced 23…"). Examples: `Live`, `23m`, `2h`, `3d`. The
/// connection dot + Online/Offline word beside it already say
/// whether the phone is online now, so this label only ever states
/// the age of the last sync confirmation.
String syncAgeLabel({
  required DateTime? lastOnlineAt,
  required bool isOnline,
  DateTime? now,
}) {
  if (lastOnlineAt == null) {
    return isOnline ? 'Live' : 'Never synced';
  }
  final at = now ?? DateTime.now();
  var age = at.difference(lastOnlineAt);
  if (age.isNegative) age = Duration.zero;
  if (age < const Duration(minutes: 1)) {
    return isOnline ? 'Live' : 'now';
  }
  if (age < const Duration(hours: 1)) return '${age.inMinutes}m';
  if (age < const Duration(hours: 24)) return '${age.inHours}h';
  return '${age.inDays}d';
}
