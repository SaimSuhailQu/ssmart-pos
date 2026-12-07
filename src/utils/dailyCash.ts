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
 *
 * Phase 2: pool transfers / owner draws live under `cash_movements`
 * (RTDB node, mirrored into a local table by ingest, phone-written
 * only) and closed-day refund outflows in the local-only
 * `sale_refunds` table (written by `returnSaleItems`). Both fold
 * into the pool balances in `summarizeDailyCash` without ever
 * touching the day model, so totalSale cannot move.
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

/** Phase 2 pool movement kinds (the desktop port of the phone's
 * `CashMovementKind`): deposit = Cash → Online, withdrawal =
 * Online → Cash, ownerDraw = out of one pool to the owner. */
export type CashMovementKind = 'deposit' | 'withdrawal' | 'ownerDraw';

/** One pool transfer / owner draw, as stored under `cash_movements`
 * in RTDB and mirrored into the local `cash_movements` table. The
 * amount is always positive; the direction comes from [kind] +
 * [sourcePool]. INVARIANT: a movement NEVER affects totalSale,
 * extraCashSales or extraOnlineSales — `dayAccountingFromParts`
 * never sees movements; `summarizeDailyCash` folds the deltas into
 * the carried-forward balances only, like drawer corrections. */
export interface CashMovement {
  id: string;
  kind: CashMovementKind;
  /** Owner-draw source pool: 'cash' or 'online'. */
  sourcePool: string;
  amount: number;
  note: string;
  timestamp: string;
  /** Which cash the movement came out of (v2.7.96): 'today' or
   * 'saved', recorded at entry time on the phone. Null for movements
   * recorded before v2.7.96 — legacy movements keep their pool
   * booking and show no source label. Display only: the source never
   * re-buckets a movement, so Dec 7 figures are unchanged either way. */
  cashSource?: 'today' | 'saved' | null;
}

/** Parses a stored movement kind; null when unrecognised — the
 * caller skips the record instead of inventing a direction. */
export function tryParseCashMovementKind(
  raw: string | null | undefined,
): CashMovementKind | null {
  const v = (raw ?? '').trim().toLowerCase();
  if (v === 'deposit' || v === 'cash_to_online') return 'deposit';
  if (v === 'withdrawal' || v === 'online_to_cash') return 'withdrawal';
  if (v === 'owner_draw' || v === 'ownerdraw' || v === 'draw') return 'ownerDraw';
  return null;
}

/** Signed Cash Pool delta: deposit / cash owner draw remove cash,
 * withdrawal adds it, an online owner draw touches no cash. */
export function movementCashDelta(m: CashMovement): number {
  if (m.kind === 'deposit') return -m.amount;
  if (m.kind === 'withdrawal') return m.amount;
  return m.sourcePool === 'cash' ? -m.amount : 0;
}

/** Signed Online Pool delta: the mirror of `movementCashDelta`. */
export function movementOnlineDelta(m: CashMovement): number {
  if (m.kind === 'deposit') return m.amount;
  if (m.kind === 'withdrawal') return -m.amount;
  return m.sourcePool === 'online' ? -m.amount : 0;
}

/** Plain-English direction label for a movement. */
export function cashMovementDescription(m: CashMovement): string {
  if (m.kind === 'deposit') return 'Cash → Online deposit';
  if (m.kind === 'withdrawal') return 'Online → Cash withdrawal';
  return m.sourcePool === 'online' ? 'Owner draw (online)' : 'Owner draw (cash)';
}

/** The pool-transfer list suffix (v2.7.96): " · Today's cash" /
 * " · Yesterday's cash", empty for legacy movements with no source. */
export function cashMovementSourceSuffix(m: CashMovement): string {
  if (m.cashSource === 'today') return " · Today's cash";
  if (m.cashSource === 'saved') return " · Yesterday's cash";
  return '';
}

/** Whether a stored `wasool_for` value means the Wasool is for
 * credit given TODAY ('today' / 'for_today') — the only Wasool that
 * counts in today's sale (v2.7.97). Any other value, including a
 * missing field, means the Wasool is for OLDER credit: it is
 * excluded from the sale and only feeds the cash inflow. Legacy
 * entries (recorded before v2.7.97, no field) are older by default;
 * the read-time matcher ([sameDayWasoolByKey]) can still prove one
 * same-day when it repays a same-day loan of the same customer and
 * amount. Mirrors the phone's `tryParseWasoolFor`. */
export function tryParseWasoolFor(raw: unknown): 'today' | 'older' | null {
  const v = String(raw ?? '').trim().toLowerCase();
  if (v === 'today' || v === 'for_today' || v === 'for-today' || v === 'for today') return 'today';
  if (v === 'older' || v === 'for_older' || v === 'for-older' || v === 'for older' || v === 'old' || v === 'previous') return 'older';
  return null;
}

/** Today's-cash deposits that count as OPERATING out (v2.7.97): a
 * Cash → Online deposit made from today's drawer cash is money that
 * left the drawer, so it enters the till check and the sale exactly
 * like a vendor payment. Deposits from saved cash, owner draws and
 * withdrawals never count. Legacy movements (recorded before
 * v2.7.96, no `cash_source`) count as today's cash: the deposit left
 * the drawer and the shop had no source recording then. The
 * correction-paired portion never counts: a deposit that moves
 * drawer-correction money (a re-baseline, not sales) is capped by
 * the day's positive corrections, so a correction and its paired
 * deposit net to zero in the sale — Dec 7: deposits 9,390 −
 * positive corrections 6,390 = 3,000; Dec 5: 4,150 − 4,150 = 0.
 * Mirrors the phone's `operatingDepositOut`. */
export function operatingDepositOut(
  movements: CashMovement[],
  positiveCorrections: number,
): number {
  let deposits = 0;
  for (const m of movements) {
    if (m.kind !== 'deposit') continue;
    if (m.cashSource === 'saved') continue;
    deposits += m.amount;
  }
  const paired = Math.min(deposits, positiveCorrections);
  return deposits - paired;
}

/** Positive drawer corrections for one day, from the adjustments
 * list: the cap behind [operatingDepositOut]. Only positive amounts
 * pair with a deposit (a re-baseline INTO the drawer); negative
 * corrections are cash removals and never pair. Mirrors the phone's
 * `positiveCorrectionsOnDay`. */
export function positiveCorrectionsOnDay(
  adjustments: { amount: number; timestamp: string }[],
  day: string,
): number {
  let total = 0;
  for (const a of adjustments) {
    if (dayKey(a.timestamp) !== day) continue;
    if (a.amount > 0) total += a.amount;
  }
  return total;
}

type WasoolMatchEntry = {
  type: string;
  amount: number;
  payment_method?: string | null;
  timestamp: string;
  sale_id?: number | string | null;
  notes?: string | null;
  customer_id?: number | string | null;
  customer_name?: string | null;
  wasool_for?: string | null;
  key: string;
};

/** Read-time Wasool classification for one day (v2.7.97): for every
 * PAYMENT (Wasool) entry on [day], whether it is for credit given
 * TODAY. An explicit `wasool_for` field wins. A legacy entry (no
 * field) counts as same-day ONLY when it repays a same-day MANUAL
 * cash loan — same customer, same day, same amount — each loan
 * consumed once, so one loan can never prove two repayments.
 * Everything unmatched is OLDER: it feeds the cash inflow but never
 * the sale. Sale-linked credit loans move no cash and never match
 * (they are goods, not money given). Returns entry key → is-today,
 * for the day's PAYMENT entries only. Mirrors the phone's
 * `sameDayWasoolByKey`. */
export function sameDayWasoolByKey(
  entries: WasoolMatchEntry[],
  day: string,
): Map<string, boolean> {
  const out = new Map<string, boolean>();
  const matchKey = (e: WasoolMatchEntry) =>
    `${e.customer_id ?? e.customer_name ?? ''}::${(e.customer_name ?? '').trim().toLowerCase()}::${e.amount.toFixed(2)}`;
  const loans = new Map<string, number>();
  for (const e of entries) {
    if (e.type.toUpperCase() === 'PAYMENT') continue;
    if (dayKey(e.timestamp) !== day) continue;
    if (!khataEntryMovesCash(e) && !khataEntryMovesSavedCash(e)) continue;
    const key = matchKey(e);
    loans.set(key, (loans.get(key) ?? 0) + 1);
  }
  for (const e of entries) {
    if (e.type.toUpperCase() !== 'PAYMENT') continue;
    if (dayKey(e.timestamp) !== day) continue;
    const parsed = tryParseWasoolFor(e.wasool_for);
    if (parsed === 'today') {
      out.set(e.key, true);
      continue;
    }
    if (parsed === 'older') {
      out.set(e.key, false);
      continue;
    }
    const key = matchKey(e);
    const remaining = loans.get(key) ?? 0;
    if (remaining > 0) {
      loans.set(key, remaining - 1);
      out.set(e.key, true);
    } else {
      out.set(e.key, false);
    }
  }
  return out;
}

/** [sameDayWasoolByKey] across every day present in [entries]:
 * entry key → is-today. The event builders call this once and look
 * each Wasool entry up, instead of re-matching per entry. Mirrors
 * the phone's `wasoolTodayByKeyAllDays`. */
export function wasoolTodayByKeyAllDays(
  entries: WasoolMatchEntry[],
): Map<string, boolean> {
  const out = new Map<string, boolean>();
  const days = new Set<string>();
  for (const e of entries) {
    const d = dayKey(e.timestamp);
    if (d !== null) days.add(d);
  }
  for (const d of days) {
    for (const [k, v] of sameDayWasoolByKey(entries, d)) out.set(k, v);
  }
  return out;
}

/** The stored payment method for a cash source (v2.7.96): today's
 * cash is plain 'Cash'; yesterday's (saved) cash is the long-standing
 * 'Cash (Previous Day)' method the day model already routes to
 * savedCashOut. The stored method is the single source of truth — no
 * new stored field for vendor payments, expenses or khata loans. */
export function cashMethodForSource(source: 'today' | 'saved'): string {
  return source === 'saved' ? 'Cash (Previous Day)' : 'Cash';
}

/** The cash source a stored method means: the saved method, or plain
 * cash. Non-cash methods have no source (null). */
export function cashSourceForMethod(
  method: string,
): 'today' | 'saved' | null {
  if (isPreviousDayCashMethod(method)) return 'saved';
  if (method.trim().toLowerCase() === 'cash') return 'today';
  return null;
}

/** The saved-cash pile available to fund a yesterday's-cash payment
 * on this day: the cash carried into the day, plus drawer corrections,
 * plus the day's pool transfers (deposits and owner draws already
 * taken out), minus the saved-cash outflows already recorded. A
 * payment larger than this drives the pile negative — the entry
 * dialogs warn instead of saving silently (v2.7.96 guard).
 *
 * Dec 7 proof: opening 9,694 + net corrections 6,386 + pool
 * transfers −9,590 − saved out 2,000 = 4,490 available; the 6,000
 * loan exceeds it by 1,510, so the pile would go to −1,510. */
export function availableSavedCashPile(
  summary: Pick<
    DailyCashSummary,
    | 'openingCash'
    | 'adjustmentsIn'
    | 'adjustmentsOut'
    | 'movementCashNet'
    | 'savedCashOut'
  >,
): number {
  return (
    summary.openingCash +
    (summary.adjustmentsIn - summary.adjustmentsOut) +
    summary.movementCashNet -
    summary.savedCashOut
  );
}

/** A refund outflow posted onto TODAY's ledger for a bill sold on an
 * already-closed previous day (Phase 2, item 3a). Dated the day the
 * money is handed back — never the sale's day — so the closed day's
 * counted closing figures are never rewritten. [paymentMethod] is
 * the refunded leg's method: it decides the pool, exactly like a
 * sale leg. A khata/credit leg moves no pool money. */
export interface SaleRefundRow {
  saleId: number;
  amount: number;
  paymentMethod: string;
  timestamp: string;
  note?: string;
}

/** Whether a refund outflow moves drawer cash (its leg was cash). */
export function refundMovesCash(paymentMethod: string | null | undefined): boolean {
  return isCashMethod(paymentMethod);
}

/** Whether a refund outflow moves the online balance (its leg was
 * online). Disjoint from `refundMovesCash`. */
export function refundMovesOnline(
  paymentMethod: string | null | undefined,
): boolean {
  return isOnlineMethod(paymentMethod);
}

/** Whether refunding a bill sold on [saleDay] must post onto TODAY's
 * ledger: the sale day is strictly before [today] and that day
 * already has a usable Daily Closing record. Same-day refunds keep
 * current behaviour; a prior day with no closing is not closed. */
export function closedDayRefundPostsToToday(
  saleDay: string,
  today: string,
  closedDays: ReadonlySet<string>,
): boolean {
  return saleDay < today && closedDays.has(saleDay);
}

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
  /** True when a Wasool (khataReceived / onlineKhataReceived) event
   * is for credit given TODAY (v2.7.97): it counts in the sale.
   * False means the Wasool is for OLDER credit: it feeds the cash
   * inflow but is subtracted when the unbilled sale is inferred.
   * Set by the event builders from the entry's `wasool_for` field
   * or the read-time loan match; false for every other kind. */
  isSameDayWasool?: boolean;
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
  /** The Wasool split for the day (v2.7.97): same-day Wasool is
   * inside the unbilled sale; older Wasool is subtracted from it.
   * The two legs always sum to `khataReceived` /
   * `onlineKhataReceived`. From the event flag set by the builders
   * from the entry's `wasool_for` field or the read-time
   * same-day-loan match; unproven Wasool is older. */
  khataReceivedSameDay: number;
  khataReceivedOlder: number;
  onlineKhataReceivedSameDay: number;
  onlineKhataReceivedOlder: number;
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
  /** The today's-cash deposits leg of `todayCashOut` (v2.7.97):
   * Cash → Online deposits from today's drawer cash, net of the
   * correction-paired portion. Display only — `todayCashOut`
   * already includes it. */
  todayDepositOut: number;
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
  /** Phase 2 pool movements for this day: signed pool deltas, the
   * count, and the day's movements (newest first). They fold into
   * the carried-forward balances only — never into the day model. */
  movementCashNet: number;
  movementOnlineNet: number;
  movementCount: number;
  movementsToday: CashMovement[];
  /** Phase 2 closed-day refund outflows posted onto this day: money
   * handed back today for bills sold on already-closed days. They
   * reduce the carried-forward balances and totalOut, never the
   * till check or totalSale. */
  refundCashOut: number;
  refundCashCount: number;
  refundOnlineOut: number;
  refundOnlineCount: number;
  refundsToday: SaleRefundRow[];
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
    customer_id?: number | string | null;
    customer_name: string;
    type: 'LOAN' | 'PAYMENT';
    amount: number;
    payment_method?: string;
    timestamp: string;
    sale_id?: number | string | null;
    notes?: string | null;
    /** Which credit this Wasool repays (v2.7.97): 'today' for credit
     * given today, 'older' for previous days' credit, null on legacy
     * entries (older by default; the read-time match can still prove
     * one same-day). */
    wasool_for?: string | null;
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
  /** Phase 2: pool movements mirrored from `cash_movements`. */
  movements?: CashMovement[];
  /** Phase 2: closed-day refund outflows, written by
   * `returnSaleItems` onto the refund day (today). */
  refunds?: SaleRefundRow[];
}

/** Build the flat event list from the raw rows, applying the phone's
 * filters: cash-only methods, positive amounts where the phone skips
 * zero/negative, signed amounts for corrections. */
export function buildCashFlowEvents(rows: DailyCashRows): CashFlowEvent[] {
  const events: CashFlowEvent[] = [];
  // The Wasool period per entry (v2.7.97): same-day Wasool is
  // inside the sale, older Wasool is old-debt recovery. The row
  // index is the match key — stable within this build, and the
  // online builder uses the same rows in the same order.
  const wasoolTodayByKey = wasoolTodayByKeyAllDays(
    rows.khata.map((k, i) => ({ ...k, key: `khata_${i}` })),
  );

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

  rows.khata.forEach((k, i) => {
    // Manual cash loans deduct from today's drawer the moment they are
    // added; sale-linked credit loans move no cash — see
    // khataEntryMovesCash. A manual loan paid from saved cash deducts
    // from the Cash Pool on its entry date instead — see
    // khataEntryMovesSavedCash. This is what makes a desktop Udhaar
    // entry (stored with the 'Credit / Loan' marker, no linked sale)
    // count, where the old cash-only check silently dropped it.
    const movesSaved = khataEntryMovesSavedCash(k);
    if (!movesSaved && !khataEntryMovesCash(k)) return;
    const day = dayKey(k.timestamp);
    if (day === null) return;
    const isPayment = k.type === 'PAYMENT';
    const isTodayWasool = isPayment && (wasoolTodayByKey.get(`khata_${i}`) ?? false);
    events.push({
      kind: isPayment ? 'khataReceived' : 'khataLoan',
      day,
      amount: k.amount,
      label: k.customer_name,
      detail: `${timeLabel(k.timestamp)}${movesSaved ? ' · Saved cash' : ''}`
        // The Wasool period (v2.7.97): same-day Wasool is inside
        // the sale, older Wasool is old-debt recovery. Shown on
        // the line so the shopkeeper can see which it is.
        + (isPayment ? (isTodayWasool ? ' · Today’s credit' : ' · Older credit') : ''),
      timestamp: k.timestamp,
      isSavedCash: movesSaved,
      isSameDayWasool: isTodayWasool,
    });
  });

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
  // The Wasool period per entry (v2.7.97): same-day Wasool is
  // inside the sale, older Wasool is old-debt recovery. The row
  // index is the match key — the cash builder uses the same rows in
  // the same order, so the keys agree.
  const wasoolTodayByKey = wasoolTodayByKeyAllDays(
    rows.khata.map((k, i) => ({ ...k, key: `khata_${i}` })),
  );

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

  rows.khata.forEach((k, i) => {
    // Mirror of the cash loop: online Wasool adds to the online
    // balance the moment it is recorded; a manual loan handed over
    // online deducts from it. Sale-linked credit loans move no money
    // in either bucket — see khataEntryMovesOnline.
    if (!khataEntryMovesOnline(k)) return;
    const day = dayKey(k.timestamp);
    if (day === null) return;
    const isPayment = k.type === 'PAYMENT';
    const isTodayWasool = isPayment && (wasoolTodayByKey.get(`khata_${i}`) ?? false);
    events.push({
      kind: isPayment ? 'onlineKhataReceived' : 'onlineKhataLoan',
      day,
      amount: k.amount,
      label: k.customer_name,
      detail: `${timeLabel(k.timestamp)}`
        // The Wasool period (v2.7.97): same-day Wasool is inside
        // the sale, older Wasool is old-debt recovery.
        + (isPayment ? (isTodayWasool ? ' · Today’s credit' : ' · Older credit') : ''),
      timestamp: k.timestamp,
      isSameDayWasool: isTodayWasool,
    });
  });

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
 * Wasool for TODAY's credit counts in the sale (it is inside the
 * unbilled inference); Wasool for OLDER credit feeds the inflow
 * only and is subtracted from the inference (v2.7.97).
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
  /** The Wasool split (v2.7.97): same-day Wasool is inside the
   * unbilled sale; older Wasool is subtracted from it. The two legs
   * always sum to `khataWasoolCash` / `khataWasoolOnline`. */
  khataWasoolSameDayCash: number;
  khataWasoolOlderCash: number;
  khataWasoolSameDayOnline: number;
  khataWasoolOlderOnline: number;
  todayCashOut: number;
  savedCashOut: number;
  onlineOut: number;
  /** The today's-cash deposits leg of `todayCashOut` (v2.7.97). */
  todayDepositOut: number;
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

/** Pure formula core (v2.7.44, Wasool rule v2.7.97): derives every
 * computed field from the raw day inputs. No closing record →
 * extras are zero and totalSale is the recorded bills only; vendor
 * payments and expenses are never added on top of bills when there
 * is no closing. Wasool for credit given TODAY counts in the sale
 * (it is inside the unbilled inference); Wasool for OLDER credit is
 * subtracted from the inference and never counts as today's sale.
 * The cash that came in is the same either way — only the split
 * between "sale" and "old recovery" moves — so on a closed day the
 * effective in is the sales figure plus the older Wasool (it is NOT
 * inside the sales figure — the inference subtracted it — while the
 * same-day Wasool IS inside, via the take); with no closing the
 * full recorded inflow (bills + all Wasool) stands. Pool identity:
 * opening + effectiveIn − out − shortage == opening + take, on
 * shortage and non-shortage days alike. Per-channel closing
 * presence (a cash take without an online take, or vice versa) is
 * honoured per channel; in practice a closing record always carries
 * both, so this matches the phone's single-flag core exactly. */
export function dayAccountingFromParts(parts: {
  day: string;
  openingCash: number;
  openingOnline: number;
  cashBills: number;
  onlineBills: number;
  udhaarBills: number;
  khataWasoolCash: number;
  khataWasoolOnline: number;
  khataWasoolSameDayCash?: number;
  khataWasoolOlderCash?: number;
  khataWasoolSameDayOnline?: number;
  khataWasoolOlderOnline?: number;
  todayCashOut: number;
  savedCashOut: number;
  onlineOut: number;
  todayDepositOut?: number;
  closingCashTake: number | null;
  closingOnlineTake: number | null;
}): DayAccounting {
  const hasClosingRecord =
    parts.closingCashTake !== null || parts.closingOnlineTake !== null;
  const closingCashTake = parts.closingCashTake ?? 0;
  const closingOnlineTake = parts.closingOnlineTake ?? 0;
  // A caller that passes a Wasool total without the split (the
  // pre-v2.7.97 call shape) means "no period recorded": the legacy
  // default is OLDER, so any of the total the split does not account
  // for is older credit. Mirrors DayAccounting.fromParts.
  const wasoolSameDayCash = parts.khataWasoolSameDayCash ?? 0;
  const wasoolOlderCash =
    (parts.khataWasoolOlderCash ?? 0) +
    Math.max(
      0,
      parts.khataWasoolCash -
        wasoolSameDayCash -
        (parts.khataWasoolOlderCash ?? 0),
    );
  const wasoolSameDayOnline = parts.khataWasoolSameDayOnline ?? 0;
  const wasoolOlderOnline =
    (parts.khataWasoolOlderOnline ?? 0) +
    Math.max(
      0,
      parts.khataWasoolOnline -
        wasoolSameDayOnline -
        (parts.khataWasoolOlderOnline ?? 0),
    );
  // Same-day Wasool stays inside the unbilled inference; only the
  // older Wasool is subtracted — that is the whole rule.
  const extraCashSales =
    parts.closingCashTake === null
      ? 0
      : Math.max(
          0,
          closingCashTake + parts.todayCashOut - (parts.cashBills + wasoolOlderCash),
        );
  const extraOnlineSales =
    parts.closingOnlineTake === null
      ? 0
      : Math.max(0, closingOnlineTake - (parts.onlineBills + wasoolOlderOnline));
  const effectiveCashSales = parts.cashBills + extraCashSales;
  const effectiveOnlineSales = parts.onlineBills + extraOnlineSales;
  const effectiveCashIn =
    parts.closingCashTake === null
      ? parts.cashBills + parts.khataWasoolCash
      : effectiveCashSales + wasoolOlderCash;
  const effectiveOnlineIn =
    parts.closingOnlineTake === null
      ? parts.onlineBills + parts.khataWasoolOnline
      : effectiveOnlineSales + wasoolOlderOnline;
  const totalSale = effectiveCashSales + effectiveOnlineSales + parts.udhaarBills;
  const cashShortage =
    parts.closingCashTake === null
      ? 0
      : Math.max(
          0,
          parts.cashBills + wasoolOlderCash - (closingCashTake + parts.todayCashOut),
        );
  const onlineShortage =
    parts.closingOnlineTake === null
      ? 0
      : Math.max(0, parts.onlineBills + wasoolOlderOnline - closingOnlineTake);
  const expectedTillCash = parts.cashBills + wasoolOlderCash - parts.todayCashOut;
  // The online till check compares the typed take against the GROSS
  // recorded inflow (bills + older Wasool) with NO outflow
  // subtraction: the take is gross money received, before online
  // payouts. Subtracting onlineOut invented a meaningless gap (Dec
  // 4: typed 500 against −2,000). Mirrors the phone's
  // DayAccounting.fromParts; display-only — no total, balance, or
  // shortage reads this field.
  const expectedTillOnline = parts.onlineBills + wasoolOlderOnline;
  return {
    day: parts.day,
    openingCash: parts.openingCash,
    openingOnline: parts.openingOnline,
    cashBills: parts.cashBills,
    onlineBills: parts.onlineBills,
    udhaarBills: parts.udhaarBills,
    khataWasoolCash: parts.khataWasoolCash,
    khataWasoolOnline: parts.khataWasoolOnline,
    khataWasoolSameDayCash: wasoolSameDayCash,
    khataWasoolOlderCash: wasoolOlderCash,
    khataWasoolSameDayOnline: wasoolSameDayOnline,
    khataWasoolOlderOnline: wasoolOlderOnline,
    todayCashOut: parts.todayCashOut,
    savedCashOut: parts.savedCashOut,
    onlineOut: parts.onlineOut,
    todayDepositOut: parts.todayDepositOut ?? 0,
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
    // A today's-cash deposit is operating out (it left the drawer,
    // so the till check treats it as sales) AND a pool movement
    // (the summary's movementCashNet already subtracts it from the
    // balance). On a closed day the inferred sale offsets the out,
    // so the balance is right. With no counted cash take there is
    // no inference — the deposit would be subtracted twice — so add
    // it back here; the movement delta still carries the real −D.
    // (A saved-cash deposit never enters todayCashOut, so it needs
    // no add-back.)
    closingCashBalance:
      parts.openingCash + effectiveCashIn - parts.todayCashOut - parts.savedCashOut +
      (parts.closingCashTake === null ? (parts.todayDepositOut ?? 0) : 0),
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
  movements?: CashMovement[],
  refunds?: SaleRefundRow[],
): DailyCashSummary {
  // Day keys are YYYY-MM-DD, so string comparison is chronological.
  const monthStart = `${day.slice(0, 8)}01`;
  let hasHistory = false;

  // Phase 2 pool deltas, per day: movements (signed per pool) and
  // closed-day refund outflows (cash/online amounts handed back).
  // Movements/refunds dated in an earlier month never enter this
  // month's chain, and later days are ignored — the same
  // month-boundary rule as the event walks below. When the caller
  // passed `rows`, its movements/refunds stand in for the explicit
  // lists (the Daily Cash view's single source); explicit lists
  // win when both are given.
  const movementList = movements ?? rows?.movements ?? [];
  const refundList = refunds ?? rows?.refunds ?? [];
  const movementCashByDay = new Map<string, number>();
  const movementOnlineByDay = new Map<string, number>();
  const refundCashByDay = new Map<string, number>();
  const refundOnlineByDay = new Map<string, number>();
  const movementsToday: CashMovement[] = [];
  const refundsToday: SaleRefundRow[] = [];
  let movementCashNet = 0;
  let movementOnlineNet = 0;
  let refundCashOut = 0;
  let refundCashCount = 0;
  let refundOnlineOut = 0;
  let refundOnlineCount = 0;
  for (const m of movementList) {
    const d = dayKey(m.timestamp);
    if (d === null || d < monthStart) continue;
    const cashDelta = movementCashDelta(m);
    const onlineDelta = movementOnlineDelta(m);
    if (d === day) {
      movementsToday.push(m);
      movementCashNet += cashDelta;
      movementOnlineNet += onlineDelta;
    } else if (d < day) {
      hasHistory = true;
      movementCashByDay.set(d, (movementCashByDay.get(d) ?? 0) + cashDelta);
      movementOnlineByDay.set(d, (movementOnlineByDay.get(d) ?? 0) + onlineDelta);
    }
  }
  for (const r of refundList) {
    const d = dayKey(r.timestamp);
    if (d === null || r.amount <= 0 || d < monthStart) continue;
    const movesCash = refundMovesCash(r.paymentMethod);
    const movesOnline = refundMovesOnline(r.paymentMethod);
    if (d === day) {
      refundsToday.push(r);
      if (movesCash) {
        refundCashOut += r.amount;
        refundCashCount++;
      }
      if (movesOnline) {
        refundOnlineOut += r.amount;
        refundOnlineCount++;
      }
    } else if (d < day) {
      hasHistory = true;
      if (movesCash) refundCashByDay.set(d, (refundCashByDay.get(d) ?? 0) + r.amount);
      if (movesOnline) {
        refundOnlineByDay.set(d, (refundOnlineByDay.get(d) ?? 0) + r.amount);
      }
    }
  }
  const movementTimeOf = (ts: string) => {
    const t = Date.parse(ts);
    return Number.isNaN(t) ? 0 : t;
  };
  movementsToday.sort((a, b) => movementTimeOf(b.timestamp) - movementTimeOf(a.timestamp));
  refundsToday.sort((a, b) => movementTimeOf(b.timestamp) - movementTimeOf(a.timestamp));

  // Net cash per earlier day in this month, for the opening chain.
  // adjustmentNetByDay: net drawer corrections per earlier day. A
  // correction is a count adjustment recorded apart from the typed
  // take, so on a CLOSED day it rides on top of the take exactly
  // like a movement or refund. Unclosed days already carry
  // corrections inside netsByDay (signed amounts), so only the
  // closed-day branch reads this map.
  const netsByDay = new Map<string, number>();
  const savedOutByDay = new Map<string, number>();
  const adjustmentNetByDay = new Map<string, number>();

  let cashSales = 0;
  let cashSaleCount = 0;
  let khataReceived = 0;
  let khataReceivedCount = 0;
  // The Wasool split (v2.7.97): same-day Wasool is inside the
  // unbilled sale; older Wasool is subtracted from it. From the
  // event flag the builders set from `wasool_for` or the
  // read-time same-day-loan match.
  let khataReceivedSameDay = 0;
  let khataReceivedOlder = 0;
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
      if (e.kind === 'adjustment') {
        adjustmentNetByDay.set(
          e.day,
          (adjustmentNetByDay.get(e.day) ?? 0) + e.amount,
        );
      }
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
          if (e.isSameDayWasool) {
            khataReceivedSameDay += e.amount;
          } else {
            khataReceivedOlder += e.amount;
          }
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
  let onlineKhataReceivedSameDay = 0;
  let onlineKhataReceivedOlder = 0;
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
        if (e.isSameDayWasool) {
          onlineKhataReceivedSameDay += e.amount;
        } else {
          onlineKhataReceivedOlder += e.amount;
        }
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
  // history even when the day has no events. Pool movements and
  // closed-day refunds dated on an earlier day move the pools
  // whether or not that day is closed: a typed take anchors the
  // day's SALES, not money moved after the count, so the deltas are
  // added on top of the take (never folded into it, never lost).
  let opening = 0;
  const poolDays = new Set<string>([
    ...netsByDay.keys(),
    ...savedOutByDay.keys(),
    ...adjustmentNetByDay.keys(),
    ...movementCashByDay.keys(),
    ...refundCashByDay.keys(),
  ]);
  for (const key of takesByDay.keys()) {
    if (key >= monthStart && key < day) {
      poolDays.add(key);
      hasHistory = true;
    }
  }
  for (const d of poolDays) {
    const take = takesByDay.get(d);
    const moveDelta = movementCashByDay.get(d) ?? 0;
    const refundDelta = refundCashByDay.get(d) ?? 0;
    if (take !== undefined) {
      // Closed day: typed take, minus saved-cash outflows, PLUS net
      // drawer corrections (counted in this day's closing balance
      // and otherwise lost from every later opening), plus movement
      // and refund deltas on top.
      opening +=
        take.cashTake -
        (savedOutByDay.get(d) ?? 0) +
        (adjustmentNetByDay.get(d) ?? 0) +
        moveDelta -
        refundDelta;
    } else {
      opening += (netsByDay.get(d) ?? 0) + moveDelta - refundDelta;
    }
  }

  // Opening online is the same pool rule for the online bucket: a
  // closed day contributes its typed online take minus its online
  // outflows, an unclosed day its computed online in minus its
  // outflows. The walk runs only when the caller provided the online
  // event list; without it the online figures stay zero. Movement
  // and refund deltas enter the same way as on the cash side, so a
  // deposit made on an earlier day is already in today's opening
  // online.
  let openingOnline = 0;
  if (onlineEvents !== undefined) {
    const days = new Set<string>([
      ...onlineInByDay.keys(),
      ...onlineOutByDay.keys(),
      ...takesByDay.keys(),
      ...movementOnlineByDay.keys(),
      ...refundOnlineByDay.keys(),
    ]);
    for (const d of days) {
      if (d >= day || d < monthStart) continue;
      const take = takesByDay.get(d);
      const moveDelta = movementOnlineByDay.get(d) ?? 0;
      const refundDelta = refundOnlineByDay.get(d) ?? 0;
      if (take !== undefined) {
        openingOnline +=
          take.onlineTake - (onlineOutByDay.get(d) ?? 0) + moveDelta - refundDelta;
      } else {
        openingOnline +=
          (onlineInByDay.get(d) ?? 0) -
          (onlineOutByDay.get(d) ?? 0) +
          moveDelta -
          refundDelta;
      }
    }
  }

  // Today's-cash deposits are operating out (v2.7.97): they leave
  // the drawer like a vendor payment. `adjustmentsIn` is the day's
  // positive drawer corrections — the cap that keeps a
  // correction-paired deposit out of the sale.
  const todayDepositOut = operatingDepositOut(movementsToday, adjustmentsIn);
  const todayCashOut =
    todayVendorPayments + todayExpenses + todayKhataLoans + todayDepositOut;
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
    khataWasoolSameDayCash: khataReceivedSameDay,
    khataWasoolOlderCash: khataReceivedOlder,
    khataWasoolSameDayOnline: onlineKhataReceivedSameDay,
    khataWasoolOlderOnline: onlineKhataReceivedOlder,
    todayCashOut,
    savedCashOut: todaySavedCashOut,
    onlineOut: onlineKhataLoans + onlineVendorPayments + onlineExpenses,
    todayDepositOut,
    closingCashTake: takeToday?.cashTake ?? null,
    closingOnlineTake: takeToday?.onlineTake ?? null,
  });

  const totalIn = cashSales + khataReceived + adjustmentsIn;
  const totalOut =
    khataLoans + vendorPayments + expenses + adjustmentsOut + refundCashOut;
  const net = totalIn - totalOut;
  // Drawer corrections are count adjustments, not flows: they move
  // the carried-forward balance but never the till check or the
  // pool identity. Pool movements and closed-day refunds are the
  // same kind of post-model balance movement: they move the pools
  // without ever entering `dayAccountingFromParts`, so totalSale
  // and the extra-sales recovery cannot move.
  const closingCashBalance =
    accounting.closingCashBalance +
    adjustmentsIn -
    adjustmentsOut +
    movementCashNet -
    refundCashOut;
  const closingOnlineBalance =
    accounting.closingOnlineBalance + movementOnlineNet - refundOnlineOut;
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
    khataReceivedSameDay,
    khataReceivedOlder,
    onlineKhataReceivedSameDay,
    onlineKhataReceivedOlder,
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
    // Tomorrow's opening is the pool through today: the opening
    // carried into this day plus the day's own contribution. Without
    // the opening term this returned only the day's contribution and
    // dropped every earlier day's money, disagreeing with both the
    // closing balance and the pool chain above (which sums
    // contributions across days). Mirrors the phone's
    // DailyCashSummary.tomorrowOpeningCash getter.
    tomorrowOpeningCash:
      takeToday !== undefined
        ? opening +
            takeToday.cashTake -
            todaySavedCashOut +
            (adjustmentsIn - adjustmentsOut) +
            movementCashNet -
            refundCashOut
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
    todayDepositOut,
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
    closingOnlineBalance,
    onlineTotalIn,
    onlineTotalOut,
    onlineNet: onlineTotalIn - onlineTotalOut,
    onlineClosing: closingOnlineBalance,
    totalSale: accounting.totalSale,
    udhaarBills: accounting.udhaarBills,
    movementCashNet,
    movementOnlineNet,
    movementCount: movementsToday.length,
    movementsToday,
    refundCashOut,
    refundCashCount,
    refundOnlineOut,
    refundOnlineCount,
    refundsToday,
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
  movements?: CashMovement[],
  refunds?: SaleRefundRow[],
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

  // Phase 2: the cash-pool leg of movements and closed-day refunds
  // folds into the month's cash in/out (a deposit is cash out of
  // the month's drawer, a withdrawal is cash in). Online legs never
  // enter this cash-only summary.
  for (const mv of movements ?? []) {
    const d = dayKey(mv.timestamp);
    if (d === null || d < monthStart || d >= nextMonth) continue;
    hasActivity = true;
    const delta = movementCashDelta(mv);
    if (delta >= 0) cashIn += delta;
    else cashOut += -delta;
  }
  for (const r of refunds ?? []) {
    const d = dayKey(r.timestamp);
    if (d === null || r.amount <= 0 || d < monthStart || d >= nextMonth) {
      continue;
    }
    if (!refundMovesCash(r.paymentMethod)) continue;
    hasActivity = true;
    cashOut += r.amount;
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
