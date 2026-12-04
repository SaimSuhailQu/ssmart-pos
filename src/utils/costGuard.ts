/**
 * PO cost-price & margin-erosion guard (Phase 5) — pure TypeScript, no
 * Electron/Firebase imports, so it runs under `node --test` unchanged.
 *
 * Desktop mirror of the phone's `lib/core/utils/cost_guard.dart`: the
 * same weighted-average formula, the same change threshold, the same
 * margin-erosion predicate. Any rule change here must be mirrored
 * there (and vice versa).
 *
 * The desktop had NO cost-update path before this phase: receiving a
 * PO only added stock (`receivePurchaseOrder` in db.ts) and never
 * touched `cost_price`. The offer below is the minimal equivalent:
 * a one-tap weighted-average update behind an explicit confirm in
 * VendorManager, via the new `updateProductCostPrice` IPC. Receiving
 * itself still never applies a cost change, and selling prices are
 * never changed.
 *
 * Stock subtlety: on the desktop, receiving DOES add stock, so after
 * a PO is Received the catalog stock already includes the received
 * units. The weighted average must use the PRE-receive stock, so
 * callers pass `oldStockOverride = currentStock - receivedQty` for
 * Received POs (clamped at 0). For Pending POs the catalog stock IS
 * the pre-receive stock and no override is needed.
 */

import type { Product } from '../types';

/** Weighted-average cost. Never divides by zero: no units received
 * returns the old cost; no old stock returns the new unit cost.
 * Negative inputs are treated as zero. */
export function weightedAverageCost(
  oldStock: number,
  oldCost: number,
  receivedQty: number,
  newUnitCost: number,
): number {
  const stock = oldStock < 0 ? 0 : oldStock;
  const qty = receivedQty < 0 ? 0 : receivedQty;
  if (qty <= 0) return oldCost;
  if (stock <= 0) return newUnitCost;
  return (stock * oldCost + qty * newUnitCost) / (stock + qty);
}

/** True when two costs differ by more than half a paisa, so float
 * dust from a recompute never surfaces as a "cost changed" offer. */
export function isCostChanged(oldCost: number, newCost: number): boolean {
  return Math.abs(oldCost - newCost) > 0.005;
}

/** Margin-erosion predicate: selling at or below unit cost leaves no
 * margin. Equality counts as eroded. */
export function isMarginEroded(
  sellingPrice: number,
  unitCost: number,
): boolean {
  return sellingPrice <= unitCost;
}

export interface CostGuardOffer {
  productId: number;
  productName: string;
  oldCost: number;
  newUnitCost: number;
  weightedCost: number;
  receivedQty: number;
  /** True when the selling price is at/below the NEW weighted cost. */
  eroded: boolean;
}

/**
 * One opt-in cost-update offer for a PO item, or null when there is
 * nothing to offer (cost unchanged, zero/negative qty, or a
 * non-positive unit cost with no catalog cost to blend — a 0 unit
 * cost is a missing cost, not a changed one, when the catalog cost
 * is also 0).
 */
export function buildCostGuardOffer(args: {
  product: Product;
  receivedQty: number;
  newUnitCost: number;
  /** Pre-receive stock; defaults to the product's current stock. */
  oldStockOverride?: number;
}): CostGuardOffer | null {
  const { product, receivedQty, newUnitCost } = args;
  if (receivedQty <= 0) return null;
  if (!isCostChanged(product.cost_price, newUnitCost)) return null;
  const oldStock = args.oldStockOverride ?? product.stock;
  const weightedCost = weightedAverageCost(
    oldStock,
    product.cost_price,
    receivedQty,
    newUnitCost,
  );
  return {
    productId: product.id,
    productName: product.name,
    oldCost: product.cost_price,
    newUnitCost,
    weightedCost,
    receivedQty,
    eroded: isMarginEroded(product.price, weightedCost),
  };
}
