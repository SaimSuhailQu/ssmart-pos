import React, { useState, useEffect, useMemo } from 'react';
import { Customer, CustomerKhataEntry } from '../types';
import { ConfirmDialog } from './ui/ConfirmDialog';
import { toast } from '../state/toast';
import { displayPaymentMethod, isPreviousDayCashMethod, localDayKey } from '../utils/dailyCash';
import { CashSource, CashSourceSelector, cashMethodForSource, usePileGuard } from './CashSourceSelector';
import { Search, Edit2, Trash2, Award, UserPlus, Phone, Mail, BookOpen, Send, History, ArrowUpRight, ArrowDownLeft, UserCheck, Clock } from 'lucide-react';

/** The cash methods a loan entry can carry (v2.7.96): a loan stored
 * under any other method ('Credit / Loan', 'Khata (Udhaar)') has no
 * cash source to ask about and keeps no method UI on edit. */
const LOAN_METHODS = ['Cash', 'Bank Transfer', 'JazzCash / EasyPaisa', 'Card'];

export const CustomerManager: React.FC = () => {
  const [customers, setCustomers] = useState<Customer[]>([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [isModalOpen, setIsModalOpen] = useState(false);
  const [editingCustomer, setEditingCustomer] = useState<Customer | null>(null);

  // Khata / Loan Ledger Modal State
  const [selectedCustomerForKhata, setSelectedCustomerForKhata] = useState<Customer | null>(null);
  const [khataEntries, setKhataEntries] = useState<CustomerKhataEntry[]>([]);
  const [isPayLoanModalOpen, setIsPayLoanModalOpen] = useState(false);
  const [isAddLoanModalOpen, setIsAddLoanModalOpen] = useState(false);
  const [loanAmount, setLoanAmount] = useState('');
  const [loanNotes, setLoanNotes] = useState('');
  const [loanPayMethod, setLoanPayMethod] = useState('Cash');
  // v2.7.97: which credit this Wasool repays — 'older' (previous
  // days' credit, the usual case) or 'today' (credit given today).
  // Asked on every Wasool entry, cash AND online; the same-day
  // Wasool counts in today's sale, the older one never does.
  const [loanWasoolFor, setLoanWasoolFor] = useState<'today' | 'older'>('older');
  // v2.7.96: the Add Loan modal asks the method + cash source — a
  // cash loan comes out of today's cash or yesterday's (saved) cash.
  // Wasool (the Pay modal above) never asks: it stays in today's
  // cash-in. The default stays 'Credit / Loan' (goods on credit, no
  // cash moves) — the modal's own placeholder is a goods loan; Cash
  // is the explicit choice when money leaves the drawer.
  const [loanMethod, setLoanMethod] = useState<string>('Credit / Loan');
  const [loanCashSource, setLoanCashSource] = useState<CashSource>('today');

  // Khata Entry Edit (30-Minute Window)
  const [editingKhataEntry, setEditingKhataEntry] = useState<CustomerKhataEntry | null>(null);
  const [editKhataAmount, setEditKhataAmount] = useState('');
  const [editKhataNotes, setEditKhataNotes] = useState('');
  const [editKhataPaymentMethod, setEditKhataPaymentMethod] = useState('Cash');
  // v2.7.96: the cash source for a LOAN edit (PAYMENT edits never ask).
  const [editKhataCashSource, setEditKhataCashSource] = useState<CashSource>('today');
  const [editKhataError, setEditKhataError] = useState('');
  // v2.7.96 pile guard (see usePileGuard): warns when a
  // yesterday's-cash loan exceeds the saved-cash pile.
  const { guard: guardPile, warningDialog: pileWarningDialog } = usePileGuard();
  const [pendingDeleteCustomerId, setPendingDeleteCustomerId] = useState<number | null>(null);
  const [clearAllKhataConfirmOpen, setClearAllKhataConfirmOpen] = useState(false);
  const [pendingDeleteKhataEntry, setPendingDeleteKhataEntry] = useState<CustomerKhataEntry | null>(null);

  // Form Fields
  const [name, setName] = useState('');
  const [phone, setPhone] = useState('');
  const [email, setEmail] = useState('');
  const [points, setPoints] = useState(0);

  useEffect(() => {
    loadCustomers();
  }, []);

  const loadCustomers = async () => {
    try {
      const data = await window.api.getAllCustomers();
      setCustomers(data);
      if (selectedCustomerForKhata) {
        const updated = data.find(c => c.id === selectedCustomerForKhata.id);
        if (updated) {
          setSelectedCustomerForKhata(updated);
          loadCustomerKhata(updated.id);
        }
      }
    } catch (err) {
      console.error('Failed to load customers:', err);
    }
  };

  const loadCustomerKhata = async (customerId: number) => {
    try {
      const entries = await window.api.getCustomerKhata(customerId);
      setKhataEntries(entries);
    } catch (err) {
      console.error('Failed to load customer khata:', err);
    }
  };

  const handleOpenKhata = (customer: Customer) => {
    setSelectedCustomerForKhata(customer);
    loadCustomerKhata(customer.id);
  };

  const handleOpenAdd = () => {
    setEditingCustomer(null);
    setName('');
    setPhone('');
    setEmail('');
    setPoints(0);
    setIsModalOpen(true);
  };

  const handleOpenEdit = (customer: Customer) => {
    setEditingCustomer(customer);
    setName(customer.name);
    setPhone(customer.phone || '');
    setEmail(customer.email || '');
    setPoints(customer.points);
    setIsModalOpen(true);
  };

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    // v2.7.5: a customer with no name (or a duplicate name+phone)
    // used to save silently — and a phone of only zeroes is the
    // placeholder that once merged two customers' records.
    const cleanName = name.trim();
    if (!cleanName) {
      toast.error('Customer name is required.');
      return;
    }
    const cleanPhone = phone.trim();
    if (cleanPhone !== '' && /^0+$/.test(cleanPhone.replace(/[\s+-]/g, ''))) {
      toast.error('Phone number cannot be only zeroes — enter the real number or leave it blank.');
      return;
    }
    const duplicate = customers.find(
      (c) =>
        c.name.trim().toLowerCase() === cleanName.toLowerCase() &&
        (c.phone || '').trim() === cleanPhone &&
        c.id !== editingCustomer?.id,
    );
    if (duplicate) {
      toast.error('A customer with this name and phone already exists.');
      return;
    }
    try {
      if (editingCustomer) {
        await window.api.updateCustomer(editingCustomer.id, { name: cleanName, phone: cleanPhone, email, points });
      } else {
        await window.api.addCustomer({ name: cleanName, phone: cleanPhone, email, points, balance: 0 });
      }
      setIsModalOpen(false);
      loadCustomers();
    } catch (err) {
      toast.error('Failed to save customer.');
      console.error('Failed to save customer:', err);
    }
  };

  const handleDelete = async () => {
    if (pendingDeleteCustomerId == null) return;
    await window.api.deleteCustomer(pendingDeleteCustomerId);
    setPendingDeleteCustomerId(null);
    loadCustomers();
  };

  const handleClearAllKhata = async () => {
    setClearAllKhataConfirmOpen(false);
    try {
      await window.api.clearAllKhata();
      await loadCustomers();
      if (selectedCustomerForKhata) {
        loadCustomerKhata(selectedCustomerForKhata.id);
      }
    } catch (err) {
      console.error('Failed to clear khata:', err);
    }
  };

  const handlePayLoanSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedCustomerForKhata) return;
    const amt = parseFloat(loanAmount);
    if (isNaN(amt) || amt <= 0) return;

    try {
      await window.api.addCustomerLoanPayment({
        customerId: selectedCustomerForKhata.id,
        amount: amt,
        paymentMethod: loanPayMethod,
        notes: loanNotes.trim() || 'Udhaar Repayment',
        // v2.7.97: which credit this Wasool repays.
        wasoolFor: loanWasoolFor,
      });
      setIsPayLoanModalOpen(false);
      setLoanAmount('');
      setLoanNotes('');
      setLoanWasoolFor('older');
      await loadCustomers();
    } catch (err) {
      console.error('Failed to record loan payment:', err);
    }
  };

  const handleAddLoanSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!selectedCustomerForKhata) return;
    const amt = parseFloat(loanAmount);
    if (isNaN(amt) || amt <= 0) return;
    // v2.7.96: a cash loan stores its source — today's cash, or
    // 'Cash (Previous Day)' for yesterday's.
    const effectiveMethod =
      loanMethod === 'Cash' ? cashMethodForSource(loanCashSource) : loanMethod;

    const doSave = async () => {
      try {
        await window.api.addCustomerLoanEntry({
          customerId: selectedCustomerForKhata.id,
          amount: amt,
          notes: loanNotes.trim() || 'Manual Credit / Loan Taken',
          paymentMethod: effectiveMethod,
        });
        setIsAddLoanModalOpen(false);
        setLoanAmount('');
        setLoanNotes('');
        setLoanMethod('Credit / Loan');
        setLoanCashSource('today');
        await loadCustomers();
      } catch (err) {
        console.error('Failed to add loan entry:', err);
      }
    };

    // v2.7.96 pile guard: a yesterday's-cash loan larger than the
    // saved-cash pile warns instead of silently driving the pile
    // negative. Loans are stamped today.
    if (isPreviousDayCashMethod(effectiveMethod)) {
      if (!(await guardPile(amt, localDayKey(new Date()), () => { void doSave(); }))) return;
    }
    await doSave();
  };

  const handleOpenEditKhata = (entry: CustomerKhataEntry) => {
    const entryTime = new Date(entry.timestamp).getTime();
    const diffMins = (Date.now() - entryTime) / (1000 * 60);
    if (diffMins > 30) {
      toast.warning('This Khata entry was created more than 30 minutes ago and cannot be modified.');
      return;
    }
    setEditingKhataEntry(entry);
    setEditKhataAmount(entry.amount.toString());
    setEditKhataNotes(entry.notes || '');
    // v2.7.96: a saved-cash loan opens on the Cash method + the
    // Yesterday's source; a non-cash loan ('Credit / Loan') keeps its
    // stored method with no method UI and no method write.
    const stored = entry.payment_method || 'Cash';
    if (entry.type === 'LOAN' && isPreviousDayCashMethod(stored)) {
      setEditKhataPaymentMethod('Cash');
      setEditKhataCashSource('saved');
    } else {
      setEditKhataPaymentMethod(stored);
      setEditKhataCashSource('today');
    }
    setEditKhataError('');
  };

  const handleEditKhataSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingKhataEntry || !selectedCustomerForKhata) return;

    const amt = parseFloat(editKhataAmount);
    if (isNaN(amt) || amt <= 0) {
      setEditKhataError('Please enter a valid amount greater than 0.');
      return;
    }

    // v2.7.96: a LOAN edit can change its cash source; a non-cash
    // loan keeps no method write (today's behaviour). PAYMENT edits
    // keep their picked method, unchanged.
    const loanEditable =
      editingKhataEntry.type === 'LOAN' &&
      (isPreviousDayCashMethod(editingKhataEntry.payment_method) ||
        LOAN_METHODS.includes(editingKhataEntry.payment_method || ''));
    const effectiveMethod =
      editingKhataEntry.type === 'PAYMENT'
        ? editKhataPaymentMethod
        : loanEditable
          ? (editKhataPaymentMethod === 'Cash'
            ? cashMethodForSource(editKhataCashSource)
            : editKhataPaymentMethod)
          : undefined;

    const doSave = async () => {
      try {
        await window.api.updateCustomerKhataEntry({
          id: editingKhataEntry.id,
          amount: amt,
          notes: editKhataNotes.trim(),
          paymentMethod: effectiveMethod,
        });
        setEditingKhataEntry(null);
        await loadCustomers();
      } catch (err: unknown) {
        console.error('Failed to update khata entry:', err);
        const msg = err instanceof Error ? err.message : 'Failed to update entry';
        setEditKhataError(msg);
      }
    };

    // v2.7.96 pile guard: a yesterday's-cash loan larger than the
    // saved-cash pile warns instead of silently driving the pile
    // negative. An edit adds the old amount back — it is already
    // counted in the loaded pile when it was saved.
    if (effectiveMethod !== undefined && isPreviousDayCashMethod(effectiveMethod)) {
      const parsedDay = new Date(editingKhataEntry.timestamp.replace(' ', 'T'));
      const dayKey = Number.isNaN(parsedDay.getTime())
        ? localDayKey(new Date())
        : localDayKey(parsedDay);
      const alreadyCounted = isPreviousDayCashMethod(editingKhataEntry.payment_method)
        ? editingKhataEntry.amount
        : 0;
      if (!(await guardPile(amt, dayKey, () => { void doSave(); }, alreadyCounted))) return;
    }
    await doSave();
  };

  const handleDeleteKhataEntry = async () => {
    const entry = pendingDeleteKhataEntry;
    if (!entry) return;
    try {
      await window.api.deleteCustomerKhataEntry(entry.id);
      await loadCustomers();
    } catch (err: unknown) {
      console.error('Failed to delete khata entry:', err);
      const msg = err instanceof Error ? err.message : String(err);
      toast.error(`Failed to delete khata entry: ${msg}`);
    } finally {
      setPendingDeleteKhataEntry(null);
    }
  };

  // 1-Click WhatsApp Ledger / Statement sender for Customer Loan
  const sendCustomerWhatsAppStatement = (customer: Customer, entries: CustomerKhataEntry[]) => {
    let cleanPhone = (customer.phone || '').replace(/[^0-9]/g, '');
    if (cleanPhone.startsWith('0')) {
      cleanPhone = '92' + cleanPhone.slice(1);
    } else if (cleanPhone.length === 10) {
      cleanPhone = '92' + cleanPhone;
    }

    const todayStr = new Date().toLocaleDateString('en-PK', { dateStyle: 'medium' });
    const currentBalance = customer.balance || 0;

    let message = `🏪 *SS MART*\n`;
    message += `📋 *CUSTOMER UDHAAR / LOAN STATEMENT*\n`;
    message += `──────────────────────\n`;
    message += `👤 *Customer:* ${customer.name}\n`;
    message += `📱 *Phone:* ${customer.phone || 'N/A'}\n`;
    message += `📅 *Date:* ${todayStr}\n`;
    message += `──────────────────────\n`;
    message += `💰 *TOTAL OUTSTANDING DUE (UDHAAR): Rs. ${currentBalance.toLocaleString()}*\n\n`;

    if (entries.length > 0) {
      message += `📜 *Recent Transaction History:*\n`;
      const recent = entries.slice(0, 8);
      recent.forEach((item) => {
        const itemDate = new Date(item.timestamp).toLocaleDateString();
        if (item.type === 'LOAN') {
          message += `🔺 *[CREDIT / LOAN]* ${itemDate}: +Rs. ${item.amount.toLocaleString()} (${item.notes || 'Purchased on Credit'})\n`;
        } else {
          message += `🟢 *[REPAID / WASOOL]* ${itemDate}: -Rs. ${item.amount.toLocaleString()} (${item.payment_method || 'Cash'})\n`;
        }
      });
    }

    message += `\n──────────────────────\n`;
    message += `🙏 *Thank you for your valued business!*\n`;
    message += `For any inquiries, contact SS Mart.`;

    // Attempt silent direct Meta WhatsApp Cloud API send first
    window.api.sendWhatsAppMessage(cleanPhone, message).then((res) => {
      if (res.success) {
        toast.success(`✅ WhatsApp Statement sent silently & automatically to ${customer.name} (${customer.phone})!`);
      } else {
        // If Meta Cloud API credentials are not set up, seamlessly open wa.me as fallback
        const encoded = encodeURIComponent(message);
        const waUrl = cleanPhone 
          ? `https://wa.me/${cleanPhone}?text=${encoded}`
          : `https://wa.me/?text=${encoded}`;

        window.open(waUrl, '_blank');
      }
    }).catch(() => {
      const encoded = encodeURIComponent(message);
      const waUrl = cleanPhone 
        ? `https://wa.me/${cleanPhone}?text=${encoded}`
        : `https://wa.me/?text=${encoded}`;

      window.open(waUrl, '_blank');
    });
  };

  const totalOutstandingUdhaar = useMemo(() => {
    return customers.reduce((sum, c) => sum + (c.balance || 0), 0);
  }, [customers]);

  const filtered = useMemo(() => {
    const q = searchQuery.toLowerCase();
    return customers.filter(c => 
      c.name.toLowerCase().includes(q) || 
      (c.phone && c.phone.includes(searchQuery))
    );
  }, [customers, searchQuery]);

  // Render cap (v2.7.5): the list renders every filtered row; at
  // hundreds of customers that is hundreds of DOM rows on every
  // keystroke. Show 50, reveal more on demand.
  const [visibleCount, setVisibleCount] = useState(50);
  useEffect(() => { setVisibleCount(50); }, [searchQuery]);
  const visibleCustomers = useMemo(() => filtered.slice(0, visibleCount), [filtered, visibleCount]);

  return (
    <div className="glass-panel p-5 rounded-3xl border border-white/10 shadow-[0_0_50px_rgba(255, 255, 255, 0.05)] h-full flex flex-col relative overflow-hidden animate-in fade-in duration-300">
      
      {/* Glow Effects */}
      <div className="absolute top-0 right-0 w-80 h-80 bg-white/10 blur-[100px] -mr-40 -mt-40 rounded-full"></div>
      <div className="absolute bottom-0 left-0 w-80 h-80 bg-white/10 blur-[100px] -ml-40 -mb-40 rounded-full"></div>

      <div className="relative z-10 flex flex-col h-full overflow-hidden">
        {/* Header Controls */}
        <div className="flex flex-col md:flex-row justify-between items-start md:items-center gap-4 mb-6">
          <div>
            <h2 className="text-3xl font-extrabold text-white tracking-tight flex items-center gap-3">
              <BookOpen className="text-status-amber drop-shadow-[0_0_8px_rgba(245, 158, 11, 0.4)]" size={32} />
              Customer CRM & Khata (Udhaar) Register
            </h2>
            <p className="text-gray-400 mt-1">Manage customer loans, credit records, repayments, and automated WhatsApp statements.</p>
          </div>

          <div className="flex items-center gap-3">
            <div className="px-4 py-2 bg-status-amber/10 border border-status-amber/30 rounded-xl text-right">
              <span className="text-[10px] text-status-amber uppercase font-black tracking-wider block">Total Outstanding Udhaar</span>
              <span className="text-lg font-black text-status-amber font-mono">Rs. {totalOutstandingUdhaar.toLocaleString()}</span>
            </div>

            <button
              onClick={() => setClearAllKhataConfirmOpen(true)}
              className="px-4 py-3 bg-status-coral/10 hover:bg-status-coral/20 border border-status-coral/30 text-status-coral font-bold rounded-xl transition flex items-center gap-2 cursor-pointer active:scale-95 text-sm"
              title="Reset all customer Khata loan/payment transactions and zero balances"
            >
              <Trash2 size={16} /> Reset Khata
            </button>

            <button
              onClick={handleOpenAdd}
              className="px-5 py-3 bg-gradient-to-r from-neutral-200 to-neutral-400 hover:from-neutral-100 hover:to-neutral-300 text-black font-bold rounded-xl transition flex items-center gap-2 shadow-[0_0_20px_rgba(255, 255, 255, 0.3)] cursor-pointer active:scale-95"
            >
              <UserPlus size={18} /> Add Customer
            </button>
          </div>
        </div>

        {/* Search Bar */}
        <div className="relative mb-6">
          <input
            type="text"
            placeholder="Search customers by name or phone..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
            className="w-full pl-12 pr-4 py-3.5 glass-input rounded-xl text-sm"
          />
          <Search className="absolute left-4 top-1/2 -translate-y-1/2 text-content-primary" size={20} />
        </div>

        {/* Customer List */}
        <div className="flex-1 overflow-y-auto pr-2 scrollbar-thin scrollbar-thumb-white/10 scrollbar-track-transparent">
          <table className="w-full text-left border-collapse">
            <thead>
              <tr className="border-b border-white/5 text-content-primary font-bold text-xs tracking-wider uppercase">
                <th className="py-4 px-4">Customer</th>
                <th className="py-4 px-4">Contact</th>
                <th className="py-4 px-4 text-center">Khata / Loan Balance (Udhaar)</th>
                <th className="py-4 px-4 text-center">Loyalty Points</th>
                <th className="py-4 px-4 text-right">Actions</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-white/5">
              {visibleCustomers.map(c => (
                <tr key={c.id} className="hover:bg-white/5 transition-colors group">
                  <td className="py-4 px-4">
                    <div className="font-extrabold text-white text-base truncate max-w-[260px]" title={c.name}>{c.name}</div>
                    <div className="text-xs text-content-secondary">Customer ID: #{c.id}</div>
                  </td>
                  <td className="py-4 px-4">
                    <div className="flex flex-col gap-1">
                      {c.phone ? (
                        <span className="text-gray-300 text-sm flex items-center gap-1.5 font-mono">
                          <Phone size={12} className="text-content-secondary" /> {c.phone}
                        </span>
                      ) : (
                        <span className="text-gray-500 text-xs italic">No phone registered</span>
                      )}
                      {c.email && <span className="text-gray-400 text-xs flex items-center gap-1.5 max-w-[220px] truncate" title={c.email}><Mail size={12} className="text-content-secondary shrink-0" /> {c.email}</span>}
                    </div>
                  </td>
                  <td className="py-4 px-4 text-center">
                    {(c.balance || 0) > 0 ? (
                      <div className="inline-flex flex-col items-center gap-1">
                        <span className="px-3 py-1 bg-status-amber/20 border border-status-amber/40 text-status-amber rounded-full font-black text-sm font-mono">
                          Rs. {(c.balance || 0).toLocaleString()} Due
                        </span>
                        <span className="text-[10px] text-status-amber/80 font-bold uppercase tracking-widest">Udhaar Pending</span>
                      </div>
                    ) : (
                      <span className="px-3 py-1 bg-status-emerald/10 border border-status-emerald/30 text-status-emerald rounded-full font-bold text-xs">
                        ✓ Clear (Rs. 0)
                      </span>
                    )}
                  </td>
                  <td className="py-4 px-4 text-center">
                    <div className="inline-flex items-center gap-1.5 px-3 py-1 bg-white/10 border border-white/30 text-content-primary rounded-full font-bold text-xs">
                      <Award size={14} /> {c.points} pts
                    </div>
                  </td>
                  <td className="py-4 px-4 text-right">
                    <div className="flex justify-end items-center gap-2">
                      <button
                        onClick={() => handleOpenKhata(c)}
                        className="px-3 py-1.5 bg-status-amber/20 hover:bg-status-amber/35 border border-status-amber/40 text-status-amber rounded-xl font-bold text-xs flex items-center gap-1.5 transition active:scale-95 cursor-pointer shadow-sm"
                        title="View Full Khata Ledger & Send WhatsApp Statement"
                      >
                        <BookOpen size={14} />
                        <span>Khata / Ledger</span>
                      </button>
                      <button
                        onClick={() => handleOpenEdit(c)}
                        className="p-2 text-content-primary bg-white/10 border border-white/20 rounded-lg hover:bg-white/20 transition cursor-pointer"
                        title="Edit profile"
                      >
                        <Edit2 size={15} />
                      </button>
                      <button
                        onClick={() => setPendingDeleteCustomerId(c.id)}
                        className="p-2 text-status-coral bg-status-coral/10 border border-status-coral/20 rounded-lg hover:bg-status-coral/20 transition cursor-pointer"
                        title="Delete profile"
                      >
                        <Trash2 size={15} />
                      </button>
                    </div>
                  </td>
                </tr>
              ))}
              {filtered.length === 0 && (
                <tr>
                  <td colSpan={5} className="py-16 text-center">
                    <div className="flex flex-col items-center justify-center text-gray-500">
                      <div className="w-12 h-12 rounded-2xl bg-white/[0.03] border border-white/5 flex items-center justify-center mb-3 text-gray-400">
                        <UserCheck size={22} />
                      </div>
                      <p className="text-sm font-semibold text-gray-300">No customers found</p>
                      <p className="text-xs text-gray-500 mt-1 max-w-sm">
                        {searchQuery ? `No customer records matched "${searchQuery}".` : 'Add your first customer using the "+ New Customer" button above.'}
                      </p>
                    </div>
                  </td>
                </tr>
              )}
              {visibleCustomers.length < filtered.length && (
                <tr>
                  <td colSpan={5} className="py-4 text-center">
                    <button
                      onClick={() => setVisibleCount((n) => n + 50)}
                      className="px-4 py-2 rounded-lg text-xs font-semibold text-content-secondary hover:bg-white/5 border border-white/10 cursor-pointer"
                    >
                      Show more ({visibleCustomers.length} of {filtered.length})
                    </button>
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </div>

      {/* Customer Full Khata / Loan Ledger Modal */}
      {selectedCustomerForKhata && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/80 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-2xl max-h-[90vh] p-6 md:p-8 rounded-3xl border border-white/10 animate-in zoom-in-95 duration-300 relative shadow-2xl flex flex-col overflow-hidden">
            
            {/* Modal Header */}
            <div className="flex justify-between items-start mb-4 flex-shrink-0 pb-4 border-b border-white/5">
              <div>
                <span className="text-[10px] text-status-amber font-bold uppercase tracking-widest block">Customer Khata Ledger</span>
                <h3 className="text-2xl font-extrabold text-white mt-0.5">{selectedCustomerForKhata.name}</h3>
                <span className="text-xs text-gray-400 font-mono">Phone: {selectedCustomerForKhata.phone || 'N/A'}</span>
              </div>
              <div className="flex items-center gap-2">
                <button
                  onClick={() => sendCustomerWhatsAppStatement(selectedCustomerForKhata, khataEntries)}
                  className="px-3.5 py-2 bg-status-emerald hover:brightness-110 text-white rounded-xl font-bold text-xs flex items-center gap-1.5 shadow-[0_0_15px_rgba(16,185,129,0.4)] transition cursor-pointer active:scale-95"
                  title="Automate send ledger statement to Customer on WhatsApp"
                >
                  <Send size={14} />
                  <span>WhatsApp Statement</span>
                </button>
                <button
                  onClick={() => setSelectedCustomerForKhata(null)}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer"
                >
                  ✕
                </button>
              </div>
            </div>

            {/* Khata Balance Summary Card */}
            <div className="grid grid-cols-3 gap-3 p-4 bg-black/40 rounded-2xl border border-status-amber/20 mb-4 flex-shrink-0">
              <div>
                <span className="text-[10px] text-gray-400 uppercase font-bold tracking-wider block">Current Loan (Udhaar)</span>
                <span className="text-xl font-black text-status-amber font-mono">
                  Rs. {(selectedCustomerForKhata.balance || 0).toLocaleString()}
                </span>
              </div>
              <div>
                <span className="text-[10px] text-gray-400 uppercase font-bold tracking-wider block">Total Transactions</span>
                <span className="text-xl font-black text-white font-mono">{khataEntries.length}</span>
              </div>
              <div className="flex items-center justify-end gap-2">
                <button
                  onClick={() => { setLoanAmount(''); setLoanNotes(''); setIsPayLoanModalOpen(true); }}
                  className="px-3 py-2 bg-status-emerald/20 hover:bg-status-emerald/35 border border-status-emerald/40 text-status-emerald font-bold text-xs rounded-xl flex items-center gap-1 transition cursor-pointer active:scale-95"
                >
                  <ArrowDownLeft size={14} /> Pay / Wasool
                </button>
                <button
                  onClick={() => { setLoanAmount(''); setLoanNotes(''); setLoanMethod('Credit / Loan'); setLoanCashSource('today'); setIsAddLoanModalOpen(true); }}
                  className="px-3 py-2 bg-status-amber/20 hover:bg-status-amber/35 border border-status-amber/40 text-status-amber font-bold text-xs rounded-xl flex items-center gap-1 transition cursor-pointer active:scale-95"
                >
                  <ArrowUpRight size={14} /> Add Loan
                </button>
              </div>
            </div>

            {/* Khata Entries List */}
            <div className="flex-1 overflow-y-auto space-y-2 pr-1 scrollbar-thin">
              <h4 className="text-xs font-bold text-gray-400 uppercase tracking-wider mb-2 flex items-center gap-2">
                <History size={14} className="text-cyan-400" />
                Ledger Transaction History
              </h4>

              {khataEntries.length === 0 ? (
                <div className="p-8 bg-white/5 rounded-2xl text-center text-xs text-gray-500">
                  No Khata transactions logged yet for this customer.
                </div>
              ) : (
                khataEntries.map((entry) => {
                  const entryTime = new Date(entry.timestamp).getTime();
                  const diffMinutes = (Date.now() - entryTime) / (1000 * 60);
                  const isEditable = diffMinutes <= 30;
                  const minsRemaining = Math.max(0, Math.ceil(30 - diffMinutes));

                  return (
                    <div 
                      key={entry.id}
                      className={`p-3.5 rounded-xl border flex justify-between items-center text-xs transition ${
                        entry.type === 'LOAN'
                          ? 'bg-status-amber/10 border-status-amber/20'
                          : 'bg-status-emerald/10 border-status-emerald/20'
                      }`}
                    >
                      <div>
                        <div className="flex items-center gap-2">
                          <span className={`font-black uppercase tracking-wider text-[11px] px-2 py-0.5 rounded-md ${
                            entry.type === 'LOAN'
                              ? 'bg-status-amber/20 text-status-amber border border-status-amber/30'
                              : 'bg-status-emerald/20 text-status-emerald border border-status-emerald/30'
                          }`}>
                            {entry.type === 'LOAN' ? '🔺 Borrowed / Sale on Credit' : '🟢 Repayment / Wasool'}
                          </span>
                          <span className="text-gray-400 text-[10px]">
                            {new Date(entry.timestamp).toLocaleString()}
                          </span>
                          {isEditable && (
                            <span className="inline-flex items-center gap-1 text-[10px] font-bold text-cyan-300 bg-cyan-950/60 border border-cyan-500/30 px-1.5 py-0.5 rounded">
                              <Clock size={10} /> Editable ({minsRemaining}m left)
                            </span>
                          )}
                        </div>
                        <div className="text-gray-300 mt-1 font-medium">
                          {entry.notes || (entry.type === 'LOAN' ? 'Goods taken on credit' : 'Loan repayment')}
                          {entry.payment_method && <span className="text-gray-500 text-[11px]"> • Via {displayPaymentMethod(entry.payment_method)}</span>}
                          {/* v2.7.97: the Wasool period — which credit
                              this Wasool repays. Only when recorded;
                              legacy entries carry no field. */}
                          {entry.type === 'PAYMENT' && (entry.wasool_for === 'today' || entry.wasool_for === 'older') && (
                            <span className="text-gray-500 text-[11px]"> • {entry.wasool_for === 'today' ? 'Today’s credit' : 'Older credit'}</span>
                          )}
                        </div>
                      </div>
                      <div className="flex items-center gap-3">
                        <div className="text-right">
                          <span className={`text-base font-black font-mono ${
                            entry.type === 'LOAN' ? 'text-status-amber' : 'text-status-emerald'
                          }`}>
                            {entry.type === 'LOAN' ? '+' : '-'}Rs. {entry.amount.toLocaleString()}
                          </span>
                        </div>
                        <div className="flex items-center gap-1.5">
                          {isEditable && (
                            <button
                              onClick={() => handleOpenEditKhata(entry)}
                              className="p-1.5 rounded-lg bg-white/10 hover:bg-white/20 text-gray-300 hover:text-white transition flex items-center gap-1 text-[11px] font-semibold cursor-pointer"
                              title="Edit entry (within 30m of creation)"
                            >
                              <Edit2 size={13} />
                              <span>Edit</span>
                            </button>
                          )}
                          <button
                            onClick={() => setPendingDeleteKhataEntry(entry)}
                            className="p-1.5 rounded-lg bg-status-coral/15 hover:bg-status-coral/30 text-status-coral hover:text-status-coral transition flex items-center gap-1 text-[11px] font-semibold cursor-pointer"
                            title="Delete this entry and recalculate balance"
                          >
                            <Trash2 size={13} />
                            <span>Delete</span>
                          </button>
                        </div>
                      </div>
                    </div>
                  );
                })
              )}
            </div>

            {/* Modal Footer */}
            <div className="pt-4 border-t border-white/5 flex justify-between items-center flex-shrink-0 mt-4">
              <button
                onClick={() => sendCustomerWhatsAppStatement(selectedCustomerForKhata, khataEntries)}
                className="px-4 py-2 bg-status-emerald/20 hover:bg-status-emerald/35 border border-status-emerald/40 text-status-emerald font-bold text-xs rounded-xl flex items-center gap-1.5 transition cursor-pointer"
              >
                <Send size={13} /> Send Ledger to WhatsApp
              </button>
              <button
                onClick={() => setSelectedCustomerForKhata(null)}
                className="px-6 py-2 glass-button rounded-xl font-bold text-xs text-white cursor-pointer"
              >
                Close Ledger
              </button>
            </div>

          </div>
        </div>
      )}

      {/* Pay Loan / Repayment Wasool Modal */}
      {isPayLoanModalOpen && selectedCustomerForKhata && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/80 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-md p-6 rounded-3xl border border-status-emerald/30 shadow-2xl relative">
            <h3 className="text-xl font-black text-status-emerald mb-1 flex items-center gap-2">
              <ArrowDownLeft size={20} />
              Receive Loan Repayment (Wasool)
            </h3>
            <p className="text-xs text-gray-400 mb-4">
              Customer: <strong className="text-white">{selectedCustomerForKhata.name}</strong> • Current Due: <strong className="text-status-amber font-mono">Rs. {(selectedCustomerForKhata.balance || 0).toLocaleString()}</strong>
            </p>

            <form onSubmit={handlePayLoanSubmit} className="space-y-4">
              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Repayment Amount (Rs.)</label>
                <input 
                  type="number"
                  step="0.01"
                  required
                  placeholder="0.00"
                  value={loanAmount}
                  onChange={e => setLoanAmount(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-lg font-mono font-bold text-status-emerald"
                />
              </div>

              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Payment Method</label>
                <select
                  value={loanPayMethod}
                  onChange={e => setLoanPayMethod(e.target.value)}
                  className="w-full px-4 py-2.5 glass-input rounded-xl text-xs font-bold"
                >
                  <option value="Cash" className="bg-canvas-subtle text-white">Cash</option>
                  <option value="Bank Transfer" className="bg-canvas-subtle text-white">Bank Transfer / Online</option>
                  <option value="JazzCash / EasyPaisa" className="bg-canvas-subtle text-white">JazzCash / EasyPaisa</option>
                  <option value="Card" className="bg-canvas-subtle text-white">Card</option>
                </select>
              </div>

              {/* v2.7.97: every Wasool asks which credit it repays —
                  today's or older — cash AND online. Same-day Wasool
                  counts in today's sale; older Wasool is old-debt
                  recovery and never counts. Default older: most
                  Wasool is old credit. One tap to change. */}
              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">This wasool is for</label>
                <div className="grid grid-cols-2 gap-2">
                  <button
                    type="button"
                    onClick={() => setLoanWasoolFor('today')}
                    className={`px-4 py-2.5 rounded-xl text-xs font-bold cursor-pointer ${loanWasoolFor === 'today' ? 'bg-status-emerald text-white' : 'glass-button text-gray-300'}`}
                  >
                    Today’s credit
                  </button>
                  <button
                    type="button"
                    onClick={() => setLoanWasoolFor('older')}
                    className={`px-4 py-2.5 rounded-xl text-xs font-bold cursor-pointer ${loanWasoolFor === 'older' ? 'bg-status-emerald text-white' : 'glass-button text-gray-300'}`}
                  >
                    Older credit
                  </button>
                </div>
              </div>

              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Notes / Remarks</label>
                <input 
                  type="text"
                  placeholder="e.g. Partial cash payment received"
                  value={loanNotes}
                  onChange={e => setLoanNotes(e.target.value)}
                  className="w-full px-4 py-2.5 glass-input rounded-xl text-xs"
                />
              </div>

              <div className="flex justify-end gap-2 pt-2">
                <button
                  type="button"
                  onClick={() => setIsPayLoanModalOpen(false)}
                  className="px-4 py-2.5 glass-button rounded-xl text-xs font-bold text-gray-400"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-6 py-2.5 bg-status-emerald hover:brightness-110 text-white rounded-xl font-bold text-xs shadow-lg cursor-pointer active:scale-95"
                >
                  Save Repayment
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Manual Add Loan Modal */}
      {isAddLoanModalOpen && selectedCustomerForKhata && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/80 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-md p-6 rounded-3xl border border-status-amber/30 shadow-2xl relative">
            <h3 className="text-xl font-black text-status-amber mb-1 flex items-center gap-2">
              <ArrowUpRight size={20} />
              Cash Given (Udhaar Out)
            </h3>
            <p className="text-xs text-gray-400 mb-4">
              Customer: <strong className="text-white">{selectedCustomerForKhata.name}</strong> • Current Due: <strong className="text-status-amber font-mono">Rs. {(selectedCustomerForKhata.balance || 0).toLocaleString()}</strong>
            </p>

            <form onSubmit={handleAddLoanSubmit} className="space-y-4">
              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Loan Amount (Rs.)</label>
                <input 
                  type="number"
                  step="0.01"
                  required
                  placeholder="0.00"
                  value={loanAmount}
                  onChange={e => setLoanAmount(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-lg font-mono font-bold text-status-amber"
                />
              </div>

              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Reason / Item Description</label>
                <input 
                  type="text"
                  placeholder="e.g. 5kg Rice and Ghee taken on credit"
                  value={loanNotes}
                  onChange={e => setLoanNotes(e.target.value)}
                  className="w-full px-4 py-2.5 glass-input rounded-xl text-xs"
                />
              </div>

              {/* v2.7.96: a loan asks how it was given — cash (today's
                  or yesterday's) or a non-cash method. The source
                  decides whether the loan leaves today's drawer or
                  the saved-cash pile. */}
              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Given via</label>
                <select
                  value={loanMethod}
                  onChange={e => setLoanMethod(e.target.value)}
                  className="w-full px-4 py-2.5 glass-input rounded-xl text-xs font-bold"
                >
                  <option value="Cash" className="bg-canvas-subtle text-white">Cash</option>
                  <option value="Bank Transfer" className="bg-canvas-subtle text-white">Bank Transfer / Online</option>
                  <option value="JazzCash / EasyPaisa" className="bg-canvas-subtle text-white">JazzCash / EasyPaisa</option>
                  <option value="Card" className="bg-canvas-subtle text-white">Card</option>
                  <option value="Credit / Loan" className="bg-canvas-subtle text-white">Credit / Loan (no cash moves)</option>
                </select>
              </div>

              {loanMethod === 'Cash' && (
                <CashSourceSelector value={loanCashSource} onChange={setLoanCashSource} />
              )}

              <div className="flex justify-end gap-2 pt-2">
                <button
                  type="button"
                  onClick={() => setIsAddLoanModalOpen(false)}
                  className="px-4 py-2.5 glass-button rounded-xl text-xs font-bold text-gray-400"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-6 py-2.5 bg-status-amber hover:brightness-110 text-white rounded-xl font-bold text-xs shadow-lg cursor-pointer active:scale-95"
                >
                  Add to Khata
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Edit Khata Entry Modal (30-Minute Mistake Correction Window) */}
      {editingKhataEntry && selectedCustomerForKhata && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/80 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-md p-6 rounded-3xl border border-cyan-500/40 shadow-2xl relative">
            <h3 className="text-xl font-black text-cyan-400 mb-1 flex items-center gap-2">
              <Edit2 size={20} />
              Edit Khata Entry
            </h3>
            <p className="text-xs text-gray-400 mb-1">
              Customer: <strong className="text-white">{selectedCustomerForKhata.name}</strong> • Type: <strong className={editingKhataEntry.type === 'LOAN' ? 'text-status-amber' : 'text-status-emerald'}>
                {editingKhataEntry.type === 'LOAN' ? 'Loan / Udhaar' : 'Repayment / Wasool'}
              </strong>
            </p>
            <p className="text-[11px] text-cyan-300/80 mb-4 flex items-center gap-1">
              <Clock size={12} />
              Allowing correction within 30 minutes of entry timestamp.
            </p>

            {editKhataError && (
              <div className="mb-4 p-3 bg-status-coral/20 border border-status-coral/40 rounded-xl text-xs text-status-coral">
                {editKhataError}
              </div>
            )}

            <form onSubmit={handleEditKhataSubmit} className="space-y-4">
              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Corrected Amount (Rs.) *</label>
                <input 
                  type="number"
                  step="0.01"
                  required
                  placeholder="0.00"
                  value={editKhataAmount}
                  onChange={e => setEditKhataAmount(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-lg font-mono font-bold text-white focus:border-cyan-500"
                />
              </div>

              {editingKhataEntry.type === 'PAYMENT' && (
                <div>
                  <label className="text-xs font-bold text-gray-300 block mb-1">Payment Method</label>
                  <select
                    value={editKhataPaymentMethod}
                    onChange={e => setEditKhataPaymentMethod(e.target.value)}
                    className="w-full px-4 py-2.5 glass-input rounded-xl text-xs font-bold"
                  >
                    <option value="Cash" className="bg-canvas-subtle text-white">Cash</option>
                    <option value="Bank Transfer" className="bg-canvas-subtle text-white">Bank Transfer / Online</option>
                    <option value="JazzCash / EasyPaisa" className="bg-canvas-subtle text-white">JazzCash / EasyPaisa</option>
                    <option value="Card" className="bg-canvas-subtle text-white">Card</option>
                  </select>
                </div>
              )}

              {/* v2.7.96: a cash loan edit asks its source — today's
                  cash or yesterday's (saved) cash. A non-cash loan
                  ('Credit / Loan', 'Khata (Udhaar)') has no method UI
                  and no method write, exactly as before. */}
              {editingKhataEntry.type === 'LOAN' &&
                (isPreviousDayCashMethod(editingKhataEntry.payment_method) ||
                  LOAN_METHODS.includes(editingKhataEntry.payment_method || '')) && (
                <div>
                  <label className="text-xs font-bold text-gray-300 block mb-1">Payment Method</label>
                  <select
                    value={editKhataPaymentMethod}
                    onChange={e => setEditKhataPaymentMethod(e.target.value)}
                    className="w-full px-4 py-2.5 glass-input rounded-xl text-xs font-bold"
                  >
                    <option value="Cash" className="bg-canvas-subtle text-white">Cash</option>
                    <option value="Bank Transfer" className="bg-canvas-subtle text-white">Bank Transfer / Online</option>
                    <option value="JazzCash / EasyPaisa" className="bg-canvas-subtle text-white">JazzCash / EasyPaisa</option>
                    <option value="Card" className="bg-canvas-subtle text-white">Card</option>
                  </select>
                </div>
              )}

              {editingKhataEntry.type === 'LOAN' && editKhataPaymentMethod === 'Cash' && (
                <CashSourceSelector value={editKhataCashSource} onChange={setEditKhataCashSource} />
              )}

              <div>
                <label className="text-xs font-bold text-gray-300 block mb-1">Description / Notes</label>
                <input 
                  type="text"
                  placeholder="e.g. Corrected loan entry amount"
                  value={editKhataNotes}
                  onChange={e => setEditKhataNotes(e.target.value)}
                  className="w-full px-4 py-2.5 glass-input rounded-xl text-xs"
                />
              </div>

              <div className="flex justify-end gap-2 pt-2">
                <button
                  type="button"
                  onClick={() => setEditingKhataEntry(null)}
                  className="px-4 py-2.5 glass-button rounded-xl text-xs font-bold text-gray-400"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-6 py-2.5 bg-cyan-600 hover:bg-cyan-500 text-white rounded-xl font-bold text-xs shadow-lg cursor-pointer active:scale-95"
                >
                  Save Corrections
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Customer Profile Create/Edit Modal */}
      {isModalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/60 backdrop-blur-sm animate-in fade-in duration-200">
          <div className="glass-panel w-full max-w-md p-8 rounded-3xl border border-white/10 animate-in zoom-in-95 duration-300 relative shadow-2xl">
            <h3 className="text-2xl font-bold text-white mb-6 flex items-center gap-2">
              <Award className="text-content-primary" />
              {editingCustomer ? 'Edit Customer' : 'Add Customer'}
            </h3>

            <form onSubmit={handleSave} className="space-y-4">
              <div>
                <label className="text-sm font-medium text-gray-300 block mb-1">Full Name</label>
                <input
                  type="text"
                  required
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. Muhammad Ali"
                />
              </div>

              <div>
                <label className="text-sm font-medium text-gray-300 block mb-1">WhatsApp / Phone Number</label>
                <input
                  type="text"
                  value={phone}
                  onChange={(e) => setPhone(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. 03001234567"
                />
              </div>

              <div>
                <label className="text-sm font-medium text-gray-300 block mb-1">Email Address</label>
                <input
                  type="email"
                  value={email}
                  onChange={(e) => setEmail(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. customer@gmail.com"
                />
              </div>

              {editingCustomer && (
                <div>
                  <label className="text-sm font-medium text-gray-300 block mb-1">Loyalty Points</label>
                  <input
                    type="number"
                    value={points}
                    onChange={(e) => setPoints(Number(e.target.value))}
                    className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  />
                </div>
              )}

              <div className="flex justify-end gap-3 pt-4">
                <button
                  type="button"
                  onClick={() => setIsModalOpen(false)}
                  className="px-5 py-3 glass-button rounded-xl font-bold text-gray-400"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-6 py-3 bg-gradient-to-r from-neutral-200 to-neutral-400 hover:from-neutral-100 hover:to-neutral-300 text-black rounded-xl font-bold shadow-lg cursor-pointer"
                >
                  Save Profile
                </button>
              </div>
            </form>
          </div>
        </div>
      )}
      <ConfirmDialog
        open={pendingDeleteCustomerId !== null}
        onClose={() => setPendingDeleteCustomerId(null)}
        onConfirm={handleDelete}
        title="Delete customer"
        message="Delete this customer profile and their khata history?"
        confirmLabel="Delete"
      />
      <ConfirmDialog
        open={clearAllKhataConfirmOpen}
        onClose={() => setClearAllKhataConfirmOpen(false)}
        onConfirm={handleClearAllKhata}
        title="Reset khata"
        message="Are you sure you want to clear all Khata records and reset all customer balances to Rs. 0 in local & cloud database? This cannot be undone."
        confirmLabel="Clear all"
      />
      <ConfirmDialog
        open={pendingDeleteKhataEntry !== null}
        onClose={() => setPendingDeleteKhataEntry(null)}
        onConfirm={handleDeleteKhataEntry}
        title="Delete khata entry"
        message={
          pendingDeleteKhataEntry
            ? `Are you sure you want to permanently delete this ${pendingDeleteKhataEntry.type === 'LOAN' ? 'Loan' : 'Repayment'} entry of Rs. ${pendingDeleteKhataEntry.amount.toLocaleString()}?\n\nThis will adjust the customer's balance permanently.`
            : ''
        }
        confirmLabel="Delete"
      />
      {/* v2.7.96 pile guard for yesterday's-cash loans. */}
      {pileWarningDialog}
    </div>
  );
};
