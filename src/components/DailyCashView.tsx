import React, { useState, useEffect, useMemo, useCallback } from 'react';
import { ChevronLeft, ChevronRight, Calendar, RefreshCw, Wallet, ArrowDownLeft, ArrowUpRight } from 'lucide-react';
import {
  buildCashFlowEvents,
  buildOnlineFlowEvents,
  summarizeDailyCash,
  summarizeMonthCash,
  previousMonthKey,
  monthLastDayKey,
  localDayKey,
  cashMovementDescription,
  cashMovementSourceSuffix,
  movementCashDelta,
  movementOnlineDelta,
  displayPaymentMethod,
  timeLabel,
  type CashFlowKind,
  type DailyCashRows,
} from '../utils/dailyCash';

const KIND_LABEL: Record<CashFlowKind, string> = {
  cashSale: 'Cash sale',
  khataReceived: 'Wasool',
  khataLoan: 'Udhaar',
  vendorPayment: 'Vendor payment',
  expense: 'Expense',
  adjustment: 'Correction',
  onlineSale: 'Online sale',
  onlineKhataReceived: 'Online Wasool',
  onlineKhataLoan: 'Online Udhaar',
  onlineVendorPayment: 'Online vendor payment',
  onlineExpense: 'Online expense',
};

const money = (n: number) => `Rs. ${n.toLocaleString('en-PK', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

function shiftDay(day: string, delta: number): string {
  const d = new Date(`${day}T12:00:00`);
  d.setDate(d.getDate() + delta);
  return localDayKey(d);
}

/** Desktop Daily Cash view: the same drawer computation as the phone's
 * Daily Cash page, over the laptop's local SQLite (its own sales plus
 * everything ingested from the phone). Corrections and pool
 * transfers are entered on the phone and mirrored here by sync —
 * this view is read-only. Closed-day refunds are written here by
 * returns (see returnSaleItems) and read back through the same rows. */
export const DailyCashView: React.FC = () => {
  const [rows, setRows] = useState<DailyCashRows | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [selectedDay, setSelectedDay] = useState(() => localDayKey(new Date()));

  // Windowed load (v2.7.5): the monthly-reset rule means a day's
  // opening counts events from its own month only, and the view also
  // shows the previous month's summary — so only [previous month ..
  // end of selected month] is fetched instead of all history. The
  // window follows the selected month as the user navigates.
  const rangeForDay = useCallback((day: string): { from: string; to: string } => {
    const monthKey = day.slice(0, 7);
    const [y, m] = monthKey.split('-').map(Number);
    const prev = m === 1 ? `${y - 1}-12-01` : `${y}-${String(m - 1).padStart(2, '0')}-01`;
    const next = m === 12 ? `${y + 1}-01-01` : `${y}-${String(m + 1).padStart(2, '0')}-01`;
    return { from: prev, to: next };
  }, []);

  const load = useCallback(async (day: string) => {
    try {
      setRows(await window.api.getDailyCashData(rangeForDay(day)));
      setLoadError(null);
    } catch (err) {
      console.error('Failed to load daily cash data:', err);
      setLoadError('Could not load the drawer data. Try Refresh.');
    }
  }, [rangeForDay]);

  useEffect(() => {
    load(selectedDay);
    // Mount only: month navigation has its own effect below.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  // Reload when the selected month changes (the window moves); day
  // moves inside a month reuse the loaded rows.
  const selectedMonth = selectedDay.slice(0, 7);
  useEffect(() => {
    load(selectedDay);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [selectedMonth]);

  // A khata entry or vendor payment added on this laptop (or synced in
  // while the app was in the background) must show the moment the
  // shopkeeper looks at the drawer again — reload on window focus too,
  // not only when the tab is first opened.
  useEffect(() => {
    const onFocus = () => load(selectedDay);
    window.addEventListener('focus', onFocus);
    document.addEventListener('visibilitychange', onFocus);
    return () => {
      window.removeEventListener('focus', onFocus);
      document.removeEventListener('visibilitychange', onFocus);
    };
  }, [load, selectedDay]);

  // The full event lists are built once per load and shared by both
  // summaries (v2.7.5: it was rebuilt from all history twice per
  // render, once per summary).
  const events = useMemo(() => (rows ? buildCashFlowEvents(rows) : null), [rows]);
  const onlineEvents = useMemo(() => (rows ? buildOnlineFlowEvents(rows) : null), [rows]);

  const summary = useMemo(() => {
    if (!rows || !events) return null;
    return summarizeDailyCash(selectedDay, events, rows.closings, onlineEvents ?? undefined, rows);
  }, [rows, events, onlineEvents, selectedDay]);

  // Today's online entries, merged into the entries list below.
  const todaysEntries = useMemo(() => {
    if (!summary || !onlineEvents) return summary?.todaysEvents ?? [];
    const onlineToday = onlineEvents.filter((e) => e.day === selectedDay);
    const timeOf = (ts: string) => {
      const t = Date.parse(ts);
      return Number.isNaN(t) ? 0 : t;
    };
    return [...summary.todaysEvents, ...onlineToday].sort(
      (a, b) => timeOf(b.timestamp) - timeOf(a.timestamp),
    );
  }, [summary, onlineEvents, selectedDay]);

  // Previous-month totals, shown only while viewing the current
  // month: the running balance restarts on the 1st, so last month
  // gets its own summary card. Tapping it jumps to that month's
  // last day, so the day arrows walk back through it.
  const prevMonthSummary = useMemo(() => {
    if (!rows || !events) return null;
    const todayKey = localDayKey(new Date());
    if (selectedDay.slice(0, 7) !== todayKey.slice(0, 7)) return null;
    const s = summarizeMonthCash(
      previousMonthKey(selectedDay),
      events,
      rows.closings,
      rows.movements,
      rows.refunds,
    );
    return s.hasActivity ? s : null;
  }, [rows, events, selectedDay]);

  const dayLabel = useMemo(() => {
    const d = new Date(`${selectedDay}T12:00:00`);
    return d.toLocaleDateString('en-PK', { weekday: 'long', year: 'numeric', month: 'short', day: 'numeric' });
  }, [selectedDay]);

  const flowRow = (label: string, amount: number, count?: number, countLabel?: string, out = false) => (
    <div className="flex items-center justify-between py-1.5">
      <span className="text-sm text-content-secondary min-w-0 truncate" title={label}>
        {label}
        {count !== undefined && (
          <span className="ml-2 text-xs text-content-tertiary">({count} {countLabel})</span>
        )}
      </span>
      <span className={`text-sm font-bold shrink-0 whitespace-nowrap tabular-nums ${out ? 'text-status-coral' : 'text-status-emerald'}`}>
        {money(amount)}
      </span>
    </div>
  );

  return (
    <div className="h-full overflow-y-auto p-4 space-y-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex items-center gap-2">
          <Wallet size={20} className="text-brand-200" />
          <h2 className="text-lg font-bold text-content-primary">Daily Cash</h2>
          <span className="text-xs text-content-tertiary">Drawer cash, computed from sales, khata, vendor payments and expenses</span>
        </div>
        <div className="flex items-center gap-2">
          <button
            onClick={() => setSelectedDay(shiftDay(selectedDay, -1))}
            className="p-2 rounded-lg text-content-secondary hover:bg-canvas-card/60 cursor-pointer"
            title="Previous day"
          >
            <ChevronLeft size={18} />
          </button>
          <label className="flex items-center gap-2 px-3 py-1.5 rounded-lg bg-canvas-card/60 cursor-pointer">
            <Calendar size={15} className="text-content-secondary" />
            <input
              type="date"
              value={selectedDay}
              onChange={(e) => e.target.value && setSelectedDay(e.target.value)}
              className="bg-transparent text-sm text-content-primary outline-none cursor-pointer"
            />
          </label>
          <button
            onClick={() => setSelectedDay(shiftDay(selectedDay, 1))}
            className="p-2 rounded-lg text-content-secondary hover:bg-canvas-card/60 cursor-pointer"
            title="Next day"
          >
            <ChevronRight size={18} />
          </button>
          <button
            onClick={() => load(selectedDay)}
            className="flex items-center gap-1.5 px-3 py-1.5 rounded-lg text-xs font-semibold text-content-secondary hover:bg-canvas-card/60 cursor-pointer"
            title="Reload from the local database"
          >
            <RefreshCw size={14} /> Refresh
          </button>
        </div>
      </div>

      <p className="text-sm font-semibold text-content-primary">{dayLabel}</p>

      {loadError && (
        <div className="enterprise-card p-4 text-sm text-status-coral">{loadError}</div>
      )}

      {!rows || !summary ? (
        <div className="enterprise-card p-6 text-sm text-content-secondary">Loading drawer data…</div>
      ) : (
        <>
          {prevMonthSummary && (
            <button
              onClick={() => setSelectedDay(monthLastDayKey(prevMonthSummary.month))}
              className="enterprise-card p-4 text-left w-full cursor-pointer"
              title="View that month's days"
            >
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">
                PREVIOUS MONTH · {new Date(`${prevMonthSummary.month}T12:00:00`).toLocaleDateString('en-PK', { month: 'long', year: 'numeric' }).toUpperCase()}
              </p>
              <div className="mt-2">
                {flowRow('Cash in', prevMonthSummary.cashIn)}
                {flowRow('Cash out', prevMonthSummary.cashOut, undefined, undefined, true)}
                {flowRow('Net', prevMonthSummary.net, undefined, undefined, prevMonthSummary.net < 0)}
              </div>
              <div className="border-t border-canvas-card mt-2 pt-2 flex items-center justify-between">
                <span className="text-sm font-bold text-content-primary">Final expected closing</span>
                <span className="text-sm font-black text-content-primary">{money(prevMonthSummary.expectedClosing)}</span>
              </div>
              {prevMonthSummary.countedClosing !== null && (
                <div className="mt-1 flex items-center justify-between">
                  <span className="text-sm text-content-secondary">Last counted closing: <b className="text-content-primary">{money(prevMonthSummary.countedClosing)}</b></span>
                  <span className={`text-sm font-bold ${Math.abs(prevMonthSummary.countedDifference ?? 0) < 0.5 ? 'text-status-emerald' : 'text-status-coral'}`}>
                    {Math.abs(prevMonthSummary.countedDifference ?? 0) < 0.5
                      ? 'Matches the computed cash'
                      : `Difference ${money(Math.abs(prevMonthSummary.countedDifference ?? 0))} ${prevMonthSummary.countedDifference! > 0 ? 'short' : 'over'}`}
                  </span>
                </div>
              )}
              <p className="mt-2 text-xs text-content-tertiary">Click to view its days.</p>
            </button>
          )}
          <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-3">
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">OPENING CASH</p>
              <p className="mt-1 text-xl font-black text-content-primary">{money(summary.openingCash)}</p>
              <p className="text-xs text-content-tertiary">{summary.hasHistory ? "Yesterday's closing cash" : 'Start of this month'}</p>
            </div>
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">CLOSING CASH</p>
              <p className="mt-1 text-xl font-black text-status-emerald">{money(summary.closingCash)}</p>
              {/* v2.7.97: the drawer/pile split — the drawer (today's
                  cash, the counted take) and the pile (saved/previous
                  cash) are always two separate numbers, never merged
                  into one unexplained total. */}
              <p className="text-xs text-content-tertiary">Drawer {money(summary.closingCashTake)} · Pile {money(summary.closingCash - summary.closingCashTake)} · carries into tomorrow's opening</p>
            </div>
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">ONLINE BALANCE</p>
              <p className={`mt-1 text-xl font-black ${summary.onlineClosing >= 0 ? 'text-status-emerald' : 'text-status-coral'}`}>{money(summary.onlineClosing)}</p>
              <p className="text-xs text-content-tertiary">Opening {money(summary.openingOnline)} · Net {money(summary.onlineNet)}</p>
            </div>
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">NET FOR THE DAY</p>
              <p className={`mt-1 text-xl font-black ${summary.net >= 0 ? 'text-status-emerald' : 'text-status-coral'}`}>
                {summary.net >= 0 ? '+' : '−'}{money(Math.abs(summary.net))}
              </p>
              <p className="text-xs text-content-tertiary">In {money(summary.totalIn)} · Out {money(summary.totalOut)}</p>
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">CASH IN</p>
              <div className="mt-2">
                {flowRow('Cash sales (POS bills)', summary.cashSales, summary.cashSaleCount, 'bills')}
                {summary.extraCashSales > 0 && flowRow('Unbilled cash sales (from Daily Closing)', summary.extraCashSales)}
                {flowRow('Khata received (Wasool)', summary.khataReceived, summary.khataReceivedCount, 'entries')}
                {summary.adjustmentInCount > 0 && flowRow('Drawer corrections', summary.adjustmentsIn, summary.adjustmentInCount, 'entries')}
              </div>
              <div className="border-t border-canvas-card mt-2 pt-2 flex items-center justify-between">
                <span className="text-sm font-bold text-content-primary">Total in (effective)</span>
                <span className="text-sm font-black text-status-emerald">{money(summary.effectiveCashIn + summary.adjustmentsIn)}</span>
              </div>
            </div>
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">CASH OUT</p>
              <div className="mt-2">
                {flowRow("Today's drawer · vendor payments", summary.todayVendorPayments, summary.todayVendorPaymentCount, 'payments', true)}
                {flowRow("Today's drawer · expenses (Kharcha)", summary.todayExpenses, summary.todayExpenseCount, 'entries', true)}
                {flowRow("Today's drawer · Udhaar given", summary.todayKhataLoans, summary.todayKhataLoanCount, 'entries', true)}
                {summary.savedVendorPaymentCount > 0 && flowRow('Saved cash · vendor payments', summary.savedVendorPayments, summary.savedVendorPaymentCount, 'payments', true)}
                {summary.savedExpenseCount > 0 && flowRow('Saved cash · expenses', summary.savedExpenses, summary.savedExpenseCount, 'entries', true)}
                {summary.savedKhataLoanCount > 0 && flowRow('Saved cash · Udhaar given', summary.savedKhataLoans, summary.savedKhataLoanCount, 'entries', true)}
                {summary.adjustmentOutCount > 0 && flowRow('Drawer corrections', summary.adjustmentsOut, summary.adjustmentOutCount, 'entries', true)}
                {summary.refundCashCount > 0 && flowRow('Refunds (closed-day bills)', summary.refundCashOut, summary.refundCashCount, 'refunds', true)}
              </div>
              <div className="border-t border-canvas-card mt-2 pt-2 flex items-center justify-between">
                <span className="text-sm font-bold text-content-primary">Total out</span>
                <span className="text-sm font-black text-status-coral">{money(summary.totalOut)}</span>
              </div>
              <p className="mt-2 text-xs text-content-tertiary">Saved-cash payouts deduct from the Cash Pool on their entry date and never affect the day's sale.</p>
            </div>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">ONLINE IN</p>
              <div className="mt-2">
                {flowRow('Online sales (POS bills)', summary.onlineSales, summary.onlineSaleCount, 'bills')}
                {summary.extraOnlineSales > 0 && flowRow('Unbilled online sales (from Daily Closing)', summary.extraOnlineSales)}
                {flowRow('Online Khata received (Wasool)', summary.onlineKhataReceived, summary.onlineKhataReceivedCount, 'entries')}
              </div>
              <div className="border-t border-canvas-card mt-2 pt-2 flex items-center justify-between">
                <span className="text-sm font-bold text-content-primary">Total in (effective)</span>
                <span className="text-sm font-black text-status-emerald">{money(summary.effectiveOnlineIn)}</span>
              </div>
            </div>
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">ONLINE OUT</p>
              <div className="mt-2">
                {flowRow('Online vendor payments', summary.onlineVendorPayments, summary.onlineVendorPaymentCount, 'payments', true)}
                {flowRow('Online Udhaar given', summary.onlineKhataLoans, summary.onlineKhataLoanCount, 'entries', true)}
                {summary.onlineExpenseCount > 0 && flowRow('Online expenses', summary.onlineExpenses, summary.onlineExpenseCount, 'entries', true)}
                {summary.refundOnlineCount > 0 && flowRow('Refunds (closed-day bills)', summary.refundOnlineOut, summary.refundOnlineCount, 'refunds', true)}
              </div>
              <div className="border-t border-canvas-card mt-2 pt-2 flex items-center justify-between">
                <span className="text-sm font-bold text-content-primary">Total out</span>
                <span className="text-sm font-black text-status-coral">{money(summary.onlineTotalOut)}</span>
              </div>
              <p className="mt-2 text-xs text-content-tertiary">Online outflows are deducted from the gross online money received today — never added on top of the closing.</p>
            </div>
          </div>

          {summary.countedClosing !== null && (
            <div className="enterprise-card p-4">
              <p className="text-xs font-semibold tracking-wide text-content-tertiary">TODAY'S TILL CHECK</p>
              <div className="mt-2 flex flex-wrap items-center justify-between gap-2">
                <span className="text-sm text-content-secondary">
                  Expected in till today (bills + older Wasool − today's payouts): <b className="text-content-primary">{money(summary.expectedTillCash)}</b>
                  {' · '}Counted closing: <b className="text-content-primary">{money(summary.countedClosing)}</b>
                </span>
                <span className={`text-sm font-bold ${Math.abs(summary.countedDifference ?? 0) < 0.5 ? 'text-status-emerald' : 'text-status-coral'}`}>
                  {Math.abs(summary.countedDifference ?? 0) < 0.5
                    ? 'Matches the day'
                    : `Difference ${money(Math.abs(summary.countedDifference ?? 0))} ${summary.countedDifference! < 0 ? 'short' : 'over'}`}
                </span>
              </div>
              {summary.hasClosingRecord && (
                <p className="mt-2 text-sm text-content-secondary">
                  Typed online closing: <b className="text-content-primary">{money(summary.closingOnlineTake)}</b>
                  {' · '}Expected online today: <b className="text-content-primary">{money(summary.expectedTillOnline)}</b>
                  {summary.onlineShortage > 0 && (
                    <span className="text-status-coral font-bold"> · Short {money(summary.onlineShortage)}</span>
                  )}
                </p>
              )}
              <p className="mt-2 text-xs text-content-tertiary">The till check is today-scoped only: it never compares the count against the opening balance.</p>
            </div>
          )}

          <div className="enterprise-card p-4">
            <p className="text-xs font-semibold tracking-wide text-content-tertiary">CARRIED-FORWARD BALANCE</p>
            <div className="mt-2">
              {flowRow('Opening cash → today net → closing cash balance', summary.closingCashBalance)}
              {flowRow('Opening online → today net → closing online balance', summary.closingOnlineBalance)}
            </div>
            <p className="mt-2 text-xs text-content-tertiary">Opening {money(summary.openingCash)} cash · {money(summary.openingOnline)} online. The closing balance carries into tomorrow's opening.</p>
          </div>

          {(summary.movementCount > 0 || summary.refundsToday.length > 0) && (
            <div className="enterprise-card p-4">
              {summary.movementCount > 0 && (
                <>
                  <p className="text-xs font-semibold tracking-wide text-content-tertiary">POOL TRANSFERS · THIS DAY</p>
                  <div className="mt-2 divide-y divide-canvas-card">
                    {summary.movementsToday.map((m) => {
                      const cashDelta = movementCashDelta(m);
                      const onlineDelta = movementOnlineDelta(m);
                      return (
                        <div key={m.id} className="flex items-center gap-3 py-2">
                          <div className="flex-1 min-w-0">
                            {/* v2.7.96: the recorded cash source, when the
                                movement has one. */}
                            <p className="text-sm font-semibold text-content-primary truncate">{cashMovementDescription(m)}{cashMovementSourceSuffix(m)}</p>
                            <p className="text-xs text-content-tertiary">{timeLabel(m.timestamp)}{m.note ? ` · ${m.note}` : ''}</p>
                          </div>
                          <div className="text-right shrink-0">
                            {cashDelta !== 0 && (
                              <p className={`text-sm font-bold ${cashDelta >= 0 ? 'text-status-emerald' : 'text-status-coral'}`}>
                                Cash {cashDelta >= 0 ? '+' : '−'}{money(Math.abs(cashDelta))}
                              </p>
                            )}
                            {onlineDelta !== 0 && (
                              <p className={`text-sm font-bold ${onlineDelta >= 0 ? 'text-status-emerald' : 'text-status-coral'}`}>
                                Online {onlineDelta >= 0 ? '+' : '−'}{money(Math.abs(onlineDelta))}
                              </p>
                            )}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                  <div className="border-t border-canvas-card mt-2 pt-2">
                    {flowRow('Cash pool net', summary.movementCashNet)}
                    {flowRow('Online pool net', summary.movementOnlineNet)}
                  </div>
                  <p className="mt-2 text-xs text-content-tertiary">Transfers and owner draws move money between the pools and never change the day's Total Sale. Entered on the phone, mirrored here by sync.</p>
                </>
              )}
              {summary.refundsToday.length > 0 && (
                <>
                  {summary.movementCount > 0 && <div className="mt-3" />}
                  <p className="text-xs font-semibold tracking-wide text-content-tertiary">CLOSED-DAY REFUNDS · POSTED TODAY</p>
                  <div className="mt-2 divide-y divide-canvas-card">
                    {summary.refundsToday.map((r, i) => (
                      <div key={i} className="flex items-center gap-3 py-2">
                        <div className="flex-1 min-w-0">
                          <p className="text-sm font-semibold text-content-primary truncate">Refund · Sale #{r.saleId}</p>
                          <p className="text-xs text-content-tertiary">{displayPaymentMethod(r.paymentMethod)}{r.note ? ` · ${r.note}` : ''}</p>
                        </div>
                        <span className="text-sm font-bold text-status-coral">−{money(r.amount)}</span>
                      </div>
                    ))}
                  </div>
                  <p className="mt-2 text-xs text-content-tertiary">Handed back today for bills sold on already-closed days — those days' counted closings are untouched.</p>
                </>
              )}
            </div>
          )}

          <div className="enterprise-card p-4">
            <p className="text-xs font-semibold tracking-wide text-content-tertiary">TODAY'S ENTRIES</p>
            {todaysEntries.length === 0 ? (
              <p className="mt-3 text-sm text-content-secondary text-center">No cash movement recorded for this day.</p>
            ) : (
              <div className="mt-2 divide-y divide-canvas-card">
                {todaysEntries.map((e, i) => {
                  const isIn = e.kind === 'adjustment'
                    ? e.amount >= 0
                    : e.kind === 'cashSale' || e.kind === 'khataReceived' ||
                      e.kind === 'onlineSale' || e.kind === 'onlineKhataReceived';
                  const shown = e.kind === 'adjustment' ? Math.abs(e.amount) : e.amount;
                  return (
                    <div key={i} className="flex items-center gap-3 py-2">
                      {isIn
                        ? <ArrowDownLeft size={16} className="text-status-emerald shrink-0" />
                        : <ArrowUpRight size={16} className="text-status-coral shrink-0" />}
                      <div className="flex-1 min-w-0">
                        <p className="text-sm font-semibold text-content-primary truncate">{e.label}</p>
                        <p className="text-xs text-content-tertiary">{KIND_LABEL[e.kind]}{e.detail ? ` · ${e.detail}` : ''}</p>
                      </div>
                      <span className={`text-sm font-bold ${isIn ? 'text-status-emerald' : 'text-status-coral'}`}>
                        {isIn ? '+' : '−'}{money(shown)}
                      </span>
                    </div>
                  );
                })}
              </div>
            )}
          </div>

          <p className="text-xs text-content-tertiary text-center">
            Picked up automatically: cash and online sales, khata Wasool and Udhaar, vendor payments and expenses, split by today's drawer, saved cash and online.
            Khata-credit sales never touch the drawer. Saved-cash payouts deduct from the Cash Pool and never affect the day's sale.
            Drawer corrections are entered on the phone and sync here. Pool transfers and owner draws move money between the pools without changing Total Sale; refunds of closed-day bills post onto today's ledger.
          </p>
        </>
      )}
    </div>
  );
};
