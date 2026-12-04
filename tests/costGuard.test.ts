// Unit tests for src/utils/costGuard.ts (Phase 5 PO cost-price &
// margin-erosion guard, mirroring the phone's cost_guard.dart).
// Run with: npm test (node --test, no extra deps).

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  weightedAverageCost,
  isCostChanged,
  isMarginEroded,
  buildCostGuardOffer,
} from '../src/utils/costGuard';
import type { Product } from '../src/types';

const product = (over: Partial<Product> = {}): Product => ({
  id: 1,
  name: 'Coca Cola',
  barcode: '111',
  price: 200,
  stock: 40,
  category: 'General',
  cost_price: 120,
  ...over,
});

test('weighted average blends old and new stock', () => {
  // (40 x 120 + 10 x 150) / 50 = 126
  assert.equal(weightedAverageCost(40, 120, 10, 150), 126);
});

test('zero old stock returns the new unit cost (no divide by zero)', () => {
  assert.equal(weightedAverageCost(0, 120, 10, 150), 150);
});

test('zero received qty returns the old cost', () => {
  assert.equal(weightedAverageCost(40, 120, 0, 150), 120);
});

test('zero stock and zero qty returns the old cost, no crash', () => {
  assert.equal(weightedAverageCost(0, 120, 0, 150), 120);
});

test('unchanged cost stays unchanged', () => {
  assert.equal(weightedAverageCost(40, 120, 10, 120), 120);
});

test('costChanged ignores float dust', () => {
  assert.equal(isCostChanged(120, 120), false);
  assert.equal(isCostChanged(120, 120.004), false);
  assert.equal(isCostChanged(120, 121), true);
});

test('margin erosion: price == cost and price < cost erode, price > cost does not', () => {
  assert.equal(isMarginEroded(150, 150), true);
  assert.equal(isMarginEroded(140, 150), true);
  assert.equal(isMarginEroded(151, 150), false);
});

test('offer built for a changed cost, with the weighted average', () => {
  const offer = buildCostGuardOffer({
    product: product(),
    receivedQty: 10,
    newUnitCost: 150,
  });
  assert.ok(offer);
  assert.equal(offer.weightedCost, 126);
  assert.equal(offer.eroded, false);
});

test('no offer when the cost is unchanged', () => {
  assert.equal(
    buildCostGuardOffer({ product: product(), receivedQty: 10, newUnitCost: 120 }),
    null,
  );
});

test('no offer for zero received qty', () => {
  assert.equal(
    buildCostGuardOffer({ product: product(), receivedQty: 0, newUnitCost: 150 }),
    null,
  );
});

test('eroded offer flagged when the selling price is at/below the weighted cost', () => {
  const offer = buildCostGuardOffer({
    product: product({ price: 120 }),
    receivedQty: 10,
    newUnitCost: 150,
  });
  assert.ok(offer);
  assert.equal(offer.eroded, true);
});

test('oldStockOverride uses pre-receive stock for Received POs', () => {
  // Stock already includes the 10 received units (40 + 10 = 50);
  // the average must still blend 40 @ 120 + 10 @ 150 = 126.
  const offer = buildCostGuardOffer({
    product: product({ stock: 50 }),
    receivedQty: 10,
    newUnitCost: 150,
    oldStockOverride: 40,
  });
  assert.ok(offer);
  assert.equal(offer.weightedCost, 126);
});
