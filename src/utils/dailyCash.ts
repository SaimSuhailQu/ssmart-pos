/**
 * Daily cash (drawer) computation — pure TypeScript, no Electron/Firebase
 * imports, so it runs under `node --test` unchanged.
 *
 * This is the desktop port of the phone's `lib/models/daily_cash.dart`:
 * the same rules, the same field names, the same opening chain. The two
 * views must agree on the same data, so any rule change here must be
 * mirrored there (and vice versa).
 *
 * Day bucketing follows the desktop convention used everywhere else in
 * this app (SalesRecordManager's "today" filter): the first 10
 * characters of the stored timestamp string. Every timestamp this shop
 * writes — SQLite CURRENT_TIMESTAMP, the phone's local ISO strings,
 * ingested cloud ISO strings — starts with the local YYYY-MM-DD, so
 * the prefix IS the local day. Do not "fix" this to a Date parse: a
 * parse would shift UTC-stamped rows across midnight in PKT.
 */

export type CashFlowKind =
  | 'cashSale'
  | 'khataReceived'
  | 'khataLoan'
  | 'vendorPayment'
  | 'expense'
  | 'adjustment';

export interface CashFlowEvent {
  kind: CashFlowKind;
  /** Local day key, YYYY-MM-DD. */
  day: string;
  amount: number;
  label: string;
  detail?: string;
  /** Raw stored timestamp, for newest-first ordering. */
  timestamp: string;
}

export interface DailyCashSummary {
  day: string;
  openingCash: number;
  hasHistory: boolean;
  cashSales: number;
  cashSaleCount: number;
  khataReceived: number;
  khataReceivedCount: number;
  khataLoans: number;
  khataLoanCount: number;
  vendorPayments: number;
  vendorPaymentCount: number;
  expenses: number;
  expenseCount: number;
  adjustmentsIn: number;
  adjustmentInCount: number;
  adjustmentsOut: number;
  adjustmentOutCount: number;
  countedClosing: number | null;
  todaysEvents: CashFlowEvent[];
  totalIn: number;
  totalOut: number;
  net: number;
  closingCash: number;
  tomorrowOpeningCash: number;
  countedDifference: number | null;
}

/** Whether a payment-method string means drawer cash. Empty / missing
 * counts as cash: every writer defaults to 'Cash' and pre-method records
 * were all cash. 'Cash (Previous Day)' is drawer cash too — cash
 * belonging to the previous day (see `isPreviousDayCashMethod`). */
export function isCashMethod(method: string | null | undefined): boolean {
  const m = (method ?? '').trim().toLowerCase();
  return m === '' || m === 'cash' || isPreviousDayCashMethod(method);
}

/** Whether a method string is the previous-day cash method: cash
 * belonging to the PREVIOUS day ("kal", the day that went away).
 * Matches BOTH the old stored string 'Cash (Tomorrow)' and the new
 * label 'Cash (Previous Day)', so existing records re-bucket without
 * any data migration. A payment with this method counts on the day
 * BEFORE its timestamp day: entered on the 3rd, it counts on the 2nd
 * (v2.7.28 — the shopkeeper's final rule; v2.7.26/v2.7.27 implemented
 * "counts on the day paid" and are superseded). */
export function isPreviousDayCashMethod(
  method: string | null | undefined,
): boolean {
  const m = (method ?? '').trim().toLowerCase();
  return m === 'cash (tomorrow)' || m === 'cash (previous day)';
}

/** Display form of a payment-method string: the legacy stored value
 * 'Cash (Tomorrow)' renders as 'Cash (Previous Day)' (v2.7.28). The
 * stored value is never rewritten — only recognition and display
 * change, so no data migration is needed. */
export function displayPaymentMethod(
  method: string | null | undefined,
): string {
  const m = (method ?? '').trim();
  if (m.toLowerCase() === 'cash (tomorrow)') return 'Cash (Previous Day)';
  return m;
}

/** Day key one calendar day before [day] (YYYY-MM-DD). UTC math so DST
 * never shifts the date. */
export function prevDayKey(day: string): string {
  const ms =
    Date.UTC(
      Number(day.slice(0, 4)),
      Number(day.slice(5, 7)) - 1,
      Number(day.slice(8, 10)),
    ) - 86400000;
  const d = new Date(ms);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
}

function isExplicitNonCashMethod(
  method: string | null | undefined,
): boolean {
  const m = (method ?? '').trim().toLowerCase();
  return (
    m.includes('bank') ||
    m.includes('jazzcash') ||
    m.includes('easypaisa') ||
    m.includes('card') ||
    m.includes('cheque')
  );
}

/** Whether a khata ledger entry moves drawer cash. Mirrors the phone's
 * `khataEntryMovesCash` in `lib/models/daily_cash.dart`: Wasool only
 * when paid in cash; a manual cash loan (cash taken by the customer,
 * no linked sale) deducts from today's drawer at once; a loan created
 * by a sale (goods on credit, linked sale id or 'Khata Bill #…'
 * marker) moves no cash. */
export function khataEntryMovesCash(entry: {
  type: string;
  payment_method?: string | null;
  sale_id?: number | string | null;
  notes?: string | null;
}): boolean {
  const method = entry.payment_method ?? null;
  if (isExplicitNonCashMethod(method)) return false;
  const m = (method ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  const isPayment = entry.type.toUpperCase() === 'PAYMENT';
  if (isPayment) return isCashMethod(method);
  const saleId = entry.sale_id;
  const hasSale =
    saleId !== null &&
    saleId !== undefined &&
    String(saleId) !== '' &&
    String(saleId) !== '0';
  if (hasSale) return false;
  if (m === '' || m === 'cash' || m === 'credit / loan') return true;
  if ((entry.notes ?? '').includes('Store POS Order #')) return false;
  return false;
}

/** The drawer-cash part of a sale: split payments contribute only their
 * cash part; otherwise the whole total when the method is cash. */
export function cashFromSale(sale: {
  total: number;
  payment_method: string;
  payments?: { method: string; amount: number }[];
}): number {
  const payments = sale.payments;
  if (payments && payments.length > 0) {
    let cash = 0;
    for (const p of payments) {
      if (isCashMethod(p.method)) cash += p.amount;
    }
    return cash;
  }
  return isCashMethod(sale.payment_method) ? sale.total : 0;
}

/** Local day key of a stored timestamp: its YYYY-MM-DD prefix. */
export function dayKey(timestamp: string | null | undefined): string | null {
  if (!timestamp) return null;
  const prefix = timestamp.substring(0, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(prefix)) return null;
  return prefix;
}

export function timeLabel(timestamp: string): string {
  const m = timestamp.match(/T(\d{2}):(\d{2})| (\d{2}):(\d{2})/);
  if (!m) return '';
  return `${m[1] ?? m[3]}:${m[2] ?? m[4]}`;
}

/** Raw rows the computation needs, as returned by `getDailyCashData`. */
export interface DailyCashRows {
  sales: {
    id: number;
    total: number;
    payment_method: string;
    timestamp: string;
    payments: { method: string; amount: number }[];
  }[];
  khata: {
    customer_name: string;
    type: 'LOAN' | 'PAYMENT';
    amount: number;
    payment_method?: string;
    timestamp: string;
    sale_id?: number | string | null;
    notes?: string | null;
  }[];
  vendorPayments: {
    vendor_name: string;
    po_id: number | null;
    amount: number;
    payment_method: string;
    timestamp: string;
  }[];
  expenses: {
    amount: number;
    description: string;
    category: string;
    timestamp: string;
  }[];
  closings: {
    date: string;
    total: number;
    cash_amount: number;
    timestamp: string;
  }[];
  adjustments: { amount: number; reason: string; timestamp: string }[];
}

/** Build the flat event list from the raw rows, applying the phone's
 * filters: cash-only methods, positive amounts where the phone skips
 * zero/negative, signed amounts for corrections. */
export function buildCashFlowEvents(rows: DailyCashRows): CashFlowEvent[] {
  const events: CashFlowEvent[] = [];

  for (const s of rows.sales) {
    const day = dayKey(s.timestamp);
    if (day === null) continue;
    const cash = cashFromSale(s);
    if (cash <= 0) continue;
    events.push({
      kind: 'cashSale',
      day,
      amount: cash,
      label: `Sale ${s.id}`,
      detail: timeLabel(s.timestamp),
      timestamp: s.timestamp,
    });
  }

  for (const e of rows.expenses) {
    const day = dayKey(e.timestamp);
    if (day === null) continue;
    events.push({
      kind: 'expense',
      day,
      amount: e.amount,
      label: e.description || 'Expense',
      detail: `${timeLabel(e.timestamp)} · ${e.category}`,
      timestamp: e.timestamp,
    });
  }

  for (const p of rows.vendorPayments) {
    if (!isCashMethod(p.payment_method ?? 'Cash')) continue;
    const stampDay = dayKey(p.timestamp);
    if (stampDay === null) continue;
    // 'Cash (Previous Day)' (old label 'Cash (Tomorrow)') counts on the
    // day BEFORE its timestamp day: entered on the 3rd, it counts on
    // the 2nd (v2.7.28). The month-boundary chain rule is unchanged: an
    // event shifted into the previous month never enters the new
    // month's opening (see summarizeDailyCash).
    const day = isPreviousDayCashMethod(p.payment_method)
      ? prevDayKey(stampDay)
      : stampDay;
    if (p.amount <= 0) continue;
    events.push({
      kind: 'vendorPayment',
      day,
      amount: p.amount,
      label: p.vendor_name || 'Vendor payment',
      detail: `${timeLabel(p.timestamp)} · PO #${p.po_id ?? ''}`,
      timestamp: p.timestamp,
    });
  }

  for (const k of rows.khata) {
    // Manual cash loans deduct from today's drawer the moment they are
    // added; sale-linked credit loans move no cash — see
    // khataEntryMovesCash. This is what makes a desktop Udhaar entry
    // (stored with the 'Credit / Loan' marker, no linked sale) count,
    // where the old cash-only check silently dropped it.
    if (!khataEntryMovesCash(k)) continue;
    const day = dayKey(k.timestamp);
    if (day === null) continue;
    events.push({
      kind: k.type === 'PAYMENT' ? 'khataReceived' : 'khataLoan',
      day,
      amount: k.amount,
      label: k.customer_name,
      detail: timeLabel(k.timestamp),
      timestamp: k.timestamp,
    });
  }

  for (const a of rows.adjustments) {
    const day = dayKey(a.timestamp);
    if (day === null) continue;
    if (a.amount === 0) continue;
    events.push({
      kind: 'adjustment',
      day,
      amount: a.amount,
      label: a.reason || 'Drawer correction',
      detail: timeLabel(a.timestamp),
      timestamp: a.timestamp,
    });
  }

  return events;
}

function signed(e: CashFlowEvent): number {
  if (e.kind === 'adjustment') return e.amount; // signed as stored
  return e.kind === 'cashSale' || e.kind === 'khataReceived'
    ? e.amount
    : -e.amount;
}

/** The recorded (counted) closing for every day that has one, keyed by
 * local day (YYYY-MM-DD). Latest Daily Closing record per day wins;
 * the figure is the record's cash amount when positive, else its
 * total — only when positive. This is the chain-anchor map for
 * `summarizeDailyCash`: a day's counted closing is the closing cash
 * the next day opens with. Mirrors the phone's
 * `countedClosingsByDay` in `lib/models/daily_cash.dart`. */
export function countedClosingsByDay(
  closings: DailyCashRows['closings'],
): Map<string, number> {
  const latest = new Map<string, DailyCashRows['closings'][number]>();
  for (const c of closings) {
    // Only well-formed YYYY-MM-DD keys anchor the chain, mirroring the
    // phone's closingDateKeyDay validation.
    if (!/^\d{4}-\d{2}-\d{2}$/.test(c.date)) continue;
    const m = Number(c.date.slice(5, 7));
    const d = Number(c.date.slice(8, 10));
    if (m < 1 || m > 12 || d < 1 || d > 31) continue;
    const prev = latest.get(c.date);
    if (prev === undefined || c.timestamp > prev.timestamp) {
      latest.set(c.date, c);
    }
  }
  const map = new Map<string, number>();
  for (const [date, c] of latest) {
    const v = c.cash_amount > 0 ? c.cash_amount : c.total;
    if (v > 0) map.set(date, v);
  }
  return map;
}

/** Summarize one day from the full event history. Events from earlier
 * days in the SAME calendar month build the opening chain; events
 * from later days are ignored, and events from earlier MONTHS never
 * count: the running balance restarts at 0 on the 1st of every month.
 *
 * The opening chain is anchored by RECORDED closings: when an earlier
 * day in the month has a counted closing, the latest such day
 * replaces the computed chain up to and including itself — the cash
 * counted at closing IS that day's closing cash, so the opening is
 * the counted figure plus the nets of the days after it. With no
 * counted day, the opening is the computed chain: the net cash of
 * every earlier day in the month. The counted figure is the latest
 * Daily Closing record for the day: its cash amount when positive,
 * else its total, only when positive. */
export function summarizeDailyCash(
  day: string,
  allEvents: CashFlowEvent[],
  closings: DailyCashRows['closings'],
): DailyCashSummary {
  // Day keys are YYYY-MM-DD, so string comparison is chronological.
  const monthStart = `${day.slice(0, 8)}01`;
  let hasHistory = false;

  // Net cash per earlier day in this month, for the opening chain.
  const netsByDay = new Map<string, number>();

  let cashSales = 0;
  let cashSaleCount = 0;
  let khataReceived = 0;
  let khataReceivedCount = 0;
  let khataLoans = 0;
  let khataLoanCount = 0;
  let vendorPayments = 0;
  let vendorPaymentCount = 0;
  let expenses = 0;
  let expenseCount = 0;
  let adjustmentsIn = 0;
  let adjustmentInCount = 0;
  let adjustmentsOut = 0;
  let adjustmentOutCount = 0;
  const todays: CashFlowEvent[] = [];

  for (const e of allEvents) {
    if (e.day < day) {
      // The chain never crosses a month boundary: an event from an
      // earlier month never enters this month's opening — not even
      // one recorded late, after the new month began.
      if (e.day < monthStart) continue;
      netsByDay.set(e.day, (netsByDay.get(e.day) ?? 0) + signed(e));
      hasHistory = true;
    } else if (e.day === day) {
      todays.push(e);
      switch (e.kind) {
        case 'cashSale':
          cashSales += e.amount;
          cashSaleCount++;
          break;
        case 'khataReceived':
          khataReceived += e.amount;
          khataReceivedCount++;
          break;
        case 'khataLoan':
          khataLoans += e.amount;
          khataLoanCount++;
          break;
        case 'vendorPayment':
          vendorPayments += e.amount;
          vendorPaymentCount++;
          break;
        case 'adjustment':
          if (e.amount >= 0) {
            adjustmentsIn += e.amount;
            adjustmentInCount++;
          } else {
            adjustmentsOut += -e.amount;
            adjustmentOutCount++;
          }
          break;
        default:
          expenses += e.amount;
          expenseCount++;
          break;
      }
    }
    // Later days are ignored.
  }

  // Newest first, by stored timestamp; unparseable timestamps go last.
  const timeOf = (ts: string) => {
    const t = Date.parse(ts);
    return Number.isNaN(t) ? 0 : t;
  };
  todays.sort((a, b) => timeOf(b.timestamp) - timeOf(a.timestamp));

  const countedByDay = countedClosingsByDay(closings);
  const countedClosing = countedByDay.get(day) ?? null;

  // The recorded closing anchors the chain: the latest earlier day in
  // this month with a counted closing replaces the computed chain up
  // to and including itself — the cash counted at closing IS the
  // closing cash. Only the nets of the days after it still count
  // toward this opening. With no counted day, the opening is the
  // computed chain: every earlier net in the month, as before.
  let opening = 0;
  let anchor: string | null = null;
  for (const key of countedByDay.keys()) {
    if (key >= monthStart && key < day) {
      if (anchor === null || key > anchor) anchor = key;
    }
  }
  if (anchor !== null) {
    opening = countedByDay.get(anchor)!;
    hasHistory = true;
    for (const [key, net] of netsByDay) {
      if (key > anchor) opening += net;
    }
  } else {
    for (const net of netsByDay.values()) opening += net;
  }

  const totalIn = cashSales + khataReceived + adjustmentsIn;
  const totalOut = khataLoans + vendorPayments + expenses + adjustmentsOut;
  const net = totalIn - totalOut;
  const closingCash = opening + net;

  return {
    day,
    openingCash: opening,
    hasHistory,
    cashSales,
    cashSaleCount,
    khataReceived,
    khataReceivedCount,
    khataLoans,
    khataLoanCount,
    vendorPayments,
    vendorPaymentCount,
    expenses,
    expenseCount,
    adjustmentsIn,
    adjustmentInCount,
    adjustmentsOut,
    adjustmentOutCount,
    countedClosing,
    todaysEvents: todays,
    totalIn,
    totalOut,
    net,
    closingCash,
    tomorrowOpeningCash: countedClosing ?? closingCash,
    countedDifference:
      countedClosing === null ? null : countedClosing - closingCash,
  };
}

/** Local YYYY-MM-DD key for a Date. */
export function localDayKey(d: Date): string {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

/** The totals for one calendar month, for the "Previous month" card.
 * Mirrors the phone's `MonthCashSummary` in `lib/models/daily_cash.dart`. */
export interface MonthCashSummary {
  /** First day of the month, YYYY-MM-DD. */
  month: string;
  cashIn: number;
  cashOut: number;
  net: number;
  /** The month opens at 0 (monthly reset), so this is the month's net. */
  expectedClosing: number;
  /** The last counted figure from a Daily Closing record in the
   * month, when one exists. Comparison-only, never part of the math. */
  countedClosing: number | null;
  /** Final expected closing minus the last counted closing, when a
   * count exists. Positive means the count is short of the computed
   * closing; negative means the count exceeds it. */
  countedDifference: number | null;
  /** True when the month has any drawer movement or closing record. */
  hasActivity: boolean;
}

/** First day key of the calendar month before `day`'s month. */
export function previousMonthKey(day: string): string {
  const y = Number(day.slice(0, 4));
  const m = Number(day.slice(5, 7));
  return m === 1
    ? `${y - 1}-12-01`
    : `${y}-${String(m - 1).padStart(2, '0')}-01`;
}

/** Last day key of the month starting at `monthStart` (YYYY-MM-01). */
export function monthLastDayKey(monthStart: string): string {
  const y = Number(monthStart.slice(0, 4));
  const m = Number(monthStart.slice(5, 7));
  return localDayKey(new Date(y, m, 0));
}

/** Aggregates one calendar month from the full event history. [month]
 * is any day in the month (a 'YYYY-MM-DD' key); the result's [month]
 * is the month's first day. Events from other months never count —
 * including late entries dated in another month. The counted figure
 * is the latest Daily Closing record in the month (its cash amount
 * when positive, else its total, only when positive), mirroring the
 * phone's `summarizeMonthCash`. */
export function summarizeMonthCash(
  month: string,
  allEvents: CashFlowEvent[],
  closings: DailyCashRows['closings'],
): MonthCashSummary {
  const monthStart = `${month.slice(0, 8)}01`;
  const y = Number(monthStart.slice(0, 4));
  const m = Number(monthStart.slice(5, 7));
  const nextMonth =
    m === 12 ? `${y + 1}-01-01` : `${y}-${String(m + 1).padStart(2, '0')}-01`;
  let cashIn = 0;
  let cashOut = 0;
  let hasActivity = false;

  for (const e of allEvents) {
    if (e.day < monthStart || e.day >= nextMonth) continue;
    hasActivity = true;
    const s = signed(e);
    if (s >= 0) cashIn += s;
    else cashOut += -s;
  }

  let latest: DailyCashRows['closings'][number] | null = null;
  for (const c of closings) {
    if (c.date < monthStart || c.date >= nextMonth) continue;
    hasActivity = true;
    if (latest === null || c.timestamp > latest.timestamp) latest = c;
  }
  let countedClosing: number | null = null;
  if (latest !== null) {
    const v = latest.cash_amount > 0 ? latest.cash_amount : latest.total;
    if (v > 0) countedClosing = v;
  }

  const net = cashIn - cashOut;
  return {
    month: monthStart,
    cashIn,
    cashOut,
    net,
    expectedClosing: net,
    countedClosing,
    countedDifference:
      countedClosing === null ? null : net - countedClosing,
    hasActivity,
  };
}
