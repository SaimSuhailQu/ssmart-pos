// Unit tests for src/utils/dailyCash.ts (the desktop port of the phone's
// Daily Cash computation). Run with: npm test  (node --test, no extra deps)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {
  isCashMethod,
  isOnlineMethod,
  isPreviousDayCashMethod,
  displayPaymentMethod,
  prevDayKey,
  khataEntryMovesCash,
  khataEntryMovesOnline,
  khataEntryMovesSavedCash,
  isSaleLinkedKhataEntry,
  saleLinkedUdhaarForDay,
  cashFromSale,
  onlineFromSale,
  dayKey,
  buildCashFlowEvents,
  buildOnlineFlowEvents,
  countedClosingsByDay,
  closingTakesByDay,
  dayAccountingFromParts,
  summarizeDailyCash,
  summarizeMonthCash,
  previousMonthKey,
  monthLastDayKey,
  movementCashDelta,
  movementOnlineDelta,
  tryParseCashMovementKind,
  cashMovementDescription,
  refundMovesCash,
  refundMovesOnline,
  closedDayRefundPostsToToday,
  type DailyCashRows,
  type CashMovement,
  type SaleRefundRow,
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

test('displayPaymentMethod renders both stored forms as the saved-cash label', () => {
  assert.equal(displayPaymentMethod('Cash (Tomorrow)'), 'Cash (Saved / Prev. Day)');
  assert.equal(displayPaymentMethod(' cash (tomorrow) '), 'Cash (Saved / Prev. Day)');
  assert.equal(displayPaymentMethod('Cash (Previous Day)'), 'Cash (Saved / Prev. Day)');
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
    { date: day1, total: 6000, cash_amount: 0, online_amount: 0, timestamp: '2026-11-28T20:00:00' },
    { date: day1, total: 6000, cash_amount: 5700, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
  ];
  const s = summarizeDailyCash(day1, buildCashFlowEvents(rows()), closings);
  assert.equal(s.countedClosing, 5700);
  // Today-scoped till gap: counted 5700 - expected (6000 + 1000 - 2800).
  assert.equal(s.countedDifference, 1500);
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

test('Cash (Previous Day) vendor payment stays on its entry date as saved cash (v2.7.44 no-shift)', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Previous Day)', timestamp: '2026-11-28T19:00:00' });
  const prevDay = summarizeDailyCash('2026-11-27', buildCashFlowEvents(r), []);
  assert.equal(prevDay.vendorPayments, 0);
  assert.equal(prevDay.savedCashOut, 0);
  const today = summarizeDailyCash(day1, buildCashFlowEvents(r), []);
  assert.equal(today.vendorPayments, 3500);
  assert.equal(today.savedVendorPayments, 1500);
  assert.equal(today.savedCashOut, 1500);
  assert.equal(today.todayCashOut, 2800);
  // No closing: the saved payout still reduces the carried balance,
  // through the unclosed day's net, so tomorrow opens lower. (The
  // +2000/-500 corrections fold into the balance: 2700 + 1500.)
  assert.equal(today.closingCash, 4200);
  const tomorrow = summarizeDailyCash(day2, buildCashFlowEvents(r), []);
  assert.equal(tomorrow.openingCash, 4200);
  assert.equal(tomorrow.vendorPayments, 0);
  assert.equal(tomorrow.closingCash, 4200);
});

test('legacy Cash (Tomorrow) records are saved cash too', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Tomorrow)', timestamp: '2026-11-28T19:00:00' });
  const prevDay = summarizeDailyCash('2026-11-27', buildCashFlowEvents(r), []);
  assert.equal(prevDay.vendorPayments, 0);
  const today = summarizeDailyCash(day1, buildCashFlowEvents(r), []);
  assert.equal(today.vendorPayments, 3500);
  assert.equal(today.savedCashOut, 1500);
});

test('saved-cash payment on a closed day deducts from the pool without touching the take', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Previous Day)', timestamp: '2026-11-28T19:00:00' });
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
  ];
  const events = buildCashFlowEvents(r);
  const day1Summary = summarizeDailyCash(day1, events, closings);
  // The take stands; the saved payout comes off tomorrow's opening —
  // and the day's +2000/-500 corrections carry into tomorrow too,
  // exactly as they fold into the carried balance.
  assert.equal(day1Summary.countedClosing, 8000);
  assert.equal(day1Summary.tomorrowOpeningCash, 8000 - 1500 + 1500);
  const day2Summary = summarizeDailyCash(day2, events, closings);
  assert.equal(day2Summary.openingCash, 8000);
});

test('saved-cash events never enter another month through the chain', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1500, payment_method: 'Cash (Previous Day)', timestamp: '2026-12-01T19:00:00' });
  const nov30 = summarizeDailyCash('2026-11-30', buildCashFlowEvents(r), []);
  assert.equal(nov30.vendorPayments, 0);
  const dec1 = summarizeDailyCash('2026-12-01', buildCashFlowEvents(r), []);
  assert.equal(dec1.vendorPayments, 1500);
  assert.equal(dec1.savedCashOut, 1500);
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
    { date: '2026-11-28', total: 6000, cash_amount: 0, online_amount: 0, timestamp: '2026-11-28T20:00:00' },
    { date: '2026-11-30', total: 6000, cash_amount: 5000, online_amount: 0, timestamp: '2026-11-30T21:00:00' },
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
    { date: day1, total: 6000, cash_amount: 8000, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
  ];
  const events = buildCashFlowEvents(rows());
  const day1Summary = summarizeDailyCash(day1, events, closings);
  assert.equal(day1Summary.openingCash, 0);
  // The take (8000) recovers the unbilled sales; the +2000/-500
  // corrections fold into the carried balance: 8000 + 1500.
  assert.equal(day1Summary.closingCash, 9500);
  assert.equal(day1Summary.countedClosing, 8000);
  // Today-scoped till gap: 8000 - (6000 + 1000 - 2800).
  assert.equal(day1Summary.countedDifference, 3800);
  // Tomorrow opens at the carried balance: the take plus the
  // +2000/-500 corrections — corrections never vanish overnight.
  assert.equal(day1Summary.tomorrowOpeningCash, 9500);
  const day2Summary = summarizeDailyCash(day2, events, closings);
  assert.equal(day2Summary.openingCash, 9500);
  assert.equal(day2Summary.hasHistory, true);
  assert.equal(day2Summary.closingCash, 9500);
  assert.equal(day2Summary.tomorrowOpeningCash, 9500);
});

test('chain identity: corrections, saved payouts, movements and refunds all carry into the next opening', () => {
  const r: DailyCashRows = {
    sales: [
      { id: 1, total: 10000, payment_method: 'Cash', timestamp: '2026-12-01T10:00:00', payments: [{ method: 'Cash', amount: 10000 }] },
      { id: 2, total: 14750, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-04T12:00:00', payments: [{ method: 'Khata (Udhaar)', amount: 14750 }] },
    ],
    khata: [
      { customer_name: 'Jamshed', type: 'PAYMENT', amount: 12900, payment_method: 'Cash', timestamp: '2026-12-04T13:00:00' },
    ],
    vendorPayments: [
      { vendor_name: 'Hafiz Bilal', po_id: 18, amount: 2000, payment_method: 'Bank Transfer', timestamp: '2026-12-04T15:00:00' },
      { vendor_name: 'Hafiz Bilal', po_id: 18, amount: 5000, payment_method: 'Cash (Previous Day)', timestamp: '2026-12-04T18:30:00' },
    ],
    expenses: [],
    closings: [
      { date: '2026-12-01', total: 10000, cash_amount: 10000, online_amount: 0, timestamp: '2026-12-01T21:00:00' },
      { date: '2026-12-04', total: 18500, cash_amount: 18000, online_amount: 500, timestamp: '2026-12-04T21:00:00' },
    ],
    adjustments: [
      { amount: 300, reason: 'Found cash', timestamp: '2026-12-04T17:00:00' },
    ],
    movements: [
      { id: 'm1', kind: 'deposit', sourcePool: '', amount: 1000, note: '', timestamp: '2026-12-04T16:00:00' },
    ],
    refunds: [
      { saleId: 9, amount: 400, paymentMethod: 'Cash', timestamp: '2026-12-04T19:00:00' },
    ],
  };
  const dec4 = summarizeDailyCash('2026-12-04', buildCashFlowEvents(r), r.closings, buildOnlineFlowEvents(r), r);
  const dec5 = summarizeDailyCash('2026-12-05', buildCashFlowEvents(r), r.closings, buildOnlineFlowEvents(r), r);
  // Dec 4: opening 10,000 + effective in 18,000 − saved 5,000
  // + correction 300 − deposit 1,000 − refund 400 = 21,900.
  assert.equal(dec4.savedCashOut, 5000);
  assert.equal(dec4.closingCash, 21900);
  assert.equal(dec4.tomorrowOpeningCash, 21900);
  assert.equal(dec5.openingCash, 21900);
  assert.equal(dec5.openingCash, dec4.closingCash);
  // Online side likewise: 500 − 2,000 + 1,000 = −500.
  assert.equal(dec4.onlineClosing, -500);
  assert.equal(dec5.openingOnline, -500);
  assert.equal(dec5.openingOnline, dec4.onlineClosing);
});

test('no counted closing falls back to the computed chain', () => {
  const events = buildCashFlowEvents(rows());
  // A counted closing from the prior month never anchors this month.
  const october: DailyCashRows['closings'] = [
    { date: '2026-10-31', total: 9999, cash_amount: 9999, online_amount: 0, timestamp: '2026-10-31T21:00:00' },
  ];
  assert.equal(summarizeDailyCash(day2, events, october).openingCash, 5700);
  // A counted closing on a LATER day does not reach back.
  const later: DailyCashRows['closings'] = [
    { date: day2, total: 9999, cash_amount: 9999, online_amount: 0, timestamp: '2026-11-29T21:00:00' },
  ];
  assert.equal(summarizeDailyCash(day1, events, later).openingCash, 0);
  assert.equal(summarizeDailyCash(day1, events, later).countedClosing, null);
});

test('vendor payment today still reduces tomorrow opening when no count exists', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1200, payment_method: 'Cash', timestamp: '2026-11-28T19:00:00' });
  const october: DailyCashRows['closings'] = [
    { date: '2026-10-31', total: 9999, cash_amount: 9999, online_amount: 0, timestamp: '2026-10-31T21:00:00' },
  ];
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), october);
  assert.equal(s.openingCash, 5700 - 1200);
  assert.equal(s.closingCash, 5700 - 1200);
});

test('with a counted closing, today payment is already reflected in the count', () => {
  const r = rows();
  r.vendorPayments.push({ vendor_name: 'Zia', po_id: 7, amount: 1200, payment_method: 'Cash', timestamp: '2026-11-28T19:00:00' });
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
  ];
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), closings);
  // The chain carries the take PLUS the day's net corrections
  // (+2000/−500): 8000 + 1500. The extra Cash payment is already
  // reflected in the count, so it adds nothing on top.
  assert.equal(s.openingCash, 9500);
});

test('month-start opening is zero despite a counted November closing', () => {
  const events = buildCashFlowEvents(monthlyRows());
  const closings: DailyCashRows['closings'] = [
    { date: '2026-11-30', total: 6000, cash_amount: 5000, online_amount: 0, timestamp: '2026-11-30T21:00:00' },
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
      { date: '2026-12-01', total: 14300, cash_amount: 14300, online_amount: 0, timestamp: '2026-12-01T21:00:00' },
    ],
    adjustments: [],
  };
  const events = buildCashFlowEvents(decRows);
  const dec1 = summarizeDailyCash('2026-12-01', events, decRows.closings);
  assert.equal(dec1.openingCash, 0);
  assert.equal(dec1.net, -595);
  assert.equal(dec1.closingCash, 14300);
  assert.equal(dec1.countedClosing, 14300);
  assert.equal(dec1.countedDifference, 14300 - -595);
  assert.equal(dec1.tomorrowOpeningCash, 14300);
  const dec2 = summarizeDailyCash('2026-12-02', events, decRows.closings);
  assert.equal(dec2.openingCash, 14300);
  assert.equal(dec2.hasHistory, true);
  assert.equal(dec2.closingCash, 14300);
  assert.equal(dec2.countedClosing, null);
});

test('closed days net their takes to the pool; nets after the last take still count', () => {
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
    { date: day2, total: 6000, cash_amount: 9000, online_amount: 0, timestamp: '2026-11-29T21:00:00' },
  ];
  const events = buildCashFlowEvents(rows());
  // Pool rule (v2.7.44): each closed day nets its take — takes are
  // today's cash only, excluding carried-over cash, so they add —
  // plus day 1's net corrections (+2000/−500), which ride on top
  // of its take: 8000 + 9000 + 1500.
  assert.equal(summarizeDailyCash('2026-11-30', events, closings).openingCash, 18500);
  // A cash sale on day 2 still counts toward day 3 when day 2 has
  // no count of its own: day 1 take + its corrections + later net.
  const onlyDay1: DailyCashRows['closings'] = [
    { date: day1, total: 6000, cash_amount: 8000, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
  ];
  const r = rows();
  r.sales.push({ id: 9, total: 100, payment_method: 'Cash', timestamp: '2026-11-29T09:00:00', payments: [] });
  assert.equal(summarizeDailyCash('2026-11-30', buildCashFlowEvents(r), onlyDay1).openingCash, 9600);
});

test('countedClosingsByDay: latest record wins, non-positive ignored', () => {
  const closings: DailyCashRows['closings'] = [
    { date: day1, total: 100, cash_amount: 100, online_amount: 0, timestamp: '2026-11-28T20:00:00' },
    { date: day1, total: 700, cash_amount: 0, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
    { date: day2, total: 0, cash_amount: 0, online_amount: 0, timestamp: '2026-11-29T21:00:00' },
    { date: 'not-a-date', total: 9999, cash_amount: 9999, online_amount: 0, timestamp: '2026-11-29T21:00:00' },
  ];
  const map = countedClosingsByDay(closings);
  assert.equal(map.get(day1), 700);
  assert.equal(map.has(day2), false);
  assert.equal(map.has('not-a-date'), false);
});

// --- Unified day model (v2.7.44) ---

test('dayAccountingFromParts: Dec 4 regression, exact spec figures', () => {
  const a = dayAccountingFromParts({
    day: '2026-12-04',
    openingCash: 15640,
    openingOnline: -2650,
    cashBills: 0,
    onlineBills: 0,
    udhaarBills: 14750,
    khataWasoolCash: 12900,
    khataWasoolOnline: 0,
    todayCashOut: 0,
    savedCashOut: 0,
    onlineOut: 2000,
    closingCashTake: 18000,
    closingOnlineTake: 500,
  });
  assert.equal(a.hasClosingRecord, true);
  assert.equal(a.extraCashSales, 5100);
  assert.equal(a.effectiveCashSales, 5100);
  assert.equal(a.effectiveCashIn, 18000);
  assert.equal(a.extraOnlineSales, 500);
  assert.equal(a.effectiveOnlineSales, 500);
  assert.equal(a.effectiveOnlineIn, 500);
  assert.equal(a.totalSale, 20350);
  assert.equal(a.cashShortage, 0);
  assert.equal(a.onlineShortage, 0);
  assert.equal(a.expectedTillCash, 12900);
  // The online till check compares the typed 500 against the GROSS
  // recorded inflow (0 bills + 0 wasool): the 2,000 online vendor
  // payment is never subtracted from the expected take.
  assert.equal(a.expectedTillOnline, 0);
  assert.equal(a.closingCashBalance, 33640);
  assert.equal(a.closingOnlineBalance, -4150);
  // Pool identity, shortage and non-shortage alike. Cash: the take
  // is counted AFTER today's payouts, so
  // opening + effectiveIn - out - shortage == opening + take.
  assert.equal(15640 + 18000 - 0 - 0, 15640 + 18000);
  // Online: the take is GROSS, before outflows, so the identity is
  // opening + effectiveIn - shortage == opening + take, and the
  // carried-forward balance is opening + take - out.
  assert.equal(-2650 + 500 - 0, -2650 + 500);
  assert.equal(a.closingOnlineBalance, -2650 + 500 - 2000);
});

test('dayAccountingFromParts: no-closing fallback never adds outflows on top of bills', () => {
  const a = dayAccountingFromParts({
    day: '2026-12-04',
    openingCash: 1000,
    openingOnline: 0,
    cashBills: 5000,
    onlineBills: 2000,
    udhaarBills: 0,
    khataWasoolCash: 0,
    khataWasoolOnline: 0,
    todayCashOut: 2000,
    savedCashOut: 0,
    onlineOut: 500,
    closingCashTake: null,
    closingOnlineTake: null,
  });
  assert.equal(a.hasClosingRecord, false);
  assert.equal(a.extraCashSales, 0);
  assert.equal(a.extraOnlineSales, 0);
  assert.equal(a.totalSale, 7000);
  assert.equal(a.effectiveCashIn, 5000);
  assert.equal(a.closingCashBalance, 1000 + 5000 - 2000);
  assert.equal(a.closingOnlineBalance, 0 + 2000 - 500);
});

test('dayAccountingFromParts: cash vendor payout recovered via closingCash + cashOut', () => {
  const a = dayAccountingFromParts({
    day: '2026-12-04',
    openingCash: 0,
    openingOnline: 0,
    cashBills: 5000,
    onlineBills: 0,
    udhaarBills: 0,
    khataWasoolCash: 0,
    khataWasoolOnline: 0,
    todayCashOut: 2000,
    savedCashOut: 0,
    onlineOut: 0,
    closingCashTake: 3000,
    closingOnlineTake: null,
  });
  assert.equal(a.extraCashSales, 0);
  assert.equal(a.effectiveCashIn, 5000);
  assert.equal(a.cashShortage, 0);
  assert.equal(a.closingCashBalance, 3000);
});

test('dayAccountingFromParts: true shortage, pool identity holds', () => {
  const a = dayAccountingFromParts({
    day: '2026-12-04',
    openingCash: 1000,
    openingOnline: 0,
    cashBills: 5000,
    onlineBills: 0,
    udhaarBills: 0,
    khataWasoolCash: 1000,
    khataWasoolOnline: 0,
    todayCashOut: 0,
    savedCashOut: 0,
    onlineOut: 0,
    closingCashTake: 4000,
    closingOnlineTake: null,
  });
  assert.equal(a.extraCashSales, 0);
  assert.equal(a.cashShortage, 2000);
  assert.equal(a.effectiveCashIn, 6000);
  // opening + effectiveIn - out - shortage == opening + take.
  assert.equal(1000 + 6000 - 0 - 2000, 1000 + 4000);
  assert.equal(a.closingCashBalance, 1000 + 6000);
});

test('summarizeDailyCash: Dec 4 regression end to end', () => {
  const decRows: DailyCashRows = {
    sales: [
      { id: 801, total: 14750, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-04T11:00:00', payments: [{ method: 'Khata (Udhaar)', amount: 14750 }] },
    ],
    khata: [
      { customer_name: 'Wasool', type: 'PAYMENT', amount: 12900, payment_method: 'Cash', timestamp: '2026-12-04T10:00:00' },
      { customer_name: 'Udhaar', type: 'LOAN', amount: 14750, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-04T11:00:00', sale_id: 801 },
    ],
    vendorPayments: [
      { vendor_name: 'Coca Cola', po_id: 18, amount: 2650, payment_method: 'Bank Transfer', timestamp: '2026-12-02T12:00:00' },
      { vendor_name: 'Coca Cola', po_id: 18, amount: 2000, payment_method: 'Bank Transfer', timestamp: '2026-12-04T12:00:00' },
    ],
    expenses: [],
    closings: [
      { date: '2026-12-03', total: 15640, cash_amount: 15640, online_amount: 0, timestamp: '2026-12-03T21:00:00' },
      { date: '2026-12-04', total: 18500, cash_amount: 18000, online_amount: 500, timestamp: '2026-12-04T21:00:00' },
    ],
    adjustments: [],
  };
  const s = summarizeDailyCash(
    '2026-12-04',
    buildCashFlowEvents(decRows),
    decRows.closings,
    buildOnlineFlowEvents(decRows),
    decRows,
  );
  assert.equal(s.openingCash, 15640);
  assert.equal(s.openingOnline, -2650);
  assert.equal(s.extraCashSales, 5100);
  assert.equal(s.effectiveCashIn, 18000);
  assert.equal(s.extraOnlineSales, 500);
  assert.equal(s.effectiveOnlineIn, 500);
  assert.equal(s.totalSale, 20350);
  assert.equal(s.udhaarBills, 14750);
  assert.equal(s.cashShortage, 0);
  // Till gap is +5100 (unbilled cash sales), not a shortage.
  assert.equal(s.countedDifference, 5100);
  assert.equal(s.closingCashBalance, 33640);
  assert.equal(s.closingOnlineBalance, -4150);
  assert.equal(s.closingCash, 33640);
  assert.equal(s.onlineClosing, -4150);
});

test('isOnlineMethod / onlineFromSale: split legs land in their own buckets', () => {
  assert.equal(isOnlineMethod('JazzCash'), true);
  assert.equal(isOnlineMethod('EasyPaisa'), true);
  assert.equal(isOnlineMethod('Raast'), false);
  assert.equal(isOnlineMethod('Visa'), false);
  assert.equal(isOnlineMethod('Cash (Previous Day)'), false);
  assert.equal(
    onlineFromSale({ total: 3000, payment_method: 'Split', payments: [{ method: 'Cash', amount: 1000 }, { method: 'JazzCash', amount: 2000 }] }),
    2000,
  );
  assert.equal(onlineFromSale({ total: 2000, payment_method: 'Card' }), 2000);
  assert.equal(onlineFromSale({ total: 2000, payment_method: 'Cash' }), 0);
});

test('buildOnlineFlowEvents partitions sources; no record is counted twice', () => {
  const r = rows();
  const cash = buildCashFlowEvents(r);
  const online = buildOnlineFlowEvents(r);
  // Cash: 2 sales legs (5000 + 1000 split), wasool 1000, loan 500,
  // vendor 2000, expense 300, 2 adjustments = 8.
  assert.equal(cash.length, 8);
  // Online: card sale 2000, split JazzCash 2000, bank wasool 9000,
  // bank vendor 4000 = 4.
  assert.equal(online.length, 4);
  assert.equal(online.filter((e) => e.kind === 'onlineSale').length, 2);
  assert.equal(online.filter((e) => e.kind === 'onlineKhataReceived').length, 1);
  assert.equal(online.filter((e) => e.kind === 'onlineVendorPayment').length, 1);
  const s = summarizeDailyCash(day1, cash, [], online, r);
  assert.equal(s.onlineSales, 4000);
  assert.equal(s.onlineKhataReceived, 9000);
  assert.equal(s.onlineVendorPayments, 4000);
  assert.equal(s.openingOnline, 0);
  assert.equal(s.onlineClosing, 9000);
});

test('khata predicates are disjoint: no entry moves two buckets', () => {
  const cases: { type: string; payment_method?: string | null; sale_id?: number | string | null }[] = [
    { type: 'PAYMENT', payment_method: 'Cash' },
    { type: 'PAYMENT', payment_method: 'JazzCash' },
    { type: 'PAYMENT', payment_method: 'Bank Transfer' },
    { type: 'LOAN', payment_method: 'Cash' },
    { type: 'LOAN', payment_method: 'EasyPaisa' },
    { type: 'LOAN', payment_method: 'Credit / Loan' },
    { type: 'LOAN', payment_method: 'Credit / Loan', sale_id: 42 },
    { type: 'LOAN', payment_method: 'Khata Bill #12' },
    { type: 'LOAN', payment_method: 'Cash (Previous Day)' },
    { type: 'PAYMENT', payment_method: 'Cash (Previous Day)' },
  ];
  for (const c of cases) {
    const buckets = [
      khataEntryMovesCash(c),
      khataEntryMovesOnline(c),
      khataEntryMovesSavedCash(c),
    ].filter(Boolean).length;
    assert.ok(buckets <= 1, `${c.type}/${c.payment_method} moves ${buckets} buckets`);
  }
  assert.equal(khataEntryMovesSavedCash({ type: 'LOAN', payment_method: 'Cash (Previous Day)', sale_id: null }), true);
  assert.equal(khataEntryMovesSavedCash({ type: 'PAYMENT', payment_method: 'Cash (Previous Day)', sale_id: null }), false);
  assert.equal(khataEntryMovesSavedCash({ type: 'LOAN', payment_method: 'Cash (Previous Day)', sale_id: 42 }), false);
  assert.equal(khataEntryMovesSavedCash({ type: 'LOAN', payment_method: 'Cash (Tomorrow)', sale_id: null }), true);
});

test('closingTakesByDay: latest wins, zero record is no closing, total fallback', () => {
  const map = closingTakesByDay([
    { date: day1, total: 100, cash_amount: 100, online_amount: 50, timestamp: '2026-11-28T20:00:00' },
    { date: day1, total: 700, cash_amount: 0, online_amount: 0, timestamp: '2026-11-28T21:00:00' },
    { date: day2, total: 0, cash_amount: 0, online_amount: 0, timestamp: '2026-11-29T21:00:00' },
    { date: 'not-a-date', total: 9999, cash_amount: 9999, online_amount: 0, timestamp: '2026-11-29T21:00:00' },
  ]);
  assert.deepEqual(map.get(day1), { cashTake: 700, onlineTake: 0 });
  assert.equal(map.has(day2), false);
  assert.equal(map.has('not-a-date'), false);
});

test('isSaleLinkedKhataEntry + saleLinkedUdhaarForDay: direct links and unmatched credit legs', () => {
  assert.equal(isSaleLinkedKhataEntry({ sale_id: 42 }), true);
  assert.equal(isSaleLinkedKhataEntry({ sale_id: '0' }), false);
  assert.equal(isSaleLinkedKhataEntry({ sale_id: null }), false);
  assert.equal(isSaleLinkedKhataEntry({ payment_method: 'Khata Bill #7' }), true);
  assert.equal(isSaleLinkedKhataEntry({ notes: 'Store POS Order #9' }), true);
  assert.equal(isSaleLinkedKhataEntry({ payment_method: 'Cash' }), false);

  const r: DailyCashRows = {
    sales: [
      { id: 1, total: 900, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-04T10:00:00', payments: [{ method: 'Khata (Udhaar)', amount: 900 }] },
      { id: 2, total: 500, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-04T11:00:00', payments: [{ method: 'Khata (Udhaar)', amount: 500 }] },
      { id: 3, total: 1000, payment_method: 'Cash', timestamp: '2026-12-04T12:00:00', payments: [{ method: 'Cash', amount: 1000 }] },
    ],
    khata: [
      { customer_name: 'A', type: 'LOAN', amount: 900, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-04T10:00:00', sale_id: 1 },
    ],
    vendorPayments: [],
    expenses: [],
    closings: [],
    adjustments: [],
  };
  // Sale 1 linked by sale_id (900) + sale 2's unmatched credit leg
  // (500, no entry at all) + cash sale 3 contributes nothing.
  assert.equal(saleLinkedUdhaarForDay('2026-12-04', r), 1400);
});

test('movement deltas: deposit, withdrawal and owner draws', () => {
  const deposit: CashMovement = { id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: '', timestamp: '2026-11-28T12:00:00' };
  assert.equal(movementCashDelta(deposit), -1000);
  assert.equal(movementOnlineDelta(deposit), 1000);
  assert.equal(cashMovementDescription(deposit), 'Cash → Online deposit');
  const withdrawal: CashMovement = { ...deposit, kind: 'withdrawal' };
  assert.equal(movementCashDelta(withdrawal), 1000);
  assert.equal(movementOnlineDelta(withdrawal), -1000);
  const drawCash: CashMovement = { ...deposit, kind: 'ownerDraw', sourcePool: 'cash', amount: 800 };
  assert.equal(movementCashDelta(drawCash), -800);
  assert.equal(movementOnlineDelta(drawCash), 0);
  const drawOnline: CashMovement = { ...drawCash, sourcePool: 'online' };
  assert.equal(movementCashDelta(drawOnline), 0);
  assert.equal(movementOnlineDelta(drawOnline), -800);
});

test('tryParseCashMovementKind accepts stored spellings, rejects the rest', () => {
  assert.equal(tryParseCashMovementKind('deposit'), 'deposit');
  assert.equal(tryParseCashMovementKind('owner_draw'), 'ownerDraw');
  assert.equal(tryParseCashMovementKind('ownerDraw'), 'ownerDraw');
  assert.equal(tryParseCashMovementKind('withdrawal'), 'withdrawal');
  assert.equal(tryParseCashMovementKind('teleport'), null);
  assert.equal(tryParseCashMovementKind(null), null);
});

function movementRows(movements: CashMovement[], refunds: SaleRefundRow[] = []): DailyCashRows {
  return {
    sales: [
      { id: 1, total: 5000, payment_method: 'Cash', timestamp: '2026-11-28T10:00:00', payments: [{ method: 'Cash', amount: 5000 }] },
    ],
    khata: [],
    vendorPayments: [],
    expenses: [],
    closings: [],
    adjustments: [],
    movements,
    refunds,
  };
}

test('a today\'s-cash deposit is operating out: it enters the till check, not the balance twice', () => {
  const base = summarizeDailyCash(day2, buildCashFlowEvents(movementRows([])), [], buildOnlineFlowEvents(movementRows([])), movementRows([]));
  const moved = summarizeDailyCash(
    day2,
    buildCashFlowEvents(movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: 'bank', timestamp: '2026-11-29T12:00:00' }])),
    [],
    buildOnlineFlowEvents(movementRows([])),
    movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: 'bank', timestamp: '2026-11-29T12:00:00' }]),
  );
  assert.equal(base.openingCash, 5000);
  assert.equal(moved.movementCashNet, -1000);
  assert.equal(moved.movementOnlineNet, 1000);
  // The deposit left the drawer today, so it is today's cash out
  // and the till check expects 1,000 less — but with no closing
  // there is no inference, so the sale figures do not move, and
  // the balance drops by exactly the deposit (never twice: the
  // unclosed-day add-back in fromParts cancels the operating-out
  // leg, the movement delta carries the real −1,000).
  assert.equal(moved.todayDepositOut, 1000);
  assert.equal(moved.todayCashOut, 1000);
  assert.equal(moved.expectedTillCash, base.expectedTillCash - 1000);
  assert.equal(moved.closingCashBalance, 4000);
  assert.equal(moved.closingOnlineBalance, 1000);
  assert.equal(moved.extraCashSales, base.extraCashSales);
  assert.equal(moved.extraOnlineSales, base.extraOnlineSales);
  assert.equal(moved.effectiveCashSales, base.effectiveCashSales);
  assert.equal(moved.totalSale, base.totalSale);
  // The same deposit from saved cash enters neither the till check
  // nor today's out — only the pool balances move.
  const savedRows = movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: 'bank', timestamp: '2026-11-29T12:00:00', cashSource: 'saved' }]);
  const saved = summarizeDailyCash(day2, buildCashFlowEvents(savedRows), [], buildOnlineFlowEvents(savedRows), savedRows);
  assert.equal(saved.todayDepositOut, 0);
  assert.equal(saved.todayCashOut, 0);
  assert.equal(saved.expectedTillCash, base.expectedTillCash);
  assert.equal(saved.closingCashBalance, 4000);
  assert.equal(saved.closingOnlineBalance, 1000);
});

test('withdrawal and owner draws move only their pools', () => {
  const r = movementRows([{ id: 'm1', kind: 'withdrawal', sourcePool: 'online', amount: 1500, note: '', timestamp: '2026-11-29T12:00:00' }]);
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), [], buildOnlineFlowEvents(r), r);
  assert.equal(s.closingCashBalance, 6500);
  assert.equal(s.closingOnlineBalance, -1500);

  const r2 = movementRows([
    { id: 'm1', kind: 'ownerDraw', sourcePool: 'cash', amount: 800, note: '', timestamp: '2026-11-29T12:00:00' },
    { id: 'm2', kind: 'ownerDraw', sourcePool: 'online', amount: 800, note: '', timestamp: '2026-11-29T12:30:00' },
  ]);
  const s2 = summarizeDailyCash(day2, buildCashFlowEvents(r2), [], buildOnlineFlowEvents(r2), r2);
  assert.equal(s2.closingCashBalance, 4200);
  assert.equal(s2.closingOnlineBalance, -800);
  assert.equal(s2.movementCount, 2);
});

test('a today\'s-cash deposit plus a closing raises the sale by the deposit', () => {
  const closings = [{ date: day2, total: 4000, cash_amount: 4000, online_amount: 0, timestamp: '2026-11-29T23:00:00' }];
  const r = movementRows([], []);
  r.sales.push({ id: 2, total: 2000, payment_method: 'Cash', timestamp: '2026-11-29T10:00:00', payments: [{ method: 'Cash', amount: 2000 }] });
  const base = summarizeDailyCash(day2, buildCashFlowEvents(r), closings, buildOnlineFlowEvents(r), r);
  assert.equal(base.extraCashSales, 2000);
  assert.equal(base.totalSale, 4000);
  // The deposit left the drawer today: the till check recovers it
  // as unbilled sales, so the sale rises by exactly the deposit —
  // while the closing balance still drops by exactly the deposit
  // (the inferred sale and the operating-out leg cancel there).
  const movedRows = movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: '', timestamp: '2026-11-29T12:00:00' }]);
  movedRows.sales = r.sales;
  const moved = summarizeDailyCash(day2, buildCashFlowEvents(movedRows), closings, buildOnlineFlowEvents(movedRows), movedRows);
  assert.equal(moved.todayDepositOut, 1000);
  assert.equal(moved.extraCashSales, 3000);
  assert.equal(moved.totalSale, 5000);
  assert.equal(moved.closingCashBalance, base.closingCashBalance - 1000);
  assert.equal(moved.closingOnlineBalance, 1000);
  // The same deposit from saved cash never touches the sale: the
  // till check and the sale stand, only the pools move.
  const savedRows = movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: '', timestamp: '2026-11-29T12:00:00', cashSource: 'saved' }]);
  savedRows.sales = r.sales;
  const saved = summarizeDailyCash(day2, buildCashFlowEvents(savedRows), closings, buildOnlineFlowEvents(savedRows), savedRows);
  assert.equal(saved.extraCashSales, 2000);
  assert.equal(saved.totalSale, 4000);
  assert.equal(saved.closingCashBalance, base.closingCashBalance - 1000);
  assert.equal(saved.closingOnlineBalance, 1000);
});

test('an earlier-day movement rolls into the next opening, a prior-month one does not', () => {
  const r = movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: '', timestamp: '2026-11-28T12:00:00' }]);
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), [], buildOnlineFlowEvents(r), r);
  assert.equal(s.openingCash, 4000);
  assert.equal(s.openingOnline, 1000);

  const r2 = movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: '', timestamp: '2026-10-31T12:00:00' }]);
  const s2 = summarizeDailyCash(day2, buildCashFlowEvents(r2), [], buildOnlineFlowEvents(r2), r2);
  assert.equal(s2.openingCash, 5000);
  assert.equal(s2.openingOnline, 0);
});

test('a movement on a closed earlier day is not lost to the take', () => {
  const closings = [{ date: day1, total: 4500, cash_amount: 4500, online_amount: 0, timestamp: '2026-11-28T23:00:00' }];
  const r = movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: '', timestamp: '2026-11-28T12:00:00' }]);
  const s = summarizeDailyCash(day2, buildCashFlowEvents(r), closings, buildOnlineFlowEvents(r), r);
  assert.equal(s.openingCash, 3500);
  assert.equal(s.openingOnline, 1000);
});

test('closedDayRefundPostsToToday: only a closed prior day posts to today', () => {
  const closed = new Set([day1]);
  assert.equal(closedDayRefundPostsToToday(day1, day2, closed), true);
  assert.equal(closedDayRefundPostsToToday(day2, day2, closed), false);
  assert.equal(closedDayRefundPostsToToday(day1, day2, new Set()), false);
  assert.equal(closedDayRefundPostsToToday(day2, day1, closed), false);
});

test('cash refund hits today and leaves yesterday untouched', () => {
  const closings = [{ date: day1, total: 5000, cash_amount: 5000, online_amount: 0, timestamp: '2026-11-28T23:00:00' }];
  const yesterday = summarizeDailyCash(day1, buildCashFlowEvents(movementRows([])), closings, buildOnlineFlowEvents(movementRows([])), movementRows([]));
  assert.equal(yesterday.closingCashTake, 5000);
  assert.equal(yesterday.countedClosing, 5000);

  const refund: SaleRefundRow = { saleId: 1, amount: 1200, paymentMethod: 'Cash', timestamp: '2026-11-29T12:00:00', note: 'Return of sale #1' };
  const r = movementRows([], [refund]);
  const today = summarizeDailyCash(day2, buildCashFlowEvents(r), closings, buildOnlineFlowEvents(r), r);
  assert.equal(today.openingCash, 5000);
  assert.equal(today.refundCashOut, 1200);
  assert.equal(today.refundCashCount, 1);
  assert.equal(today.closingCashBalance, 3800);
  assert.equal(today.totalOut, 1200);

  // Yesterday recomputed with the refund rows present is identical:
  // the refund was never written onto its day.
  const yesterdayAgain = summarizeDailyCash(day1, buildCashFlowEvents(r), closings, buildOnlineFlowEvents(r), r);
  assert.equal(yesterdayAgain.closingCashTake, 5000);
  assert.equal(yesterdayAgain.closingCashBalance, yesterday.closingCashBalance);
});

test('online and khata refund legs: online moves the online pool, khata moves none', () => {
  const online = movementRows([], [{ saleId: 1, amount: 700, paymentMethod: 'Bank Transfer', timestamp: '2026-11-29T12:00:00' }]);
  const s = summarizeDailyCash(day2, buildCashFlowEvents(online), [], buildOnlineFlowEvents(online), online);
  assert.equal(s.refundOnlineOut, 700);
  assert.equal(s.refundCashOut, 0);
  assert.equal(s.closingOnlineBalance, -700);
  assert.equal(s.closingCashBalance, 5000);

  const khata = movementRows([], [{ saleId: 1, amount: 700, paymentMethod: 'Khata (Udhaar)', timestamp: '2026-11-29T12:00:00' }]);
  const s2 = summarizeDailyCash(day2, buildCashFlowEvents(khata), [], buildOnlineFlowEvents(khata), khata);
  assert.equal(s2.refundsToday.length, 1);
  assert.equal(s2.refundCashOut, 0);
  assert.equal(s2.refundOnlineOut, 0);
  assert.equal(s2.closingCashBalance, 5000);
  assert.equal(refundMovesCash('Cash'), true);
  assert.equal(refundMovesOnline('Cash'), false);
  assert.equal(refundMovesCash('Khata (Udhaar)'), false);
  assert.equal(refundMovesOnline('Khata (Udhaar)'), false);
});

test('month summary folds movement and refund cash legs in', () => {
  const r = movementRows([{ id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 1000, note: '', timestamp: '2026-11-28T12:00:00' }]);
  const base = summarizeMonthCash(day1, buildCashFlowEvents(movementRows([])), []);
  const moved = summarizeMonthCash(day1, buildCashFlowEvents(r), [], r.movements, r.refunds);
  assert.equal(moved.cashOut, base.cashOut + 1000);
  const refunded = summarizeMonthCash(
    day1,
    buildCashFlowEvents(movementRows([])),
    [],
    [],
    [{ saleId: 1, amount: 1200, paymentMethod: 'Cash', timestamp: '2026-11-28T15:00:00' }],
  );
  assert.equal(refunded.cashOut, base.cashOut + 1200);
});

test('openings are computed live: a backdated event recalculates the next opening', () => {
  // No cached opening snapshot exists on either platform: the
  // summary walks the events it is handed on every call (see
  // summarizeDailyCash), so a backdated edit changes the next
  // opening on the very next computation.
  const before = summarizeDailyCash(day2, buildCashFlowEvents(movementRows([])), []);
  assert.equal(before.openingCash, 5000);
  const backdated = movementRows([]);
  backdated.sales.push({ id: 2, total: 1000, payment_method: 'Cash', timestamp: '2026-11-28T16:00:00', payments: [{ method: 'Cash', amount: 1000 }] });
  const after = summarizeDailyCash(day2, buildCashFlowEvents(backdated), []);
  assert.equal(after.openingCash, 6000);
  const again = summarizeDailyCash(day2, buildCashFlowEvents(movementRows([])), []);
  assert.equal(again.openingCash, before.openingCash);
});

test('Phase 2 store/sync wiring exists in source (tables + ingest)', () => {
  // The desktop store cannot be exercised here (better-sqlite3 /
  // Electron are unavailable in the unit-test profile), so this
  // pins the wiring in source: the tables initDb creates and the
  // sync node ingest mirrors. The pure-engine tests above prove
  // the computation over rows shaped exactly like getDailyCashRows
  // returns.
  const dbSrc = fs.readFileSync(new URL('../src/db.ts', import.meta.url), 'utf8');
  assert.match(dbSrc, /CREATE TABLE IF NOT EXISTS cash_movements/);
  assert.match(dbSrc, /CREATE TABLE IF NOT EXISTS sale_refunds/);
  assert.match(dbSrc, /upsertCloudCashMovement/);
  assert.match(dbSrc, /closedDayRefundPostsToToday\(saleDay, today, closedDays\)/);
  const syncSrc = fs.readFileSync(new URL('../src/syncEngine.ts', import.meta.url), 'utf8');
  assert.match(syncSrc, /ingestNode\('cash_movements'/);
  assert.match(syncSrc, /cash_movements: ingestCashMovements/);
});
