/**
 * Pure helpers for cloud-backup retention and integrity: which remote
 * snapshot files to delete so only the newest N survive, and whether a
 * `PRAGMA integrity_check` result means the snapshot is sound. Kept
 * dependency-free so the rules can be unit-tested without Electron or
 * network access.
 */

export interface RemoteBackupFile {
  id: string;
  name: string;
  createdTime: string;
}

/**
 * Whether a `PRAGMA integrity_check` result means the database is
 * sound. SQLite answers exactly one row, `ok`, for a clean database
 * and one row per corruption finding otherwise — so only a result
 * that trims (and case-folds) to exactly `ok` passes. Null, empty,
 * and multi-finding results all fail: a snapshot that cannot prove
 * it is clean is never uploaded or kept as the local backup.
 */
export function isIntegrityOk(
  result: string | null | undefined,
): boolean {
  if (result === null || result === undefined) return false;
  return result.trim().toLowerCase() === 'ok';
}

/**
 * Return the ids of files beyond the newest `keepCount`, newest-first by
 * createdTime. Files with an unparseable createdTime sort as oldest, so
 * they are pruned first — a snapshot with no trustworthy date is not the
 * one to keep. Ties keep the earlier-listed file (stable order).
 */
export function selectFilesToDelete(
  files: RemoteBackupFile[],
  keepCount: number,
): string[] {
  const withTime = files.map((f, index) => {
    const t = Date.parse(f.createdTime);
    return { id: f.id, time: Number.isFinite(t) ? t : 0, index };
  });
  withTime.sort((a, b) => b.time - a.time || a.index - b.index);
  return withTime.slice(Math.max(0, keepCount)).map((f) => f.id);
}
