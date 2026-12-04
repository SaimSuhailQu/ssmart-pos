import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import {
  findDuplicateSaleTx,
  isClientTxId,
  newClientTxId,
  recordSaleTx,
  type SaleTxStore,
} from '../src/core/saleTx.ts';

/**
 * Checkout idempotency: attempt ids and the claim rule.
 *
 * The rule is proven against an in-memory Map store implementing the
 * same [SaleTxStore] contract `saveSale` uses over SQLite: check
 * before writing, claim in the same transaction as the sale. The
 * `sale_tx` wiring inside `saveSale` cannot run under `node --test`
 * (`src/db.ts` imports Electron), so the wiring is asserted by
 * source text below — the repo's established pattern for
 * un-importable modules (see `dbInit.test.ts`) — while the rule
 * itself executes here.
 */

class MemoryTxStore implements SaleTxStore {
  readonly claims = new Map<string, number>();

  findSaleId(txId: string): number | null {
    return this.claims.get(txId) ?? null;
  }

  claim(txId: string, saleId: number): void {
    this.claims.set(txId, saleId);
  }
}

/** The saveSale flow over a store: duplicate check, then claim. */
function attemptSale(
  store: SaleTxStore,
  txId: string | undefined,
  freshSaleId: number,
): number {
  const duplicate = findDuplicateSaleTx(store, txId);
  if (duplicate !== null) return duplicate;
  recordSaleTx(store, txId, freshSaleId);
  return freshSaleId;
}

test('newClientTxId mints unique UUID-shaped ids', () => {
  const ids = new Set(Array.from({ length: 200 }, () => newClientTxId()));
  assert.equal(ids.size, 200);
  for (const id of ids) {
    assert.equal(isClientTxId(id), true, id);
  }
});

test('isClientTxId accepts UUIDs and short safe ids', () => {
  assert.equal(isClientTxId(newClientTxId()), true);
  assert.equal(isClientTxId('attempt-1'), true);
  assert.equal(isClientTxId('a'), true);
});

test('isClientTxId rejects empty, over-long, and path-unsafe ids', () => {
  assert.equal(isClientTxId(undefined), false);
  assert.equal(isClientTxId(null), false);
  assert.equal(isClientTxId(42), false);
  assert.equal(isClientTxId(''), false);
  assert.equal(isClientTxId('   '), false);
  assert.equal(isClientTxId('x'.repeat(129)), false);
  assert.equal(isClientTxId('has space'), false);
  assert.equal(isClientTxId('tx/1'), false);
  assert.equal(isClientTxId('../escape'), false);
  assert.equal(isClientTxId('tx?id=1'), false);
});

test('a retried submit with the same id returns the first sale id', () => {
  const store = new MemoryTxStore();
  assert.equal(attemptSale(store, 'attempt-1', 100), 100);
  assert.equal(attemptSale(store, 'attempt-1', 101), 100);
  assert.equal(store.claims.get('attempt-1'), 100);
});

test('a genuinely new checkout gets a new sale id', () => {
  const store = new MemoryTxStore();
  assert.equal(attemptSale(store, 'attempt-1', 100), 100);
  assert.equal(attemptSale(store, 'attempt-2', 101), 101);
});

test('no id means no claim: every submit is a new sale', () => {
  const store = new MemoryTxStore();
  assert.equal(attemptSale(store, undefined, 100), 100);
  assert.equal(attemptSale(store, undefined, 101), 101);
  assert.equal(attemptSale(store, 'not an id!!', 102), 102);
  assert.equal(store.claims.size, 0);
});

test('a claim whose sale never landed resolves retries to the claimed id', () => {
  const store = new MemoryTxStore();
  store.claim('attempt-1', 100);
  assert.equal(attemptSale(store, 'attempt-1', 101), 100);
});

test('saveSale wiring: sale_tx table, pre-write check, same-transaction claim', () => {
  const dbSource = readFileSync(new URL('../src/db.ts', import.meta.url), 'utf8');
  assert.match(dbSource, /CREATE TABLE IF NOT EXISTS sale_tx/);
  assert.match(dbSource, /SELECT sale_id FROM sale_tx WHERE tx_id = \?/);
  assert.match(dbSource, /INSERT INTO sale_tx \(tx_id, sale_id\) VALUES \(\?, \?\)/);
  // The duplicate check must run before the sale insert: the check
  // call precedes the first insertSale.run in the transaction body.
  const checkAt = dbSource.indexOf('findDuplicateSaleTx(txStore');
  const insertAt = dbSource.indexOf('insertSale.run(');
  assert.ok(checkAt !== -1 && insertAt !== -1 && checkAt < insertAt);
  const mainSource = readFileSync(new URL('../src/main.ts', import.meta.url), 'utf8');
  assert.match(mainSource, /clientTxId: vOptStr\(paymentData\.clientTxId, 'clientTxId', 128\)/);
});

test('PaymentModal wiring: synchronous ref lock and per-mount attempt id', () => {
  const modalSource = readFileSync(
    new URL('../src/components/PaymentModal.tsx', import.meta.url),
    'utf8',
  );
  assert.match(modalSource, /submittingRef = useRef\(false\)/);
  assert.match(modalSource, /if \(!isEnough \|\| submittingRef\.current\) return;/);
  assert.match(modalSource, /submittingRef\.current = true;/);
  assert.match(modalSource, /clientTxId: clientTxIdRef\.current/);
  assert.match(modalSource, /newClientTxId\(\)/);
  // The Enter key handler consults the synchronous ref, not the
  // async state flag.
  assert.match(modalSource, /if \(submittingRef\.current\) return;/);
});
