// Unit tests for src/utils/dailyCash.ts (the desktop port of the phone's
// Daily Cash computation). Run with: npm test  (node --test, no extra deps)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  isCashMethod,
  isPreviousDayCashMethod,
  displayPaymentMethod,
  prevDayKey,
  khataEntryMovesCash,
  cashFromSale,
  dayKey,
  buildCashFlowEvents,
  countedClosingsByDay,
  summarizeDailyCash,
  summarizeMonthCash,
  previousMonthKey,
  monthLastDayKey,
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
  assert.equal(isCashMethod('Cash (Previous Day)'), true);
  assert.equal(isCashMethod('Cash (Tomorrow)'), true);
  assert.equal(isCashMethod('Card'), false);
  assert.equal(isCashMethod('JazzCash'), false);
  assert.equal(isCashMethod('Khata (Udhaar)'), false);
});

test('isPreviousDayCashMethod matches both the new and legacy labels', () => {
  assert.equal(isPreviousDayCashMethod('Cash (Previous Day)'), true);
  assert.equal(isPreviousDayCashMethod('Cash (Tomorrow)'), true);
  assert.equal(isPreviousDayCashMethod(' cash (previous day) '), true);
  assert.equal(isPreviousDayCashMethod('Cash'), false);
  assert.equal(isPreviousDayCashMethod('Bank Transfer'), false);
  assert.equal(prevDayKey('2026-12-03'), '2026-12-02');
  assert.equal(prevDayKey('2026-12-01'), '2026-11-30');
  assert.equal(prevDayKey('2026-03-01'), '2026-02-28');
});

test('displayPaymentMethod renders the legacy value as the new label', () => {
  assert.equal(displayPaymentMethod('Cash (Tomorrow)'), 'Cash (Previous Day)');
  assert.equal(displayPaymentMethod(' cash (tomorrow) '), 'Cash (Previous Day)');
  assert.equal(displayPaymentMethod('Cash (Previous Day)'), 'Cash (Previous Day)');
  assert.equal(displayPaymentMethod('Cash'), 'Cash');
  assert.equal(displayPaymentMethod('JazzCash'), 'JazzCash');
  assert.equal(displayPaymentMethod(null), '');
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

test('Cash (Previous Day) vendor payment counts on the previous day', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Previous Day)', timestamp: '2026-11-28T19:00:00' });
  const prevDay = summarizeDailyCash('2026-11-27', buildCashFlowEvents(r), []);
  assert.equal(prevDay.vendorPayments, 1500);
  assert.equal(prevDay.closingCash, -1500);
  const today = summarizeDailyCash(day1, buildCashFlowEvents(r), []);
  assert.equal(today.vendorPayments, 2000);
  // The payment reaches day 1 only through the chain: day 1 opens at
  // -1500 (the previous day's closing), so its closing is still 4200.
  assert.equal(today.openingCash, -1500);
  assert.equal(today.closingCash, 4200);
  const tomorrow = summarizeDailyCash(day2, buildCashFlowEvents(r), []);
  assert.equal(tomorrow.openingCash, 4200);
  assert.equal(tomorrow.vendorPayments, 0);
  assert.equal(tomorrow.closingCash, 4200);
});

test('legacy Cash (Tomorrow) records shift the same way', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Tomorrow)', timestamp: '2026-11-28T19:00:00' });
  const prevDay = summarizeDailyCash('2026-11-27', buildCashFlowEvents(r), []);
  assert.equal(prevDay.vendorPayments, 1500);
  const today = summarizeDailyCash(day1, buildCashFlowEvents(r), []);
  assert.equal(today.vendorPayments, 2000);
});

test('previous-day shift into the prior month never enters the new month', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Previous Day)', timestamp: '2026-12-01T19:00:00' });
  const nov30 = summarizeDailyCash('2026-11-30', buildCashFlowEvents(r), []);
  assert.equal(nov30.vendorPayments, 1500);
  const dec1 = summarizeDailyCash('2026-12-01', buildCashFlowEvents(r), []);
  assert.equal(dec1.vendorPayments, 0);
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

// --- Monthly reset (v2.7.4): the running balance restarts at Rs. 0
// on the 1st of every month. Mirrors
// flutter_admin_app/test/daily_cash_test.dart groups "monthly reset"
// and "previous month summary". ---
// The Nov 28 fixture nets +5700 (cash sales 6000, Wasool 1000,
// Udhaar 500, vendor 2000, expenses 300, corrections +2000/-500).
function monthlyRows(): DailyCashRows {
  const r = rows();
  // An October cash sale: must never enter a November opening.
  r.sales.push({ id: 0, total: 9999, payment_method: 'Cash', timestamp: '2026-10-31T10:00:00', payments: [{ method: 'Cash', amount: 9999 }] });
  // A manual cash Udhaar on Nov 30.
  r.khata.push({ customer_name: 'Jamshad', type: 'LOAN', amount: 13103, payment_method: 'Cash', timestamp: '2026-11-30T10:00:00' });
  // First December trading: a cash sale on Dec 1.
  r.sales.push({ id: 4, total: 5000, payment_method: 'Cash', timestamp: '2026-12-01T10:00:00', payments: [{ method: 'Cash', amount: 5000 }] });
  return r;
}

test('monthly reset: the 1st opens at zero despite a negative November', () => {
  const events = buildCashFlowEvents(monthlyRows());
  const nov30 = summarizeDailyCash('2026-11-30', events, []);
  assert.equal(nov30.openingCash, 5700);
  assert.equal(nov30.closingCash, 5700 - 13103);
  const dec1 = summarizeDailyCash('2026-12-01', events, []);
  assert.equal(dec1.openingCash, 0);
  assert.equal(dec1.hasHistory, false);
  assert.equal(dec1.cashSales, 5000);
  assert.equal(dec1.closingCash, 5000);
});

test('monthly reset: a day opening counts its own month only', () => {
  const events = buildCashFlowEvents(monthlyRows());
  // The Oct 31 sale (+9999) is excluded from every November opening.
  const nov29 = summarizeDailyCash('2026-11-29', events, []);
  assert.equal(nov29.openingCash, 5700);
  const dec2 = summarizeDailyCash('2026-12-02', events, []);
  assert.equal(dec2.openingCash, 5000);
  assert.equal(dec2.hasHistory, true);
  // October itself is untouched.
  const oct31 = summarizeDailyCash('2026-10-31', events, []);
  assert.equal(oct31.openingCash, 0);
  assert.equal(oct31.closingCash, 9999);
});

test('monthly reset: a late prior-month entry counts to the prior month only', () => {
  const r = monthlyRows();
  // An October entry recorded after December began.
  r.sales.push({ id: 5, total: 777, payment_method: 'Cash', timestamp: '2026-10-15T09:00:00', payments: [{ method: 'Cash', amount: 777 }] });
  const events = buildCashFlowEvents(r);
  assert.equal(summarizeDailyCash('2026-12-02', events, []).openingCash, 5000);
  assert.equal(summarizeDailyCash('2026-11-29', events, []).openingCash, 5700);
  assert.equal(summarizeDailyCash('2026-10-31', events, []).closingCash, 9999 + 777);
});

test('monthly reset: adjustments respect the month boundary', () => {
  const r = monthlyRows();
  // Pre-month correction: excluded from November and December.
  r.adjustments.push({ amount: 10000, reason: 'Old float', timestamp: '2026-10-31T12:00:00' });
  // December correction: included from Dec 2 onward.
  r.adjustments.push({ amount: -500, reason: 'Cash taken home', timestamp: '2026-12-01T12:00:00' });
  const events = buildCashFlowEvents(r);
  assert.equal(summarizeDailyCash('2026-11-29', events, []).openingCash, 5700);
  assert.equal(summarizeDailyCash('2026-12-02', events, []).openingCash, 4500);
  assert.equal(summarizeDailyCash('2026-12-01', events, []).adjustmentsOut, 500);
});

test('previous-month summary: totals, closing, counted, difference', () => {
  const r = monthlyRows();
  const closings: DailyCashRows['closings'] = [
    { date: '2026-11-28', total: 6000, cash_amount: 0, timestamp: '2026-11-28T20:00:00' },
    { date: '2026-11-30', total: 6000, cash_amount: 5000, timestamp: '2026-11-30T21:00:00' },
  ];
  const s = summarizeMonthCash('2026-11-01', buildCashFlowEvents(r), closings);
  assert.equal(s.month, '2026-11-01');
  assert.equal(s.cashIn, 9000);
  assert.equal(s.cashOut, 3300 + 13103);
  assert.equal(s.net, 9000 - 16403);
  assert.equal(s.expectedClosing, 9000 - 16403);
  assert.equal(s.countedClosing, 5000);
  assert.equal(s.countedDifference, 9000 - 16403 - 5000);
  assert.equal(s.hasActivity, true);
  // Any day in the month selects the same month.
  assert.equal(summarizeMonthCash('2026-11-15', buildCashFlowEvents(r), closings).month, '2026-11-01');
  // A month with nothing: zeros, no activity.
  const empty = summarizeMonthCash('2026-09-01', buildCashFlowEvents(r), closings);
  assert.equal(empty.hasActivity, false);
  assert.equal(empty.net, 0);
  assert.equal(empty.countedClosing, null);
  assert.equal(empty.countedDifference, null);
});

test('previousMonthKey and monthLastDayKey handle year boundaries', () => {
  assert.equal(previousMonthKey('2026-01-15'), '2025-12-01');
  assert.equal(previousMonthKey('2026-12-15'), '2026-11-01');
  assert.equal(monthLastDayKey('2026-02-01'), '2026-02-28');
  assert.equal(monthLastDayKey('2026-11-01'), '2026-11-30');
  assert.equal(monthLastDayKey('2025-12-01'), '2025-12-31');
  assert.equal(monthLastDayKey('2024-02-01'), '2024-02-29');
});

// --- Recorded closing chains the opening (v2.7.13): the cash counted
// when the mart closes IS the closing cash, so tomorrow opens with it.
// Mirrors flutter_admin_app/test/daily_cash_test.dart group
// "counted closing chains the opening". ---

test('counted closing chains to the next day opening', () => {
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, timestamp: '2026-11-28T21:00:00' },
  ];
  const events = buildCashFlowEvents(rows());
  const day1Summary = summarizeDailyCash(day1, events, closings);
  assert.equal(day1Summary.openingCash, 0);
  assert.equal(day1Summary.closingCash, 5700);
  assert.equal(day1Summary.countedClosing, 8000);
  assert.equal(day1Summary.countedDifference, 8000 - 5700);
  assert.equal(day1Summary.tomorrowOpeningCash, 8000);
  const day2Summary = summarizeDailyCash(day2, events, closings);
  assert.equal(day2Summary.openingCash, 8000);
  assert.equal(day2Summary.hasHistory, true);
  assert.equal(day2Summary.closingCash, 8000);
  assert.equal(day2Summary.tomorrowOpeningCash, 8000);
});

test('no counted closing falls back to the computed chain', () => {
  const events = buildCashFlowEvents(rows());
  // A counted closing from the prior month never anchors this month.
  const october: DailyCashRows['closings'] = [
    { date: '2026-10-31', total: 9999, cash_amount: 9999, timestamp: '2026-10-31T21:00:00' },
  ];
  assert.equal(summarizeDailyCash(day2, events, october).openingCash, 5700);
  // A counted closing on a LATER day does not reach back.
  const later: DailyCashRows['closings'] = [
    { date: day2, total: 9999, cash_amount: 9999, timestamp: '2026-11-29T21:00:00' },
  ];
  assert.equal(summarizeDailyCash(day1, events, later).openingCash, 0);
  assert.equal(summarizeDailyCash(day1, events, later).countedClosing, null);
});

test('vendor payment today still reduces tomorrow opening when no count exists', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1200, payment_method: 'Cash', timestamp: '2026-11-28T19:00:00' });
  const october: DailyCashRows['closings'] = [
    { date: '2026-10-31', total: 9999, cash_amount: 9999, timestamp: '2026-10-31T21:00:00' },
  ];
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), october);
  assert.equal(s.openingCash, 5700 - 1200);
  assert.equal(s.closingCash, 5700 - 1200);
});

test('with a counted closing, today payment is already reflected in the count', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1200, payment_method: 'Cash', timestamp: '2026-11-28T19:00:00' });
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, timestamp: '2026-11-28T21:00:00' },
  ];
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), closings);
  assert.equal(s.openingCash, 8000);
});

test('month-start opening is zero despite a counted November closing', () => {
  const events = buildCashFlowEvents(monthlyRows());
  const closings: DailyCashRows['closings'] = [
    { date: '2026-11-30', total: 6000, cash_amount: 5000, timestamp: '2026-11-30T21:00:00' },
  ];
  const dec1 = summarizeDailyCash('2026-12-01', events, closings);
  assert.equal(dec1.openingCash, 0);
  assert.equal(dec1.hasHistory, false);
  assert.equal(dec1.closingCash, 5000);
});

test('Dec 1 → Dec 2 worked example: recorded count chains', () => {
  const decRows: DailyCashRows = {
    sales: [],
    khata: [
      { customer_name: 'Wasool', type: 'PAYMENT', amount: 5, payment_method: 'Cash', timestamp: '2026-12-01T10:00:00' },
      { customer_name: 'Udhaar', type: 'LOAN', amount: 600, payment_method: 'Cash', timestamp: '2026-12-01T11:00:00' },
    ],
    vendorPayments: [],
    expenses: [],
    closings: [
      { date: '2026-12-01', total: 14300, cash_amount: 14300, timestamp: '2026-12-01T21:00:00' },
    ],
    adjustments: [],
  };
  const events = buildCashFlowEvents(decRows);
  const dec1 = summarizeDailyCash('2026-12-01', events, decRows.closings);
  assert.equal(dec1.openingCash, 0);
  assert.equal(dec1.net, -595);
  assert.equal(dec1.closingCash, -595);
  assert.equal(dec1.countedClosing, 14300);
  assert.equal(dec1.countedDifference, 14300 - -595);
  assert.equal(dec1.tomorrowOpeningCash, 14300);
  const dec2 = summarizeDailyCash('2026-12-02', events, decRows.closings);
  assert.equal(dec2.openingCash, 14300);
  assert.equal(dec2.hasHistory, true);
  assert.equal(dec2.closingCash, 14300);
  assert.equal(dec2.countedClosing, null);
});

test('latest counted day anchors; nets after it still count', () => {
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, timestamp: '2026-11-28T21:00:00' },
    { date: day2, total: 6000, cash_amount: 9000, timestamp: '2026-11-29T21:00:00' },
  ];
  const events = buildCashFlowEvents(rows());
  assert.equal(summarizeDailyCash('2026-11-30', events, closings).openingCash, 9000);
  // Only the day-2 count anchors: a cash sale on day 2 still counts
  // toward day 3 when day 2 has no count of its own.
  const onlyDay1: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, timestamp: '2026-11-28T21:00:00' },
  ];
  const r = rows();
  r.sales.push({ id: 9, total: 100, payment_method: 'Cash', timestamp: '2026-11-29T09:00:00', payments: [] });
  assert.equal(summarizeDailyCash('2026-11-30', buildCashFlowEvents(r), onlyDay1).openingCash, 8100);
});

test('countedClosingsByDay: latest record wins, non-positive ignored', () => {
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 100, cash_amount: 100, timestamp: '2026-11-28T20:00:00' },
    { date: day1, total: 700, cash_amount: 0, timestamp: '2026-11-28T21:00:00' },
    { date: day2, total: 0, cash_amount: 0, timestamp: '2026-11-29T21:00:00' },
    { date: 'not-a-date', total: 9999, cash_amount: 9999, timestamp: '2026-11-29T21:00:00' },
  ];
  const map = countedClosingsByDay(closings);
  assert.equal(map.get(day1), 700);
  assert.equal(map.has(day2), false);
  assert.equal(map.has('not-a-date'), false);
});
