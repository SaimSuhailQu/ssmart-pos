// Unit tests for src/core/format.ts money formatting (Phase 1 currency
// rule, mirroring the phone's AppDateUtils formatter): whole rupees
// render with no trailing ".00", decimals appear only when fractional
// paisa are non-zero, and a negative amount puts the minus BEFORE any
// prefix ("-Rs. 4,650", never "Rs. -4,650"). Run with: npm test
// (node --test, no extra deps). NOTE: this file must be added to the
// `test` script's file list in package.json to run under `npm test`.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  money,
  moneyCompact,
  moneyWithPrefix,
} from '../src/core/format.ts';
import {
  formatMoney,
  formatMoneyWithPrefix,
  fromMajor,
  fromMinor,
} from '../src/core/money.ts';

test('money: whole rupees drop the trailing .00', () => {
  assert.equal(money(12900), '12,900');
  assert.equal(money(12900.0), '12,900');
  assert.equal(money(1000000), '1,000,000');
  assert.equal(money(999), '999');
});

test('money: zero renders without decimals', () => {
  assert.equal(money(0), '0');
  assert.equal(money(0.0), '0');
});

test('money: fractional paisa keep two decimals', () => {
  assert.equal(money(1234.56), '1,234.56');
  assert.equal(money(1234.5), '1,234.50');
  assert.equal(money(0.5), '0.50');
  assert.equal(money(99.99), '99.99');
});

test('money: sub-paisa amounts round to whole rupees', () => {
  assert.equal(money(10.004), '10');
  assert.equal(money(10.006), '10.01');
});

test('money: minus stays with the number', () => {
  assert.equal(money(-4650), '-4,650');
  assert.equal(money(-130.25), '-130.25');
  assert.equal(money(-0.5), '-0.50');
  assert.equal(money(-0.001), '0');
});

test('money: an explicit decimals option is honoured verbatim', () => {
  assert.equal(money(12900, { decimals: 2 }), '12,900.00');
  assert.equal(money(12900.5, { decimals: 0 }), '12,901');
  assert.equal(money(-4650, { decimals: 2 }), '-4,650.00');
});

test('money: non-finite amounts settle to zero', () => {
  assert.equal(money(Number.NaN), '0');
  assert.equal(money(Infinity), '0');
});

test('moneyWithPrefix: minus goes before the prefix', () => {
  assert.equal(moneyWithPrefix(12900), 'Rs. 12,900');
  assert.equal(moneyWithPrefix(1234.56), 'Rs. 1,234.56');
  assert.equal(moneyWithPrefix(-4650), '-Rs. 4,650');
  assert.equal(moneyWithPrefix(-130.25), '-Rs. 130.25');
  assert.equal(moneyWithPrefix(12900, 'PKR '), 'PKR 12,900');
  assert.equal(moneyWithPrefix(-4650, 'PKR '), '-PKR 4,650');
});

test('moneyCompact is unchanged: whole-number rounding', () => {
  assert.equal(moneyCompact(1234.9), '1,235');
  assert.equal(moneyCompact(1234.4), '1,234');
});

test('Money delegates: formatMoney / formatMoneyWithPrefix follow the rule', () => {
  assert.equal(formatMoney(fromMajor(1499)), '1,499');
  assert.equal(formatMoney(fromMajor(1499.99)), '1,499.99');
  assert.equal(formatMoney(fromMinor(-465000)), '-4,650');
  assert.equal(formatMoneyWithPrefix(fromMajor(1499)), 'Rs. 1,499');
  assert.equal(formatMoneyWithPrefix(fromMinor(-465000)), '-Rs. 4,650');
});
