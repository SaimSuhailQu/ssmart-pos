// Delta-reconciled product stock sync (Phase 3, item 1) — pure, no
// Firebase/Electron imports, so the rules are unit-tested here and
// the engine (`src/syncEngine.ts`) is a thin applicator.
//
// THE BUG THIS FIXES (proven, not speculative): the phone decrements
// stock atomically — `processMobileSale` runs a per-product
// `runTransaction` on `products/<id>/stock`
// (`flutter_admin_app/lib/services/firebase_service.dart`, the
// runTransaction at ~line 1325). The desktop decrements SQLite
// atomically too (`UPDATE products SET stock = stock - ?`, src/db.ts
// `saveSale`), but then `syncProductsToCloud` pushed the WHOLE
// product row, stock included, through `pushDelta`, whose cloud
// baseline is a hash learned on the FIRST pass after startup and
// never re-read. Losing interleaving, stock 10:
//   1. Desktop starts; pushDelta learns cloud stock = 10.
//   2. Phone sells 3: transaction 10 → 7 in the cloud.
//   3. Desktop sells 2 locally: SQLite 10 → 8.
//   4. Desktop pushes: local hash(8) != learned hash(10), so the full
//      row lands — cloud stock 7 → 8. The phone's −3 is gone; the
//      cloud should read 5.
// The same stale-baseline overwrite bites when the desktop edits
// only a price/name while its local stock is stale. The fix: the
// desktop never pushes an absolute stock it did not just reconcile.
// Local movements go up as `increment(delta)` against the last
// synced baseline (server-atomic: a concurrent phone transaction
// and this increment compose, they cannot clobber each other);
// admin recounts go up absolutely (see below); a product with no
// baseline omits stock entirely until ingest re-baselines it.
//
// BASELINE: the cloud stock the local row last agreed with. Ingest
// sets it when it adopts a cloud stock; a successful delta push
// advances it to the local stock. It is in-memory only (the engine
// owns the map): after a restart, ingest runs first and re-baselines
// — the pre-existing ingest-first order — so a stock movement made
// in a previous session and never pushed is still lost on restart,
// exactly as before this phase. This phase fixes concurrent
// desktop+mobile checkout within a session, which is the case the
// shop actually hits.
//
// ADMIN SETS vs DELTAS: an Inventory UI edit SETS the counted stock
// (absolute); a sale, return or PO receipt MOVES it (delta). The two
// are recorded separately (`takeAdminStockSets` in src/db.ts): an
// absolute set is pushed as the local stock value, never converted
// into an increment. Ingest adoption is neither — it never records.

export interface StockProductRow {
  id: number;
  name: string;
  barcode: string;
  price: number;
  stock: number;
  category: string;
  cost_price: number;
}

export type StockPushOp =
  | { kind: 'increment'; delta: number }
  | { kind: 'absolute'; stock: number }
  | { kind: 'omit' };

export interface ProductPushPlan {
  /** Cloud key for the product (its SQLite id as a string). */
  key: string;
  /** How the stock field must be written, if at all. */
  stockOp: StockPushOp;
  /**
   * Non-stock fields to write absolutely (only the ones that differ
   * from the fresh cloud snapshot), or null when the cloud copy
   * already matches. Never contains `stock`.
   */
  fields: Record<string, unknown> | null;
  /** True when the product does not exist in the cloud yet. */
  isNew: boolean;
  /**
   * Baseline to record after a successful push, or null to leave the
   * recorded baseline untouched.
   */
  newBaseline: number | null;
}

function metadataDiff(
  local: StockProductRow,
  cloud: StockProductRow,
): Record<string, unknown> | null {
  const fields: Record<string, unknown> = {};
  if (local.name !== cloud.name) fields.name = local.name;
  if (local.barcode !== cloud.barcode) fields.barcode = local.barcode;
  if (local.price !== cloud.price) fields.price = local.price;
  if (local.category !== cloud.category) fields.category = local.category;
  if ((local.cost_price || 0) !== (cloud.cost_price || 0)) {
    fields.cost_price = local.cost_price || 0;
  }
  return Object.keys(fields).length === 0 ? null : fields;
}

/**
 * Plan one product's push from a FRESH cloud snapshot. [baseline] is
 * the last synced cloud stock for this product, or null when unknown.
 * [adminSet] is non-null when the stock was set absolutely by an
 * admin edit since the last push (the value is advisory: the local
 * stock, which may since have moved by a sale, is what is pushed).
 */
export function planProductPush(
  local: StockProductRow,
  cloud: StockProductRow | null,
  baseline: number | null,
  adminSet: boolean,
): ProductPushPlan {
  const key = String(local.id);
  if (cloud === null) {
    // New product: nothing to reconcile against — the whole row,
    // stock included, is the creation. Baseline becomes the stock
    // just pushed.
    return {
      key,
      stockOp: { kind: 'absolute', stock: local.stock },
      fields: {
        id: local.id,
        name: local.name,
        barcode: local.barcode,
        price: local.price,
        category: local.category,
        cost_price: local.cost_price || 0,
      },
      isNew: true,
      newBaseline: local.stock,
    };
  }
  if (adminSet) {
    // Admin recount: absolute, at the current local stock (which
    // already includes any sale since the edit). Baseline advances
    // to the pushed value.
    return {
      key,
      stockOp: { kind: 'absolute', stock: local.stock },
      fields: metadataDiff(local, cloud),
      isNew: false,
      newBaseline: local.stock,
    };
  }
  if (baseline === null) {
    // No baseline: the local stock cannot be proven to be a delta
    // from the cloud stock (it may be stale from before a phone
    // sale). Omit stock — metadata still syncs — and record a
    // baseline only when local and cloud already agree, so the next
    // push can reconcile deltas. Ingest adopts the cloud stock and
    // sets the baseline on its next pass.
    return {
      key,
      stockOp: { kind: 'omit' },
      fields: metadataDiff(local, cloud),
      isNew: false,
      newBaseline: local.stock === cloud.stock ? cloud.stock : null,
    };
  }
  const delta = local.stock - baseline;
  if (delta === 0) {
    // No local movement: never rewrite the cloud stock, even if the
    // metadata differs — a stale absolute write is exactly the bug.
    return {
      key,
      stockOp: { kind: 'omit' },
      fields: metadataDiff(local, cloud),
      isNew: false,
      newBaseline: null,
    };
  }
  // Local movement since the baseline: server-side increment. It
  // composes with a concurrent phone transaction instead of
  // overwriting it. Baseline advances to the local stock, which is
  // what the cloud holds once the increment lands (barring a
  // concurrent phone move, which ingest re-baselines on arrival).
  return {
    key,
    stockOp: { kind: 'increment', delta },
    fields: metadataDiff(local, cloud),
    isNew: false,
    newBaseline: local.stock,
  };
}

/**
 * Ingest decision for one product's stock: adopt the cloud stock, or
 * preserve the local stock when it carries an unsynced local
 * movement (it differs from the baseline). Returns the stock to
 * store locally and the baseline to record. A null baseline means
 * "unknown": adopt the cloud stock (restart / first-run order).
 */
export function decideIngestStock(
  cloudStock: number,
  localStock: number,
  baseline: number | null,
): { stock: number; baseline: number } {
  if (baseline !== null && localStock !== baseline) {
    return { stock: localStock, baseline };
  }
  return { stock: cloudStock, baseline: cloudStock };
}
