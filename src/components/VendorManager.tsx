import React, { useState, useEffect, useMemo } from 'react';
import { Vendor, PurchaseOrder, Product, VendorPayment, VendorOrderEntry } from '../types';
import { ConfirmDialog } from './ui/ConfirmDialog';
import { toast } from '../state/toast';
import { displayPaymentMethod, isPreviousDayCashMethod, localDayKey } from '../utils/dailyCash';
import { CashSource, CashSourceSelector, cashMethodForSource, usePileGuard } from './CashSourceSelector';
import { buildCostGuardOffer, isMarginEroded } from '../utils/costGuard';
import { Search, Plus, Edit2, Trash2, Truck, FileText, CheckCircle, Calendar, Package, ArrowLeft, PlusCircle, CreditCard, History, Clock, FileSpreadsheet, Eye, Send, Upload, Image as ImageIcon, Printer, ZoomIn, ZoomOut, RotateCw, Download, X, Paperclip } from 'lucide-react';

export const VendorManager: React.FC = () => {
  const [activeTab, setActiveTab] = useState<'VENDORS' | 'POS' | 'PAYMENTS' | 'ORDERS'>('VENDORS');
  
  // Vendors State
  const [vendors, setVendors] = useState<Vendor[]>([]);
  const [searchQuery, setSearchQuery] = useState('');
  const [isVendorModalOpen, setIsVendorModalOpen] = useState(false);
  const [editingVendor, setEditingVendor] = useState<Vendor | null>(null);
  
  // Vendor Form Fields
  const [vendorName, setVendorName] = useState('');
  const [vendorContact, setVendorContact] = useState('');
  const [vendorCategory, setVendorCategory] = useState('');
  const [pendingDeletePaymentId, setPendingDeletePaymentId] = useState<number | null>(null);
  const [pendingDeleteOrderEntryId, setPendingDeleteOrderEntryId] = useState<number | null>(null);
  const [pendingDeleteVendorId, setPendingDeleteVendorId] = useState<number | null>(null);
  const [pendingReceivePoId, setPendingReceivePoId] = useState<number | null>(null);
  // Phase 5 cost guard: the pending one-tap weighted-average cost update.
  const [pendingCostUpdate, setPendingCostUpdate] = useState<{
    productId: number;
    productName: string;
    oldCost: number;
    newCost: number;
    sellingPrice: number;
  } | null>(null);
  const [pendingDeletePoId, setPendingDeletePoId] = useState<number | null>(null);

  // Purchase Orders State
  const [purchaseOrders, setPurchaseOrders] = useState<PurchaseOrder[]>([]);
  const [isCreatingPO, setIsCreatingPO] = useState(false);
  
  // PO Form Fields
  const [selectedVendorId, setSelectedVendorId] = useState<number | ''>('');
  const [poItems, setPoItems] = useState<{ productId: number; name: string; barcode: string; qty: number; costPrice: number }[]>([]);
  const [customTotalCost, setCustomTotalCost] = useState<string>('');
  const [poNotes, setPoNotes] = useState<string>('');
  const [catalogProducts, setCatalogProducts] = useState<Product[]>([]);
  const [productSearch, setProductSearch] = useState('');
  const [selectedProductToAdd, setSelectedProductToAdd] = useState<Product | null>(null);
  const [itemQty, setItemQty] = useState<number>(10);
  const [itemCostPrice, setItemCostPrice] = useState<number>(0);

  // Partial Payment & Order Entries History
  const [paymentHistory, setPaymentHistory] = useState<VendorPayment[]>([]);
  const [orderEntriesHistory, setOrderEntriesHistory] = useState<VendorOrderEntry[]>([]);
  const [isPaymentModalOpen, setIsPaymentModalOpen] = useState(false);
  const [selectedPOForPayment, setSelectedPOForPayment] = useState<PurchaseOrder | null>(null);
  const [selectedPOForDetails, setSelectedPOForDetails] = useState<PurchaseOrder | null>(null);
  const [payAmount, setPayAmount] = useState<string>('');
  const [payMethod, setPayMethod] = useState<string>('Cash');
  const [payNotes, setPayNotes] = useState<string>('');
  // v2.7.96: the cash source for a cash vendor payment — today's cash
  // or yesterday's (saved) cash. The stored method carries it
  // ('Cash' vs 'Cash (Previous Day)').
  const [payCashSource, setPayCashSource] = useState<CashSource>('today');
  // v2.7.96 pile guard (see usePileGuard): warns when a
  // yesterday's-cash payment exceeds the saved-cash pile.
  const { guard: guardPile, warningDialog: pileWarningDialog } = usePileGuard();

  // Status/Error notifications
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState<string | null>(null);

  const loadVendors = async () => {
    try {
      const data = await window.api.getAllVendors();
      setVendors(data);
    } catch (err) {
      console.error('Failed to load vendors:', err);
    }
  };

  const loadPurchaseOrders = async () => {
    try {
      const data = await window.api.getAllPurchaseOrders();
      setPurchaseOrders(data);
    } catch (err) {
      console.error('Failed to load POs:', err);
    }
  };

  const loadCatalogProducts = async () => {
    try {
      const data = await window.api.getAllProducts();
      setCatalogProducts(data);
    } catch (err) {
      console.error('Failed to load products:', err);
    }
  };

  const loadPayments = async () => {
    try {
      const data = await window.api.getVendorPayments();
      setPaymentHistory(data);
    } catch (err) {
      console.error('Failed to load payment history:', err);
    }
  };

  const loadOrderEntries = async () => {
    try {
      const data = await window.api.getVendorOrderEntries();
      setOrderEntriesHistory(data);
    } catch (err) {
      console.error('Failed to load order history:', err);
    }
  };

  useEffect(() => {
    loadVendors();
    loadPurchaseOrders();
    loadCatalogProducts();
    loadPayments();
    loadOrderEntries();
  }, []);

  // Notifications clearer
  useEffect(() => {
    if (error || success) {
      const timer = setTimeout(() => {
        setError(null);
        setSuccess(null);
      }, 5000);
      return () => clearTimeout(timer);
    }
  }, [error, success]);

  // Image state for PO Bill & Payment Receipts
  const [poBillImage, setPoBillImage] = useState<string>('');
  const [payReceiptImage, setPayReceiptImage] = useState<string>('');
  const [editOrderBillImage, setEditOrderBillImage] = useState<string>('');

  // Fullscreen interactive Receipt Viewer state
  const [viewingReceipt, setViewingReceipt] = useState<{ url: string; title: string; subtitle?: string } | null>(null);
  const [receiptZoom, setReceiptZoom] = useState<number>(1);
  const [receiptRotation, setReceiptRotation] = useState<number>(0);

  // Helper function to compress and resize receipt images into lightweight Base64 data URLs
  const handleProcessImageFile = (file: File, callback: (base64: string) => void) => {
    if (!file.type.startsWith('image/')) {
      setError('Please upload an image file (PNG, JPEG, WebP).');
      return;
    }
    const reader = new FileReader();
    reader.onload = (e) => {
      const img = new window.Image();
      img.onload = () => {
        const canvas = document.createElement('canvas');
        const maxDimension = 1200;
        let { width, height } = img;
        if (width > maxDimension || height > maxDimension) {
          if (width > height) {
            height = Math.round((height * maxDimension) / width);
            width = maxDimension;
          } else {
            width = Math.round((width * maxDimension) / height);
            height = maxDimension;
          }
        }
        canvas.width = width;
        canvas.height = height;
        const ctx = canvas.getContext('2d');
        if (ctx) {
          ctx.drawImage(img, 0, 0, width, height);
          const compressed = canvas.toDataURL('image/jpeg', 0.75);
          callback(compressed);
        } else {
          callback(e.target?.result as string);
        }
      };
      img.src = e.target?.result as string;
    };
    reader.readAsDataURL(file);
  };

  const handleOpenPaymentModal = (po: PurchaseOrder) => {
    setSelectedPOForPayment(po);
    const remaining = Math.max(0, po.total_cost - (po.paid_amount || 0));
    setPayAmount(remaining > 0 ? remaining.toString() : '');
    setPayMethod('Cash');
    setPayCashSource('today');
    setPayNotes('');
    setPayReceiptImage('');
    setEditingPayment(null);
    setIsPaymentModalOpen(true);
  };

  // Editing existing payment or order entry
  const [editingPayment, setEditingPayment] = useState<VendorPayment | null>(null);
  const [editingOrderEntry, setEditingOrderEntry] = useState<VendorOrderEntry | null>(null);
  const [isEditOrderEntryModalOpen, setIsEditOrderEntryModalOpen] = useState(false);
  const [editOrderAmount, setEditOrderAmount] = useState<string>('');
  const [editOrderNotes, setEditOrderNotes] = useState<string>('');

  const handleOpenEditPaymentModal = (pay: VendorPayment) => {
    const createdTime = new Date(pay.timestamp.replace(' ', 'T')).getTime();
    const diffMins = (Date.now() - createdTime) / (1000 * 60);
    if (diffMins > 30) {
      setError('This payment was recorded more than 30 minutes ago and is now permanent.');
      return;
    }
    setEditingPayment(pay);
    const po = purchaseOrders.find(p => p.id === pay.po_id) || null;
    setSelectedPOForPayment(po);
    setPayAmount(pay.amount.toString());
    // v2.7.96: a saved-cash payment opens on the Cash method + the
    // Yesterday's source on the selector; the stored method is
    // rebuilt from both at save time.
    const storedMethod = (pay.payment_method || 'Cash').trim().toLowerCase() === 'cash (tomorrow)'
      ? 'Cash (Previous Day)'
      : pay.payment_method || 'Cash';
    setPayMethod(isPreviousDayCashMethod(storedMethod) ? 'Cash' : storedMethod);
    setPayCashSource(isPreviousDayCashMethod(storedMethod) ? 'saved' : 'today');
    setPayNotes(pay.notes || '');
    setPayReceiptImage(pay.receipt_url || '');
    setIsPaymentModalOpen(true);
  };

  const handleDeletePayment = async () => {
    const paymentId = pendingDeletePaymentId;
    if (paymentId == null) return;
    setPendingDeletePaymentId(null);
    try {
      await window.api.deleteVendorPayment(paymentId);
      setSuccess('Payment record removed and vendor PO balance restored.');
      await loadPurchaseOrders();
      await loadPayments();
      if (selectedPOForDetails) {
        const refreshed = await window.api.getAllPurchaseOrders();
        const updatedPO = refreshed.find(p => p.id === selectedPOForDetails.id);
        if (updatedPO) setSelectedPOForDetails(updatedPO);
      }
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to remove payment.';
      setError(msg);
    }
  };

  const handleSavePayment = async (e: React.FormEvent) => {
    e.preventDefault();
    const amount = parseFloat(payAmount);
    if (isNaN(amount) || amount <= 0) {
      setError('Please enter a valid payment amount.');
      return;
    }
    // v2.7.96: a cash payment stores its source — today's cash, or
    // 'Cash (Previous Day)' for yesterday's.
    const effectiveMethod =
      payMethod === 'Cash' ? cashMethodForSource(payCashSource) : payMethod;

    const doSave = async () => {
      try {
        if (editingPayment) {
          await window.api.updateVendorPayment(editingPayment.id, {
            amount,
            paymentMethod: effectiveMethod,
            notes: payNotes.trim(),
            receiptUrl: payReceiptImage || undefined
          });
          setSuccess(`Updated payment #${editingPayment.id} to Rs. ${amount.toLocaleString()}`);
        } else {
          if (!selectedPOForPayment) return;
          await window.api.addVendorPayment({
            poId: selectedPOForPayment.id,
            vendorId: selectedPOForPayment.vendor_id,
            amount,
            paymentMethod: effectiveMethod,
            notes: payNotes.trim(),
            receiptUrl: payReceiptImage || undefined
          });
          setSuccess(`Recorded payment of Rs. ${amount.toLocaleString()} for PO #${selectedPOForPayment.id}`);
        }

        setIsPaymentModalOpen(false);
        setEditingPayment(null);
        setPayReceiptImage('');
        await loadPurchaseOrders();
        await loadPayments();
        if (selectedPOForDetails) {
          const refreshed = await window.api.getAllPurchaseOrders();
          const updatedPO = refreshed.find(p => p.id === selectedPOForDetails.id);
          if (updatedPO) setSelectedPOForDetails(updatedPO);
        }
      } catch (err: unknown) {
        const msg = err instanceof Error ? err.message : 'Failed to record vendor payment.';
        setError(msg);
      }
    };

    // v2.7.96 pile guard: a yesterday's-cash payment larger than the
    // saved-cash pile warns instead of silently driving the pile
    // negative. An edit adds the old amount back — it is already
    // counted in the loaded pile when it was saved.
    if (isPreviousDayCashMethod(effectiveMethod)) {
      const parsedDay = editingPayment
        ? new Date(editingPayment.timestamp.replace(' ', 'T'))
        : new Date();
      const dayKey = Number.isNaN(parsedDay.getTime())
        ? localDayKey(new Date())
        : localDayKey(parsedDay);
      const alreadyCounted =
        editingPayment && isPreviousDayCashMethod(editingPayment.payment_method)
          ? editingPayment.amount
          : 0;
      if (!(await guardPile(amount, dayKey, () => { void doSave(); }, alreadyCounted))) return;
    }
    await doSave();
  };

  const handleOpenEditOrderEntryModal = (entry: VendorOrderEntry) => {
    const createdTime = new Date(entry.timestamp.replace(' ', 'T')).getTime();
    const diffMins = (Date.now() - createdTime) / (1000 * 60);
    if (diffMins > 30) {
      setError('This order delivery was recorded more than 30 minutes ago and is now permanent.');
      return;
    }
    setEditingOrderEntry(entry);
    setEditOrderAmount(entry.amount.toString());
    setEditOrderNotes(entry.notes || '');
    setEditOrderBillImage(entry.bill_url || '');
    setIsEditOrderEntryModalOpen(true);
  };

  const handleSaveOrderEntry = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!editingOrderEntry) return;
    const amount = parseFloat(editOrderAmount);
    if (isNaN(amount) || amount <= 0) {
      setError('Please enter a valid order amount.');
      return;
    }

    try {
      await window.api.updateVendorOrderEntry(editingOrderEntry.id, {
        amount,
        notes: editOrderNotes.trim(),
        billUrl: editOrderBillImage || undefined
      });
      setSuccess(`Updated Order Entry #${editingOrderEntry.id} to Rs. ${amount.toLocaleString()}`);
      setIsEditOrderEntryModalOpen(false);
      setEditingOrderEntry(null);
      setEditOrderBillImage('');
      await loadPurchaseOrders();
      await loadOrderEntries();
      if (selectedPOForDetails) {
        const refreshed = await window.api.getAllPurchaseOrders();
        const updatedPO = refreshed.find(p => p.id === selectedPOForDetails.id);
        if (updatedPO) setSelectedPOForDetails(updatedPO);
      }
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to update order entry.';
      setError(msg);
    }
  };

  const handleDeleteOrderEntry = async () => {
    const entryId = pendingDeleteOrderEntryId;
    if (entryId == null) return;
    setPendingDeleteOrderEntryId(null);
    try {
      await window.api.deleteVendorOrderEntry(entryId);
      setSuccess('Order entry removed and vendor PO total cost adjusted.');
      await loadPurchaseOrders();
      await loadOrderEntries();
      if (selectedPOForDetails) {
        const refreshed = await window.api.getAllPurchaseOrders();
        const updatedPO = refreshed.find(p => p.id === selectedPOForDetails.id);
        if (updatedPO) setSelectedPOForDetails(updatedPO);
      }
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to remove order entry.';
      setError(msg);
    }
  };

  // Vendor handlers
  const handleOpenAddVendor = () => {
    setEditingVendor(null);
    setVendorName('');
    setVendorContact('');
    setVendorCategory('');
    setIsVendorModalOpen(true);
  };

  const handleOpenEditVendor = (vendor: Vendor) => {
    setEditingVendor(vendor);
    setVendorName(vendor.name);
    setVendorContact(vendor.contact || '');
    setVendorCategory(vendor.category || '');
    setIsVendorModalOpen(true);
  };

  const handleSaveVendor = async (e: React.FormEvent) => {
    e.preventDefault();
    // v2.7.5: a vendor with no name used to save silently.
    const cleanName = vendorName.trim();
    if (!cleanName) {
      setError('Vendor name is required.');
      return;
    }
    try {
      if (editingVendor) {
        await window.api.updateVendor(editingVendor.id, { name: cleanName, contact: vendorContact, category: vendorCategory });
        setSuccess('Vendor updated successfully.');
      } else {
        await window.api.addVendor({ name: cleanName, contact: vendorContact, category: vendorCategory });
        setSuccess('Vendor added successfully.');
      }
      setIsVendorModalOpen(false);
      loadVendors();
    } catch (err) {
      setError('Failed to save vendor.');
      console.error(err);
    }
  };

  const handleDeleteVendor = async () => {
    const id = pendingDeleteVendorId;
    if (id == null) return;
    setPendingDeleteVendorId(null);
    try {
      await window.api.deleteVendor(id);
      setSuccess('Vendor deleted.');
      loadVendors();
    } catch (err) {
      setError('Failed to delete vendor. It might be referenced by purchase orders.');
    }
  };

  // Purchase Order handlers
  const handleStartCreatePO = () => {
    if (vendors.length === 0) {
      setError('Please add at least one vendor first!');
      return;
    }
    setSelectedVendorId(vendors[0].id);
    setPoItems([]);
    setCustomTotalCost('');
    setPoNotes('');
    setPoBillImage('');
    setSelectedProductToAdd(null);
    setIsCreatingPO(true);
  };

  const handleSelectProduct = (product: Product) => {
    setSelectedProductToAdd(product);
    setItemCostPrice(product.cost_price);
    setItemQty(10); // default restock size
  };

  const handleAddProductToPO = () => {
    if (!selectedProductToAdd) return;
    
    // Check if product already added
    const existing = poItems.find(item => item.productId === selectedProductToAdd.id);
    if (existing) {
      setPoItems(prev => prev.map(item => 
        item.productId === selectedProductToAdd.id 
          ? { ...item, qty: item.qty + itemQty }
          : item
      ));
    } else {
      setPoItems(prev => [...prev, {
        productId: selectedProductToAdd.id,
        name: selectedProductToAdd.name,
        barcode: selectedProductToAdd.barcode,
        qty: itemQty,
        costPrice: itemCostPrice
      }]);
    }

    setSelectedProductToAdd(null);
    setProductSearch('');
    setSuccess(`Added ${selectedProductToAdd.name} to the PO list.`);
  };

  const handleRemovePOItem = (productId: number) => {
    setPoItems(prev => prev.filter(item => item.productId !== productId));
  };

  const calculateItemsSubtotal = () => {
    return poItems.reduce((sum, item) => sum + (item.qty * item.costPrice), 0);
  };

  const getEffectivePOTotal = () => {
    const rawCustom = customTotalCost.trim();
    if (rawCustom !== '') {
      const parsed = parseFloat(rawCustom);
      if (!isNaN(parsed) && parsed > 0) return parsed;
    }
    return calculateItemsSubtotal();
  };

  const handleSavePO = async () => {
    if (!selectedVendorId) {
      setError('Please select a vendor.');
      return;
    }

    const finalCost = getEffectivePOTotal();

    if (poItems.length === 0 && finalCost <= 0) {
      setError('Please enter a Total Order Amount (Rs.) or add products to this purchase order.');
      return;
    }

    try {
      const itemsPayload = poItems.map(item => ({
        productId: item.productId,
        qty: item.qty,
        costPrice: item.costPrice
      }));

      await window.api.createPurchaseOrder(
        Number(selectedVendorId), 
        itemsPayload, 
        finalCost, 
        poNotes.trim(),
        poBillImage || undefined
      );
      setSuccess(`Purchase order for Rs. ${finalCost.toLocaleString()} saved successfully.`);
      setIsCreatingPO(false);
      setPoBillImage('');
      await loadPurchaseOrders();
      await loadCatalogProducts();
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to create purchase order.';
      setError(msg);
      console.error(err);
    }
  };

  const handleReceivePO = async () => {
    const poId = pendingReceivePoId;
    if (poId == null) return;
    setPendingReceivePoId(null);
    try {
      await window.api.receivePurchaseOrder(poId);
      setSuccess('Purchase order marked as RECEIVED. Inventory stock levels updated!');
      loadPurchaseOrders();
      loadCatalogProducts();
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to receive purchase order.';
      setError(msg);
    }
  };

  // Phase 5 cost guard: applies the confirmed weighted-average cost
  // update (cost_price only — the selling price is never changed).
  // Receiving a PO never calls this: the offer is opt-in, one tap,
  // behind the confirm dialog below.
  const handleCostUpdate = async () => {
    const pending = pendingCostUpdate;
    if (pending == null) return;
    setPendingCostUpdate(null);
    try {
      await window.api.updateProductCostPrice(pending.productId, pending.newCost);
      setSuccess(`${pending.productName} cost updated to Rs. ${pending.newCost.toLocaleString()}. Selling price unchanged.`);
      await loadCatalogProducts();
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to update cost price.';
      setError(msg);
    }
  };

  const handleDeletePO = async () => {
    const poId = pendingDeletePoId;
    if (poId == null) return;
    setPendingDeletePoId(null);
    try {
      await window.api.deletePurchaseOrder(poId);
      setSuccess('Purchase order and associated ledger history deleted.');
      await loadPurchaseOrders();
      await loadPayments();
      await loadOrderEntries();
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Failed to delete purchase order.';
      setError(msg);
    }
  };

  const filteredVendors = useMemo(() => {
    const q = searchQuery.toLowerCase();
    return vendors.filter(v =>
      v.name.toLowerCase().includes(q) ||
      (v.category && v.category.toLowerCase().includes(q))
    );
  }, [vendors, searchQuery]);

  const filteredCatalog = useMemo(() => {
    const q = productSearch.toLowerCase();
    return catalogProducts.filter(p =>
      p.name.toLowerCase().includes(q) ||
      p.barcode.includes(productSearch)
    );
  }, [catalogProducts, productSearch]);

  return (
    <div className="glass-panel p-5 rounded-3xl border border-white/10 shadow-[0_0_50px_rgba(255, 255, 255, 0.05)] h-full flex flex-col relative overflow-hidden animate-in fade-in duration-300">
      {/* Background Glows */}
      <div className="absolute top-0 right-0 w-80 h-80 bg-white/10 blur-[100px] -mr-40 -mt-40 rounded-full"></div>
      <div className="absolute bottom-0 left-0 w-80 h-80 bg-white/10 blur-[100px] -ml-40 -mb-40 rounded-full"></div>

      <div className="relative z-10 flex flex-col h-full overflow-hidden">
        
        {/* Alerts Block */}
        {(error || success) && (
          <div className="mb-4">
            {error && (
              <div className="p-3 bg-status-coral/10 border border-status-coral/20 text-status-coral rounded-xl text-sm backdrop-blur-md flex items-center gap-2 animate-in zoom-in-95">
                <span>⚠️</span> <div>{error}</div>
              </div>
            )}
            {success && (
              <div className="p-3 bg-white/10 border border-status-emerald/20 text-content-primary rounded-xl text-sm backdrop-blur-md flex items-center gap-2 animate-in zoom-in-95">
                <CheckCircle size={16} /> <div>{success}</div>
              </div>
            )}
          </div>
        )}

        {/* View Mode: Create PO Sub-View */}
        {isCreatingPO ? (
          <div className="flex-1 flex flex-col overflow-hidden animate-in slide-in-from-right-4 duration-300">
            {/* Header */}
            <div className="flex justify-between items-center mb-6">
              <div className="flex items-center gap-3">
                <button 
                  onClick={() => setIsCreatingPO(false)}
                  className="p-2.5 text-gray-400 hover:text-white glass-button rounded-xl transition"
                >
                  <ArrowLeft size={18} />
                </button>
                <div>
                  <h2 className="text-2xl font-extrabold text-white tracking-tight flex items-center gap-2">
                    <FileText className="text-content-primary" size={24} /> Create Purchase Order
                  </h2>
                  <p className="text-xs text-gray-400">Order wholesale inventory restocks.</p>
                </div>
              </div>

              <div className="flex items-center gap-3">
                <button
                  onClick={() => setIsCreatingPO(false)}
                  className="px-5 py-2.5 glass-button rounded-xl font-bold text-gray-400"
                >
                  Cancel
                </button>
                <button
                  onClick={handleSavePO}
                  className="px-6 py-2.5 bg-gradient-to-r from-neutral-200 to-emerald-600 hover:from-white hover:to-emerald-500 text-black font-extrabold rounded-xl text-xs uppercase tracking-wider shadow-[0_0_20px_rgba(16,185,129,0.3)] transition cursor-pointer active:scale-95"
                >
                  Save Purchase Order
                </button>
              </div>
            </div>

            {/* Content Split */}
            <div className="flex-1 grid grid-cols-1 lg:grid-cols-12 gap-6 overflow-hidden">
              
              {/* Left Side: Setup & Items (8 Columns) */}
              <div className="lg:col-span-8 flex flex-col glass-panel p-6 rounded-2xl border-white/5 overflow-hidden">
                <div className="grid grid-cols-1 md:grid-cols-3 gap-4 mb-5 flex-shrink-0">
                  <div>
                    <label className="text-xs font-bold text-gray-300 uppercase tracking-widest block mb-1.5">1. Select Vendor *</label>
                    <select
                      value={selectedVendorId}
                      onChange={(e) => setSelectedVendorId(e.target.value ? Number(e.target.value) : '')}
                      className="w-full px-4 py-3 glass-input rounded-xl font-bold text-white text-sm bg-canvas-card"
                    >
                      {vendors.map(v => (
                        <option key={v.id} value={v.id} className="bg-canvas-card text-white font-bold">{v.name} ({v.category})</option>
                      ))}
                    </select>
                    {(() => {
                      const vendorPO = purchaseOrders.find(p => p.vendor_id === selectedVendorId);
                      if (vendorPO) {
                        const remaining = Math.max(0, vendorPO.total_cost - (vendorPO.paid_amount || 0));
                        return (
                          <span className="text-[10px] text-status-emerald font-bold mt-1 block">
                            Active Bill: Rs. {vendorPO.total_cost.toLocaleString()} • Due: Rs. {remaining.toLocaleString()} (Auto-sums)
                          </span>
                        );
                      }
                      return <span className="text-[10px] text-gray-500 mt-1 block">New supplier order account</span>;
                    })()}
                  </div>

                  <div>
                    <label className="text-xs font-bold text-status-emerald uppercase tracking-wider block mb-1.5">2. Add Order Amount (Rs.)</label>
                    <input 
                      type="number"
                      step="0.01"
                      min="0"
                      placeholder={poItems.length > 0 ? `Subtotal: ${calculateItemsSubtotal()}` : "Enter Order Invoice Rs..."}
                      value={customTotalCost}
                      onChange={(e) => setCustomTotalCost(e.target.value)}
                      className="w-full px-4 py-3 glass-input rounded-xl font-bold text-status-emerald text-sm placeholder:text-gray-600 border-status-emerald/30 focus:border-status-emerald"
                    />
                    <span className="text-[10px] text-gray-500 mt-1 block">Adds to this vendor's single running balance.</span>
                  </div>

                  <div className="flex flex-col justify-between p-3 bg-white/5 rounded-xl border border-white/5">
                    <span className="text-[10px] text-gray-400 uppercase font-black tracking-widest">Added Bill Amount</span>
                    <span className="text-2xl font-extrabold text-status-emerald">
                      Rs. {getEffectivePOTotal().toLocaleString(undefined, { minimumFractionDigits: 2, maximumFractionDigits: 2 })}
                    </span>
                  </div>
                </div>

                <div className="grid grid-cols-1 md:grid-cols-2 gap-4 mb-4 flex-shrink-0">
                  <div>
                    <label className="text-[11px] font-bold text-gray-400 uppercase tracking-wider block mb-1">Invoice Notes / Description (Optional)</label>
                    <input
                      type="text"
                      placeholder="e.g. Mixed confectionery batch, invoice #8841, cash on delivery..."
                      value={poNotes}
                      onChange={(e) => setPoNotes(e.target.value)}
                      className="w-full px-3 py-2 text-xs glass-input rounded-xl text-gray-200 placeholder:text-gray-600"
                    />
                  </div>
                  <div>
                    <label className="text-[11px] font-bold text-cyan-400 uppercase tracking-wider block mb-1 flex items-center gap-1.5">
                      <Paperclip size={13} />
                      Attach Vendor Bill / Receipt Photo (Optional)
                    </label>
                    {poBillImage ? (
                      <div className="flex items-center gap-3 p-2 bg-white/5 border border-cyan-500/30 rounded-xl">
                        <img 
                          src={poBillImage} 
                          alt="Bill preview" 
                          className="w-12 h-10 object-cover rounded-lg border border-white/10 cursor-pointer hover:opacity-80 transition"
                          onClick={() => setViewingReceipt({ url: poBillImage, title: "Vendor Bill / Invoice Photo", subtitle: "Purchase Order Attachment" })}
                          title="Click to zoom / view full receipt"
                        />
                        <div className="flex-1 min-w-0">
                          <span className="text-[11px] text-cyan-300 font-bold block truncate">Bill Receipt Attached</span>
                          <button
                            type="button"
                            onClick={() => setViewingReceipt({ url: poBillImage, title: "Vendor Bill / Invoice Photo", subtitle: "Purchase Order Attachment" })}
                            className="text-[10px] text-gray-400 hover:text-white underline cursor-pointer"
                          >
                            Preview Bill
                          </button>
                        </div>
                        <button
                          type="button"
                          onClick={() => setPoBillImage('')}
                          className="p-1 text-status-coral hover:text-status-coral hover:bg-status-coral/10 rounded-lg transition"
                          title="Remove attached bill"
                        >
                          <X size={16} />
                        </button>
                      </div>
                    ) : (
                      <label className="flex items-center justify-center gap-2 p-2 bg-white/5 hover:bg-white/10 border border-dashed border-white/20 hover:border-cyan-400/50 rounded-xl cursor-pointer transition text-xs text-gray-400 hover:text-cyan-300">
                        <Upload size={14} />
                        <span className="font-bold text-[11px]">Upload Vendor Bill / Receipt</span>
                        <input 
                          type="file" 
                          accept="image/*" 
                          className="hidden" 
                          onChange={(e) => {
                            const file = e.target.files?.[0];
                            if (file) handleProcessImageFile(file, setPoBillImage);
                          }}
                        />
                      </label>
                    )}
                  </div>
                </div>

                <span className="text-xs font-bold text-gray-300 uppercase tracking-widest block mb-2 flex-shrink-0">3. Optional: Specific Line Items ({poItems.length})</span>
                <div className="flex-1 overflow-y-auto scrollbar-thin pr-1">
                  {poItems.length === 0 ? (
                    <div className="h-full flex flex-col justify-center items-center text-gray-500 py-12">
                      <Package size={48} className="text-white/10 mb-2" />
                      <p className="font-bold text-sm">No items added to this PO cart.</p>
                      <p className="text-xs mt-1 text-gray-600">Select items from the catalog search on the right.</p>
                    </div>
                  ) : (
                    <table className="w-full text-left border-collapse">
                      <thead>
                        <tr className="border-b border-white/5 text-gray-500 font-bold text-[10px] tracking-wider uppercase">
                          <th className="py-2.5">Product</th>
                          <th className="py-2.5 text-center">Cost Price</th>
                          <th className="py-2.5 text-center">Quantity</th>
                          <th className="py-2.5 text-right">Total (PKR)</th>
                          <th className="py-2.5 text-right"></th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-white/5">
                        {poItems.map(item => (
                          <tr key={item.productId} className="hover:bg-white/5 transition-colors group">
                            <td className="py-3">
                              <div className="font-extrabold text-white text-sm">{item.name}</div>
                              <div className="text-[10px] text-content-primary/70">{item.barcode}</div>
                            </td>
                            <td className="py-3 text-center">
                              <input 
                                type="number" 
                                value={item.costPrice} 
                                onChange={(e) => {
                                  const val = Number(e.target.value);
                                  setPoItems(prev => prev.map(p => p.productId === item.productId ? { ...p, costPrice: val } : p));
                                }}
                                className="w-20 px-2 py-1 bg-white/5 border border-white/10 rounded text-center text-content-primary font-bold text-xs focus:outline-none focus:border-white/60"
                              />
                            </td>
                            <td className="py-3 text-center">
                              <input 
                                type="number" 
                                value={item.qty} 
                                onChange={(e) => {
                                  const val = Number(e.target.value);
                                  setPoItems(prev => prev.map(p => p.productId === item.productId ? { ...p, qty: val } : p));
                                }}
                                className="w-16 px-2 py-1 bg-white/5 border border-white/10 rounded text-center text-white font-bold text-xs focus:outline-none focus:border-white/60"
                              />
                            </td>
                            <td className="py-3 text-right font-bold text-white text-xs">
                              Rs. {(item.qty * item.costPrice).toLocaleString()}
                            </td>
                            <td className="py-3 text-right">
                              <button
                                onClick={() => handleRemovePOItem(item.productId)}
                                className="text-status-coral hover:text-status-coral p-1 opacity-0 group-hover:opacity-100 transition-opacity"
                              >
                                <Trash2 size={14} />
                              </button>
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  )}
                </div>
              </div>

              {/* Right Side: Product Catalog Search (4 Columns) */}
              <div className="lg:col-span-4 flex flex-col glass-panel p-5 rounded-2xl border-white/5 overflow-hidden">
                <span className="text-xs font-bold text-content-primary uppercase tracking-widest block mb-2 flex-shrink-0">Catalog Product Search</span>
                <div className="relative mb-3 flex-shrink-0">
                  <input
                    type="text"
                    placeholder="Search by name or barcode..."
                    value={productSearch}
                    onChange={(e) => setProductSearch(e.target.value)}
                    className="w-full pl-9 pr-3 py-2 text-xs glass-input rounded-xl"
                  />
                  <Search className="absolute left-3 top-1/2 -translate-y-1/2 text-content-primary" size={14} />
                </div>

                {/* Search list */}
                <div className="flex-1 overflow-y-auto scrollbar-thin pr-1 divide-y divide-white/5 mb-3">
                  {filteredCatalog.map(p => (
                    <div 
                      key={p.id}
                      onClick={() => handleSelectProduct(p)}
                      className={`p-2.5 rounded-xl cursor-pointer hover:bg-white/5 transition flex justify-between items-center ${selectedProductToAdd?.id === p.id ? 'bg-white/10 border border-white/30' : 'border border-transparent'}`}
                    >
                      <div>
                        <div className="font-extrabold text-xs text-white">{p.name}</div>
                        <div className="text-[9px] text-gray-500 mt-0.5">Code: {p.barcode} • Stock: {p.stock}</div>
                      </div>
                      <div className="text-right">
                        <div className="text-[11px] font-bold text-content-primary">Rs. {p.price}</div>
                        <div className="text-[9px] text-gray-500">Cost: Rs. {p.cost_price}</div>
                      </div>
                    </div>
                  ))}
                </div>

                {/* Configuration Overlay for adding to PO */}
                {selectedProductToAdd && (
                  <div className="p-3 bg-white/5 rounded-xl border border-white/10 flex-shrink-0 animate-in zoom-in-95">
                    <div className="text-xs font-extrabold text-white mb-2 truncate">Add "{selectedProductToAdd.name}"</div>
                    
                    <div className="grid grid-cols-3 gap-2 mb-3">
                      <div>
                        <label className="text-[9px] text-gray-500 font-bold uppercase tracking-wider block mb-1">Unit Cost</label>
                        <input 
                          type="number" 
                          step="0.01"
                          min="0"
                          value={itemCostPrice}
                          onChange={e => setItemCostPrice(Number(e.target.value))}
                          className="w-full px-2 py-1.5 bg-black/25 border border-white/10 rounded font-bold text-xs text-status-emerald focus:outline-none focus:border-status-emerald"
                        />
                      </div>
                      <div>
                        <label className="text-[9px] text-gray-500 font-bold uppercase tracking-wider block mb-1">Quantity</label>
                        <input 
                          type="number" 
                          min="1"
                          value={itemQty}
                          onChange={e => {
                            const q = Math.max(1, Number(e.target.value) || 1);
                            setItemQty(q);
                          }}
                          className="w-full px-2 py-1.5 bg-black/25 border border-white/10 rounded font-bold text-xs text-white focus:outline-none focus:border-white/50"
                        />
                      </div>
                      <div>
                        <label className="text-[9px] text-gray-500 font-bold uppercase tracking-wider block mb-1">Total Cost (Rs.)</label>
                        <input 
                          type="number" 
                          step="0.01"
                          min="0"
                          value={Number((itemCostPrice * itemQty).toFixed(2))}
                          onChange={e => {
                            const totalVal = Number(e.target.value);
                            if (itemQty > 0) {
                              setItemCostPrice(Number((totalVal / itemQty).toFixed(2)));
                            }
                          }}
                          className="w-full px-2 py-1.5 bg-black/25 border border-white/10 rounded font-bold text-xs text-status-emerald focus:outline-none focus:border-status-emerald"
                        />
                      </div>
                    </div>

                    <button 
                      onClick={handleAddProductToPO}
                      className="w-full py-2 bg-gradient-to-r from-neutral-200 to-emerald-600 hover:from-white hover:to-emerald-500 text-black font-extrabold rounded-lg text-xs tracking-wider uppercase transition shadow-md flex justify-center items-center gap-1 cursor-pointer active:scale-95"
                    >
                      <PlusCircle size={14} /> Add to Order (Rs. {(itemCostPrice * itemQty).toLocaleString()})
                    </button>
                  </div>
                )}
              </div>

            </div>

          </div>
        ) : (
          // Default Dashboard View
          <div className="flex flex-col h-full">
            
            {/* Header Controls */}
            <div className="flex flex-col md:flex-row justify-between items-start md:items-center gap-4 mb-6">
              <div>
                <h2 className="text-3xl font-extrabold text-white tracking-tight flex items-center gap-3">
                  <Truck className="text-content-primary drop-shadow-[0_0_8px_rgba(255, 255, 255, 0.4)]" size={32} />
                  Vendors & Purchase Orders
                </h2>
                <p className="text-gray-400 mt-1">Manage wholesale suppliers, purchase order invoices, and restock inventory.</p>
              </div>

              <div className="flex gap-3">
                <button
                  onClick={handleOpenAddVendor}
                  className="px-5 py-3 bg-white/5 border border-white/10 hover:bg-white/10 text-white font-bold rounded-xl transition flex items-center gap-2"
                >
                  <Plus size={18} /> Add Vendor
                </button>
                <button
                  onClick={handleStartCreatePO}
                  className="px-5 py-3 bg-gradient-to-r from-neutral-200 to-neutral-400 hover:from-neutral-200 hover:to-neutral-400 text-white font-bold rounded-xl transition flex items-center gap-2 shadow-[0_0_20px_rgba(255, 255, 255, 0.3)]"
                >
                  <FileText size={18} /> Create PO
                </button>
              </div>
            </div>

            {/* Sub Tabs Panel */}
            <div className="flex border-b border-white/5 mb-6">
              <button
                onClick={() => setActiveTab('VENDORS')}
                className={`pb-3 px-6 font-bold text-sm tracking-wider uppercase border-b-2 transition flex items-center gap-2 ${
                  activeTab === 'VENDORS' 
                    ? 'border-status-emerald text-status-emerald'
                    : 'border-transparent text-gray-500 hover:text-gray-300'
                }`}
              >
                <Truck size={16} /> Wholesale Vendors ({vendors.length})
              </button>
              <button
                onClick={() => setActiveTab('POS')}
                className={`pb-3 px-6 font-bold text-sm tracking-wider uppercase border-b-2 transition flex items-center gap-2 ${
                  activeTab === 'POS' 
                    ? 'border-status-emerald text-status-emerald'
                    : 'border-transparent text-gray-500 hover:text-gray-300'
                }`}
              >
                <FileText size={16} /> Purchase Orders ({purchaseOrders.length})
              </button>
              <button
                onClick={() => setActiveTab('PAYMENTS')}
                className={`pb-3 px-6 font-bold text-sm tracking-wider uppercase border-b-2 transition flex items-center gap-2 ${
                  activeTab === 'PAYMENTS' 
                    ? 'border-status-emerald text-status-emerald'
                    : 'border-transparent text-gray-500 hover:text-gray-300'
                }`}
              >
                <History size={16} /> Payment Ledger ({paymentHistory.length})
              </button>
              <button
                onClick={() => setActiveTab('ORDERS')}
                className={`pb-3 px-6 font-bold text-sm tracking-wider uppercase border-b-2 transition flex items-center gap-2 ${
                  activeTab === 'ORDERS' 
                    ? 'border-status-emerald text-status-emerald'
                    : 'border-transparent text-gray-500 hover:text-gray-300'
                }`}
              >
                <FileSpreadsheet size={16} /> Order Entries ({orderEntriesHistory.length})
              </button>
            </div>

            {/* Tab Body: Vendors */}
            {activeTab === 'VENDORS' && (
              <div className="flex-1 flex flex-col overflow-hidden animate-in fade-in duration-200">
                {/* Search Bar */}
                <div className="relative mb-5 flex-shrink-0">
                  <input
                    type="text"
                    placeholder="Search vendors by name or category..."
                    value={searchQuery}
                    onChange={(e) => setSearchQuery(e.target.value)}
                    className="w-full pl-12 pr-4 py-3.5 glass-input rounded-xl"
                  />
                  <Search className="absolute left-4 top-1/2 -translate-y-1/2 text-content-primary" size={20} />
                </div>

                {/* Vendors Table */}
                <div className="flex-1 overflow-y-auto pr-2 scrollbar-thin scrollbar-thumb-white/10 scrollbar-track-transparent">
                  {filteredVendors.length === 0 ? (
                    <div className="h-full flex flex-col justify-center items-center text-gray-500 py-16">
                      <Truck size={64} className="text-white/10 mb-3" />
                      <p className="font-bold">No suppliers registered.</p>
                      <p className="text-xs text-gray-600 mt-1">Click "Add Vendor" above to register wholesale companies.</p>
                    </div>
                  ) : (
                    <table className="w-full text-left border-collapse">
                      <thead>
                        <tr className="border-b border-white/5 text-content-primary font-bold text-sm tracking-wider uppercase">
                          <th className="py-4 px-4">Vendor Company</th>
                          <th className="py-4 px-4">Wholesale Category</th>
                          <th className="py-4 px-4">Contact & Support</th>
                          <th className="py-4 px-4 text-right">Actions</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-white/5">
                        {filteredVendors.map(v => (
                          <tr key={v.id} className="hover:bg-white/5 transition-colors group">
                            <td className="py-4 px-4">
                              <div className="font-extrabold text-white">{v.name}</div>
                              <div className="text-xs text-content-primary/70">ID: #{v.id}</div>
                            </td>
                            <td className="py-4 px-4">
                              <span className="inline-flex items-center px-3 py-1 bg-white/10 border border-white/25 text-content-primary rounded-full font-bold text-xs">
                                {v.category || 'General'}
                              </span>
                            </td>
                            <td className="py-4 px-4">
                              <span className="text-gray-300 text-sm font-semibold">{v.contact || 'No contact registered'}</span>
                            </td>
                            <td className="py-4 px-4 text-right">
                              <div className="flex justify-end gap-2 opacity-80 group-hover:opacity-100 transition-opacity">
                                <button
                                  onClick={() => handleOpenEditVendor(v)}
                                  className="p-2 text-content-primary bg-white/10 border border-white/20 rounded-lg hover:bg-white/20 transition-colors"
                                >
                                  <Edit2 size={16} />
                                </button>
                                <button
                                  onClick={() => setPendingDeleteVendorId(v.id)}
                                  className="p-2 text-status-coral bg-status-coral/10 border border-status-coral/20 rounded-lg hover:bg-status-coral/20 transition-colors"
                                >
                                  <Trash2 size={16} />
                                </button>
                              </div>
                            </td>
                          </tr>
                        ))}
                      </tbody>
                    </table>
                  )}
                </div>
              </div>
            )}

            {/* Tab Body: Purchase Orders */}
            {activeTab === 'POS' && (
              <div className="flex-1 overflow-y-auto pr-2 scrollbar-thin animate-in fade-in duration-200">
                {purchaseOrders.length === 0 ? (
                  <div className="h-full flex flex-col justify-center items-center text-gray-500 py-20">
                    <FileText size={64} className="text-white/10 mb-3" />
                    <p className="font-bold">No purchase orders created.</p>
                    <p className="text-xs text-gray-600 mt-1">Click "Create PO" to log restocking orders from suppliers.</p>
                  </div>
                ) : (
                  <div className="grid grid-cols-1 md:grid-cols-2 gap-4 pb-8">
                    {purchaseOrders.map(po => {
                      const paid = po.paid_amount || 0;
                      const remaining = Math.max(0, po.total_cost - paid);
                      const isPaid = paid >= po.total_cost && po.total_cost > 0;
                      const isPartial = paid > 0 && paid < po.total_cost;

                      return (
                        <div key={po.id} className="glass-panel p-5 rounded-2xl border-white/5 hover:border-white/10 flex flex-col relative overflow-hidden group">
                          
                          {/* PO Status Header */}
                          <div className="flex justify-between items-start mb-3">
                            <div>
                              <div className="text-xs text-gray-400 font-bold uppercase tracking-widest">Order ID: #{po.id}</div>
                              <h3 className="font-extrabold text-white text-lg mt-0.5">{po.vendor_name}</h3>
                            </div>
                            
                            <div className="flex items-center gap-2">
                              {/* Stock Delivery Status */}
                              <span className={`px-2.5 py-1 rounded-full text-[10px] font-black uppercase tracking-wider border ${
                                po.status === 'Received'
                                  ? 'bg-white/10 text-status-emerald border-status-emerald/30'
                                  : po.status === 'Cancelled'
                                  ? 'bg-status-coral/10 text-status-coral border-status-coral/30'
                                  : 'bg-yellow-500/10 text-yellow-400 border-yellow-500/30 animate-pulse'
                              }`}>
                                {po.status}
                              </span>

                              {/* Payment Status Pill */}
                              <span className={`px-2.5 py-1 rounded-full text-[10px] font-black uppercase tracking-wider border ${
                                isPaid 
                                  ? 'bg-status-emerald/10 text-status-emerald border-status-emerald/30'
                                  : isPartial
                                  ? 'bg-cyan-500/10 text-cyan-300 border-cyan-500/30'
                                  : 'bg-orange-500/10 text-orange-400 border-orange-500/30'
                              }`}>
                                {isPaid ? 'Paid' : isPartial ? 'Partial' : 'Unpaid'}
                              </span>

                              {(() => {
                                const createdTime = new Date(po.timestamp.replace(' ', 'T')).getTime();
                                const diffMins = (Date.now() - createdTime) / (1000 * 60);
                                const isEditable = diffMins <= 30;
                                const remainingMins = Math.max(0, Math.ceil(30 - diffMins));

                                if (isEditable) {
                                  return (
                                    <button
                                      onClick={() => setPendingDeletePoId(po.id)}
                                      className="px-2 py-1 text-[10px] font-bold bg-status-coral/10 hover:bg-status-coral/20 text-status-coral border border-status-coral/20 rounded-lg transition-colors flex items-center gap-1 ml-1"
                                      title={`Created ${Math.floor(diffMins)}m ago. Allowed to remove within 30 mins.`}
                                    >
                                      <Trash2 size={12} />
                                      <span>Undo ({remainingMins}m left)</span>
                                    </button>
                                  );
                                } else {
                                  return (
                                    <span 
                                      className="px-2 py-0.5 text-[9px] font-black uppercase tracking-wider bg-white/5 text-gray-400 border border-white/10 rounded-lg ml-1"
                                      title="Created over 30 minutes ago. This purchase order record is locked and permanent."
                                    >
                                      🔒 Permanent
                                    </span>
                                  );
                                }
                              })()}
                            </div>
                          </div>

                          {/* Financials & Balance Box */}
                          <div className="p-3.5 bg-black/40 rounded-xl border border-white/5 mb-3">
                            <div className="flex justify-between items-center mb-1.5 text-xs">
                              <span className="text-gray-400 font-bold uppercase text-[10px] tracking-wider">Total Bill:</span>
                              <span className="font-extrabold text-white">Rs. {po.total_cost.toLocaleString()}</span>
                            </div>
                            <div className="flex justify-between items-center mb-1.5 text-xs">
                              <span className="text-gray-400 font-bold uppercase text-[10px] tracking-wider">Paid Amount:</span>
                              <span className="font-extrabold text-status-emerald">Rs. {paid.toLocaleString()}</span>
                            </div>
                            <div className="flex justify-between items-center pt-1.5 border-t border-white/5 text-xs">
                              <span className="text-gray-300 font-bold uppercase text-[10px] tracking-wider">Remaining Balance:</span>
                              <span className={`font-black ${remaining > 0 ? 'text-orange-400' : 'text-status-emerald'}`}>
                                Rs. {remaining.toLocaleString()}
                              </span>
                            </div>

                            {/* Progress bar */}
                            {po.total_cost > 0 && (
                              <div className="w-full bg-white/5 h-1.5 rounded-full overflow-hidden mt-2.5">
                                <div 
                                  className={`h-full ${isPaid ? 'bg-status-emerald' : 'bg-gradient-to-r from-emerald-400 to-cyan-400'}`}
                                  style={{ width: `${Math.min(100, (paid / po.total_cost) * 100)}%` }}
                                ></div>
                              </div>
                            )}
                          </div>

                          {/* List items briefly or show order notes */}
                          {po.notes && (
                            <div className="mb-3 px-3 py-2 bg-white/5 rounded-xl border border-white/5 text-[11px] text-gray-300 italic">
                              "{po.notes}"
                            </div>
                          )}

                          {po.items && po.items.length > 0 ? (
                            <div className="mb-4 text-[11px] text-gray-400 max-h-20 overflow-y-auto space-y-1 scrollbar-none pr-1">
                              {po.items.map(item => (
                                <div key={item.id} className="flex justify-between border-b border-white/5 pb-1">
                                  <span className="truncate pr-2">{item.product_name}</span>
                                  <span className="font-bold text-gray-300">x{item.qty}</span>
                                </div>
                              ))}
                            </div>
                          ) : (
                            <div className="mb-4 text-[11px] text-gray-500 italic">
                              Lump-sum vendor order (no line item tracking).
                            </div>
                          )}

                          {/* Actions: Pay, Receive & View Statement */}
                          <div className="mt-auto pt-2 flex flex-col gap-2">
                            <div className="flex gap-2">
                              {remaining > 0 && (
                                <button
                                  onClick={() => handleOpenPaymentModal(po)}
                                  className="flex-1 py-2.5 bg-status-emerald/20 hover:bg-status-emerald/30 text-status-emerald border border-status-emerald/40 rounded-xl font-bold text-xs tracking-wider uppercase transition flex justify-center items-center gap-1.5 shadow-[0_0_12px_rgba(16,185,129,0.1)] cursor-pointer active:scale-95"
                                >
                                  <CreditCard size={14} /> Pay Vendor
                                </button>
                              )}

                              {po.status === 'Pending' && (
                                <button
                                  onClick={() => setPendingReceivePoId(po.id)}
                                  className="flex-1 py-2.5 bg-yellow-500/20 hover:bg-yellow-500/30 text-yellow-300 border border-yellow-500/40 rounded-xl font-bold text-xs tracking-wider uppercase transition flex justify-center items-center gap-1.5 shadow-[0_0_12px_rgba(234,179,8,0.1)] cursor-pointer active:scale-95"
                                >
                                  <CheckCircle size={14} /> Receive Stock
                                </button>
                              )}
                            </div>

                            <button
                              onClick={() => setSelectedPOForDetails(po)}
                              className="w-full py-2 bg-white/5 hover:bg-white/10 text-gray-300 hover:text-white border border-white/10 rounded-xl font-bold text-xs tracking-wider uppercase transition flex justify-center items-center gap-1.5 cursor-pointer"
                            >
                              <Eye size={13} /> View Complete Vendor Statement
                            </button>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>
            )}

            {/* Tab Body: Payment History Ledger */}
            {activeTab === 'PAYMENTS' && (
              <div className="flex-1 overflow-y-auto pr-2 scrollbar-thin animate-in fade-in duration-200">
                {paymentHistory.length === 0 ? (
                  <div className="h-full flex flex-col justify-center items-center text-gray-500 py-20">
                    <History size={64} className="text-white/10 mb-3" />
                    <p className="font-bold">No vendor payments recorded yet.</p>
                    <p className="text-xs text-gray-600 mt-1">Make full or partial payments on purchase orders to view the transaction audit ledger.</p>
                  </div>
                ) : (
                  <div className="glass-panel rounded-2xl border-white/5 overflow-hidden">
                    <table className="w-full text-left border-collapse">
                      <thead>
                        <tr className="border-b border-white/5 text-gray-400 font-bold text-xs tracking-wider uppercase bg-white/5">
                          <th className="py-4 px-5">Date & Time</th>
                          <th className="py-4 px-4">Vendor</th>
                          <th className="py-4 px-4">PO Ref</th>
                          <th className="py-4 px-4">Payment Method</th>
                          <th className="py-4 px-4">Notes</th>
                          <th className="py-4 px-5 text-right">Amount Paid</th>
                          <th className="py-4 px-4 text-center">Action (30m Grace)</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-white/5 text-sm">
                        {paymentHistory.map(pay => {
                          const createdTime = new Date(pay.timestamp.replace(' ', 'T')).getTime();
                          const diffMins = (Date.now() - createdTime) / (1000 * 60);
                          const isEditable = diffMins <= 30;
                          const remainingMins = Math.max(0, Math.ceil(30 - diffMins));

                          return (
                            <tr key={pay.id} className="hover:bg-white/5 transition-colors">
                              <td className="py-4 px-5 text-xs text-gray-400 flex items-center gap-1.5">
                                <Clock size={13} className="text-gray-500" />
                                {new Date(pay.timestamp).toLocaleString()}
                              </td>
                              <td className="py-4 px-4 font-bold text-white">
                                {pay.vendor_name}
                              </td>
                              <td className="py-4 px-4">
                                <span className="px-2.5 py-1 bg-white/5 border border-white/10 rounded-lg text-xs font-mono font-bold text-cyan-300">
                                  #{pay.po_id}
                                </span>
                              </td>
                              <td className="py-4 px-4">
                                <span className="inline-flex items-center gap-1 px-2.5 py-1 bg-white/10 rounded-full text-xs font-bold text-gray-300">
                                  <CreditCard size={12} /> {displayPaymentMethod(pay.payment_method)}
                                </span>
                              </td>
                              <td className="py-4 px-4 text-xs text-gray-400 italic">
                                <div>{pay.notes || '—'}</div>
                                {pay.receipt_url && (
                                  <button
                                    type="button"
                                    onClick={() => setViewingReceipt({
                                      url: pay.receipt_url!,
                                      title: `Payment Installment #${pay.id} Receipt`,
                                      subtitle: `Vendor: ${pay.vendor_name} • Paid: Rs. ${pay.amount.toLocaleString()} via ${displayPaymentMethod(pay.payment_method)}`
                                    })}
                                    className="mt-1 inline-flex items-center gap-1 px-2 py-0.5 bg-status-emerald/20 hover:bg-status-emerald/30 text-status-emerald border border-status-emerald/40 rounded-full text-[10px] font-bold transition cursor-pointer"
                                  >
                                    <ImageIcon size={10} /> View Slip
                                  </button>
                                )}
                              </td>
                              <td className="py-4 px-5 text-right font-extrabold text-status-emerald text-base">
                                Rs. {pay.amount.toLocaleString(undefined, { minimumFractionDigits: 2 })}
                              </td>
                              <td className="py-4 px-4 text-center">
                                {isEditable ? (
                                  <div className="flex items-center justify-center gap-1.5">
                                    <button
                                      onClick={() => handleOpenEditPaymentModal(pay)}
                                      className="p-1.5 px-2 bg-white/10 hover:bg-white/20 text-cyan-300 rounded-lg text-[10px] font-bold flex items-center gap-1 transition cursor-pointer"
                                      title={`Edit payment (${remainingMins}m remaining)`}
                                    >
                                      <Edit2 size={12} /> Edit
                                    </button>
                                    <button
                                      onClick={() => setPendingDeletePaymentId(pay.id)}
                                      className="p-1.5 px-2 bg-status-coral/10 hover:bg-status-coral/20 text-status-coral rounded-lg text-[10px] font-bold flex items-center gap-1 transition cursor-pointer"
                                      title={`Undo payment (${remainingMins}m remaining)`}
                                    >
                                      <Trash2 size={12} /> Undo
                                    </button>
                                  </div>
                                ) : (
                                  <span className="px-2 py-0.5 text-[9px] font-black uppercase tracking-wider bg-white/5 text-gray-400 border border-white/10 rounded-lg">
                                    🔒 Permanent
                                  </span>
                                )}
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            )}

            {/* Tab Body: Order Entries Ledger */}
            {activeTab === 'ORDERS' && (
              <div className="flex-1 overflow-y-auto pr-2 scrollbar-thin animate-in fade-in duration-200">
                {orderEntriesHistory.length === 0 ? (
                  <div className="h-full flex flex-col justify-center items-center text-gray-500 py-20">
                    <FileSpreadsheet size={64} className="text-white/10 mb-3" />
                    <p className="font-bold">No individual order entries recorded yet.</p>
                    <p className="text-xs text-gray-600 mt-1">Every time you create or add to a vendor's purchase order, the itemized invoice entry is logged here.</p>
                  </div>
                ) : (
                  <div className="glass-panel rounded-2xl border-white/5 overflow-hidden">
                    <table className="w-full text-left border-collapse">
                      <thead>
                        <tr className="border-b border-white/5 text-gray-400 font-bold text-xs tracking-wider uppercase bg-white/5">
                          <th className="py-4 px-5">Order Date & Time</th>
                          <th className="py-4 px-4">Vendor</th>
                          <th className="py-4 px-4">PO Ref</th>
                          <th className="py-4 px-4">Order Notes / Invoice Ref</th>
                          <th className="py-4 px-5 text-right">Order Amount</th>
                          <th className="py-4 px-4 text-center">Action (30m Grace)</th>
                        </tr>
                      </thead>
                      <tbody className="divide-y divide-white/5 text-sm">
                        {orderEntriesHistory.map(entry => {
                          const createdTime = new Date(entry.timestamp.replace(' ', 'T')).getTime();
                          const diffMins = (Date.now() - createdTime) / (1000 * 60);
                          const isEditable = diffMins <= 30;
                          const remainingMins = Math.max(0, Math.ceil(30 - diffMins));

                          return (
                            <tr key={entry.id} className="hover:bg-white/5 transition-colors">
                              <td className="py-4 px-5 text-xs text-gray-400 flex items-center gap-1.5">
                                <Calendar size={13} className="text-gray-500" />
                                {new Date(entry.timestamp).toLocaleString()}
                              </td>
                              <td className="py-4 px-4 font-bold text-white">
                                {entry.vendor_name}
                              </td>
                              <td className="py-4 px-4">
                                <span className="px-2.5 py-1 bg-white/5 border border-white/10 rounded-lg text-xs font-mono font-bold text-cyan-300">
                                  #{entry.po_id}
                                </span>
                              </td>
                              <td className="py-4 px-4 text-xs text-gray-300">
                                <div>{entry.notes || 'Lump-sum stock delivery'}</div>
                                {entry.bill_url && (
                                  <button
                                    type="button"
                                    onClick={() => setViewingReceipt({
                                      url: entry.bill_url!,
                                      title: `Order Entry #${entry.id} Bill Receipt`,
                                      subtitle: `Vendor: ${entry.vendor_name} • Amount: Rs. ${entry.amount.toLocaleString()}`
                                    })}
                                    className="mt-1 inline-flex items-center gap-1 px-2 py-0.5 bg-cyan-500/20 hover:bg-cyan-500/30 text-cyan-300 border border-cyan-500/40 rounded-full text-[10px] font-bold transition cursor-pointer"
                                  >
                                    <ImageIcon size={10} /> View Bill Photo
                                  </button>
                                )}
                              </td>
                              <td className="py-4 px-5 text-right font-extrabold text-white text-base">
                                Rs. {entry.amount.toLocaleString(undefined, { minimumFractionDigits: 2 })}
                              </td>
                              <td className="py-4 px-4 text-center">
                                {isEditable ? (
                                  <div className="flex items-center justify-center gap-1.5">
                                    <button
                                      onClick={() => handleOpenEditOrderEntryModal(entry)}
                                      className="p-1.5 px-2 bg-white/10 hover:bg-white/20 text-cyan-300 rounded-lg text-[10px] font-bold flex items-center gap-1 transition"
                                      title={`Edit invoice amount/notes (${remainingMins}m remaining)`}
                                    >
                                      <Edit2 size={12} /> Edit
                                    </button>
                                    <button
                                      onClick={() => setPendingDeleteOrderEntryId(entry.id)}
                                      className="p-1.5 px-2 bg-status-coral/10 hover:bg-status-coral/20 text-status-coral rounded-lg text-[10px] font-bold flex items-center gap-1 transition"
                                      title={`Undo invoice entry (${remainingMins}m remaining)`}
                                    >
                                      <Trash2 size={12} /> Undo
                                    </button>
                                  </div>
                                ) : (
                                  <span className="px-2 py-0.5 text-[9px] font-black uppercase tracking-wider bg-white/5 text-gray-400 border border-white/10 rounded-lg">
                                    🔒 Permanent
                                  </span>
                                )}
                              </td>
                            </tr>
                          );
                        })}
                      </tbody>
                    </table>
                  </div>
                )}
              </div>
            )}

          </div>
        )}

      </div>

      {/* Modal: Vendor Add / Edit */}
      {isVendorModalOpen && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/70 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-md p-6 md:p-8 rounded-3xl border border-white/10 animate-in zoom-in-95 duration-300 relative shadow-2xl">
            <h3 className="text-2xl font-bold text-white mb-4 flex items-center gap-2.5">
              <Truck className="text-status-emerald" />
              {editingVendor ? 'Edit Vendor Profile' : 'Register New Vendor'}
            </h3>

            {error && (
              <div className="mb-4 p-3 bg-status-coral/10 border border-status-coral/20 text-status-coral rounded-xl text-xs">
                {error}
              </div>
            )}

            <form onSubmit={handleSaveVendor} className="space-y-4">
              <div>
                <label className="text-xs font-bold text-gray-300 uppercase tracking-wider block mb-1">Company / Vendor Name *</label>
                <input
                  type="text"
                  required
                  value={vendorName}
                  onChange={(e) => setVendorName(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. National Foods Ltd"
                  autoFocus
                />
              </div>

              <div>
                <label className="text-xs font-bold text-gray-300 uppercase tracking-wider block mb-1">Wholesale Category *</label>
                <input
                  type="text"
                  required
                  value={vendorCategory}
                  onChange={(e) => setVendorCategory(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. Groceries, Drinks, Snacks, Dairy"
                />
              </div>

              <div>
                <label className="text-xs font-bold text-gray-300 uppercase tracking-wider block mb-1">Contact Phone / Email (Optional)</label>
                <input
                  type="text"
                  value={vendorContact}
                  onChange={(e) => setVendorContact(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. 0300-1234567 or sales@vendor.com"
                />
              </div>

              <div className="flex justify-end gap-3 pt-4 border-t border-white/5">
                <button
                  type="button"
                  onClick={() => setIsVendorModalOpen(false)}
                  className="px-5 py-2.5 glass-button rounded-xl font-bold text-xs text-gray-400 hover:text-white"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-6 py-2.5 bg-gradient-to-r from-neutral-200 to-emerald-600 hover:from-white hover:to-emerald-500 text-black font-extrabold rounded-xl text-xs uppercase tracking-wider shadow-lg cursor-pointer active:scale-95"
                >
                  {editingVendor ? 'Save Changes' : 'Register Vendor'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal: Pay Vendor (Partial / Full Payment) */}
      {isPaymentModalOpen && selectedPOForPayment && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-md p-6 md:p-8 rounded-3xl border border-white/10 animate-in zoom-in-95 duration-300 relative shadow-2xl">
            <h3 className="text-2xl font-bold text-white mb-2 flex items-center gap-2.5">
              <CreditCard className="text-status-emerald" />
              {editingPayment ? 'Edit Payment Installment' : 'Pay Vendor'}
            </h3>
            <p className="text-xs text-gray-400 mb-5">
              {editingPayment 
                ? `Update payment details for PO #${selectedPOForPayment.id}. (Allowed within 30-min window)`
                : `Record full or partial payment for ${selectedPOForPayment.vendor_name} (PO #${selectedPOForPayment.id}).`
              }
            </p>

            {/* Financial Status Summary */}
            <div className="p-4 bg-black/40 rounded-2xl border border-white/5 mb-5 space-y-1.5 text-xs">
              <div className="flex justify-between">
                <span className="text-gray-400">Total Order Amount:</span>
                <span className="font-extrabold text-white">Rs. {selectedPOForPayment.total_cost.toLocaleString()}</span>
              </div>
              <div className="flex justify-between">
                <span className="text-gray-400">Already Paid:</span>
                <span className="font-extrabold text-status-emerald">Rs. {(selectedPOForPayment.paid_amount || 0).toLocaleString()}</span>
              </div>
              <div className="flex justify-between pt-1.5 border-t border-white/5">
                <span className="text-gray-200 font-bold">Remaining Due Balance:</span>
                <span className="font-black text-orange-400 text-sm">
                  Rs. {Math.max(0, selectedPOForPayment.total_cost - (selectedPOForPayment.paid_amount || 0)).toLocaleString()}
                </span>
              </div>
            </div>

            <form onSubmit={handleSavePayment} className="space-y-4">
              <div>
                <label className="text-xs font-bold text-status-emerald uppercase tracking-wider block mb-1.5">
                  Payment Amount (Rs.) *
                </label>
                <input
                  type="number"
                  step="0.01"
                  min="0.01"
                  required
                  value={payAmount}
                  onChange={(e) => setPayAmount(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-status-emerald font-bold text-base"
                  placeholder="Enter amount to pay..."
                  autoFocus
                />
                {/* Overpayment warning (v2.7.5, warning only — the
                    cap itself is a held decision): when editing, the
                    payment being edited is already inside
                    paid_amount, so it is added back to the due. */}
                {(() => {
                  const entered = parseFloat(payAmount);
                  if (Number.isNaN(entered) || entered <= 0) return null;
                  const due =
                    selectedPOForPayment.total_cost -
                    (selectedPOForPayment.paid_amount || 0) +
                    (editingPayment ? editingPayment.amount : 0);
                  if (entered <= due) return null;
                  return (
                    <p className="text-[11px] text-status-coral font-semibold mt-1.5">
                      This is Rs. {(entered - due).toLocaleString()} more than the remaining due (Rs. {Math.max(0, due).toLocaleString()}). Check the amount before saving.
                    </p>
                  );
                })()}
              </div>

              <div>
                <label className="text-xs font-bold text-gray-300 uppercase tracking-wider block mb-1.5">
                  Payment Method
                </label>
                <select
                  value={payMethod}
                  onChange={(e) => setPayMethod(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-white font-bold text-sm bg-canvas-card"
                >
                  <option value="Cash" className="bg-canvas-card text-white">Cash — today's sale cash</option>
                  <option value="Bank Transfer" className="bg-canvas-card text-white">Bank Transfer / Online</option>
                  <option value="Cheque" className="bg-canvas-card text-white">Cheque</option>
                  <option value="JazzCash / EasyPaisa" className="bg-canvas-card text-white">JazzCash / EasyPaisa</option>
                </select>
                <p className="text-[11px] text-gray-400 mt-1.5">
                  {payMethod === 'Cash'
                    ? (payCashSource === 'saved'
                      ? "Cash from previous days: deducts from the Cash Pool on the entry date — it never shifts into day−1."
                      : "Paid from today's sale cash: today's Daily Cash is reduced at once.")
                    : 'Online / bank / wallet payments never touch the drawer.'}
                </p>
              </div>

              {/* v2.7.96: a cash vendor payment asks its source —
                  today's cash or yesterday's (saved) cash — before
                  saving. Non-cash methods hide the selector. */}
              {payMethod === 'Cash' && (
                <div>
                  <CashSourceSelector value={payCashSource} onChange={setPayCashSource} />
                </div>
              )}

              <div>
                <label className="text-xs font-bold text-gray-300 uppercase tracking-wider block mb-1.5">
                  Payment Notes / Reference (Optional)
                </label>
                <input
                  type="text"
                  value={payNotes}
                  onChange={(e) => setPayNotes(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. Paid in cash, cheque #5012..."
                />
              </div>

              <div>
                <label className="text-xs font-bold text-status-emerald uppercase tracking-wider block mb-1.5 flex items-center gap-1.5">
                  <Paperclip size={13} />
                  Attach Payment Receipt / Slip / Cheque (Optional)
                </label>
                {payReceiptImage ? (
                  <div className="flex items-center gap-3 p-2.5 bg-white/5 border border-status-emerald/30 rounded-xl">
                    <img 
                      src={payReceiptImage} 
                      alt="Receipt preview" 
                      className="w-12 h-10 object-cover rounded-lg border border-white/10 cursor-pointer hover:opacity-80 transition"
                      onClick={() => setViewingReceipt({ url: payReceiptImage, title: "Vendor Payment Receipt", subtitle: `PO #${selectedPOForPayment.id} • Rs. ${payAmount}` })}
                      title="Click to zoom / view full receipt"
                    />
                    <div className="flex-1 min-w-0">
                      <span className="text-xs text-status-emerald font-bold block truncate">Receipt Slip Attached</span>
                      <button
                        type="button"
                        onClick={() => setViewingReceipt({ url: payReceiptImage, title: "Vendor Payment Receipt", subtitle: `PO #${selectedPOForPayment.id} • Rs. ${payAmount}` })}
                        className="text-[10px] text-gray-400 hover:text-white underline cursor-pointer"
                      >
                        Preview Full Slip
                      </button>
                    </div>
                    <button
                      type="button"
                      onClick={() => setPayReceiptImage('')}
                      className="p-1 text-status-coral hover:text-status-coral hover:bg-status-coral/10 rounded-lg transition"
                      title="Remove attached receipt"
                    >
                      <X size={16} />
                    </button>
                  </div>
                ) : (
                  <label className="flex items-center justify-center gap-2 p-3 bg-white/5 hover:bg-white/10 border border-dashed border-white/20 hover:border-status-emerald/50 rounded-xl cursor-pointer transition text-xs text-gray-400 hover:text-status-emerald">
                    <Upload size={14} />
                    <span className="font-bold">Upload Payment Slip / Receipt</span>
                    <input 
                      type="file" 
                      accept="image/*" 
                      className="hidden" 
                      onChange={(e) => {
                        const file = e.target.files?.[0];
                        if (file) handleProcessImageFile(file, setPayReceiptImage);
                      }}
                    />
                  </label>
                )}
              </div>

              <div className="flex justify-end gap-3 pt-4 border-t border-white/5">
                <button
                  type="button"
                  onClick={() => {
                    setIsPaymentModalOpen(false);
                    setEditingPayment(null);
                    setPayReceiptImage('');
                  }}
                  className="px-5 py-2.5 glass-button rounded-xl font-bold text-xs text-gray-400 hover:text-white"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-6 py-2.5 bg-gradient-to-r from-neutral-200 to-emerald-600 hover:from-white hover:to-emerald-500 text-black font-extrabold rounded-xl text-xs uppercase tracking-wider shadow-lg cursor-pointer active:scale-95"
                >
                  {editingPayment ? 'Save Payment' : 'Confirm Payment'}
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal: Edit Order Delivery Entry */}
      {isEditOrderEntryModalOpen && editingOrderEntry && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/75 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-md p-6 md:p-8 rounded-3xl border border-white/10 animate-in zoom-in-95 duration-300 relative shadow-2xl">
            <h3 className="text-2xl font-bold text-white mb-2 flex items-center gap-2.5">
              <Truck className="text-cyan-400" />
              Edit Order Delivery #{editingOrderEntry.id}
            </h3>
            <p className="text-xs text-gray-400 mb-5">
              Update delivery amount or notes within the 30-minute grace window.
            </p>

            <form onSubmit={handleSaveOrderEntry} className="space-y-4">
              <div>
                <label className="text-xs font-bold text-cyan-400 uppercase tracking-wider block mb-1.5">
                  Order Delivery Amount (Rs.) *
                </label>
                <input
                  type="number"
                  step="0.01"
                  min="0.01"
                  required
                  value={editOrderAmount}
                  onChange={(e) => setEditOrderAmount(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-cyan-400 font-bold text-base"
                  placeholder="Enter order amount..."
                  autoFocus
                />
              </div>

              <div>
                <label className="text-xs font-bold text-gray-300 uppercase tracking-wider block mb-1.5">
                  Delivery Notes / Invoice Ref (Optional)
                </label>
                <input
                  type="text"
                  value={editOrderNotes}
                  onChange={(e) => setEditOrderNotes(e.target.value)}
                  className="w-full px-4 py-3 glass-input rounded-xl text-sm"
                  placeholder="e.g. Batch #2 restock delivery"
                />
              </div>

              <div>
                <label className="text-xs font-bold text-cyan-400 uppercase tracking-wider block mb-1.5 flex items-center gap-1.5">
                  <Paperclip size={13} />
                  Attach Bill / Invoice Photo (Optional)
                </label>
                {editOrderBillImage ? (
                  <div className="flex items-center gap-3 p-2.5 bg-white/5 border border-cyan-500/30 rounded-xl">
                    <img 
                      src={editOrderBillImage} 
                      alt="Bill preview" 
                      className="w-12 h-10 object-cover rounded-lg border border-white/10 cursor-pointer hover:opacity-80 transition"
                      onClick={() => setViewingReceipt({ url: editOrderBillImage, title: `Order Delivery #${editingOrderEntry.id} Bill`, subtitle: `Amount: Rs. ${editOrderAmount}` })}
                      title="Click to zoom / view full receipt"
                    />
                    <div className="flex-1 min-w-0">
                      <span className="text-xs text-cyan-300 font-bold block truncate">Bill Photo Attached</span>
                      <button
                        type="button"
                        onClick={() => setViewingReceipt({ url: editOrderBillImage, title: `Order Delivery #${editingOrderEntry.id} Bill`, subtitle: `Amount: Rs. ${editOrderAmount}` })}
                        className="text-[10px] text-gray-400 hover:text-white underline cursor-pointer"
                      >
                        Preview Full Bill
                      </button>
                    </div>
                    <button
                      type="button"
                      onClick={() => setEditOrderBillImage('')}
                      className="p-1 text-status-coral hover:text-status-coral hover:bg-status-coral/10 rounded-lg transition"
                      title="Remove attached bill"
                    >
                      <X size={16} />
                    </button>
                  </div>
                ) : (
                  <label className="flex items-center justify-center gap-2 p-3 bg-white/5 hover:bg-white/10 border border-dashed border-white/20 hover:border-cyan-400/50 rounded-xl cursor-pointer transition text-xs text-gray-400 hover:text-cyan-300">
                    <Upload size={14} />
                    <span className="font-bold">Upload Bill / Invoice Photo</span>
                    <input 
                      type="file" 
                      accept="image/*" 
                      className="hidden" 
                      onChange={(e) => {
                        const file = e.target.files?.[0];
                        if (file) handleProcessImageFile(file, setEditOrderBillImage);
                      }}
                    />
                  </label>
                )}
              </div>

              <div className="flex justify-end gap-3 pt-4 border-t border-white/5">
                <button
                  type="button"
                  onClick={() => {
                    setIsEditOrderEntryModalOpen(false);
                    setEditingOrderEntry(null);
                    setEditOrderBillImage('');
                  }}
                  className="px-5 py-2.5 glass-button rounded-xl font-bold text-xs text-gray-400 hover:text-white"
                >
                  Cancel
                </button>
                <button
                  type="submit"
                  className="px-6 py-2.5 bg-gradient-to-r from-neutral-200 to-cyan-600 hover:from-white hover:to-cyan-500 text-black font-extrabold rounded-xl text-xs uppercase tracking-wider shadow-lg cursor-pointer active:scale-95"
                >
                  Save Order Entry
                </button>
              </div>
            </form>
          </div>
        </div>
      )}

      {/* Modal: Complete Vendor Statement & Audit Drill-Down */}
      {selectedPOForDetails && (
        <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/80 backdrop-blur-md animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-2xl max-h-[90vh] p-6 md:p-8 rounded-3xl border border-white/10 animate-in zoom-in-95 duration-300 relative shadow-2xl flex flex-col overflow-hidden">
            
            {/* Modal Header */}
            <div className="flex justify-between items-start mb-4 flex-shrink-0 pb-4 border-b border-white/5">
              <div>
                <span className="text-[10px] text-status-emerald font-bold uppercase tracking-widest block">Complete Financial Statement</span>
                <h3 className="text-2xl font-extrabold text-white mt-0.5">{selectedPOForDetails.vendor_name}</h3>
                <span className="text-xs text-gray-400">Account ID: #{selectedPOForDetails.id}</span>
              </div>
              <div className="flex items-center gap-2">
                <button
                  onClick={() => {
                    const vendorObj = vendors.find(v => v.id === selectedPOForDetails.vendor_id);
                    let cleanContact = (vendorObj?.contact || '').replace(/[^0-9]/g, '');
                    if (cleanContact.startsWith('0')) {
                      cleanContact = '92' + cleanContact.slice(1);
                    } else if (cleanContact.length === 10) {
                      cleanContact = '92' + cleanContact;
                    }

                    const todayStr = new Date().toLocaleDateString('en-PK', { dateStyle: 'medium' });
                    const billed = selectedPOForDetails.total_cost || 0;
                    const paid = selectedPOForDetails.paid_amount || 0;
                    const balance = Math.max(0, billed - paid);

                    let message = `🏪 *SS MART*\n`;
                    message += `📊 *OFFICIAL VENDOR ACCOUNT STATEMENT*\n`;
                    message += `──────────────────────\n`;
                    message += `🏢 *Vendor:* ${selectedPOForDetails.vendor_name}\n`;
                    message += `📱 *Contact:* ${vendorObj?.contact || 'N/A'}\n`;
                    message += `📅 *Date:* ${todayStr}\n`;
                    message += `──────────────────────\n`;
                    message += `📈 *Total Goods Billed:* Rs. ${billed.toLocaleString()}\n`;
                    message += `💳 *Total Amount Paid:* Rs. ${paid.toLocaleString()}\n`;
                    message += `🔴 *REMAINING BALANCE DUE:* Rs. ${balance.toLocaleString()}\n`;
                    message += `──────────────────────\n\n`;

                    if (selectedPOForDetails.order_entries && selectedPOForDetails.order_entries.length > 0) {
                      message += `📦 *Order Deliveries:*\n`;
                      selectedPOForDetails.order_entries.forEach((ord) => {
                        message += `• Entry #${ord.id}: Rs. ${ord.amount.toLocaleString()} (${new Date(ord.timestamp).toLocaleDateString()} - ${ord.notes || 'Restock'})\n`;
                      });
                      message += `\n`;
                    }

                    if (selectedPOForDetails.payments && selectedPOForDetails.payments.length > 0) {
                      message += `💰 *Payment Installments:*\n`;
                      selectedPOForDetails.payments.forEach((pay) => {
                        message += `• ${displayPaymentMethod(pay.payment_method)}: Rs. ${pay.amount.toLocaleString()} (${new Date(pay.timestamp).toLocaleDateString()})\n`;
                      });
                      message += `\n`;
                    }

                    message += `──────────────────────\n`;
                    message += `🙏 *Thank you for your partnership with SS Mart!*`;

                    // Attempt direct silent Meta Cloud API send first
                    window.api.sendWhatsAppMessage(cleanContact, message).then((res) => {
                      if (res.success) {
                        toast.success(`✅ WhatsApp Statement sent silently & automatically to ${selectedPOForDetails.vendor_name}!`);
                      } else {
                        const encoded = encodeURIComponent(message);
                        const waUrl = cleanContact 
                          ? `https://wa.me/${cleanContact}?text=${encoded}`
                          : `https://wa.me/?text=${encoded}`;
                        window.open(waUrl, '_blank');
                      }
                    }).catch(() => {
                      const encoded = encodeURIComponent(message);
                      const waUrl = cleanContact 
                        ? `https://wa.me/${cleanContact}?text=${encoded}`
                        : `https://wa.me/?text=${encoded}`;
                      window.open(waUrl, '_blank');
                    });
                  }}
                  className="px-3.5 py-2 bg-status-emerald hover:brightness-110 text-white rounded-xl font-bold text-xs flex items-center gap-1.5 shadow-[0_0_15px_rgba(16,185,129,0.4)] transition cursor-pointer active:scale-95"
                  title="Automate send complete ledger to Vendor on WhatsApp"
                >
                  <Send size={14} />
                  <span>WhatsApp Statement</span>
                </button>
                <button
                  onClick={() => setSelectedPOForDetails(null)}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer"
                >
                  ✕
                </button>
              </div>
            </div>

            {/* Financial Status Summary */}
            <div className="grid grid-cols-3 gap-3 p-4 bg-black/40 rounded-2xl border border-white/5 mb-6 flex-shrink-0">
              <div>
                <span className="text-[10px] text-gray-400 uppercase font-bold tracking-wider block">Total Billed</span>
                <span className="text-lg font-black text-white">Rs. {selectedPOForDetails.total_cost.toLocaleString()}</span>
              </div>
              <div>
                <span className="text-[10px] text-gray-400 uppercase font-bold tracking-wider block">Total Paid</span>
                <span className="text-lg font-black text-status-emerald">Rs. {(selectedPOForDetails.paid_amount || 0).toLocaleString()}</span>
              </div>
              <div>
                <span className="text-[10px] text-gray-400 uppercase font-bold tracking-wider block">Balance Due</span>
                <span className={`text-lg font-black ${Math.max(0, selectedPOForDetails.total_cost - (selectedPOForDetails.paid_amount || 0)) > 0 ? 'text-orange-400' : 'text-status-emerald'}`}>
                  Rs. {Math.max(0, selectedPOForDetails.total_cost - (selectedPOForDetails.paid_amount || 0)).toLocaleString()}
                </span>
              </div>
            </div>

            {/* Statement Split: Orders vs Payments */}
            <div className="flex-1 overflow-y-auto space-y-6 pr-2 scrollbar-thin">
              
              {/* 1. All Order Invoice Entries & Line Items */}
              <div>
                <h4 className="text-xs font-bold text-gray-300 uppercase tracking-wider mb-2.5 flex items-center gap-2">
                  <FileSpreadsheet size={15} className="text-cyan-400" />
                  Order / Invoice Deliveries ({selectedPOForDetails.order_entries?.length || (selectedPOForDetails.total_cost > 0 ? 1 : 0)})
                </h4>

                {selectedPOForDetails.order_entries && selectedPOForDetails.order_entries.length > 0 ? (
                  <div className="space-y-2">
                    {selectedPOForDetails.order_entries.map((entry, idx) => {
                      const createdTime = new Date(entry.timestamp.replace(' ', 'T')).getTime();
                      const diffMins = (Date.now() - createdTime) / (1000 * 60);
                      const isEditable = diffMins <= 30;
                      const remainingMins = Math.max(0, Math.ceil(30 - diffMins));

                      return (
                        <div key={entry.id || idx} className="p-3 bg-white/5 rounded-xl border border-white/5 flex justify-between items-center text-xs">
                          <div>
                            <div className="font-bold text-white flex items-center gap-2">
                              <span>Order Entry #{entry.id}</span>
                              <span className="text-[10px] text-gray-400">• {new Date(entry.timestamp).toLocaleString()}</span>
                              {entry.bill_url && (
                                <button
                                  type="button"
                                  onClick={() => setViewingReceipt({
                                    url: entry.bill_url!,
                                    title: `Order Entry #${entry.id} Bill Receipt`,
                                    subtitle: `Vendor: ${selectedPOForDetails.vendor_name} • Amount: Rs. ${entry.amount.toLocaleString()}`
                                  })}
                                  className="inline-flex items-center gap-1 px-2 py-0.5 bg-cyan-500/20 hover:bg-cyan-500/30 text-cyan-300 border border-cyan-500/40 rounded-full text-[10px] font-bold transition cursor-pointer"
                                  title="View attached bill receipt"
                                >
                                  <ImageIcon size={10} /> Bill Photo
                                </button>
                              )}
                            </div>
                            <div className="text-[11px] text-gray-400 mt-0.5">{entry.notes || 'Restock Order'}</div>
                          </div>
                          <div className="flex items-center gap-3">
                            <span className="font-extrabold text-white text-sm">Rs. {entry.amount.toLocaleString()}</span>
                            {isEditable ? (
                              <div className="flex items-center gap-1">
                                <button
                                  onClick={() => handleOpenEditOrderEntryModal(entry)}
                                  className="p-1 px-2 bg-white/10 hover:bg-white/20 text-cyan-300 rounded-lg text-[10px] font-bold transition cursor-pointer"
                                  title={`Edit (${remainingMins}m left)`}
                                >
                                  Edit
                                </button>
                                <button
                                  onClick={() => setPendingDeleteOrderEntryId(entry.id)}
                                  className="p-1 px-2 bg-status-coral/10 hover:bg-status-coral/20 text-status-coral rounded-lg text-[10px] font-bold transition cursor-pointer"
                                  title={`Remove (${remainingMins}m left)`}
                                >
                                  Undo
                                </button>
                              </div>
                            ) : (
                              <span className="text-[9px] font-bold text-gray-500 bg-black/40 px-1.5 py-0.5 rounded border border-white/5">
                                🔒 Permanent
                              </span>
                            )}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                ) : (
                  <div className="p-3.5 bg-white/5 rounded-xl border border-white/5 flex justify-between items-center text-xs">
                    <div>
                      <div className="font-bold text-white flex items-center gap-2">
                        <span>Initial Order #{selectedPOForDetails.id}</span>
                        <span className="text-[10px] text-gray-400">• {new Date(selectedPOForDetails.timestamp).toLocaleString()}</span>
                        {selectedPOForDetails.bill_url && (
                          <button
                            type="button"
                            onClick={() => setViewingReceipt({
                              url: selectedPOForDetails.bill_url!,
                              title: `Purchase Order #${selectedPOForDetails.id} Bill Receipt`,
                              subtitle: `Vendor: ${selectedPOForDetails.vendor_name} • Amount: Rs. ${selectedPOForDetails.total_cost.toLocaleString()}`
                            })}
                            className="inline-flex items-center gap-1 px-2 py-0.5 bg-cyan-500/20 hover:bg-cyan-500/30 text-cyan-300 border border-cyan-500/40 rounded-full text-[10px] font-bold transition cursor-pointer"
                            title="View attached bill receipt"
                          >
                            <ImageIcon size={10} /> Bill Photo
                          </button>
                        )}
                      </div>
                      <div className="text-[11px] text-gray-400 mt-0.5">{selectedPOForDetails.notes || 'Lump-sum stock order'}</div>
                    </div>
                    <span className="font-extrabold text-white text-sm">Rs. {selectedPOForDetails.total_cost.toLocaleString()}</span>
                  </div>
                )}

                {/* Show line items if any were catalogued */}
                {selectedPOForDetails.items && selectedPOForDetails.items.length > 0 && (
                  <div className="mt-3 p-3 bg-black/30 rounded-xl border border-white/5">
                    <span className="text-[10px] font-bold text-gray-400 uppercase tracking-wider block mb-2">Tracked Products ({selectedPOForDetails.items.length})</span>
                    <div className="space-y-1.5 max-h-32 overflow-y-auto scrollbar-none">
                      {selectedPOForDetails.items.map(item => {
                        // Phase 5 cost guard: match the item to the
                        // catalog product, highlight margin erosion in
                        // red, and offer the weighted-average cost
                        // update when the PO unit cost changed. For a
                        // Received PO the catalog stock already
                        // includes these units, so the average blends
                        // against the pre-receive stock.
                        const product = catalogProducts.find(p => p.id === item.product_id);
                        const offer = product == null ? null : buildCostGuardOffer({
                          product,
                          receivedQty: item.qty,
                          newUnitCost: item.cost_price,
                          oldStockOverride: selectedPOForDetails.status === 'Received'
                            ? Math.max(0, product.stock - item.qty)
                            : undefined,
                        });
                        // Red highlight mirrors the phone guard: with
                        // an offer, erosion is judged against the
                        // weighted cost that would be adopted; without
                        // one, against the PO unit cost itself.
                        const eroded = product != null && (offer != null
                          ? offer.eroded
                          : isMarginEroded(product.price, item.cost_price));
                        return (
                          <div key={item.id} className="border-b border-white/5 pb-1">
                            <div className="flex justify-between text-xs text-gray-300">
                              <span className={eroded ? 'text-red-400 font-bold' : undefined}>{item.product_name}</span>
                              <span className="font-bold">x{item.qty} (Rs. {(item.qty * item.cost_price).toLocaleString()})</span>
                            </div>
                            {product != null && eroded && (
                              <div className="text-[10px] text-red-400 font-bold mt-0.5">
                                Selling Rs. {product.price.toLocaleString()} is at or below the {offer != null ? `new weighted cost Rs. ${offer.weightedCost.toLocaleString()}` : `unit cost Rs. ${item.cost_price.toLocaleString()}`} — no margin left.
                              </div>
                            )}
                            {offer != null && (
                              <div className="flex items-center justify-between gap-2 mt-1">
                                <span className="text-[10px] text-gray-400">
                                  Cost Rs. {offer.oldCost.toLocaleString()} → weighted avg Rs. {offer.weightedCost.toLocaleString()}
                                </span>
                                <button
                                  type="button"
                                  onClick={() => setPendingCostUpdate({
                                    productId: offer.productId,
                                    productName: offer.productName,
                                    oldCost: offer.oldCost,
                                    newCost: offer.weightedCost,
                                    sellingPrice: product!.price,
                                  })}
                                  className="px-2 py-0.5 bg-teal-500/20 hover:bg-teal-500/30 text-teal-300 border border-teal-500/40 rounded-full text-[10px] font-bold transition cursor-pointer"
                                  title="Update catalog cost to the weighted average (selling price unchanged)"
                                >
                                  Update cost
                                </button>
                              </div>
                            )}
                          </div>
                        );
                      })}
                    </div>
                  </div>
                )}
              </div>

              {/* 2. All Payment Installments */}
              <div>
                <h4 className="text-xs font-bold text-gray-300 uppercase tracking-wider mb-2.5 flex items-center gap-2">
                  <CreditCard size={15} className="text-status-emerald" />
                  Payment Installments Recorded ({selectedPOForDetails.payments?.length || 0})
                </h4>

                {(!selectedPOForDetails.payments || selectedPOForDetails.payments.length === 0) ? (
                  <div className="p-4 bg-white/5 rounded-xl text-center text-xs text-gray-500 italic">
                    No payments logged yet for this vendor.
                  </div>
                ) : (
                  <div className="space-y-2">
                    {selectedPOForDetails.payments.map((pay, idx) => {
                      const createdTime = new Date(pay.timestamp.replace(' ', 'T')).getTime();
                      const diffMins = (Date.now() - createdTime) / (1000 * 60);
                      const isEditable = diffMins <= 30;
                      const remainingMins = Math.max(0, Math.ceil(30 - diffMins));

                      return (
                        <div key={pay.id || idx} className="p-3 bg-status-emerald/10 rounded-xl border border-status-emerald/20 flex justify-between items-center text-xs">
                          <div>
                            <div className="font-bold text-white flex items-center gap-2">
                              <span className="text-status-emerald">{displayPaymentMethod(pay.payment_method)} Payment</span>
                              <span className="text-[10px] text-gray-400">• {new Date(pay.timestamp).toLocaleString()}</span>
                              {pay.receipt_url && (
                                <button
                                  type="button"
                                  onClick={() => setViewingReceipt({
                                    url: pay.receipt_url!,
                                    title: `Payment Installment #${pay.id} Receipt`,
                                    subtitle: `Paid: Rs. ${pay.amount.toLocaleString()} via ${displayPaymentMethod(pay.payment_method)}`
                                  })}
                                  className="inline-flex items-center gap-1 px-2 py-0.5 bg-status-emerald/20 hover:bg-status-emerald/30 text-status-emerald border border-status-emerald/40 rounded-full text-[10px] font-bold transition cursor-pointer"
                                  title="View payment slip receipt"
                                >
                                  <ImageIcon size={10} /> Slip Receipt
                                </button>
                              )}
                            </div>
                            <div className="text-[11px] text-gray-400 mt-0.5">{pay.notes || 'Payment installment'}</div>
                          </div>
                          <div className="flex items-center gap-3">
                            <span className="font-extrabold text-status-emerald text-sm">Rs. {pay.amount.toLocaleString()}</span>
                            {isEditable ? (
                              <div className="flex items-center gap-1">
                                <button
                                  onClick={() => handleOpenEditPaymentModal(pay)}
                                  className="p-1 px-2 bg-white/10 hover:bg-white/20 text-cyan-300 rounded-lg text-[10px] font-bold transition cursor-pointer"
                                  title={`Edit payment (${remainingMins}m left)`}
                                >
                                  Edit
                                </button>
                                <button
                                  onClick={() => setPendingDeletePaymentId(pay.id)}
                                  className="p-1 px-2 bg-status-coral/10 hover:bg-status-coral/20 text-status-coral rounded-lg text-[10px] font-bold transition cursor-pointer"
                                  title={`Remove payment (${remainingMins}m left)`}
                                >
                                  Undo
                                </button>
                              </div>
                            ) : (
                              <span className="text-[9px] font-bold text-gray-400 bg-black/40 px-1.5 py-0.5 rounded border border-white/5">
                                🔒 Permanent
                              </span>
                            )}
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>

            </div>

            {/* Footer */}
            <div className="pt-4 border-t border-white/5 flex justify-between items-center flex-shrink-0 mt-4">
              <button
                onClick={() => {
                  const vendorObj = vendors.find(v => v.id === selectedPOForDetails.vendor_id);
                  let cleanContact = (vendorObj?.contact || '').replace(/[^0-9]/g, '');
                  if (cleanContact.startsWith('0')) {
                    cleanContact = '92' + cleanContact.slice(1);
                  } else if (cleanContact.length === 10) {
                    cleanContact = '92' + cleanContact;
                  }

                  const todayStr = new Date().toLocaleDateString('en-PK', { dateStyle: 'medium' });
                  const billed = selectedPOForDetails.total_cost || 0;
                  const paid = selectedPOForDetails.paid_amount || 0;
                  const balance = Math.max(0, billed - paid);

                  let message = `🏪 *SS MART*\n`;
                  message += `📊 *OFFICIAL VENDOR ACCOUNT STATEMENT*\n`;
                  message += `──────────────────────\n`;
                  message += `🏢 *Vendor:* ${selectedPOForDetails.vendor_name}\n`;
                  message += `📱 *Contact:* ${vendorObj?.contact || 'N/A'}\n`;
                  message += `📅 *Date:* ${todayStr}\n`;
                  message += `──────────────────────\n`;
                  message += `📈 *Total Goods Billed:* Rs. ${billed.toLocaleString()}\n`;
                  message += `💳 *Total Amount Paid:* Rs. ${paid.toLocaleString()}\n`;
                  message += `🔴 *REMAINING BALANCE DUE:* Rs. ${balance.toLocaleString()}\n`;
                  message += `──────────────────────\n\n`;

                  if (selectedPOForDetails.order_entries && selectedPOForDetails.order_entries.length > 0) {
                    message += `📦 *Order Deliveries:*\n`;
                    selectedPOForDetails.order_entries.forEach((ord) => {
                      message += `• Entry #${ord.id}: Rs. ${ord.amount.toLocaleString()} (${new Date(ord.timestamp).toLocaleDateString()} - ${ord.notes || 'Restock'})\n`;
                    });
                    message += `\n`;
                  }

                  if (selectedPOForDetails.payments && selectedPOForDetails.payments.length > 0) {
                    message += `💰 *Payment Installments:*\n`;
                    selectedPOForDetails.payments.forEach((pay) => {
                      message += `• ${displayPaymentMethod(pay.payment_method)}: Rs. ${pay.amount.toLocaleString()} (${new Date(pay.timestamp).toLocaleDateString()})\n`;
                    });
                    message += `\n`;
                  }

                  message += `──────────────────────\n`;
                  message += `🙏 *Thank you for your partnership with SS Mart!*`;

                  // Attempt direct silent Meta Cloud API send first
                  window.api.sendWhatsAppMessage(cleanContact, message).then((res) => {
                    if (res.success) {
                      toast.success(`✅ WhatsApp Statement sent silently & automatically to ${selectedPOForDetails.vendor_name}!`);
                    } else {
                      const encoded = encodeURIComponent(message);
                      const waUrl = cleanContact 
                        ? `https://wa.me/${cleanContact}?text=${encoded}`
                        : `https://wa.me/?text=${encoded}`;
                      window.open(waUrl, '_blank');
                    }
                  }).catch(() => {
                    const encoded = encodeURIComponent(message);
                    const waUrl = cleanContact 
                      ? `https://wa.me/${cleanContact}?text=${encoded}`
                      : `https://wa.me/?text=${encoded}`;
                    window.open(waUrl, '_blank');
                  });
                }}
                className="px-4 py-2 bg-status-emerald/20 hover:bg-status-emerald/35 border border-status-emerald/40 text-status-emerald font-bold text-xs rounded-xl flex items-center gap-1.5 transition cursor-pointer"
              >
                <Send size={13} /> Send Ledger to Vendor on WhatsApp
              </button>
              <button
                onClick={() => setSelectedPOForDetails(null)}
                className="px-6 py-2.5 glass-button rounded-xl font-bold text-xs text-white cursor-pointer"
              >
                Close Statement
              </button>
            </div>

          </div>
        </div>
      )}

      {/* Interactive Fullscreen Bill & Receipt Viewer Modal */}
      {viewingReceipt && (
        <div className="fixed inset-0 z-[60] flex items-center justify-center bg-black/85 backdrop-blur-lg animate-in fade-in duration-200 p-4">
          <div className="glass-panel w-full max-w-4xl max-h-[90vh] flex flex-col rounded-3xl border border-white/10 shadow-2xl overflow-hidden animate-in zoom-in-95 duration-200">
            {/* Header */}
            <div className="flex justify-between items-center px-6 py-4 border-b border-white/10 bg-black/40">
              <div className="flex items-center gap-3">
                <div className="w-10 h-10 rounded-xl bg-cyan-500/10 border border-cyan-500/30 flex items-center justify-center text-cyan-400">
                  <ImageIcon size={20} />
                </div>
                <div>
                  <h3 className="text-base font-bold text-white">{viewingReceipt.title}</h3>
                  {viewingReceipt.subtitle && (
                    <p className="text-xs text-gray-400">{viewingReceipt.subtitle}</p>
                  )}
                </div>
              </div>

              {/* Controls: Zoom, Rotate, Download, Print, Close */}
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={() => setReceiptZoom(prev => Math.max(0.5, prev - 0.25))}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer"
                  title="Zoom Out"
                >
                  <ZoomOut size={16} />
                </button>
                <span className="text-xs font-mono text-gray-400 px-1">{Math.round(receiptZoom * 100)}%</span>
                <button
                  type="button"
                  onClick={() => setReceiptZoom(prev => Math.min(3, prev + 0.25))}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer"
                  title="Zoom In"
                >
                  <ZoomIn size={16} />
                </button>
                <button
                  type="button"
                  onClick={() => setReceiptRotation(prev => (prev + 90) % 360)}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer ml-1"
                  title="Rotate Image"
                >
                  <RotateCw size={16} />
                </button>
                <button
                  type="button"
                  onClick={() => {
                    const link = document.createElement('a');
                    link.href = viewingReceipt.url;
                    link.download = `receipt_${Date.now()}.jpg`;
                    link.click();
                  }}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer"
                  title="Download File"
                >
                  <Download size={16} />
                </button>
                <button
                  type="button"
                  onClick={() => {
                    const printWindow = window.open('', '_blank');
                    if (printWindow) {
                      printWindow.document.write(`
                        <html>
                          <head>
                            <title>${viewingReceipt.title}</title>
                            <style>
                              body { margin: 0; display: flex; align-items: center; justify-content: center; min-height: 100vh; background: #fff; }
                              img { max-width: 100%; max-height: 100vh; object-fit: contain; }
                            </style>
                          </head>
                          <body>
                            <img src="${viewingReceipt.url}" onload="window.print();window.close();" />
                          </body>
                        </html>
                      `);
                      printWindow.document.close();
                    }
                  }}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer"
                  title="Print Receipt"
                >
                  <Printer size={16} />
                </button>
                <button
                  type="button"
                  onClick={() => {
                    setViewingReceipt(null);
                    setReceiptZoom(1);
                    setReceiptRotation(0);
                  }}
                  className="p-2 text-gray-400 hover:text-white glass-button rounded-xl cursor-pointer ml-2"
                  title="Close Preview"
                >
                  <X size={18} />
                </button>
              </div>
            </div>

            {/* Viewer Stage */}
            <div className="flex-1 overflow-auto p-6 flex items-center justify-center bg-black/60 min-h-[450px]">
              <div 
                className="transition-transform duration-200 origin-center flex items-center justify-center max-w-full max-h-full"
                style={{
                  transform: `scale(${receiptZoom}) rotate(${receiptRotation}deg)`
                }}
              >
                <img
                  src={viewingReceipt.url}
                  alt={viewingReceipt.title}
                  className="max-h-[65vh] max-w-full rounded-2xl shadow-2xl object-contain border border-white/10"
                />
              </div>
            </div>

            {/* Viewer Bottom Info Bar */}
            <div className="px-6 py-3 border-t border-white/10 bg-black/40 flex justify-between items-center text-xs text-gray-400">
              <span>Use zoom and rotate buttons to inspect details of the bill/receipt.</span>
              <button
                type="button"
                onClick={() => {
                  setViewingReceipt(null);
                  setReceiptZoom(1);
                  setReceiptRotation(0);
                }}
                className="px-4 py-1.5 glass-button rounded-xl font-bold text-white hover:bg-white/10"
              >
                Close Viewer
              </button>
            </div>
          </div>
        </div>
      )}
      <ConfirmDialog
        open={pendingDeletePaymentId !== null}
        onClose={() => setPendingDeletePaymentId(null)}
        onConfirm={handleDeletePayment}
        title="Remove payment"
        message="Remove this payment installment? (Allowed within 30-minute grace period)"
        confirmLabel="Remove"
      />
      <ConfirmDialog
        open={pendingDeleteOrderEntryId !== null}
        onClose={() => setPendingDeleteOrderEntryId(null)}
        onConfirm={handleDeleteOrderEntry}
        title="Remove order entry"
        message="Remove this order entry? (Allowed within 30-minute grace period)"
        confirmLabel="Remove"
      />
      <ConfirmDialog
        open={pendingDeleteVendorId !== null}
        onClose={() => setPendingDeleteVendorId(null)}
        onConfirm={handleDeleteVendor}
        title="Delete vendor"
        message="Are you sure you want to delete this vendor?"
        confirmLabel="Delete"
      />
      <ConfirmDialog
        open={pendingReceivePoId !== null}
        onClose={() => setPendingReceivePoId(null)}
        onConfirm={handleReceivePO}
        title="Receive purchase order"
        message="Receive shipment for this Purchase Order? This will automatically add items to your active inventory stock!"
        confirmLabel="Receive"
        tone="primary"
      />
      {/* Phase 5 cost guard: explicit confirm for the one-tap
          weighted-average cost update. Only the catalog cost changes;
          the selling price stays exactly as it is. */}
      <ConfirmDialog
        open={pendingCostUpdate !== null}
        onClose={() => setPendingCostUpdate(null)}
        onConfirm={handleCostUpdate}
        title="Update cost price?"
        message={pendingCostUpdate == null
          ? ''
          : `Change ${pendingCostUpdate.productName} cost from Rs. ${pendingCostUpdate.oldCost.toLocaleString()} to Rs. ${pendingCostUpdate.newCost.toLocaleString()} (weighted average)? Selling price Rs. ${pendingCostUpdate.sellingPrice.toLocaleString()} stays unchanged. Only the catalog cost is updated.`}
        confirmLabel="Update cost"
        tone="primary"
      />
      <ConfirmDialog
        open={pendingDeletePoId !== null}
        onClose={() => setPendingDeletePoId(null)}
        onConfirm={handleDeletePO}
        title="Delete purchase order"
        message="Are you sure you want to delete this purchase order record? All associated payment ledgers and order entries will also be removed."
        confirmLabel="Delete"
      />
      {/* v2.7.96 pile guard for yesterday's-cash payments. */}
      {pileWarningDialog}
    </div>
  );
};
