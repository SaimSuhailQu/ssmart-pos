// Tests for src/utils/analyticsQueries.ts: bare-date range bucketing over
// mixed timestamp formats, and index usage. Run with: npm test
// (node --test, node:sqlite — built into Node 24, no native module:
// the CI test job installs with --ignore-scripts, so better-sqlite3's
// native binding is unavailable there).
//
// The key semantic: a day is the first 10 characters of the stored
// timestamp (the Daily Cash convention). A desktop-stamped sale at
// '2026-11-30 22:00:00' (UTC) therefore belongs to Nov 30 even though
// it is Dec 1 03:00 in PKT — exactly like Daily Cash buckets it. The
// old OR-of-three-predicates form counted it in Dec 1 as well; the
// range form does not. That alignment is intentional.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import {
  FINANCIALS_SQL,
  EXPENSES_TOTAL_SQL,
  trendQuery,
  dayRange,
  monthRange,
  yearRange,
  shiftMonthKey,
  addDays,
} from '../src/utils/analyticsQueries.ts';

function scratchDb(): DatabaseSync {
  const db = new DatabaseSync(':memory:');
  db.exec(`
    CREATE TABLE sales (id INTEGER PRIMARY KEY, total REAL, refund_amount REAL, timestamp TEXT);
    CREATE TABLE sale_items (id INTEGER PRIMARY KEY, sale_id INTEGER, product_id INTEGER, qty REAL, price REAL, returned_qty INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE products (id INTEGER PRIMARY KEY, cost_price REAL);
    CREATE TABLE expenses (id INTEGER PRIMARY KEY, amount REAL, timestamp TEXT);
    CREATE INDEX idx_sales_timestamp ON sales(timestamp);
    CREATE INDEX idx_sale_items_sale_id ON sale_items(sale_id);
  `);
  const addProduct = db.prepare('INSERT INTO products (id, cost_price) VALUES (?, ?)');
  addProduct.run(1, 100);
  addProduct.run(2, 50);
  addProduct.run(3, 10);
  addProduct.run(4, 70);
  addProduct.run(5, 20);
  const addSale = db.prepare('INSERT INTO sales (id, total, refund_amount, timestamp) VALUES (?, ?, ?, ?)');
  const addItem = db.prepare(
    'INSERT INTO sale_items (sale_id, product_id, qty, price, returned_qty) VALUES (?, ?, ?, ?, ?)',
  );
  // A: desktop space-separated UTC stamp, Nov 30 22:00 UTC (= Dec 1 03:00 PKT).
  addSale.run(1, 1000, 0, '2026-11-30 22:00:00');
  addItem.run(1, 1, 2, 500, 0);
  // B: phone local ISO stamp, Dec 1 03:00.
  addSale.run(2, 500, 0, '2026-12-01T03:00:00');
  addItem.run(2, 2, 1, 500, 0);
  // C: Z-suffixed ISO stamp, Nov 30 19:00 UTC (= Dec 1 00:00 PKT).
  addSale.run(3, 300, 0, '2026-11-30T19:00:00.000Z');
  addItem.run(3, 3, 1, 300, 0);
  // D: desktop stamp, Nov 30 daytime.
  addSale.run(4, 700, 0, '2026-11-30 10:00:00');
  addItem.run(4, 4, 1, 700, 0);
  // E: previous-day-of-month stamp, Nov 1.
  addSale.run(5, 100, 0, '2026-11-01T00:00:00');
  addItem.run(5, 5, 1, 100, 0);
  // F: no items at all — still counts revenue, zero cost.
  addSale.run(6, 250, 0, '2026-12-01 08:00:00');
  // G: item whose product row is gone — sale counts, cost 0.
  addSale.run(7, 400, 0, '2026-12-01 09:00:00');
  addItem.run(7, 999, 1, 400, 0);
  // H: partially returned line — cost counts unreturned qty only.
  addSale.run(8, 600, 0, '2026-12-01 10:00:00');
  addItem.run(8, 1, 4, 150, 1);
  const addExpense = db.prepare('INSERT INTO expenses (amount, timestamp) VALUES (?, ?)');
  addExpense.run(50, '2026-12-01 01:00:00');
  addExpense.run(25, '2026-11-30 20:00:00');
  return db;
}

test('dayRange buckets by timestamp prefix across mixed formats', () => {
  const db = scratchDb();
  // Dec 1 by prefix: B, F, G, H only. A and C are Nov-30 prefixes
  // despite being Dec 1 in PKT — the Daily Cash convention.
  const [s, e] = dayRange('2026-12-01');
  const row = db.prepare(FINANCIALS_SQL).get(s, e) as {
    revenue: number; refunds: number; orders: number; cost: number;
  };
  assert.equal(row.revenue, 500 + 250 + 400 + 600);
  assert.equal(row.orders, 4);
  // B cost 50, F 0, G 0 (product gone), H (4-1)*100 = 300.
  assert.equal(row.cost, 350);

  const [s30, e30] = dayRange('2026-11-30');
  const row30 = db.prepare(FINANCIALS_SQL).get(s30, e30) as typeof row;
  assert.equal(row30.revenue, 1000 + 300 + 700);
  assert.equal(row30.orders, 3);
  assert.equal(row30.cost, 200 + 10 + 70);
});

test('expenses use the same bare-date range', () => {
  const db = scratchDb();
  const [s, e] = dayRange('2026-12-01');
  assert.equal((db.prepare(EXPENSES_TOTAL_SQL).get(s, e) as { total: number }).total, 50);
  const [s30, e30] = dayRange('2026-11-30');
  assert.equal((db.prepare(EXPENSES_TOTAL_SQL).get(s30, e30) as { total: number }).total, 25);
});

test('monthRange and yearRange cover whole months/years, with rollover', () => {
  const db = scratchDb();
  const [ms, me] = monthRange('2026-11');
  const nov = db.prepare(FINANCIALS_SQL).get(ms, me) as { revenue: number; orders: number };
  assert.equal(nov.revenue, 1000 + 300 + 700 + 100);
  assert.equal(nov.orders, 4);
  assert.deepEqual(monthRange('2026-12'), ['2026-12-01', '2027-01-01']);
  assert.deepEqual(yearRange(2026), ['2026-01-01', '2027-01-01']);
  assert.equal(shiftMonthKey('2027-01', -1), '2026-12');
  assert.equal(shiftMonthKey('2026-11', -11), '2025-12');
  assert.equal(addDays('2026-12-31', 1), '2027-01-01');
  assert.equal(addDays('2026-03-01', -1), '2026-02-28');
});

test('trendQuery groups by prefix bucket with per-bucket expenses', () => {
  const db = scratchDb();
  const daily = db.prepare(trendQuery(10, 'date')).all('2026-11-01', '2026-11-01') as Array<{
    date: string; revenue: number; cost: number; expenses: number;
  }>;
  assert.deepEqual(daily.map((r) => r.date), ['2026-11-01', '2026-11-30', '2026-12-01']);
  assert.equal(daily[1].revenue, 2000);
  assert.equal(daily[1].expenses, 25);
  assert.equal(daily[2].revenue, 1750);
  assert.equal(daily[2].expenses, 50);
  assert.equal(daily[2].cost, 350);

  const monthly = db.prepare(trendQuery(7, 'month')).all('2026-01-01', '2026-01-01') as Array<{
    month: string; revenue: number;
  }>;
  assert.deepEqual(monthly.map((r) => [r.month, r.revenue]), [['2026-11', 2100], ['2026-12', 1750]]);
});

test('financials query uses the timestamp index (SEARCH, no SCAN)', () => {
  // The planner only prefers the index once the table is big enough
  // for a scan to cost more than a seek — seed 2,000 filler sales
  // across two years plus ANALYZE so sqlite_stat1 reflects reality,
  // mirroring the 20k-row measurement that motivated the rewrite.
  const db = scratchDb();
  const addSale = db.prepare('INSERT INTO sales (total, refund_amount, timestamp) VALUES (?, 0, ?)');
  // No transaction helper on DatabaseSync; 2,000 single inserts are
  // still fast enough for a test (~0.1 s).
  for (let i = 0; i < 2000; i++) {
    const day = 1 + (i % 28);
    const month = 1 + (Math.floor(i / 28) % 12);
    const year = 2025 + Math.floor(i / 336);
    addSale.run(100, `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')} 10:00:00`);
  }
  db.exec('ANALYZE');
  const [s, e] = dayRange('2026-12-01');
  const plan = db.prepare(`EXPLAIN QUERY PLAN ${FINANCIALS_SQL}`).all(s, e) as Array<{ detail: string }>;
  const text = plan.map((p) => p.detail).join(' ');
  assert.match(text, /SEARCH s USING INDEX idx_sales_timestamp/);
  assert.doesNotMatch(text, /SCAN s[^e]/);
});
