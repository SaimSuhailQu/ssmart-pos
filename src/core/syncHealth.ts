// Sync-health state machine for the desktop header (pure, no imports, so it
// can be unit-tested without Firebase or Electron).
//
// - lastSuccessfulSyncAt: epoch ms of the last sync cycle that completed
//   without error (full pass, batched ingest flush, or push). Null until
//   the first success. A no-op cycle that confirms "nothing to do" still
//   counts: if cycles start failing, the timestamp freezes at the last
//   good one, which is exactly the diagnostic value.
// - sections: last success per section (sales, khata, vendors, ...), so the
//   header can show which part of the data is fresh and which is stale.
// - lastFailedWriteSection: which section the latest failed write belonged
//   to, so the failed-writes pill can name it instead of just counting.
// - failedWrites: count of genuine cloud-WRITE failures since launch.
//   It increments ONLY when a Firebase set/update call throws while the
//   engine is running. It deliberately does NOT increment for:
//   - offline-only mode / no Firebase configured (early return, no attempt),
//   - normal offline queueing (writes never attempted),
//   - auth failures (reported separately as AUTH_BLOCKED),
//   - ingest/read failures (reads, not writes),
//   - print-job failures (not sync).
// The count is per failed operation call, not per key, so a failed chunked
// push counts once.

export interface SyncHealthSnapshot {
  lastSuccessfulSyncAt: number | null;
  failedWrites: number;
  /** Last successful sync activity per section (push or ingest), epoch ms.
   * Sections are node names such as 'sales', 'khata', 'vendors'. A section
   * only appears here after its first success, so an absent section means
   * "not synced yet since launch", never a guessed time. */
  sections: Record<string, number>;
  /** Section of the most recent failed cloud write, or null if none. */
  lastFailedWriteSection: string | null;
}

export interface SyncHealth {
  recordSuccess(section?: string, nowMs?: number): void;
  recordFailedWrite(section?: string): void;
  snapshot(): SyncHealthSnapshot;
}

export function createSyncHealth(): SyncHealth {
  let lastSuccessfulSyncAt: number | null = null;
  let failedWrites = 0;
  const sections: Record<string, number> = {};
  let lastFailedWriteSection: string | null = null;
  return {
    recordSuccess(section?: string, nowMs: number = Date.now()): void {
      lastSuccessfulSyncAt = nowMs;
      if (section) sections[section] = nowMs;
    },
    recordFailedWrite(section?: string): void {
      failedWrites += 1;
      if (section) lastFailedWriteSection = section;
    },
    snapshot(): SyncHealthSnapshot {
      return { lastSuccessfulSyncAt, failedWrites, sections: { ...sections }, lastFailedWriteSection };
    },
  };
}
