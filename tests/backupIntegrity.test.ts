import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { isIntegrityOk } from '../src/core/cloudBackup.ts';

/**
 * Backup integrity: the `PRAGMA integrity_check` predicate and the
 * wiring that refuses to keep or upload a snapshot that cannot prove
 * it is clean.
 *
 * The live check itself (`checkSnapshotIntegrity` in
 * `src/main/db/snapshotIntegrity.ts`) opens a database file with
 * better-sqlite3, which has no binding under `node --test` — so it
 * cannot execute here. What executes here is the decision the check
 * feeds (the pure predicate) plus source-text assertions that both
 * backup paths actually consult the check before trusting a file
 * (the repo's established pattern for un-importable modules, see
 * `dbInit.test.ts`). The end-to-end behaviour — a corrupt file is
 * discarded locally and refused for upload — is a laptop check, and
 * is listed as one in the release report.
 */

test('isIntegrityOk passes exactly the clean result', () => {
  assert.equal(isIntegrityOk('ok'), true);
  assert.equal(isIntegrityOk('OK'), true);
  assert.equal(isIntegrityOk('  ok\n'), true);
});

test('isIntegrityOk fails corruption findings, empties, and missing results', () => {
  assert.equal(isIntegrityOk('*** in database main ***'), false);
  assert.equal(isIntegrityOk('ok\n*** in database main ***'), false);
  assert.equal(isIntegrityOk(''), false);
  assert.equal(isIntegrityOk('   '), false);
  assert.equal(isIntegrityOk(null), false);
  assert.equal(isIntegrityOk(undefined), false);
});

test('snapshotIntegrity runs PRAGMA integrity_check on a read-only connection', () => {
  const source = readFileSync(
    new URL('../src/main/db/snapshotIntegrity.ts', import.meta.url),
    'utf8',
  );
  assert.match(source, /PRAGMA integrity_check/);
  assert.match(source, /readonly: true/);
  assert.match(source, /isIntegrityOk/);
});

test('createBackup checks the snapshot and discards it on failure', () => {
  const source = readFileSync(
    new URL('../src/main/db/backup.ts', import.meta.url),
    'utf8',
  );
  const backupAt = source.indexOf('await db.backup(file)');
  const checkAt = source.indexOf('checkSnapshotIntegrity(file)');
  const discardAt = source.indexOf('fs.unlinkSync(file)');
  const returnNullAt = source.indexOf('return null;', checkAt);
  assert.ok(backupAt !== -1 && checkAt > backupAt);
  assert.ok(discardAt !== -1 && discardAt > checkAt);
  assert.ok(returnNullAt !== -1 && returnNullAt > discardAt);
});

test('uploadBackupFile refuses a failed integrity check before any upload', () => {
  const source = readFileSync(
    new URL('../src/main/db/driveBackup.ts', import.meta.url),
    'utf8',
  );
  const checkAt = source.indexOf('checkSnapshotIntegrity(filePath)');
  const refuseAt = source.indexOf("'integrity-check-failed'", checkAt);
  const tokenAt = source.indexOf('getDriveAccessToken()');
  assert.ok(checkAt !== -1);
  assert.ok(refuseAt !== -1 && refuseAt > checkAt);
  // The gate runs before the token fetch: no network use for a file
  // that will not be uploaded.
  assert.ok(checkAt < tokenAt);
});
