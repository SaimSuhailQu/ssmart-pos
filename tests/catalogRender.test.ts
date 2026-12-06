// Catalog render-cost helpers: the visible window stays bounded no
// matter how big the catalog is, categories derive the same way, and
// an unchanged reload compares equal so the previous array identity is
// kept and the grid memos hold (no card re-renders, no category
// recompute) on cart taps and no-op sync ingests. Run with: npm test

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  deriveCategories,
  filterProductsByCategory,
  pageProducts,
  sameProductList,
} from '../src/core/catalog.ts';
import type { Product } from '../src/types.ts';

function product(id: number, overrides: Partial<Product> = {}): Product {
  return {
    id,
    name: `Product ${id}`,
    barcode: `BC${id}`,
    price: 100 + id,
    stock: 10,
    category: id % 2 === 0 ? 'Snacks' : 'Drinks',
    cost_price: 50,
    ...overrides,
  };
}

function bigCatalog(n: number): Product[] {
  const rows: Product[] = [];
  for (let i = 1; i <= n; i++) rows.push(product(i));
  return rows;
}

test('a 2000-product catalog renders a bounded window of rows', () => {
  const all = bigCatalog(2000);
  const filtered = filterProductsByCategory(all, 'All');
  assert.equal(filtered.length, 2000);
  assert.equal(pageProducts(filtered, 48).length, 48);
  assert.equal(pageProducts(filtered, 96).length, 96);
  // The window is the first rows in catalog order, unchanged content.
  assert.deepEqual(
    pageProducts(filtered, 48).map((p) => p.id),
    all.slice(0, 48).map((p) => p.id),
  );
});

test('category filter narrows before windowing', () => {
  const all = bigCatalog(2000);
  const snacks = filterProductsByCategory(all, 'Snacks');
  assert.equal(snacks.length, 1000);
  assert.ok(snacks.every((p) => p.category === 'Snacks'));
  assert.equal(pageProducts(snacks, 48).length, 48);
});

test('categories are deduped, sorted, All first', () => {
  const rows = [
    product(1, { category: 'Snacks' }),
    product(2, { category: 'Drinks' }),
    product(3, { category: 'Snacks' }),
    product(4, { category: 'Groceries' }),
  ];
  assert.deepEqual(deriveCategories(rows), ['All', 'Drinks', 'Groceries', 'Snacks']);
  assert.deepEqual(deriveCategories([]), ['All']);
});

test('filtering All returns the same array identity for memos', () => {
  const all = bigCatalog(50);
  assert.equal(filterProductsByCategory(all, 'All'), all);
});

test('an identical reload compares equal despite a fresh array identity', () => {
  const prev = bigCatalog(2000);
  const reloaded = prev.map((p) => ({ ...p }));
  assert.notEqual(reloaded, prev);
  assert.equal(sameProductList(prev, reloaded), true);
});

test('any rendered-field change compares unequal', () => {
  const prev = bigCatalog(200);
  const stockChanged = prev.map((p) => ({ ...p }));
  stockChanged[199] = { ...stockChanged[199], stock: 0 };
  assert.equal(sameProductList(prev, stockChanged), false);

  const priceChanged = prev.map((p) => ({ ...p }));
  priceChanged[0] = { ...priceChanged[0], price: 999 };
  assert.equal(sameProductList(prev, priceChanged), false);

  const renamed = prev.map((p) => ({ ...p }));
  renamed[5] = { ...renamed[5], name: 'Renamed' };
  assert.equal(sameProductList(prev, renamed), false);

  const recategorized = prev.map((p) => ({ ...p }));
  recategorized[5] = { ...recategorized[5], category: 'Other' };
  assert.equal(sameProductList(prev, recategorized), false);
});

test('length and order changes compare unequal', () => {
  const prev = bigCatalog(10);
  assert.equal(sameProductList(prev, bigCatalog(11)), false);
  assert.equal(sameProductList(prev, [...prev].reverse()), false);
  assert.equal(sameProductList([], []), true);
});
