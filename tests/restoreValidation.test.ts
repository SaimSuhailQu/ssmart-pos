import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  RESTORE_CORE_TABLES,
  totalCoreRecords,
  validateRestoreCandidate,
  type RestoreCandidateInfo,
} from '../src/core/restoreValidation.ts';

/**
 * Phase 4, item 2: the pre-restore gate for desktop local backups.
 * The pure decision (validateRestoreCandidate) executes here. The
 * file inspector (inspectRestoreCandidate) opens a database file
 * with better-sqlite3, which has no binding under `node --test` —
 * so, following the repo's established pattern (see
 * backupIntegrity.test.ts), source-text assertions pin that
 * restoreBackup consults the inspector + gate before the safety
 * backup and before the swap. The end-to-end behaviour — a corrupt,
 * wrong-schema, or empty file is refused with live data untouched,
 * and a safety backup is taken first for a valid file — is a laptop
 * check, listed as one in the release report.
 */

const coreCounts = (
  overrides: Partial<Record<string, number>> = {},
): Record<string, number> => ({
  products: 3,
  sales: 10,
  customers: 2,
  customer_khata_entries: 5,
  ...overrides,
});

const info = (overrides: Partial<RestoreCandidateInfo> = {}): RestoreCandidateInfo => ({
  integrityOk: true,
  tables: [...RESTORE_CORE_TABLES],
  coreCounts: coreCounts(),
  ...overrides,
});

test('valid candidate passes', () => {
  assert.deepEqual(validateRestoreCandidate(info()), { ok: true });
});

test('failed integrity check refuses, whatever the tables say', () => {
  assert.deepEqual(validateRestoreCandidate(info({ integrityOk: false })), {
    ok: false,
    error: 'integrity-check-failed',
  });
});

test('missing core table refuses (the schema check)', () => {
  assert.deepEqual(
    validateRestoreCandidate(
      info({ tables: ['products', 'sales', 'customers'] }),
    ),
    { ok: false, error: 'missing-core-table' },
  );
});

test('all core counts zero refuses as an empty backup', () => {
  assert.deepEqual(
    validateRestoreCandidate(
      info({
        coreCounts: coreCounts({
          products: 0,
          sales: 0,
          customers: 0,
          customer_khata_entries: 0,
        }),
      }),
    ),
    { ok: false, error: 'empty-backup' },
  );
});

test('records in only one core table are enough', () => {
  assert.deepEqual(
    validateRestoreCandidate(
      info({
        coreCounts: coreCounts({
          products: 0,
          sales: 1,
          customers: 0,
          customer_khata_entries: 0,
        }),
      }),
    ),
    { ok: true },
  );
});

test('absent tables count as zero in the total', () => {
  assert.equal(totalCoreRecords(info({ coreCounts: {} })), 0);
  assert.equal(
    totalCoreRecords(info({ coreCounts: { sales: 4 } })),
    4,
  );
});

test('core table set covers the shop record tables', () => {
  assert.deepEqual([...RESTORE_CORE_TABLES], [
    'products',
    'sales',
    'customers',
    'customer_khata_entries',
  ]);
});

test('restoreBackup validates the candidate before the safety backup and the swap', () => {
  const source = readFileSync(
    new URL('../src/main/db/backup.ts', import.meta.url),
    'utf8',
  );
  const inspectAt = source.indexOf('inspectRestoreCandidate(src)');
  const validateAt = source.indexOf(
    'validateRestoreCandidate(inspectRestoreCandidate(src))',
  );
  const safetyAt = source.indexOf("createBackup('pre-restore')");
  const swapAt = source.indexOf('fs.copyFileSync(src, tmp)');
  assert.ok(inspectAt !== -1 && validateAt !== -1);
  // The gate is one nested call: validate wraps inspect, so the
  // validate call starts just before the inspect call inside it.
  assert.ok(inspectAt > validateAt && inspectAt - validateAt < 40);
  // Validation runs before any write: before the safety backup
  // (which writes a file) and long before the swap.
  assert.ok(safetyAt > validateAt);
  assert.ok(swapAt > safetyAt);
  assert.match(source, /restore-validation-/);
});

test('inspector runs integrity_check on a read-only connection and counts core tables', () => {
  const source = readFileSync(
    new URL('../src/main/db/restoreValidation.ts', import.meta.url),
    'utf8',
  );
  assert.match(source, /PRAGMA integrity_check/);
  assert.match(source, /readonly: true/);
  assert.match(source, /sqlite_master/);
  assert.match(source, /COUNT\(\*\)/);
  assert.match(source, /isIntegrityOk/);
  assert.match(source, /validateRestoreCandidate/);
});
