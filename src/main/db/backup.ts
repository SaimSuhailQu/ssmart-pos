/**
 * Automatic local backups of the shop SQLite database.
 *
 * Why this exists: until v2.6.0 there was no backup at all — the laptop's
 * `mart-pos.db` was the only copy of some shop data, and the Oct 2026
 * lost-update incident was recovered from that single file. A backup that
 * only happens when someone remembers is not a backup.
 *
 * How it works:
 * - better-sqlite3's online backup API (`db.backup()`), which is safe
 *   against a live, WAL-mode database — no shutdown, no file copy races.
 * - One backup per day (on launch if today has none, re-checked every 6h),
 *   kept in `<userData>/backups/` as `mart-pos-<timestamp>-<reason>.db`.
 * - Retention: newest 30 files. Old ones are pruned automatically.
 * - Never throws: a failed backup logs and the app keeps running. A backup
 *   system that can crash the POS is worse than none.
 *
 * Restore: stop the app, copy the chosen backup over `mart-pos.db`, restart.
 * The money migration (`moneyMigration.ts`) takes its own VACUUM INTO
 * backup on top of this, so a same-day auto-backup always exists first.
 */
import { app } from 'electron';
import path from 'path';
import fs from 'fs';
import { db, appDataDir } from '../../db';
import { checkSnapshotIntegrity } from './snapshotIntegrity';
import { inspectRestoreCandidate } from './restoreValidation';
import { validateRestoreCandidate } from '../../core/restoreValidation';

const BACKUP_KEEP_COUNT = 30;
const BACKUP_CHECK_INTERVAL_MS = 6 * 60 * 60 * 1000;

export function backupsDir(): string {
  // Test-profile launches keep their backups under <userData>/test-profile/
  // via appDataDir (db.ts), so test data never mixes with shop backups.
  return path.join(appDataDir, 'backups');
}

function timestamp(): string {
  const now = new Date();
  const p = (n: number) => String(n).padStart(2, '0');
  return `${now.getFullYear()}${p(now.getMonth() + 1)}${p(now.getDate())}-${p(now.getHours())}${p(now.getMinutes())}${p(now.getSeconds())}`;
}

/** Create one backup file now. Returns the path, or null on failure. */
export async function createBackup(reason: string): Promise<string | null> {
  try {
    const dir = backupsDir();
    fs.mkdirSync(dir, { recursive: true });
    const file = path.join(dir, `mart-pos-${timestamp()}-${reason}.db`);
    await db.backup(file);
    // Integrity gate: the snapshot the online backup API just wrote
    // is checked before it is kept. A corrupt source database would
    // otherwise leave a corrupt file as the newest backup — the one
    // a restore would reach for first. A failed check deletes the
    // file and reports failure, exactly like a failed backup.
    if (!checkSnapshotIntegrity(file)) {
      try {
        fs.unlinkSync(file);
      } catch {
        /* best-effort cleanup */
      }
      console.error(`[Backup] Snapshot failed integrity check, discarded: ${file}`);
      return null;
    }
    console.log(`[Backup] Created ${file}`);
    pruneBackups(dir);
    return file;
  } catch (err) {
    console.error('[Backup] Failed to create backup:', err);
    return null;
  }
}

function pruneBackups(dir: string): void {
  try {
    const files = fs
      .readdirSync(dir)
      .filter((f) => f.startsWith('mart-pos-') && f.endsWith('.db'))
      .map((f) => ({ f, t: fs.statSync(path.join(dir, f)).mtimeMs }))
      .sort((a, b) => b.t - a.t);
    for (const extra of files.slice(BACKUP_KEEP_COUNT)) {
      try {
        fs.unlinkSync(path.join(dir, extra.f));
      } catch {
        /* ignore */
      }
    }
  } catch (err) {
    console.warn('[Backup] Prune failed:', err);
  }
}

/** Create today's backup if none exists yet. Safe to call often. */
export async function ensureDailyBackup(): Promise<void> {
  try {
    const dir = backupsDir();
    fs.mkdirSync(dir, { recursive: true });
    const today = timestamp().slice(0, 8);
    const hasToday = fs
      .readdirSync(dir)
      .some((f) => f.startsWith(`mart-pos-${today}`));
    if (!hasToday) await createBackup('daily');
  } catch (err) {
    console.warn('[Backup] Daily check failed:', err);
  }
  // Cloud snapshot (v2.6.12): after the local backup is assured, try to
  // push the newest one to Drive. Best-effort, deduped by file name, and
  // dynamically imported so backup.ts and driveBackup.ts never form a
  // static import cycle. A failed upload never affects local backups.
  try {
    const { uploadLatestLocalBackup } = await import('./driveBackup');
    void uploadLatestLocalBackup().catch((e) =>
      console.warn('[Backup] Cloud upload failed:', e),
    );
  } catch {
    /* cloud backup unavailable; local backups already done */
  }
}

/**
 * Start the backup scheduler: one backup on launch (if today lacks one),
 * then re-check every 6 hours. Call once, after initDb().
 */
export function startBackupScheduler(): void {
  void ensureDailyBackup();
  setInterval(() => {
    void ensureDailyBackup();
  }, BACKUP_CHECK_INTERVAL_MS);
}

export interface LocalBackupInfo {
  name: string;
  size: number;
  mtimeMs: number;
}

/** Local backup files, newest first, for the in-app restore list. */
export function listLocalBackups(): LocalBackupInfo[] {
  try {
    const dir = backupsDir();
    return fs
      .readdirSync(dir)
      .filter((f) => f.startsWith('mart-pos-') && f.endsWith('.db'))
      .map((f) => {
        const file = path.join(dir, f);
        const stat = fs.statSync(file);
        return { name: f, size: stat.size, mtimeMs: stat.mtimeMs };
      })
      .sort((a, b) => b.mtimeMs - a.mtimeMs);
  } catch {
    return [];
  }
}

const RESTORE_NAME_RE = /^mart-pos-\d{8}-\d{6}-[A-Za-z0-9_-]+\.db$/;

/**
 * Restore a local backup over the live database, then relaunch the app.
 *
 * Safety order (v2.6.12 + Phase 4): the candidate file is validated
 * FIRST — integrity check, core tables present (the schema check for
 * a schema with no user_version), non-empty core counts — and a
 * candidate that fails is refused before anything is written and
 * before a safety backup is even taken, so live data is untouched.
 * Then a fresh safety backup of the CURRENT database is taken, so a
 * restore can itself be undone by restoring the pre-restore file.
 * The name is strictly validated (no path traversal), the database
 * is checkpointed and closed before the file is swapped via a temp
 * file + rename, and stale WAL sidecars are removed so the
 * relaunched process never reads a half-old database. On any failure
 * before the swap, the app relaunches against the untouched live file.
 * The renderer must confirm twice before invoking this.
 */
export async function restoreBackup(name: string): Promise<{ ok: boolean; error?: string }> {
  if (!RESTORE_NAME_RE.test(name)) return { ok: false, error: 'invalid-name' };
  const dir = backupsDir();
  const src = path.join(dir, name);
  if (!fs.existsSync(src)) return { ok: false, error: 'not-found' };
  // Phase 4 gate: refuse a corrupt, wrong-schema, or empty candidate
  // before the safety backup and before the swap. The error carries
  // the reason so the renderer can say exactly why it was refused.
  const validation = validateRestoreCandidate(inspectRestoreCandidate(src));
  if (!validation.ok) {
    console.error(`[Backup] Refusing restore of ${name}: ${validation.error}`);
    return { ok: false, error: `restore-validation-${validation.error}` };
  }
  const safety = await createBackup('pre-restore');
  if (!safety) return { ok: false, error: 'safety-backup-failed' };
  const dbFile = path.join(appDataDir, 'mart-pos.db');
  try {
    try {
      db.pragma('wal_checkpoint(TRUNCATE)');
    } catch {
      /* checkpoint is best-effort; close() below is the real barrier */
    }
    db.close();
    const tmp = `${dbFile}.restore-tmp`;
    fs.copyFileSync(src, tmp);
    fs.renameSync(tmp, dbFile);
    for (const sidecar of [`${dbFile}-wal`, `${dbFile}-shm`]) {
      try {
        fs.unlinkSync(sidecar);
      } catch {
        /* sidecars may not exist */
      }
    }
    console.log(`[Backup] Restored ${name}; relaunching`);
    app.relaunch();
    app.exit(0);
    return { ok: true };
  } catch (e) {
    console.error('[Backup] Restore failed, relaunching on the live file:', e);
    try {
      app.relaunch();
      app.exit(0);
    } catch {
      /* already exiting */
    }
    return { ok: false, error: 'restore-failed' };
  }
}
