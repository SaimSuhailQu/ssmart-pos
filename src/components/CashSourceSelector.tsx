import React, { useCallback, useState } from 'react';
import {
  availableSavedCashPile,
  buildCashFlowEvents,
  buildOnlineFlowEvents,
  cashMethodForSource,
  summarizeDailyCash,
} from '../utils/dailyCash';
import { ConfirmDialog } from './ui/ConfirmDialog';

/** The cash source of a money-out entry (v2.7.96): whether the money
 * came out of today's sale cash or yesterday's (saved) cash. The user
 * orders it on every money-out entry, at the moment of entry.
 *
 * The stored payment method is the single source of truth — 'Cash'
 * for today's cash, 'Cash (Previous Day)' for yesterday's — so no new
 * stored field is needed for vendor payments, expenses or khata loans
 * (see [cashMethodForSource] in utils/dailyCash); pool transfers carry
 * it separately (see CashMovement.cashSource). */
export type CashSource = 'today' | 'saved';

/** The two-choice selector shown under a cash method on every
 * money-out dialog: "Today's cash" (default) or "Yesterday's (saved)
 * cash". Visible before saving; the choice is stored with the entry
 * via [cashMethodForSource]. */
export const CashSourceSelector: React.FC<{
  value: CashSource;
  onChange: (source: CashSource) => void;
}> = ({ value, onChange }) => (
  <div>
    <label className="text-xs font-bold text-gray-300 uppercase tracking-wider block mb-1.5">
      Cash source
    </label>
    <div className="flex gap-2">
      {(
        [
          ['today', "Today's cash"],
          ['saved', "Yesterday's (saved) cash"],
        ] as const
      ).map(([source, label]) => (
        <button
          key={source}
          type="button"
          onClick={() => onChange(source)}
          className={`flex-1 px-3 py-2.5 rounded-xl text-sm font-bold border transition-colors ${
            value === source
              ? 'bg-teal-500/20 border-teal-400/60 text-teal-300'
              : 'bg-canvas-card border-white/10 text-gray-400 hover:text-gray-200'
          }`}
        >
          {label}
        </button>
      ))}
    </div>
    {value === 'saved' && (
      <p className="text-[11px] text-gray-400 mt-1.5">
        Paid from previous days&apos; cash — deducts from the saved-cash pile, not from today&apos;s drawer.
      </p>
    )}
  </div>
);

/** Loads the available saved-cash pile for [dayKey] (YYYY-MM-DD):
 * the cash carried into the day, plus drawer corrections, plus the
 * day&apos;s pool transfers, minus the saved-cash outflows already
 * recorded. Returns null when it cannot be loaded (fail-open: no
 * guard) or when the day looks unloaded — all zeros with no history
 * is indistinguishable from a failed read, so the guard never warns
 * on it. The window covers the previous month so the opening chain
 * (which restarts on the 1st) is computed, exactly like DailyCashView. */
export async function loadAvailableSavedCashPile(
  dayKey: string,
): Promise<number | null> {
  try {
    const [y, m] = dayKey.split('-').map(Number);
    const prev =
      m === 1
        ? `${y - 1}-12-01`
        : `${y}-${String(m - 1).padStart(2, '0')}-01`;
    const next =
      m === 12
        ? `${y + 1}-01-01`
        : `${y}-${String(m + 1).padStart(2, '0')}-01`;
    const rows = await window.api.getDailyCashData({ from: prev, to: next });
    const events = buildCashFlowEvents(rows);
    const onlineEvents = buildOnlineFlowEvents(rows);
    const summary = summarizeDailyCash(
      dayKey,
      events,
      rows.closings,
      onlineEvents,
      rows,
    );
    if (
      !summary.hasHistory &&
      summary.openingCash === 0 &&
      summary.adjustmentsIn === 0 &&
      summary.adjustmentsOut === 0 &&
      summary.movementCashNet === 0 &&
      summary.savedCashOut === 0
    ) {
      return null;
    }
    return availableSavedCashPile(summary);
  } catch {
    return null;
  }
}

/** The pile guard (v2.7.96) as a hook: call [guard] with the amount
 * and the entry day before saving a yesterday&apos;s-cash payment —
 * it returns true when the save may proceed (pile covers it, or the
 * load failed), and false when the warning dialog is showing instead.
 * Render [warningDialog] once inside the component: confirming it runs
 * the [proceed] callback the guard was given, so the save continues
 * exactly where it left off. */
export function usePileGuard() {
  const [pileWarning, setPileWarning] = useState<{
    amount: number;
    pile: number;
    proceed: () => void;
  } | null>(null);

  const guard = useCallback(
    async (
      amount: number,
      dayKey: string,
      proceed: () => void,
      // v2.7.96: when EDITING a saved-cash payment, the old amount is
      // already counted in the loaded pile — add it back before
      // comparing with the new amount.
      alreadyCounted = 0,
    ): Promise<boolean> => {
      const pile = await loadAvailableSavedCashPile(dayKey);
      if (pile === null) return true;
      const effectivePile = pile + alreadyCounted;
      if (amount <= effectivePile) return true;
      setPileWarning({ amount, pile: effectivePile, proceed });
      return false;
    },
    [],
  );

  const warningDialog = (
    <ConfirmDialog
      open={pileWarning !== null}
      onClose={() => setPileWarning(null)}
      onConfirm={() => {
        const w = pileWarning;
        setPileWarning(null);
        w?.proceed();
      }}
      title="Saved cash is short"
      message={
        pileWarning == null
          ? ''
          : `Saved cash available is Rs. ${Math.round(pileWarning.pile).toLocaleString()}. This payment of Rs. ${Math.round(pileWarning.amount).toLocaleString()} is Rs. ${Math.round(pileWarning.amount - pileWarning.pile).toLocaleString()} more — the pile would go negative. Save it anyway?`
      }
      confirmLabel="Save anyway"
    />
  );

  return { guard, warningDialog };
}

export { cashMethodForSource };
