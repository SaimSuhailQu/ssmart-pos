import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { computeTotals, fromMajor, mulQty, sum } from '../src/core/money.ts';
import {
  buildCashFlowEvents,
  buildOnlineFlowEvents,
  summarizeDailyCash,
  tryParseCashMovementKind,
  type CashMovement,
  type DailyCashRows,
  type SaleRefundRow,
} from '../src/utils/dailyCash.ts';

/**
 * Ledger parity fixtures: the canonical cases in
 * `fixtures/ledger_parity.json`, shared with the phone suite
 * (`flutter_admin_app/test/ledger_parity_test.dart`). Both suites read
 * the same file, so the desktop computation (`src/core/money.ts` +
 * `src/utils/dailyCash.ts`) and the phone computation
 * (`lib/models/daily_cash.dart` + `khata_utils.dart`) cannot drift
 * apart silently: a behaviour change on either side breaks this test
 * unless the fixture itself is updated with the new figures.
 *
 * The fixture records use the Firebase/snake_case shape both sides
 * already read. The only adaptation here is structural: fixture sales
 * carry `id` as a string and a nullable `payments` list, and fixture
 * khata/vendor rows carry the display fields the desktop row type
 * does not need — this file picks the desktop row shape out of each
 * record. The money figures are never transformed.
 *
 * Cases with an `expectedDesktop` override assert that override here:
 * the desktop expense rows carry no payment method, so an
 * online-method expense lands in cash (see the fixture meta
 * `knownDivergences`). The phone asserts `expected` + `expectedOnline`
 * for the same case. The override is the documented divergence, not a
 * fudge: removing it must come with a payment-method column on desktop
 * expenses, never a quiet edit. Since v2.7.44 the desktop has an
 * online section too, so this suite also asserts `expectedOnline`
 * (or `expectedDesktopOnline` where the expense divergence bites).
 *
 * The khata-balance cases assert the SQL rule in `src/db.ts`
 * (`COALESCE(SUM(CASE WHEN type='LOAN' THEN amount ELSE -amount END), 0)`
 * over the non-tombstoned rows) through the same rule written over
 * plain rows: the suite cannot open SQLite (better-sqlite3 has no
 * binding under `node --test`), so the executable form of the rule
 * lives here, labelled, next to the fixture — if the SQL changes,
 * this reducer and the fixture change together.
 */

const TOLERANCE = 0.005;

const fixturePath = new URL('../fixtures/ledger_parity.json', import.meta.url);
const fixture = JSON.parse(readFileSync(fixturePath, 'utf8'));

function closeTo(actual: number, expected: number, label: string): void {
  assert.ok(
    Math.abs(actual - expected) <= TOLERANCE,
    `${label}: expected ${expected}, got ${actual}`,
  );
}

function assertSummary(
  summary: ReturnType<typeof summarizeDailyCash>,
  expected: Record<string, number | boolean | null>,
  caseId: string,
): void {
  for (const [key, value] of Object.entries(expected)) {
    const actual = (summary as unknown as Record<string, unknown>)[key];
    if (value === null) {
      assert.equal(actual, null, `${caseId} ${key}: expected null, got ${actual}`);
    } else if (typeof value === 'boolean') {
      assert.equal(actual, value, `${caseId} ${key}`);
    } else {
      assert.equal(typeof actual, 'number', `${caseId} ${key} should be a number`);
      closeTo(actual as number, value, `${caseId} ${key}`);
    }
  }
}

function toRows(c: Record<string, any>): DailyCashRows {
  return {
    sales: (c.sales ?? []).map((s: Record<string, any>) => ({
      id: Number(s.id),
      total: s.total,
      payment_method: s.payment_method,
      timestamp: s.timestamp,
      payments: s.payments ?? undefined,
    })),
    khata: (c.khata ?? []).map((k: Record<string, any>) => ({
      customer_name: k.customer_name ?? '',
      type: k.type,
      amount: k.amount,
      payment_method: k.payment_method,
      timestamp: k.timestamp,
      sale_id: k.sale_id ?? null,
      notes: k.notes ?? null,
    })),
    vendorPayments: (c.vendorPayments ?? []).map((p: Record<string, any>) => ({
      vendor_name: p.vendor_name,
      po_id: p.po_id ?? null,
      amount: p.amount,
      payment_method: p.payment_method,
      timestamp: p.timestamp,
    })),
    expenses: (c.expenses ?? []).map((e: Record<string, any>) => ({
      amount: e.amount,
      description: e.description,
      category: e.category,
      timestamp: e.timestamp,
    })),
    closings: (c.closings ?? []).map((cl: Record<string, any>) => ({
      date: cl.date,
      total: cl.total,
      cash_amount: cl.cash_amount,
      online_amount: cl.online_amount ?? 0,
      timestamp: cl.timestamp,
    })),
    adjustments: (c.adjustments ?? []).map((a: Record<string, any>) => ({
      amount: a.amount,
      reason: a.reason,
      timestamp: a.timestamp,
    })),
    // Phase 3: movements/refunds ride in the fixture like the other
    // rows. The parsing mirrors getDailyCashRows in src/db.ts:
    // unrecognised movement kinds and non-positive amounts are
    // skipped, never invented.
    movements: (c.movements ?? [])
      .map((m: Record<string, any>): CashMovement | null => {
        const kind = tryParseCashMovementKind(m.kind);
        if (kind === null || !(m.amount > 0)) return null;
        return {
          id: String(m.id ?? ''),
          kind,
          sourcePool: m.source_pool === 'online' ? 'online' : 'cash',
          amount: m.amount,
          note: m.note ?? '',
          timestamp: m.timestamp,
        };
      })
      .filter((m: CashMovement | null): m is CashMovement => m !== null),
    refunds: (c.refunds ?? []).map((r: Record<string, any>): SaleRefundRow => ({
      saleId: Number(r.sale_id),
      amount: r.amount,
      paymentMethod: r.payment_method,
      timestamp: r.timestamp,
      note: r.note ?? '',
    })),
  };
}

for (const c of fixture.dailyCashCases as Record<string, any>[]) {
  test(`ledger parity: ${c.id}`, () => {
    const rows = toRows(c);
    const events = buildCashFlowEvents(rows);
    const onlineEvents = buildOnlineFlowEvents(rows);
    const summary = summarizeDailyCash(
      c.day,
      events,
      rows.closings,
      onlineEvents,
      rows,
      rows.movements,
      rows.refunds,
    );
    // The desktop expense rows carry no payment method: cases that
    // differ assert the documented desktop figures.
    assertSummary(summary, c.expectedDesktop ?? c.expected, c.id);
    // Movements/refunds never move totalSale: assert the desktop
    // hero figure from the same fixture when the case pins it.
    if (c.expectedTotalSale != null) {
      assertSummary(summary, { totalSale: c.expectedTotalSale }, `${c.id} totalSale`);
    }
    // The online section mirrors the phone except where the expense
    // divergence bites (expectedDesktopOnline).
    if (c.expectedOnline != null) {
      assertSummary(
        summary,
        c.expectedDesktopOnline ?? c.expectedOnline,
        `${c.id} online`,
      );
    }
  });
}

/** The executable form of the khata-balance SQL rule in `src/db.ts`. */
function khataBalanceSqlMirror(
  entries: unknown,
  deletedKeys: string[],
): number {
  const deleted = new Set(deletedKeys);
  let balance = 0;
  const processEntry = (e: Record<string, any>, rawKey?: string) => {
    if (rawKey !== undefined && deleted.has(rawKey)) return;
    for (const field of ['sync_id', 'id', 'key', 'raw_key']) {
      const v = e[field];
      if (v !== undefined && v !== null && String(v) !== '' && deleted.has(String(v))) {
        return;
      }
    }
    const type = String(e.type ?? 'LOAN').toUpperCase();
    const amount =
      typeof e.amount === 'number' ? e.amount : Number.parseFloat(String(e.amount ?? '0')) || 0;
    balance += type === 'LOAN' ? amount : -amount;
  };
  if (entries !== null && typeof entries === 'object' && !Array.isArray(entries)) {
    for (const [k, e] of Object.entries(entries as Record<string, unknown>)) {
      if (e !== null && typeof e === 'object') {
        processEntry(e as Record<string, any>, k);
      }
    }
  } else if (Array.isArray(entries)) {
    for (const e of entries) {
      if (e !== null && typeof e === 'object') {
        processEntry(e as Record<string, any>);
      }
    }
  }
  return balance;
}

for (const c of fixture.khataBalanceCases as Record<string, any>[]) {
  test(`ledger parity khata balance: ${c.id}`, () => {
    const balance = khataBalanceSqlMirror(c.entries, c.deletedKeys ?? []);
    closeTo(balance, c.expected, c.id);
  });
}

for (const c of fixture.roundingCases as Record<string, any>[]) {
  test(`ledger parity rounding: ${c.id}`, () => {
    const subtotal = sum(
      c.lines.map((l: { price: number; qty: number }) =>
        mulQty(fromMajor(l.price), l.qty),
      ),
    );
    const totals = computeTotals({
      subtotal,
      discountMinor: c.discountMinor,
      taxRateBps: c.taxRateBps,
    });
    closeTo(totals.subtotal.minor, c.expectedSubtotalMinor, `${c.id} subtotal`);
    closeTo(totals.tax.minor, c.expectedTaxMinor, `${c.id} tax`);
    closeTo(totals.total.minor, c.expectedTotalMinor, `${c.id} total`);
  });
}
