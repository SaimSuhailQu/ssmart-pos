/**
 * Checkout-attempt ids: one UUID per checkout attempt, shared by the
 * desktop (`saveSale`) and the phone (`processMobileSale`) so a double
 * tap, a double Enter keypress, or a flaky IPC retry can never
 * double-bill or double-deduct stock.
 *
 * Rules:
 * - A new checkout (new modal open) gets a NEW id from [newClientTxId].
 * - A RETRIED submit (same modal: the save threw, the cashier tapped
 *   twice in one render tick) carries the SAME id.
 * - `saveSale` checks the `sale_tx` claim table BEFORE writing
 *   anything: a retried submit with an already-claimed id returns the
 *   sale id the first attempt wrote. The claim is recorded in the
 *   same SQLite transaction as the sale, so check + write are atomic
 *   on this machine's single database connection.
 *
 * Dependency-free: the claim rule is unit-tested against an in-memory
 * store (`tests/saleTx.test.ts`) without Electron or SQLite.
 */

/** A fresh UUID for a new checkout attempt. */
export function newClientTxId(): string {
  const c = (globalThis as { crypto?: { randomUUID?: () => string } })
    .crypto;
  if (typeof c?.randomUUID === 'function') return c.randomUUID();
  // Fallback for runtimes without crypto.randomUUID: timestamp plus
  // 128 bits of Math.random entropy, hex, UUID-shaped.
  const hex = (bytes: number): string => {
    let out = '';
    for (let i = 0; i < bytes; i++) {
      out += Math.floor(Math.random() * 256)
        .toString(16)
        .padStart(2, '0');
    }
    return out;
  };
  const tail = hex(16);
  return `${Date.now().toString(16)}-${tail.slice(0, 4)}-4${tail.slice(5, 8)}-8${tail.slice(9, 12)}-${tail.slice(12, 24)}`;
}

/**
 * Whether [value] is usable as a checkout-attempt id: a non-empty
 * string, at most 128 chars, path/key-safe. Anything else is treated
 * as "no id" — the sale still saves, just without retry protection.
 */
export function isClientTxId(value: unknown): value is string {
  return (
    typeof value === 'string' &&
    value.length > 0 &&
    value.length <= 128 &&
    /^[A-Za-z0-9][A-Za-z0-9._:-]*$/.test(value)
  );
}

/**
 * The claim store one checkout writer uses. Production: two prepared
 * statements against the `sale_tx` table, called inside `saveSale`'s
 * transaction. Tests: an in-memory Map.
 */
export interface SaleTxStore {
  /** The sale id already claimed for [txId], or null when unclaimed. */
  findSaleId(txId: string): number | null;
  /** Record that [txId] produced [saleId]. Called only after the sale row exists. */
  claim(txId: string, saleId: number): void;
}

/**
 * The duplicate check, run BEFORE any sale row is written: the sale
 * id a previous attempt already claimed for [txId], or null when the
 * attempt is new. Invalid/missing ids never match — the sale
 * proceeds unprotected rather than failing.
 */
export function findDuplicateSaleTx(
  store: SaleTxStore,
  txId: string | undefined,
): number | null {
  if (txId === undefined || !isClientTxId(txId)) return null;
  return store.findSaleId(txId);
}

/**
 * Record a claim AFTER the sale row (and its stock/payment writes)
 * exists, inside the same transaction. No-op for invalid/missing ids.
 */
export function recordSaleTx(
  store: SaleTxStore,
  txId: string | undefined,
  saleId: number,
): void {
  if (txId === undefined || !isClientTxId(txId)) return;
  store.claim(txId, saleId);
}
