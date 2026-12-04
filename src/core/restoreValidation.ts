/**
 * Pure pre-restore validation for a desktop backup file: decide
 * whether a candidate database file may replace the live database.
 * Kept dependency-free (no Electron, no better-sqlite3) so the rules
 * can be unit-tested under `node --test`; the inspector that opens
 * the file read-only and gathers the facts lives in
 * `src/main/db/restoreValidation.ts`.
 *
 * Schema version: this schema has no `PRAGMA user_version` — initDb
 * never sets one, and the schema evolves through probe migrations
 * (see src/db.ts). The schema check is therefore the core-table set
 * itself: a file missing a core table is not a database this app
 * built, whatever version it claims to be. That is the honest
 * version of "validate the schema version" for this codebase; do
 * not invent a version number the file does not carry.
 */

/** Tables whose presence + records prove a file is a shop database. */
export const RESTORE_CORE_TABLES = [
  'products',
  'sales',
  'customers',
  'customer_khata_entries',
] as const;

export type RestoreCoreTable = (typeof RESTORE_CORE_TABLES)[number];

/** Facts gathered from a candidate file, without touching the live DB. */
export interface RestoreCandidateInfo {
  /** `PRAGMA integrity_check` returned exactly `ok` on the file. */
  integrityOk: boolean;
  /** Table names present in the file (from sqlite_master). */
  tables: string[];
  /** Row counts per core table; absent tables count as 0. */
  coreCounts: Record<string, number>;
}

export type RestoreValidation =
  | { ok: true }
  | { ok: false; error: RestoreValidationError };

export type RestoreValidationError =
  | 'integrity-check-failed'
  | 'missing-core-table'
  | 'empty-backup';

/** Total records across the core tables in [info]. */
export function totalCoreRecords(info: RestoreCandidateInfo): number {
  return RESTORE_CORE_TABLES.reduce(
    (sum, table) => sum + (info.coreCounts[table] ?? 0),
    0,
  );
}

/**
 * Gate a restore candidate. Order matters: integrity first (a
 * corrupt file's table list and counts prove nothing), then schema
 * (every core table present), then non-empty core counts (a file
 * with no shop records would empty the shop). Any failure refuses
 * the restore with live data untouched.
 */
export function validateRestoreCandidate(
  info: RestoreCandidateInfo,
): RestoreValidation {
  if (!info.integrityOk) return { ok: false, error: 'integrity-check-failed' };
  for (const table of RESTORE_CORE_TABLES) {
    if (!info.tables.includes(table)) {
      return { ok: false, error: 'missing-core-table' };
    }
  }
  if (totalCoreRecords(info) === 0) {
    return { ok: false, error: 'empty-backup' };
  }
  return { ok: true };
}
