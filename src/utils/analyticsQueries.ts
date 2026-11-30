/**
 * Analytics SQL — pure TypeScript, no Electron/Firebase imports, so the
 * queries run under `node --test` against a scratch database
 * (see tests/analyticsQueries.test.ts).
 *
 * Day bucketing follows the shop-wide convention (business-rules §4,
 * `dayKey` in dailyCash.ts): a day is the first 10 characters of the
 * stored timestamp string. Timestamps arrive in mixed formats
 * (desktop space-separated UTC, phone local ISO with `T`, sometimes
 * `Z`-suffixed), so every scope is a bare-date string range:
 * `timestamp >= 'YYYY-MM-DD' AND timestamp < 'YYYY-MM-DD'`. A bare
 * date bound compares correctly against every format: any timestamp
 * starting with a date inside the range sorts inside it, because the
 * date prefix decides the comparison before the ` ` / `T` separator
 * is ever reached.
 *
 * The previous form OR-ed three predicates
 * (`substr(...) = local-today OR date(...) = UTC-today OR
 * date(...,'localtime') = local-today`). That defeated
 * idx_sales_timestamp (full SCAN + SCAN of sale_items per row) and
 * mixed UTC/local days, so the same sale could count as "today" in
 * Analytics and "yesterday" in Daily Cash. The range form uses the
 * timestamp index and buckets exactly like Daily Cash.
 */

/** Parse a YYYY-MM-DD key as a local calendar date (noon avoids DST edges). */
function parseDayKey(dayKey: string): Date {
  const [y, m, d] = dayKey.split('-').map(Number);
  return new Date(y, m - 1, d, 12);
}

function formatDayKey(d: Date): string {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

/** The calendar day `n` days after `dayKey` (negative n goes back). */
export function addDays(dayKey: string, n: number): string {
  const d = parseDayKey(dayKey);
  d.setDate(d.getDate() + n);
  return formatDayKey(d);
}

/** [start, end) bare-date bounds for one calendar day. */
export function dayRange(dayKey: string): [string, string] {
  return [dayKey, addDays(dayKey, 1)];
}

/** [start, end) bare-date bounds for one calendar month ('YYYY-MM'). */
export function monthRange(monthKey: string): [string, string] {
  const [y, m] = monthKey.split('-').map(Number);
  const start = `${y}-${String(m).padStart(2, '0')}-01`;
  const next = m === 12 ? `${y + 1}-01-01` : `${y}-${String(m + 1).padStart(2, '0')}-01`;
  return [start, next];
}

/** The 'YYYY-MM' key `n` months after `monthKey` (negative n goes back). */
export function shiftMonthKey(monthKey: string, n: number): string {
  const [y, m] = monthKey.split('-').map(Number);
  const total = y * 12 + (m - 1) + n;
  const ny = Math.floor(total / 12);
  const nm = (total % 12) + 1;
  return `${ny}-${String(nm).padStart(2, '0')}`;
}

/** [start, end) bare-date bounds for one calendar year. */
export function yearRange(year: number): [string, string] {
  return [`${year}-01-01`, `${year + 1}-01-01`];
}

/** Local today as a YYYY-MM-DD key (same rule as dailyCash.localDayKey). */
export function localTodayKey(now = new Date()): string {
  return formatDayKey(now);
}

/**
 * Revenue / refunds / orders / cost for one [start, end) range.
 * Cost is one JOIN aggregate over the in-range sales (the old form ran
 * a correlated cost subquery per sale). `returned_qty` is COALESCE'd:
 * lines without a return record cost their full quantity. Params:
 * [start, end].
 */
export const FINANCIALS_SQL = `
  SELECT
    COALESCE(SUM(d.revenue), 0) as revenue,
    COALESCE(SUM(d.refunds), 0) as refunds,
    COUNT(d.id) as orders,
    COALESCE(SUM(d.cost), 0) as cost
  FROM (
    SELECT
      s.id as id,
      s.total as revenue,
      COALESCE(s.refund_amount, 0) as refunds,
      SUM((si.qty - COALESCE(si.returned_qty, 0)) * COALESCE(p.cost_price, 0)) as cost
    FROM sales s
    LEFT JOIN sale_items si ON si.sale_id = s.id
    LEFT JOIN products p ON p.id = si.product_id
    WHERE s.timestamp >= ? AND s.timestamp < ?
    GROUP BY s.id
  ) d
`;

/** Total expenses for one [start, end) range. Params: [start, end]. */
export const EXPENSES_TOTAL_SQL = `
  SELECT COALESCE(SUM(amount), 0) as total
  FROM expenses
  WHERE timestamp >= ? AND timestamp < ?
`;

/**
 * Trend rows for one bucket width. `bucketLen` is 10 (day), 7 (month)
 * or 4 (year) — the length of the timestamp prefix that names the
 * bucket, so grouping matches the range convention exactly. `alias`
 * names the bucket column (`date` / `month` / `year`) as the dashboard
 * component expects it. Params: [rangeStart, rangeStart] (once for
 * sales, once for expenses). Buckets with expenses but no sales do
 * not appear, as before.
 */
export function trendQuery(bucketLen: 10 | 7 | 4, alias: 'date' | 'month' | 'year'): string {
  return `
  WITH sale_cost AS (
    SELECT
      s.id as sale_id,
      substr(s.timestamp, 1, ${bucketLen}) as bucket,
      s.total as revenue,
      COALESCE(s.refund_amount, 0) as refunds,
      SUM((si.qty - COALESCE(si.returned_qty, 0)) * COALESCE(p.cost_price, 0)) as cost
    FROM sales s
    LEFT JOIN sale_items si ON si.sale_id = s.id
    LEFT JOIN products p ON p.id = si.product_id
    WHERE s.timestamp >= ?
    GROUP BY s.id
  ),
  exp_by_bucket AS (
    SELECT substr(timestamp, 1, ${bucketLen}) as bucket, SUM(amount) as expenses
    FROM expenses
    WHERE timestamp >= ?
    GROUP BY 1
  )
  SELECT
    sc.bucket as ${alias},
    SUM(sc.revenue) as revenue,
    SUM(sc.refunds) as refunds,
    SUM(COALESCE(sc.cost, 0)) as cost,
    COALESCE(MAX(e.expenses), 0) as expenses
  FROM sale_cost sc
  LEFT JOIN exp_by_bucket e ON e.bucket = sc.bucket
  GROUP BY sc.bucket
  ORDER BY sc.bucket ASC
  `;
}

/** Trend row shape returned by trendQuery (bucket column is aliased date/month/year). */
export interface TrendRow {
  revenue: number;
  refunds: number;
  cost: number;
  expenses: number;
  [bucket: string]: string | number;
}
