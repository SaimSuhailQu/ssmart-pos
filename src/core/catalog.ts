/**
 * Catalog render-cost helpers (v2.7.89) — pure, no React/Electron
 * imports, so the rules are unit-tested here and the grid is a thin
 * applicator.
 *
 * THE COST THIS FIXES (proven, not speculative): the grid already
 * windows its rows (48 at a time + "Show More"), but two defeats made
 * every tap and every sync ingest redraw it anyway —
 * (1) the add-to-cart callback was recreated on every App render, which
 * defeats React.memo on every product card, and (2) every catalog
 * reload replaced the products array with a fresh identical copy, which
 * busts the category/filter memos. The fixes live in ProductGrid
 * (memo) and App (stable callback + identity-preserving reload); the
 * pure pieces live here so their behavior is pinned by tests:
 * categories are derived the same way, the visible window stays
 * bounded, and an unchanged reload keeps the previous array identity so
 * the memos hold and no card re-renders.
 */
import type { Product } from '../types';

/** Category tabs: 'All' first, then the catalog's categories, deduped and sorted. */
export function deriveCategories(products: Product[]): string[] {
  const cats = Array.from(new Set(products.map((p) => p.category)));
  return ['All', ...cats.sort()];
}

/** Category filter: 'All' returns the same array (identity preserved for memos). */
export function filterProductsByCategory(products: Product[], activeCategory: string): Product[] {
  if (activeCategory === 'All') return products;
  return products.filter((p) => p.category === activeCategory);
}

/** Visible window: the first displayLimit rows only, never the whole catalog. */
export function pageProducts(filtered: Product[], displayLimit: number): Product[] {
  return filtered.slice(0, displayLimit);
}

/**
 * True when two product lists render identically: same rows in the same
 * order, compared on every field the product card displays. Deliberately
 * fail-open (false = reload): a missed equality only costs one redraw,
 * a false equality would hide a real change. cost_price is not rendered
 * by the card, so it is not compared.
 */
export function sameProductList(prev: Product[], next: Product[]): boolean {
  if (prev.length !== next.length) return false;
  for (let i = 0; i < prev.length; i++) {
    const a = prev[i];
    const b = next[i];
    if (
      a.id !== b.id ||
      a.name !== b.name ||
      a.category !== b.category ||
      a.barcode !== b.barcode ||
      a.price !== b.price ||
      a.stock !== b.stock
    ) {
      return false;
    }
  }
  return true;
}
