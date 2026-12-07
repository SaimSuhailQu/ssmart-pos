// Unit tests for the v2.7.97 wasool-in-sale rule (the desktop port of
// the phone's rule): wasool counts in the sale ONLY for credit given
// TODAY (same-day); wasool for older credit never counts. Today's-cash
// deposits are operating out, net of the correction-paired portion.
// Run with: npm test (node --test, no extra deps)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  availableSavedCashPile,
  buildCashFlowEvents,
  buildOnlineFlowEvents,
  cashMethodForSource,
  cashMovementDescription,
  cashMovementSourceSuffix,
  cashSourceForMethod,
  movementCashDelta,
  movementOnlineDelta,
  operatingDepositOut,
  summarizeDailyCash,
  type CashMovement,
  type DailyCashRows,
} from '../src/utils/dailyCash.ts';

// Dec 7, current card figures (a 700 wasool landed after the first
// screenshot): Bills 4,550 = cash 300 + udhaar 4,250; wasool 9,820 =
// same-day 6,000 (the loan repayment — the read-time match proves it:
// same customer, same day, same amount as the 6,000 loan) + older
// 3,820; deposits 3,000 (today's) + 6,390 (correction-paired,
// excluded); cash in 25,770; cash out 15,450; opening 9,694 (the Dec
// 6 counted closing); closing 16,810; totalSale 28,330. The 6,000
// loan is the entry under test: its source is the only thing that
// changes between the two rows.
function dec7Rows(loanMethod: string): DailyCashRows {
  return {
    sales: [
      { id: 901, total: 300, payment_method: 'Cash', timestamp: '2026-12-07T10:00:00', payments: [{ method: 'Cash', amount: 300 }] },
      { id: 902, total: 4250, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-07T11:00:00', payments: [{ method: 'Khata (Udhaar)', amount: 4250 }] },
    ],
    khata: [
      // Two entries, not one 9,820: the 6,000 repayment is from the
      // same customer as the 6,000 loan and matches it (same day,
      // same amount) → same-day; the 3,820 has no match → older.
      { customer_name: 'Loan', type: 'PAYMENT', amount: 6000, payment_method: 'Cash', timestamp: '2026-12-07T12:00:00' },
      { customer_name: 'Wasool', type: 'PAYMENT', amount: 3820, payment_method: 'Cash', timestamp: '2026-12-07T12:00:00' },
      { customer_name: 'Udhaar', type: 'LOAN', amount: 4250, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-07T11:00:00', sale_id: 902 },
      { customer_name: 'Loan', type: 'LOAN', amount: 6000, payment_method: loanMethod, timestamp: '2026-12-07T12:30:00' },
    ],
    vendorPayments: [
      { vendor_name: 'Vendor', po_id: 18, amount: 4450, payment_method: 'Cash', timestamp: '2026-12-07T13:00:00' },
      { vendor_name: 'Zia', po_id: 19, amount: 2000, payment_method: 'Cash (Previous Day)', timestamp: '2026-12-07T19:55:00' },
    ],
    expenses: [],
    closings: [
      { date: '2026-12-06', total: 9694, cash_amount: 9694, online_amount: 0, timestamp: '2026-12-06T21:00:00' },
      { date: '2026-12-07', total: 14450, cash_amount: 12320, online_amount: 2130, timestamp: '2026-12-07T21:00:00' },
    ],
    adjustments: [
      { amount: 6390, reason: 'Drawer correction', timestamp: '2026-12-07T12:00:00' },
      { amount: -4, reason: 'Drawer correction', timestamp: '2026-12-07T12:00:00' },
    ],
    movements: [
      { id: 'm1', kind: 'deposit', sourcePool: 'cash', amount: 3000, note: '', timestamp: '2026-12-07T12:00:00', cashSource: 'today' },
      { id: 'm2', kind: 'deposit', sourcePool: 'cash', amount: 6390, note: '', timestamp: '2026-12-07T12:00:00', cashSource: 'today' },
      { id: 'm3', kind: 'ownerDraw', sourcePool: 'cash', amount: 200, note: 'Mama 10 10 wala', timestamp: '2026-12-07T12:00:00', cashSource: 'saved' },
    ],
    refunds: [],
  };
}

function dec7Summary(loanMethod: string) {
  const rows = dec7Rows(loanMethod);
  return summarizeDailyCash(
    '2026-12-07',
    buildCashFlowEvents(rows),
    rows.closings,
    buildOnlineFlowEvents(rows),
    rows,
  );
}

test('cash source derivation: today is Cash, yesterday is Cash (Previous Day)', () => {
  assert.equal(cashMethodForSource('today'), 'Cash');
  assert.equal(cashMethodForSource('saved'), 'Cash (Previous Day)');
  assert.equal(cashSourceForMethod('Cash'), 'today');
  assert.equal(cashSourceForMethod('Cash (Previous Day)'), 'saved');
  assert.equal(cashSourceForMethod('Cash (Tomorrow)'), 'saved');
  assert.equal(cashSourceForMethod('Bank Transfer'), null);
  assert.equal(cashSourceForMethod('JazzCash'), null);
  assert.equal(cashSourceForMethod('Credit / Loan'), null);
});

test('movement cash source: suffix is display only, deltas never move', () => {
  const base: CashMovement = { id: 'm', kind: 'deposit', sourcePool: 'cash', amount: 3000, note: '', timestamp: '2026-12-07T12:00:00' };
  const today: CashMovement = { ...base, cashSource: 'today' };
  const saved: CashMovement = { ...base, cashSource: 'saved' };
  assert.equal(cashMovementSourceSuffix(base), '');
  assert.equal(cashMovementSourceSuffix(today), " · Today's cash");
  assert.equal(cashMovementSourceSuffix(saved), " · Yesterday's cash");
  assert.equal(cashMovementDescription(today), 'Cash → Online deposit');
  assert.equal(movementCashDelta(today), movementCashDelta(base));
  assert.equal(movementCashDelta(saved), movementCashDelta(base));
  assert.equal(movementOnlineDelta(today), movementOnlineDelta(base));
});

test('Dec 7: loan as today\'s cash — the live card figures', () => {
  const s = dec7Summary('Cash');
  assert.equal(s.openingCash, 9694);
  assert.equal(s.hasHistory, true);
  assert.equal(s.cashSales, 300);
  assert.equal(s.udhaarBills, 4250);
  assert.equal(s.khataReceived, 9820);
  assert.equal(s.khataReceivedSameDay, 6000);
  assert.equal(s.khataReceivedOlder, 3820);
  // Vendors 4,450 + loan 6,000 + the 3,000 today's-cash deposit
  // (the 6,390 deposit is correction-paired and excluded).
  assert.equal(s.todayDepositOut, 3000);
  assert.equal(s.todayCashOut, 13450);
  assert.equal(s.savedCashOut, 2000);
  assert.equal(s.extraCashSales, 21650);
  assert.equal(s.extraOnlineSales, 2130);
  assert.equal(s.effectiveCashIn, 25770);
  assert.equal(s.effectiveOnlineIn, 2130);
  assert.equal(s.totalSale, 28330);
  assert.equal(s.movementCashNet, -9590);
  assert.equal(s.closingCashBalance, 16810);
  assert.equal(s.closingCash, 16810);
  // Opening 9,694 + net corrections 6,386 + transfers −9,590 −
  // saved out 2,000 = 4,490 available for a saved-cash payment.
  assert.equal(availableSavedCashPile(s), 4490);
  // The 6,000 loan exceeds the pile — the guard must warn.
  assert.ok(6000 > availableSavedCashPile(s));
});

test('Dec 7: loan as yesterday\'s cash — the figures MUST move', () => {
  const s = dec7Summary('Cash (Previous Day)');
  assert.equal(s.todayCashOut, 7450);
  assert.equal(s.savedCashOut, 8000);
  // The till check now expects −3,330, so 15,650 of the counted
  // 12,320 is unbilled cash — 6,000 less than before.
  assert.equal(s.extraCashSales, 15650);
  assert.equal(s.effectiveCashIn, 19770);
  assert.equal(s.totalSale, 22330);
  assert.equal(s.closingCashBalance, 10810);
  // The pile after the loan: 4,490 − 6,000 = −1,510. The pile could
  // not fund this loan on the app's current figures.
  assert.equal(availableSavedCashPile(s), -1510);
});

test('Dec 7: a deposit source moves the sale, never the closing', () => {
  // Today's-cash deposits are operating out (v2.7.97): they leave
  // the drawer, so they enter the till check and the sale. The same
  // deposits from saved cash never touch the drawer — the sale is
  // 3,000 lower, while the closing balance is identical either way
  // (the movement deltas are the same).
  const withToday = dec7Summary('Cash');
  assert.equal(withToday.totalSale, 28330);
  const rows = dec7Rows('Cash');
  rows.movements = rows.movements!.map((m) =>
    m.kind === 'deposit' ? { ...m, cashSource: 'saved' as const } : m,
  );
  const withSaved = summarizeDailyCash(
    '2026-12-07',
    buildCashFlowEvents(rows),
    rows.closings,
    buildOnlineFlowEvents(rows),
    rows,
  );
  assert.equal(withSaved.totalSale, 25330);
  assert.equal(withSaved.extraCashSales, 18650);
  assert.equal(withSaved.closingCashBalance, withToday.closingCashBalance);
  assert.equal(withSaved.closingCashBalance, 16810);
  // A legacy deposit (no source recorded) counts as today's cash:
  // it left the drawer and the shop had no source recording then.
  const rowsLegacy = dec7Rows('Cash');
  rowsLegacy.movements = rowsLegacy.movements!.map((m) => ({ ...m, cashSource: undefined }));
  const withLegacy = summarizeDailyCash(
    '2026-12-07',
    buildCashFlowEvents(rowsLegacy),
    rowsLegacy.closings,
    buildOnlineFlowEvents(rowsLegacy),
    rowsLegacy,
  );
  assert.equal(withLegacy.totalSale, 28330);
});

test('a correction-paired deposit never inflates the sale', () => {
  // Dec 7 as recorded: deposits 9,390, positive corrections 6,390
  // — only 3,000 counts as operating out.
  const s = dec7Summary('Cash');
  assert.equal(s.todayDepositOut, 3000);
  // Dec 5 shape: a 4,150 deposit with a 4,150 correction — the whole
  // deposit is correction-paired, operating out is 0.
  const deposit = (amount: number, cashSource?: 'today' | 'saved'): CashMovement => ({
    id: 'm', kind: 'deposit', sourcePool: 'cash', amount, note: '', timestamp: '2026-12-07T12:00:00', cashSource,
  });
  assert.equal(operatingDepositOut([deposit(4150, 'today')], 4150), 0);
  assert.equal(operatingDepositOut([deposit(3000, 'today')], 0), 3000);
  assert.equal(operatingDepositOut([deposit(3000, 'saved')], 0), 0);
});

test('on an unclosed day the split moves but the totals do not', () => {
  // No closing record: the fallback total is the recorded bills only,
  // and the closing balance is opening + in − out — the today/saved
  // split cancels in both. This is the one place where the choice
  // genuinely does not move the figures.
  const rowsToday = dec7Rows('Cash');
  rowsToday.closings = [];
  const today = summarizeDailyCash(
    '2026-12-07',
    buildCashFlowEvents(rowsToday),
    rowsToday.closings,
    buildOnlineFlowEvents(rowsToday),
    rowsToday,
  );
  const rowsSaved = dec7Rows('Cash (Previous Day)');
  rowsSaved.closings = [];
  const saved = summarizeDailyCash(
    '2026-12-07',
    buildCashFlowEvents(rowsSaved),
    rowsSaved.closings,
    buildOnlineFlowEvents(rowsSaved),
    rowsSaved,
  );
  assert.equal(today.totalSale, saved.totalSale);
  assert.equal(today.closingCashBalance, saved.closingCashBalance);
  // The deposits are operating out now (v2.7.97): vendors 4,450 +
  // loan 6,000 + deposits 3,000 = 13,450 as today's cash; vendors +
  // deposits 7,450 when the loan is saved.
  assert.equal(today.todayCashOut, 13450);
  assert.equal(saved.todayCashOut, 7450);
  assert.equal(saved.savedCashOut, 8000);
});

test('wasool split: an explicit today field counts, older never does', () => {
  const rows = dec7Rows('Cash');
  // A wasool marked for today's credit counts in the sale without
  // any loan to match; one marked older never does — the cash that
  // came in is the same either way.
  rows.khata = [
    { customer_name: 'Wasool', type: 'PAYMENT', amount: 5000, payment_method: 'Cash', timestamp: '2026-12-07T12:00:00', wasool_for: 'today' },
  ];
  const today = summarizeDailyCash('2026-12-07', buildCashFlowEvents(rows), rows.closings, buildOnlineFlowEvents(rows), rows);
  assert.equal(today.khataReceivedSameDay, 5000);
  assert.equal(today.khataReceivedOlder, 0);
  rows.khata = [
    { customer_name: 'Wasool', type: 'PAYMENT', amount: 5000, payment_method: 'Cash', timestamp: '2026-12-07T12:00:00', wasool_for: 'older' },
  ];
  const older = summarizeDailyCash('2026-12-07', buildCashFlowEvents(rows), rows.closings, buildOnlineFlowEvents(rows), rows);
  assert.equal(older.khataReceivedSameDay, 0);
  assert.equal(older.khataReceivedOlder, 5000);
  assert.equal(older.totalSale, today.totalSale - 5000);
});

test('restatement default: unproven wasool stays older, Dec 4 stays 20,350', () => {
  // Dec 4 as recorded: no cash/online bills, udhaar 14,750, wasool
  // 12,900 with no field and no matching loan, closing 18,000 cash
  // / 500 online. All wasool is older, so the locked figure stands.
  const rows: DailyCashRows = {
    sales: [
      { id: 901, total: 14750, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-04T10:00:00', payments: [{ method: 'Khata (Udhaar)', amount: 14750 }] },
    ],
    khata: [
      { customer_name: 'Wasool', type: 'PAYMENT', amount: 12900, payment_method: 'Cash', timestamp: '2026-12-04T12:00:00' },
    ],
    vendorPayments: [],
    expenses: [],
    closings: [
      { date: '2026-12-04', total: 18500, cash_amount: 18000, online_amount: 500, timestamp: '2026-12-04T21:00:00' },
    ],
    adjustments: [],
    movements: [],
    refunds: [],
  };
  const s = summarizeDailyCash('2026-12-04', buildCashFlowEvents(rows), rows.closings, buildOnlineFlowEvents(rows), rows);
  assert.equal(s.khataReceivedOlder, 12900);
  assert.equal(s.extraCashSales, 5100);
  assert.equal(s.totalSale, 20350);
});
