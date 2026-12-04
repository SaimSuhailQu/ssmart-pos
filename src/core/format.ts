/**
 * Centralized formatters — the single source of truth for money and dates.
 *
 * Before this module, currency formatting was hand-rolled at 133 call sites
 * with two competing conventions (`toLocaleString()` and a 2-decimal variant).
 * The shared rule now (mirroring the phone's AppDateUtils formatter):
 * whole rupees render with no decimals ("12,900"), decimals appear only
 * when fractional paisa are non-zero ("1,234.50"), and a negative amount
 * puts the minus before any prefix ("-Rs. 4,650", never "Rs. -4,650").
 * The system locale's grouping is preserved.
 *
 * Rules for new code:
 *  - Money shown to the cashier on a KPI/receipt → `money(amount)`.
 *  - Money in a compact balance/quick-look chip  → `money(amount, { decimals: 0 })`
 *    (an explicit `decimals` is always honoured verbatim).
 *  - Timestamps in exports/logs                  → `dateTime(value)`.
 *  - Never call `toLocaleString` directly in a component.
 */

/**
 * Money, e.g. 1234 -> "1,234", 1234.5 -> "1,234.50", -4650 -> "-4,650".
 * With no explicit `decimals`, decimals appear only when the amount
 * has fractional paisa after rounding to integer paisa, so whole
 * rupees never carry a trailing ".00".
 */
export function money(
  amount: number,
  opts: { decimals?: number } = {},
): string {
  const safe = Number.isFinite(amount) ? amount : 0;
  if (opts.decimals !== undefined) {
    const decimals = opts.decimals;
    return safe.toLocaleString(undefined, {
      minimumFractionDigits: decimals,
      maximumFractionDigits: decimals,
    });
  }
  const minor = Math.round(safe * 100);
  const absMinor = Math.abs(minor);
  const whole = Math.floor(absMinor / 100);
  const paisa = absMinor % 100;
  const grouped = whole.toLocaleString(undefined);
  const number =
    paisa === 0 ? grouped : `${grouped}.${String(paisa).padStart(2, '0')}`;
  return minor < 0 ? `-${number}` : number;
}

/** Whole-number money, e.g. 1234.9 -> "1,235". Matches the legacy balance format. */
export function moneyCompact(amount: number): string {
  const safe = Number.isFinite(amount) ? amount : 0;
  return Math.round(safe).toLocaleString();
}

/**
 * Prefix-aware money for copy/paste receipts and WhatsApp messages,
 * e.g. "Rs. 12,900", "-Rs. 4,650": the minus goes BEFORE the prefix.
 */
export function moneyWithPrefix(amount: number, prefix = 'Rs. '): string {
  const body = money(amount);
  return body.startsWith('-')
    ? `-${prefix}${body.slice(1)}`
    : `${prefix}${body}`;
}

/** "2026-10-02, 6:17:24 PM" — identical to the legacy `toLocaleString()` output. */
export function dateTime(value: Date | number | string = new Date()): string {
  const d = value instanceof Date ? value : new Date(value);
  return Number.isNaN(d.getTime()) ? '' : d.toLocaleString();
}

/** Local YYYY-MM-DD for filenames, keys and CSV grouping. */
export function isoDate(value: Date | number | string = new Date()): string {
  const d = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(d.getTime())) return '';
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}
