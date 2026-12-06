// Regression tests for the prepared-statement cache (v2.7.93).
// The cache is the fix for the per-row ingest loops and checkout
// re-preparing the same SQL thousands of times (measured: 500-product
// ingest 6.9ms -> 1.5ms, 20 checkouts' SQL 1.16ms -> 0.35ms).
// Run with: npm test

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createStatementCache } from '../src/core/statementCache';

test('each distinct SQL string is prepared exactly once', () => {
  const prepared: string[] = [];
  const cache = createStatementCache((sql: string) => {
    prepared.push(sql);
    return { sql };
  });
  const a1 = cache('SELECT * FROM products WHERE barcode = ?');
  const a2 = cache('SELECT * FROM products WHERE barcode = ?');
  const b = cache('UPDATE products SET stock = ? WHERE id = ?');
  assert.equal(a1, a2, 'same SQL must return the identical statement object');
  assert.notEqual(a1, b, 'different SQL must return a different statement');
  assert.deepEqual(prepared, [
    'SELECT * FROM products WHERE barcode = ?',
    'UPDATE products SET stock = ? WHERE id = ?',
  ]);
});

test('cached statements stay usable across interleaved calls', () => {
  let calls = 0;
  const store = { value: 0 };
  const cache = createStatementCache((sql: string) => {
    calls++;
    return {
      sql,
      run: (v: number) => {
        store.value = v;
      },
      get: () => store.value,
    };
  });
  const insert = cache('INSERT INTO t VALUES (?)') as { run: (v: number) => void };
  const select = cache('SELECT v FROM t') as { get: () => number };
  insert.run(7);
  assert.equal(select.get(), 7);
  insert.run(9);
  assert.equal(select.get(), 9, 'reuse after another statement ran must still work');
  assert.equal(calls, 2, 'only two prepares for the whole sequence');
});

// Real better-sqlite3 behavior: a cached statement resets between uses
// and works inside transactions. Guarded: CI installs with
// --ignore-scripts, so the native binding is unavailable there and this
// part is skipped (the pure tests above carry the guarantee in CI).
test('real better-sqlite3: cached statements return correct results across reuse', async () => {
  // Guarded: CI installs with --ignore-scripts, so the native binding
  // is unavailable there — BOTH the import and the construction must
  // be inside the try (v2.7.93 put only the import inside, so the
  // missing binding threw at `new Database` and failed CI). The pure
  // tests above carry the guarantee in CI.
  let Database: any;
  let db: any;
  try {
    ({ default: Database } = await import('better-sqlite3'));
    db = new Database(':memory:');
  } catch {
    console.log('better-sqlite3 binding unavailable in this environment — skipping real-DB check');
    return;
  }
  try {
    db.exec('CREATE TABLE products (id INTEGER PRIMARY KEY, name TEXT, stock INTEGER)');
    const cache = createStatementCache((sql: string) => db.prepare(sql));
    const insert = cache('INSERT INTO products (name, stock) VALUES (?, ?)');
    const byId = cache('SELECT * FROM products WHERE id = ?');
    const setStock = cache('UPDATE products SET stock = ? WHERE id = ?');
    const all = cache('SELECT * FROM products');
    insert.run('Atta', 10);
    insert.run('Sugar', 5);
    // Interleaved reuse inside a transaction, like saveSale/upsertCloudSale.
    const tx = db.transaction(() => {
      setStock.run(8, 1);
      insert.run('Rice', 20);
    });
    tx();
    assert.equal((byId.get(1) as { stock: number }).stock, 8);
    assert.equal((all.all() as unknown[]).length, 3);
    assert.equal(cache('INSERT INTO products (name, stock) VALUES (?, ?)'), insert, 'same SQL, same statement');
  } finally {
    db.close();
  }
});
