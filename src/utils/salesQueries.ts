/**
 * Sales-list SQL builders — pure TypeScript, no Electron imports, so
 * the paging / filter / stats queries run under `node --test` against
 * a scratch database (see tests/salesQueries.test.ts). db.ts executes
 * the strings built here; the semantics live here.
 *
 * Paging (v2.7.5): the records view used to load the whole sales
 * history on every open. Pages are OFFSET windows over a total order
 * of (timestamp DESC, id DESC) — timestamps alone are not unique
 * (same-second sales), so the id tiebreak is what keeps pages from
 * skipping or duplicating rows.
 */

export interface SalesPageFilter {
  search?: string;
  status?: string;
}

/** Sale header rows with the cashier name, before items/payments. */
export function saleHeaderQuery(where: string): string {
  return `
    SELECT s.*, u.name as cashier_name
    FROM sales s
    LEFT JOIN users u ON s.user_id = u.id
    ${where}
    ORDER BY s.timestamp DESC, s.id DESC
  `;
}

/** WHERE clause + params shared by the page, count and export queries.
 * Search matches what the records view promises: sale id, cashier,
 * payment method, and item name/barcode. Status 'Returned' covers
 * both 'Returned' and 'Partially Returned', as the view does. */
export function salesFilterClause(filter: SalesPageFilter): { clause: string; params: unknown[] } {
  const conditions: string[] = [];
  const params: unknown[] = [];
  const q = (filter.search ?? '').trim();
  if (q) {
    const like = `%${q.toLowerCase()}%`;
    conditions.push(`(
      CAST(s.id AS TEXT) LIKE ?
      OR LOWER(COALESCE(u.name, '')) LIKE ?
      OR LOWER(COALESCE(s.payment_method, '')) LIKE ?
      OR EXISTS (
        SELECT 1 FROM sale_items si
        LEFT JOIN products p ON p.id = si.product_id
        WHERE si.sale_id = s.id
          AND (LOWER(COALESCE(si.product_name, '')) LIKE ?
            OR LOWER(COALESCE(p.name, '')) LIKE ?
            OR COALESCE(p.barcode, '') LIKE ?)
      )
    )`);
    params.push(like, like, like, like, like, `%${q}%`);
  }
  const status = filter.status ?? 'All';
  if (status === 'Returned') {
    conditions.push(`s.status IN ('Returned', 'Partially Returned')`);
  } else if (status !== 'All') {
    conditions.push(`s.status = ?`);
    params.push(status);
  }
  return { clause: conditions.length > 0 ? `WHERE ${conditions.join(' AND ')}` : '', params };
}

/** Whole-history totals. No params. */
export const SALES_TOTALS_SQL = `
  SELECT COUNT(*) as count,
    COALESCE(SUM(total), 0) as gross,
    COALESCE(SUM(COALESCE(refund_amount, 0)), 0) as refunds
  FROM sales
`;

/**
 * Today's breakdown by payment-method group, for one [start, end)
 * bare-date range. Method grouping mirrors the records view's own
 * string matching exactly (a sale can count in two groups, as the
 * view did). Params: [start, end].
 */
export const SALES_TODAY_SQL = `
  SELECT COUNT(*) as orders,
    COALESCE(SUM(total), 0) as gross,
    COALESCE(SUM(COALESCE(refund_amount, 0)), 0) as refunds,
    COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method, '')) LIKE '%cash%' THEN total - COALESCE(refund_amount, 0) ELSE 0 END), 0) as cash,
    COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method, '')) LIKE '%online%' OR LOWER(COALESCE(payment_method, '')) LIKE '%bank%' OR LOWER(COALESCE(payment_method, '')) LIKE '%card%' OR LOWER(COALESCE(payment_method, '')) LIKE '%easypaisa%' OR LOWER(COALESCE(payment_method, '')) LIKE '%jazzcash%' THEN total - COALESCE(refund_amount, 0) ELSE 0 END), 0) as online,
    COALESCE(SUM(CASE WHEN LOWER(COALESCE(payment_method, '')) LIKE '%khata%' OR LOWER(COALESCE(payment_method, '')) LIKE '%credit%' THEN total - COALESCE(refund_amount, 0) ELSE 0 END), 0) as khata
  FROM sales
  WHERE timestamp >= ? AND timestamp < ?
`;
