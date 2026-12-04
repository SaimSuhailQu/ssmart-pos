import Database from 'better-sqlite3';
import { isIntegrityOk } from '../../core/cloudBackup';
import {
  RESTORE_CORE_TABLES,
  type RestoreCandidateInfo,
} from '../../core/restoreValidation';

/**
 * Inspect a restore candidate file without touching the live
 * database: open it read-only in its own connection, run
 * `PRAGMA integrity_check`, list its tables, and count its core
 * tables. Any failure to open, check, or read means "not proven
 * restorable" — integrity false, no tables, zero counts — never
 * throw into the restore flow. The caller gates on
 * `validateRestoreCandidate` in `src/core/restoreValidation.ts`.
 *
 * This deliberately reuses the same read-only, own-connection
 * pattern as `checkSnapshotIntegrity` (snapshotIntegrity.ts): the
 * live WAL-mode database is never opened read-only while the app
 * writes to it, and the candidate is never opened for writing, so
 * inspecting it cannot change it.
 */
export function inspectRestoreCandidate(
  filePath: string,
): RestoreCandidateInfo {
  const empty: RestoreCandidateInfo = {
    integrityOk: false,
    tables: [],
    coreCounts: {},
  };
  let handle: InstanceType<typeof Database> | null = null;
  try {
    handle = new Database(filePath, { readonly: true, timeout: 5000 });
    const row = handle.prepare('PRAGMA integrity_check').get() as {
      integrity_check?: unknown;
    } | null;
    const integrityOk = isIntegrityOk(
      typeof row?.integrity_check === 'string'
        ? row.integrity_check
        : null,
    );
    const tableRows = handle
      .prepare(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      )
      .all() as Array<{ name?: unknown }>;
    const tables = tableRows
      .map((r) => (typeof r.name === 'string' ? r.name : ''))
      .filter((name) => name.length > 0);
    const coreCounts: Record<string, number> = {};
    for (const table of RESTORE_CORE_TABLES) {
      if (!tables.includes(table)) {
        coreCounts[table] = 0;
        continue;
      }
      try {
        const countRow = handle
          .prepare(`SELECT COUNT(*) AS n FROM "${table}"`)
          .get() as { n?: unknown } | null;
        const n = countRow?.n;
        coreCounts[table] =
          typeof n === 'number' && Number.isFinite(n) ? n : 0;
      } catch {
        coreCounts[table] = 0;
      }
    }
    return { integrityOk, tables, coreCounts };
  } catch (e) {
    console.warn('[RestoreValidation] candidate inspection failed:', e);
    return empty;
  } finally {
    try {
      handle?.close();
    } catch {
      /* already closed */
    }
  }
}
