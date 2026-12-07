// See the Electron documentation for details on how to use preload scripts:
// https://www.electronjs.org/docs/latest/tutorial/process-model#preload-scripts

import { contextBridge, ipcRenderer } from 'electron';
import { 
  CheckoutItem, 
  PaymentData, 
  Product, 
  Customer, 
  User, 
  Vendor, 
  POItemInput, 
  WhatsAppConfig, 
  UpdaterStatusData 
} from './types';

contextBridge.exposeInMainWorld('api', {
  // Licensing
  getLicenseState: () => ipcRenderer.invoke('get-license-state'),
  getDeviceFingerprint: () => ipcRenderer.invoke('get-device-fingerprint'),
  activateProductKey: (key: string) => ipcRenderer.invoke('license:activate-key', key),
  getDeviceCode: () => ipcRenderer.invoke('license:get-device-code'),
  deactivateProductKey: () => ipcRenderer.invoke('license:deactivate-key'),
  googleSignIn: () => ipcRenderer.invoke('license:google-signin') as Promise<{ email: string; boundState: unknown }>,
  googleSignOut: () => ipcRenderer.invoke('license:google-signout'),
  getGoogleUser: () => ipcRenderer.invoke('license:google-user') as Promise<string | null>,

  // Test profile, cloud backup & restore (v2.6.12)
  getAppMode: () => ipcRenderer.invoke('get-app-mode'),
  enterTestMode: () => ipcRenderer.invoke('enter-test-mode'),
  exitTestMode: () => ipcRenderer.invoke('exit-test-mode'),
  seedTestData: () => ipcRenderer.invoke('seed-test-data'),
  getLocalBackups: () => ipcRenderer.invoke('get-local-backups'),
  restoreBackup: (name: string) => ipcRenderer.invoke('restore-backup', name),
  getCloudBackupStatus: () => ipcRenderer.invoke('get-cloud-backup-status'),
  uploadCloudBackupNow: () => ipcRenderer.invoke('upload-cloud-backup-now'),

  getAllProducts: () => ipcRenderer.invoke('get-all-products'),
  getProduct: (barcode: string) => ipcRenderer.invoke('get-product', barcode),
  getNextSaleId: () => ipcRenderer.invoke('get-next-sale-id'),
  checkout: (data: { items: CheckoutItem[]; paymentData: PaymentData; userId?: number; cashierName?: string }) => ipcRenderer.invoke('checkout', data),
  addManualDailyClosingSale: (data: { total: number; cashAmount?: number; onlineAmount?: number; notes?: string; date?: string; cashierName?: string }) => ipcRenderer.invoke('add-manual-closing-sale', data),
  addProduct: (product: Omit<Product, 'id'>) => ipcRenderer.invoke('add-product', product),
  bulkAddProducts: (productsList: Array<Omit<Product, 'id'>>) => ipcRenderer.invoke('bulk-add-products', productsList),
  updateProduct: (id: number, product: Omit<Product, 'id'>) => ipcRenderer.invoke('update-product', id, product),
  // Phase 5 cost guard: cost-only update for the PO weighted-average offer.
  updateProductCostPrice: (id: number, costPrice: number) => ipcRenderer.invoke('update-product-cost-price', id, costPrice),
  bulkUpdateProducts: (updates: Array<{ id: number; cost_price: number; price: number; stock: number; category?: string }>) => ipcRenderer.invoke('bulk-update-products', updates),
  deleteProduct: (id: number) => ipcRenderer.invoke('delete-product', id),
  printReceipt: (data: { items: CheckoutItem[]; paymentData: PaymentData; saleId?: number; cashierName?: string }) => ipcRenderer.invoke('print-receipt', data),
  printBarcode: (product: Product, count?: number) => ipcRenderer.invoke('print-barcode', product, count),
  printBarcodesBatchA4: (items: Array<{ name: string; barcode: string; price: number | string; count: number }>) => ipcRenderer.invoke('print-barcodes-batch-a4', items),
  getAllCustomers: () => ipcRenderer.invoke('get-all-customers'),
  getCustomerByPhone: (phone: string) => ipcRenderer.invoke('get-customer-by-phone', phone),
  addCustomer: (customer: Omit<Customer, 'id' | 'points' | 'balance'> & { points?: number; balance?: number }) => ipcRenderer.invoke('add-customer', customer),
  updateCustomer: (id: number, customer: Omit<Customer, 'id'>) => ipcRenderer.invoke('update-customer', id, customer),
  deleteCustomer: (id: number) => ipcRenderer.invoke('delete-customer', id),
  getCustomerKhata: (customerId: number) => ipcRenderer.invoke('get-customer-khata', customerId),
  addCustomerLoanPayment: (data: { customerId: number; amount: number; paymentMethod?: string; notes?: string; wasoolFor?: string }) => ipcRenderer.invoke('add-customer-loan-payment', data),
  addCustomerLoanEntry: (data: { customerId: number; amount: number; notes?: string; paymentMethod?: string }) => ipcRenderer.invoke('add-customer-loan-entry', data),
  updateCustomerKhataEntry: (data: { id: number; amount: number; notes?: string; paymentMethod?: string }) => ipcRenderer.invoke('update-customer-khata-entry', data),
  deleteCustomerKhataEntry: (id: number) => ipcRenderer.invoke('delete-customer-khata-entry', id),
  clearAllKhata: () => ipcRenderer.invoke('clear-all-khata'),
  verifyUserPin: (pin: string) => ipcRenderer.invoke('verify-user-pin', pin),
  changeUserPin: (userId: number, newPin: string) => ipcRenderer.invoke('change-user-pin', userId, newPin),
  logout: () => ipcRenderer.invoke('logout'),
  clockIn: (userId: number) => ipcRenderer.invoke('clock-in', userId),
  clockOut: (shiftId: number) => ipcRenderer.invoke('clock-out', shiftId),
  getActiveShift: (userId: number) => ipcRenderer.invoke('get-active-shift', userId),
  onSyncStatusChanged: (callback: (status: string) => void) => {
    const handler = (_event: Electron.IpcRendererEvent, status: string) => callback(status);
    ipcRenderer.on('sync-status-changed', handler);
    return () => {
      ipcRenderer.removeListener('sync-status-changed', handler);
    };
  },
  syncNow: () => ipcRenderer.invoke('sync-now') as Promise<{ started: boolean }>,
  onCloudDataIngested: (callback: (collection: string) => void) => {
    const handler = (_event: Electron.IpcRendererEvent, collection: string) => callback(collection);
    ipcRenderer.on('cloud-data-ingested', handler);
    return () => {
      ipcRenderer.removeListener('cloud-data-ingested', handler);
    };
  },
  onSyncHealthChanged: (callback: (health: { lastSuccessfulSyncAt: number | null; failedWrites: number }) => void) => {
    const handler = (_event: Electron.IpcRendererEvent, health: { lastSuccessfulSyncAt: number | null; failedWrites: number }) => callback(health);
    ipcRenderer.on('sync-health-changed', handler);
    return () => {
      ipcRenderer.removeListener('sync-health-changed', handler);
    };
  },
  getSalesAnalytics: () => ipcRenderer.invoke('get-sales-analytics'),
  getAllSales: () => ipcRenderer.invoke('get-all-sales'),
  getSalesPage: (filter: { search?: string; status?: string }, limit: number, offset: number) => ipcRenderer.invoke('get-sales-page', filter, limit, offset),
  getSalesStats: () => ipcRenderer.invoke('get-sales-stats'),
  getSalesExport: (filter: { search?: string; status?: string }) => ipcRenderer.invoke('get-sales-export', filter),
  returnSaleItems: (saleId: number, returnsList: { productId: number; qtyToReturn: number }[]) => ipcRenderer.invoke('return-sale-items', saleId, returnsList),
  deleteSale: (saleId: number) => ipcRenderer.invoke('delete-sale', saleId),
  
  // Expenses tracking
  getAllExpenses: () => ipcRenderer.invoke('get-all-expenses'),
  getDailyCashData: (range?: { from: string; to: string }) => ipcRenderer.invoke('get-daily-cash-data', range),
  getDailyClosings: () => ipcRenderer.invoke('get-daily-closings'),
  getItemsToBring: () => ipcRenderer.invoke('get-items-to-bring'),
  addExpense: (expense: { amount: number; description: string; category: string; loggedBy: string; paymentMethod?: string }) => ipcRenderer.invoke('add-expense', expense),
  updateExpense: (id: number, expense: { amount: number; description: string; category: string; loggedBy: string; paymentMethod?: string }) => ipcRenderer.invoke('update-expense', id, expense),
  deleteExpense: (id: number) => ipcRenderer.invoke('delete-expense', id),

  // User Management
  getAllUsers: () => ipcRenderer.invoke('get-all-users'),
  addUser: (user: Omit<User, 'id'>) => ipcRenderer.invoke('add-user', user),
  updateUser: (id: number, user: Omit<User, 'id'>) => ipcRenderer.invoke('update-user', id, user),
  deleteUser: (id: number) => ipcRenderer.invoke('delete-user', id),

  // Vendors & Purchase Orders
  getAllVendors: () => ipcRenderer.invoke('get-all-vendors'),
  addVendor: (vendor: Omit<Vendor, 'id'>) => ipcRenderer.invoke('add-vendor', vendor),
  updateVendor: (id: number, vendor: Omit<Vendor, 'id'>) => ipcRenderer.invoke('update-vendor', id, vendor),
  deleteVendor: (id: number) => ipcRenderer.invoke('delete-vendor', id),
  getAllPurchaseOrders: () => ipcRenderer.invoke('get-all-purchase-orders'),
  createPurchaseOrder: (vendorId: number, items: POItemInput[], customTotalCost?: number, notes?: string, billUrl?: string) => ipcRenderer.invoke('create-purchase-order', vendorId, items, customTotalCost, notes, billUrl),
  receivePurchaseOrder: (poId: number) => ipcRenderer.invoke('receive-purchase-order', poId),
  deletePurchaseOrder: (poId: number) => ipcRenderer.invoke('delete-purchase-order', poId),
  addVendorPayment: (payment: { poId: number; vendorId: number; amount: number; paymentMethod?: string; notes?: string; receiptUrl?: string }) => ipcRenderer.invoke('add-vendor-payment', payment),
  deleteVendorPayment: (paymentId: number) => ipcRenderer.invoke('delete-vendor-payment', paymentId),
  updateVendorPayment: (paymentId: number, updateData: { amount: number; paymentMethod?: string; notes?: string; receiptUrl?: string }) => ipcRenderer.invoke('update-vendor-payment', paymentId, updateData),
  deleteVendorOrderEntry: (entryId: number) => ipcRenderer.invoke('delete-vendor-order-entry', entryId),
  updateVendorOrderEntry: (entryId: number, updateData: { amount: number; notes?: string; billUrl?: string }) => ipcRenderer.invoke('update-vendor-order-entry', entryId, updateData),
  getVendorPayments: (vendorId?: number) => ipcRenderer.invoke('get-vendor-payments', vendorId),
  getVendorOrderEntries: (vendorId?: number) => ipcRenderer.invoke('get-vendor-order-entries', vendorId),

  // WhatsApp Automation
  sendWhatsAppMessage: (toPhone: string, messageText: string, config?: WhatsAppConfig) => ipcRenderer.invoke('send-whatsapp-message', toPhone, messageText, config),

  // Auto-Updater
  checkForUpdates: () => ipcRenderer.invoke('check-for-updates'),
  quitAndInstallUpdate: () => ipcRenderer.invoke('quit-and-install-update'),
  onUpdaterStatus: (callback: (data: UpdaterStatusData) => void) => {
    const handler = (_event: Electron.IpcRendererEvent, data: UpdaterStatusData) => callback(data);
    ipcRenderer.on('updater-status', handler);
    return () => {
      ipcRenderer.removeListener('updater-status', handler);
    };
  },

  // License enforcement push from main process (remote deactivation)
  onLicenseRevoked: (callback: () => void) => {
    const handler = () => callback();
    ipcRenderer.on('license-revoked', handler);
    return () => {
      ipcRenderer.removeListener('license-revoked', handler);
    };
  },

  // Print spooler
  getPrintQueueStatus: () => ipcRenderer.invoke('get-print-queue-status'),
  retryPrintQueue: () => ipcRenderer.invoke('retry-print-queue'),
  getPrinterSettings: () => ipcRenderer.invoke('get-printer-settings'),
  savePrinterSettings: (settings: { transport?: string; storeName?: string }) => ipcRenderer.invoke('save-printer-settings', settings),
  onPrintQueueChanged: (callback: (status: { queued: number; failed: number; sending: number }) => void) => {
    const handler = (_event: Electron.IpcRendererEvent, status: { queued: number; failed: number; sending: number }) => callback(status);
    ipcRenderer.on('print-queue-changed', handler);
    return () => {
      ipcRenderer.removeListener('print-queue-changed', handler);
    };
  },

  // Background legacy receipt print (v2.7.93): checkout no longer waits
  // for the OS-driver print, so a failed print arrives as this event
  // after the sale has already returned.
  onPrintFailed: (callback: (info: { saleId: number }) => void) => {
    const handler = (_event: Electron.IpcRendererEvent, info: { saleId: number }) => callback(info);
    ipcRenderer.on('print-failed', handler);
    return () => {
      ipcRenderer.removeListener('print-failed', handler);
    };
  }
});
