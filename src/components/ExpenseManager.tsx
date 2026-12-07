import React, { useState, useEffect, useMemo } from 'react';
import { Expense } from '../types';
import { ConfirmDialog } from './ui/ConfirmDialog';
import { isPreviousDayCashMethod, localDayKey } from '../utils/dailyCash';
import { CashSource, CashSourceSelector, cashMethodForSource, usePileGuard } from './CashSourceSelector';
import { DollarSign, Receipt, Calendar, User, PlusCircle, Trash2, Edit2, Search, Filter, Sparkles, AlertCircle, CheckCircle2 } from 'lucide-react';

interface ExpenseManagerProps {
  currentUser: { id: number; name: string; role: string } | null;
}

const CATEGORIES = [
  'Utilities & Bills',
  'Staff Tea & Food',
  'Store Maintenance',
  'Cash Withdrawals',
  'Inventory logistics',
  'Others'
];

// v2.7.96: the paid-via methods, mirroring the phone expenses dialog.
const EXPENSE_METHODS = [
  'Cash',
  'Bank Transfer',
  'JazzCash',
  'EasyPaisa',
  'Card',
  'Cheque',
];

export const ExpenseManager: React.FC<ExpenseManagerProps> = ({ currentUser }) => {
  const [expenses, setExpenses] = useState<Expense[]>([]);
  const [amount, setAmount] = useState('');
  const [description, setDescription] = useState('');
  const [category, setCategory] = useState(CATEGORIES[0]);
  // v2.7.96: the desktop never stored a payment method for expenses
  // — every expense read as Cash. The form now asks Paid via + the
  // cash source (today's / yesterday's cash), like the phone dialog.
  const [method, setMethod] = useState<string>('Cash');
  const [cashSource, setCashSource] = useState<CashSource>('today');
  // v2.7.96 pile guard (see usePileGuard): warns when a
  // yesterday's-cash expense exceeds the saved-cash pile.
  const { guard: guardPile, warningDialog: pileWarningDialog } = usePileGuard();
  
  const [editingExpense, setEditingExpense] = useState<Expense | null>(null);
  
  const [searchQuery, setSearchQuery] = useState('');
  const [filterCategory, setFilterCategory] = useState('All');
  
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState<string | null>(null);
  const [pendingDeleteExpense, setPendingDeleteExpense] = useState<{ id: number; amt: number } | null>(null);

  const loadExpenses = async () => {
    try {
      const data = await window.api.getAllExpenses();
      setExpenses(data);
    } catch (err) {
      console.error('Failed to load expenses:', err);
    }
  };

  useEffect(() => {
    loadExpenses();
  }, []);

  const handleStartEdit = (exp: Expense) => {
    setEditingExpense(exp);
    setAmount(exp.amount.toString());
    setDescription(exp.description);
    setCategory(exp.category);
    // v2.7.96: a saved-cash expense opens on the Cash method + the
    // Yesterday's source; legacy rows (no method) open on Cash. An
    // unknown stored method is kept verbatim (the select gains an
    // extra option for it) so editing never silently reclassifies it.
    const stored = (exp.payment_method || 'Cash').trim();
    if (isPreviousDayCashMethod(stored)) {
      setMethod('Cash');
      setCashSource('saved');
    } else {
      setMethod(stored);
      setCashSource('today');
    }
    setError(null);
    setSuccess(null);
  };

  const handleCancelEdit = () => {
    setEditingExpense(null);
    setAmount('');
    setDescription('');
    setCategory(CATEGORIES[0]);
    setMethod('Cash');
    setCashSource('today');
    setError(null);
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setError(null);
    setSuccess(null);

    const expenseAmount = parseFloat(amount);
    if (isNaN(expenseAmount) || expenseAmount <= 0) {
      setError('Please enter a valid expense amount greater than 0.');
      return;
    }

    if (!description.trim()) {
      setError('Please provide a brief description of the expense.');
      return;
    }

    const loggedBy = editingExpense ? editingExpense.logged_by : (currentUser?.name || 'System Cashier');
    // v2.7.96: a cash expense stores its source — today's cash, or
    // 'Cash (Previous Day)' for yesterday's.
    const effectiveMethod =
      method === 'Cash' ? cashMethodForSource(cashSource) : method;

    const doSave = async () => {
      try {
        if (editingExpense) {
          const successVal = await window.api.updateExpense(editingExpense.id, {
            amount: expenseAmount,
            description: description.trim(),
            category,
            loggedBy,
            paymentMethod: effectiveMethod,
          });

          if (successVal) {
            setSuccess(`Expense #${editingExpense.id} updated successfully!`);
            handleCancelEdit();
            await loadExpenses();
          }
        } else {
          const res = await window.api.addExpense({
            amount: expenseAmount,
            description: description.trim(),
            category,
            loggedBy,
            paymentMethod: effectiveMethod,
          });

          if (res) {
            setSuccess(`Rs. ${expenseAmount.toFixed(2)} logged successfully under "${category}"`);
            setAmount('');
            setDescription('');
            setCategory(CATEGORIES[0]);
            setMethod('Cash');
            setCashSource('today');
            await loadExpenses();
          }
        }
      } catch (err: unknown) {
        const msg = err instanceof Error ? err.message : 'Failed to record expense.';
        setError(msg);
      }
    };

    // v2.7.96 pile guard: a yesterday's-cash expense larger than the
    // saved-cash pile warns instead of silently driving the pile
    // negative. An edit adds the old amount back — it is already
    // counted in the loaded pile when it was saved.
    if (isPreviousDayCashMethod(effectiveMethod)) {
      const parsedDay = editingExpense
        ? new Date(editingExpense.timestamp.replace(' ', 'T'))
        : new Date();
      const dayKey = Number.isNaN(parsedDay.getTime())
        ? localDayKey(new Date())
        : localDayKey(parsedDay);
      const alreadyCounted =
        editingExpense && isPreviousDayCashMethod(editingExpense.payment_method)
          ? editingExpense.amount
          : 0;
      if (!(await guardPile(expenseAmount, dayKey, () => { void doSave(); }, alreadyCounted))) return;
    }
    await doSave();
  };

  const handleDelete = async () => {
    const target = pendingDeleteExpense;
    if (target == null) return;

    setError(null);
    setSuccess(null);

    try {
      const successVal = await window.api.deleteExpense(target.id);
      if (successVal) {
        setSuccess('Expense entry successfully deleted from register ledger.');
        await loadExpenses();
      }
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to delete expense.';
      setError(msg);
    } finally {
      setPendingDeleteExpense(null);
    }
  };

  // Filter Logic
  const filteredExpenses = useMemo(() => {
    const q = searchQuery.toLowerCase();
    return expenses.filter(exp => {
      const matchesSearch = 
        exp.description.toLowerCase().includes(q) ||
        exp.logged_by.toLowerCase().includes(q) ||
        exp.category.toLowerCase().includes(q);
        
      const matchesCategory = filterCategory === 'All' || exp.category === filterCategory;
      return matchesSearch && matchesCategory;
    });
  }, [expenses, searchQuery, filterCategory]);

  // Render cap (v2.7.5): same 50-row "Show more" pattern as the
  // customer list — the table renders every filtered row otherwise.
  const [visibleCount, setVisibleCount] = useState(50);
  useEffect(() => { setVisibleCount(50); }, [searchQuery, filterCategory]);
  const visibleExpenses = useMemo(() => filteredExpenses.slice(0, visibleCount), [filteredExpenses, visibleCount]);

  // Calculate Metrics
  const { todayExpensesSum, monthExpensesSum, totalExpensesSum } = useMemo(() => {
    const todayStr = new Date().toISOString().split('T')[0];
    const thisMonthStr = new Date().toISOString().substring(0, 7); // 'YYYY-MM'

    let todaySum = 0;
    let monthSum = 0;
    let totalSum = 0;

    for (const exp of expenses) {
      totalSum += exp.amount;
      if (exp.timestamp.startsWith(todayStr)) {
        todaySum += exp.amount;
      }
      if (exp.timestamp.substring(0, 7) === thisMonthStr) {
        monthSum += exp.amount;
      }
    }

    return {
      todayExpensesSum: todaySum,
      monthExpensesSum: monthSum,
      totalExpensesSum: totalSum
    };
  }, [expenses]);

  // Helper for Category neon pills styling
  const getCategoryColor = (cat: string) => {
    switch (cat) {
      case 'Utilities & Bills':
        return 'bg-status-amber/10 text-status-amber border-status-amber/30';
      case 'Staff Tea & Food':
        return 'bg-pink-500/10 text-pink-400 border-pink-500/30';
      case 'Store Maintenance':
        return 'bg-white/10 text-content-primary border-white/30';
      case 'Cash Withdrawals':
        return 'bg-status-coral/10 text-status-coral border-status-coral/30';
      case 'Inventory logistics':
        return 'bg-white/10 text-content-secondary border-white/30';
      default:
        return 'bg-gray-500/10 text-gray-400 border-gray-500/30';
    }
  };

  return (
    <div className="flex flex-col h-full font-outfit selection:bg-white/30 overflow-hidden">
      
      {/* Metrics widgets */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-3 mb-3 flex-shrink-0">
        <div className="glass-panel p-3.5 rounded-2xl flex items-center gap-3 relative overflow-hidden border-white/5">
          <div className="absolute top-0 right-0 w-24 h-24 bg-status-amber/10 blur-[30px] rounded-full -mr-6 -mt-6"></div>
          <div className="w-12 h-12 rounded-xl bg-status-amber/10 border border-status-amber/30 flex items-center justify-center text-status-amber animate-pulse">
            <DollarSign size={24} />
          </div>
          <div>
            <span className="text-xs text-gray-400 font-bold uppercase tracking-wider block">Today's Expenses</span>
            <span className="text-2xl font-black text-white">Rs. {todayExpensesSum.toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</span>
          </div>
        </div>

        <div className="glass-panel p-5 rounded-2xl flex items-center gap-4 relative overflow-hidden border-white/5">
          <div className="absolute top-0 right-0 w-24 h-24 bg-status-coral/10 blur-[30px] rounded-full -mr-6 -mt-6"></div>
          <div className="w-12 h-12 rounded-xl bg-status-coral/10 border border-status-coral/30 flex items-center justify-center text-status-coral">
            <Receipt size={24} />
          </div>
          <div>
            <span className="text-xs text-gray-400 font-bold uppercase tracking-wider block">This Month's Expenses</span>
            <span className="text-2xl font-black text-white">Rs. {monthExpensesSum.toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</span>
          </div>
        </div>

        <div className="glass-panel p-5 rounded-2xl flex items-center gap-4 relative overflow-hidden border-white/5">
          <div className="absolute top-0 right-0 w-24 h-24 bg-white/10 blur-[30px] rounded-full -mr-6 -mt-6"></div>
          <div className="w-12 h-12 rounded-xl bg-white/10 border border-white/30 flex items-center justify-center text-content-secondary">
            <PlusCircle size={24} />
          </div>
          <div>
            <span className="text-xs text-gray-400 font-bold uppercase tracking-wider block">Total Recorded Expenses</span>
            <span className="text-2xl font-black text-white">Rs. {totalExpensesSum.toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}</span>
          </div>
        </div>
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6 flex-1 min-h-0">
        
        {/* Log Expense Form Card */}
        <div className="lg:col-span-1 glass-panel rounded-3xl p-5 border-white/5 flex flex-col justify-between shadow-2xl relative overflow-y-auto">
          <div className="absolute top-0 right-0 w-32 h-32 bg-white/5 blur-[50px] -mr-10 -mt-10 rounded-full"></div>
          
          <div className="space-y-4">
            <div className="flex items-center gap-3 border-b border-white/5 pb-3">
              <div className="w-9 h-9 rounded-xl bg-gradient-to-br from-neutral-200 to-neutral-500 flex items-center justify-center shadow-[0_0_15px_rgba(255, 255, 255, 0.3)]">
                <Sparkles className="text-white" size={18} />
              </div>
              <div>
                <h2 className="text-base font-bold text-white tracking-wide">
                  {editingExpense ? `Edit Expense #${editingExpense.id}` : 'Record Mart Expense'}
                </h2>
                <p className="text-[9px] text-content-primary font-bold uppercase tracking-widest mt-0.5">
                  {editingExpense ? 'Modify existing ledger entry' : 'Logs outflow from register'}
                </p>
              </div>
            </div>

            {error && (
              <div className="p-2.5 bg-status-coral/10 border border-status-coral/20 text-status-coral rounded-xl text-xs backdrop-blur-md flex items-center gap-2 animate-in slide-in-from-top-2">
                <AlertCircle size={14} />
                <span>{error}</span>
              </div>
            )}

            {success && (
              <div className="p-2.5 bg-white/10 border border-status-emerald/20 text-content-primary rounded-xl text-xs backdrop-blur-md flex items-center gap-2 animate-in slide-in-from-top-2">
                <CheckCircle2 size={14} />
                <span>{success}</span>
              </div>
            )}

            <form onSubmit={handleSubmit} className="space-y-3">
              <div>
                <label className="text-[10px] font-bold text-gray-400 uppercase tracking-widest block mb-1.5">Amount (Rs.)</label>
                <div className="relative">
                  <div className="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none text-gray-500 font-bold text-xs">
                    Rs.
                  </div>
                  <input
                    type="number"
                    step="0.01"
                    placeholder="0.00"
                    value={amount}
                    onChange={e => setAmount(e.target.value)}
                    className="w-full glass-input block pl-10 p-2.5 font-mono text-sm font-bold"
                    required
                  />
                </div>
              </div>

              <div>
                <label className="text-[10px] font-bold text-gray-400 uppercase tracking-widest block mb-1.5">Expense Category</label>
                <select
                  value={category}
                  onChange={e => setCategory(e.target.value)}
                  className="w-full glass-input block p-2.5 text-xs font-semibold"
                >
                  {CATEGORIES.map(cat => (
                    <option key={cat} value={cat} className="bg-canvas-subtle text-white font-semibold">
                      {cat}
                    </option>
                  ))}
                </select>
              </div>

              <div>
                <label className="text-[10px] font-bold text-gray-400 uppercase tracking-widest block mb-1.5">Description / Reason</label>
                <textarea
                  placeholder="e.g. Tea & snacks for morning shifts, Floor cleaners, Petty cash taken..."
                  value={description}
                  onChange={e => setDescription(e.target.value)}
                  rows={2}
                  className="w-full glass-input block p-2.5 text-xs leading-relaxed"
                  required
                />
              </div>

              {/* v2.7.96: Paid via + cash source — a cash expense asks
                  whether it came out of today's cash or yesterday's
                  (saved) cash. Non-cash methods hide the selector. */}
              <div>
                <label className="text-[10px] font-bold text-gray-400 uppercase tracking-widest block mb-1.5">Paid via</label>
                <select
                  value={method}
                  onChange={e => setMethod(e.target.value)}
                  className="w-full glass-input block p-2.5 text-xs font-semibold"
                >
                  {EXPENSE_METHODS.map(m => (
                    <option key={m} value={m} className="bg-canvas-subtle text-white font-semibold">
                      {m}
                    </option>
                  ))}
                  {!EXPENSE_METHODS.includes(method) && (
                    <option value={method} className="bg-canvas-subtle text-white font-semibold">
                      {method}
                    </option>
                  )}
                </select>
                <p className="text-[11px] text-gray-400 mt-1.5">
                  {method === 'Cash'
                    ? (cashSource === 'saved'
                      ? "Paid from previous days' cash — deducts from the Cash Pool, not from today's drawer."
                      : "Paid from today's sale cash: today's Daily Cash is reduced at once.")
                    : 'Online / bank / wallet payments never touch the drawer.'}
                </p>
              </div>

              {method === 'Cash' && (
                <CashSourceSelector value={cashSource} onChange={setCashSource} />
              )}

              <div className="pt-1 flex gap-2">
                {editingExpense && (
                  <button
                    type="button"
                    onClick={handleCancelEdit}
                    className="flex-1 py-3 glass-button rounded-xl text-xs font-bold text-gray-400 hover:text-white transition"
                  >
                    Cancel
                  </button>
                )}
                <button
                  type="submit"
                  className={`flex-1 py-3 text-white text-xs font-black tracking-widest uppercase rounded-xl transition-all shadow-lg flex items-center justify-center gap-2 cursor-pointer active:scale-95 ${
                    editingExpense
                      ? 'bg-gradient-to-r from-cyan-500 to-blue-600 hover:from-cyan-400 hover:to-blue-500 shadow-[0_0_20px_rgba(6,182,212,0.3)]'
                      : 'bg-gradient-to-r from-neutral-200 to-emerald-600 hover:from-white hover:to-emerald-500 text-black shadow-[0_0_20px_rgba(16,185,129,0.3)]'
                  }`}
                >
                  <PlusCircle size={16} />
                  {editingExpense ? 'Update Expense' : 'Record Expense'}
                </button>
              </div>
            </form>
          </div>

          <div className="border-t border-white/5 pt-3 mt-4 text-center">
            <span className="text-[9px] text-gray-500 font-bold uppercase tracking-widest">
              Active Logger: <span className="text-gray-300">{currentUser?.name} ({currentUser?.role})</span>
            </span>
          </div>
        </div>

        {/* Ledger logs viewer list */}
        <div className="lg:col-span-2 glass-panel rounded-3xl overflow-hidden flex flex-col border-white/5 shadow-2xl relative">
          <header className="p-5 border-b border-white/5 bg-black/20 flex flex-col md:flex-row justify-between items-start md:items-center gap-4 backdrop-blur-md">
            <div>
              <h2 className="text-lg font-bold text-white tracking-wide">Expense Outflow Ledger</h2>
              <p className="text-[10px] text-content-primary font-bold uppercase tracking-widest mt-0.5">{filteredExpenses.length} Records Loaded</p>
            </div>

            <div className="flex items-center gap-3 w-full md:w-auto">
              <div className="relative group w-48 flex-1 md:flex-initial">
                <Search size={14} className="absolute left-3.5 top-1/2 -translate-y-1/2 text-gray-400 group-focus-within:text-content-primary transition-colors" />
                <input
                  type="text"
                  placeholder="Search ledger..."
                  value={searchQuery}
                  onChange={e => setSearchQuery(e.target.value)}
                  className="w-full glass-input pl-10 p-2.5 text-xs"
                />
              </div>

              <div className="flex items-center gap-1.5 bg-black/40 border border-white/5 rounded-xl p-1 shrink-0">
                <Filter size={12} className="text-gray-400 ml-1.5" />
                <select
                  value={filterCategory}
                  onChange={e => setFilterCategory(e.target.value)}
                  className="bg-transparent text-gray-300 font-bold text-[10px] border-none focus:outline-none pr-3 cursor-pointer py-1"
                >
                  <option value="All" className="bg-canvas-subtle text-white font-bold">All Categories</option>
                  {CATEGORIES.map(cat => (
                    <option key={cat} value={cat} className="bg-canvas-subtle text-white font-bold">
                      {cat}
                    </option>
                  ))}
                </select>
              </div>
            </div>
          </header>

          <div className="flex-1 overflow-auto scrollbar-thin scrollbar-thumb-white/10 scrollbar-track-transparent">
            <table className="w-full text-left border-collapse">
              <thead className="sticky top-0 bg-black/40 backdrop-blur-md z-10">
                <tr className="text-[10px] font-bold text-gray-400 uppercase tracking-widest border-b border-white/5">
                  <th className="p-4 pl-6">Category</th>
                  <th className="p-4">Description</th>
                  <th className="p-4 text-right">Amount</th>
                  <th className="p-4">Logged By</th>
                  <th className="p-4">Timestamp</th>
                  <th className="p-4 pr-6 text-center">Action</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-white/5">
                {visibleExpenses.map(exp => (
                  <tr key={exp.id} className="hover:bg-white/[0.02] transition-colors text-xs group">
                    <td className="p-4 pl-6 whitespace-nowrap">
                      <span className={`inline-block px-2.5 py-1 rounded-full text-[9px] font-black uppercase tracking-wider border ${getCategoryColor(exp.category)}`}>
                        {exp.category}
                      </span>
                    </td>
                    <td className="p-4 font-semibold text-gray-200 max-w-[200px] truncate leading-relaxed" title={exp.description}>
                      {exp.description}
                    </td>
                    <td className="p-4 text-right font-mono font-black text-status-coral">
                      Rs. {exp.amount.toFixed(2)}
                    </td>
                    <td className="p-4 font-medium text-gray-300 whitespace-nowrap">
                      <span className="flex items-center gap-1.5">
                        <User size={12} className="text-gray-500" />
                        {exp.logged_by}
                      </span>
                    </td>
                    <td className="p-4 text-gray-400 whitespace-nowrap font-medium">
                      <span className="flex items-center gap-1.5">
                        <Calendar size={12} className="text-gray-500" />
                        {new Date(exp.timestamp.replace(' ', 'T')).toLocaleString()}
                      </span>
                    </td>
                    <td className="p-4 pr-6 text-center">
                      <div className="flex items-center justify-center gap-1.5 mx-auto">
                        <button
                          onClick={() => handleStartEdit(exp)}
                          className="p-2 bg-cyan-500/10 hover:bg-cyan-500/25 text-cyan-300 rounded-lg border border-cyan-500/30 transition-all flex items-center justify-center cursor-pointer"
                          title="Edit / Update expense"
                        >
                          <Edit2 size={12} />
                        </button>
                        <button
                          onClick={() => {
                            if (currentUser?.role === 'Cashier') {
                              setError('Unauthorized: Only Managers and Admins can delete logged expenses.');
                              return;
                            }
                            setPendingDeleteExpense({ id: exp.id, amt: exp.amount });
                          }}
                          className="p-2 bg-status-coral/10 hover:bg-status-coral/20 text-status-coral rounded-lg border border-status-coral/20 hover:border-status-coral/40 opacity-40 hover:opacity-100 transition-all flex items-center justify-center cursor-pointer"
                          title={currentUser?.role === 'Cashier' ? 'Cashiers cannot delete entries' : 'Delete entry'}
                        >
                          <Trash2 size={12} />
                        </button>
                      </div>
                    </td>
                  </tr>
                ))}
                {filteredExpenses.length === 0 && (
                  <tr>
                    <td colSpan={6} className="p-16 text-center">
                      <div className="flex flex-col items-center justify-center text-gray-500">
                        <div className="w-12 h-12 rounded-2xl bg-white/[0.03] border border-white/5 flex items-center justify-center mb-3 text-gray-400">
                          <Receipt size={22} />
                        </div>
                        <p className="text-sm font-semibold text-gray-300">No expense records found</p>
                        <p className="text-xs text-gray-500 mt-1 max-w-sm">
                          {searchQuery || filterCategory !== 'All' 
                            ? 'Try clearing the search or category filters to view more entries.' 
                            : 'Log your first register expense using the form on the left.'}
                        </p>
                      </div>
                    </td>
                  </tr>
                )}
                {visibleExpenses.length < filteredExpenses.length && (
                  <tr>
                    <td colSpan={6} className="p-4 text-center">
                      <button
                        onClick={() => setVisibleCount((n) => n + 50)}
                        className="px-4 py-2 rounded-lg text-xs font-semibold text-content-secondary hover:bg-white/5 border border-white/10 cursor-pointer"
                      >
                        Show more ({visibleExpenses.length} of {filteredExpenses.length})
                      </button>
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </div>

      </div>

      <ConfirmDialog
        open={pendingDeleteExpense !== null}
        onClose={() => setPendingDeleteExpense(null)}
        onConfirm={handleDelete}
        title="Delete expense"
        message={
          pendingDeleteExpense
            ? `Are you sure you want to delete the expense entry of Rs. ${pendingDeleteExpense.amt.toFixed(2)}?`
            : ''
        }
        confirmLabel="Delete"
      />
      {/* v2.7.96 pile guard for yesterday's-cash expenses. */}
      {pileWarningDialog}
    </div>
  );
};
