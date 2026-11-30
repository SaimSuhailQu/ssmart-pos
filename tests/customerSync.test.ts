// Unit tests for src/core/customerSync.ts (the v2.6.11 cloud-first customer
// sync decision helpers, extracted so they can run without Firebase or
// Electron).
// Run with: npm test  (node --test, no extra dependencies)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  isRealCustomerPhone,
  parseCloudUpdatedAt,
  shouldApplyCloudCustomer,
  shouldPushCustomerRow,
  withoutUpdatedAt,
} from '../src/core/customerSync.ts';

test('placeholder phones are never real numbers', () => {
  assert.equal(isRealCustomerPhone(null), false);
  assert.equal(isRealCustomerPhone(undefined), false);
  assert.equal(isRealCustomerPhone(''), false);
  assert.equal(isRealCustomerPhone('0'), false);
  assert.equal(isRealCustomerPhone('00'), false);
  assert.equal(isRealCustomerPhone('000'), false);
  assert.equal(isRealCustomerPhone('0300000000'), false);
  assert.equal(isRealCustomerPhone('0300'), false);
  assert.equal(isRealCustomerPhone('123456'), false);
});

test('real Pakistani numbers count as real phones', () => {
  assert.equal(isRealCustomerPhone('03108868690'), true);
  assert.equal(isRealCustomerPhone('0316-5915787'), true);
  assert.equal(isRealCustomerPhone('+92 310 8868690'), true);
  assert.equal(isRealCustomerPhone('03018144002'), true);
});

test('cloud updated_at parsing tolerates junk', () => {
  assert.equal(parseCloudUpdatedAt(undefined), 0);
  assert.equal(parseCloudUpdatedAt(null), 0);
  assert.equal(parseCloudUpdatedAt('abc'), 0);
  assert.equal(parseCloudUpdatedAt(-5), 0);
  assert.equal(parseCloudUpdatedAt(0), 0);
  assert.equal(parseCloudUpdatedAt(1793708689669), 1793708689669);
  assert.equal(parseCloudUpdatedAt('1793708689669'), 1793708689669);
});

test('newer cloud rows overwrite local rows, newer local rows are kept', () => {
  assert.equal(shouldApplyCloudCustomer(0, 0), true);
  assert.equal(shouldApplyCloudCustomer(undefined, 10), true);
  assert.equal(shouldApplyCloudCustomer(5, 10), true);
  assert.equal(shouldApplyCloudCustomer(10, 5), false);
  assert.equal(shouldApplyCloudCustomer(10, undefined), false);
  assert.equal(shouldApplyCloudCustomer(10, 10), true);
});

test('push guard is the mirror image of the ingest guard', () => {
  assert.equal(shouldPushCustomerRow(0, 0), true);
  assert.equal(shouldPushCustomerRow(10, 5), true);
  assert.equal(shouldPushCustomerRow(5, 10), false);
  assert.equal(shouldPushCustomerRow(undefined, 10), false);
  assert.equal(shouldPushCustomerRow(10, undefined), true);
});

test('withoutUpdatedAt strips only the stamp (v2.7.0 server-time hashing)', () => {
  const row = { id: 7, name: 'Nayar', balance: 640, updated_at: 1793708689669 };
  const stripped = withoutUpdatedAt(row);
  assert.deepEqual(stripped, { id: 7, name: 'Nayar', balance: 640 });
  // The original row is untouched (the sync pass hashes both sides).
  assert.equal(row.updated_at, 1793708689669);
  assert.deepEqual(withoutUpdatedAt({ name: 'x' }), { name: 'x' });
});
