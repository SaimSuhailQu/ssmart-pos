/**
 * Pure helpers for cloud-backup retention: which remote snapshot files to
 * delete so only the newest N survive. Kept dependency-free so the rules
 * can be unit-tested without Electron or network access.
 */

export interface RemoteBackupFile {
  id: string;
  name: string;
  createdTime: string;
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
