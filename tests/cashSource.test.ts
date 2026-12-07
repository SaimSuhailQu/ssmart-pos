// Unit tests for the v2.7.96 cash-source selector (the desktop port of
// the phone's CashSourceSelector): the source derivation, the Dec 7
// regression fixture, and the pile guard. Run with: npm test
// (node --test, no extra deps)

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
  summarizeDailyCash,
  type CashMovement,
  type DailyCashRows,
} from '../src/utils/dailyCash.ts';

// Dec 7, current card figures (a 700 wasool landed after the first
// screenshot): Bills 4,550 = cash 300 + udhaar 4,250; unbilled cash
// 12,650; unbilled online 2,130; wasool 9,820; cash in 22,770; cash
// out 12,450; opening 9,694 (the Dec 6 counted closing); closing
// 16,810; totalSale 19,330. The 6,000 loan is the entry under test:
// its source is the only thing that changes between the two rows.
function dec7Rows(loanMethod: string): DailyCashRows {
  return {
    sales: [
      { id: 901, total: 300, payment_method: 'Cash', timestamp: '2026-12-07T10:00:00', payments: [{ method: 'Cash', amount: 300 }] },
      { id: 902, total: 4250, payment_method: 'Khata (Udhaar)', timestamp: '2026-12-07T11:00:00', payments: [{ method: 'Khata (Udhaar)', amount: 4250 }] },
    ],
    khata: [
      { customer_name: 'Wasool', type: 'PAYMENT', amount: 9820, payment_method: 'Cash', timestamp: '2026-12-07T12:00:00' },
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
  assert.equal(s.todayCashOut, 10450);
  assert.equal(s.savedCashOut, 2000);
  assert.equal(s.extraCashSales, 12650);
  assert.equal(s.extraOnlineSales, 2130);
  assert.equal(s.effectiveCashIn, 22770);
  assert.equal(s.effectiveOnlineIn, 2130);
  assert.equal(s.totalSale, 19330);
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
  assert.equal(s.todayCashOut, 4450);
  assert.equal(s.savedCashOut, 8000);
  // The till check now expects 4,970, so only 6,650 of the counted
  // 12,320 is unbilled cash — 6,000 less than before.
  assert.equal(s.extraCashSales, 6650);
  assert.equal(s.effectiveCashIn, 16770);
  assert.equal(s.totalSale, 13330);
  assert.equal(s.closingCashBalance, 10810);
  // The pile after the loan: 4,490 − 6,000 = −1,510. The pile could
  // not fund this loan on the app's current figures.
  assert.equal(availableSavedCashPile(s), -1510);
});

test('Dec 7: a movement source never changes totalSale or closing', () => {
  const withSource = dec7Summary('Cash');
  const rows = dec7Rows('Cash');
  rows.movements = rows.movements!.map((m) => ({ ...m, cashSource: undefined }));
  const withoutSource = summarizeDailyCash(
    '2026-12-07',
    buildCashFlowEvents(rows),
    rows.closings,
    buildOnlineFlowEvents(rows),
    rows,
  );
  assert.equal(withoutSource.totalSale, withSource.totalSale);
  assert.equal(withoutSource.closingCashBalance, withSource.closingCashBalance);
  assert.equal(withoutSource.extraCashSales, withSource.extraCashSales);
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
  assert.equal(today.todayCashOut, 10450);
  assert.equal(saved.todayCashOut, 4450);
  assert.equal(saved.savedCashOut, 8000);
});
