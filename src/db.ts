import Database from 'better-sqlite3';
import path from 'path';
import fs from 'fs';
import { app } from 'electron';
import { Product, CartItem, PaymentEntry, Payment, Sale, SaleItem, SaleItemDetails, Customer, CustomerKhataEntry, PurchaseOrder, PurchaseOrderItem, VendorPayment, VendorOrderEntry } from './types';
import { hashPin, authenticatePin, toSafeUser, isHashed } from './main/security/pinAuth';
import { validatePin } from './core/validation';
import { findDuplicateSaleTx, recordSaleTx } from './core/saleTx';
import { createStatementCache } from './core/statementCache';
import type { SaleTxStore } from './core/saleTx';
import { isRealCustomerPhone } from './core/customerSync';
import {
  FINANCIALS_SQL,
  EXPENSES_TOTAL_SQL,
  trendQuery,
  dayRange,
  monthRange,
  yearRange,
  shiftMonthKey,
  localTodayKey,
  addDays,
} from './utils/analyticsQueries';
import {
  saleHeaderQuery,
  salesFilterClause,
  SALES_TOTALS_SQL,
  SALES_TODAY_SQL,
  type SalesPageFilter,
} from './utils/salesQueries';
import {
  closingTakesByDay,
  closedDayRefundPostsToToday,
  dayKey,
  tryParseCashMovementKind,
  type CashMovement,
} from './utils/dailyCash';

// Setup database in user data directory.
//
// TEST PROFILE (v2.6.12): launching with `--test-mode` (or
// SSPOS_TEST_MODE=1) uses a SEPARATE database under
// <userData>/test-profile/ and never touches the real shop database.
// argv/env are readable at import time, before any window exists, which
// is what makes the switch safe: the Database handle below is created
// exactly once, against the right file, for the whole launch.
export const isTestProfile: boolean =
  process.argv.includes('--test-mode') || process.env.SSPOS_TEST_MODE === '1';
const baseUserDataPath = app.getPath('userData');
export const appDataDir: string = isTestProfile
  ? path.join(baseUserDataPath, 'test-profile')
  : baseUserDataPath;
fs.mkdirSync(appDataDir, { recursive: true });
const dbPath = path.join(appDataDir, 'mart-pos.db');

export const db = new Database(dbPath);

// Prepared-statement cache for the hot paths (v2.7.93) — see
// src/core/statementCache.ts. Lazily prepared on first use, which is
// always after initDb()'s migrations in this process (one Database
// handle per launch), so no statement can predate a schema change.
// Only the functions below use it: per-row ingest loops and checkout.
// One-shot reads (getAll*) and dynamic-SQL paths keep fresh prepares:
// their cost is the table scan, not the compile.
const stmt = createStatementCache((sql: string) => db.prepare(sql));

export function initDb() {
  db.pragma('journal_mode = WAL');
  db.pragma('synchronous = NORMAL');
  db.pragma('temp_store = MEMORY');
  db.pragma('cache_size = -64000'); // 64MB SQLite Cache (Phase 3: WAL + NORMAL + 5s busy timeout already on above)
  db.pragma('mmap_size = 67108864'); // 64MB mmap
  db.pragma('busy_timeout = 5000'); // Wait up to 5s instead of failing instantly on lock contention
  db.pragma('foreign_keys = OFF'); // Legacy data allows dangling refs; avoids unexpected constraint aborts

  // Create tables & performance indexes
  db.exec(`
    CREATE TABLE IF NOT EXISTS products (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      barcode TEXT UNIQUE NOT NULL,
      price REAL NOT NULL,
      stock INTEGER NOT NULL DEFAULT 0,
      category TEXT NOT NULL DEFAULT 'General',
      cost_price REAL NOT NULL DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS sales (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      subtotal REAL NOT NULL,
      tax REAL NOT NULL DEFAULT 0,
      discount REAL NOT NULL DEFAULT 0,
      total REAL NOT NULL,
      payment_method TEXT NOT NULL DEFAULT 'Cash',
      amount_tendered REAL NOT NULL DEFAULT 0,
      change_given REAL NOT NULL DEFAULT 0,
      timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
      synced BOOLEAN DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS sale_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      sale_id INTEGER NOT NULL,
      product_id INTEGER NOT NULL,
      qty INTEGER NOT NULL,
      price REAL NOT NULL,
      FOREIGN KEY (sale_id) REFERENCES sales(id),
      FOREIGN KEY (product_id) REFERENCES products(id)
    );

    CREATE TABLE IF NOT EXISTS payments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      sale_id INTEGER NOT NULL,
      method TEXT NOT NULL,
      amount REAL NOT NULL,
      FOREIGN KEY (sale_id) REFERENCES sales(id)
    );

    CREATE TABLE IF NOT EXISTS sale_tx (
      tx_id TEXT PRIMARY KEY,
      sale_id INTEGER NOT NULL,
      created_at DATETIME DEFAULT CURRENT_TIMESTAMP
    );

    CREATE TABLE IF NOT EXISTS customers (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      phone TEXT UNIQUE,
      email TEXT,
      points INTEGER DEFAULT 0,
      balance REAL DEFAULT 0,
      updated_at INTEGER NOT NULL DEFAULT 0
    );

    CREATE TABLE IF NOT EXISTS customer_khata_entries (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      customer_id INTEGER NOT NULL,
      sale_id INTEGER,
      type TEXT NOT NULL, -- 'LOAN' (borrowed goods/sale on credit) or 'PAYMENT' (paid back loan)
      amount REAL NOT NULL,
      notes TEXT DEFAULT '',
      payment_method TEXT DEFAULT 'Cash',
      timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (customer_id) REFERENCES customers(id),
      FOREIGN KEY (sale_id) REFERENCES sales(id)
    );

    CREATE TABLE IF NOT EXISTS users (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      pin TEXT UNIQUE NOT NULL,
      name TEXT NOT NULL,
      role TEXT NOT NULL DEFAULT 'Cashier', -- Cashier, Manager, Admin
      must_change_pin INTEGER NOT NULL DEFAULT 0 -- 1 = force rotation on next login (seeded defaults)
    );

    CREATE TABLE IF NOT EXISTS shifts (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL,
      clock_in DATETIME DEFAULT CURRENT_TIMESTAMP,
      clock_out DATETIME,
      FOREIGN KEY (user_id) REFERENCES users(id)
    );

    CREATE TABLE IF NOT EXISTS vendors (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      contact TEXT,
      category TEXT
    );

    CREATE TABLE IF NOT EXISTS store_branches (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      location TEXT
    );

    CREATE TABLE IF NOT EXISTS expenses (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      amount REAL NOT NULL,
      description TEXT NOT NULL,
      category TEXT NOT NULL,
      logged_by TEXT NOT NULL,
      timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
      synced BOOLEAN DEFAULT 0,
      -- v2.7.96: how the expense was paid ('Cash', 'Cash (Previous
      -- Day)', 'Bank Transfer', ...). The desktop never stored a
      -- method before — legacy rows read as 'Cash', exactly as the
      -- phone's legacy rows do.
      payment_method TEXT
    );

    CREATE TABLE IF NOT EXISTS purchase_orders (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      vendor_id INTEGER NOT NULL,
      status TEXT NOT NULL DEFAULT 'Pending',
      total_cost REAL NOT NULL DEFAULT 0,
      paid_amount REAL NOT NULL DEFAULT 0,
      payment_status TEXT NOT NULL DEFAULT 'Unpaid',
      notes TEXT DEFAULT '',
      timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (vendor_id) REFERENCES vendors(id)
    );

    CREATE TABLE IF NOT EXISTS vendor_payments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      po_id INTEGER,
      vendor_id INTEGER NOT NULL,
      amount REAL NOT NULL,
      payment_method TEXT NOT NULL DEFAULT 'Cash',
      notes TEXT,
      timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (po_id) REFERENCES purchase_orders(id),
      FOREIGN KEY (vendor_id) REFERENCES vendors(id)
    );

    CREATE TABLE IF NOT EXISTS vendor_order_entries (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      po_id INTEGER NOT NULL,
      vendor_id INTEGER NOT NULL,
      amount REAL NOT NULL,
      notes TEXT,
      timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
      FOREIGN KEY (po_id) REFERENCES purchase_orders(id),
      FOREIGN KEY (vendor_id) REFERENCES vendors(id)
    );

    CREATE TABLE IF NOT EXISTS purchase_order_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      po_id INTEGER NOT NULL,
      product_id INTEGER NOT NULL,
      qty INTEGER NOT NULL,
      cost_price REAL NOT NULL,
      FOREIGN KEY (po_id) REFERENCES purchase_orders(id),
      FOREIGN KEY (product_id) REFERENCES products(id)
    );

    -- Phone-only nodes, mirrored locally by ingest ONLY (the desktop has no
    -- UI and no write paths for these features). Cloud keys are the phone's
    -- millisecond-timestamp ids, so the local id is TEXT, not INTEGER.
    -- A cloud child_removed is the only delete signal (see syncEngine).
    CREATE TABLE IF NOT EXISTS daily_closings (
      id TEXT PRIMARY KEY,
      date TEXT NOT NULL DEFAULT '',
      total REAL NOT NULL DEFAULT 0,
      cash_amount REAL NOT NULL DEFAULT 0,
      online_amount REAL NOT NULL DEFAULT 0,
      notes TEXT NOT NULL DEFAULT '',
      logged_by TEXT NOT NULL DEFAULT 'Admin',
      timestamp TEXT NOT NULL DEFAULT ''
    );

    CREATE TABLE IF NOT EXISTS items_to_bring (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      quantity TEXT NOT NULL DEFAULT '',
      note TEXT NOT NULL DEFAULT '',
      is_brought INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER,
      brought_at INTEGER
    );

    -- Manual drawer corrections, entered on the phone (Daily Cash >
    -- Adjust drawer cash) and mirrored here by ingest ONLY. The
    -- desktop has no write path for corrections. Cloud keys are the
    -- phone's push ids, so the local id is TEXT. The timestamp is
    -- noon local on the corrected day, so it buckets to that day.
    CREATE TABLE IF NOT EXISTS daily_cash_adjustments (
      id TEXT PRIMARY KEY,
      amount REAL NOT NULL DEFAULT 0,
      reason TEXT NOT NULL DEFAULT '',
      timestamp TEXT NOT NULL DEFAULT ''
    );

    -- Pool transfers / owner draws (Phase 2), entered on the phone
    -- (Daily Cash > Pool transfer) under the cash_movements RTDB
    -- node and mirrored here by ingest ONLY. The desktop has no
    -- write path for movements. Cloud keys are the phone's push ids,
    -- so the local id is TEXT. The timestamp is noon local on the
    -- movement day, so it buckets to that day.
    CREATE TABLE IF NOT EXISTS cash_movements (
      id TEXT PRIMARY KEY,
      kind TEXT NOT NULL DEFAULT '',
      source_pool TEXT NOT NULL DEFAULT 'cash',
      amount REAL NOT NULL DEFAULT 0,
      note TEXT NOT NULL DEFAULT '',
      timestamp TEXT NOT NULL DEFAULT '',
      -- v2.7.96: which cash the movement came out of ('today' /
      -- 'saved'), recorded at entry time on the phone. NULL for
      -- legacy movements — display only, never re-buckets.
      cash_source TEXT
    );

    -- Closed-day refund outflows (Phase 2): when a bill sold on an
    -- already-closed day is returned here, the refund is posted onto
    -- TODAY's ledger as one row per refunded payment leg, dated
    -- today — never onto the sale's day, so the closed day's counted
    -- closing is never rewritten. Local-only: like refund_amount
    -- on the sale row, these rows are not pushed to the cloud.
    -- The sale row itself keeps its original timestamp and carries
    -- the refund in refund_amount/status, as before.
    CREATE TABLE IF NOT EXISTS sale_refunds (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      sale_id INTEGER NOT NULL DEFAULT 0,
      amount REAL NOT NULL DEFAULT 0,
      payment_method TEXT NOT NULL DEFAULT 'Cash',
      timestamp TEXT NOT NULL DEFAULT '',
      note TEXT NOT NULL DEFAULT ''
    );

    -- Performance Indexes
    CREATE INDEX IF NOT EXISTS idx_products_barcode ON products(barcode);
    CREATE INDEX IF NOT EXISTS idx_products_name ON products(name);
    CREATE INDEX IF NOT EXISTS idx_products_category ON products(category);
    CREATE INDEX IF NOT EXISTS idx_sales_timestamp ON sales(timestamp);
    CREATE INDEX IF NOT EXISTS idx_sales_synced ON sales(synced);
    -- NOTE: idx_sales_user / idx_sales_status are created AFTER the
    -- column migrations below: the base CREATE TABLE has neither
    -- column, so creating them here aborted the whole exec block on
    -- fresh databases (v2.7.4 fresh-install break: settings table
    -- and most indexes never created, initDb threw).
    CREATE INDEX IF NOT EXISTS idx_sale_items_sale_id ON sale_items(sale_id);
    CREATE INDEX IF NOT EXISTS idx_sale_items_product_id ON sale_items(product_id);
    CREATE INDEX IF NOT EXISTS idx_payments_sale_id ON payments(sale_id);
    CREATE INDEX IF NOT EXISTS idx_expenses_timestamp ON expenses(timestamp);
    CREATE INDEX IF NOT EXISTS idx_expenses_category ON expenses(category);
    CREATE INDEX IF NOT EXISTS idx_po_vendor_id ON purchase_orders(vendor_id);
    CREATE INDEX IF NOT EXISTS idx_po_items_po_id ON purchase_order_items(po_id);
    CREATE INDEX IF NOT EXISTS idx_customers_phone ON customers(phone);
    CREATE INDEX IF NOT EXISTS idx_cke_cust_id ON customer_khata_entries(customer_id);
    CREATE INDEX IF NOT EXISTS idx_cke_timestamp ON customer_khata_entries(timestamp);
    CREATE INDEX IF NOT EXISTS idx_vendor_payments_po_id ON vendor_payments(po_id);
    CREATE INDEX IF NOT EXISTS idx_vendor_order_entries_po_id ON vendor_order_entries(po_id);
    CREATE INDEX IF NOT EXISTS idx_daily_closings_date ON daily_closings(date);
    CREATE INDEX IF NOT EXISTS idx_items_to_bring_brought ON items_to_bring(is_brought);
    CREATE INDEX IF NOT EXISTS idx_daily_cash_adjustments_ts ON daily_cash_adjustments(timestamp);
    CREATE INDEX IF NOT EXISTS idx_cash_movements_ts ON cash_movements(timestamp);
    CREATE INDEX IF NOT EXISTS idx_sale_refunds_ts ON sale_refunds(timestamp);
    CREATE INDEX IF NOT EXISTS idx_sale_refunds_sale_id ON sale_refunds(sale_id);

    -- Simple key/value store for terminal settings (printer transport, etc.)
    CREATE TABLE IF NOT EXISTS settings (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
  `);

  // Migration: force-PIN-rotation flag for seeded default accounts (v2.1.0).
  // Existing installs get the column; new installs get it from CREATE TABLE above.
  const userCols = db.prepare(`PRAGMA table_info(users)`).all() as Array<{ name: string }>;
  if (!userCols.some((c) => c.name === 'must_change_pin')) {
    db.exec('ALTER TABLE users ADD COLUMN must_change_pin INTEGER NOT NULL DEFAULT 0');
  }

  // Migration: snapshot the product name on each sale line (v2.6.8).
  // The audit view used to resolve names live from products, so a
  // wrong, renamed or deleted product rewrote history — every custom
  // item on old bills read as one unrelated product. New lines carry
  // the name as sold; old lines (NULL) keep the live join.
  const saleItemCols = db.prepare(`PRAGMA table_info(sale_items)`).all() as Array<{ name: string }>;
  if (!saleItemCols.some((c) => c.name === 'product_name')) {
    db.exec('ALTER TABLE sale_items ADD COLUMN product_name TEXT');
  }

  // Migration: returned_qty on sale lines (v2.7.5). Returns
  // (returnSaleItems) and every analytics cost query read
  // si.returned_qty, but no schema statement ever created the column,
  // so both threw `no such column` on databases built by this schema.
  // Probe-pattern like the migrations around it: a no-op when the
  // column already exists (e.g. added out-of-band).
  if (!saleItemCols.some((c) => c.name === 'returned_qty')) {
    db.exec('ALTER TABLE sale_items ADD COLUMN returned_qty INTEGER NOT NULL DEFAULT 0');
  }

  // Migration: last-edit stamp on customers (v2.6.11). Cloud-first sync
  // compares updated_at so a stale device can never overwrite a newer
  // edit from another device; existing rows start at 0 (unknown age)
  // and are stamped by the next real edit or ingest.
  const customerCols = db.prepare(`PRAGMA table_info(customers)`).all() as Array<{ name: string }>;
  if (!customerCols.some((c) => c.name === 'updated_at')) {
    db.exec('ALTER TABLE customers ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0');
  }

  // Seed default admin and cashier if users table is empty.
  // PINs are scrypt-hashed at rest and MUST be rotated on first login.
  const userCount = db.prepare('SELECT COUNT(*) as count FROM users').get() as { count: number };
  if (userCount.count === 0) {
    db.prepare('INSERT INTO users (pin, name, role, must_change_pin) VALUES (?, ?, ?, 1)').run(hashPin('1234'), 'Default Cashier', 'Cashier');
    db.prepare('INSERT INTO users (pin, name, role, must_change_pin) VALUES (?, ?, ?, 1)').run(hashPin('9999'), 'Admin Manager', 'Admin');
  } else {
    // Existing installs: any account still on a legacy default PIN gets flagged.
    const legacyDefaults = db.prepare(`SELECT id, pin FROM users WHERE must_change_pin = 0`).all() as Array<{ id: number; pin: string }>;
    for (const row of legacyDefaults) {
      if (!isHashed(row.pin) && (row.pin === '1234' || row.pin === '9999' || row.pin === '0000')) {
        db.prepare('UPDATE users SET must_change_pin = 1 WHERE id = ?').run(row.id);
      }
    }
  }

  // Seed some dummy customers
  const custCount = db.prepare('SELECT COUNT(*) as count FROM customers').get() as { count: number };
  if (custCount.count === 0) {
    db.prepare('INSERT INTO customers (name, phone, email, points) VALUES (?, ?, ?, ?)').run('John Doe', '1234567890', 'john@example.com', 120);
    db.prepare('INSERT INTO customers (name, phone, email, points) VALUES (?, ?, ?, ?)').run('Jane Smith', '0987654321', 'jane@example.com', 45);
  }

  // Seed some dummy vendors
  const vendCount = db.prepare('SELECT COUNT(*) as count FROM vendors').get() as { count: number };
  if (vendCount.count === 0) {
    db.prepare('INSERT INTO vendors (name, contact, category) VALUES (?, ?, ?)').run('Zara Mall Branch', 'zara@mall.com', 'Apparel');
    db.prepare('INSERT INTO vendors (name, contact, category) VALUES (?, ?, ?)').run('Starbucks Coffee', 'starbucks@mall.com', 'Food & Beverage');
  }

  // Simple migration to add category if it's missing from previous schema
  try {
    db.prepare("SELECT category FROM products LIMIT 1").get();
  } catch (e) {
    db.exec("ALTER TABLE products ADD COLUMN category TEXT NOT NULL DEFAULT 'General'");
  }

  // Simple migration for sales table
  try {
    db.prepare("SELECT payment_method FROM sales LIMIT 1").get();
  } catch (e) {
    db.exec(`
      ALTER TABLE sales ADD COLUMN subtotal REAL NOT NULL DEFAULT 0;
      ALTER TABLE sales ADD COLUMN tax REAL NOT NULL DEFAULT 0;
      ALTER TABLE sales ADD COLUMN discount REAL NOT NULL DEFAULT 0;
      ALTER TABLE sales ADD COLUMN payment_method TEXT NOT NULL DEFAULT 'Cash';
      ALTER TABLE sales ADD COLUMN amount_tendered REAL NOT NULL DEFAULT 0;
      ALTER TABLE sales ADD COLUMN change_given REAL NOT NULL DEFAULT 0;
    `);
  }

  // Simple migration to add user_id to sales table
  try {
    db.prepare("SELECT user_id FROM sales LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE sales ADD COLUMN user_id INTEGER;");
    } catch (err) {
      console.error("Migration error adding user_id:", err);
    }
  }

  // v2.7.96 migrations: the cash source on pool transfers (display
  // only) and the payment method on expenses (the desktop never
  // stored one — legacy rows read as 'Cash').
  try {
    db.prepare("SELECT cash_source FROM cash_movements LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE cash_movements ADD COLUMN cash_source TEXT;");
    } catch (err) {
      console.error("Migration error adding cash_source:", err);
    }
  }
  try {
    db.prepare("SELECT payment_method FROM expenses LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE expenses ADD COLUMN payment_method TEXT;");
    } catch (err) {
      console.error("Migration error adding payment_method to expenses:", err);
    }
  }

  // Simple migration to add cost_price if it's missing from products table
  try {
    db.prepare("SELECT cost_price FROM products LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE products ADD COLUMN cost_price REAL NOT NULL DEFAULT 0;");
      db.exec("UPDATE products SET cost_price = price * 0.7 WHERE cost_price = 0 OR cost_price IS NULL;");
    } catch (err) {
      console.error("Migration error adding cost_price:", err);
    }
  }

  // Simple migration to add status and refund_amount to sales table
  try {
    db.prepare("SELECT status FROM sales LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE sales ADD COLUMN status TEXT DEFAULT 'Completed';");
      db.exec("ALTER TABLE sales ADD COLUMN refund_amount REAL DEFAULT 0;");
    } catch (err) {
      console.error("Migration error adding status and refund_amount columns to sales table:", err);
    }
  }

  // Simple migration to add paid_amount and payment_status to purchase_orders table
  try {
    db.prepare("SELECT paid_amount FROM purchase_orders LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE purchase_orders ADD COLUMN paid_amount REAL DEFAULT 0;");
      db.exec("ALTER TABLE purchase_orders ADD COLUMN payment_status TEXT DEFAULT 'Unpaid';");
    } catch (err) {
      console.error("Migration error adding paid_amount columns to purchase_orders table:", err);
    }
  }

  // Migration to add bill_url to purchase_orders table
  try {
    db.prepare("SELECT bill_url FROM purchase_orders LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE purchase_orders ADD COLUMN bill_url TEXT;");
    } catch (err) {
      console.error("Migration error adding bill_url to purchase_orders table:", err);
    }
  }

  // Ensure vendor_payments and vendor_order_entries tables exist and have receipt_url / bill_url
  try {
    db.exec(`
      CREATE TABLE IF NOT EXISTS vendor_payments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        po_id INTEGER,
        vendor_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        payment_method TEXT NOT NULL DEFAULT 'Cash',
        notes TEXT,
        receipt_url TEXT,
        timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (po_id) REFERENCES purchase_orders(id),
        FOREIGN KEY (vendor_id) REFERENCES vendors(id)
      );

      CREATE TABLE IF NOT EXISTS vendor_order_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        po_id INTEGER NOT NULL,
        vendor_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        notes TEXT,
        bill_url TEXT,
        timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (po_id) REFERENCES purchase_orders(id),
        FOREIGN KEY (vendor_id) REFERENCES vendors(id)
      );
    `);

    try {
      db.prepare("SELECT receipt_url FROM vendor_payments LIMIT 1").get();
    } catch (e) {
      db.exec("ALTER TABLE vendor_payments ADD COLUMN receipt_url TEXT;");
    }

    try {
      db.prepare("SELECT bill_url FROM vendor_order_entries LIMIT 1").get();
    } catch (e) {
      db.exec("ALTER TABLE vendor_order_entries ADD COLUMN bill_url TEXT;");
    }

    // Clean up any orphaned vendor payments or order entries from previously deleted POs
    db.exec(`
      DELETE FROM vendor_payments WHERE po_id NOT IN (SELECT id FROM purchase_orders);
      DELETE FROM vendor_order_entries WHERE po_id NOT IN (SELECT id FROM purchase_orders);
    `);
  } catch (err) {
    console.error("Vendor tables creation error:", err);
  }

  // Ensure customer balance and customer_khata_entries exist
  try {
    db.prepare("SELECT balance FROM customers LIMIT 1").get();
  } catch (e) {
    try {
      db.exec("ALTER TABLE customers ADD COLUMN balance REAL DEFAULT 0;");
    } catch (err) {
      console.error("Migration error adding balance to customers table:", err);
    }
  }

  try {
    db.exec(`
      CREATE TABLE IF NOT EXISTS customer_khata_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customer_id INTEGER NOT NULL,
        sale_id INTEGER,
        type TEXT NOT NULL,
        amount REAL NOT NULL,
        notes TEXT DEFAULT '',
        payment_method TEXT DEFAULT 'Cash',
        timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
        sync_id TEXT UNIQUE,
        FOREIGN KEY (customer_id) REFERENCES customers(id),
        FOREIGN KEY (sale_id) REFERENCES sales(id)
      );
    `);
    try {
      db.exec("ALTER TABLE customer_khata_entries ADD COLUMN sync_id TEXT;");
    } catch {
      // Column already exists
    }
    // v2.7.97: which credit a Wasool repays — 'today' (credit given
    // today, counts in the sale) or 'older' (previous days' credit,
    // old-debt recovery). NULL on legacy rows: older by default, the
    // read-time same-day-loan match can still prove one same-day.
    try {
      db.exec("ALTER TABLE customer_khata_entries ADD COLUMN wasool_for TEXT;");
    } catch {
      // Column already exists
    }
    db.exec("CREATE UNIQUE INDEX IF NOT EXISTS idx_cke_sync_id ON customer_khata_entries(sync_id);");
  } catch (err) {
    console.error("Customer khata table creation error:", err);
  }

  // Clean up any historical duplicate expenses (keep lowest id)
  try {
    db.exec(`
      DELETE FROM expenses 
      WHERE id NOT IN (
        SELECT MIN(id) 
        FROM expenses 
        GROUP BY amount, description, category, logged_by, SUBSTR(timestamp, 1, 16)
      );
    `);
  } catch (err) {
    console.error("Duplicate expenses cleanup error:", err);
  }

  // Detect and migrate old USD dummy products to PKR Pakistani products
  try {
    const hasOldCoke = db.prepare("SELECT * FROM products WHERE barcode = '123456789012' AND price < 10").get();
    if (hasOldCoke) {
      console.log("Old USD dummy products detected. Clearing all transaction history and reseeding with PKR Pakistani products...");
      db.prepare('DELETE FROM sale_items').run();
      db.prepare('DELETE FROM payments').run();
      db.prepare('DELETE FROM sales').run();
      db.prepare('DELETE FROM products').run();
    }
  } catch (err) {
    console.error("Failed to execute USD to PKR migration:", err);
  }

  // Auto-seed initial products from latest CSV export spreadsheet if products table is empty
  try {
    const prodCountRow = db.prepare('SELECT COUNT(*) as count FROM products').get() as { count: number };
    const csvPaths = [
      path.join(process.cwd(), 'Untitled spreadsheet - mart_inventory_bulk_export_2026-08-20 (3).csv'),
      path.join(process.cwd(), 'Untitled spreadsheet - mart_inventory_bulk_export_2026-08-20.csv'),
      path.join(process.cwd(), 'mart_inventory_bulk_export_2026-08-20.csv')
    ];
    const targetCsv = csvPaths.find(p => fs.existsSync(p));
    if (targetCsv && prodCountRow.count === 0) {
      const lines = fs.readFileSync(targetCsv, 'utf-8').split(/\r?\n/).filter((l: string) => l.trim().length > 0);
      if (lines.length > 1) {
        const insertProduct = db.prepare(`
          INSERT OR IGNORE INTO products (barcode, name, category, cost_price, price, stock)
          VALUES (@barcode, @name, @category, @cost_price, @price, @stock)
        `);

        const syncTx = db.transaction(() => {
          for (let i = 1; i < lines.length; i++) {
            const rawLine = lines[i];
            const cols: string[] = [];
            let cur = '';
            let inQuotes = false;
            for (let j = 0; j < rawLine.length; j++) {
              const c = rawLine[j];
              if (c === '"') inQuotes = !inQuotes;
              else if (c === ',' && !inQuotes) {
                cols.push(cur.trim());
                cur = '';
              } else {
                cur += c;
              }
            }
            cols.push(cur.trim());

            if (cols.length < 6) continue;
            const barcode = cols[1]?.trim();
            const name = cols[2]?.trim();
            const category = cols[3]?.trim() || 'General';
            const cost_price = parseFloat(cols[4]) || 0;
            const price = parseFloat(cols[5]) || 0;
            const stock = parseInt(cols[6], 10) || 0;

            if (!barcode || !name) continue;

            insertProduct.run({ barcode, name, category, cost_price, price, stock });
          }
        });
        syncTx.immediate();
        console.log(`Successfully seeded ${lines.length - 1} initial products from ${path.basename(targetCsv)}.`);
      }
    }
  } catch (err) {
    console.warn("CSV auto-sync warning:", err);
  }

  // Late index creation (v2.7.5). These indexes reference columns or
  // tables that only exist after the migrations above (sales.user_id /
  // sales.status, vendor_payments / vendor_order_entries tables), so
  // they live here, not in the opening exec block — creating them
  // there aborted fresh-database init entirely. Each runs separately
  // so one failure (e.g. an expression index on an old SQLite) can
  // never skip the rest. All are IF NOT EXISTS: a no-op on databases
  // that already have them. Composite indexes replace full scans +
  // temp B-trees on the vendor-history, khata-by-customer, PO-list
  // and shift lookups; the vendors(lower(name)) index serves the
  // ingest vendor lookup.
  const lateIndexes = [
    'CREATE INDEX IF NOT EXISTS idx_sales_user ON sales(user_id)',
    'CREATE INDEX IF NOT EXISTS idx_sales_status ON sales(status)',
    // Phase 3: composite indexes (verified column names — there is no
    // `sale_ts` column; sales dates live in `timestamp`. The khata
    // table is `customer_khata_entries` with a `timestamp` column, not
    // `khata_ledger`/`created_at`: its composite already exists as
    // idx_cke_customer_ts (customer_id, timestamp DESC) above, so no
    // duplicate is created here.)
    'CREATE INDEX IF NOT EXISTS idx_sales_ts_status ON sales(timestamp, status)',
    'CREATE INDEX IF NOT EXISTS idx_purchase_orders_vendor_status ON purchase_orders(vendor_id, status)',
    'CREATE INDEX IF NOT EXISTS idx_cke_customer_ts ON customer_khata_entries(customer_id, timestamp DESC)',
    'CREATE INDEX IF NOT EXISTS idx_vendor_payments_vendor_ts ON vendor_payments(vendor_id, timestamp DESC)',
    'CREATE INDEX IF NOT EXISTS idx_vendor_order_entries_vendor_ts ON vendor_order_entries(vendor_id, timestamp DESC)',
    'CREATE INDEX IF NOT EXISTS idx_purchase_orders_ts ON purchase_orders(timestamp DESC)',
    'CREATE INDEX IF NOT EXISTS idx_vendors_name_lower ON vendors(lower(name))',
    'CREATE INDEX IF NOT EXISTS idx_shifts_user_clockout ON shifts(user_id, clock_out, id DESC)',
    // v2.7.5: the records-view search matches item names/barcodes via
    // a correlated EXISTS over sale_items. Without this index that
    // subquery scans the whole items table per sale (32 s at 20k
    // sales in measurement) — the index makes it a seek per sale.
    'CREATE INDEX IF NOT EXISTS idx_sale_items_sale_id ON sale_items(sale_id)',
    'CREATE INDEX IF NOT EXISTS idx_payments_sale_id ON payments(sale_id)',
  ];
  for (const stmt of lateIndexes) {
    try {
      db.exec(stmt);
    } catch (err) {
      console.error('Late index creation failed:', stmt, err);
    }
  }
}

// Data Access Methods
export function getProductByBarcode(barcode: string) {
  return stmt('SELECT * FROM products WHERE barcode = ?').get(barcode);
}

export function bulkUpdateProducts(updates: Array<{ id: number; cost_price: number; price: number; stock: number; category?: string }>) {
  const stmt = db.prepare('UPDATE products SET cost_price = ?, price = ?, stock = ?, category = COALESCE(?, category) WHERE id = ?');
  const transaction = db.transaction((items) => {
    for (const item of items) {
      stmt.run(item.cost_price, item.price, item.stock, item.category || null, item.id);
      // A bulk edit SETS the counted stock (admin recount), it is not a
      // sale delta: the sync engine must push it absolutely, never as
      // an increment derived from the last synced baseline.
      noteAdminStockSet(item.id, item.stock);
    }
  });
  transaction.immediate(updates);
  return true;
}

export function getAllProducts() {
  return db.prepare('SELECT * FROM products').all();
}

export function saveSale(items: CartItem[], paymentData: { subtotal: number; tax: number; discount: number; total: number; payments: PaymentEntry[]; change: number; userId?: number; customerId?: number; clientTxId?: string }) {
  const insertSale = stmt('INSERT INTO sales (subtotal, tax, discount, total, payment_method, amount_tendered, change_given, user_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?)');
  const insertSaleItem = stmt('INSERT INTO sale_items (sale_id, product_id, qty, price, product_name) VALUES (?, ?, ?, ?, ?)');
  const insertPayment = stmt('INSERT INTO payments (sale_id, method, amount) VALUES (?, ?, ?)');
  const updateStock = stmt('UPDATE products SET stock = stock - ? WHERE id = ?');
  const insertKhata = stmt('INSERT INTO customer_khata_entries (customer_id, sale_id, type, amount, notes, payment_method, sync_id) VALUES (?, ?, ?, ?, ?, ?, ?)');
  const updateCustomerBalance = stmt('UPDATE customers SET balance = balance + ? WHERE id = ?');
  const findSaleTx = stmt('SELECT sale_id FROM sale_tx WHERE tx_id = ?');
  const insertSaleTx = stmt('INSERT INTO sale_tx (tx_id, sale_id) VALUES (?, ?)');

  // The claim store over the two statements above: the duplicate
  // check runs inside the transaction below, before any write, and
  // the claim is recorded in the same transaction, so a retried
  // submit with the same attempt id returns the original sale id
  // instead of a second sale. See src/core/saleTx.ts.
  const txStore: SaleTxStore = {
    findSaleId: (txId) => {
      const row = findSaleTx.get(txId) as { sale_id: number } | undefined;
      return row ? row.sale_id : null;
    },
    claim: (txId, saleId) => {
      insertSaleTx.run(txId, saleId);
    },
  };

  let saleId = 0;

  const transaction = db.transaction(() => {
    const duplicate = findDuplicateSaleTx(txStore, paymentData.clientTxId);
    if (duplicate !== null) {
      saleId = duplicate;
      return;
    }

    const primaryMethod = paymentData.payments.length > 1 ? 'Split' : paymentData.payments[0]?.method || 'Unknown';
    const totalTendered = paymentData.payments.reduce((sum, p) => sum + p.amount, 0);

    const info = insertSale.run(paymentData.subtotal, paymentData.tax, paymentData.discount, paymentData.total, primaryMethod, totalTendered, paymentData.change, paymentData.userId || null);
    saleId = info.lastInsertRowid as number;

    for (const item of items) {
      insertSaleItem.run(saleId, item.id, item.qty, item.price, item.name || 'Custom Item');
      updateStock.run(item.qty, item.id);
    }

    for (const p of paymentData.payments) {
      insertPayment.run(saleId, p.method, p.amount);

      // If sale has loan / credit (Udhaar) for a selected customer, log to customer's running loan ledger
      if ((p.method === 'Credit / Loan' || p.method === 'Loan' || p.method === 'Udhaar') && paymentData.customerId) {
        const syncId = `khata_sale_${saleId}_${Date.now()}`;
        insertKhata.run(paymentData.customerId, saleId, 'LOAN', p.amount, `Store POS Order #${saleId}`, 'Credit / Loan', syncId);
        updateCustomerBalance.run(p.amount, paymentData.customerId);
      }
    }

    recordSaleTx(txStore, paymentData.clientTxId, saleId);
  });

  transaction.immediate();
  return saleId;
}

export function addManualDailyClosingSale(data: {
  total: number;
  cashAmount?: number;
  onlineAmount?: number;
  notes?: string;
  date?: string;
  cashierName?: string;
}) {
  const insertSale = db.prepare(`
    INSERT INTO sales (subtotal, tax, discount, total, payment_method, amount_tendered, change_given, timestamp, synced, status)
    VALUES (?, 0, 0, ?, ?, ?, 0, ?, 0, 'Completed')
  `);
  const insertSaleItem = db.prepare('INSERT INTO sale_items (sale_id, product_id, qty, price, product_name) VALUES (?, ?, ?, ?, ?)');
  const insertPayment = db.prepare('INSERT INTO payments (sale_id, method, amount) VALUES (?, ?, ?)');

  const cash = Number(data.cashAmount) || 0;
  const online = Number(data.onlineAmount) || 0;
  const total = Number(data.total) > 0 ? Number(data.total) : (cash + online);

  // Default payment method
  let primaryMethod = 'Cash';
  if (online > 0 && cash > 0) {
    primaryMethod = 'Split';
  } else if (online > 0 && cash === 0) {
    primaryMethod = 'Online / Bank';
  }

  // Ensure a generic item exists or get generic product id
  let genericProd = db.prepare('SELECT id FROM products WHERE barcode = ?').get('MANUAL-CLOSING') as { id: number | bigint } | undefined;
  if (!genericProd) {
    const info = db.prepare('INSERT INTO products (name, barcode, price, cost_price, stock, category) VALUES (?, ?, ?, ?, ?, ?)')
      .run('Daily Closing Sales Total', 'MANUAL-CLOSING', total, 0, 999999, 'Daily Closing');
    genericProd = { id: info.lastInsertRowid };
  }

  const timestamp = data.date ? `${data.date.split('T')[0]} 23:59:59` : new Date().toISOString().replace('T', ' ').substring(0, 19);

  let saleId = 0;
  db.transaction(() => {
    const info = insertSale.run(total, total, primaryMethod, total, timestamp);
    saleId = info.lastInsertRowid as number;

    insertSaleItem.run(saleId, genericProd.id, 1, total, 'Daily Closing Sales Total');

    if (cash > 0 && online > 0) {
      insertPayment.run(saleId, 'Cash', cash);
      insertPayment.run(saleId, 'Online / Bank', online);
    } else if (online > 0) {
      insertPayment.run(saleId, 'Online / Bank', online);
    } else {
      insertPayment.run(saleId, 'Cash', total);
    }
  }).immediate();

  return saleId;
}

export function getNextSaleId() {
  const row = db.prepare('SELECT MAX(id) as maxId FROM sales').get() as { maxId: number | null };
  return (row.maxId || 0) + 1;
}

export function capitalizeWords(str: string): string {
  if (!str) return '';
  return str.replace(/\b[a-z]/g, char => char.toUpperCase());
}

export function addProduct(product: Omit<Product, 'id'>) {
  const formattedName = capitalizeWords(product.name?.trim() || '');
  const insert = stmt('INSERT INTO products (name, barcode, price, stock, category, cost_price) VALUES (?, ?, ?, ?, ?, ?)');
  const info = insert.run(formattedName, product.barcode, product.price, product.stock, product.category, product.cost_price || 0);
  return info.lastInsertRowid;
}

export function bulkAddProducts(productsList: Array<Omit<Product, 'id'>>) {
  const insert = db.prepare(`
    INSERT INTO products (barcode, name, category, cost_price, price, stock)
    VALUES (@barcode, @name, @category, @cost_price, @price, @stock)
    ON CONFLICT(barcode) DO UPDATE SET
      name = excluded.name,
      category = excluded.category,
      cost_price = excluded.cost_price,
      price = excluded.price,
      stock = stock + excluded.stock
  `);

  const transaction = db.transaction((items) => {
    let addedCount = 0;
    for (const item of items) {
      if (!item.barcode || !item.name) continue;
      insert.run({
        barcode: String(item.barcode).trim(),
        name: capitalizeWords(String(item.name).trim()),
        category: item.category?.trim() || 'General',
        cost_price: parseFloat(item.cost_price) || 0,
        price: parseFloat(item.price) || 0,
        stock: parseInt(item.stock, 10) || 0
      });
      addedCount++;
    }
    return addedCount;
  });

  return transaction.immediate(productsList);
}

/**
 * Admin absolute stock sets (Phase 3, stock-delta sync): a product
 * edit from the Inventory UI SETS the counted stock, while a sale,
 * return or PO receipt MOVES it by a delta. The sync engine must
 * tell the two apart — an absolute set pushed as an increment would
 * apply the recount on top of the cloud stock, and a delta pushed
 * absolutely would clobber a concurrent phone sale. updateProduct /
 * bulkUpdateProducts record absolute sets here (in-memory only: a
 * restart re-baselines through ingest, the pre-existing order);
 * the sync engine consumes them at the start of a products push.
 * Ingest adoption (cloud → local) never records: it is not an edit.
 */
const adminStockSets = new Map<number, number>();

export function noteAdminStockSet(id: number, stock: number): void {
  adminStockSets.set(id, stock);
}

/** Drain the pending absolute stock sets; the sync engine owns them. */
export function takeAdminStockSets(): Map<number, number> {
  const pending = new Map(adminStockSets);
  adminStockSets.clear();
  return pending;
}

export function updateProduct(id: number, product: Omit<Product, 'id'>, opts?: { fromSync?: boolean }) {
  const formattedName = capitalizeWords(product.name?.trim() || '');
  const update = stmt('UPDATE products SET name = ?, barcode = ?, price = ?, stock = ?, category = ?, cost_price = ? WHERE id = ?');
  const info = update.run(formattedName, product.barcode, product.price, product.stock, product.category, product.cost_price || 0, id);
  if (!opts?.fromSync) noteAdminStockSet(id, product.stock);
  return info.changes > 0;
}

/**
 * Phase 5 cost guard: update ONLY a product's cost_price, in place.
 * Unlike updateProduct this never rewrites name/price/stock/category
 * (and never re-capitalizes the name) — the weighted-average offer
 * must change the cost and nothing else, and must never change the
 * selling price. Returns false when no product has that id.
 */
export function updateProductCostPrice(id: number, costPrice: number) {
  const update = stmt('UPDATE products SET cost_price = ? WHERE id = ?');
  const info = update.run(costPrice, id);
  return info.changes > 0;
}

export function deleteProduct(id: number) {
  const deleteSaleItems = db.prepare('DELETE FROM sale_items WHERE product_id = ?');
  const deletePOItems = db.prepare('DELETE FROM purchase_order_items WHERE product_id = ?');
  const deleteProd = db.prepare('DELETE FROM products WHERE id = ?');

  const transaction = db.transaction(() => {
    deleteSaleItems.run(id);
    deletePOItems.run(id);
    const info = deleteProd.run(id);
    return info.changes > 0;
  });

  return transaction.immediate();
}

// --- Customer Data Access ---
export function getAllCustomers() {
  return db.prepare('SELECT * FROM customers').all();
}

export function getCustomerById(id: number) {
  return db.prepare('SELECT * FROM customers WHERE id = ?').get(id);
}

export function getCustomerByPhone(phone: string) {
  return db.prepare('SELECT * FROM customers WHERE phone = ?').get(phone);
}

export function addCustomer(customer: { name: string, phone?: string, email?: string, points?: number, balance?: number }) {
  const cleanPhone = customer.phone && customer.phone.trim().length > 0 ? customer.phone.trim() : null;
  const insert = db.prepare('INSERT INTO customers (name, phone, email, points, balance, updated_at) VALUES (?, ?, ?, ?, ?, ?)');
  const info = insert.run(customer.name, cleanPhone, customer.email || '', customer.points || 0, customer.balance || 0, Date.now());
  return info.lastInsertRowid;
}

export function updateCustomer(id: number, customer: { name: string, phone?: string, email?: string, points: number }) {
  const cleanPhone = customer.phone && customer.phone.trim().length > 0 ? customer.phone.trim() : null;
  const update = db.prepare('UPDATE customers SET name = ?, phone = ?, email = ?, points = ?, updated_at = ? WHERE id = ?');
  const info = update.run(customer.name, cleanPhone, customer.email || '', customer.points, Date.now(), id);
  return info.changes > 0;
}

/**
 * Adopt a server-resolved `updated_at` stamp for a customer row, changing
 * nothing else. Called after a cloud push: the row's local stamp is
 * device-clock time, and a fast clock would otherwise keep re-asserting
 * stale content over genuinely newer cloud edits (the push guard and
 * the ingest guard both read this stamp). Adopting the server stamp
 * bounds a skewed clock's damage to a single cycle.
 */
export function setCustomerUpdatedAt(id: number, updatedAt: number): void {
  db.prepare('UPDATE customers SET updated_at = ? WHERE id = ?').run(updatedAt, id);
}

export function upsertCustomer(c: { id?: number, name: string, phone?: string, email?: string, points?: number, balance?: number, updatedAt?: number }) {
  const cleanPhone = c.phone && c.phone.trim().length > 0 ? c.phone.trim() : null;
  const points = Number(c.points) || 0;
  const balance = Number(c.balance) || 0;
  // Ingest passes the cloud stamp so the guard in syncEngine can compare
  // ages; an explicit 0 means "unknown age" (legacy row) and is kept as 0
  // rather than stamped "now", or a legacy row would look newer than the
  // cloud and overwrite the next phone edit. Local callers omit the
  // stamp and the edit is stamped "now".
  const stamp = c.updatedAt === undefined ? Date.now() : Math.max(0, Math.floor(c.updatedAt));

  let existing: Customer | undefined = undefined;
  if (c.id && c.id > 0) {
    existing = stmt('SELECT * FROM customers WHERE id = ?').get(c.id) as Customer | undefined;
  }
  // Phone matching is identity matching: only a real number may merge
  // rows. Placeholders ("0", "00", all-zero numbers) are stored when no
  // number is known, and matching on them merged unrelated customers
  // into one row (v2.6.11: Nayar / Babu Papr Wala, both phone "0").
  if (!existing && isRealCustomerPhone(cleanPhone)) {
    existing = stmt('SELECT * FROM customers WHERE phone = ?').get(cleanPhone) as Customer | undefined;
  }

  if (existing) {
    stmt(`
      UPDATE customers
      SET name = ?, phone = COALESCE(?, phone), email = ?, points = ?, updated_at = ?
      WHERE id = ?
    `).run(c.name || existing.name, cleanPhone, c.email ?? existing.email ?? '', points, stamp, existing.id);
    return existing.id;
  } else {
    if (c.id && c.id > 0) {
      try {
        stmt(`
          INSERT INTO customers (id, name, phone, email, points, balance, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?)
        `).run(c.id, c.name, cleanPhone, c.email || '', points, balance, stamp);
        return c.id;
      } catch {
        const res = stmt(`
          INSERT INTO customers (name, phone, email, points, balance, updated_at)
          VALUES (?, ?, ?, ?, ?, ?)
        `).run(c.name, cleanPhone, c.email || '', points, balance, stamp);
        return res.lastInsertRowid as number;
      }
    } else {
      const res = stmt(`
        INSERT INTO customers (name, phone, email, points, balance, updated_at)
        VALUES (?, ?, ?, ?, ?, ?)
      `).run(c.name, cleanPhone, c.email || '', points, balance, stamp);
      return res.lastInsertRowid as number;
    }
  }
}

export function deleteCustomer(id: number) {
  const deleteKhata = db.prepare('DELETE FROM customer_khata_entries WHERE customer_id = ?');
  const deleteCust = db.prepare('DELETE FROM customers WHERE id = ?');
  const transaction = db.transaction(() => {
    deleteKhata.run(id);
    return deleteCust.run(id).changes > 0;
  });
  return transaction.immediate();
}

export function getCustomerKhataEntries(customerId: number) {
  return db.prepare(`
    SELECT cke.*, s.total as sale_total
    FROM customer_khata_entries cke
    LEFT JOIN sales s ON cke.sale_id = s.id
    WHERE cke.customer_id = ?
    ORDER BY cke.timestamp DESC
  `).all(customerId);
}

export function clearAllKhataRecords() {
  const transaction = db.transaction(() => {
    db.prepare('DELETE FROM customer_khata_entries').run();
    db.prepare('UPDATE customers SET balance = 0').run();
  });
  transaction.immediate();
  return true;
}

export function getAllCustomerKhataEntries() {
  return db.prepare(`
    SELECT cke.*, s.total as sale_total
    FROM customer_khata_entries cke
    LEFT JOIN sales s ON cke.sale_id = s.id
    ORDER BY cke.timestamp DESC
  `).all() as CustomerKhataEntry[];
}

export function recalculateCustomerBalance(customerId: number) {
  const row = stmt(`
    SELECT 
      COALESCE(SUM(CASE WHEN type = 'LOAN' THEN amount ELSE -amount END), 0) as balance
    FROM customer_khata_entries
    WHERE customer_id = ?
  `).get(customerId) as { balance: number } | undefined;

  const balance = row ? row.balance : 0;
  stmt('UPDATE customers SET balance = ? WHERE id = ?').run(balance, customerId);
  return balance;
}

export function recalculateAllCustomerBalances() {
  const customers = db.prepare('SELECT id FROM customers').all() as { id: number }[];
  for (const c of customers) {
    recalculateCustomerBalance(c.id);
  }
}

export function upsertCloudKhataEntry(entry: Record<string, unknown>) {
  if (!entry || entry.amount === undefined || !entry.customer_id) return false;
  const custId = Number(entry.customer_id) || 0;
  if (custId <= 0) return false;

  // Make sure customer exists in customers table
  const custExists = stmt('SELECT id FROM customers WHERE id = ?').get(custId);
  if (!custExists) {
    try {
      stmt('INSERT OR IGNORE INTO customers (id, name, phone, email, points, balance) VALUES (?, ?, NULL, ?, 0, 0)')
        .run(custId, entry.customer_name || `Customer #${custId}`, '');
    } catch {
      // ignore
    }
  }

  const amount = Number(entry.amount) || 0;
  const type = (entry.type || 'LOAN').toString().toUpperCase();
  const paymentMethod = entry.payment_method || entry.paymentMethod || (type === 'LOAN' ? 'Credit / Loan' : 'Cash');
  const notes = entry.notes || '';
  const timestamp = String(entry.timestamp || new Date().toISOString());
  const syncId = entry.sync_id || (entry.id ? String(entry.id) : `khata_${custId}_${type}_${amount}_${timestamp}`);
  
  // Verify saleId exists in local sales table to prevent FOREIGN KEY violation
  let saleId: number | null = null;
  if (entry.sale_id) {
    const sId = Number(entry.sale_id);
    if (!isNaN(sId) && sId > 0) {
      const saleExists = stmt('SELECT id FROM sales WHERE id = ?').get(sId);
      if (saleExists) {
        saleId = sId;
      }
    }
  }

  const timePrefix = timestamp.substring(0, 19);

  // Check if entry already exists by sync_id OR by (customer_id, type, amount, timestamp)
  const existing = (syncId ? stmt('SELECT id FROM customer_khata_entries WHERE sync_id = ?').get(syncId) : null) ||
                   stmt(`
                     SELECT id FROM customer_khata_entries 
                     WHERE customer_id = ? AND type = ? AND ABS(amount - ?) < 0.001 
                       AND (timestamp LIKE ? OR timestamp = ?)
                   `).get(custId, type, amount, `${timePrefix}%`, timestamp);

  if (existing) {
    if (syncId) {
      stmt('UPDATE customer_khata_entries SET sync_id = ? WHERE id = ? AND (sync_id IS NULL OR sync_id = ?)').run(syncId, (existing as { id: number }).id, syncId);
    }
    return false;
  }

  stmt(`
    INSERT INTO customer_khata_entries (customer_id, sale_id, type, amount, notes, payment_method, timestamp, sync_id, wasool_for)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(sync_id) DO UPDATE SET
      customer_id = excluded.customer_id,
      amount = excluded.amount,
      type = excluded.type,
      notes = excluded.notes,
      payment_method = excluded.payment_method,
      -- A null cloud value never wipes a locally recorded period:
      -- the desktop's own Wasool entry may be newer than the cloud
      -- copy being re-ingested.
      wasool_for = COALESCE(excluded.wasool_for, customer_khata_entries.wasool_for)
  `).run(custId, saleId, type, amount, notes, paymentMethod, timestamp, syncId, (entry as { wasool_for?: string | null }).wasool_for ?? null);

  recalculateCustomerBalance(custId);
  return true;
}

export function addCustomerLoanPayment(data: { customerId: number, amount: number, paymentMethod?: string, notes?: string, wasoolFor?: string }) {
  const syncId = `khata_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;
  // v2.7.97: which credit this Wasool repays — 'today' (counts in
  // the sale) or 'older' (old-debt recovery). NULL when the caller
  // passes none (legacy callers): older by default.
  const insertKhata = stmt('INSERT INTO customer_khata_entries (customer_id, type, amount, notes, payment_method, sync_id, wasool_for) VALUES (?, ?, ?, ?, ?, ?, ?)');
  const updateBalance = stmt('UPDATE customers SET balance = balance - ? WHERE id = ?');

  const transaction = db.transaction(() => {
    insertKhata.run(data.customerId, 'PAYMENT', data.amount, data.notes || 'Loan Repayment (Udhaar Wasool)', data.paymentMethod || 'Cash', syncId, data.wasoolFor ?? null);
    updateBalance.run(data.amount, data.customerId);
  });

  transaction.immediate();
  return true;
}

export function addCustomerLoanEntry(data: { customerId: number, amount: number, notes?: string, paymentMethod?: string }) {
  const syncId = `khata_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;
  const insertKhata = stmt('INSERT INTO customer_khata_entries (customer_id, type, amount, notes, payment_method, sync_id) VALUES (?, ?, ?, ?, ?, ?)');
  const updateBalance = stmt('UPDATE customers SET balance = balance + ? WHERE id = ?');

  const transaction = db.transaction(() => {
    // v2.7.96: the Add Loan dialog passes the picked method ('Cash'
    // or 'Cash (Previous Day)'); when nothing is passed the old
    // 'Credit / Loan' default stands, exactly as before.
    insertKhata.run(data.customerId, 'LOAN', data.amount, data.notes || 'Manual Credit / Loan Entry', data.paymentMethod || 'Credit / Loan', syncId);
    updateBalance.run(data.amount, data.customerId);
  });

  transaction.immediate();
  return true;
}

export function updateCustomerKhataEntry(data: {
  id: number;
  amount: number;
  notes?: string;
  paymentMethod?: string;
}) {
  const entry = db.prepare('SELECT * FROM customer_khata_entries WHERE id = ?').get(data.id) as (CustomerKhataEntry & { sync_id?: string }) | undefined;
  if (!entry) {
    throw new Error('Khata entry not found');
  }

  // Check 30-minute window
  const entryTime = new Date(entry.timestamp).getTime();
  const now = Date.now();
  const diffMinutes = (now - entryTime) / (1000 * 60);

  if (diffMinutes > 30) {
    throw new Error('Khata entries can only be edited within 30 minutes of creation');
  }

  const newAmount = Number(data.amount);
  if (isNaN(newAmount) || newAmount <= 0) {
    throw new Error('Amount must be greater than 0');
  }

  const updateStmt = db.prepare(`
    UPDATE customer_khata_entries 
    SET amount = ?, notes = COALESCE(?, notes), payment_method = COALESCE(?, payment_method)
    WHERE id = ?
  `);

  const transaction = db.transaction(() => {
    updateStmt.run(newAmount, data.notes !== undefined ? data.notes : null, data.paymentMethod !== undefined ? data.paymentMethod : null, data.id);
    recalculateCustomerBalance(entry.customer_id);
  });

  transaction.immediate();
  return { success: true, customerId: entry.customer_id };
}

export function deleteCustomerKhataEntry(id: number) {
  const entry = db.prepare('SELECT * FROM customer_khata_entries WHERE id = ?').get(id) as (CustomerKhataEntry & { sync_id?: string }) | undefined;
  if (!entry) {
    throw new Error('Khata entry not found');
  }

  const transaction = db.transaction(() => {
    db.prepare('DELETE FROM customer_khata_entries WHERE id = ?').run(id);
    recalculateCustomerBalance(entry.customer_id);
  });

  transaction.immediate();
  return { success: true, customerId: entry.customer_id, syncId: entry.sync_id };
}

export function deleteCustomerKhataBySyncId(syncId: string) {
  if (!syncId) return false;
  const entry = stmt('SELECT * FROM customer_khata_entries WHERE sync_id = ? OR id = ?').get(syncId, syncId) as (CustomerKhataEntry & { sync_id?: string }) | undefined;
  if (!entry) return false;

  const transaction = db.transaction(() => {
    stmt('DELETE FROM customer_khata_entries WHERE id = ?').run(entry.id);
    recalculateCustomerBalance(entry.customer_id);
  });

  transaction.immediate();
  return true;
}

// --- User & Shift Data Access ---
/**
 * Verify a PIN using scrypt hashes. Legacy plaintext PINs are verified with a
 * constant-time compare and transparently re-hashed on first successful login.
 * Never returns the PIN (or its hash) to the caller.
 */
export function verifyUserPin(pin: string) {
  const rows = db
    .prepare('SELECT id, name, role, pin, must_change_pin FROM users')
    .all() as Array<Record<string, unknown>>;
  const res = authenticatePin(rows, pin);
  if (!res.ok) return undefined;
  const { user, userId, needsMigration } = res.value;
  if (needsMigration) {
    db.prepare('UPDATE users SET pin = ? WHERE id = ?').run(hashPin(pin), userId);
  }
  const row = rows.find((r) => Number(r.id) === userId);
  return {
    ...toSafeUser({ id: userId, name: user.name, role: user.role }),
    mustChangePin: Number(row?.must_change_pin ?? 0) === 1,
  };
}

export function clockIn(userId: number) {
  const insert = db.prepare('INSERT INTO shifts (user_id) VALUES (?)');
  const info = insert.run(userId);
  return info.lastInsertRowid;
}

export function clockOut(shiftId: number) {
  const update = db.prepare('UPDATE shifts SET clock_out = CURRENT_TIMESTAMP WHERE id = ?');
  return update.run(shiftId).changes > 0;
}

export function getActiveShift(userId: number) {
  return db.prepare('SELECT * FROM shifts WHERE user_id = ? AND clock_out IS NULL ORDER BY id DESC LIMIT 1').get(userId);
}

// --- Sync & Cloud Integration ---
export function getUnsyncedSales() {
  const sales = stmt(`
    SELECT s.*, u.name as user_name 
    FROM sales s
    LEFT JOIN users u ON s.user_id = u.id
    WHERE s.synced = 0
  `).all() as (Sale & { user_name?: string })[];
  if (sales.length === 0) return [];

  // Batch-fetch items and payments for all unsynced sales in 2 queries (no N+1)
  const ids = sales.map(s => s.id);
  const placeholders = ids.map(() => '?').join(',');
  const allItems = stmt(`SELECT * FROM sale_items WHERE sale_id IN (${placeholders})`).all(...ids);
  const allPayments = stmt(`SELECT * FROM payments WHERE sale_id IN (${placeholders})`).all(...ids);

  const itemsMap = new Map<number, unknown[]>();
  for (const item of allItems as { sale_id: number }[]) {
    let list = itemsMap.get(item.sale_id);
    if (!list) { list = []; itemsMap.set(item.sale_id, list); }
    list.push(item);
  }
  const paymentsMap = new Map<number, unknown[]>();
  for (const payment of allPayments as { sale_id: number }[]) {
    let list = paymentsMap.get(payment.sale_id);
    if (!list) { list = []; paymentsMap.set(payment.sale_id, list); }
    list.push(payment);
  }

  return sales.map(sale => ({
    ...sale,
    items: itemsMap.get(sale.id) || [],
    payments: paymentsMap.get(sale.id) || []
  }));
}

/** Compact the WAL file so the on-disk database doesn't grow unbounded. */
export function checkpointDb() {
  try {
    db.pragma('wal_checkpoint(PASSIVE)');
  } catch (err) {
    console.warn('WAL checkpoint warning:', err);
  }
}

export function markSaleAsSynced(saleId: number) {
  return stmt('UPDATE sales SET synced = 1 WHERE id = ?').run(saleId).changes > 0;
}

// Ingest / Upsert Sale from Firebase Cloud into SQLite
export function upsertCloudSale(cloudSale: Record<string, unknown>) {
  if (!cloudSale || cloudSale.id === undefined || cloudSale.id === null) return false;

  const numericId = Number(cloudSale.id);
  if (isNaN(numericId) || numericId <= 0) return false;

  const existing = stmt('SELECT id, status, refund_amount FROM sales WHERE id = ?').get(numericId) as { id: number; status: string; refund_amount: number } | undefined;

  const subtotal = Number(cloudSale.subtotal) || 0;
  const tax = Number(cloudSale.tax) || 0;
  const discount = Number(cloudSale.discount) || 0;
  const total = Number(cloudSale.total) || 0;
  const paymentMethod = cloudSale.payment_method || cloudSale.paymentMethod || 'Cash';
  const amountTendered = Number(cloudSale.amount_tendered || cloudSale.amountTendered) || total;
  const changeGiven = Number(cloudSale.change_given || cloudSale.changeGiven) || 0;
  const timestamp = cloudSale.timestamp || new Date().toISOString();
  let validUserId: number | null = null;
  if (cloudSale.user_id) {
    const parsedUid = Number(cloudSale.user_id);
    if (!isNaN(parsedUid) && parsedUid > 0) {
      const userExists = stmt('SELECT id FROM users WHERE id = ?').get(parsedUid);
      if (userExists) {
        validUserId = parsedUid;
      }
    }
  }
  const status = cloudSale.status || 'Completed';
  const refundAmount = Number(cloudSale.refund_amount) || 0;

  if (existing) {
    stmt(`
      UPDATE sales 
      SET status = ?, refund_amount = ?, synced = 1
      WHERE id = ?
    `).run(status, refundAmount, numericId);
    return true;
  }

  // Insert new sale into SQLite
  const transaction = db.transaction(() => {
    stmt(`
      INSERT INTO sales (id, subtotal, tax, discount, total, payment_method, amount_tendered, change_given, timestamp, synced, user_id, status, refund_amount)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?)
    `).run(numericId, subtotal, tax, discount, total, paymentMethod, amountTendered, changeGiven, timestamp, validUserId, status, refundAmount);

    // Items
    let itemsList: Record<string, unknown>[] = [];
    if (Array.isArray(cloudSale.items)) {
      itemsList = cloudSale.items as Record<string, unknown>[];
    } else if (cloudSale.items && typeof cloudSale.items === 'object') {
      itemsList = Object.values(cloudSale.items as Record<string, unknown>) as Record<string, unknown>[];
    }

    const insertSaleItem = stmt('INSERT INTO sale_items (sale_id, product_id, qty, price, product_name) VALUES (?, ?, ?, ?, ?)');
    for (const item of itemsList) {
      if (!item) continue;
      const rawProdId = Number(item.product_id ?? item.productId) || 0;
      let actualProdId: number | null = null;

      // The sale-time name snapshot: the payload's own name wins (it
      // is what the originating device sold); otherwise the resolved
      // product's name; the created product's name is filled in below.
      const payloadName = ((item.product_name as string) || (item.productName as string) || (item.name as string) || '').trim();
      let snapshotName = payloadName;
      let resolvedName: string | undefined;

      // 1. Try finding by product id
      if (rawProdId > 0) {
        const prodById = stmt('SELECT id, name FROM products WHERE id = ?').get(rawProdId) as { id: number; name: string } | undefined;
        if (prodById) {
          actualProdId = prodById.id;
          resolvedName = prodById.name;
        }
      }

      // 2. Try finding by barcode
      const rawBarcode = item.product_barcode || item.productBarcode || item.barcode;
      if (!actualProdId && rawBarcode && String(rawBarcode).trim().length > 0) {
        const cleanBarcode = String(rawBarcode).trim();
        const prodByBc = stmt('SELECT id, name FROM products WHERE barcode = ?').get(cleanBarcode) as { id: number; name: string } | undefined;
        if (prodByBc) {
          actualProdId = prodByBc.id;
          resolvedName = prodByBc.name;
        }
      }

      // 3. If still not found, create the product safely
      if (!actualProdId) {
        const name = (item.product_name as string) || (item.productName as string) || (item.name as string) || (rawProdId > 0 ? `Product #${rawProdId}` : 'Custom Item');
        snapshotName = name;
        const category = (item.product_category as string) || (item.productCategory as string) || (item.category as string) || 'General';
        const price = Number(item.price) || 0;
        const barcode = (rawBarcode && String(rawBarcode).trim().length > 0)
          ? String(rawBarcode).trim()
          : (rawProdId > 0 ? `AUTO-${rawProdId}` : `GEN-${Date.now()}-${Math.random().toString(36).substring(2, 6)}`);

        // Check if barcode already exists under another id
        const existingWithBc = stmt('SELECT id FROM products WHERE barcode = ?').get(barcode) as { id: number } | undefined;
        if (existingWithBc) {
          actualProdId = existingWithBc.id;
        } else if (rawProdId > 0) {
          try {
            stmt('INSERT INTO products (id, name, barcode, price, stock, category, cost_price) VALUES (?, ?, ?, ?, 0, ?, 0)')
              .run(rawProdId, name, barcode, price, category);
            actualProdId = rawProdId;
          } catch {
            const res = stmt('INSERT INTO products (name, barcode, price, stock, category, cost_price) VALUES (?, ?, ?, 0, ?, 0)')
              .run(name, `AUTO-${Date.now()}-${Math.random().toString(36).substring(2, 6)}`, price, category);
            actualProdId = res.lastInsertRowid as number;
          }
        } else {
          const res = stmt('INSERT INTO products (name, barcode, price, stock, category, cost_price) VALUES (?, ?, ?, 0, ?, 0)')
            .run(name, barcode, price, category);
          actualProdId = res.lastInsertRowid as number;
        }
      }

      const qty = Number(item.qty ?? item.quantity) || 1;
      const price = Number(item.price) || 0;
      if (actualProdId) {
        insertSaleItem.run(numericId, actualProdId, qty, price, snapshotName || resolvedName || 'Custom Item');
      }
    }

    // Payments
    let paymentsList: Record<string, unknown>[] = [];
    if (Array.isArray(cloudSale.payments)) {
      paymentsList = cloudSale.payments as Record<string, unknown>[];
    } else if (cloudSale.payments && typeof cloudSale.payments === 'object') {
      paymentsList = Object.values(cloudSale.payments as Record<string, unknown>) as Record<string, unknown>[];
    }

    const insertPayment = stmt('INSERT INTO payments (sale_id, method, amount) VALUES (?, ?, ?)');
    if (paymentsList.length > 0) {
      for (const p of paymentsList) {
        if (!p) continue;
        const method = (p.method as string) || (p.payment_method as string) || paymentMethod;
        const amount = Number(p.amount) || total;
        insertPayment.run(numericId, method, amount);
      }
    } else {
      insertPayment.run(numericId, paymentMethod, total);
    }
  });

  transaction.immediate();
  return true;
}

// --- Sales History & Returns Data Access ---

/** Attach items + payments to sale header rows, scoped to those ids
 * only. Every sales read goes through here so no path pays for the
 * whole sale_items / payments tables (v2.7.5: getAllSales used to
 * SELECT * both tables on every open). */
function attachSaleDetails(
  sales: (Sale & { cashier_name?: string })[],
): (Sale & { cashier_name?: string })[] {
  if (sales.length === 0) return [];
  const ids = sales.map((s) => s.id);
  const placeholders = ids.map(() => '?').join(',');
  const items = db
    .prepare(
      `
    SELECT si.*,
           COALESCE(NULLIF(si.product_name, ''), p.name, 'Product #' || si.product_id) as product_name,
           COALESCE(p.barcode, '') as product_barcode,
           COALESCE(p.category, 'General') as product_category
    FROM sale_items si
    LEFT JOIN products p ON si.product_id = p.id
    WHERE si.sale_id IN (${placeholders})
  `,
    )
    .all(...ids) as SaleItemDetails[];
  const payments = db
    .prepare(`SELECT * FROM payments WHERE sale_id IN (${placeholders})`)
    .all(...ids) as Payment[];

  const itemsMap = new Map<number, SaleItemDetails[]>();
  for (const item of items) {
    const list = itemsMap.get(item.sale_id) ?? [];
    list.push(item);
    itemsMap.set(item.sale_id, list);
  }
  const paymentsMap = new Map<number, Payment[]>();
  for (const payment of payments) {
    const list = paymentsMap.get(payment.sale_id) ?? [];
    list.push(payment);
    paymentsMap.set(payment.sale_id, list);
  }
  return sales.map((sale) => ({
    ...sale,
    items: itemsMap.get(sale.id) || [],
    payments: paymentsMap.get(sale.id) || [],
  }));
}

export function getAllSales() {
  const sales = db.prepare(saleHeaderQuery('')).all() as (Sale & { cashier_name?: string })[];
  return attachSaleDetails(sales);
}

/** One page of sales (newest first) with items + payments attached.
 * Total order is (timestamp DESC, id DESC): timestamps alone are not
 * unique (same-second sales), so OFFSET paging without the id
 * tiebreak could skip or duplicate rows. */
export function getSalesPage(
  filter: SalesPageFilter,
  limit: number,
  offset: number,
): { sales: (Sale & { cashier_name?: string })[]; total: number } {
  const { clause, params } = salesFilterClause(filter);
  const total = (db.prepare(`SELECT COUNT(*) as count FROM sales s LEFT JOIN users u ON s.user_id = u.id ${clause}`).get(...params) as { count: number }).count;
  const sales = db
    .prepare(`${saleHeaderQuery(clause)} LIMIT ? OFFSET ?`)
    .all(...params, limit, offset) as (Sale & { cashier_name?: string })[];
  return { sales: attachSaleDetails(sales), total };
}

/** Whole-history + today aggregates for the records view header, in
 * SQL — the view used to reduce over every sale in JS. Method
 * grouping mirrors the view's own string matching exactly. */
export function getSalesStats(): {
  totalSalesCount: number;
  totalGrossRevenue: number;
  totalRefunds: number;
  netRevenue: number;
  todayGross: number;
  todayRefunds: number;
  todayNet: number;
  todayOrders: number;
  todayCash: number;
  todayOnline: number;
  todayKhata: number;
} {
  const today = localTodayKey();
  const [todayStart, todayEnd] = dayRange(today);
  const totals = db.prepare(SALES_TOTALS_SQL).get() as { count: number; gross: number; refunds: number };
  const todayRow = db.prepare(SALES_TODAY_SQL).get(todayStart, todayEnd) as { orders: number; gross: number; refunds: number; cash: number; online: number; khata: number };
  return {
    totalSalesCount: totals.count,
    totalGrossRevenue: totals.gross,
    totalRefunds: totals.refunds,
    netRevenue: totals.gross - totals.refunds,
    todayGross: todayRow.gross,
    todayRefunds: todayRow.refunds,
    todayNet: todayRow.gross - todayRow.refunds,
    todayOrders: todayRow.orders,
    todayCash: todayRow.cash,
    todayOnline: todayRow.online,
    todayKhata: todayRow.khata,
  };
}

/** Lightweight rows for CSV export: headers + item counts, no item or
 * payment detail. Respects the same search/status filter as paging. */
export function getSalesExport(filter: SalesPageFilter): (Sale & { cashier_name?: string; itemCount: number })[] {
  const { clause, params } = salesFilterClause(filter);
  return db
    .prepare(
      `
    SELECT s.*, u.name as cashier_name, COUNT(si.id) as itemCount
    FROM sales s
    LEFT JOIN users u ON s.user_id = u.id
    LEFT JOIN sale_items si ON si.sale_id = s.id
    ${clause}
    GROUP BY s.id
    ORDER BY s.timestamp DESC, s.id DESC
  `,
    )
    .all(...params) as (Sale & { cashier_name?: string; itemCount: number })[];
}

export function deleteSale(saleId: number) {
  const transaction = db.transaction(() => {
    db.prepare('DELETE FROM sale_items WHERE sale_id = ?').run(saleId);
    db.prepare('DELETE FROM payments WHERE sale_id = ?').run(saleId);
    db.prepare('DELETE FROM sales WHERE id = ?').run(saleId);
  });
  transaction.immediate();
  return true;
}

/** Local-time `YYYY-MM-DD HH:MM:SS` stamp, so the first 10 characters
 * are the local day key (see `dayKey` in utils/dailyCash.ts). SQLite
 * CURRENT_TIMESTAMP / `toISOString()` are UTC and would bucket an
 * evening entry onto the wrong local day. */
function localTimestamp(date = new Date()): string {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${p(date.getMonth() + 1)}-${p(date.getDate())} ${p(date.getHours())}:${p(date.getMinutes())}:${p(date.getSeconds())}`;
}

/** Round to whole paisa (2 decimals) for split-refund legs. */
function round2(n: number): number {
  return Math.round(n * 100) / 100;
}

export function returnSaleItems(saleId: number, returnsList: { productId: number, qtyToReturn: number }[]) {
  const selectSale = db.prepare('SELECT * FROM sales WHERE id = ?');
  const selectSaleItems = db.prepare('SELECT * FROM sale_items WHERE sale_id = ?');
  const updateSaleItemReturned = db.prepare('UPDATE sale_items SET returned_qty = returned_qty + ? WHERE sale_id = ? AND product_id = ?');
  const updateProductStock = db.prepare('UPDATE products SET stock = stock + ? WHERE id = ?');
  const updateSaleRefund = db.prepare('UPDATE sales SET refund_amount = refund_amount + ?, status = ? WHERE id = ?');

  const transaction = db.transaction(() => {
    const sale = selectSale.get(saleId) as Sale | undefined;
    if (!sale) throw new Error('Sale not found');

    const saleItems = selectSaleItems.all(saleId) as SaleItem[];
    let totalRefundForThisReturn = 0;

    for (const ret of returnsList) {
      const item = saleItems.find(i => i.product_id === ret.productId);
      if (!item) throw new Error(`Product ID ${ret.productId} not found in this sale`);

      const maxReturnable = item.qty - item.returned_qty;
      if (ret.qtyToReturn > maxReturnable) {
        throw new Error(`Cannot return ${ret.qtyToReturn} items. Only ${maxReturnable} are remaining.`);
      }

      // Update returned quantity for the item
      updateSaleItemReturned.run(ret.qtyToReturn, saleId, ret.productId);

      // Refund calculation
      const itemRefund = item.price * ret.qtyToReturn;
      totalRefundForThisReturn += itemRefund;

      // Restock the product
      updateProductStock.run(ret.qtyToReturn, ret.productId);
    }

    // Recalculate status
    const updatedSaleItems = selectSaleItems.all(saleId) as SaleItem[];
    const allFullyReturned = updatedSaleItems.every(i => i.returned_qty === i.qty);
    const anyReturned = updatedSaleItems.some(i => i.returned_qty > 0);

    let newStatus = 'Completed';
    if (allFullyReturned) {
      newStatus = 'Returned';
    } else if (anyReturned) {
      newStatus = 'Partially Returned';
    }

    // Update sale refund amount and status
    updateSaleRefund.run(totalRefundForThisReturn, newStatus, saleId);

    // Phase 2 (3a): a return of a bill sold on an already-closed
    // previous day posts the refund onto TODAY's ledger — one
    // sale_refunds row per refunded payment leg, dated today — so
    // the closed day's counted closing is never rewritten. The sale
    // row above keeps its original timestamp and carries the refund
    // in refund_amount/status, as before, and restocking above is
    // unchanged. Same-day and unclosed-day returns post nothing
    // extra: their refund already lands on the sale's own day.
    // Khata/credit legs get a row too (audit trail); they move no
    // pool money in the Daily Cash walk.
    if (totalRefundForThisReturn > 0) {
      const saleDay = dayKey(sale.timestamp);
      const today = localTodayKey();
      if (saleDay !== null) {
        const closingRows = db
          .prepare(
            'SELECT date, total, cash_amount, online_amount, timestamp FROM daily_closings',
          )
          .all() as {
          date: string;
          total: number;
          cash_amount: number;
          online_amount: number;
          timestamp: string;
        }[];
        const closedDays = new Set(closingTakesByDay(closingRows).keys());
        if (closedDayRefundPostsToToday(saleDay, today, closedDays)) {
          const legs = db
            .prepare('SELECT method, amount FROM payments WHERE sale_id = ?')
            .all(saleId) as { method: string; amount: number }[];
          const refundTs = localTimestamp();
          const insertRefund = db.prepare(
            'INSERT INTO sale_refunds (sale_id, amount, payment_method, timestamp, note) VALUES (?, ?, ?, ?, ?)',
          );
          const note = `Return of sale #${saleId}`;
          if (legs.length === 0) {
            insertRefund.run(
              saleId,
              round2(totalRefundForThisReturn),
              sale.payment_method || 'Cash',
              refundTs,
              note,
            );
          } else {
            const legTotal = legs.reduce(
              (sum, leg) => sum + (Number(leg.amount) || 0),
              0,
            );
            let remaining = round2(totalRefundForThisReturn);
            legs.forEach((leg, i) => {
              const share =
                legTotal > 0 ? (Number(leg.amount) || 0) / legTotal : 0;
              const amt =
                i === legs.length - 1
                  ? remaining
                  : round2(totalRefundForThisReturn * share);
              remaining = round2(remaining - amt);
              if (amt > 0) {
                insertRefund.run(saleId, amt, leg.method, refundTs, note);
              }
            });
          }
        }
      }
    }
  });

  transaction.immediate();
  return true;
}

// --- Vendors & Branches Data Access ---
export function getAllVendors() {
  return db.prepare('SELECT * FROM vendors').all();
}

export function addVendor(vendor: { name: string, contact: string, category: string }) {
  const insert = db.prepare('INSERT INTO vendors (name, contact, category) VALUES (?, ?, ?)');
  return insert.run(vendor.name, vendor.contact, vendor.category).lastInsertRowid;
}

export function updateVendor(id: number, vendor: { name: string, contact: string, category: string }) {
  const update = db.prepare('UPDATE vendors SET name = ?, contact = ?, category = ? WHERE id = ?');
  return update.run(vendor.name, vendor.contact, vendor.category, id).changes > 0;
}

export function deleteVendor(id: number) {
  const del = db.prepare('DELETE FROM vendors WHERE id = ?');
  return del.run(id).changes > 0;
}

export function getAllPurchaseOrders() {
  const pos = db.prepare(`
    SELECT po.*, v.name as vendor_name, v.contact as vendor_contact, v.category as vendor_category
    FROM purchase_orders po
    JOIN vendors v ON po.vendor_id = v.id
    ORDER BY po.timestamp DESC
  `).all() as (PurchaseOrder & { vendor_name: string; vendor_contact: string; vendor_category: string })[];

  if (pos.length === 0) return [];

  // Batch-fetch items, payments and order entries for all POs in 3 queries (no N+1)
  const ids = pos.map(po => po.id);
  const placeholders = ids.map(() => '?').join(',');

  const allItems = db.prepare(`
    SELECT poi.*, p.name as product_name, p.barcode as product_barcode
    FROM purchase_order_items poi
    JOIN products p ON poi.product_id = p.id
    WHERE poi.po_id IN (${placeholders})
  `).all(...ids) as PurchaseOrderItem[];

  const allPayments = db.prepare(`
    SELECT * FROM vendor_payments
    WHERE po_id IN (${placeholders})
    ORDER BY timestamp DESC
  `).all(...ids) as VendorPayment[];

  const allEntries = db.prepare(`
    SELECT * FROM vendor_order_entries
    WHERE po_id IN (${placeholders})
    ORDER BY timestamp DESC
  `).all(...ids) as VendorOrderEntry[];

  const groupByPo = <T extends { po_id: number }>(rows: T[]) => {
    const map = new Map<number, T[]>();
    for (const row of rows) {
      let list = map.get(row.po_id);
      if (!list) { list = []; map.set(row.po_id, list); }
      list.push(row);
    }
    return map;
  };

  const itemsMap = groupByPo(allItems);
  const paymentsMap = groupByPo(allPayments);
  const entriesMap = groupByPo(allEntries);

  return pos.map(po => ({
    ...po,
    paid_amount: po.paid_amount || 0,
    payment_status: po.payment_status || 'Unpaid',
    items: itemsMap.get(po.id) || [],
    payments: paymentsMap.get(po.id) || [],
    order_entries: entriesMap.get(po.id) || []
  }));
}

export function addVendorPayment(payment: { poId: number, vendorId: number, amount: number, paymentMethod?: string, notes?: string, receiptUrl?: string }) {
  const insertPayment = db.prepare('INSERT INTO vendor_payments (po_id, vendor_id, amount, payment_method, notes, receipt_url) VALUES (?, ?, ?, ?, ?, ?)');
  const selectPO = db.prepare('SELECT * FROM purchase_orders WHERE id = ?');
  const updatePOPayment = db.prepare('UPDATE purchase_orders SET paid_amount = ?, payment_status = ? WHERE id = ?');

  const transaction = db.transaction(() => {
    const po = selectPO.get(payment.poId) as PurchaseOrder | undefined;
    if (!po) throw new Error('Purchase Order not found');

    insertPayment.run(
      payment.poId,
      payment.vendorId,
      payment.amount,
      payment.paymentMethod || 'Cash',
      payment.notes || '',
      payment.receiptUrl || null
    );

    const newPaidAmount = (po.paid_amount || 0) + payment.amount;
    let newStatus = 'Unpaid';
    if (newPaidAmount >= po.total_cost) {
      newStatus = 'Paid';
    } else if (newPaidAmount > 0) {
      newStatus = 'Partially Paid';
    }

    updatePOPayment.run(newPaidAmount, newStatus, payment.poId);
  });

  transaction.immediate();
  return true;
}

export function getVendorPayments(vendorId?: number) {
  if (vendorId) {
    return db.prepare(`
      SELECT vp.*, COALESCE(v.name, 'Unknown Vendor') as vendor_name 
      FROM vendor_payments vp 
      LEFT JOIN vendors v ON vp.vendor_id = v.id 
      LEFT JOIN purchase_orders po ON vp.po_id = po.id
      WHERE vp.vendor_id = ? 
      ORDER BY vp.timestamp DESC
    `).all(vendorId);
  }
  return db.prepare(`
    SELECT vp.*, COALESCE(v.name, 'Unknown Vendor') as vendor_name 
    FROM vendor_payments vp 
    LEFT JOIN vendors v ON vp.vendor_id = v.id 
    LEFT JOIN purchase_orders po ON vp.po_id = po.id
    ORDER BY vp.timestamp DESC
  `).all();
}

export function getVendorOrderEntries(vendorId?: number) {
  if (vendorId) {
    return db.prepare(`
      SELECT voe.*, COALESCE(v.name, 'Unknown Vendor') as vendor_name 
      FROM vendor_order_entries voe 
      LEFT JOIN vendors v ON voe.vendor_id = v.id 
      LEFT JOIN purchase_orders po ON voe.po_id = po.id
      WHERE voe.vendor_id = ? 
      ORDER BY voe.timestamp DESC
    `).all(vendorId);
  }
  return db.prepare(`
    SELECT voe.*, COALESCE(v.name, 'Unknown Vendor') as vendor_name 
    FROM vendor_order_entries voe 
    LEFT JOIN vendors v ON voe.vendor_id = v.id 
    LEFT JOIN purchase_orders po ON voe.po_id = po.id
    ORDER BY voe.timestamp DESC
  `).all();
}

export function createPurchaseOrder(
  vendorId: number,
  items: { productId: number, qty: number, costPrice: number }[],
  customTotalCost?: number,
  notes?: string,
  billUrl?: string
) {
  const findExistingPO = db.prepare('SELECT * FROM purchase_orders WHERE vendor_id = ? ORDER BY id DESC LIMIT 1');
  const updatePO = db.prepare(`
    UPDATE purchase_orders 
    SET total_cost = total_cost + ?, 
        notes = CASE WHEN notes = '' THEN ? ELSE notes || ' | ' || ? END, 
        bill_url = COALESCE(?, bill_url),
        timestamp = CURRENT_TIMESTAMP 
    WHERE id = ?
  `);
  const updatePaymentStatus = db.prepare('UPDATE purchase_orders SET payment_status = CASE WHEN paid_amount >= total_cost AND total_cost > 0 THEN \'Paid\' WHEN paid_amount > 0 THEN \'Partially Paid\' ELSE \'Unpaid\' END WHERE id = ?');
  const insertPO = db.prepare('INSERT INTO purchase_orders (vendor_id, total_cost, status, notes, bill_url) VALUES (?, ?, ?, ?, ?)');
  const insertPOItem = db.prepare('INSERT INTO purchase_order_items (po_id, product_id, qty, cost_price) VALUES (?, ?, ?, ?)');
  const insertOrderEntry = db.prepare('INSERT INTO vendor_order_entries (po_id, vendor_id, amount, notes, bill_url) VALUES (?, ?, ?, ?, ?)');

  let poId = 0;
  const transaction = db.transaction(() => {
    const calculatedTotal = items.reduce((sum, item) => sum + (item.qty * item.costPrice), 0);
    const finalTotal = typeof customTotalCost === 'number' && customTotalCost > 0 ? customTotalCost : calculatedTotal;

    // Check if vendor already has a purchase order
    const existing = findExistingPO.get(vendorId) as PurchaseOrder | undefined;

    if (existing) {
      // Sum the new order amount into the vendor's existing PO
      poId = existing.id;
      updatePO.run(finalTotal, notes || '', notes || '', billUrl || null, poId);
      updatePaymentStatus.run(poId);
    } else {
      // Create new unified PO for this vendor
      const info = insertPO.run(vendorId, finalTotal, 'Pending', notes || '', billUrl || null);
      poId = info.lastInsertRowid as number;
    }

    // Record this specific order invoice entry in the history ledger
    insertOrderEntry.run(poId, vendorId, finalTotal, notes || '', billUrl || null);

    for (const item of items) {
      insertPOItem.run(poId, item.productId, item.qty, item.costPrice);
    }
  });

  transaction.immediate();
  return poId;
}

export function receivePurchaseOrder(poId: number) {
  const selectPO = db.prepare('SELECT * FROM purchase_orders WHERE id = ?');
  const selectItems = db.prepare('SELECT * FROM purchase_order_items WHERE po_id = ?');
  const updatePOStatus = db.prepare("UPDATE purchase_orders SET status = 'Received' WHERE id = ?");
  const updateProductStock = db.prepare('UPDATE products SET stock = stock + ? WHERE id = ?');

  const transaction = db.transaction(() => {
    const po = selectPO.get(poId) as PurchaseOrder | undefined;
    if (!po) throw new Error('Purchase Order not found');
    if (po.status === 'Received') throw new Error('Purchase Order is already received');

    const items = selectItems.all(poId) as { product_id: number; qty: number }[];
    for (const item of items) {
      updateProductStock.run(item.qty, item.product_id);
    }

    updatePOStatus.run(poId);
  });

  transaction.immediate();
  return true;
}

export function deletePurchaseOrder(poId: number, bypassTimeCheck = false) {
  const selectPO = db.prepare('SELECT * FROM purchase_orders WHERE id = ?');
  const deleteItems = db.prepare('DELETE FROM purchase_order_items WHERE po_id = ?');
  const deletePayments = db.prepare('DELETE FROM vendor_payments WHERE po_id = ?');
  const deleteEntries = db.prepare('DELETE FROM vendor_order_entries WHERE po_id = ?');
  const deletePO = db.prepare('DELETE FROM purchase_orders WHERE id = ?');

  const transaction = db.transaction(() => {
    const po = selectPO.get(poId) as PurchaseOrder | undefined;
    if (!po) throw new Error('Purchase Order not found');

    if (!bypassTimeCheck) {
      const createdTime = new Date(po.timestamp.replace(' ', 'T')).getTime();
      const diffMinutes = (Date.now() - createdTime) / (1000 * 60);
      if (diffMinutes > 30) {
        throw new Error('Purchase Order was created more than 30 minutes ago and is now permanent.');
      }
    }

    deleteItems.run(poId);
    deletePayments.run(poId);
    deleteEntries.run(poId);
    deletePO.run(poId);
  });
  transaction.immediate();
  return true;
}

export function deleteVendorPayment(paymentId: number, bypassTimeCheck = false) {
  const selectPayment = db.prepare('SELECT * FROM vendor_payments WHERE id = ?');
  const deletePaymentStmt = db.prepare('DELETE FROM vendor_payments WHERE id = ?');
  const updatePO = db.prepare('UPDATE purchase_orders SET paid_amount = MAX(0, paid_amount - ?), payment_status = CASE WHEN MAX(0, paid_amount - ?) >= total_cost AND total_cost > 0 THEN \'Paid\' WHEN MAX(0, paid_amount - ?) > 0 THEN \'Partially Paid\' ELSE \'Unpaid\' END WHERE id = ?');

  const transaction = db.transaction(() => {
    const payment = selectPayment.get(paymentId) as VendorPayment | undefined;
    if (!payment) throw new Error('Payment record not found');

    if (!bypassTimeCheck) {
      const createdTime = new Date(payment.timestamp.replace(' ', 'T')).getTime();
      const diffMinutes = (Date.now() - createdTime) / (1000 * 60);
      if (diffMinutes > 30) {
        throw new Error('This payment was recorded more than 30 minutes ago and is now permanent.');
      }
    }

    deletePaymentStmt.run(paymentId);
    if (payment.po_id) {
      updatePO.run(payment.amount, payment.amount, payment.amount, payment.po_id);
    }
  });

  transaction.immediate();
  return true;
}

export function updateVendorPayment(paymentId: number, updateData: { amount: number, paymentMethod?: string, notes?: string, receiptUrl?: string }, bypassTimeCheck = false) {
  const selectPayment = db.prepare('SELECT * FROM vendor_payments WHERE id = ?');
  const updatePaymentStmt = db.prepare('UPDATE vendor_payments SET amount = ?, payment_method = ?, notes = ?, receipt_url = COALESCE(?, receipt_url) WHERE id = ?');
  const updatePO = db.prepare('UPDATE purchase_orders SET paid_amount = MAX(0, paid_amount + ?), payment_status = CASE WHEN MAX(0, paid_amount + ?) >= total_cost AND total_cost > 0 THEN \'Paid\' WHEN MAX(0, paid_amount + ?) > 0 THEN \'Partially Paid\' ELSE \'Unpaid\' END WHERE id = ?');

  const transaction = db.transaction(() => {
    const payment = selectPayment.get(paymentId) as VendorPayment | undefined;
    if (!payment) throw new Error('Payment record not found');

    if (!bypassTimeCheck) {
      const createdTime = new Date(payment.timestamp.replace(' ', 'T')).getTime();
      const diffMinutes = (Date.now() - createdTime) / (1000 * 60);
      if (diffMinutes > 30) {
        throw new Error('This payment was recorded more than 30 minutes ago and is now permanent.');
      }
    }

    const diff = updateData.amount - payment.amount;
    updatePaymentStmt.run(updateData.amount, updateData.paymentMethod || payment.payment_method, updateData.notes ?? payment.notes, updateData.receiptUrl !== undefined ? updateData.receiptUrl : (payment.receipt_url || null), paymentId);
    if (payment.po_id && diff !== 0) {
      updatePO.run(diff, diff, diff, payment.po_id);
    }
  });

  transaction.immediate();
  return true;
}

export function deleteVendorOrderEntry(entryId: number, bypassTimeCheck = false) {
  const selectEntry = db.prepare('SELECT * FROM vendor_order_entries WHERE id = ?');
  const deleteEntryStmt = db.prepare('DELETE FROM vendor_order_entries WHERE id = ?');
  const updatePO = db.prepare('UPDATE purchase_orders SET total_cost = MAX(0, total_cost - ?), payment_status = CASE WHEN paid_amount >= MAX(0, total_cost - ?) AND MAX(0, total_cost - ?) > 0 THEN \'Paid\' WHEN paid_amount > 0 THEN \'Partially Paid\' ELSE \'Unpaid\' END WHERE id = ?');

  const transaction = db.transaction(() => {
    const entry = selectEntry.get(entryId) as VendorOrderEntry | undefined;
    if (!entry) throw new Error('Order entry record not found');

    if (!bypassTimeCheck) {
      const createdTime = new Date(entry.timestamp.replace(' ', 'T')).getTime();
      const diffMinutes = (Date.now() - createdTime) / (1000 * 60);
      if (diffMinutes > 30) {
        throw new Error('This order entry was recorded more than 30 minutes ago and is now permanent.');
      }
    }

    deleteEntryStmt.run(entryId);
    if (entry.po_id) {
      updatePO.run(entry.amount, entry.amount, entry.amount, entry.po_id);
    }
  });

  transaction.immediate();
  return true;
}

export function updateVendorOrderEntry(entryId: number, updateData: { amount: number, notes?: string, billUrl?: string }, bypassTimeCheck = false) {
  const selectEntry = db.prepare('SELECT * FROM vendor_order_entries WHERE id = ?');
  const updateEntryStmt = db.prepare('UPDATE vendor_order_entries SET amount = ?, notes = ?, bill_url = COALESCE(?, bill_url) WHERE id = ?');
  const updatePO = db.prepare('UPDATE purchase_orders SET total_cost = MAX(0, total_cost + ?), payment_status = CASE WHEN paid_amount >= MAX(0, total_cost + ?) AND MAX(0, total_cost + ?) > 0 THEN \'Paid\' WHEN paid_amount > 0 THEN \'Partially Paid\' ELSE \'Unpaid\' END WHERE id = ?');

  const transaction = db.transaction(() => {
    const entry = selectEntry.get(entryId) as VendorOrderEntry | undefined;
    if (!entry) throw new Error('Order entry record not found');

    if (!bypassTimeCheck) {
      const createdTime = new Date(entry.timestamp.replace(' ', 'T')).getTime();
      const diffMinutes = (Date.now() - createdTime) / (1000 * 60);
      if (diffMinutes > 30) {
        throw new Error('This order entry was recorded more than 30 minutes ago and is now permanent.');
      }
    }

    const diff = updateData.amount - entry.amount;
    updateEntryStmt.run(updateData.amount, updateData.notes ?? entry.notes, updateData.billUrl !== undefined ? updateData.billUrl : (entry.bill_url || null), entryId);
    if (entry.po_id && diff !== 0) {
      updatePO.run(diff, diff, diff, entry.po_id);
    }
  });

  transaction.immediate();
  return true;
}

export function getStoreBranches() {
  return db.prepare('SELECT * FROM store_branches').all();
}

// --- Expense Tracking Operations ---
export function getAllExpenses() {
  return db.prepare('SELECT * FROM expenses ORDER BY timestamp DESC').all();
}

export function addExpense(expense: { id?: number, amount: number, description: string, category: string, loggedBy: string, timestamp?: string, paymentMethod?: string }) {
  const method = expense.paymentMethod ?? 'Cash';
  if (expense.id && expense.timestamp) {
    const insert = db.prepare('INSERT OR REPLACE INTO expenses (id, amount, description, category, logged_by, timestamp, payment_method) VALUES (?, ?, ?, ?, ?, ?, ?)');
    const info = insert.run(expense.id, expense.amount, expense.description, expense.category, expense.loggedBy, expense.timestamp, method);
    return info.lastInsertRowid;
  } else if (expense.timestamp) {
    const insert = db.prepare('INSERT INTO expenses (amount, description, category, logged_by, timestamp, payment_method) VALUES (?, ?, ?, ?, ?, ?)');
    const info = insert.run(expense.amount, expense.description, expense.category, expense.loggedBy, expense.timestamp, method);
    return info.lastInsertRowid;
  }
  const insert = db.prepare('INSERT INTO expenses (amount, description, category, logged_by, payment_method) VALUES (?, ?, ?, ?, ?)');
  const info = insert.run(expense.amount, expense.description, expense.category, expense.loggedBy, method);
  return info.lastInsertRowid;
}

export function upsertExpense(expense: { id?: number, amount: number, description: string, category: string, loggedBy: string, timestamp?: string, paymentMethod?: string }) {
  if (expense.id) {
    const existing = stmt('SELECT id FROM expenses WHERE id = ?').get(expense.id);
    if (existing) {
      const update = stmt('UPDATE expenses SET amount = ?, description = ?, category = ?, logged_by = ?, timestamp = COALESCE(?, timestamp), payment_method = COALESCE(?, payment_method) WHERE id = ?');
      update.run(expense.amount, expense.description, expense.category, expense.loggedBy, expense.timestamp || null, expense.paymentMethod ?? null, expense.id);
      return expense.id;
    }
  }
  return addExpense(expense);
}

export function updateExpense(id: number, expense: { amount: number, description: string, category: string, loggedBy: string, paymentMethod?: string }) {
  const update = db.prepare('UPDATE expenses SET amount = ?, description = ?, category = ?, logged_by = ?, payment_method = COALESCE(?, payment_method) WHERE id = ?');
  const info = update.run(expense.amount, expense.description, expense.category, expense.loggedBy, expense.paymentMethod ?? null, id);
  return info.changes > 0;
}

export function deleteExpense(id: number) {
  const del = db.prepare('DELETE FROM expenses WHERE id = ?');
  const info = del.run(id);
  return info.changes > 0;
}

// --- Analytics & Financial Reporting ---
export function getSalesAnalytics() {
  const totalRevenue = db.prepare('SELECT SUM(total) as revenue FROM sales').get() as { revenue: number | null };
  const totalOrders = db.prepare('SELECT COUNT(*) as count FROM sales').get() as { count: number };
  const avgTicket = db.prepare('SELECT AVG(total) as avgTicket FROM sales').get() as { avgTicket: number | null };

  const salesByMethod = db.prepare(`
    SELECT payment_method as method, SUM(total) as value 
    FROM sales 
    GROUP BY payment_method
  `).all();

  const topProducts = db.prepare(`
    SELECT p.name, SUM(si.qty) as qty, SUM(si.qty * si.price) as revenue
    FROM sale_items si
    JOIN products p ON si.product_id = p.id
    GROUP BY si.product_id
    ORDER BY qty DESC
    LIMIT 5
  `).all();

  // Trend windows use the same bare-date ranges as the financials
  // below (see analyticsQueries.ts): one range predicate per scope, so
  // idx_sales_timestamp serves them, and cost is one JOIN aggregate
  // instead of a correlated subquery per sale. Bucket labels come
  // from the timestamp prefix, exactly like Daily Cash day bucketing.
  const todayKey = localTodayKey();
  const thisMonthKey = todayKey.slice(0, 7);
  const thisYear = new Date().getFullYear();

  // 30 Days Daily Trend (local today and the 30 days before it).
  const dailyTrend = db.prepare(trendQuery(10, 'date')).all(addDays(todayKey, -30), addDays(todayKey, -30));

  // 12 Months Monthly Trend (this month and the 11 before it).
  const monthlyTrend = db.prepare(trendQuery(7, 'month')).all(monthRange(shiftMonthKey(thisMonthKey, -11))[0], monthRange(shiftMonthKey(thisMonthKey, -11))[0]);

  // 5 Years Yearly Trend (this year and the 4 before it).
  const yearlyTrend = db.prepare(trendQuery(4, 'year')).all(`${thisYear - 4}-01-01`, `${thisYear - 4}-01-01`);


  // Financials: one bare-date range per scope (see
  // analyticsQueries.ts). The old OR-of-three-predicates form scanned
  // the whole sales table and mixed UTC/local days; the range form
  // uses idx_sales_timestamp and buckets exactly like Daily Cash.
  const financialsFor = (start: string, end: string) => {
    const row = db.prepare(FINANCIALS_SQL).get(start, end) as {
      revenue: number; refunds: number; orders: number; cost: number;
    };
    const expenses = (db.prepare(EXPENSES_TOTAL_SQL).get(start, end) as { total: number }).total;
    return {
      revenue: row.revenue,
      refunds: row.refunds,
      orders: row.orders,
      cost: row.cost,
      expenses,
      profit: row.revenue - row.refunds - row.cost - expenses,
    };
  };

  // Today's financials
  const [todayStart, todayEnd] = dayRange(todayKey);
  const todayFinancials = financialsFor(todayStart, todayEnd);

  // Monthly financials
  const [monthStart, monthEnd] = monthRange(thisMonthKey);
  const monthFinancials = financialsFor(monthStart, monthEnd);

  // Yearly financials
  const [yearStart, yearEnd] = yearRange(thisYear);
  const yearFinancials = financialsFor(yearStart, yearEnd);


  return {
    summary: {
      totalRevenue: totalRevenue.revenue || 0,
      totalOrders: totalOrders.count || 0,
      avgTicket: avgTicket.avgTicket || 0
    },
    salesByMethod,
    topProducts,
    dailyTrend,
    monthlyTrend,
    yearlyTrend,
    financials: {
      today: todayFinancials,
      month: monthFinancials,
      year: yearFinancials
    }
  };
}

// --- Terminal settings (key/value) ---
export function getSetting(key: string): string | null {
  const row = db.prepare('SELECT value FROM settings WHERE key = ?').get(key) as { value: string } | undefined;
  return row?.value ?? null;
}

export function setSetting(key: string, value: string): void {
  db.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value').run(key, value);
}

// v2.2.0 money migration (prepared, NOT auto-run — see moneyMigration.ts).
// Run once from a maintenance console during the v2.2.0 window via
// runMoneyMigration(). Rollback = restore the .paisa-backup-* file.
import {
  migrateMoneyColumnsToPaisa,
  MONEY_COLUMNS,
  MoneyMigrationReport,
} from './main/db/moneyMigration';
export { MONEY_COLUMNS };
export type { MoneyMigrationReport };
export function runMoneyMigration(): MoneyMigrationReport {
  return migrateMoneyColumnsToPaisa(db, dbPath);
}

// --- In-App User/PIN Dashboard APIs ---
/** All users WITHOUT PIN material — secrets never cross IPC. */
export function getAllUsers() {
  return db.prepare('SELECT id, name, role, must_change_pin FROM users').all() as Array<{
    id: number; name: string; role: string; must_change_pin: number;
  }>;
}

function requireValidPin(pin: unknown): string {
  const res = validatePin(pin);
  if (!res.ok) {
    throw new Error(res.error.map((e) => e.message).join(' '));
  }
  return res.value;
}

export function addUser(user: { name: string, pin: string, role: string }) {
  const cleanPin = requireValidPin(user.pin);
  const insert = db.prepare('INSERT INTO users (name, pin, role) VALUES (?, ?, ?)');
  return insert.run(user.name, hashPin(cleanPin), user.role).lastInsertRowid;
}

export function updateUser(id: number, user: { name: string, pin: string, role: string }) {
  // Accept plaintext (hash it) or an already-hashed value (store as-is, never double-hash).
  const storedPin = isHashed(user.pin) ? user.pin : hashPin(requireValidPin(user.pin));
  const update = db.prepare('UPDATE users SET name = ?, pin = ?, role = ? WHERE id = ?');
  return update.run(user.name, storedPin, user.role, id).changes > 0;
}

/** Rotate a user's PIN (used by the forced-rotation flow and PIN change UI). */
export function changeUserPin(userId: number, newPin: string): boolean {
  const cleanPin = requireValidPin(newPin);
  const changes = db
    .prepare('UPDATE users SET pin = ?, must_change_pin = 0 WHERE id = ?')
    .run(hashPin(cleanPin), userId).changes;
  return changes > 0;
}

export function deleteUser(id: number) {
  return db.prepare('DELETE FROM users WHERE id = ?').run(id).changes > 0;
}

// Ingest / Upsert Purchase Order from Firebase Cloud into SQLite
export function upsertCloudPurchaseOrder(cloudPo: Record<string, unknown>) {
  if (!cloudPo) return false;

  const vendorName = (cloudPo.vendor_name as string) || '';
  if (!vendorName) return false;

  let vendor = stmt('SELECT id, name FROM vendors WHERE LOWER(name) = LOWER(?)').get(vendorName) as { id: number; name: string } | undefined;
  if (!vendor) {
    const contact = (cloudPo.phone as string) || (cloudPo.contact_person as string) || '';
    const info = stmt('INSERT INTO vendors (name, contact, category) VALUES (?, ?, ?)').run(vendorName, contact, 'General');
    vendor = { id: info.lastInsertRowid as number, name: vendorName };
  }

  const vendorId = vendor.id;
  const totalCost = Number(cloudPo.total_cost || cloudPo.total_amount) || 0;
  const paidAmount = Number(cloudPo.paid_amount) || 0;
  const paymentStatus = (cloudPo.payment_status as 'Unpaid' | 'Partially Paid' | 'Paid') || (paidAmount >= totalCost && totalCost > 0 ? 'Paid' : (paidAmount > 0 ? 'Partially Paid' : 'Unpaid'));
  const status = (cloudPo.status as 'Pending' | 'Received' | 'Cancelled') || 'Pending';
  const notes = (cloudPo.notes as string) || '';
  const billUrl = (cloudPo.bill_url as string) || null;
  const timestamp = (cloudPo.timestamp as string) || new Date().toISOString();

  // Find existing PO for this vendor
  const existingPO = stmt('SELECT * FROM purchase_orders WHERE vendor_id = ? ORDER BY id DESC LIMIT 1').get(vendorId) as PurchaseOrder | undefined;

  let poId = 0;
  db.transaction(() => {
    if (existingPO) {
      poId = existingPO.id;
      stmt(`
        UPDATE purchase_orders 
        SET total_cost = ?, paid_amount = ?, payment_status = ?, status = ?, notes = ?, bill_url = COALESCE(?, bill_url), timestamp = ?
        WHERE id = ?
      `).run(totalCost, paidAmount, paymentStatus, status, notes, billUrl, timestamp, poId);
    } else {
      const info = stmt(`
        INSERT INTO purchase_orders (vendor_id, total_cost, paid_amount, payment_status, status, notes, bill_url, timestamp)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      `).run(vendorId, totalCost, paidAmount, paymentStatus, status, notes, billUrl, timestamp);
      poId = info.lastInsertRowid as number;
    }

    // Ingest vendor_order_entries non-destructively if present
    let orderEntriesList: Record<string, unknown>[] = [];
    if (Array.isArray(cloudPo.order_entries)) {
      orderEntriesList = cloudPo.order_entries as Record<string, unknown>[];
    } else if (cloudPo.order_entries && typeof cloudPo.order_entries === 'object') {
      orderEntriesList = Object.values(cloudPo.order_entries) as Record<string, unknown>[];
    }

    if (orderEntriesList.length > 0) {
      const existingEntries = stmt('SELECT amount, timestamp, notes FROM vendor_order_entries WHERE po_id = ?').all(poId) as { amount: number; timestamp: string; notes: string }[];
      const insertEntry = stmt('INSERT INTO vendor_order_entries (po_id, vendor_id, amount, notes, bill_url, timestamp) VALUES (?, ?, ?, ?, ?, ?)');
      for (const entry of orderEntriesList) {
        if (!entry) continue;
        const amt = Number(entry.amount) || 0;
        const entryNotes = String(entry.notes || '');
        const entryBillUrl = (entry.bill_url as string) || null;
        const entryTime = String(entry.timestamp || timestamp);
        const exists = existingEntries.some(e => Math.abs(e.amount - amt) < 0.01 && (e.timestamp === entryTime || (entryNotes && e.notes === entryNotes)));
        if (!exists) {
          insertEntry.run(poId, vendorId, amt, entryNotes, entryBillUrl, entryTime);
        }
      }
    }

    // Ingest vendor_payments non-destructively if present
    let paymentsList: Record<string, unknown>[] = [];
    if (Array.isArray(cloudPo.payments)) {
      paymentsList = cloudPo.payments as Record<string, unknown>[];
    } else if (cloudPo.payments && typeof cloudPo.payments === 'object') {
      paymentsList = Object.values(cloudPo.payments) as Record<string, unknown>[];
    }

    if (paymentsList.length > 0) {
      const existingPayments = stmt('SELECT amount, timestamp, notes FROM vendor_payments WHERE po_id = ?').all(poId) as { amount: number; timestamp: string; notes: string }[];
      const insertPayment = stmt('INSERT INTO vendor_payments (po_id, vendor_id, amount, payment_method, notes, receipt_url, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)');
      for (const pay of paymentsList) {
        if (!pay) continue;
        const amt = Number(pay.amount) || 0;
        const method = pay.payment_method || 'Cash';
        const payNotes = pay.notes || '';
        const payReceiptUrl = (pay.receipt_url as string) || null;
        const payTime = pay.timestamp || timestamp;
        const exists = existingPayments.some(p => Math.abs(p.amount - amt) < 0.01 && (p.timestamp === payTime || (payNotes && p.notes === payNotes)));
        if (!exists) {
          insertPayment.run(poId, vendorId, amt, method, payNotes, payReceiptUrl, payTime);
        }
      }
    }

    // Self-heal total_cost: the merged local order entries are the authoritative
    // ledger. Every local mutation keeps total_cost in lockstep with entries
    // via atomic SQL, so a total lower than the entries' sum can only mean the
    // cloud node was clobbered by a stale write (e.g. a mobile read-modify-write
    // that computed totals from zero). Never let the total regress below it.
    const entriesSumRow = stmt(
      'SELECT COALESCE(SUM(amount), 0) AS s FROM vendor_order_entries WHERE po_id = ?'
    ).get(poId) as { s: number };
    const entriesSum = Number(entriesSumRow?.s) || 0;
    const healedTotal = Math.max(totalCost, entriesSum);

    // Always recalculate true total paid amount from all payments
    const sumResult = stmt('SELECT SUM(amount) as total FROM vendor_payments WHERE po_id = ?').get(poId) as { total: number | null };
    const actualPaid = sumResult && sumResult.total !== null ? sumResult.total : paidAmount;
    const finalPaid = Math.max(actualPaid, paidAmount);
    const finalStatus = finalPaid >= healedTotal && healedTotal > 0 ? 'Paid' : (finalPaid > 0 ? 'Partially Paid' : 'Unpaid');
    stmt('UPDATE purchase_orders SET total_cost = ?, paid_amount = ?, payment_status = ? WHERE id = ?').run(healedTotal, finalPaid, finalStatus, poId);
  }).immediate();

  return true;
}

// ============================================================================
// Phone-only nodes: ingest-only mirrors (no desktop write paths exist).
// The cloud key is the canonical id (the phone writes id == key, but the
// key is authoritative). Epoch fields accept numbers or numeric strings;
// anything else stores as NULL rather than a guessed value.
// ============================================================================

function toEpochMs(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string' && /^\d+$/.test(value.trim())) return Number(value.trim());
  return null;
}

/** Ingest / Upsert a Daily Closing record from Firebase Cloud into SQLite. */
export function upsertCloudDailyClosing(cloudId: string, rec: Record<string, unknown>): boolean {
  if (!cloudId || !rec || typeof rec !== 'object') return false;
  stmt(`
    INSERT INTO daily_closings (id, date, total, cash_amount, online_amount, notes, logged_by, timestamp)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      date = excluded.date,
      total = excluded.total,
      cash_amount = excluded.cash_amount,
      online_amount = excluded.online_amount,
      notes = excluded.notes,
      logged_by = excluded.logged_by,
      timestamp = excluded.timestamp
  `).run(
    cloudId,
    typeof rec.date === 'string' ? rec.date : '',
    Number(rec.total) || 0,
    Number(rec.cash_amount) || 0,
    Number(rec.online_amount) || 0,
    typeof rec.notes === 'string' ? rec.notes : '',
    typeof rec.logged_by === 'string' ? rec.logged_by : 'Admin',
    typeof rec.timestamp === 'string' ? rec.timestamp : '',
  );
  return true;
}

/** Delete a locally mirrored Daily Closing (phone deleted it in the cloud). */
export function deleteCloudDailyClosing(cloudId: string): boolean {
  if (!cloudId) return false;
  return db.prepare('DELETE FROM daily_closings WHERE id = ?').run(cloudId).changes > 0;
}

/** Ingest / Upsert a manual drawer correction from Firebase into SQLite.
 * Corrections are entered on the phone only; this is a read mirror. */
export function upsertCloudDailyCashAdjustment(cloudId: string, rec: Record<string, unknown>): boolean {
  if (!cloudId || !rec || typeof rec !== 'object') return false;
  stmt(`
    INSERT INTO daily_cash_adjustments (id, amount, reason, timestamp)
    VALUES (?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      amount = excluded.amount,
      reason = excluded.reason,
      timestamp = excluded.timestamp
  `).run(
    cloudId,
    Number(rec.amount) || 0,
    typeof rec.reason === 'string' ? rec.reason : '',
    typeof rec.timestamp === 'string' ? rec.timestamp : '',
  );
  return true;
}

/** Delete a locally mirrored drawer correction (phone deleted it in the cloud). */
export function deleteCloudDailyCashAdjustment(cloudId: string): boolean {
  if (!cloudId) return false;
  return db.prepare('DELETE FROM daily_cash_adjustments WHERE id = ?').run(cloudId).changes > 0;
}

/** Ingest / Upsert a pool transfer / owner draw from Firebase into
 * SQLite. Movements are entered on the phone only; this is a read
 * mirror. Records with an unrecognised kind or a non-positive amount
 * are skipped — the direction must never be guessed. */
export function upsertCloudCashMovement(cloudId: string, rec: Record<string, unknown>): boolean {
  if (!cloudId || !rec || typeof rec !== 'object') return false;
  const kind = tryParseCashMovementKind(typeof rec.kind === 'string' ? rec.kind : typeof rec.type === 'string' ? rec.type : null);
  if (kind === null) return false;
  const amount = Number(rec.amount) || 0;
  if (amount <= 0) return false;
  const pool = typeof rec.source_pool === 'string' ? rec.source_pool : 'cash';
  const rawSource = typeof rec.cash_source === 'string' ? rec.cash_source.trim().toLowerCase() : '';
  const cashSource = rawSource === 'today' || rawSource === 'saved' ? rawSource : null;
  stmt(`
    INSERT INTO cash_movements (id, kind, source_pool, amount, note, timestamp, cash_source)
    VALUES (?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      kind = excluded.kind,
      source_pool = excluded.source_pool,
      amount = excluded.amount,
      note = excluded.note,
      timestamp = excluded.timestamp,
      cash_source = excluded.cash_source
  `).run(
    cloudId,
    kind,
    pool === 'online' ? 'online' : 'cash',
    amount,
    typeof rec.note === 'string' ? rec.note : typeof rec.reason === 'string' ? rec.reason : '',
    typeof rec.timestamp === 'string' ? rec.timestamp : '',
    cashSource,
  );
  return true;
}

/** Delete a locally mirrored pool movement (phone deleted it in the cloud). */
export function deleteCloudCashMovement(cloudId: string): boolean {
  if (!cloudId) return false;
  return db.prepare('DELETE FROM cash_movements WHERE id = ?').run(cloudId).changes > 0;
}

/** All rows the Daily Cash view computes from, in one round trip.
 * Sales carry their split-payment rows (attachSaleDetails attaches
 * them); khata and vendor payments carry joined names for the detail
 * list.
 *
 * With `fromDayKey`/`toDayKey` (bare 'YYYY-MM-DD' bounds, end
 * exclusive) only that window is loaded: the monthly-reset rule
 * means a day's opening counts events from its own month only, and
 * the view shows one month plus the previous month's summary, so
 * loading all history on every focus was pure waste (v2.7.5). The
 * non-sales rows are filtered by timestamp prefix in JS — same
 * first-10-characters day rule, same result as a SQL range, and
 * those tables are small. Without a range the full history loads,
 * as before. */
export function getDailyCashRows(fromDayKey?: string, toDayKey?: string) {
  const inRange = (dayKey: string, ts: string) =>
    fromDayKey === undefined || toDayKey === undefined
      ? true
      : (ts ? ts.substring(0, 10) : '') >= fromDayKey && (ts ? ts.substring(0, 10) : '') < toDayKey;
  const allSales =
    fromDayKey !== undefined && toDayKey !== undefined
      ? attachSaleDetails(
          db.prepare(saleHeaderQuery('WHERE s.timestamp >= ? AND s.timestamp < ?')).all(fromDayKey, toDayKey) as (Sale & { cashier_name?: string })[],
        )
      : getAllSales();
  const sales = allSales.map((s) => ({
    id: s.id,
    total: s.total,
    payment_method: s.payment_method,
    timestamp: s.timestamp,
    payments: (s.payments ?? []).map((p) => ({ method: p.method, amount: p.amount })),
  }));
  const khata = (
    db.prepare(`
    SELECT k.customer_id, k.type, k.amount, k.payment_method, k.timestamp, k.sale_id,
           k.notes, k.wasool_for,
           COALESCE(c.name, 'Customer #' || k.customer_id) as customer_name
    FROM customer_khata_entries k
    LEFT JOIN customers c ON k.customer_id = c.id
    ORDER BY k.timestamp ASC
  `).all() as { customer_id?: number | string | null; type: 'LOAN' | 'PAYMENT'; amount: number; payment_method?: string; timestamp: string; sale_id?: number | string | null; notes?: string | null; wasool_for?: string | null; customer_name: string }[]
  ).filter((k) => inRange(fromDayKey ?? '', k.timestamp));
  const vendorPayments = (
    getVendorPayments() as { vendor_name?: string; po_id: number | null; amount: number; payment_method: string; timestamp: string }[]
  ).filter((p) => inRange(fromDayKey ?? '', p.timestamp));
  const expenses = (
    getAllExpenses() as { amount: number; description: string; category: string; timestamp: string }[]
  ).filter((e) => inRange(fromDayKey ?? '', e.timestamp));
  const closings = (
    db.prepare('SELECT date, total, cash_amount, online_amount, timestamp FROM daily_closings').all() as { date: string; total: number; cash_amount: number; online_amount: number; timestamp: string }[]
  ).filter((c) => fromDayKey === undefined || toDayKey === undefined || (c.date >= fromDayKey && c.date < toDayKey));
  const adjustments = (
    db.prepare('SELECT amount, reason, timestamp FROM daily_cash_adjustments').all() as { amount: number; reason: string; timestamp: string }[]
  ).filter((a) => inRange(fromDayKey ?? '', a.timestamp));
  const movements = (
    db.prepare('SELECT id, kind, source_pool, amount, note, timestamp, cash_source FROM cash_movements').all() as { id: string; kind: string; source_pool: string; amount: number; note: string; timestamp: string; cash_source: string | null }[]
  ).filter((m) => inRange(fromDayKey ?? '', m.timestamp)).map((m): CashMovement | null => {
    const kind = tryParseCashMovementKind(m.kind);
    if (kind === null || m.amount <= 0) return null;
    const rawSource = (m.cash_source ?? '').trim().toLowerCase();
    return {
      id: m.id,
      kind,
      sourcePool: m.source_pool === 'online' ? 'online' : 'cash',
      amount: m.amount,
      note: m.note,
      timestamp: m.timestamp,
      cashSource: rawSource === 'today' || rawSource === 'saved' ? rawSource : null,
    };
  }).filter((m): m is CashMovement => m !== null);
  const refunds = (
    db.prepare('SELECT sale_id, amount, payment_method, timestamp, note FROM sale_refunds').all() as { sale_id: number; amount: number; payment_method: string; timestamp: string; note: string }[]
  ).filter((r) => inRange(fromDayKey ?? '', r.timestamp)).map((r) => ({
    saleId: r.sale_id,
    amount: r.amount,
    paymentMethod: r.payment_method,
    timestamp: r.timestamp,
    note: r.note,
  }));
  return { sales, khata, vendorPayments, expenses, closings, adjustments, movements, refunds };
}

export interface DailyClosingRow {
  id: string;
  date: string;
  total: number;
  cash_amount: number;
  online_amount: number;
  notes: string;
  logged_by: string;
  timestamp: string;
}

/** Daily closings mirrored from the phone (view-only on desktop): newest first.
 * Written only by phone sales / manual closing entries and by ingest. */
export function getAllDailyClosings(): DailyClosingRow[] {
  return db.prepare(
    'SELECT id, date, total, cash_amount, online_amount, notes, logged_by, timestamp FROM daily_closings ORDER BY date DESC, timestamp DESC',
  ).all() as DailyClosingRow[];
}

export interface ItemToBringRow {
  id: string;
  name: string;
  quantity: string;
  note: string;
  is_brought: number;
  created_at: number | null;
  brought_at: number | null;
}

/** Items-to-bring mirrored from the phone (view-only on desktop):
 * still-needed first, newest first within each group. */
export function getAllItemsToBring(): ItemToBringRow[] {
  return db.prepare(
    'SELECT id, name, quantity, note, is_brought, created_at, brought_at FROM items_to_bring ORDER BY is_brought ASC, created_at DESC',
  ).all() as ItemToBringRow[];
}

/** Ingest / Upsert an Item-To-Bring record from Firebase Cloud into SQLite. */
export function upsertCloudItemToBring(cloudId: string, rec: Record<string, unknown>): boolean {
  if (!cloudId || !rec || typeof rec !== 'object') return false;
  const name = typeof rec.name === 'string' ? rec.name.trim() : '';
  if (!name) return false;
  stmt(`
    INSERT INTO items_to_bring (id, name, quantity, note, is_brought, created_at, brought_at)
    VALUES (?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      name = excluded.name,
      quantity = excluded.quantity,
      note = excluded.note,
      is_brought = excluded.is_brought,
      created_at = excluded.created_at,
      brought_at = excluded.brought_at
  `).run(
    cloudId,
    name,
    typeof rec.quantity === 'string' ? rec.quantity : '',
    typeof rec.note === 'string' ? rec.note : '',
    rec.is_brought === true || rec.isBrought === true ? 1 : 0,
    toEpochMs(rec.created_at),
    toEpochMs(rec.brought_at),
  );
  return true;
}

/** Delete a locally mirrored Item-To-Bring (phone deleted it in the cloud). */
export function deleteCloudItemToBring(cloudId: string): boolean {
  if (!cloudId) return false;
  return db.prepare('DELETE FROM items_to_bring WHERE id = ?').run(cloudId).changes > 0;
}
