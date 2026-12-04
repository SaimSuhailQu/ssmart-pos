import Database from 'better-sqlite3';
import { isIntegrityOk } from '../../core/cloudBackup';

/**
 * Run `PRAGMA integrity_check` against a database FILE without
 * touching the live database: the file is opened read-only in its
 * own connection, checked, and closed. Any failure to open, check,
 * or read the result means "not proven clean" (false) — never throw
 * into the backup flow.
 *
 * Used in two places, both before a snapshot is trusted:
 * - `createBackup` (backup.ts): the snapshot the online backup API
 *   just wrote is checked before it is kept; a failed check deletes
 *   the file so a corrupt snapshot never becomes the newest backup.
 * - `uploadBackupFile` (driveBackup.ts): the file is re-checked
 *   before upload, so a snapshot corrupted after it was written is
 *   never pushed to Drive.
 *
 * This deliberately does NOT check the live database file: opening
 * the live WAL-mode file read-only while the app writes to it would
 * race. The online backup API produces a consistent snapshot, and
 * checking the snapshot proves the source was clean when copied.
 */
export function checkSnapshotIntegrity(filePath: string): boolean {
  let handle: InstanceType<typeof Database> | null = null;
  try {
    handle = new Database(filePath, { readonly: true, timeout: 5000 });
    const row = handle.prepare('PRAGMA integrity_check').get() as {
      integrity_check?: unknown;
    } | null;
    const result =
      typeof row?.integrity_check === 'string' ? row.integrity_check : null;
    return isIntegrityOk(result);
  } catch (e) {
    console.warn('[BackupIntegrity] integrity check failed:', e);
    return false;
  } finally {
    try {
      handle?.close();
    } catch {
      /* already closed */
    }
  }
}
