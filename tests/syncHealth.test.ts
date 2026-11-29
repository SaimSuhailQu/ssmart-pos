// Unit tests for src/core/syncHealth.ts (header sync-health state).
// Run with: npm test  (node --test, no extra dependencies)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createSyncHealth } from '../src/core/syncHealth.ts';

test('starts with no successful sync and zero failed writes', () => {
  const h = createSyncHealth();
  assert.deepEqual(h.snapshot(), { lastSuccessfulSyncAt: null, failedWrites: 0, sections: {}, lastFailedWriteSection: null });
});

test('recordSuccess stamps the given time and leaves failedWrites alone', () => {
  const h = createSyncHealth();
  h.recordFailedWrite();
  h.recordSuccess(undefined, 1700000000000);
  assert.deepEqual(h.snapshot(), { lastSuccessfulSyncAt: 1700000000000, failedWrites: 1, sections: {}, lastFailedWriteSection: null });
});

test('recordSuccess with a section stamps that section only, keeping the global stamp', () => {
  const h = createSyncHealth();
  h.recordSuccess('sales', 1000);
  h.recordSuccess('khata', 2000);
  assert.deepEqual(h.snapshot(), { lastSuccessfulSyncAt: 2000, failedWrites: 0, sections: { sales: 1000, khata: 2000 }, lastFailedWriteSection: null });
  // A later sectionless success moves the global stamp but not the sections.
  h.recordSuccess(undefined, 3000);
  assert.deepEqual(h.snapshot().sections, { sales: 1000, khata: 2000 });
  assert.equal(h.snapshot().lastSuccessfulSyncAt, 3000);
});

test('recordFailedWrite names the failing section and keeps the latest one', () => {
  const h = createSyncHealth();
  h.recordFailedWrite('sales');
  h.recordFailedWrite('vendors');
  assert.equal(h.snapshot().failedWrites, 2);
  assert.equal(h.snapshot().lastFailedWriteSection, 'vendors');
});

test('recordFailedWrite increments once per call', () => {
  const h = createSyncHealth();
  h.recordFailedWrite();
  h.recordFailedWrite();
  assert.equal(h.snapshot().failedWrites, 2);
  assert.equal(h.snapshot().lastSuccessfulSyncAt, null);
});

test('snapshot returns a copy: mutating it does not corrupt internal state', () => {
  const h = createSyncHealth();
  h.recordSuccess('sales', 1000);
  const snap = h.snapshot();
  (snap as { failedWrites: number }).failedWrites = 99;
  (snap as { lastSuccessfulSyncAt: number | null }).lastSuccessfulSyncAt = 5;
  snap.sections.sales = 7;
  assert.deepEqual(h.snapshot(), { lastSuccessfulSyncAt: 1000, failedWrites: 0, sections: { sales: 1000 }, lastFailedWriteSection: null });
});
