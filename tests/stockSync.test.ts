// Stock delta sync: the phone decrements stock atomically (a
// runTransaction on products/<id>/stock), but the desktop used to
// push the whole product row absolutely through pushDelta's
// once-learned cloud hashes — a desktop push landing after a phone
// sale overwrote the cloud stock with the desktop's stale value and
// the phone sale vanished (see src/core/stockSync.ts for the exact
// interleaving). These tests drive the PURE decision helpers
// (src/core/stockSync.ts) through a two-device + cloud simulator —
// the engine itself needs Electron/Firebase, so, like
// syncSimulation.test.ts, the composition is tested here and the
// engine wiring is verified by tsc + the live sync. Run with:
// npm test

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  decideIngestStock,
  planProductPush,
  type StockProductRow,
} from '../src/core/stockSync.ts';

function row(
  id: number,
  stock: number,
  price = 100,
  name = 'Sugar 1kg',
): StockProductRow {
  return {
    id,
    name,
    barcode: `BC-${id}`,
    price,
    stock,
    category: 'General',
    cost_price: 80,
  };
}

type Cloud = Map<string, StockProductRow>;

/** One desktop: a local SQLite row set, a baseline map, admin sets. */
class Desktop {
  rows = new Map<string, StockProductRow>();
  baselines = new Map<string, number>();
  adminSets = new Set<number>();

  constructor(initial: StockProductRow[]) {
    for (const r of initial) this.rows.set(String(r.id), { ...r });
  }

  /** Local delta move: a sale (-), a return / PO receipt (+). */
  moveStock(id: number, delta: number): void {
    const r = this.rows.get(String(id));
    assert.ok(r, `desktop has product ${id}`);
    r.stock = Math.max(0, r.stock + delta);
  }

  /** Admin recount: sets the counted stock absolutely. */
  adminSetStock(id: number, stock: number): void {
    const r = this.rows.get(String(id));
    assert.ok(r, `desktop has product ${id}`);
    r.stock = stock;
    this.adminSets.add(id);
  }

  editPrice(id: number, price: number): void {
    const r = this.rows.get(String(id));
    assert.ok(r, `desktop has product ${id}`);
    r.price = price;
  }

  /** Ingest: adopt cloud rows through decideIngestStock. */
  ingest(cloud: Cloud): void {
    for (const [key, cloudRow] of cloud) {
      const local = this.rows.get(key);
      if (!local) {
        this.rows.set(key, { ...cloudRow });
        this.baselines.set(key, cloudRow.stock);
        continue;
      }
      const decided = decideIngestStock(
        cloudRow.stock,
        local.stock,
        this.baselines.get(key) ?? null,
      );
      local.stock = decided.stock;
      local.name = cloudRow.name;
      local.barcode = cloudRow.barcode;
      local.price = cloudRow.price;
      local.category = cloudRow.category;
      local.cost_price = cloudRow.cost_price;
      this.baselines.set(key, decided.baseline);
    }
  }

  /** Push: apply each plan to the cloud, then advance baselines. */
  push(cloud: Cloud): void {
    const pending = new Map<string, number>();
    for (const local of this.rows.values()) {
      const key = String(local.id);
      const plan = planProductPush(
        { ...local },
        cloud.get(key) ? { ...cloud.get(key)! } : null,
        this.baselines.get(key) ?? null,
        this.adminSets.has(local.id),
      );
      const target = cloud.get(key);
      if (plan.stockOp.kind === 'increment') {
        assert.ok(target, 'increment needs a cloud row');
        target.stock += plan.stockOp.delta;
      } else if (plan.stockOp.kind === 'absolute') {
        if (target) target.stock = plan.stockOp.stock;
        else cloud.set(key, { ...local, stock: plan.stockOp.stock });
      }
      if (plan.fields !== null && target) {
        Object.assign(target, plan.fields);
      }
      if (plan.newBaseline !== null) pending.set(key, plan.newBaseline);
    }
    this.adminSets.clear();
    for (const [key, baseline] of pending) this.baselines.set(key, baseline);
  }
}

/** The phone's atomic stock move: read-modify-write as one step. */
function phoneSell(cloud: Cloud, id: number, qty: number): void {
  const r = cloud.get(String(id));
  assert.ok(r, `cloud has product ${id}`);
  r.stock = Math.max(0, r.stock - qty);
}

test('losing interleaving: phone sale + desktop sale both land', () => {
  const cloud: Cloud = new Map([['5', row(5, 10)]]);
  const desktop = new Desktop([row(5, 10)]);
  desktop.ingest(cloud); // baseline 10, both sides agree
  phoneSell(cloud, 5, 3); // 10 -> 7, atomically
  desktop.moveStock(5, -2); // SQLite 10 -> 8
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 5, '10 - 3 - 2 = 5, not 8');
});

test('metadata-only push never rewrites a stale stock', () => {
  const cloud: Cloud = new Map([['5', row(5, 10)]]);
  const desktop = new Desktop([row(5, 10)]);
  desktop.ingest(cloud);
  phoneSell(cloud, 5, 3); // cloud 7
  desktop.editPrice(5, 120); // local stock still 10 (stale), no sale
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 7, 'price edit must not clobber the phone sale');
  assert.equal(cloud.get('5')!.price, 120);
  desktop.ingest(cloud); // adopts 7
  assert.equal(desktop.rows.get('5')!.stock, 7);
  assert.equal(desktop.baselines.get('5'), 7);
});

test('admin recount pushes absolutely', () => {
  const cloud: Cloud = new Map([['5', row(5, 10)]]);
  const desktop = new Desktop([row(5, 10)]);
  desktop.ingest(cloud);
  phoneSell(cloud, 5, 3); // cloud 7
  desktop.adminSetStock(5, 50); // recount: the count IS 50
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 50);
});

test('admin recount then a sale pushes the post-sale count', () => {
  const cloud: Cloud = new Map([['5', row(5, 10)]]);
  const desktop = new Desktop([row(5, 10)]);
  desktop.ingest(cloud);
  desktop.adminSetStock(5, 50);
  desktop.moveStock(5, -2);
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 48);
});

test('unknown baseline omits stock until ingest re-baselines', () => {
  const cloud: Cloud = new Map([['5', row(5, 7)]]);
  const desktop = new Desktop([row(5, 8)]); // stale local, no baseline
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 7, 'unproven stock is omitted, not pushed');
  desktop.ingest(cloud); // adopts 7, baseline 7
  desktop.moveStock(5, -2); // local 5
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 5);
});

test('ingest preserves an unsynced local movement, push then applies it', () => {
  const cloud: Cloud = new Map([['5', row(5, 10)]]);
  const desktop = new Desktop([row(5, 10)]);
  desktop.ingest(cloud); // baseline 10
  desktop.moveStock(5, -2); // local 8, not yet pushed
  phoneSell(cloud, 5, 3); // cloud 7
  desktop.ingest(cloud); // must NOT adopt 7 over the unsynced 8
  assert.equal(desktop.rows.get('5')!.stock, 8);
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 5, '7 - 2 = 5');
});

test('return / PO receipt increments compose with a phone sale', () => {
  const cloud: Cloud = new Map([['5', row(5, 10)]]);
  const desktop = new Desktop([row(5, 10)]);
  desktop.ingest(cloud);
  phoneSell(cloud, 5, 4); // cloud 6
  desktop.moveStock(5, 5); // PO receipt +5 -> local 15
  desktop.push(cloud);
  assert.equal(cloud.get('5')!.stock, 11, '6 + 5 = 11');
});

test('new product pushes absolutely and baselines', () => {
  const cloud: Cloud = new Map();
  const desktop = new Desktop([row(9, 25)]);
  desktop.push(cloud);
  assert.equal(cloud.get('9')!.stock, 25);
  assert.equal(desktop.baselines.get('9'), 25);
  desktop.moveStock(9, -5);
  desktop.push(cloud);
  assert.equal(cloud.get('9')!.stock, 20, 'later moves are deltas');
});

test('planProductPush: zero delta omits stock, metadata diff only', () => {
  const plan = planProductPush(row(5, 10, 120), row(5, 10, 100), 10, false);
  assert.equal(plan.stockOp.kind, 'omit');
  assert.deepEqual(plan.fields, { price: 120 });
  assert.equal(plan.newBaseline, null);
});

test('planProductPush: increment carries the signed delta', () => {
  const plan = planProductPush(row(5, 8), row(5, 7), 10, false);
  assert.deepEqual(plan.stockOp, { kind: 'increment', delta: -2 });
  assert.equal(plan.newBaseline, 8);
});

test('decideIngestStock: adopt, preserve, and unknown-baseline rules', () => {
  // Local agrees with baseline: adopt the cloud stock.
  assert.deepEqual(decideIngestStock(7, 10, 10), { stock: 7, baseline: 7 });
  // Local moved since baseline: preserve the local stock.
  assert.deepEqual(decideIngestStock(7, 8, 10), { stock: 8, baseline: 10 });
  // No baseline: adopt (restart / first-run ingest-first order).
  assert.deepEqual(decideIngestStock(7, 8, null), { stock: 7, baseline: 7 });
});
