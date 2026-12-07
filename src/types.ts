export interface LicenseState {
  status: 'licensed' | 'trial' | 'expired';
  mode: 'licensed' | 'trial' | 'expired';
  licensedTo?: string;
  licenseKey?: string;
  expiresAt?: string;
  daysRemaining?: number;
  fingerprint: string;
  platform: string;
  checkedAt: string;
  lastValidated?: string;
  /** Cloud tenant routing: undefined = seller's legacy root, otherwise `tenants/<id>`. */
  tenantId?: string;
  /** 'master' = seller (root + full access); 'tenant' = a sold copy. */
  role?: 'master' | 'tenant';
  isMaster?: boolean;
  error?: string;
}

export interface Expense {
  id: number;
  amount: number;
  description: string;
  category: string;
  logged_by: string;
  timestamp: string;
  synced: number;
  /** v2.7.96: how the expense was paid ('Cash', 'Cash (Previous
   * Day)', 'Bank Transfer', ...). Absent on legacy rows — reads as
   * 'Cash', exactly like the phone's legacy rows. */
  payment_method?: string | null;
}

export interface Product {
  id: number;
  name: string;
  barcode: string;
  price: number;
  stock: number;
  category: string;
  cost_price: number;
}

export interface CartItem extends Product {
  qty: number;
}

/**
 * Minimal line shape accepted by the checkout / print IPC. The domain cart
 * (CartLine) maps to this at the App boundary; the main process validates
 * every field before it reaches SQLite.
 */
export interface CheckoutItem {
  id: number;
  name: string;
  barcode?: string;
  price: number;
  qty: number;
  stock?: number;
  category?: string;
}

export interface PaymentEntry {
  method: string;
  amount: number;
}

export interface Payment {
  id?: number;
  sale_id: number;
  method: string;
  amount: number;
}

export interface SaleItem {
  id?: number;
  sale_id: number;
  product_id: number;
  qty: number;
  price: number;
  returned_qty: number;
}

export interface PaymentData {
  subtotal: number;
  tax: number;
  discount: number;
  total: number;
  payments: PaymentEntry[];
  change: number;
  customerId?: number;
  skipReceipt?: boolean;
  /** Checkout-attempt id (v2.7.36): one UUID per modal open. A retried submit with the same id returns the original sale instead of a second one. */
  clientTxId?: string;
}

export interface CustomerKhataEntry {
  id: number;
  customer_id: number;
  sale_id?: number;
  type: 'LOAN' | 'PAYMENT';
  amount: number;
  notes?: string;
  payment_method?: string;
  timestamp: string;
  sale_total?: number;
  /** Which credit this Wasool repays (v2.7.97): 'today' / 'older' /
   * null (legacy). */
  wasool_for?: string | null;
}

export interface Customer {
  id: number;
  name: string;
  phone?: string;
  email?: string;
  points: number;
  balance?: number;
  /** Millisecond epoch of the last edit on any device; cloud-first sync guard (v2.6.11). */
  updated_at?: number;
}

export interface Vendor {
  id: number;
  name: string;
  contact?: string;
  category?: string;
}

export interface PurchaseOrderItem {
  id: number;
  po_id: number;
  product_id: number;
  qty: number;
  cost_price: number;
  product_name?: string;
  product_barcode?: string;
}

export interface VendorPayment {
  id: number;
  po_id: number;
  vendor_id: number;
  amount: number;
  payment_method: string;
  notes?: string;
  receipt_url?: string;
  timestamp: string;
  vendor_name?: string;
}

export interface VendorOrderEntry {
  id: number;
  po_id: number;
  vendor_id: number;
  amount: number;
  notes?: string;
  bill_url?: string;
  timestamp: string;
  vendor_name?: string;
}

export interface PurchaseOrder {
  id: number;
  vendor_id: number;
  status: 'Pending' | 'Received' | 'Cancelled';
  total_cost: number;
  paid_amount?: number;
  payment_status?: 'Unpaid' | 'Partially Paid' | 'Paid';
  notes?: string;
  bill_url?: string;
  timestamp: string;
  vendor_name?: string;
  items?: PurchaseOrderItem[];
  payments?: VendorPayment[];
  order_entries?: VendorOrderEntry[];
}

export interface User {
  id: number;
  pin: string;
  name: string;
  role: 'Cashier' | 'Manager' | 'Admin';
}

export interface Shift {
  id: number;
  user_id: number;
  clock_in: string;
  clock_out?: string;
}

export interface SaleItemDetails {
  id: number;
  sale_id: number;
  product_id: number;
  qty: number;
  price: number;
  returned_qty: number;
  product_name: string;
  product_barcode: string;
  product_category: string;
}

export interface Sale {
  id: number;
  subtotal: number;
  tax: number;
  discount: number;
  total: number;
  payment_method: string;
  amount_tendered: number;
  change_given: number;
  timestamp: string;
  synced: number;
  user_id?: number;
  cashier_name?: string;
  status: 'Completed' | 'Returned' | 'Partially Returned';
  refund_amount: number;
  items?: SaleItemDetails[];
  /** Split-tender lines, attached by getAllSales/getSalesPage. */
  payments?: Payment[];
}

export interface AnalyticsFinancials {
  revenue: number;
  refunds: number;
  cost: number;
  profit: number;
  orders: number;
  expenses: number;
}

export interface AnalyticsTrendItem {
  date?: string;
  month?: string;
  year?: string;
  revenue: number;
  refunds: number;
  cost: number;
  expenses?: number;
}

export interface AnalyticsData {
  summary: {
    totalRevenue: number;
    totalOrders: number;
    avgTicket: number;
  };
  salesByMethod: Array<{ method: string; value: number }>;
  topProducts: Array<{ name: string; qty: number; revenue: number }>;
  dailyTrend: Array<{ date: string; revenue: number; refunds: number; cost: number; expenses?: number }>;
  monthlyTrend: Array<{ month: string; revenue: number; refunds: number; cost: number; expenses?: number }>;
  yearlyTrend: Array<{ year: string; revenue: number; refunds: number; cost: number; expenses?: number }>;
  financials: {
    today: AnalyticsFinancials;
    month: AnalyticsFinancials;
    year: AnalyticsFinancials;
  };
}

export interface WhatsAppConfig {
  phoneNumberId?: string;
  accessToken?: string;
}

export interface POItemInput {
  productId: number;
  qty: number;
  costPrice: number;
  name?: string;
  barcode?: string;
}

export interface UpdaterStatusData {
  status: 'checking' | 'available' | 'up-to-date' | 'downloaded' | 'error';
  version?: string;
  releaseNotes?: string;
  error?: string;
}

// Phone-only nodes, mirrored locally by ingest only (no desktop writers).
// Cloud keys are the phone's millisecond-timestamp ids (TEXT, not INTEGER).
export interface DailyClosing {
  id: string;
  date: string; // YYYY-MM-DD
  total: number;
  cash_amount: number;
  online_amount: number;
  notes: string;
  logged_by: string;
  timestamp: string;
}

export interface ItemToBring {
  id: string;
  name: string;
  quantity: string;
  note: string;
  is_brought: number; // 0 | 1
  created_at: number | null; // epoch ms
  brought_at: number | null; // epoch ms
}

// Sync-health snapshot reported to the header (see src/core/syncHealth.ts).
export interface SyncHealthSnapshot {
  lastSuccessfulSyncAt: number | null; // epoch ms, null until the first success
  failedWrites: number; // genuine cloud-write failures since launch (not offline queueing)
  sections: Record<string, number>; // last success per section, epoch ms
  lastFailedWriteSection: string | null; // section of the latest failed write
}

declare global {
  interface Window {
    api: {
      getAllProducts: () => Promise<Product[]>;
      getProduct: (barcode: string) => Promise<Product | undefined>;
      getNextSaleId: () => Promise<number>;
      checkout: (data: { items: CheckoutItem[]; paymentData: PaymentData; userId?: number; cashierName?: string }) => Promise<{ success: boolean; saleId: number; printFailed?: boolean }>;
      addManualDailyClosingSale: (data: { total: number; cashAmount?: number; onlineAmount?: number; notes?: string; date?: string; cashierName?: string }) => Promise<{ success: boolean; saleId: number }>;
      addProduct: (product: Omit<Product, 'id'>) => Promise<number>;
      bulkAddProducts: (productsList: Array<Omit<Product, 'id'>>) => Promise<number>;
      updateProduct: (id: number, product: Omit<Product, 'id'>) => Promise<boolean>;
      // Phase 5 cost guard: cost-only update for the PO weighted-average offer.
      updateProductCostPrice: (id: number, costPrice: number) => Promise<boolean>;
      bulkUpdateProducts: (updates: Array<{ id: number; cost_price: number; price: number; stock: number; category?: string }>) => Promise<boolean>;
      deleteProduct: (id: number) => Promise<boolean>;
      printReceipt: (data: { items: CheckoutItem[]; paymentData: PaymentData; saleId?: number; cashierName?: string }) => Promise<boolean>;
      printBarcode: (product: Product, count?: number) => Promise<boolean>;
      printBarcodesBatchA4: (items: Array<{ name: string; barcode: string; price: number | string; count: number }>) => Promise<boolean>;
      
      // Sales History & Returns
      getAllSales: () => Promise<Sale[]>;
      getSalesPage: (filter: { search?: string; status?: string }, limit: number, offset: number) => Promise<{ sales: Sale[]; total: number }>;
      getSalesStats: () => Promise<{
        totalSalesCount: number; totalGrossRevenue: number; totalRefunds: number; netRevenue: number;
        todayGross: number; todayRefunds: number; todayNet: number; todayOrders: number;
        todayCash: number; todayOnline: number; todayKhata: number;
      }>;
      getSalesExport: (filter: { search?: string; status?: string }) => Promise<(Sale & { cashier_name?: string; itemCount: number })[]>;
      returnSaleItems: (saleId: number, returnsList: { productId: number; qtyToReturn: number }[]) => Promise<boolean>;
      deleteSale: (saleId: number) => Promise<boolean>;
      
      // CRM & Customer Khata / Loan
      getAllCustomers: () => Promise<Customer[]>;
      getCustomerByPhone: (phone: string) => Promise<Customer | undefined>;
      addCustomer: (customer: Omit<Customer, 'id' | 'points' | 'balance'> & { points?: number; balance?: number }) => Promise<number>;
      updateCustomer: (id: number, customer: Omit<Customer, 'id'>) => Promise<boolean>;
      deleteCustomer: (id: number) => Promise<boolean>;
      getCustomerKhata: (customerId: number) => Promise<CustomerKhataEntry[]>;
      addCustomerLoanPayment: (data: { customerId: number; amount: number; paymentMethod?: string; notes?: string; wasoolFor?: string }) => Promise<boolean>;
      addCustomerLoanEntry: (data: { customerId: number; amount: number; notes?: string; paymentMethod?: string }) => Promise<boolean>;
      updateCustomerKhataEntry: (data: { id: number; amount: number; notes?: string; paymentMethod?: string }) => Promise<{ success: boolean; customerId: number }>;
      deleteCustomerKhataEntry: (id: number) => Promise<{ success: boolean; customerId: number; syncId?: string }>;
      clearAllKhata: () => Promise<{ success: boolean; message?: string; error?: string }>;

      // Users & Shifts
      verifyUserPin: (pin: string) => Promise<{ id: number; name: string; role: string; mustChangePin: boolean } | undefined>;
      changeUserPin: (userId: number, newPin: string) => Promise<boolean>;
      logout: () => Promise<boolean>;
      clockIn: (userId: number) => Promise<number>;
      clockOut: (shiftId: number) => Promise<boolean>;
      getActiveShift: (userId: number) => Promise<Shift | undefined>;
      onSyncStatusChanged: (callback: (status: string) => void) => () => void;
      onSyncHealthChanged: (callback: (health: SyncHealthSnapshot) => void) => () => void;
      onCloudDataIngested: (callback: (collection: string) => void) => () => void;
      syncNow: () => Promise<{ started: boolean }>;
      getSalesAnalytics: () => Promise<AnalyticsData>;

      // Expense Tracking
      getAllExpenses: () => Promise<Expense[]>;
      // Daily Cash: one round trip returning every row the drawer
      // computation needs (see src/utils/dailyCash.ts DailyCashRows).
      // Optional range loads only the viewed month + previous month.
      getDailyCashData: (range?: { from: string; to: string }) => Promise<import('./utils/dailyCash').DailyCashRows>;
      // Daily Records (view-only): phone-mirrored closings + items to bring.
      getDailyClosings: () => Promise<import('./db').DailyClosingRow[]>;
      getItemsToBring: () => Promise<import('./db').ItemToBringRow[]>;
      addExpense: (expense: { amount: number; description: string; category: string; loggedBy: string; paymentMethod?: string }) => Promise<number>;
      updateExpense: (id: number, expense: { amount: number; description: string; category: string; loggedBy: string; paymentMethod?: string }) => Promise<boolean>;
      deleteExpense: (id: number) => Promise<boolean>;
      
      // User Management — getAllUsers never returns PIN material
      getAllUsers: () => Promise<Array<{ id: number; name: string; role: string; must_change_pin: number }>>;
      addUser: (user: Omit<User, 'id'>) => Promise<number>;
      updateUser: (id: number, user: Omit<User, 'id'>) => Promise<boolean>;
      deleteUser: (id: number) => Promise<boolean>;

      // Vendors & Purchase Orders
      getAllVendors: () => Promise<Vendor[]>;
      addVendor: (vendor: Omit<Vendor, 'id'>) => Promise<number>;
      updateVendor: (id: number, vendor: Omit<Vendor, 'id'>) => Promise<boolean>;
      deleteVendor: (id: number) => Promise<boolean>;
      getAllPurchaseOrders: () => Promise<PurchaseOrder[]>;
      createPurchaseOrder: (vendorId: number, items: POItemInput[], customTotalCost?: number, notes?: string, billUrl?: string) => Promise<number>;
      receivePurchaseOrder: (poId: number) => Promise<boolean>;
      deletePurchaseOrder: (poId: number) => Promise<boolean>;
      addVendorPayment: (payment: { poId: number; vendorId: number; amount: number; paymentMethod?: string; notes?: string; receiptUrl?: string }) => Promise<boolean>;
      deleteVendorPayment: (paymentId: number) => Promise<boolean>;
      updateVendorPayment: (paymentId: number, updateData: { amount: number; paymentMethod?: string; notes?: string; receiptUrl?: string }) => Promise<boolean>;
      deleteVendorOrderEntry: (entryId: number) => Promise<boolean>;
      updateVendorOrderEntry: (entryId: number, updateData: { amount: number; notes?: string; billUrl?: string }) => Promise<boolean>;
      getVendorPayments: (vendorId?: number) => Promise<VendorPayment[]>;
      getVendorOrderEntries: (vendorId?: number) => Promise<VendorOrderEntry[]>;

      // WhatsApp Background Automation
      sendWhatsAppMessage: (toPhone: string, messageText: string, config?: WhatsAppConfig) => Promise<{ success: boolean; error?: string }>;

      // Auto-Updater
      checkForUpdates: () => Promise<{ success: boolean; message?: string; error?: string }>;
      quitAndInstallUpdate: () => Promise<void>;
      onUpdaterStatus: (callback: (data: UpdaterStatusData) => void) => () => void;

      // Licensing (device-locked activation)
      getLicenseState: () => Promise<LicenseState>;
      getDeviceFingerprint: () => Promise<string>;
      onLicenseRevoked: (callback: () => void) => () => void;

      // Licensing — offline product keys (Ed25519) & device codes
      /** Activate with an Ed25519 product key. Resolves to the new license state. */
      activateProductKey?: (key: string) => Promise<LicenseState>;
      /** Short human-readable device code for manual activation. */
      getDeviceCode?: () => Promise<string>;
      /** Remove the locally activated product key (support flow). */
      deactivateProductKey?: () => Promise<boolean>;
      /**
       * Google sign-in for device binding. Opens the consent page; resolves
       * with the verified email. Binds any offline-activated key.
       */
      googleSignIn?: () => Promise<{ email: string; boundState: unknown }>;
      /** Forget the Google session on this device. */
      googleSignOut?: () => Promise<boolean>;
      /** Cached Google email for this device, if ever signed in. */
      getGoogleUser?: () => Promise<string | null>;

      // Test profile, cloud backup & restore (v2.6.12)
      getAppMode: () => Promise<{ testMode: boolean }>;
      enterTestMode: () => Promise<void>;
      exitTestMode: () => Promise<void>;
      seedTestData: () => Promise<{ ok: boolean; error?: string }>;
      getLocalBackups: () => Promise<Array<{ name: string; size: number; mtimeMs: number }>>;
      restoreBackup: (name: string) => Promise<{ ok: boolean; error?: string }>;
      getCloudBackupStatus: () => Promise<{
        configured: boolean;
        signedIn: boolean;
        driveScope: boolean | null;
        testMode: boolean;
        lastUploadAt: number | null;
        lastUploadName: string | null;
        lastAttemptAt: number | null;
        lastError: string | null;
      }>;
      uploadCloudBackupNow: () => Promise<{ ok: boolean; name?: string; error?: string }>;

      // Print spooler (fail-safe ESC/POS queue)
      getPrintQueueStatus: () => Promise<{ queued: number; failed: number; sending: number }>;
      retryPrintQueue: () => Promise<number>;
      getPrinterSettings: () => Promise<{ transport: string; storeName: string }>;
      savePrinterSettings: (settings: { transport?: string; storeName?: string }) => Promise<boolean>;
      onPrintQueueChanged: (
        callback: (status: { queued: number; failed: number; sending: number }) => void,
      ) => () => void;
      // Background legacy receipt print failure (v2.7.93): checkout
      // returns before the OS-driver print finishes, so a failed print
      // arrives as this event after the sale is saved.
      onPrintFailed: (callback: (info: { saleId: number }) => void) => () => void;
    };
  }
}
