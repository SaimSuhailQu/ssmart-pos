import React, { useState, useEffect, useCallback, useRef, useMemo } from 'react';
import { useScanner } from './hooks/useScanner';
import { usePosShortcuts } from './hooks/usePosShortcuts';
import { Product, PaymentData } from './types';
import { usePos, posActions, posStore } from './state/posStore';
import { toast } from './state/toast';
import { fromMinor } from './core/money';
import { sameProductList } from './core/catalog';
import { ShoppingCart, PackageSearch, Printer, LayoutGrid, Grid2x2, Book, Box, Lock, BarChart3, History, ReceiptText, CircleDollarSign, RefreshCw, Sparkles, PlusCircle, Calendar, SquareMenu, Cloud } from 'lucide-react';
import { ProductGrid } from './components/ProductGrid';
import { Cart } from './components/Cart';
import { OrderControls } from './components/OrderControls';
import { PaymentModal } from './components/PaymentModal';
import { InventoryManager } from './components/InventoryManager';
import { ProductFormModal } from './components/ProductFormModal';
import { CustomItemModal } from './components/CustomItemModal';
import { PinLogin } from './components/PinLogin';
import { Modal } from './components/ui/Modal';
import { CustomerManager } from './components/CustomerManager';
import { VendorManager } from './components/VendorManager';
import { AnalyticsDashboard } from './components/AnalyticsDashboard';
import { SalesRecordManager } from './components/SalesRecordManager';
import { ExpenseManager } from './components/ExpenseManager';
import { DailyCashView } from './components/DailyCashView';
import { DailyRecordsView } from './components/DailyRecordsView';
import { BarcodePrintManager } from './components/BarcodePrintManager';
import { LicenseGate } from './components/LicenseGate';
import { ToastHost } from './components/ui/Toast';
import { ConfirmDialog } from './components/ui/ConfirmDialog';
import { PrintQueueBadge } from './components/pos/PrintQueueBadge';
import logoImg from './assets/ss_mart_logo.png';

const t = (str: string) => str;

const AppContent: React.FC = () => {
  // POS domain state lives in posStore (single source of truth, integer
  // money, pure cart rules). Local useState is only for view-local UI.
  const currentUser = usePos((s) => s.user);
  const viewMode = usePos((s) => s.view);
  const cart = usePos((s) => s.cart);
  const heldCart = usePos((s) => s.heldCart);
  const totals = usePos((s) => s.totals);
  const discountMinor = usePos((s) => s.discountMinor);
  const discount = discountMinor / 100;
  const [customDiscount, setCustomDiscount] = useState('');
  const applyCustomDiscount = useCallback(() => {
    const value = parseFloat(customDiscount);
    if (customDiscount.trim() === '' || Number.isNaN(value)) return;
    posActions.setDiscountMajor(value);
    setCustomDiscount('');
  }, [customDiscount]);

  const [products, setProducts] = useState<Product[]>([]);

  const [manualBarcode, setManualBarcode] = useState('');
  
  const [isPaymentOpen, setIsPaymentOpen] = useState(false);
  const [isQuickAddOpen, setIsQuickAddOpen] = useState(false);
  const [isCustomItemOpen, setIsCustomItemOpen] = useState(false);
  const [isSearchDropdownOpen, setIsSearchDropdownOpen] = useState(false);
  const [searchSelectedIndex, setSearchSelectedIndex] = useState(0);
  const searchWrapperRef = useRef<HTMLDivElement>(null);
  const searchInputRef = useRef<HTMLInputElement>(null);
  const [scannedNewProduct, setScannedNewProduct] = useState<Product | null>(null);
  const [nextSaleId, setNextSaleId] = useState<number>(1);
  const [isCatalogOpen, setIsCatalogOpen] = useState(false);
  const [syncStatus, setSyncStatus] = useState<string>('ONLINE');
  const [syncHealth, setSyncHealth] = useState<{ lastSuccessfulSyncAt: number | null; failedWrites: number; sections: Record<string, number>; lastFailedWriteSection: string | null }>({ lastSuccessfulSyncAt: null, failedWrites: 0, sections: {}, lastFailedWriteSection: null });
  const authBlockedToastRef = useRef(false);
  const [isNetworkOnline, setIsNetworkOnline] = useState<boolean>(navigator.onLine);
  const [updateInfo, setUpdateInfo] = useState<{ status: string; version?: string } | null>(null);
  const [isCheckingUpdate, setIsCheckingUpdate] = useState<boolean>(false);

  // Calculations — integer paisa from the store (no float drift).
  const totalItems = totals.itemCount;
  const subtotal = totals.subtotal.minor / 100;
  const activeDiscount = Math.min(discount, subtotal);
  const totalAmount = totals.total.minor / 100;

  // Role-based view bounds are enforced inside posStore (setUser/setView),
  // so no effect is needed here.

  // Always refresh products in memory when switching back to POS
  useEffect(() => {
    if (currentUser && viewMode === 'POS') {
      loadProducts();
    }
  }, [viewMode]);

  // Test profile + cloud backup status (v2.6.12): loaded once on mount.
  // Test mode means a separate local database with sync off; the banner
  // in the navbar makes that unmissable on every view.
  const [appMode, setAppMode] = useState<{ testMode: boolean }>({ testMode: false });
  const [cloudBackup, setCloudBackup] = useState<{
    configured: boolean;
    signedIn: boolean;
    driveScope: boolean | null;
    lastUploadAt: number | null;
    lastError: string | null;
  } | null>(null);
  const [cloudBackupBusy, setCloudBackupBusy] = useState(false);

  // Local backups dialog (v2.6.12): list + restore with a safety backup
  // taken first by the main process. Restore relaunches the app.
  const [backupsOpen, setBackupsOpen] = useState(false);
  const [localBackups, setLocalBackups] = useState<Array<{ name: string; size: number; mtimeMs: number }>>([]);
  const [pendingRestore, setPendingRestore] = useState<string | null>(null);

  const openBackupsDialog = async () => {
    const list = await window.api.getLocalBackups().catch(() => []);
    setLocalBackups(list);
    setBackupsOpen(true);
  };

  useEffect(() => {
    window.api
      .getAppMode()
      .then(setAppMode)
      .catch(() => undefined);
    window.api
      .getCloudBackupStatus()
      .then(setCloudBackup)
      .catch(() => undefined);
  }, []);

  const handleCloudBackupNow = async () => {
    if (cloudBackupBusy) return;
    setCloudBackupBusy(true);
    try {
      if (!cloudBackup?.configured) {
        toast.error(
          'Drive backup is not set up yet: the laptop build needs the Google OAuth client ID and the Drive API enabled, then sign in with Google once.',
        );
        return;
      }
      if (!cloudBackup.signedIn || cloudBackup.driveScope === false) {
        // One fresh consent grants the Drive scope old sessions lack.
        // v2.7.90: a failed sign-in must say so in its own words and
        // stop here — swallowing it used to run the upload below,
        // which reported the misleading "Sign in with Google first"
        // after a sign-in that had visibly completed.
        if (window.api.googleSignIn) {
          try {
            await window.api.googleSignIn();
          } catch (e) {
            toast.error(e instanceof Error ? e.message : 'Google sign-in failed.');
            return;
          }
        }
      }
      const res = await window.api.uploadCloudBackupNow();
      const fresh = await window.api.getCloudBackupStatus().catch(() => null);
      if (fresh) setCloudBackup(fresh);
      if (res.ok) {
        toast.success(`Database backed up to Google Drive (${res.name}).`);
      } else {
        const msg =
          res.error === 'needs-resignin'
            ? 'Sign in with Google again to allow Drive backup (the Drive permission was added after your last sign-in).'
            : res.error === 'not-signed-in'
              ? 'Sign in with Google first, then back up again.'
              : res.error === 'not-configured'
                ? 'Drive backup is not set up in this build yet.'
                : res.error === 'no-local-backup'
                  ? 'No local backup exists yet to upload.'
                  : res.error === 'local-backup-failed'
                    ? 'Could not take a fresh local backup first — nothing was uploaded. Try again.'
                    : 'Drive backup upload failed. The local backup is safe; it retries automatically.';
        toast.error(msg);
      }
    } catch (err: unknown) {
      const errMessage = err instanceof Error ? err.message : String(err);
      toast.error(errMessage || 'Drive backup failed.');
    } finally {
      setCloudBackupBusy(false);
    }
  };

  // Listen to network connectivity, background sync engine, and auto-updater updates
  useEffect(() => {
    const handleOnline = () => setIsNetworkOnline(true);
    const handleOffline = () => setIsNetworkOnline(false);

    window.addEventListener('online', handleOnline);
    window.addEventListener('offline', handleOffline);

    let unsubSync: (() => void) | undefined;
    if (window.api.onSyncStatusChanged) {
      unsubSync = window.api.onSyncStatusChanged((status) => {
        setSyncStatus(status);
        if (status === 'AUTH_BLOCKED' && !authBlockedToastRef.current) {
          authBlockedToastRef.current = true;
          toast.error('Cloud sync is blocked: enable Anonymous sign-in in Firebase Console → Authentication → Sign-in method, then restart the app.');
        }
      });
    }

    let unsubIngest: (() => void) | undefined;
    if (window.api.onCloudDataIngested) {
      unsubIngest = window.api.onCloudDataIngested((collection) => {
        if (collection === 'products') {
          loadProducts();
        }
      });
    }

    let unsubHealth: (() => void) | undefined;
    if (window.api.onSyncHealthChanged) {
      unsubHealth = window.api.onSyncHealthChanged((health) => {
        setSyncHealth(health);
      });
    }

    let unsubUpdater: (() => void) | undefined;
    if (window.api.onUpdaterStatus) {
      unsubUpdater = window.api.onUpdaterStatus((info) => {
        console.log('[Updater Status]:', info);
        setIsCheckingUpdate(false);
        if (info.status === 'downloaded' || info.status === 'available') {
          setUpdateInfo(info);
          toast.info(`Update found: ${info.version || 'New version'}. Downloading in background...`);
        } else if (info.status === 'up-to-date') {
          toast.success('MART POS is already on the latest version!');
        } else if (info.status === 'error') {
          toast.error(info.error ? `Update check error: ${info.error}` : 'Could not check for updates.');
        }
      });
    }

    // Background legacy receipt print (v2.7.93): checkout returns
    // before the OS-driver print finishes, so a failed print arrives
    // here, after the sale is saved — same wording as the old
    // synchronous printFailed branch in handleCheckoutConfirm.
    let unsubPrintFailed: (() => void) | undefined;
    if (window.api.onPrintFailed) {
      unsubPrintFailed = window.api.onPrintFailed(({ saleId }) => {
        toast.error(`Sale #${saleId} is saved, but the receipt did not print. Reprint it from Sales Records.`);
      });
    }

    return () => {
      window.removeEventListener('online', handleOnline);
      window.removeEventListener('offline', handleOffline);
      if (unsubSync) unsubSync();
      if (unsubIngest) unsubIngest();
      if (unsubHealth) unsubHealth();
      if (unsubUpdater) unsubUpdater();
      if (unsubPrintFailed) unsubPrintFailed();
    };
  }, []);

  const isOnline = isNetworkOnline && syncStatus === 'ONLINE';
  // Memoized (v2.7.5): these formatted labels re-render with the
  // whole POS screen on every keystroke otherwise.
  const lastSyncLabel = useMemo(
    () =>
      syncHealth.lastSuccessfulSyncAt
        ? new Date(syncHealth.lastSuccessfulSyncAt).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
        : 'never',
    [syncHealth.lastSuccessfulSyncAt],
  );
  // Per-section freshness, newest first; sections that never synced are
  // absent by design (never shown as a guessed time).
  const sectionSyncLabel = useMemo(
    () =>
      Object.entries(syncHealth.sections || {})
        .sort((a, b) => b[1] - a[1])
        .map(([name, at]) => `${name} ${new Date(at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`)
        .join(' • '),
    [syncHealth.sections],
  );
  const [isSyncingNow, setIsSyncingNow] = useState(false);
  const handleSyncNow = useCallback(async () => {
    if (isSyncingNow) return;
    setIsSyncingNow(true);
    try {
      const res = await window.api.syncNow();
      if (res.started) toast.success('Sync complete.');
      else toast.warning('Sync is not running on this device (test mode or sign-in blocked).');
    } catch (err) {
      toast.error('Sync failed — see the console log.');
      console.error('Manual sync failed:', err);
    } finally {
      setIsSyncingNow(false);
    }
  }, [isSyncingNow]);

  // Initial load — identity-preserving (v2.7.89): a reload whose rows
  // render identically keeps the previous array, so the catalog memos
  // hold and no card re-renders on a no-op sync ingest.
  const loadProducts = async () => {
    try {
      const data = await window.api.getAllProducts();
      setProducts((prev) => (sameProductList(prev, data) ? prev : data));
    } catch (err) {
      console.error(err);
    }
  };

  useEffect(() => {
    if (currentUser) {
      loadProducts();
    }
  }, [currentUser]);

  // Toast notifications auto-dismiss via ToastHost; no manual clearer needed.

  // Pre-index products by barcode for 0ms instant scan lookup
  const productMap = useMemo(() => {
    const map = new Map<string, Product>();
    for (const p of products) {
      if (p.barcode) map.set(p.barcode.trim(), p);
    }
    return map;
  }, [products]);

  // Scanner handler with instant memory lookup
  const handleScan = useCallback(async (barcode: string) => {
    if (!currentUser) return;
    if (viewMode !== 'POS') return; 
    if (isPaymentOpen) return; 
    
    // (toasts auto-dismiss; nothing to clear)
    const clean = barcode.trim();
    if (!clean) return;

    // Instant 0ms memory lookup (exact barcode, without leading zeroes, or product ID)
    const cleanNoZeros = clean.replace(/^0+/, '');
    const cachedProduct = productMap.get(clean) || 
      productMap.get(cleanNoZeros) ||
      products.find(p => p.barcode?.trim() === clean || p.barcode?.trim() === cleanNoZeros || String(p.id) === clean);

    if (cachedProduct) {
      if (addToCart(cachedProduct)) toast.success(`Added "${cachedProduct.name}" to cart`);
      return;
    }

    try {
      const product = await window.api.getProduct(clean);
      if (product) {
        if (addToCart(product)) toast.success(`Added "${product.name}" to cart`);
      } else {
        console.warn('[POS Scanner] Barcode not found, opening quick-add modal:', clean);
        // Automatically open Add Product modal immediately with scanned barcode!
        setScannedNewProduct({
          id: 0,
          name: '',
          barcode: clean,
          price: 0,
          cost_price: 0,
          stock: 10,
          category: 'General'
        });
        setIsQuickAddOpen(true);
      }
    } catch (err: unknown) {
      const errMessage = err instanceof Error ? err.message : String(err);
      console.error('[POS Scanner] Error fetching product:', err);
      toast.error(errMessage || 'Error scanning product');
    }
  }, [viewMode, isPaymentOpen, currentUser, productMap, products]);

  // Set of all valid barcodes for 0ms instant matching during scan
  const validBarcodes = useMemo(() => {
    const set = new Set<string>();
    for (const p of products) {
      if (p.barcode) {
        const b = p.barcode.trim();
        set.add(b);
        const bNoZeros = b.replace(/^0+/, '');
        if (bNoZeros && bNoZeros !== b) set.add(bNoZeros);
      }
    }
    return set;
  }, [products]);

  useScanner(handleScan, validBarcodes, viewMode);

  // Stable callback (v2.7.89): posActions is a module-level singleton,
  // so this identity never changes — the memoized product grid and its
  // memoized cards skip re-rendering on cart taps.
  const addToCart = useCallback((product: Product, qtyToAdd = 1): boolean => {
    // Domain rules (stock caps) + error toasts live in posActions.
    return posActions.addToCart(product, qtyToAdd);
  }, []);

  const updateQty = (id: number, delta: number) => {
    const line = cart.find((l) => l.productId === id);
    if (!line) return;
    posActions.setQty(id, line.qty + delta);
  };

  const removeItem = (id: number) => {
    posActions.removeItem(id);
  };

  const handleManualAdd = (e: React.FormEvent) => {
    e.preventDefault();
    const query = manualBarcode.trim();
    if (!query) return;

    // Check if query is an exact barcode match first
    const exactMatch = productMap.get(query) || 
      productMap.get(query.replace(/^0+/, '')) ||
      products.find(p => p.barcode?.trim() === query || String(p.id) === query);

    if (exactMatch) {
      if (addToCart(exactMatch)) toast.success(`Added "${exactMatch.name}" to cart`);
      setManualBarcode('');
      setIsSearchDropdownOpen(false);
      return;
    }

    // If dropdown is open and an item is selected from filtered list
    if (isSearchDropdownOpen && matchingProducts.length > 0) {
      const selected = matchingProducts[Math.min(searchSelectedIndex, matchingProducts.length - 1)];
      if (selected) {
        if (addToCart(selected)) toast.success(`Added "${selected.name}" to cart`);
        setManualBarcode('');
        setIsSearchDropdownOpen(false);
        return;
      }
    }

    handleScan(query);
    setManualBarcode('');
    setIsSearchDropdownOpen(false);
  };

  const handleAddCustomItem = async (item: { name: string; price: number; qty: number; category: string }) => {
    try {
      const customBarcode = `CUSTOM-${Date.now()}`;
      const newId = await window.api.addProduct({
        name: item.name,
        barcode: customBarcode,
        price: item.price,
        cost_price: item.price,
        stock: 9999,
        category: item.category || 'General'
      });

      // Re-read the row just created instead of trusting the returned
      // id alone: the bill and the audit history key off this id, so
      // the cart must carry the id (and name) the database stored.
      const created = await window.api.getProduct(customBarcode);
      const newProduct: Product = created
        ? {
            id: created.id,
            name: created.name,
            barcode: created.barcode,
            price: created.price,
            cost_price: created.cost_price,
            stock: created.stock,
            category: created.category,
          }
        : {
            id: newId,
            name: item.name,
            barcode: customBarcode,
            price: item.price,
            cost_price: item.price,
            stock: 9999,
            category: item.category || 'General'
          };

      await loadProducts();
      if (addToCart(newProduct, item.qty)) toast.success(`Added custom item "${item.name}" (x${item.qty}) to cart!`);
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : String(err);
      toast.error(msg || 'Failed to add custom item.');
    }
  };

  // Search and filter catalog live products for interactive search dropdown
  const matchingProducts = useMemo(() => {
    const query = manualBarcode.trim().toLowerCase();
    if (!query || query.length < 1) return [];
    return products.filter(p => 
      p.name.toLowerCase().includes(query) ||
      (p.barcode && p.barcode.toLowerCase().includes(query)) ||
      (p.category && p.category.toLowerCase().includes(query)) ||
      String(p.id) === query
    ).slice(0, 12);
  }, [products, manualBarcode]);

  // Keep search selection index in bounds
  useEffect(() => {
    setSearchSelectedIndex(0);
  }, [manualBarcode]);

  // Close search dropdown on click outside
  useEffect(() => {
    const handleClickOutside = (e: MouseEvent) => {
      if (searchWrapperRef.current && !searchWrapperRef.current.contains(e.target as Node)) {
        setIsSearchDropdownOpen(false);
      }
    };
    document.addEventListener('mousedown', handleClickOutside);
    return () => document.removeEventListener('mousedown', handleClickOutside);
  }, []);

  const handleHold = () => {
    posActions.holdCart();
  };

  const handleResume = () => {
    posActions.resumeHeldCart();
  };

  const [clearOrderConfirmOpen, setClearOrderConfirmOpen] = useState(false);

  const handleClear = () => {
    posActions.clearCart();
    setClearOrderConfirmOpen(false);
  };

  const handleSaveQuickProduct = async (productData: Omit<Product, 'id'>) => {
    try {
      const newId = await window.api.addProduct(productData);
      const createdProduct: Product = {
        id: newId,
        ...productData
      };
      await loadProducts();
      if (addToCart(createdProduct)) {
        toast.success(`Product "${createdProduct.name}" registered and added to cart!`);
      }
      setIsQuickAddOpen(false);
      setScannedNewProduct(null);
    } catch (err: unknown) {
      const errMessage = err instanceof Error ? err.message : String(err);
      toast.error(errMessage || 'Failed to add scanned product.');
    }
  };

  const handleCheckoutConfirm = async (paymentData: PaymentData) => {
    if (!currentUser) return;
    try {
      // Bridge the domain cart to the legacy checkout payload (saveSale
      // expects the CartItem shape with major-unit prices).
      const legacyItems = cart.map((l) => ({
        id: l.productId,
        name: l.name,
        barcode: l.barcode,
        price: l.unitPrice.minor / 100,
        qty: l.qty,
        stock: l.stock,
        category: l.category,
      }));
      const res = await window.api.checkout({
        items: legacyItems,
        paymentData,
        userId: currentUser.id,
        cashierName: currentUser.name
      });
      if (res.success) {
        toast.success(`Sale #${res.saleId} completed!`);
        if (res.printFailed) {
          toast.error(`Sale #${res.saleId} is saved, but the receipt did not print. Reprint it from Sales Records.`);
        }
        posActions.clearCart();
        setIsPaymentOpen(false);
        loadProducts();
      }
    } catch (err: unknown) {
      const errMessage = err instanceof Error ? err.message : String(err);
      toast.error(errMessage || 'Checkout failed');
    }
  };

  const [lowStockOnlyView, setLowStockOnlyView] = useState(false);

  // Compute low stock items count (stock <= 5) — memoized to avoid re-filter on every render
  const lowStockCount = useMemo(() => products.filter(p => p.stock <= 5).length, [products]);
  const existingCategories = useMemo(
    () => Array.from(new Set(products.map(p => p.category))).filter(Boolean),
    [products]
  );

  // Desktop keyboard shortcuts (F1/Space tender, F2 hold/resume, F3 custom
  // item, F4 catalog, F5 refresh, Esc close). The hook ref-forwards handlers
  // so the listener never goes stale — no manual ref mirroring needed.
  const openTender = useCallback(() => {
    const s = posStore.getState();
    if (s.view !== 'POS' || s.cart.length === 0 || isPaymentOpen) return;
    setIsPaymentOpen(true);
    window.api.getNextSaleId().then(setNextSaleId).catch((err) => {
      console.warn('Failed to fetch next sale id:', err);
    });
  }, [isPaymentOpen]);

  usePosShortcuts(
    {
      onTender: openTender,
      onHoldResume: () => {
        const s = posStore.getState();
        if (s.view !== 'POS') return;
        // Never yank the cart while the tender modal is open (v2.7.5).
        if (isPaymentOpen) return;
        if (s.heldCart) posActions.resumeHeldCart();
        else posActions.holdCart();
      },
      onCustomItem: () => {
        if (posStore.getState().view !== 'POS') return;
        setIsCustomItemOpen((prev) => !prev);
      },
      onToggleCatalog: () => {
        if (posStore.getState().view !== 'POS') return;
        setIsCatalogOpen((prev) => !prev);
      },
      onRefreshCatalog: () => {
        loadProducts();
      },
      onEscape: () => {
        if (isSearchDropdownOpen) setIsSearchDropdownOpen(false);
        else if (isCustomItemOpen) setIsCustomItemOpen(false);
        else if (isPaymentOpen) setIsPaymentOpen(false);
        else if (isCatalogOpen) setIsCatalogOpen(false);
        else if (posStore.getState().view === 'POS' && posStore.getState().cart.length > 0) {
          setClearOrderConfirmOpen(true);
        }
      },
    },
    !!currentUser,
  );

  // If no user is logged in, show PinLogin security overlay
  if (!currentUser) {
    return <PinLogin onLoginSuccess={(user) => posActions.setUser(user)} />;
  }

  // Navigation Panel JSX helper
  const renderNavbar = () => (
    <>
      {/* Test-mode banner (v2.6.12): visible on every view, since the
          navbar is shared. In test mode the database is a separate local
          file and cloud sync is off — this must never look like the
          real shop. */}
      {appMode.testMode && (
        <div className="rounded-xl bg-status-coral/15 border border-status-coral/40 px-4 py-2 flex flex-wrap items-center gap-3 text-xs font-semibold text-status-coral flex-shrink-0">
          <span>TEST MODE — separate test database. Cloud sync is OFF. Real shop data is untouched.</span>
          <button
            onClick={async () => {
              const res = await window.api.seedTestData().catch(() => ({ ok: false, error: 'seed-failed' }));
              if (res.ok) {
                toast.success('Demo products and customers added (test database only).');
                loadProducts();
              } else if (res.error === 'already-seeded') {
                toast.info('Demo data is already in the test database.');
              } else {
                toast.error('Could not add demo data.');
              }
            }}
            className="px-2.5 py-1 rounded-lg text-xs font-bold bg-status-coral/20 hover:bg-status-coral/30 border border-status-coral/40 cursor-pointer"
          >
            Load demo data
          </button>
          <button
            onClick={() => {
              window.api.exitTestMode().catch(() => undefined);
            }}
            className="px-2.5 py-1 rounded-lg text-xs font-bold bg-canvas-card hover:bg-canvas-hover border border-canvas-hover text-content-primary cursor-pointer"
          >
            Exit test mode
          </button>
        </div>
      )}
    <nav className="enterprise-card py-2 px-4 rounded-xl flex flex-wrap items-center justify-between gap-3 relative z-30 text-content-primary shadow-lg flex-shrink-0 border-canvas-card">
      {/* Left: Operational Modes */}
      <div className="flex items-center gap-1.5">
        {/* POS Terminal + Sales Records share ONE pill container (v2.7.92):
            a single pill-shaped segmented control; both items stay
            separately tappable with their own active states. Icons mirror
            the phone dock/metric cards (cart_fill / doc_text_fill). */}
        <div className="nav-pill-group">
          <button
            onClick={() => posActions.setView('POS')}
            className={`px-3 py-1.5 rounded-full text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
              viewMode === 'POS'
                ? 'nav-item-active'
                : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
            }`}
          >
            <ShoppingCart size={15} /> POS Terminal
          </button>

          <button
            onClick={() => posActions.setView('SALES_RECORD')}
            className={`px-3 py-1.5 rounded-full text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
              viewMode === 'SALES_RECORD'
                ? 'nav-item-active'
                : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
            }`}
          >
            <ReceiptText size={15} /> Sales Records
          </button>
        </div>

        <div className="h-4 w-[1px] bg-[rgba(255,255,255,0.11)] mx-1.5" />

        {/* Admin and Manager exclusive tabs */}
        {(currentUser.role === 'Admin' || currentUser.role === 'Manager') && (
          <>
            <button 
              onClick={() => {
                setLowStockOnlyView(false);
                posActions.setView('INVENTORY');
              }} 
              className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 relative cursor-pointer ${
                viewMode === 'INVENTORY' 
                  ? 'nav-item-active' 
                  : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
              }`}
            >
              <Grid2x2 size={15} /> Inventory
              {lowStockCount > 0 && (
                <span 
                  onClick={(e) => {
                    e.stopPropagation();
                    setLowStockOnlyView(true);
                    posActions.setView('INVENTORY');
                  }}
                  className="ml-1 px-1.5 py-0.2 rounded text-[9px] font-mono font-bold bg-status-amber/20 text-status-amber border border-status-amber/40 hover:bg-status-amber/30 transition-colors cursor-pointer"
                  title={`${lowStockCount} items have low stock (≤ 5 units). Click to view.`}
                >
                  {lowStockCount} LOW
                </span>
              )}
            </button>
            <button 
              onClick={() => posActions.setView('CUSTOMERS')} 
              className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
                viewMode === 'CUSTOMERS' 
                  ? 'nav-item-active' 
                  : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
              }`}
            >
              <Book size={15} /> Customers & Khata
            </button>
            <button 
              onClick={() => posActions.setView('VENDORS')} 
              className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
                viewMode === 'VENDORS' 
                  ? 'nav-item-active' 
                  : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
              }`}
            >
              <Box size={15} /> Vendors & POs
            </button>
            <button 
              onClick={() => posActions.setView('BARCODE_PRINT')} 
              className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
                viewMode === 'BARCODE_PRINT' 
                  ? 'nav-item-active' 
                  : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
              }`}
            >
              <Printer size={15} /> Barcode Printer
            </button>
          </>
        )}

        {/* Admin exclusive tabs */}
        {currentUser.role === 'Admin' && (
          <button 
            onClick={() => posActions.setView('ANALYTICS')} 
            className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
              viewMode === 'ANALYTICS' 
                ? 'nav-item-active' 
                : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
            }`}
          >
            <BarChart3 size={15} /> Financials
          </button>
        )}

        <button 
          onClick={() => posActions.setView('EXPENSES')} 
          className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
            viewMode === 'EXPENSES' 
              ? 'nav-item-active' 
              : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
          }`}
        >
          <CircleDollarSign size={15} /> Expenses
        </button>

        <button 
          onClick={() => posActions.setView('DAILY_CASH')} 
          className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
            viewMode === 'DAILY_CASH' 
              ? 'nav-item-active' 
              : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
          }`}
        >
          <Calendar size={15} /> Daily Cash
        </button>

        <button 
          onClick={() => posActions.setView('DAILY_RECORDS')} 
          className={`px-3 py-1.5 rounded-lg text-xs font-semibold transition-all flex items-center gap-2 cursor-pointer ${
            viewMode === 'DAILY_RECORDS' 
              ? 'nav-item-active' 
              : 'text-content-muted hover:text-white hover:bg-canvas-card/60'
          }`}
        >
          <SquareMenu size={15} /> Daily Records
        </button>
      </div>

      {/* Right: Updater & User session */}
      <div className="flex items-center gap-2 ml-auto">
        {updateInfo?.status === 'downloaded' && (
          <button
            onClick={() => window.api.quitAndInstallUpdate()}
            className="px-3 py-1.5 rounded-lg font-bold text-xs bg-status-emerald hover:brightness-110 text-canvas flex items-center gap-1.5 animate-pulse cursor-pointer shadow-sm"
            title="Click to restart and apply new version"
          >
            <Sparkles size={14} /> Restart POS ({updateInfo.version || 'New'})
          </button>
        )}

        {/* Cloud backup to Google Drive (v2.6.12). Hidden in test mode:
            test data must never reach the owner's Drive. */}
        {!appMode.testMode && cloudBackup && (
          <button
            onClick={handleCloudBackupNow}
            disabled={cloudBackupBusy}
            className="px-2.5 py-1.5 rounded-lg text-xs font-medium text-content-secondary hover:text-white hover:bg-canvas-card/60 border border-transparent hover:border-canvas-hover transition flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
            title={
              !cloudBackup.configured
                ? 'Drive backup is not set up in this build yet (needs the Google OAuth client ID + Drive API, then one Google sign-in). Local daily backups still run.'
                : !cloudBackup.signedIn
                  ? 'Click to sign in with Google and back up the database to Drive.'
                  : cloudBackup.driveScope === false
                    ? 'Click to sign in with Google again — the Drive permission was added after your last sign-in.'
                    : cloudBackup.lastUploadAt
                      ? `Last Drive backup: ${new Date(cloudBackup.lastUploadAt).toLocaleString()}. Click to back up now.`
                      : 'No Drive backup yet. Click to back up now.'
            }
          >
            <Cloud size={13} className={!cloudBackup.configured ? 'text-status-amber' : cloudBackup.lastUploadAt ? 'text-status-emerald' : 'text-content-secondary'} />
            <span className={!cloudBackup.configured ? 'text-status-amber' : undefined}>
              {cloudBackupBusy
                ? 'Backing up…'
                : !cloudBackup.configured
                  ? 'Drive backup: setup needed'
                  : !cloudBackup.signedIn
                    ? 'Drive backup: sign-in needed'
                    : cloudBackup.driveScope === false
                      ? 'Drive backup: re-sign-in needed'
                      : cloudBackup.lastUploadAt
                        ? `Drive backup: ${new Date(cloudBackup.lastUploadAt).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}`
                        : 'Drive backup: never'}
            </span>
          </button>
        )}

        {/* Local backups: list + restore (v2.6.12). */}
        <button
          onClick={openBackupsDialog}
          className="px-2.5 py-1.5 rounded-lg text-xs font-medium text-content-secondary hover:text-white hover:bg-canvas-card/60 border border-transparent hover:border-canvas-hover transition flex items-center gap-1.5 cursor-pointer"
          title="Local database backups (one per day, 30 kept). Restoring takes a safety backup of the current database first, then relaunches."
        >
          <History size={13} />
          <span>Backups</span>
        </button>

        {/* Manual Check For Updates */}
        <button
          onClick={async () => {
            if (isCheckingUpdate) return;
            setIsCheckingUpdate(true);
            // (toasts auto-dismiss; nothing to clear)
            // Safety net: never leave the button stuck spinning if the updater
            // produces no status event (offline / unsupported platform).
            const resetTimer = setTimeout(() => setIsCheckingUpdate(false), 30000);
            try {
              const res = await window.api.checkForUpdates();
              if (res.message) {
                toast.success(res.message);
              }
              if (res.error) {
                toast.error(res.error);
              }
              // Progress streams through onUpdaterStatus; stop the spinner now
              // when the check could not even start.
              if (res.success === false) {
                clearTimeout(resetTimer);
                setIsCheckingUpdate(false);
              }
            } catch (err: unknown) {
              clearTimeout(resetTimer);
              const errMessage = err instanceof Error ? err.message : String(err);
              toast.error(errMessage || 'Failed to check for updates.');
              setIsCheckingUpdate(false);
            }
          }}
          disabled={isCheckingUpdate}
          className="px-2.5 py-1.5 rounded-lg text-xs font-medium text-content-secondary hover:text-white hover:bg-canvas-card/60 border border-transparent hover:border-canvas-hover transition flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
          title="Check GitHub for newer version of MART POS"
        >
          <RefreshCw size={13} className={isCheckingUpdate ? 'animate-spin text-indigo-400' : ''} />
          <span>{isCheckingUpdate ? 'Checking...' : 'Check Updates'}</span>
        </button>

        {/* User Session & Logout */}
        <div className="flex items-center gap-2 pl-2 border-l border-[rgba(255,255,255,0.11)]">
          <span className="text-xs text-content-secondary font-medium hidden sm:inline">
            <span className="text-content-primary font-semibold">{currentUser.name}</span> ({currentUser.role})
          </span>
          <button 
            onClick={() => { window.api.logout().catch(() => undefined); posActions.setUser(null); }} 
            className="px-2.5 py-1.5 rounded-lg text-xs font-medium text-status-coral hover:text-status-coral hover:bg-status-coral/10 border border-status-coral/20 transition flex items-center gap-1.5 cursor-pointer"
            title="Lock POS / Logout Current User"
          >
            <Lock size={14} /> Lock
          </button>
        </div>
      </div>
    </nav>
      {/* Reserved band for the fixed status pill (LicenseGate, bottom-3):
          without this the pill floats on top of the nav row and covers nav
          labels. In flow here, it pushes the nav up into its own fully
          visible band; the pill sits in this empty band below it. */}
      <div className="pill-clearance" aria-hidden="true" />
      {/* Backups dialog + restore confirmation (mounted with the navbar,
          so they are available on every view). */}
      <Modal
        open={backupsOpen}
        onClose={() => setBackupsOpen(false)}
        title="Database backups"
        subtitle="One local backup per day (30 kept). The newest is also uploaded to Google Drive when Drive backup is set up. Restoring takes a safety backup of the current database first, then relaunches the app."
        size="md"
      >
        {localBackups.length === 0 ? (
          <p className="text-sm text-content-secondary">No local backups yet. The first one is created automatically on launch.</p>
        ) : (
          <div className="flex flex-col gap-2">
            {localBackups.map((b) => (
              <div key={b.name} className="flex items-center gap-3 px-3 py-2 rounded-lg border border-canvas-card">
                <div className="flex-1 min-w-0">
                  <p className="text-xs font-semibold text-content-primary truncate">{b.name}</p>
                  <p className="text-[11px] text-content-secondary">
                    {new Date(b.mtimeMs).toLocaleString()} • {(b.size / 1048576).toFixed(1)} MB
                  </p>
                </div>
                <button
                  onClick={() => setPendingRestore(b.name)}
                  className="px-2.5 py-1 rounded-lg text-xs font-bold bg-status-coral/15 hover:bg-status-coral/25 text-status-coral border border-status-coral/30 cursor-pointer"
                >
                  Restore
                </button>
              </div>
            ))}
          </div>
        )}
      </Modal>
      <ConfirmDialog
        open={pendingRestore !== null}
        onClose={() => setPendingRestore(null)}
        onConfirm={async () => {
          const name = pendingRestore;
          setPendingRestore(null);
          if (!name) return;
          const res = await window.api.restoreBackup(name).catch(() => ({ ok: false, error: 'restore-failed' }));
          if (!res.ok) {
            toast.error(
              res.error === 'safety-backup-failed'
                ? 'Restore cancelled: the safety backup of the current database could not be taken.'
                : res.error === 'restore-validation-integrity-check-failed'
                  ? 'Restore refused: that backup file failed its integrity check. The current database was not changed.'
                  : res.error === 'restore-validation-missing-core-table'
                    ? 'Restore refused: that backup file is missing shop tables, so it is not a database this app can restore. The current database was not changed.'
                    : res.error === 'restore-validation-empty-backup'
                      ? 'Restore refused: that backup has no shop records in it. Restoring it would empty the shop. The current database was not changed.'
                      : 'Restore failed. The current database was not changed.',
            );
          }
          // On success the main process relaunches the app; no toast needed.
        }}
        title="Restore this backup?"
        message="The current database will be backed up first (so this restore can itself be undone), then replaced with the chosen snapshot and the app will restart. Unsaved work in this window will be lost."
        confirmLabel="Restore backup"
      />
    </>
  );

  // Render Barcode Print Manager View
  if (viewMode === 'BARCODE_PRINT') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0 enterprise-card rounded-xl border-canvas-card">
          <BarcodePrintManager />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render Inventory View
  if (viewMode === 'INVENTORY') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit selection:bg-white/30 bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <InventoryManager 
            initialLowStockOnly={lowStockOnlyView} 
            onProductsUpdated={loadProducts}
          />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render CRM/Customer View
  if (viewMode === 'CUSTOMERS') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <CustomerManager />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render Vendor View
  if (viewMode === 'VENDORS') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <VendorManager />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render Analytics View
  if (viewMode === 'ANALYTICS') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <AnalyticsDashboard />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render Sales Records View
  if (viewMode === 'SALES_RECORD') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <SalesRecordManager />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render Expenses View
  if (viewMode === 'EXPENSES') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <ExpenseManager currentUser={currentUser} />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render Daily Cash View
  if (viewMode === 'DAILY_CASH') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <DailyCashView />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render Daily Records View (view-only: daily closings + items to bring)
  if (viewMode === 'DAILY_RECORDS') {
    return (
      <div className="h-screen w-full flex flex-col font-outfit bg-transparent p-2.5 gap-2 overflow-hidden">
        <div className="flex-1 overflow-hidden min-h-0">
          <DailyRecordsView />
        </div>
        {renderNavbar()}
      </div>
    );
  }

  // Render POS View
  return (
    <div className="flex flex-col h-screen font-sans bg-transparent p-3 gap-2.5 overflow-hidden">
      <div className="flex flex-1 overflow-hidden gap-3 rounded-2xl">
        {/* Left side: Collapsible Product Catalog Panel */}
        {isCatalogOpen && (
          <div className="w-[420px] flex flex-col enterprise-card rounded-xl overflow-hidden relative z-10 border-canvas-card animate-in slide-in-from-left-3 duration-200">
            <header className="p-4 border-b border-canvas-card bg-canvas-subtle/80 backdrop-blur-md flex justify-between items-center">
              <h2 className="text-xs font-bold uppercase tracking-wider text-content-primary">{t('Product Catalog')}</h2>
              <button 
                onClick={() => setIsCatalogOpen(false)}
                className="text-xs text-content-secondary hover:text-white font-medium"
              >
                {t('Close')}
              </button>
            </header>
            <ProductGrid products={products} onAddToCart={addToCart} />
          </div>
        )}

        {/* Center: Streamlined active scanned order list (Primary Panel) */}
        <div className="flex-1 flex flex-col enterprise-card rounded-xl overflow-hidden relative z-10 border-canvas-card">
          <header className="p-4 border-b border-canvas-card bg-canvas-subtle/80 sticky top-0 z-20 flex justify-between items-center backdrop-blur-md">
            <div className="flex items-center gap-3">
              <img src={logoImg} alt="SS Mart Logo" className="w-10 h-10 rounded-lg border border-canvas-hover object-cover shadow-sm" />
              <div>
                <div className="flex items-center gap-2">
                  <h1 className="text-base font-bold tracking-tight text-white">{t('SS MART POS')}</h1>
                  {/* Cloud Status Indicator */}
                  <span className={`inline-flex items-center gap-1.5 px-2 py-0.5 rounded text-[10px] font-bold tracking-wider border uppercase ${
                    isOnline
                      ? 'bg-status-emerald/10 text-status-emerald border-status-emerald/30'
                      : 'bg-status-coral/10 text-status-coral border-status-coral/30 animate-pulse'
                  }`}>
                    <span className={`w-1.5 h-1.5 rounded-full ${
                      isOnline ? 'bg-status-emerald' : 'bg-status-coral'
                    }`} />
                    {isOnline ? 'Online' : syncStatus === 'AUTH_BLOCKED' ? 'Sync blocked' : 'Offline'}
                  </span>
                  {/* Failed cloud writes since launch (genuine write failures only — offline queueing does not count) */}
                  {syncHealth.failedWrites > 0 && (
                    <span
                      className="inline-flex items-center gap-1 px-2 py-0.5 rounded text-[10px] font-bold tracking-wider border uppercase bg-status-coral/10 text-status-coral border-status-coral/30"
                      title={`Cloud writes that failed since launch (not offline queueing)${syncHealth.lastFailedWriteSection ? ` — latest failure in: ${syncHealth.lastFailedWriteSection}` : ''}. Check the console log for the failing operation.`}
                    >
                      Failed writes: {syncHealth.failedWrites}{syncHealth.lastFailedWriteSection ? ` (${syncHealth.lastFailedWriteSection})` : ''}
                    </span>
                  )}
                  {/* Print spooler queue status */}
                  <PrintQueueBadge />
                </div>
                <p className="text-[11px] text-content-secondary font-mono mt-0.5 truncate" title={`Terminal ID: #01 • Cashier: ${currentUser.name} • Last sync: ${lastSyncLabel}${sectionSyncLabel ? ` • ${sectionSyncLabel}` : ''}`}>Terminal ID: #01 • Cashier: {currentUser.name} • Last sync: {lastSyncLabel}</p>
                {sectionSyncLabel && (
                  <p className="text-[10px] text-content-tertiary font-mono truncate" title={sectionSyncLabel}>Sync: {sectionSyncLabel}</p>
                )}
              </div>
            </div>

            <div className="flex items-center gap-3">
              {/* Manual sync (v2.7.5): one on-demand full pass. The
                  header label refreshes from the sync-health events. */}
              <button
                onClick={handleSyncNow}
                disabled={isSyncingNow}
                title="Sync now with the cloud"
                className="px-3 py-1.5 rounded-lg text-xs font-semibold text-content-secondary hover:bg-canvas-card/60 border border-canvas-hover cursor-pointer disabled:opacity-50 flex items-center gap-1.5"
              >
                <RefreshCw size={13} className={isSyncingNow ? 'animate-spin' : ''} />
                {isSyncingNow ? 'Syncing…' : 'Sync now'}
              </button>
              {/* Custom Item Button (Mobile Parity) */}
              <button
                onClick={() => setIsCustomItemOpen(true)}
                className="px-3.5 py-1.5 rounded-lg font-semibold transition-all flex items-center gap-1.5 text-xs cursor-pointer bg-indigo-600/20 hover:bg-indigo-600/30 text-indigo-200 border border-indigo-500/40 hover:border-indigo-500/60 shadow-sm"
                title="Add ad-hoc or custom item to current order (F3)"
              >
                <PlusCircle size={15} /> Custom Item (F3)
              </button>

              {/* Catalog toggler */}
              <button 
                onClick={() => setIsCatalogOpen(!isCatalogOpen)}
                className={`px-3.5 py-1.5 rounded-lg font-medium transition-all flex items-center gap-2 text-xs cursor-pointer ${
                  isCatalogOpen 
                    ? 'nav-item-active'
                    : 'text-content-secondary hover:text-white bg-canvas-card/80 border border-canvas-hover hover:border-canvas-hover'
                }`}
              >
                <LayoutGrid size={15} /> {isCatalogOpen ? 'Close Catalog' : 'Catalog (F4)'}
              </button>

              {/* Live Interactive Catalog Search & Barcode Scan Bar */}
              <div ref={searchWrapperRef} className="relative group w-72">
                <form onSubmit={handleManualAdd}>
                  <div className="absolute inset-y-0 left-0 flex items-center pl-3 pointer-events-none text-content-secondary group-focus-within:text-indigo-400 transition-colors">
                    <PackageSearch size={16} />
                  </div>
                  <input 
                    ref={searchInputRef}
                    type="text" 
                    placeholder="Search product or scan barcode..." 
                    value={manualBarcode}
                    onFocus={() => {
                      if (manualBarcode.trim().length > 0) setIsSearchDropdownOpen(true);
                    }}
                    onChange={e => {
                      setManualBarcode(e.target.value);
                      setIsSearchDropdownOpen(e.target.value.trim().length > 0);
                    }}
                    onKeyDown={e => {
                      if (!isSearchDropdownOpen || matchingProducts.length === 0) return;
                      if (e.key === 'ArrowDown') {
                        e.preventDefault();
                        setSearchSelectedIndex(prev => (prev + 1) % matchingProducts.length);
                      } else if (e.key === 'ArrowUp') {
                        e.preventDefault();
                        setSearchSelectedIndex(prev => (prev - 1 + matchingProducts.length) % matchingProducts.length);
                      } else if (e.key === 'Escape') {
                        e.preventDefault();
                        setIsSearchDropdownOpen(false);
                      }
                    }}
                    className="w-full glass-input rounded-lg block pl-9 py-1.5 px-3 text-xs text-white"
                  />
                </form>

                {/* Live Catalog Search Dropdown Menu */}
                {isSearchDropdownOpen && matchingProducts.length > 0 && (
                  <div className="absolute left-0 right-0 top-full mt-1.5 bg-canvas-subtle/95 backdrop-blur-md border border-canvas-hover/80 rounded-xl shadow-2xl z-50 overflow-hidden max-h-72 overflow-y-auto divide-y divide-canvas-card/60 animate-in fade-in zoom-in-95 duration-100">
                    <div className="px-3 py-1.5 bg-canvas/60 text-[10px] font-semibold text-content-secondary uppercase tracking-wider flex justify-between items-center">
                      <span>Catalog Matches ({matchingProducts.length})</span>
                      <span className="text-[9px] font-mono text-content-muted">↑↓ select • Enter adds</span>
                    </div>
                    {matchingProducts.map((p, idx) => (
                      <div
                        key={p.id}
                        onMouseDown={e => {
                          e.preventDefault(); // prevent blur before click registers
                          if (addToCart(p)) toast.success(`Added "${p.name}" to cart`);
                          setManualBarcode('');
                          setIsSearchDropdownOpen(false);
                        }}
                        onMouseEnter={() => setSearchSelectedIndex(idx)}
                        className={`p-2.5 flex items-center justify-between cursor-pointer transition-colors ${
                          searchSelectedIndex === idx 
                            ? 'bg-indigo-600/25 border-l-2 border-indigo-500 text-white' 
                            : 'hover:bg-canvas-card/50 text-content-primary'
                        }`}
                      >
                        <div className="flex-1 min-w-0 pr-2">
                          <div className="text-xs font-semibold truncate leading-snug">{p.name}</div>
                          <div className="flex items-center gap-1.5 mt-0.5 text-[10px] text-content-secondary font-mono">
                            <span className="px-1.5 py-0.2 rounded bg-canvas-card text-content-secondary border border-canvas-hover/60 text-[9px]">{p.category}</span>
                            <span>{p.barcode || `#${p.id}`}</span>
                          </div>
                        </div>
                        <div className="text-right shrink-0">
                          <div className="text-xs font-bold font-mono text-indigo-300">Rs. {p.price.toFixed(2)}</div>
                          <div className={`text-[10px] font-medium font-mono ${p.stock <= 5 ? 'text-status-amber' : 'text-status-emerald'}`}>
                            {p.stock <= 0 ? 'Out of stock' : `${p.stock} in stock`}
                          </div>
                        </div>
                      </div>
                    ))}
                  </div>
                )}
              </div>
            </div>
          </header>

          {/* Notifications are rendered by ToastHost (mounted at the App root). */}

          <Cart cart={cart} onUpdateQty={updateQty} onRemoveItem={removeItem} />
        </div>

        {/* Right side: Checkout Summary Panel */}
        <div className="w-[380px] flex flex-col enterprise-card rounded-xl overflow-hidden relative z-20 border-canvas-card">
          <header className="p-4 border-b border-canvas-card bg-canvas-subtle/80 backdrop-blur-md">
            <h2 className="text-sm font-bold flex items-center gap-2 text-white">
              <ShoppingCart size={16} className="text-indigo-400" /> Checkout Summary
            </h2>
          </header>

          <OrderControls 
            onHold={handleHold} 
            onResume={handleResume} 
            onClear={() => setClearOrderConfirmOpen(true)} 
            isOrderHeld={heldCart !== null} 
            cartIsEmpty={cart.length === 0} 
          />

          {/* Quick Discount Selector */}
          {cart.length > 0 && (
            <div className="px-4 py-2.5 border-t border-canvas-card bg-canvas/40 flex-shrink-0">
              <span className="text-[10px] text-content-secondary font-semibold uppercase tracking-wider block mb-1.5">{t('Quick Promo / Discount')}</span>
              <div className="flex gap-1.5 overflow-x-auto scrollbar-none pb-0.5">
                {[
                  { label: '5%', type: 'pct', value: 0.05 },
                  { label: '10%', type: 'pct', value: 0.10 },
                  { label: '15%', type: 'pct', value: 0.15 },
                  { label: 'Rs. 100', type: 'flat', value: 100 },
                  { label: 'Rs. 500', type: 'flat', value: 500 },
                ].map((promo, idx) => {
                  const calculatedVal = promo.type === 'pct' ? subtotal * promo.value : promo.value;
                  const isActive = Math.abs(discount - calculatedVal) < 0.01;
                  return (
                    <button
                      key={idx}
                      onClick={() => {
                        posActions.setDiscountMajor(calculatedVal);
                      }}
                      className={`px-2.5 py-1 rounded text-[11px] font-mono font-medium whitespace-nowrap border transition-all cursor-pointer ${
                        isActive
                          ? 'bg-brand-200 text-canvas border-brand-300 shadow-sm'
                          : 'bg-canvas-card/80 border-canvas-hover text-content-secondary hover:text-white hover:border-canvas-hover'
                      }`}
                    >
                      {promo.label}
                    </button>
                  );
                })}
                {discount > 0 && (
                  <button
                    onClick={() => posActions.setDiscountMajor(0)}
                    className="px-2 py-1 rounded text-[10px] font-bold uppercase whitespace-nowrap bg-status-coral/10 border border-status-coral/20 text-status-coral hover:bg-status-coral/20 transition-all cursor-pointer"
                  >
                    {t('Clear')}
                  </button>
                )}
                {/* Custom amount (v2.7.5): presets alone could not
                    express e.g. Rs. 37. Clamped by setDiscountMajor. */}
                <input
                  type="number"
                  min={0}
                  step="0.01"
                  value={customDiscount}
                  onChange={(e) => setCustomDiscount(e.target.value)}
                  onBlur={applyCustomDiscount}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter') {
                      e.preventDefault();
                      applyCustomDiscount();
                    }
                  }}
                  placeholder="Custom Rs."
                  aria-label="Custom discount amount in rupees"
                  className="w-24 px-2 py-1 rounded text-[11px] font-mono bg-canvas-card/80 border border-canvas-hover text-content-primary placeholder:text-content-muted outline-none focus:border-brand-300"
                />
              </div>
            </div>
          )}

          <div className="p-5 border-t border-canvas-card bg-canvas/70 flex-1 flex flex-col justify-end">
            <div className="space-y-2.5 mb-5 relative z-10">
              <div className="flex justify-between items-center text-xs text-content-secondary font-medium">
                <span>{t('Line Items')}</span>
                <span className="text-content-primary font-mono">{totalItems}</span>
              </div>
              <div className="flex justify-between items-center text-xs text-content-secondary font-medium">
                <span>{t('Subtotal')}</span>
                <span className="text-content-primary font-mono tabular-nums">Rs. {subtotal.toFixed(2)}</span>
              </div>
              {activeDiscount > 0 && (
                <div className="flex justify-between items-center text-xs text-status-amber font-medium">
                  <span>{t('Promo Discount')}</span>
                  <span className="font-mono tabular-nums">-Rs. {activeDiscount.toFixed(2)}</span>
                </div>
              )}

              <div className="flex justify-between items-baseline pt-3 mt-2 border-t border-canvas-card">
                <div>
                  <span className="text-xs uppercase tracking-wider text-content-secondary font-bold block">{t('Amount Due')}</span>
                  <span className="text-[10px] text-content-muted font-mono">Tax Incl.</span>
                </div>
                <span className="tabular-nums tracking-tight text-white whitespace-nowrap">
                  <span className="text-[11px] font-bold tracking-[0.25em] text-content-muted align-middle mr-2">RS</span>
                  <span className="text-[32px] leading-none font-display">{totalAmount.toFixed(2)}</span>
                </span>
              </div>
            </div>
            
            <button 
              onClick={() => {
                window.api.getNextSaleId().then(nextId => {
                  setNextSaleId(nextId);
                  setIsPaymentOpen(true);
                }).catch(() => {
                  setIsPaymentOpen(true);
                });
              }}
              disabled={cart.length === 0}
              className="btn-checkout-platinum w-full py-3 font-extrabold transition-all flex justify-center items-center gap-2 cursor-pointer disabled:cursor-not-allowed active:scale-[0.99]"
            >
              <Printer size={18} />
              <span className="tracking-wide text-xs uppercase font-bold">{t('CHECKOUT (F1 / Space)')}</span>
            </button>
          </div>
        </div>
      </div>

      {/* Cashier POS Keyboard Shortcuts Bar */}
      <div className="flex items-center justify-center gap-6 text-[11px] font-medium text-content-secondary bg-canvas-subtle/80 border border-canvas-card py-1.5 px-4 rounded-lg self-center">
        <span className="flex items-center gap-1.5"><kbd className="px-1.5 py-0.5 bg-canvas-card text-content-primary rounded font-mono border border-canvas-hover text-[10px]">F1</kbd> or <kbd className="px-1.5 py-0.5 bg-canvas-card text-content-primary rounded font-mono border border-canvas-hover text-[10px]">Space</kbd> Pay</span>
        <span className="text-status-slate">•</span>
        <span className="flex items-center gap-1.5"><kbd className="px-1.5 py-0.5 bg-canvas-card text-content-primary rounded font-mono border border-canvas-hover text-[10px]">F2</kbd> Hold/Resume</span>
        <span className="text-status-slate">•</span>
        <span className="flex items-center gap-1.5"><kbd className="px-1.5 py-0.5 bg-canvas-card text-content-primary rounded font-mono border border-canvas-hover text-[10px]">F3</kbd> Custom Item</span>
        <span className="text-status-slate">•</span>
        <span className="flex items-center gap-1.5"><kbd className="px-1.5 py-0.5 bg-canvas-card text-content-primary rounded font-mono border border-canvas-hover text-[10px]">F4</kbd> Catalog</span>
        <span className="text-status-slate">•</span>
        <span className="flex items-center gap-1.5"><kbd className="px-1.5 py-0.5 bg-canvas-card text-content-primary rounded font-mono border border-canvas-hover text-[10px]">Esc</kbd> Void / Close</span>
      </div>
      
      {/* Navigation Bar at Bottom */}
      {renderNavbar()}

      {/* Payment Modal Overlay */}
      {isPaymentOpen && (
        <PaymentModal
          subtotal={totals.subtotal}
          tax={totals.tax}
          discount={fromMinor(discountMinor)}
          total={totals.total}
          items={cart}
          onClose={() => setIsPaymentOpen(false)}
          onConfirm={handleCheckoutConfirm}
          nextSaleId={nextSaleId}
        />
      )}

      {/* Custom Item Modal */}
      <CustomItemModal
        isOpen={isCustomItemOpen}
        onClose={() => setIsCustomItemOpen(false)}
        onAdd={handleAddCustomItem}
        existingCategories={existingCategories}
      />

      {/* Quick Add Modal on Scanning Unregistered Barcode */}
      {isQuickAddOpen && (
        <ProductFormModal
          product={scannedNewProduct}
          existingCategories={existingCategories}
          onClose={() => {
            setIsQuickAddOpen(false);
            setScannedNewProduct(null);
          }}
          onSave={handleSaveQuickProduct}
        />
      )}
      <ConfirmDialog
        open={clearOrderConfirmOpen}
        onClose={() => setClearOrderConfirmOpen(false)}
        onConfirm={handleClear}
        title="Void order"
        message="Are you sure you want to void this order?"
        confirmLabel="Void order"
      />
    </div>
  );
};

/** App wrapped in the device-locked licensing gate (trial / activation / revocation). */
const App: React.FC = () => (
  <LicenseGate>
    <AppContent />
    <ToastHost />
  </LicenseGate>
);

export default App;
