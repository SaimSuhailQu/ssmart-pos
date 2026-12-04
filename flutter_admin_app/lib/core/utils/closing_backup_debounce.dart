/// Pure decision logic for the auto-backup fired after a Daily Closing
/// is saved (Phase 4). Zero dependencies, so the rules are unit-tested
/// without the Flutter SDK or secure storage: the scheduler owns the
/// timers and the storage, this file owns only "should we trigger,
/// and should we retry".
///
/// The debounce is per closing save: a save within one hour of the
/// last *triggered* closing backup skips re-triggering, however many
/// closings are saved in that hour. A manual backup is a different
/// path (DriveBackupService.backupNow) and is never debounced by this.
///
/// A failed silent run (no Drive grant yet, or offline) is retried a
/// bounded number of times at a fixed delay. Retries belong to the
/// outstanding trigger, so they bypass the one-hour debounce — the
/// debounce gates *new* saves, not the retry of a trigger that
/// already passed it.

/// How soon after a triggered closing backup a new closing save may
/// trigger another one.
const Duration closingBackupDebounce = Duration(hours: 1);

/// Delay between retries of a failed silent closing backup.
const Duration closingBackupRetryDelay = Duration(minutes: 15);

/// Maximum retries after the first failed silent run. After the last
/// retry the outstanding trigger is dropped: the next closing save
/// past the debounce window, the next sale, and the daily run all
/// still back up, so a device that stays offline is not polled
/// forever.
const int closingBackupMaxRetries = 3;

/// Whether a closing save at [now] should trigger a silent backup,
/// given the last time a closing backup was triggered (null when no
/// closing backup has ever been triggered on this phone). A trigger
/// time in the future (clock moved backwards) never triggers: the
/// difference is negative, so the debounce has not elapsed.
bool shouldTriggerClosingBackup({
  required DateTime? lastTriggeredAt,
  required DateTime now,
}) {
  if (lastTriggeredAt == null) return true;
  return now.difference(lastTriggeredAt) >= closingBackupDebounce;
}

/// Whether another retry is owed after [retriesUsed] retries of the
/// same outstanding trigger have already run.
bool shouldRetryClosingBackup({required int retriesUsed}) =>
    retriesUsed < closingBackupMaxRetries;

/// Parses a persisted trigger timestamp (the ISO-8601 string
/// AppBackupSettings stores). Unparseable or empty values settle to
/// null — "never triggered" — so a corrupt stored value can never
/// block closing backups forever.
DateTime? parseClosingBackupTriggerTime(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}
