import React, { useState, useEffect, useCallback } from 'react';
import { RefreshCw, ClipboardList, ShoppingBag } from 'lucide-react';
import type { DailyClosingRow, ItemToBringRow } from '../db';

const money = (n: number) => `Rs. ${n.toLocaleString('en-PK', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

/** View-only laptop screens for the phone-mirrored records: daily closings
 * and items to bring. Both lists arrive by ingest from the phone; there is
 * deliberately no edit, delete, or mark-brought control here — those stay
 * on the phone, so the laptop can never silently rewrite phone records.
 * Rows are truncate-safe: long names/notes ellipsize with a title tooltip
 * instead of pushing amounts off the card. */
export const DailyRecordsView: React.FC = () => {
  const [closings, setClosings] = useState<DailyClosingRow[] | null>(null);
  const [items, setItems] = useState<ItemToBringRow[] | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);

  const load = useCallback(async () => {
    try {
      const [c, i] = await Promise.all([window.api.getDailyClosings(), window.api.getItemsToBring()]);
      setClosings(c);
      setItems(i);
      setLoadError(null);
    } catch (err) {
      console.error('Failed to load daily records:', err);
      setLoadError('Could not load the records. Try Refresh.');
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  // Records synced in while the app was in the background must show the
  // moment the shopkeeper looks again — reload on window focus too.
  useEffect(() => {
    const onFocus = () => load();
    window.addEventListener('focus', onFocus);
    document.addEventListener('visibilitychange', onFocus);
    return () => {
      window.removeEventListener('focus', onFocus);
      document.removeEventListener('visibilitychange', onFocus);
    };
  }, [load]);

  const neededCount = items?.filter((i) => i.is_brought === 0).length ?? 0;

  return (
    <div className="h-full overflow-y-auto p-4 space-y-4">
      <div className="flex items-center justify-between gap-3">
        <div className="min-w-0">
          <h2 className="text-base font-extrabold text-white truncate">Daily Records</h2>
          <p className="text-xs text-content-secondary truncate">Mirrored from the phone — view only. Edits stay on the phone.</p>
        </div>
        <button
          onClick={load}
          className="shrink-0 flex items-center gap-1.5 px-3 py-1.5 rounded-lg bg-canvas-card border border-canvas-hover/60 text-xs font-semibold text-content-primary hover:text-white cursor-pointer"
        >
          <RefreshCw size={13} /> Refresh
        </button>
      </div>

      {loadError && (
        <div className="enterprise-card rounded-xl p-4 text-sm text-status-coral">{loadError}</div>
      )}

      {/* Daily closings */}
      <section className="enterprise-card rounded-xl overflow-hidden">
        <header className="p-4 border-b border-canvas-card flex items-center gap-2">
          <ClipboardList size={15} className="text-content-secondary shrink-0" />
          <h3 className="text-xs font-bold uppercase tracking-wider text-content-primary truncate">Daily Closings</h3>
          <span className="ml-auto shrink-0 text-xs text-content-secondary">{closings?.length ?? 0} recorded</span>
        </header>
        {closings === null ? (
          <p className="p-4 text-sm text-content-secondary">Loading…</p>
        ) : closings.length === 0 ? (
          <p className="p-4 text-sm text-content-secondary">No daily closings yet. Closings entered on the phone appear here after sync.</p>
        ) : (
          <ul className="divide-y divide-white/5">
            {closings.map((c) => (
              <li key={c.id} className="p-4 flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="text-sm font-bold text-white truncate" title={c.date}>{c.date || 'No date'}</p>
                  <p className="text-xs text-content-secondary truncate" title={`Cash ${money(c.cash_amount)} • Online ${money(c.online_amount)}${c.logged_by ? ` • by ${c.logged_by}` : ''}`}>
                    Cash {money(c.cash_amount)} • Online {money(c.online_amount)}
                    {c.logged_by ? ` • ${c.logged_by}` : ''}
                  </p>
                  {c.notes && (
                    <p className="text-xs text-content-tertiary truncate" title={c.notes}>{c.notes}</p>
                  )}
                </div>
                <span className="shrink-0 whitespace-nowrap tabular-nums text-sm font-bold text-content-primary">{money(c.total)}</span>
              </li>
            ))}
          </ul>
        )}
      </section>

      {/* Items to bring */}
      <section className="enterprise-card rounded-xl overflow-hidden">
        <header className="p-4 border-b border-canvas-card flex items-center gap-2">
          <ShoppingBag size={15} className="text-content-secondary shrink-0" />
          <h3 className="text-xs font-bold uppercase tracking-wider text-content-primary truncate">Items to Bring</h3>
          <span className="ml-auto shrink-0 text-xs text-content-secondary">{neededCount} still needed</span>
        </header>
        {items === null ? (
          <p className="p-4 text-sm text-content-secondary">Loading…</p>
        ) : items.length === 0 ? (
          <p className="p-4 text-sm text-content-secondary">Nothing on the list. Items added on the phone appear here after sync.</p>
        ) : (
          <ul className="divide-y divide-white/5">
            {items.map((item) => (
              <li key={item.id} className="p-4 flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <p className="text-sm font-bold text-white truncate" title={item.name}>{item.name}</p>
                  <p className="text-xs text-content-secondary truncate" title={item.note || item.quantity}>
                    {item.quantity ? `Qty: ${item.quantity}` : ''}
                    {item.quantity && item.note ? ' • ' : ''}
                    {item.note}
                  </p>
                </div>
                <span className={`shrink-0 whitespace-nowrap px-2 py-0.5 rounded text-[10px] font-bold uppercase tracking-wider border ${item.is_brought ? 'bg-status-emerald/10 text-status-emerald border-status-emerald/20' : 'bg-status-amber/10 text-status-amber border-status-amber/20'}`}>
                  {item.is_brought ? 'Brought' : 'Needed'}
                </span>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
};
