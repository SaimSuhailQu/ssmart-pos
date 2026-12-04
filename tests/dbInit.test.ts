// Regression test for the fresh-database init path (v2.7.5).
// initDb() runs its schema SQL in order against a brand-new database
// file. v2.7.4 broke that path: the opening exec block created
// idx_sales_user on sales(user_id) before the column existed, so the
// whole block threw, the settings table and most indexes were never
// created, and the migrations after it never ran (fresh installs and
// test-profile databases started broken).
//
// This test replays initDb's own SQL statements, in file order,
// against an empty :memory: database — no Electron, no live data.
// Uses node:sqlite (built into Node 24): the CI test job installs
// with --ignore-scripts, so better-sqlite3's native binding is
// unavailable there.
// It cannot import src/db.ts (Electron import), so it extracts the
// db.exec(...) string literals from the initDb body. ALTER statements
// that target an already-present column are ignored, mimicking the
// probe guards in the real code.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import { DatabaseSync } from 'node:sqlite';

function initDbSqlStatements(): string[] {
  const src = fs.readFileSync(new URL('../src/db.ts', import.meta.url), 'utf8');
  const start = src.indexOf('export function initDb() {');
  const end = src.indexOf('\n// Data Access Methods', start);
  assert.ok(start >= 0 && end > start, 'initDb body markers not found');
  const body = src.slice(start, end);
  const re = /db\.exec\(\s*(?:`([\s\S]*?)`|"((?:[^"\\]|\\.)*)"|'([^']*)')\s*\)/g;
  const statements: string[] = [];
  for (const m of body.matchAll(re)) {
    statements.push(m[1] ?? m[2] ?? m[3] ?? '');
  }
  assert.ok(statements.length >= 10, `too few exec statements extracted: ${statements.length}`);
  // The late-index block (v2.7.5) holds its statements in a
  // `lateIndexes` array executed by a loop at the end of initDb, not
  // in db.exec(...) literals. Replay those strings last, as the real
  // code does.
  const lateMatch = body.match(/const lateIndexes = \[([\s\S]*?)\];/);
  if (lateMatch) {
    for (const m of lateMatch[1].matchAll(/'([^']*)'/g)) {
      statements.push(m[1]);
    }
  }
  return statements;
}

function columnNames(db: DatabaseSync, table: string): string[] {
  return (db.prepare(`PRAGMA table_info(${table})`).all() as Array<{ name: string }>).map((c) => c.name);
}

function indexNames(db: DatabaseSync): string[] {
  return (db.prepare(`SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'`).all() as Array<{ name: string }>).map((r) => r.name);
}

test('fresh-database init: opening exec block completes without throwing', () => {
  const statements = initDbSqlStatements();
  const db = new DatabaseSync(':memory:');
  // The P0-1 regression: this single call used to throw
  // "no such column: user_id" on a fresh database.
  assert.doesNotThrow(() => db.exec(statements[0]));
  assert.ok(columnNames(db, 'sales').includes('user_id') === false, 'base sales table has no user_id yet');
  assert.ok(indexNames(db).includes('idx_sales_timestamp'));
  // The settings table lives in the same block, after the indexes.
  const tables = (db.prepare(`SELECT name FROM sqlite_master WHERE type='table'`).all() as Array<{ name: string }>).map((r) => r.name);
  assert.ok(tables.includes('settings'), 'settings table created by the opening block');
});

test('fresh-database init: full statement replay creates the whole schema', () => {
  const statements = initDbSqlStatements();
  const db = new DatabaseSync(':memory:');
  for (const sql of statements) {
    try {
      db.exec(sql);
    } catch (err) {
      // The real code probes for each column first; replaying every
      // ALTER unconditionally re-adds existing columns. Only
      // duplicate-column noise is ignorable here.
      if (!String((err as Error).message).includes('duplicate column name')) throw err;
    }
  }
  const salesCols = columnNames(db, 'sales');
  assert.ok(salesCols.includes('user_id'), 'user_id migration applied');
  assert.ok(salesCols.includes('status'), 'status migration applied');
  assert.ok(salesCols.includes('refund_amount'), 'refund_amount migration applied');
  const itemCols = columnNames(db, 'sale_items');
  assert.ok(itemCols.includes('product_name'), 'product_name migration applied');
  assert.ok(itemCols.includes('returned_qty'), 'returned_qty migration applied (v2.7.5)');
  assert.ok(columnNames(db, 'customers').includes('updated_at'));
  assert.ok(columnNames(db, 'customers').includes('balance'));

  const indexes = indexNames(db);
  for (const expected of [
    'idx_sales_user',
    'idx_sales_status',
    'idx_sales_timestamp',
    'idx_sales_ts_status',
    'idx_purchase_orders_vendor_status',
    'idx_cke_customer_ts',
    'idx_vendor_payments_vendor_ts',
    'idx_vendor_order_entries_vendor_ts',
    'idx_purchase_orders_ts',
    'idx_vendors_name_lower',
    'idx_shifts_user_clockout',
    'idx_sale_items_sale_id',
    'idx_payments_sale_id',
    'idx_cke_sync_id',
  ]) {
    assert.ok(indexes.includes(expected), `missing index ${expected}`);
  }

  // Second full replay (existing database): idempotent, no throw
  // beyond duplicate-column noise.
  for (const sql of statements) {
    try {
      db.exec(sql);
    } catch (err) {
      if (!String((err as Error).message).includes('duplicate column name')) throw err;
    }
  }
});
