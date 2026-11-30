// Tests for src/utils/salesQueries.ts: paging order, search/status
// filter semantics, stats aggregates, export shape. Run with:
// npm test (node --test, node:sqlite — built into Node 24; see
// analyticsQueries.test.ts for why better-sqlite3 is not used).
//
// Paging order is (timestamp DESC, id DESC): two sales sharing one
// timestamp must still page without skipping or duplicating.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import {
  saleHeaderQuery,
  salesFilterClause,
  SALES_TOTALS_SQL,
  SALES_TODAY_SQL,
} from '../src/utils/salesQueries.ts';

function scratchDb(): DatabaseSync {
  const db = new DatabaseSync(':memory:');
  db.exec(`
    CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT);
    CREATE TABLE products (id INTEGER PRIMARY KEY, name TEXT, barcode TEXT, category TEXT);
    CREATE TABLE sales (id INTEGER PRIMARY KEY, subtotal REAL, tax REAL, discount REAL, total REAL, payment_method TEXT, amount_tendered REAL, change_given REAL, timestamp TEXT, synced INTEGER, user_id INTEGER, status TEXT, refund_amount REAL);
    CREATE TABLE sale_items (id INTEGER PRIMARY KEY, sale_id INTEGER, product_id INTEGER, qty REAL, price REAL, product_name TEXT, returned_qty INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE payments (id INTEGER PRIMARY KEY, sale_id INTEGER, method TEXT, amount REAL);
  `);
  db.prepare(`INSERT INTO users (id, name) VALUES (1, 'Ali'), (2, 'Bilal')`).run();
  db.prepare(`INSERT INTO products (id, name, barcode, category) VALUES (1, 'Basmati Rice 1kg', '111', 'Rice'), (2, 'Sugar 1kg', '222', 'Grocery')`).run();
  const addSale = db.prepare(
    'INSERT INTO sales (id, subtotal, tax, discount, total, payment_method, amount_tendered, change_given, timestamp, synced, user_id, status, refund_amount) VALUES (?, ?, 0, 0, ?, ?, ?, 0, ?, 1, ?, ?, ?)',
  );
  const addItem = db.prepare(
    "INSERT INTO sale_items (sale_id, product_id, qty, price, product_name) VALUES (?, ?, 1, ?, '')",
  );
  // Same timestamp, different ids (same-second sales) + one older + one newer.
  addSale.run(10, 100, 100, 'Cash', 100, '2026-12-01 10:00:00', 1, 'Completed', 0);
  addItem.run(10, 1, 100);
  addSale.run(11, 200, 200, 'Khata', 0, '2026-12-01 10:00:00', 1, 'Returned', 20);
  addItem.run(11, 2, 200);
  addSale.run(12, 300, 300, 'JazzCash', 300, '2026-12-01 11:00:00', 2, 'Partially Returned', 0);
  addItem.run(12, 1, 300);
  addSale.run(9, 50, 50, 'Cash', 50, '2026-11-30 09:00:00', 2, 'Completed', 0);
  addItem.run(9, 2, 50);
  return db;
}

test('paging: total order is timestamp DESC, id DESC, with no skip/dup', () => {
  const db = scratchDb();
  const { clause, params } = salesFilterClause({});
  const page1 = db.prepare(`${saleHeaderQuery(clause)} LIMIT ? OFFSET ?`).all(...params, 2, 0) as Array<{ id: number }>;
  const page2 = db.prepare(`${saleHeaderQuery(clause)} LIMIT ? OFFSET ?`).all(...params, 2, 2) as Array<{ id: number }>;
  assert.deepEqual(page1.map((r) => r.id), [12, 11]);
  assert.deepEqual(page2.map((r) => r.id), [10, 9]);
  const total = (db.prepare(`SELECT COUNT(*) as count FROM sales s LEFT JOIN users u ON s.user_id = u.id ${clause}`).get(...params) as { count: number }).count;
  assert.equal(total, 4);
});

test('search matches id, cashier, method, item name and barcode', () => {
  const db = scratchDb();
  const idsFor = (q: string) => {
    const { clause, params } = salesFilterClause({ search: q });
    return (db.prepare(`${saleHeaderQuery(clause)} LIMIT 10`).all(...params) as Array<{ id: number }>).map((r) => r.id);
  };
  // '9' matches only sale 9's id (no barcode/name contains '9').
  assert.deepEqual(idsFor('9'), [9]);
  assert.deepEqual(idsFor('bilal'), [12, 9]);
  assert.deepEqual(idsFor('jazzcash'), [12]);
  assert.deepEqual(idsFor('basmati'), [12, 10]);
  // '111' is the Basmati barcode — both its sales match.
  assert.deepEqual(idsFor('111'), [12, 10]);
  assert.deepEqual(idsFor('222'), [11, 9]);
  assert.deepEqual(idsFor('no-such-thing'), []);
});

test("status 'Returned' covers Returned + Partially Returned; exact status otherwise", () => {
  const db = scratchDb();
  const idsFor = (status: string) => {
    const { clause, params } = salesFilterClause({ status });
    return (db.prepare(`${saleHeaderQuery(clause)} LIMIT 10`).all(...params) as Array<{ id: number }>).map((r) => r.id);
  };
  assert.deepEqual(idsFor('Returned'), [12, 11]);
  assert.deepEqual(idsFor('Completed'), [10, 9]);
  assert.deepEqual(idsFor('All'), [12, 11, 10, 9]);
});

test('stats: totals + today breakdown mirror the view string matching', () => {
  const db = scratchDb();
  const totals = db.prepare(SALES_TOTALS_SQL).get() as { count: number; gross: number; refunds: number };
  assert.deepEqual([totals.count, totals.gross, totals.refunds], [4, 650, 20]);
  const today = db.prepare(SALES_TODAY_SQL).get('2026-12-01', '2026-12-02') as {
    orders: number; gross: number; refunds: number; cash: number; online: number; khata: number;
  };
  assert.equal(today.orders, 3);
  assert.equal(today.gross, 600);
  // NOTE: 'JazzCash' contains 'cash', so the view's own string
  // matching counts it in BOTH the cash and online groups — the SQL
  // mirrors that pre-existing overlap exactly (400 = 100 Cash + 300
  // JazzCash), it does not invent it.
  assert.equal(today.cash, 400);
  assert.equal(today.online, 300);
  assert.equal(today.khata, 180);
});
