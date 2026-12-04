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
 *
 * KNOWN DESKTOP GAPS (v2.7.44 — reported, not papered over):
 * - The `expenses` table has no `payment_method` column, so desktop
 *   expenses cannot split online vs cash: every desktop expense
 *   counts as today's cash (the phone's legacy default). An expense
 *   entered on the phone with an online method syncs to the laptop
 *   without its method and lands in the cash bucket here.
 * - Khata rows carry an INTEGER `sale_id` and no `khata_sale_` string
 *   keys, so the phone's key-prefix recognition cannot mirror. The
 *   'Khata Bill' method marker DOES mirror (see khataEntryMovesCash).
 * - Sales rows carry no customer id, so the phone's v2.7.43
 *   smart-matching safety net (invisible-class entries linked by
 *   same-customer/day/amount sale) cannot mirror: desktop udhaar is
 *   directly-linked entries only, and an invisible-class entry stays
 *   a manual cash loan here. Never mirror the match by amount alone:
 *   a manual loan and a same-amount sale on one day would reclassify
 *   wrongly.
 * - The desktop `daily_closings` table stores `online_amount`
 *   (ingested from the phone); `getDailyCashRows` must select it —
 *   see src/db.ts.
 */

export type CashFlowKind =
  | 'cashSale'
  | 'khataReceived'
  | 'khataLoan'
  | 'vendorPayment'
  | 'expense'
  | 'adjustment'
  | 'onlineSale'
  | 'onlineKhataReceived'
  | 'onlineKhataLoan'
  | 'onlineVendorPayment'
  | 'onlineExpense';

export interface CashFlowEvent {
  kind: CashFlowKind;
  /** Local day key, YYYY-MM-DD. */
  day: string;
  amount: number;
  label: string;
  detail?: string;
  /** Raw stored timestamp, for newest-first ordering. */
  timestamp: string;
  /** True when this outflow was paid from saved / previous-day cash:
   * it deducts from the Cash Pool on its entry date, never from the
   * entry day's drawer or its totalSale. Only vendor payments,
   * expenses and manual khata loans carry it. */
  isSavedCash?: boolean;
}

export interface DailyCashSummary {
  day: string;
  openingCash: number;
  openingOnline: number;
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
  onlineSales: number;
  onlineSaleCount: number;
  onlineKhataReceived: number;
  onlineKhataReceivedCount: number;
  onlineKhataLoans: number;
  onlineKhataLoanCount: number;
  onlineVendorPayments: number;
  onlineVendorPaymentCount: number;
  onlineExpenses: number;
  onlineExpenseCount: number;
  countedClosing: number | null;
  todaysEvents: CashFlowEvent[];
  totalIn: number;
  totalOut: number;
  net: number;
  closingCash: number;
  tomorrowOpeningCash: number;
  countedDifference: number | null;
  /** The unified day model (v2.7.44): see `DayAccounting`. */
  hasClosingRecord: boolean;
  closingCashTake: number;
  closingOnlineTake: number;
  extraCashSales: number;
  extraOnlineSales: number;
  effectiveCashSales: number;
  effectiveOnlineSales: number;
  effectiveCashIn: number;
  effectiveOnlineIn: number;
  todayCashOut: number;
  savedCashOut: number;
  todayVendorPayments: number;
  todayExpenses: number;
  todayKhataLoans: number;
  savedVendorPayments: number;
  savedExpenses: number;
  savedKhataLoans: number;
  todayVendorPaymentCount: number;
  todayExpenseCount: number;
  todayKhataLoanCount: number;
  savedVendorPaymentCount: number;
  savedExpenseCount: number;
  savedKhataLoanCount: number;
  cashShortage: number;
  onlineShortage: number;
  expectedTillCash: number;
  expectedTillOnline: number;
  closingCashBalance: number;
  closingOnlineBalance: number;
  onlineTotalIn: number;
  onlineTotalOut: number;
  onlineNet: number;
  onlineClosing: number;
  /** Day-model sale figures, from the same `DayAccounting` the
   * dashboard hero uses: totalSale is the one total for the day
   * (effective cash + effective online + udhaar bills). */
  totalSale: number;
  udhaarBills: number;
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
 * Matches BOTH the old stored string 'Cash (Tomorrow)' and the
 * stored string 'Cash (Previous Day)', so existing records re-bucket
 * without any data migration.
 *
 * Bucketing (v2.7.44): khata ledger entries with this method keep
 * their timestamp-day placement (the v2.7.28 day-1 attribution).
 * Vendor payments, expenses and manual khata loans with this method
 * are SAVED-cash outflows: they deduct from the Cash Pool ON THEIR
 * ENTRY DATE and never shift into day−1's todayCashOut (shifting
 * them would inflate yesterday's sale). There is no day-shift left
 * in the outflow builders. */
export function isPreviousDayCashMethod(
  method: string | null | undefined,
): boolean {
  const m = (method ?? '').trim().toLowerCase();
  return m === 'cash (tomorrow)' || m === 'cash (previous day)';
}

/** Display form of a payment-method string: both stored forms of the
 * saved-cash method ('Cash (Tomorrow)' and 'Cash (Previous Day)')
 * render as 'Cash (Saved / Prev. Day)' (v2.7.44). The stored value
 * is never rewritten — only recognition and display change, so no
 * data migration is needed. */
export function displayPaymentMethod(
  method: string | null | undefined,
): string {
  const m = (method ?? '').trim();
  if (isPreviousDayCashMethod(m)) return 'Cash (Saved / Prev. Day)';
  return m;
}

/** Whether a payment method means online money: bank, wallet, card,
 * cheque, or an explicit 'online' label. Disjoint from
 * `isCashMethod`: no method string is both, and an empty/missing
 * method is cash, never online (the historical default). */
export function isOnlineMethod(
  method: string | null | undefined,
): boolean {
  const m = (method ?? '').trim().toLowerCase();
  return (
    m.includes('bank') ||
    m.includes('jazzcash') ||
    m.includes('easypaisa') ||
    m.includes('card') ||
    m.includes('cheque') ||
    m.includes('online')
  );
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

/** Whether a khata ledger entry is sale-linked credit (the v2.7.43
 * unified predicate, desktop port): a linked sale id, the 'Khata
 * Bill' method marker, or the Store POS note. The phone's third
 * leg — an entry key starting `khata_sale_` — cannot mirror here:
 * desktop khata rows carry an INTEGER id and no string key. The
 * smart-matching safety net does not mirror either (no customer id
 * on sales rows); see the gap note at the top. */
export function isSaleLinkedKhataEntry(entry: {
  payment_method?: string | null;
  sale_id?: number | string | null;
  notes?: string | null;
}): boolean {
  const saleId = entry.sale_id;
  if (
    saleId !== null &&
    saleId !== undefined &&
    String(saleId) !== '' &&
    String(saleId) !== '0'
  ) {
    return true;
  }
  if ((entry.payment_method ?? '').trim().toLowerCase().startsWith('khata bill')) {
    return true;
  }
  if ((entry.notes ?? '').includes('Store POS Order #')) return true;
  return false;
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

/** Whether a khata ledger entry moves the ONLINE balance. Mirrors the
 * phone's `khataEntryMovesOnline`: Wasool only when paid online; a
 * manual loan handed over online (no linked sale, no 'Khata Bill'
 * marker). A loan stored with the 'Credit / Loan' marker says nothing
 * about the medium, so it is NOT online: it stays in the cash bucket
 * by the historical default. Sale-linked loans move no money in
 * either bucket. */
export function khataEntryMovesOnline(entry: {
  type: string;
  payment_method?: string | null;
  sale_id?: number | string | null;
  notes?: string | null;
}): boolean {
  const method = entry.payment_method ?? null;
  const m = (method ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  const saleId = entry.sale_id;
  const hasSale =
    saleId !== null &&
    saleId !== undefined &&
    String(saleId) !== '' &&
    String(saleId) !== '0';
  if (hasSale) return false;
  if ((entry.notes ?? '').includes('Store POS Order #')) return false;
  return isOnlineMethod(method);
}

/** Whether a khata ledger entry moves SAVED / previous-day cash out
 * of the Cash Pool: only a MANUAL loan (no linked sale, no 'Khata
 * Bill' marker) paid with the saved-cash method. Sale-linked credit
 * loans move no money in any bucket, and Wasool (PAYMENT) is a
 * recovery — it lands in the drawer on its timestamp day and is
 * never saved cash. Disjoint from `khataEntryMovesCash` and
 * `khataEntryMovesOnline`: no entry moves two buckets. */
export function khataEntryMovesSavedCash(entry: {
  type: string;
  payment_method?: string | null;
  sale_id?: number | string | null;
  notes?: string | null;
}): boolean {
  if (entry.type.toUpperCase() === 'PAYMENT') return false;
  const method = entry.payment_method ?? null;
  const m = (method ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  const saleId = entry.sale_id;
  const hasSale =
    saleId !== null &&
    saleId !== undefined &&
    String(saleId) !== '' &&
    String(saleId) !== '0';
  if (hasSale) return false;
  if ((entry.notes ?? '').includes('Store POS Order #')) return false;
  return isPreviousDayCashMethod(method);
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

/** The online part of a sale: split payments contribute only their
 * online part; otherwise the whole total when the method is online.
 * Mirrors the phone's `onlineFromSale`. */
export function onlineFromSale(sale: {
  total: number;
  payment_method: string;
  payments?: { method: string; amount: number }[];
}): number {
  const payments = sale.payments;
  if (payments && payments.length > 0) {
    let online = 0;
    for (const p of payments) {
      if (isOnlineMethod(p.method)) online += p.amount;
    }
    return online;
  }
  return isOnlineMethod(sale.payment_method) ? sale.total : 0;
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
    online_amount: number;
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
    // Desktop expenses carry no payment method (the table has no
    // column): every desktop expense counts as today's cash, the
    // phone's legacy default. A phone-entered online expense syncs
    // here without its method and lands in the cash bucket — the
    // documented desktop gap, not a rule difference.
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
    // 'Cash (Saved / Prev. Day)' is a SAVED-cash outflow (v2.7.44):
    // it deducts from the Cash Pool ON ITS ENTRY DATE and never
    // shifts into day−1 (shifting it inflated yesterday's sale).
    // The v2.7.28 day-1 rule survives ONLY for khata ledger entries.
    // The month-boundary chain rule is unchanged: an event from the
    // previous month never enters the new month's opening (see
    // summarizeDailyCash).
    const saved = isPreviousDayCashMethod(p.payment_method);
    if (p.amount <= 0) continue;
    events.push({
      kind: 'vendorPayment',
      day: stampDay,
      amount: p.amount,
      label: p.vendor_name || 'Vendor payment',
      detail: `${timeLabel(p.timestamp)} · PO #${p.po_id ?? ''}${saved ? ' · Saved cash' : ''}`,
      timestamp: p.timestamp,
      isSavedCash: saved,
    });
  }

  for (const k of rows.khata) {
    // Manual cash loans deduct from today's drawer the moment they are
    // added; sale-linked credit loans move no cash — see
    // khataEntryMovesCash. A manual loan paid from saved cash deducts
    // from the Cash Pool on its entry date instead — see
    // khataEntryMovesSavedCash. This is what makes a desktop Udhaar
    // entry (stored with the 'Credit / Loan' marker, no linked sale)
    // count, where the old cash-only check silently dropped it.
    const movesSaved = khataEntryMovesSavedCash(k);
    if (!movesSaved && !khataEntryMovesCash(k)) continue;
    const day = dayKey(k.timestamp);
    if (day === null) continue;
    events.push({
      kind: k.type === 'PAYMENT' ? 'khataReceived' : 'khataLoan',
      day,
      amount: k.amount,
      label: k.customer_name,
      detail: `${timeLabel(k.timestamp)}${movesSaved ? ' · Saved cash' : ''}`,
      timestamp: k.timestamp,
      isSavedCash: movesSaved,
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

/** Builds the full ONLINE-movement history from the same rows
 * `buildCashFlowEvents` reads: the online-bucket counterpart of the
 * drawer list. Every event here moves the online balance, never the
 * drawer; every cash-moving record is excluded, so the two lists
 * partition the sources exactly — no record is counted twice and
 * none is dropped. Drawer corrections (adjustments) have no payment
 * method and never appear here. Online events bucket to their
 * timestamp day. Saved-cash outflows never appear here: they are a
 * cash-pool concept, not an online one. Mirrors the phone's
 * `buildOnlineFlowEvents`. Desktop expenses carry no method, so no
 * desktop expense ever appears here (see the gap note at the top). */
export function buildOnlineFlowEvents(rows: DailyCashRows): CashFlowEvent[] {
  const events: CashFlowEvent[] = [];

  for (const s of rows.sales) {
    const day = dayKey(s.timestamp);
    if (day === null) continue;
    const online = onlineFromSale(s);
    if (online <= 0) continue;
    events.push({
      kind: 'onlineSale',
      day,
      amount: online,
      label: `Sale ${s.id}`,
      detail: timeLabel(s.timestamp),
      timestamp: s.timestamp,
    });
  }

  for (const p of rows.vendorPayments) {
    if (!isOnlineMethod(p.payment_method)) continue;
    const day = dayKey(p.timestamp);
    if (day === null) continue;
    if (p.amount <= 0) continue;
    events.push({
      kind: 'onlineVendorPayment',
      day,
      amount: p.amount,
      label: p.vendor_name || 'Vendor payment',
      detail: `${timeLabel(p.timestamp)} · PO #${p.po_id ?? ''}`,
      timestamp: p.timestamp,
    });
  }

  for (const k of rows.khata) {
    // Mirror of the cash loop: online Wasool adds to the online
    // balance the moment it is recorded; a manual loan handed over
    // online deducts from it. Sale-linked credit loans move no money
    // in either bucket — see khataEntryMovesOnline.
    if (!khataEntryMovesOnline(k)) continue;
    const day = dayKey(k.timestamp);
    if (day === null) continue;
    events.push({
      kind: k.type === 'PAYMENT' ? 'onlineKhataReceived' : 'onlineKhataLoan',
      day,
      amount: k.amount,
      label: k.customer_name,
      detail: timeLabel(k.timestamp),
      timestamp: k.timestamp,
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

/** The usable typed take per day, from the latest Daily Closing
 * record for that day — the desktop mirror of the phone's
 * `closingTake` + `latestClosingsByDay`. A record is usable only
 * when it carries a take: cash+online > 0 → (cash, online); else
 * total > 0 → (total, 0); else the day is unclosed ("a zero record
 * counts as no closing"). Only well-formed YYYY-MM-DD keys anchor
 * the chain, mirroring the phone's closingDateKeyDay validation. */
export function closingTakesByDay(
  closings: DailyCashRows['closings'],
): Map<string, { cashTake: number; onlineTake: number }> {
  const latest = new Map<string, DailyCashRows['closings'][number]>();
  for (const c of closings) {
    if (!/^\d{4}-\d{2}-\d{2}$/.test(c.date)) continue;
    const m = Number(c.date.slice(5, 7));
    const d = Number(c.date.slice(8, 10));
    if (m < 1 || m > 12 || d < 1 || d > 31) continue;
    const prev = latest.get(c.date);
    if (prev === undefined || c.timestamp > prev.timestamp) {
      latest.set(c.date, c);
    }
  }
  const out = new Map<string, { cashTake: number; onlineTake: number }>();
  for (const [date, c] of latest) {
    if (c.cash_amount + c.online_amount > 0) {
      out.set(date, { cashTake: c.cash_amount, onlineTake: c.online_amount });
    } else if (c.total > 0) {
      out.set(date, { cashTake: c.total, onlineTake: 0 });
    }
  }
  return out;
}

/**
 * One day's unified accounting (v2.7.44) — the single source of truth
 * shared by the dashboard hero, the Daily Cash screen and the Daily
 * Closing card on the phone, and by this desktop engine. Every field
 * is a plain number; there are no Date objects and no streams, so the
 * same numbers can be recomputed anywhere from the same inputs.
 *
 * Meanings: `closingCashTake` is the cash left in today's drawer at
 * closing, AFTER today's cash payouts, EXCLUDING carried-over cash.
 * `closingOnlineTake` is the GROSS online money received today,
 * BEFORE any online vendor payments/expenses. `udhaarBills` is goods
 * sold on credit only — never cash/online udhaarOut loans.
 * Recoveries (`khataWasool*`) feed the inflow and the extra-sales
 * subtraction; they are never new sales.
 */
export interface DayAccounting {
  day: string;
  openingCash: number;
  openingOnline: number;
  cashBills: number;
  onlineBills: number;
  udhaarBills: number;
  khataWasoolCash: number;
  khataWasoolOnline: number;
  todayCashOut: number;
  savedCashOut: number;
  onlineOut: number;
  hasClosingRecord: boolean;
  closingCashTake: number;
  closingOnlineTake: number;
  extraCashSales: number;
  extraOnlineSales: number;
  effectiveCashSales: number;
  effectiveOnlineSales: number;
  effectiveCashIn: number;
  effectiveOnlineIn: number;
  totalSale: number;
  cashShortage: number;
  onlineShortage: number;
  expectedTillCash: number;
  expectedTillOnline: number;
  closingCashBalance: number;
  closingOnlineBalance: number;
}

/** Pure formula core (v2.7.44): derives every computed field from the
 * raw day inputs. No closing record → extras are zero and totalSale
 * is the recorded bills only; vendor payments and expenses are never
 * added on top of bills when there is no closing. Pool identity:
 * opening + effectiveIn − out − shortage == opening + take, on
 * shortage and non-shortage days alike. */
export function dayAccountingFromParts(parts: {
  day: string;
  openingCash: number;
  openingOnline: number;
  cashBills: number;
  onlineBills: number;
  udhaarBills: number;
  khataWasoolCash: number;
  khataWasoolOnline: number;
  todayCashOut: number;
  savedCashOut: number;
  onlineOut: number;
  closingCashTake: number | null;
  closingOnlineTake: number | null;
}): DayAccounting {
  const hasClosingRecord =
    parts.closingCashTake !== null || parts.closingOnlineTake !== null;
  const closingCashTake = parts.closingCashTake ?? 0;
  const closingOnlineTake = parts.closingOnlineTake ?? 0;
  const extraCashSales =
    parts.closingCashTake === null
      ? 0
      : Math.max(
          0,
          closingCashTake + parts.todayCashOut - (parts.cashBills + parts.khataWasoolCash),
        );
  const extraOnlineSales =
    parts.closingOnlineTake === null
      ? 0
      : Math.max(0, closingOnlineTake - (parts.onlineBills + parts.khataWasoolOnline));
  const effectiveCashSales = parts.cashBills + extraCashSales;
  const effectiveOnlineSales = parts.onlineBills + extraOnlineSales;
  const effectiveCashIn = effectiveCashSales + parts.khataWasoolCash;
  const effectiveOnlineIn = effectiveOnlineSales + parts.khataWasoolOnline;
  const totalSale = effectiveCashSales + effectiveOnlineSales + parts.udhaarBills;
  const cashShortage =
    parts.closingCashTake === null
      ? 0
      : Math.max(
          0,
          parts.cashBills + parts.khataWasoolCash - (closingCashTake + parts.todayCashOut),
        );
  const onlineShortage =
    parts.closingOnlineTake === null
      ? 0
      : Math.max(0, parts.onlineBills + parts.khataWasoolOnline - closingOnlineTake);
  const expectedTillCash = parts.cashBills + parts.khataWasoolCash - parts.todayCashOut;
  const expectedTillOnline =
      parts.onlineBills + parts.khataWasoolOnline - parts.onlineOut;
  return {
    day: parts.day,
    openingCash: parts.openingCash,
    openingOnline: parts.openingOnline,
    cashBills: parts.cashBills,
    onlineBills: parts.onlineBills,
    udhaarBills: parts.udhaarBills,
    khataWasoolCash: parts.khataWasoolCash,
    khataWasoolOnline: parts.khataWasoolOnline,
    todayCashOut: parts.todayCashOut,
    savedCashOut: parts.savedCashOut,
    onlineOut: parts.onlineOut,
    hasClosingRecord,
    closingCashTake,
    closingOnlineTake,
    extraCashSales,
    extraOnlineSales,
    effectiveCashSales,
    effectiveOnlineSales,
    effectiveCashIn,
    effectiveOnlineIn,
    totalSale,
    cashShortage,
    onlineShortage,
    expectedTillCash,
    expectedTillOnline,
    closingCashBalance:
      parts.openingCash + effectiveCashIn - parts.todayCashOut - parts.savedCashOut,
    closingOnlineBalance: parts.openingOnline + effectiveOnlineIn - parts.onlineOut,
  };
}

/** Goods sold on credit in one day: directly sale-linked khata
 * entries only (sale_id, the 'Khata Bill' marker, or the Store POS
 * note), valued at the linked sale's total — plus the credit leg of
 * every sale no entry stands in for (see below). The phone's v2.7.43
 * smart-matching safety net does NOT mirror here — desktop sales
 * rows carry no customer id (see the gap note at the top) — so an
 * invisible-class entry stays a manual cash loan on desktop. Never
 * mirror the match by amount alone.
 *
 * The unmatched-leg pass mirrors the phone: a sale recorded on
 * credit with NO khata entry at all is still goods sold on credit —
 * dropping it would repeat the v2.7.43 miss in reverse. The leg is
 * the sale total minus its cash and online legs, so a split sale
 * never double-counts the cash/online part, and a sale claimed by
 * a linked entry (by sale id, or — for a marker/note link with no
 * resolvable id — by equal total, since the marker DECLARES the
 * linkage) is never counted again. */
export function saleLinkedUdhaarForDay(
  day: string,
  rows: DailyCashRows,
): number {
  const daySales = rows.sales.filter((s) => dayKey(s.timestamp) === day);
  const salesById = new Map<number, number>();
  for (const s of daySales) salesById.set(s.id, s.total);
  const claimed = new Set<number>();
  let udhaar = 0;
  for (const k of rows.khata) {
    if (k.type.toUpperCase() !== 'LOAN') continue;
    if (dayKey(k.timestamp) !== day) continue;
    if (!isSaleLinkedKhataEntry(k)) continue;
    const saleId = typeof k.sale_id === 'number' ? k.sale_id : Number(k.sale_id);
    const saleTotal = salesById.get(saleId);
    if (saleTotal !== undefined) {
      udhaar += saleTotal;
      claimed.add(saleId);
    } else if (
      (k.payment_method ?? '').trim().toLowerCase().startsWith('khata bill') ||
      (k.notes ?? '').includes('Store POS Order #')
    ) {
      // Marker/note link with no resolvable sale id: claim the first
      // unclaimed sale of the same total so its leg is not counted
      // again below; the entry amount stands in for those goods.
      const match = daySales.find(
        (s) => !claimed.has(s.id) && Math.abs(s.total - k.amount) < 0.005,
      );
      if (match !== undefined) claimed.add(match.id);
      udhaar += k.amount;
    }
  }
  for (const s of daySales) {
    if (claimed.has(s.id)) continue;
    const leg = s.total - cashFromSale(s) - onlineFromSale(s);
    if (leg > 0.005) udhaar += leg;
  }
  return udhaar;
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
/** Summarizes one day's drawer + online balances from the full event
 * history, under the v2.7.44 unified day model. Mirrors the phone's
 * `summarizeDailyCash` in `lib/models/daily_cash.dart` — the same
 * pool chain, the same today/saved split, the same today-scoped
 * till check. Pass the online event list from
 * `buildOnlineFlowEvents` as `onlineEvents` to get the online
 * section; without it the online figures stay zero (the old
 * drawer-only contract). Pass `rows` to get the day's udhaar term
 * from `saleLinkedUdhaarForDay`; without rows the summary's day
 * model carries udhaar 0 (the cash/online figures are unaffected).
 *
 * The pool chain: every earlier day in this month contributes — a
 * closed day its typed take minus its saved-cash outflows, an
 * unclosed day its computed net. The chain never crosses a month
 * boundary. Drawer corrections are count adjustments, not flows:
 * they fold into the carried-forward balance only, never into the
 * till check or the pool identity. */
export function summarizeDailyCash(
  day: string,
  allEvents: CashFlowEvent[],
  closings: DailyCashRows['closings'],
  onlineEvents?: CashFlowEvent[],
  rows?: DailyCashRows,
): DailyCashSummary {
  // Day keys are YYYY-MM-DD, so string comparison is chronological.
  const monthStart = `${day.slice(0, 8)}01`;
  let hasHistory = false;

  // Net cash per earlier day in this month, for the opening chain.
  const netsByDay = new Map<string, number>();
  const savedOutByDay = new Map<string, number>();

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
  let todayVendorPayments = 0;
  let todayExpenses = 0;
  let todayKhataLoans = 0;
  let savedVendorPayments = 0;
  let savedExpenses = 0;
  let savedKhataLoans = 0;
  let todayVendorPaymentCount = 0;
  let todayExpenseCount = 0;
  let todayKhataLoanCount = 0;
  let savedVendorPaymentCount = 0;
  let savedExpenseCount = 0;
  let savedKhataLoanCount = 0;
  const todays: CashFlowEvent[] = [];

  for (const e of allEvents) {
    // Online kinds never belong in the cash list; a mixed list must
    // never leak online figures into the drawer (and vice versa).
    if (e.kind.startsWith('online')) continue;
    if (e.day < day) {
      // The chain never crosses a month boundary: an event from an
      // earlier month never enters this month's opening — not even
      // one recorded late, after the new month began.
      if (e.day < monthStart) continue;
      hasHistory = true;
      netsByDay.set(e.day, (netsByDay.get(e.day) ?? 0) + signed(e));
      if (e.isSavedCash) {
        savedOutByDay.set(e.day, (savedOutByDay.get(e.day) ?? 0) + e.amount);
      }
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
      // Today/saved split: the outflow rows show today's drawer
      // outflows apart from saved-cash outflows.
      if (e.isSavedCash) {
        if (e.kind === 'vendorPayment') {
          savedVendorPayments += e.amount;
          savedVendorPaymentCount++;
        } else if (e.kind === 'expense') {
          savedExpenses += e.amount;
          savedExpenseCount++;
        } else if (e.kind === 'khataLoan') {
          savedKhataLoans += e.amount;
          savedKhataLoanCount++;
        }
      } else {
        if (e.kind === 'vendorPayment') {
          todayVendorPayments += e.amount;
          todayVendorPaymentCount++;
        } else if (e.kind === 'expense') {
          todayExpenses += e.amount;
          todayExpenseCount++;
        } else if (e.kind === 'khataLoan') {
          todayKhataLoans += e.amount;
          todayKhataLoanCount++;
        }
      }
    }
    // Later days are ignored.
  }

  // Online in/out per earlier day in this month, and today's online
  // totals: the same walk over the separate online event list. Only
  // online kinds are counted; anything else in the list is ignored.
  // Earlier days keep in and out separate: the opening computation
  // needs each day's take and outflows apart.
  let onlineSales = 0;
  let onlineSaleCount = 0;
  let onlineKhataReceived = 0;
  let onlineKhataReceivedCount = 0;
  let onlineKhataLoans = 0;
  let onlineKhataLoanCount = 0;
  let onlineVendorPayments = 0;
  let onlineVendorPaymentCount = 0;
  let onlineExpenses = 0;
  let onlineExpenseCount = 0;
  const onlineInByDay = new Map<string, number>();
  const onlineOutByDay = new Map<string, number>();
  for (const e of onlineEvents ?? []) {
    if (!e.kind.startsWith('online')) continue;
    const isIn = e.kind === 'onlineSale' || e.kind === 'onlineKhataReceived';
    if (e.day < day) {
      if (e.day < monthStart) continue;
      if (isIn) {
        onlineInByDay.set(e.day, (onlineInByDay.get(e.day) ?? 0) + e.amount);
      } else {
        onlineOutByDay.set(e.day, (onlineOutByDay.get(e.day) ?? 0) + e.amount);
      }
    } else if (e.day === day) {
      if (e.kind === 'onlineSale') {
        onlineSales += e.amount;
        onlineSaleCount++;
      } else if (e.kind === 'onlineKhataReceived') {
        onlineKhataReceived += e.amount;
        onlineKhataReceivedCount++;
      } else if (e.kind === 'onlineKhataLoan') {
        onlineKhataLoans += e.amount;
        onlineKhataLoanCount++;
      } else if (e.kind === 'onlineVendorPayment') {
        onlineVendorPayments += e.amount;
        onlineVendorPaymentCount++;
      } else if (e.kind === 'onlineExpense') {
        onlineExpenses += e.amount;
        onlineExpenseCount++;
      }
    }
  }

  // Newest first, by stored timestamp; unparseable timestamps go last.
  const timeOf = (ts: string) => {
    const t = Date.parse(ts);
    return Number.isNaN(t) ? 0 : t;
  };
  todays.sort((a, b) => timeOf(b.timestamp) - timeOf(a.timestamp));

  // Typed takes per day: the latest Daily Closing record for the day.
  // A day is closed only when its record carries a usable take (see
  // closingTakesByDay); a zero record counts as no closing.
  const takesByDay = closingTakesByDay(closings);
  const takeToday = takesByDay.get(day);
  const countedClosing = takeToday?.cashTake ?? null;

  // The pool chain: every earlier day in this month contributes — a
  // closed day its typed take minus its saved-cash outflows, an
  // unclosed day its computed net. An earlier closing record is
  // history even when the day has no events.
  let opening = 0;
  const poolDays = new Set<string>([...netsByDay.keys(), ...savedOutByDay.keys()]);
  for (const key of takesByDay.keys()) {
    if (key >= monthStart && key < day) {
      poolDays.add(key);
      hasHistory = true;
    }
  }
  for (const d of poolDays) {
    const take = takesByDay.get(d);
    if (take !== undefined) {
      opening += take.cashTake - (savedOutByDay.get(d) ?? 0);
    } else {
      opening += netsByDay.get(d) ?? 0;
    }
  }

  // Opening online is the same pool rule for the online bucket: a
  // closed day contributes its typed online take minus its online
  // outflows, an unclosed day its computed online in minus its
  // outflows. The walk runs only when the caller provided the online
  // event list; without it the online figures stay zero.
  let openingOnline = 0;
  if (onlineEvents !== undefined) {
    const days = new Set<string>([
      ...onlineInByDay.keys(),
      ...onlineOutByDay.keys(),
      ...takesByDay.keys(),
    ]);
    for (const d of days) {
      if (d >= day || d < monthStart) continue;
      const take = takesByDay.get(d);
      if (take !== undefined) {
        openingOnline += take.onlineTake - (onlineOutByDay.get(d) ?? 0);
      } else {
        openingOnline += (onlineInByDay.get(d) ?? 0) - (onlineOutByDay.get(d) ?? 0);
      }
    }
  }

  const todayCashOut = todayVendorPayments + todayExpenses + todayKhataLoans;
  const todaySavedCashOut = savedVendorPayments + savedExpenses + savedKhataLoans;
  const accounting = dayAccountingFromParts({
    day,
    openingCash: opening,
    openingOnline,
    cashBills: cashSales,
    onlineBills: onlineSales,
    // Event lists carry no udhaar classification: the day model's
    // udhaar term is assembled from the raw rows when provided. It
    // never affects the cash/online figures here.
    udhaarBills: rows === undefined ? 0 : saleLinkedUdhaarForDay(day, rows),
    khataWasoolCash: khataReceived,
    khataWasoolOnline: onlineKhataReceived,
    todayCashOut,
    savedCashOut: todaySavedCashOut,
    onlineOut: onlineKhataLoans + onlineVendorPayments + onlineExpenses,
    closingCashTake: takeToday?.cashTake ?? null,
    closingOnlineTake: takeToday?.onlineTake ?? null,
  });

  const totalIn = cashSales + khataReceived + adjustmentsIn;
  const totalOut = khataLoans + vendorPayments + expenses + adjustmentsOut;
  const net = totalIn - totalOut;
  // Drawer corrections are count adjustments, not flows: they move
  // the carried-forward balance but never the till check or the
  // pool identity.
  const closingCashBalance = accounting.closingCashBalance + adjustmentsIn - adjustmentsOut;
  const onlineTotalIn = onlineSales + onlineKhataReceived;
  const onlineTotalOut = onlineKhataLoans + onlineVendorPayments + onlineExpenses;

  return {
    day,
    openingCash: opening,
    openingOnline,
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
    onlineSales,
    onlineSaleCount,
    onlineKhataReceived,
    onlineKhataReceivedCount,
    onlineKhataLoans,
    onlineKhataLoanCount,
    onlineVendorPayments,
    onlineVendorPaymentCount,
    onlineExpenses,
    onlineExpenseCount,
    countedClosing,
    todaysEvents: todays,
    totalIn,
    totalOut,
    net,
    closingCash: closingCashBalance,
    tomorrowOpeningCash: takeToday !== undefined
      ? takeToday.cashTake - todaySavedCashOut
      : closingCashBalance,
    // The TODAY-SCOPED till gap: counted take minus what today's
    // recorded flows say the till should hold. Positive = extra /
    // unbilled cash sales; negative = short. NEVER computed against
    // opening + todayIn (that comparison made the fake −10,540).
    countedDifference:
      countedClosing === null ? null : countedClosing - accounting.expectedTillCash,
    hasClosingRecord: takeToday !== undefined,
    closingCashTake: takeToday?.cashTake ?? 0,
    closingOnlineTake: takeToday?.onlineTake ?? 0,
    extraCashSales: accounting.extraCashSales,
    extraOnlineSales: accounting.extraOnlineSales,
    effectiveCashSales: accounting.effectiveCashSales,
    effectiveOnlineSales: accounting.effectiveOnlineSales,
    effectiveCashIn: accounting.effectiveCashIn,
    effectiveOnlineIn: accounting.effectiveOnlineIn,
    todayCashOut,
    savedCashOut: todaySavedCashOut,
    todayVendorPayments,
    todayExpenses,
    todayKhataLoans,
    savedVendorPayments,
    savedExpenses,
    savedKhataLoans,
    todayVendorPaymentCount,
    todayExpenseCount,
    todayKhataLoanCount,
    savedVendorPaymentCount,
    savedExpenseCount,
    savedKhataLoanCount,
    cashShortage: accounting.cashShortage,
    onlineShortage: accounting.onlineShortage,
    expectedTillCash: accounting.expectedTillCash,
    expectedTillOnline: accounting.expectedTillOnline,
    closingCashBalance,
    closingOnlineBalance: accounting.closingOnlineBalance,
    onlineTotalIn,
    onlineTotalOut,
    onlineNet: onlineTotalIn - onlineTotalOut,
    onlineClosing: accounting.closingOnlineBalance,
    totalSale: accounting.totalSale,
    udhaarBills: accounting.udhaarBills,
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
