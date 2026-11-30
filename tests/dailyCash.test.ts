// Unit tests for src/utils/dailyCash.ts (the desktop port of the phone's
// Daily Cash computation). Run with: npm test  (node --test, no extra deps)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  isCashMethod,
  isTomorrowCashMethod,
  khataEntryMovesCash,
  cashFromSale,
  dayKey,
  buildCashFlowEvents,
  summarizeDailyCash,
  isValidReset,
  type DailyCashReset,
  type DailyCashRows,
} from '../src/utils/dailyCash.ts';

const day1 = '2026-11-28';
const day2 = '2026-11-29';

function rows(): DailyCashRows {
  return {
    sales: [
      { id: 1, total: 5000, payment_method: 'Cash', timestamp: '2026-11-28T10:00:00', payments: [{ method: 'Cash', amount: 5000 }] },
      { id: 2, total: 2000, payment_method: 'Card', timestamp: '2026-11-28T11:00:00', payments: [{ method: 'Card', amount: 2000 }] },
      // Split: only the cash part touches the drawer.
      { id: 3, total: 3000, payment_method: 'Split', timestamp: '2026-11-28T12:00:00', payments: [{ method: 'Cash', amount: 1000 }, { method: 'JazzCash', amount: 2000 }] },
    ],
    khata: [
      { customer_name: 'Jamshad', type: 'PAYMENT', amount: 1000, payment_method: 'Cash', timestamp: '2026-11-28T13:00:00' },
      { customer_name: 'Jamshad', type: 'LOAN', amount: 500, payment_method: 'Cash', timestamp: '2026-11-28T14:00:00' },
      // Bank Wasool never touches the drawer.
      { customer_name: 'Jamshad', type: 'PAYMENT', amount: 9000, payment_method: 'Bank Transfer', timestamp: '2026-11-28T15:00:00' },
    ],
    vendorPayments: [
      { vendor_name: 'Zia', po_id: 7, amount: 2000, payment_method: 'Cash', timestamp: '2026-11-28T16:00:00' },
      { vendor_name: 'Zia', po_id: 7, amount: 4000, payment_method: 'Bank Transfer', timestamp: '2026-11-28T17:00:00' },
    ],
    expenses: [
      { amount: 300, description: 'Tea', category: 'Staff Tea & Food', timestamp: '2026-11-28T18:00:00' },
    ],
    closings: [],
    adjustments: [
      { amount: 2000, reason: 'Opening float', timestamp: '2026-11-28T12:00:00' },
      { amount: -500, reason: 'Cash taken home', timestamp: '2026-11-28T12:30:00' },
    ],
  };
}

test('isCashMethod: only empty and Cash count', () => {
  assert.equal(isCashMethod('Cash'), true);
  assert.equal(isCashMethod(' cash '), true);
  assert.equal(isCashMethod(''), true);
  assert.equal(isCashMethod(null), true);
  assert.equal(isCashMethod('Card'), false);
  assert.equal(isCashMethod('JazzCash'), false);
  assert.equal(isCashMethod('Khata (Udhaar)'), false);
});

test('cashFromSale: split payments count only the cash part', () => {
  assert.equal(cashFromSale({ total: 3000, payment_method: 'Split', payments: [{ method: 'Cash', amount: 1000 }, { method: 'JazzCash', amount: 2000 }] }), 1000);
  assert.equal(cashFromSale({ total: 5000, payment_method: 'Cash', payments: [] }), 5000);
  assert.equal(cashFromSale({ total: 2000, payment_method: 'Card' }), 0);
});

test('dayKey takes the stored YYYY-MM-DD prefix', () => {
  assert.equal(dayKey('2026-11-28T10:00:00'), '2026-11-28');
  assert.equal(dayKey('2026-11-28 10:00:00'), '2026-11-28');
  assert.equal(dayKey(''), null);
  assert.equal(dayKey('not-a-date'), null);
});

test('totals, closing and tomorrow opening for one day', () => {
  const s = summarizeDailyCash(day1, buildCashFlowEvents(rows()), []);
  assert.equal(s.openingCash, 0);
  assert.equal(s.hasHistory, false);
  assert.equal(s.cashSales, 6000);
  assert.equal(s.cashSaleCount, 2);
  assert.equal(s.khataReceived, 1000);
  assert.equal(s.khataLoans, 500);
  assert.equal(s.vendorPayments, 2000);
  assert.equal(s.expenses, 300);
  assert.equal(s.adjustmentsIn, 2000);
  assert.equal(s.adjustmentsOut, 500);
  assert.equal(s.totalIn, 9000);
  assert.equal(s.totalOut, 3300);
  assert.equal(s.net, 5700);
  assert.equal(s.closingCash, 5700);
  assert.equal(s.tomorrowOpeningCash, 5700);
});

test('opening chains from earlier days, so a vendor payment reduces tomorrow', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1200, payment_method: 'Cash', timestamp: '2026-11-29T09:00:00' });
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), []);
  assert.equal(s.openingCash, 5700);
  assert.equal(s.hasHistory, true);
  assert.equal(s.closingCash, 4500);
});

test('later-day events do not leak into an earlier day', () => {
  const r = rows();
  r.sales.push({ id: 9, total: 9999, payment_method: 'Cash', timestamp: '2026-11-29T09:00:00', payments: [] });
  const s = summarizeDailyCash(day1, buildCashFlowEvents(r), []);
  assert.equal(s.cashSales, 6000);
  assert.equal(s.closingCash, 5700);
});

test('counted closing uses the latest record, cash amount preferred', () => {
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 0, timestamp: '2026-11-28T20:00:00' },
    { date: day1, total: 6000, cash_amount: 5700, timestamp: '2026-11-28T21:00:00' },
  ];
  const s = summarizeDailyCash(day1, buildCashFlowEvents(rows()), closings);
  assert.equal(s.countedClosing, 5700);
  assert.equal(s.countedDifference, 0);
  const none = summarizeDailyCash(day1, buildCashFlowEvents(rows()), []);
  assert.equal(none.countedClosing, null);
  assert.equal(none.countedDifference, null);
});

test("today's detail list is newest first", () => {
  const s = summarizeDailyCash(day1, buildCashFlowEvents(rows()), []);
  assert.ok(s.todaysEvents.length > 0);
  const times = s.todaysEvents.map((e) => Date.parse(e.timestamp));
  assert.deepEqual(times, [...times].sort((a, b) => b - a));
});

test('Cash (Tomorrow) vendor payment counts tomorrow, never today', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Tomorrow)', timestamp: '2026-11-28T19:00:00' });
  const today = summarizeDailyCash(day1, buildCashFlowEvents(r), []);
  assert.equal(today.vendorPayments, 2000);
  assert.equal(today.closingCash, 5700);
  const tomorrow = summarizeDailyCash(day2, buildCashFlowEvents(r), []);
  assert.equal(tomorrow.openingCash, 5700);
  assert.equal(tomorrow.vendorPayments, 1500);
  assert.equal(tomorrow.closingCash, 4200);
});

test('manual khata loan (no linked sale) deducts; sale-linked credit loan does not', () => {
  const r = rows();
  // Desktop manual Udhaar: 'Credit / Loan' marker, no sale attached.
  r.khata.push({ customer_name: 'Jamshad', type: 'LOAN', amount: 700, payment_method: 'Credit / Loan', timestamp: '2026-11-28T19:00:00', sale_id: null });
  // Sale-linked credit loan: goods on credit, the sale is the record.
  r.khata.push({ customer_name: 'Jamshad', type: 'LOAN', amount: 9999, payment_method: 'Credit / Loan', timestamp: '2026-11-28T19:30:00', sale_id: 42 });
  const s = summarizeDailyCash(day1, buildCashFlowEvents(r), []);
  assert.equal(s.khataLoans, 1200);
  assert.equal(s.closingCash, 5000);
  assert.equal(khataEntryMovesCash({ type: 'LOAN', payment_method: 'Credit / Loan', sale_id: null }), true);
  assert.equal(khataEntryMovesCash({ type: 'LOAN', payment_method: 'Credit / Loan', sale_id: 42 }), false);
  assert.equal(khataEntryMovesCash({ type: 'LOAN', payment_method: 'Khata Bill #12' }), false);
  assert.equal(khataEntryMovesCash({ type: 'PAYMENT', payment_method: 'Bank Transfer' }), false);
});

// --- Fresh-start reset (v2.7.2): mirrors
// flutter_admin_app/test/daily_cash_test.dart group "daily cash reset". ---
// The Nov 28 fixture nets +5700 (cash sales 6000, Wasool 1000,
// Udhaar 500, vendor 2000, expenses 300, corrections +2000/-500).
const resetDay = '2026-12-01';
const reset: DailyCashReset = {
  effectiveDate: resetDay,
  createdAt: '2026-11-30T23:00:00',
  createdBy: 'owner-uid',
  previousBalance: -650261,
};

function resetRows(): DailyCashRows {
  const r = rows();
  // A manual cash Udhaar on Nov 30, after the fixture days.
  r.khata.push({ customer_name: 'Jamshad', type: 'LOAN', amount: 13103, payment_method: 'Cash', timestamp: '2026-11-30T10:00:00' });
  // First post-reset trading: a cash sale on Dec 1.
  r.sales.push({ id: 4, total: 5000, payment_method: 'Cash', timestamp: '2026-12-01T10:00:00', payments: [{ method: 'Cash', amount: 5000 }] });
  return r;
}

test('fresh-start reset: pre-reset days are unchanged', () => {
  const events = buildCashFlowEvents(rows());
  const s28 = summarizeDailyCash(day1, events, [], reset);
  assert.equal(s28.openingCash, 0);
  assert.equal(s28.closingCash, 5700);
  assert.equal(s28.resetApplied, false);
  const s29 = summarizeDailyCash(day2, events, [], reset);
  assert.equal(s29.openingCash, 5700);
  assert.equal(s29.hasHistory, true);
  assert.equal(s29.resetApplied, false);
});

test('fresh-start reset: the reset day opens at zero', () => {
  const s = summarizeDailyCash(resetDay, buildCashFlowEvents(resetRows()), [], reset);
  assert.equal(s.openingCash, 0);
  assert.equal(s.hasHistory, false);
  assert.equal(s.resetApplied, true);
  assert.equal(s.cashSales, 5000);
  assert.equal(s.closingCash, 5000);
});

test('fresh-start reset: post-reset opening chains only from the reset date', () => {
  const s = summarizeDailyCash('2026-12-02', buildCashFlowEvents(resetRows()), [], reset);
  // Only the Dec 1 net (+5000) counts. The Nov 28 net (+5700) and the
  // Nov 30 Udhaar (-13103) are excluded.
  assert.equal(s.openingCash, 5000);
  assert.equal(s.hasHistory, true);
  assert.equal(s.resetApplied, true);
  assert.equal(s.closingCash, 5000);
  const noReset = summarizeDailyCash('2026-12-02', buildCashFlowEvents(resetRows()), []);
  assert.equal(noReset.openingCash, 5700 - 13103 + 5000);
});

test('fresh-start reset: a late pre-reset entry never enters a post-reset opening', () => {
  const r = resetRows();
  // A Nov 30 cash sale recorded after the marker was written.
  r.sales.push({ id: 5, total: 9999, payment_method: 'Cash', timestamp: '2026-11-30T23:30:00', payments: [{ method: 'Cash', amount: 9999 }] });
  const s = summarizeDailyCash('2026-12-02', buildCashFlowEvents(r), [], reset);
  assert.equal(s.openingCash, 5000);
  // Nov 30 itself is untouched by the reset.
  const nov30 = summarizeDailyCash('2026-11-30', buildCashFlowEvents(r), [], reset);
  assert.equal(nov30.openingCash, 5700);
  assert.equal(nov30.resetApplied, false);
});

test('fresh-start reset: adjustments respect the boundary', () => {
  const r = resetRows();
  // Pre-boundary correction: excluded from post-reset openings.
  r.adjustments.push({ amount: 10000, reason: 'Old float', timestamp: '2026-11-28T12:00:00' });
  // Post-boundary correction: included.
  r.adjustments.push({ amount: -500, reason: 'Cash taken home', timestamp: '2026-12-01T12:00:00' });
  const s = summarizeDailyCash('2026-12-02', buildCashFlowEvents(r), [], reset);
  assert.equal(s.openingCash, 4500);
  assert.equal(s.adjustmentsOut, 0);
  const dec1 = summarizeDailyCash(resetDay, buildCashFlowEvents(r), [], reset);
  assert.equal(dec1.adjustmentsOut, 500);
});

test('fresh-start reset: malformed or missing reset behaves as no reset', () => {
  const events = buildCashFlowEvents(resetRows());
  const bogus = summarizeDailyCash('2026-12-02', events, [], { effectiveDate: 'bogus' });
  assert.equal(bogus.openingCash, 5700 - 13103 + 5000);
  assert.equal(bogus.resetApplied, false);
  const empty = summarizeDailyCash('2026-12-02', events, [], { effectiveDate: '' });
  assert.equal(empty.openingCash, 5700 - 13103 + 5000);
  assert.equal(isValidReset(reset), true);
  assert.equal(isValidReset({ effectiveDate: 'bogus' }), false);
  assert.equal(isValidReset(null), false);
  assert.equal(isValidReset(undefined), false);
});
