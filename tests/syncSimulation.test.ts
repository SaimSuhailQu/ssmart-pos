// Sync simulation: two devices + a cloud, driven ONLY by the pure
// decision helpers in src/core/customerSync.ts. This tests the
// composition of the rules (ingest-before-push, tie handling, server
// stamps, tombstones), not the Firebase engine — the engine is
// verified by the desktop's live sync + CI. Run with: npm test
//
// The simulator's rules mirror src/syncEngine.ts exactly:
//   ingest: adopt a cloud row when shouldApplyCloudCustomer says so
//   push:   upload a local row when shouldPushCustomerRow says so AND
//           its content (ignoring `updated_at`) differs from the cloud
//   stamp:  a pushed row's cloud `updated_at` is SERVER time (the sync
//           cycle's server clock), never the pushing device's clock
//   delete: a tombstoned key is never pushed and deletes the local row

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  isRealCustomerPhone,
  parseCloudUpdatedAt,
  shouldApplyCloudCustomer,
  shouldPushCustomerRow,
  withoutUpdatedAt,
} from '../src/core/customerSync.ts';

type Row = { id: number; name: string; phone: string; balance: number; updated_at: number };

function row(id: number, name: string, balance: number, at: number): Row {
  return { id, name, phone: '0', balance, updated_at: at };
}

function sameContent(a: Row, b: Row): boolean {
  const sa = JSON.stringify(withoutUpdatedAt({ ...a }));
  const sb = JSON.stringify(withoutUpdatedAt({ ...b }));
  return sa === sb;
}

class Device {
  rows = new Map<number, Row>();
  name: string;
  clockSkewMs: number;
  constructor(name: string, clockSkewMs: number = 0) {
    this.name = name;
    this.clockSkewMs = clockSkewMs;
  }
  now(serverTime: number): number {
    return serverTime + this.clockSkewMs;
  }
  edit(id: number, name: string, balance: number, serverTime: number): void {
    const prev = this.rows.get(id);
    this.rows.set(id, row(id, name, balance, prev ? Math.max(prev.updated_at + 1, this.now(serverTime)) : this.now(serverTime)));
  }
  delete(id: number): void {
    this.rows.delete(id);
  }
}

class Cloud {
  rows = new Map<number, Row>();
  tombstones = new Set<number>();
}

/** One full sync cycle for a device: ingest first, then push. */
function syncCycle(device: Device, cloud: Cloud, serverTime: number): void {
  // Ingest: cloud-first. Tombstones delete local rows outright.
  for (const key of [...device.rows.keys()]) {
    if (cloud.tombstones.has(key)) device.rows.delete(key);
  }
  for (const [key, cloudRow] of cloud.rows) {
    if (cloud.tombstones.has(key)) continue;
    const local = device.rows.get(key);
    if (shouldApplyCloudCustomer(local?.updated_at, parseCloudUpdatedAt(cloudRow.updated_at))) {
      device.rows.set(key, { ...cloudRow });
    }
  }
  // Push: content that differs, stamped with SERVER time. After a
  // successful push the device adopts the server stamp for the rows
  // it pushed (the real engine re-reads them) — without this, a fast
  // device clock keeps re-asserting stale content forever.
  for (const [key, localRow] of device.rows) {
    if (cloud.tombstones.has(key)) continue;
    const cloudRow = cloud.rows.get(key);
    if (cloudRow && !shouldPushCustomerRow(localRow.updated_at, parseCloudUpdatedAt(cloudRow.updated_at))) continue;
    if (cloudRow && sameContent(localRow, cloudRow)) continue;
    cloud.rows.set(key, { ...localRow, updated_at: serverTime });
    device.rows.set(key, { ...localRow, updated_at: serverTime });
  }
}

test('sequential edits converge, nothing is lost', () => {
  const cloud = new Cloud();
  const phone = new Device('phone');
  const laptop = new Device('laptop');
  phone.rows.set(1, row(1, 'Nayar', 640, 100));
  cloud.rows.set(1, row(1, 'Nayar', 640, 100));

  phone.edit(1, 'Nayar Anti', 700, 150);
  syncCycle(phone, cloud, 150);
  syncCycle(laptop, cloud, 160);
  assert.equal(laptop.rows.get(1)?.name, 'Nayar Anti');
  assert.equal(laptop.rows.get(1)?.balance, 700);

  laptop.edit(1, 'Nayar Anti', 640, 200);
  syncCycle(laptop, cloud, 200);
  syncCycle(phone, cloud, 210);
  assert.equal(phone.rows.get(1)?.balance, 640);
  assert.equal(cloud.rows.get(1)?.balance, 640);
});

test('a stale device never overwrites a newer cloud row', () => {
  const cloud = new Cloud();
  const phone = new Device('phone');
  const laptop = new Device('laptop');
  // Both start from the same row.
  for (const d of [phone, laptop]) d.rows.set(1, row(1, 'Nayar', 640, 100));
  cloud.rows.set(1, row(1, 'Nayar', 640, 100));

  // Phone edits (genuinely newer) and syncs.
  phone.edit(1, 'Nayar Anti', 700, 150);
  syncCycle(phone, cloud, 150);
  assert.equal(cloud.rows.get(1)?.name, 'Nayar Anti');

  // Laptop edited the STALE copy (its clock says 90 — older) and syncs
  // late. Ingest runs first and must discard the stale edit.
  laptop.edit(1, 'Babu Papr Wala', 640, 90);
  syncCycle(laptop, cloud, 300);
  assert.equal(cloud.rows.get(1)?.name, 'Nayar Anti');
  assert.equal(laptop.rows.get(1)?.name, 'Nayar Anti');
});

test('a fast device clock cannot win by stamping the future', () => {
  const cloud = new Cloud();
  const phone = new Device('phone');
  const laptop = new Device('laptop', 5000); // clock 5s fast
  for (const d of [phone, laptop]) d.rows.set(1, row(1, 'Nayar', 640, 100));
  cloud.rows.set(1, row(1, 'Nayar', 640, 100));

  // Laptop "edits" at server time 1000 but stamps 6000; its push is
  // stamped with server time (1000), not the skewed clock.
  laptop.edit(1, 'Nayar', 500, 1000);
  syncCycle(laptop, cloud, 1000);
  assert.equal(cloud.rows.get(1)?.updated_at, 1000);

  // Phone's genuinely later edit (server 1100) must still win.
  phone.edit(1, 'Nayar Anti', 700, 1100);
  syncCycle(phone, cloud, 1100);
  assert.equal(cloud.rows.get(1)?.name, 'Nayar Anti');

  // And the system is stable: another round of cycles changes nothing.
  syncCycle(laptop, cloud, 1200);
  syncCycle(phone, cloud, 1200);
  assert.equal(cloud.rows.get(1)?.name, 'Nayar Anti');
  assert.equal(cloud.rows.get(1)?.updated_at, 1100);
});

test('a delete on one device removes the row everywhere', () => {
  const cloud = new Cloud();
  const phone = new Device('phone');
  const laptop = new Device('laptop');
  for (const d of [phone, laptop]) d.rows.set(1, row(1, 'Jane Smith', 0, 100));
  cloud.rows.set(1, row(1, 'Jane Smith', 0, 100));

  // Laptop deletes: tombstone on the cloud, local row gone.
  laptop.delete(1);
  cloud.tombstones.add(1);
  cloud.rows.delete(1);

  // Phone still holds the stale row and syncs: tombstone wins, no
  // resurrection (the Jane Smith bug, v2.6.11).
  syncCycle(phone, cloud, 200);
  assert.equal(phone.rows.has(1), false);
  assert.equal(cloud.rows.has(1), false);

  // A second cycle does not resurrect it either.
  syncCycle(phone, cloud, 300);
  assert.equal(cloud.rows.has(1), false);
});

test('placeholder phones never merge customers (guard rail)', () => {
  assert.equal(isRealCustomerPhone('0'), false);
  assert.equal(isRealCustomerPhone('0300000000'), false);
  assert.equal(isRealCustomerPhone('03108868690'), true);
});
