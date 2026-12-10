import { initializeApp, getApps } from 'firebase/app';
import { getAuth, signInAnonymously, signInWithCredential, signOut, GoogleAuthProvider } from 'firebase/auth';
import { getDatabase, ref, set, update, get, remove, onValue, onChildAdded, onChildChanged, onChildRemoved, serverTimestamp, increment, Database } from 'firebase/database';
import { getUsableSession, googleSignOut } from './main/licensing/googleAuth';
import {
  fetchAllowedAdminEntry,
  isOwnerAdminEmail,
  resolveAdminAccess,
  resolveDatabaseUrl,
} from './core/allowedAdmins';
import {
  getUnsyncedSales,
  markSaleAsSynced,
  upsertCloudSale,
  getAllProducts,
  getAllExpenses,
  getAllCustomers,
  getAllVendors,
  getAllPurchaseOrders,
  getAllCustomerKhataEntries,
  upsertCloudKhataEntry,
  deleteCustomerKhataBySyncId,
  deleteCustomer,
  recalculateAllCustomerBalances,
  clearAllKhataRecords,
  getProductByBarcode,
  addProduct,
  updateProduct,
  takeAdminStockSets,
  upsertCustomer,
  setCustomerUpdatedAt,
  upsertExpense,
  addVendor,
  upsertCloudPurchaseOrder,
  upsertCloudDailyClosing,
  deleteCloudDailyClosing,
  upsertCloudDailyCashAdjustment,
  deleteCloudDailyCashAdjustment,
  upsertCloudCashMovement,
  deleteCloudCashMovement,
  upsertCloudItemToBring,
  deleteCloudItemToBring,
  checkpointDb
} from './db';
import { Product, Expense, Customer, Vendor, PurchaseOrder, CustomerKhataEntry } from './types';
import { createBatchQueue } from './core/batchQueue';
import { createReconnectFullPassGate } from './core/reconnectSync';
import { createSyncHealth, SyncHealthSnapshot } from './core/syncHealth';
import {
  decideIngestStock,
  planProductPush,
  type StockProductRow,
} from './core/stockSync';
import { parseCloudUpdatedAt, shouldApplyCloudCustomer, shouldPushCustomerRow, withoutUpdatedAt } from './core/customerSync';

// Firebase configuration injected at build-time by Vite
const firebaseConfig = {
  apiKey: import.meta.env.VITE_FIREBASE_API_KEY,
  authDomain: import.meta.env.VITE_FIREBASE_AUTH_DOMAIN,
  databaseURL: import.meta.env.VITE_FIREBASE_DATABASE_URL,
  projectId: import.meta.env.VITE_FIREBASE_PROJECT_ID,
  storageBucket: import.meta.env.VITE_FIREBASE_STORAGE_BUCKET,
  messagingSenderId: import.meta.env.VITE_FIREBASE_MESSAGING_SENDER_ID,
  appId: import.meta.env.VITE_FIREBASE_APP_ID,
  measurementId: import.meta.env.VITE_FIREBASE_MEASUREMENT_ID
};

let dbInstance: Database | null = null;
let isSyncing = false;

try {
  // Only initialize if configuration credentials are provided and not already initialized
  if (firebaseConfig.apiKey && (firebaseConfig.projectId || firebaseConfig.databaseURL)) {
    if (getApps().length === 0) {
      const app = initializeApp(firebaseConfig);
      dbInstance = getDatabase(app);
      console.log("Firebase sync engine initialized successfully.");
    } else {
      dbInstance = getDatabase();
    }
  } else {
    console.log("Firebase credentials not configured. Running in Offline-Only Mode.");
  }
} catch (err) {
  console.error("Firebase failed to initialize (Offline Mode):", err);
}

// ============================================================================
// Server-side access (v2.7.0): the sync engine identifies itself with the
// OWNER's Google identity whenever one is available, and falls back to a
// silent ANONYMOUS identity only when no Google session exists.
//
// Why: `auth != null` in the rules does NOT stop anyone — anonymous
// sign-in needs only the Firebase web config baked into every build,
// so any script with the config could read and rewrite the whole shop
// database. The tightened rules (see database.rules.json) require the
// uid recorded in tenantOwners/master, which only the owner's Google
// account has. Anonymous sync keeps working until those rules deploy,
// and keeps the shop running offline-first if Google sign-in is ever
// unavailable — but under the tightened rules anonymous operations are
// denied, which surfaces as failed writes in the sync-health pill.
//
// The Google session comes from the main process (silent refresh via
// the stored refresh token; never an interactive prompt from sync).
// Interactive sign-in happens only through the existing license /
// Drive-backup Google sign-in UI, which sets the active session that
// getUsableSession() returns here. Firebase Auth keeps the resulting
// session for the life of the process; every launch re-establishes it
// silently through the same path.
// ============================================================================

let authReadyPromise: Promise<void> | null = null;

// Sync-health reporting: the header dot must reflect AUTHORIZATION, not just
// the socket. `.info/connected` stays true even when the rules reject every
// read/write (e.g. Anonymous provider disabled), which used to show a green
// "Online" while sync was dead. Terminal auth failures report AUTH_BLOCKED.
let syncStatusReporter: ((status: string) => void) | null = null;
let authBlocked = false;

// Sync-health reporting (header: last successful sync + failed-write count).
// See src/core/syncHealth.ts for what counts and what deliberately does not.
const syncHealth = createSyncHealth();
let syncHealthReporter: ((health: SyncHealthSnapshot) => void) | null = null;

function emitSyncHealth(): void {
  if (syncHealthReporter) syncHealthReporter(syncHealth.snapshot());
}

function recordSyncSuccess(section?: string): void {
  syncHealth.recordSuccess(section);
  emitSyncHealth();
}

function recordFailedWrite(section?: string): void {
  syncHealth.recordFailedWrite(section);
  emitSyncHealth();
}

/** Current health snapshot (also pushed to the renderer on every change). */
export function getSyncHealth(): SyncHealthSnapshot {
  return syncHealth.snapshot();
}

function reportSyncBlocked(): void {
  authBlocked = true;
  if (syncStatusReporter) syncStatusReporter('AUTH_BLOCKED');
}

/**
 * Re-check the current non-owner Google identity against the
 * owner-managed allowlist. Returns true when the account was removed
 * from the list and must be signed out. A failed read returns false
 * (fail open for a transient failure; the next launch re-checks).
 */
async function recheckAllowlist(): Promise<boolean> {
  try {
    const session = await getUsableSession();
    if (!session) return false;
    if (isOwnerAdminEmail(session.email)) return false;
    const read = await fetchAllowedAdminEntry({
      databaseUrl: resolveDatabaseUrl(),
      idToken: session.idToken,
      email: session.email,
      timeoutMs: 8000,
    });
    return read === 'not-allowed';
  } catch {
    return false;
  }
}

async function ensureSyncAuth(attempt = 1): Promise<void> {
  if (!dbInstance) return;
  try {
    const auth = getAuth(dbInstance.app);
    let current = auth.currentUser;
    if (current && !current.isAnonymous) {
      // A Google identity is already established. The owner skips the
      // re-check (always allowed, even offline); any other account is
      // re-checked against the owner-managed allowlist on every launch,
      // so removing an account signs it out on next app start instead
      // of letting a stale Firebase session keep syncing.
      if (isOwnerAdminEmail(current.email)) return;
      const removed = await recheckAllowlist();
      if (!removed) return;
      // Removed: sign out of Firebase and drop the Google session,
      // then fall through to the anonymous fallback below (clearing
      // the stale local reference so it is not mistaken for a live
      // anonymous identity).
      try {
        await signOut(auth);
      } catch {
        /* already out */
      }
      googleSignOut();
      current = null;
    }

    // Owner identity first: trade the main-process Google session's
    // id_token for a Firebase session. Silent only — no prompt ever
    // comes from the sync path. A failure here is not fatal: the
    // anonymous fallback below keeps today's rules working.
    try {
      const session = await getUsableSession();
      if (session) {
        const email = session.email;
        // Allowlist re-check at sign-in: a removed account must not
        // establish a Firebase session. A failed read ('unknown')
        // fails open here (transient; the next launch re-checks) —
        // only a positive 'not-allowed' signs the account out.
        const read = await fetchAllowedAdminEntry({
          databaseUrl: resolveDatabaseUrl(),
          idToken: session.idToken,
          email,
          timeoutMs: 8000,
        });
        if (!resolveAdminAccess(email, read) && read === 'not-allowed') {
          console.warn(
            `[Sync] Google account ${email} is no longer allowed; signing out.`,
          );
          googleSignOut();
        } else {
          const cred = GoogleAuthProvider.credential(session.idToken);
          const res = await signInWithCredential(auth, cred);
          authBlocked = false;
          console.log(
            `[Sync] Google identity established (uid ${res.user.uid}, ${res.user.email}).`,
          );
          return;
        }
      }
    } catch (ownerErr) {
      console.warn(
        '[Sync] Owner Google sign-in failed, falling back to anonymous identity:',
        ownerErr,
      );
    }

    if (current) return; // Anonymous identity from an earlier attempt still stands.
    await signInAnonymously(auth);
    authBlocked = false;
    console.log(
      '[Sync] Anonymous device identity established (no Google session; ' +
        'sync works under the current rules, but the UID-locked rules ' +
        'require a Google sign-in — see the Drive backup sign-in).',
    );
  } catch (err) {
    const code = (err as { code?: string })?.code ?? '';
    if (code === 'auth/operation-not-allowed') {
      console.error(
        '[Sync] Firebase \'Anonymous\' sign-in provider is disabled. ' +
        'Enable it in Firebase Console → Authentication → Sign-in method, ' +
        'otherwise cloud sync will be rejected by the database rules.'
      );
      reportSyncBlocked();
      return; // Do not spam retries for a configuration problem.
    }
    if (attempt <= 4) {
      const delayMs = attempt * 15000;
      console.warn(`[Sync] Sign-in failed (attempt ${attempt}/4), retrying in ${delayMs / 1000}s:`, err);
      await new Promise((r) => setTimeout(r, delayMs));
      return ensureSyncAuth(attempt + 1);
    }
    console.error('[Sync] Sign-in failed after retries — sync will stay blocked by rules until the next launch.', err);
    reportSyncBlocked();
  }
}

/**
 * Re-run identity establishment, e.g. right after the user signs in
 * with Google through the license / Drive-backup UI mid-session.
 * In-flight writes already awaited the previous identity promise;
 * new writes await the fresh one.
 */
export function refreshSyncIdentity(): void {
  authReadyPromise = null;
  void authReady();
}

/** Resolves once (and only once) the device identity is established. */
function authReady(): Promise<void> {
  if (!authReadyPromise) {
    authReadyPromise = ensureSyncAuth().catch((err) => {
      console.warn('[Sync] authReady unexpected error:', err);
    });
  }
  return authReadyPromise;
}

void authReady(); // Kick off at module load; listeners self-heal once auth lands.

// ============================================================================
// Multi-tenant cloud routing
//
// tenantPrefix is '' for the seller/master device so its existing data stays at
// the legacy root paths (never moved or duplicated). Sold copies are routed to
// `tenants/<id>/...`. main.ts calls setTenant() with the value resolved during
// the device license check, BEFORE the sync worker starts.
// See docs/LICENSING_AND_CLOUD_PLAN.md §3.
// ============================================================================

let tenantPrefix = '';
let activeTenantId: string | null = null;

/** Prefix a root-relative cloud path with the active tenant, when one is set. */
function cp(path: string): string {
  return tenantPrefix ? `${tenantPrefix}/${path}` : path;
}

export function getActiveTenant(): string | null {
  return activeTenantId;
}

// ============================================================================
// Change Detection Utilities (stable stringify + FNV-1a hash)
// ============================================================================

function stableStringify(value: unknown): string {
  if (value === null || value === undefined) return 'null';
  if (typeof value === 'number') return isFinite(value) ? String(value) : 'null';
  if (typeof value === 'boolean' || typeof value === 'string') return JSON.stringify(value);
  if (Array.isArray(value)) {
    let out = '[';
    for (let i = 0; i < value.length; i++) {
      if (i > 0) out += ',';
      out += stableStringify(value[i]);
    }
    return out + ']';
  }
  if (typeof value === 'object') {
    const keys = Object.keys(value as Record<string, unknown>).filter(k => (value as Record<string, unknown>)[k] !== undefined).sort();
    let out = '{';
    let first = true;
    for (const k of keys) {
      const v = (value as Record<string, unknown>)[k];
      if (v === undefined) continue;
      if (!first) out += ',';
      first = false;
      out += `${JSON.stringify(k)}:${stableStringify(v)}`;
    }
    return out + '}';
  }
  return 'null';
}

function fnv1a(str: string): number {
  let hash = 0x811c9dc5;
  for (let i = 0; i < str.length; i++) {
    hash ^= str.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193);
  }
  return hash >>> 0;
}

function hashValue(value: unknown): number {
  return fnv1a(stableStringify(value));
}

function combineHashes(map: Map<string, number>): number {
  const keys = Array.from(map.keys()).sort();
  let combined = 0x811c9dc5;
  for (const k of keys) {
    combined ^= fnv1a(`${k}:${map.get(k)}`);
    combined = Math.imul(combined, 0x01000193);
  }
  return combined >>> 0;
}

// ============================================================================
// Delta Sync Engine — only pushes keys whose content actually changed.
// lastPushedItemHashes doubles as the known cloud key set per collection.
// ============================================================================

const lastPushedItemHashes = new Map<string, Map<string, number>>();
const lastPushedNodeHash = new Map<string, number>();
const CHUNK_SIZE = 250;

// Last synced cloud stock per product key (Phase 3 stock deltas —
// see src/core/stockSync.ts). Set by ingest adoption and by
// successful delta pushes; cleared on tenant switch with the other
// delta caches, since every cloud path changes with the tenant.
const stockBaselines = new Map<string, number>();

type RowSerializer<T> = (row: T) => Record<string, unknown> | null;

/**
 * Diff-based push: uploads ONLY added/updated keys, deletes cloud keys missing
 * locally (when deleteMissing). Skips the network entirely when nothing changed.
 */
async function pushDelta<T>(
  collection: string,
  cloudPath: string,
  rows: T[],
  getKey: (row: T) => string,
  serialize: RowSerializer<T>,
  opts: { deleteMissing?: boolean } = {}
): Promise<number> {
  if (!dbInstance) return 0;
  await authReady(); // Rules require a device identity before any read/write.

  const localHashes = new Map<string, number>();
  const payloads = new Map<string, Record<string, unknown>>();
  for (const row of rows) {
    const key = getKey(row);
    if (!key) continue;
    const payload = serialize(row);
    if (!payload) continue;
    payloads.set(key, payload);
    localHashes.set(key, hashValue(payload));
  }

  const nodeHash = combineHashes(localHashes);
  if (lastPushedNodeHash.get(collection) === nodeHash && lastPushedItemHashes.has(collection)) {
    return 0; // Nothing changed since our last successful push — zero network cost.
  }

  let cloudHashes = lastPushedItemHashes.get(collection);
  if (!cloudHashes) {
    // First pass after startup: learn current cloud keys (single read, then deltas only).
    try {
      const snap = await get(ref(dbInstance, cloudPath));
      cloudHashes = new Map<string, number>();
      if (snap.exists() && snap.val() && typeof snap.val() === 'object') {
        for (const [k, v] of Object.entries(snap.val() as Record<string, unknown>)) {
          if (v !== null && typeof v === 'object') {
            cloudHashes.set(k, hashValue(v));
          }
        }
      }
    } catch (err) {
      // Read failure, NOT a write failure: report -1 so callers record
      // neither success nor a failed write for this skipped cycle.
      console.warn(`[${collection}] Could not read cloud snapshot for delta baseline:`, err);
      return -1;
    }
  }

  const updates: Record<string, unknown> = {};
  for (const [key, payload] of payloads) {
    if (cloudHashes.get(key) !== localHashes.get(key)) {
      updates[`${cloudPath}/${key}`] = payload;
    }
  }
  if (opts.deleteMissing) {
    for (const key of cloudHashes.keys()) {
      if (!payloads.has(key)) {
        updates[`${cloudPath}/${key}`] = null;
      }
    }
  }

  if (Object.keys(updates).length === 0) {
    lastPushedItemHashes.set(collection, localHashes);
    lastPushedNodeHash.set(collection, nodeHash);
    return 0;
  }

  const keys = Object.keys(updates);
  for (let i = 0; i < keys.length; i += CHUNK_SIZE) {
    const chunk: Record<string, unknown> = {};
    for (const k of keys.slice(i, i + CHUNK_SIZE)) {
      chunk[k] = updates[k];
    }
    await update(ref(dbInstance), chunk);
  }

  lastPushedItemHashes.set(collection, localHashes);
  lastPushedNodeHash.set(collection, nodeHash);
  console.log(`[${collection}] Delta sync pushed ${keys.length} change(s).`);
  return keys.length;
}

// ============================================================================
// Cloud Push Operations (all delta-based)
// ============================================================================

/**
 * Parse a sale timestamp to epoch milliseconds — the canonical `ts` written
 * on new cloud sales (v2.6.2) for future server-side date queries.
 *
 * The two writers disagree about what a timestamp string MEANS, so the rules
 * are explicit, not engine-local:
 * - Space-separated "YYYY-MM-DD HH:MM:SS": SQLite CURRENT_TIMESTAMP and
 *   toISOString-derived strings — UTC wall clock. (Note the corner: the
 *   manual daily-closing flow stamps `${date} 23:59:59` from a LOCAL date,
 *   so its `ts` lands ~5h off; it is one closing record per day, and only
 *   the future ts-based views are affected, not today's views.)
 * - ISO WITHOUT offset (mobile `DateTime.now().toIso8601String()`): shop
 *   local wall clock, Asia/Karachi (UTC+5, no DST) — parsed explicitly as
 *   PKT, never as the engine's local zone (the backfill script may run on
 *   a machine in another zone).
 * - ISO WITH offset/Z: exact via Date.parse.
 * - Epoch numbers/strings: seconds (< 1e12) vs millis, passed through.
 * Returns null when unparseable — callers OMIT `ts` rather than guessing.
 * Mirrored in scripts/sale-timestamp.mjs (used by the backfill script);
 * keep the two in sync.
 */
export function parseSaleTimestampToEpochMs(value: unknown): number | null {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value > 1e12 ? value : value * 1000;
  }
  if (typeof value !== 'string') return null;
  const trimmed = value.trim();
  if (trimmed === '') return null;
  if (/^\d+$/.test(trimmed)) {
    const n = Number(trimmed);
    return n > 1e12 ? n : n * 1000;
  }
  const space =
    /^(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3}))?)?$/.exec(trimmed);
  if (space) {
    const [, y, mo, d, h, mi, sec, ms] = space;
    return Date.UTC(
      Number(y), Number(mo) - 1, Number(d), Number(h), Number(mi),
      Number(sec || 0), Number((ms || '0').padEnd(3, '0')),
    );
  }
  const isoNoOffset =
    /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3}))?)?$/.exec(trimmed);
  if (isoNoOffset) {
    const [, y, mo, d, h, mi, sec, ms] = isoNoOffset;
    return (
      Date.UTC(
        Number(y), Number(mo) - 1, Number(d), Number(h), Number(mi),
        Number(sec || 0), Number((ms || '0').padEnd(3, '0')),
      ) -
      5 * 3600 * 1000
    );
  }
  const parsed = Date.parse(trimmed);
  return Number.isNaN(parsed) ? null : parsed;
}

export async function syncSalesToCloud(silent = false) {
  if (!dbInstance) {
    if (!silent) console.log("Sync skipped: Firebase DB offline (No .env credentials).");
    return { success: false, syncedCount: 0, status: "OFFLINE" };
  }

  await authReady(); // Rules require a device identity before any read/write.

  try {
    const unsynced = getUnsyncedSales();
    if (unsynced.length === 0) {
      recordSyncSuccess('sales');
      return { success: true, syncedCount: 0, status: "ONLINE" };
    }

    if (!silent) console.log(`Syncing ${unsynced.length} transaction(s) to Firebase...`);
    let count = 0;

    // Batch sales into chunked multi-path updates (one round-trip per chunk)
    for (let i = 0; i < unsynced.length; i += CHUNK_SIZE) {
      const chunk = unsynced.slice(i, i + CHUNK_SIZE);
      const updates: Record<string, unknown> = {};
      for (const sale of chunk) {
        const saleTs = parseSaleTimestampToEpochMs(sale.timestamp);
        updates[cp(`sales/${sale.id}`)] = {
          id: sale.id,
          subtotal: sale.subtotal,
          tax: sale.tax,
          discount: sale.discount,
          total: sale.total,
          payment_method: sale.payment_method,
          amount_tendered: sale.amount_tendered,
          change_given: sale.change_given,
          timestamp: sale.timestamp,
          ...(saleTs !== null ? { ts: saleTs } : {}),
          items: sale.items,
          payments: sale.payments,
          store_branch: "Main Mall Branch #1",
          user_id: sale.user_id,
          user_name: sale.user_name || "Unknown Staff"
        };
      }
      await update(ref(dbInstance), updates);
      for (const sale of chunk) {
        markSaleAsSynced(sale.id);
        count++;
      }
    }

    if (!silent) console.log(`Successfully synced ${count} transactions.`);
    recordSyncSuccess('sales');
    return { success: true, syncedCount: count, status: "ONLINE" };
  } catch (err) {
    console.error("Sync transaction failed:", err);
    recordFailedWrite('sales');
    return { success: false, syncedCount: 0, status: "OFFLINE" };
  }
}

export async function deleteSaleFromCloud(saleId: number) {
  if (!dbInstance) return;
  await authReady(); // Rules require a device identity before any write.
  try {
    await set(ref(dbInstance, cp(`sales/${saleId}`)), null);
  } catch (err) {
    console.warn(`Failed to delete sale #${saleId} from cloud:`, err);
    recordFailedWrite('sales');
  }
}

export async function deleteProductFromCloud(productId: number | string) {
  if (!dbInstance) return;
  await authReady();
  try {
    await set(ref(dbInstance, cp(`products/${productId}`)), null);
  } catch (err) {
    console.warn(`Failed to delete product #${productId} from cloud:`, err);
    recordFailedWrite('products');
  }
}

export async function syncProductsToCloud(silent = false) {
  if (!dbInstance) {
    if (!silent) console.log("Sync skipped: Firebase DB offline (No .env credentials).");
    return { success: false, status: "OFFLINE" };
  }
  // Delta-reconciled stock push (Phase 3, see src/core/stockSync.ts):
  // the old pushDelta path compared local rows against cloud hashes
  // learned once at startup and overwrote the cloud stock absolutely,
  // silently discarding phone sales made since (losing interleaving
  // documented in stockSync.ts). Local movements now go up as
  // server-side increments against the last synced baseline, admin
  // recounts absolutely, and products with no baseline omit stock.
  // This needs a FRESH cloud snapshot every pass — the products node
  // is small, and a stale baseline is the bug.
  const baselinesToSet = new Map<string, number>();
  try {
    await authReady(); // Rules require a device identity before any read/write.
    const products = getAllProducts() as Product[];
    const adminSets = takeAdminStockSets();
    let cloudRows: Record<string, unknown> = {};
    try {
      const snap = await get(ref(dbInstance, cp('products')));
      if (snap.exists() && snap.val() && typeof snap.val() === 'object') {
        cloudRows = snap.val() as Record<string, unknown>;
      }
    } catch (err) {
      // Read failure, NOT a write failure: nothing was pushed, so the
      // baselines stay untouched and the next pass retries from the
      // same state (mirrors pushDelta's -1 contract).
      console.warn('[products] Could not read cloud snapshot for stock reconciliation:', err);
      return { success: false, status: "OFFLINE" };
    }
    const updates: Record<string, unknown> = {};
    for (const p of products) {
      const key = String(p.id);
      const rec = cloudRows[key];
      const cloud: StockProductRow | null =
        rec !== null && typeof rec === 'object'
          ? {
              id: p.id,
              name: typeof (rec as Record<string, unknown>).name === 'string' ? String((rec as Record<string, unknown>).name) : '',
              barcode: typeof (rec as Record<string, unknown>).barcode === 'string' ? String((rec as Record<string, unknown>).barcode) : '',
              price: Number((rec as Record<string, unknown>).price) || 0,
              stock: Number((rec as Record<string, unknown>).stock) || 0,
              category: typeof (rec as Record<string, unknown>).category === 'string' ? String((rec as Record<string, unknown>).category) : 'General',
              cost_price: Number((rec as Record<string, unknown>).cost_price) || 0,
            }
          : null;
      const local: StockProductRow = {
        id: p.id,
        name: p.name,
        barcode: p.barcode,
        price: p.price,
        stock: p.stock,
        category: p.category,
        cost_price: p.cost_price || 0,
      };
      const plan = planProductPush(
        local,
        cloud,
        stockBaselines.get(key) ?? null,
        adminSets.has(p.id),
      );
      const base = cp(`products/${plan.key}`);
      if (plan.stockOp.kind === 'increment') {
        updates[`${base}/stock`] = increment(plan.stockOp.delta);
      } else if (plan.stockOp.kind === 'absolute') {
        updates[`${base}/stock`] = plan.stockOp.stock;
      }
      if (plan.fields !== null) {
        for (const [field, value] of Object.entries(plan.fields)) {
          updates[`${base}/${field}`] = value;
        }
      }
      if (plan.newBaseline !== null) baselinesToSet.set(plan.key, plan.newBaseline);
    }
    const keys = Object.keys(updates);
    for (let i = 0; i < keys.length; i += CHUNK_SIZE) {
      const chunk: Record<string, unknown> = {};
      for (const k of keys.slice(i, i + CHUNK_SIZE)) {
        chunk[k] = updates[k];
      }
      await update(ref(dbInstance), chunk);
    }
    // Only advance baselines once every chunk landed: a partially
    // applied push must re-reconcile (or omit) next time, never
    // re-apply the same increment.
    for (const [key, baseline] of baselinesToSet) {
      stockBaselines.set(key, baseline);
    }
    recordSyncSuccess('products');
    return { success: true, status: "ONLINE" };
  } catch (err) {
    console.error("Sync products failed:", err);
    // A chunk may have landed while a later one failed: drop the
    // baselines for this pass so the next push omits stock until
    // ingest re-baselines, instead of re-applying an increment.
    for (const key of baselinesToSet.keys()) stockBaselines.delete(key);
    recordFailedWrite('products');
    return { success: false, status: "OFFLINE" };
  }
}

export async function syncExpensesToCloud(silent = false) {
  if (!dbInstance) {
    if (!silent) console.log("Sync skipped: Firebase DB offline (No .env credentials).");
    return { success: false, status: "OFFLINE" };
  }
  try {
    const expenses = getAllExpenses() as Expense[];
    const pushed = await pushDelta(
      'expenses',
      cp('expenses'),
      expenses,
      (e) => String(e.id),
      (e) => ({
        id: e.id,
        amount: e.amount,
        description: e.description,
        category: e.category,
        logged_by: e.logged_by,
        timestamp: e.timestamp,
        // v2.7.96: the payment method travels to the cloud so the
        // phone's day model buckets the expense to the same source.
        payment_method: e.payment_method ?? 'Cash',
      }),
      { deleteMissing: true }
    );
    if (pushed >= 0) recordSyncSuccess('expenses');
    return { success: true, status: "ONLINE" };
  } catch (err) {
    console.error("Sync expenses failed:", err);
    recordFailedWrite('expenses');
    return { success: false, status: "OFFLINE" };
  }
}

export async function syncCustomersToCloud(silent = false) {
  if (!dbInstance) {
    if (!silent) console.log("Sync skipped: Firebase DB offline (No .env credentials).");
    return { success: false, status: "OFFLINE" };
  }
  try {
    // Cloud first, always: pull the newest cloud state (and honor delete
    // tombstones) BEFORE pushing anything, so a stale local row can never
    // overwrite a newer edit from the phone. This runs on every cycle,
    // including IPC-triggered pushes that used to push without ingesting.
    await ingestNode('customers', cp('customers'), ingestCustomers);
    await processDeletedCustomerTombstones();
    recalculateAllCustomerBalances();

    // Fresh cloud read for the push comparison — never the cached
    // pushDelta baseline: a baseline learned at startup goes stale the
    // moment the phone edits a customer, and pushing against it is what
    // reverted phone renames to old desktop names.
    let cloudSnap;
    try {
      cloudSnap = await get(ref(dbInstance, cp('customers')));
    } catch (readErr) {
      console.warn("Sync customers: could not read cloud state, skipping cycle:", readErr);
      return { success: false, status: "OFFLINE" };
    }
    const cloudRows = new Map<string, { hash: number; updatedAt: number }>();
    if (cloudSnap.exists() && cloudSnap.val() && typeof cloudSnap.val() === 'object') {
      for (const [k, v] of Object.entries(cloudSnap.val() as Record<string, unknown>)) {
        if (v !== null && typeof v === 'object') {
          cloudRows.set(k, {
            hash: hashValue(withoutUpdatedAt(v as Record<string, unknown>)),
            updatedAt: parseCloudUpdatedAt((v as Record<string, unknown>).updated_at),
          });
        }
      }
    }

    const customers = getAllCustomers() as Customer[];
    const updates: Record<string, unknown> = {};
    for (const c of customers) {
      const key = String(c.id);
      if (deletedCustomerKeys.has(key)) continue;
      const localUpdatedAt = Number(c.updated_at) || 0;
      const cloud = cloudRows.get(key);
      // Cloud newer: the phone edited this row after the desktop's copy
      // was taken. Never overwrite it; ingest above already refreshed
      // the local row, so the next cycle converges.
      if (cloud && !shouldPushCustomerRow(localUpdatedAt, cloud.updatedAt)) continue;
      const payload = {
        id: c.id,
        name: c.name,
        phone: c.phone || '',
        email: c.email || '',
        points: c.points || 0,
        balance: c.balance || 0,
        // Server time, not the device clock: a wrong laptop clock must
        // never stamp a newer-looking edit over a genuinely newer one.
        // The content hash below ignores this stamp (it is a sentinel
        // while in flight and a resolved number on the cloud side).
        updated_at: serverTimestamp(),
      };
      if (!cloud || cloud.hash !== hashValue(withoutUpdatedAt(payload))) {
        updates[`${cp('customers')}/${key}`] = payload;
      }
    }

    if (Object.keys(updates).length > 0) {
      const keys = Object.keys(updates);
      for (let i = 0; i < keys.length; i += CHUNK_SIZE) {
        const chunk: Record<string, unknown> = {};
        for (const k of keys.slice(i, i + CHUNK_SIZE)) chunk[k] = updates[k];
        await update(ref(dbInstance), chunk);
      }
      console.log(`[customers] Cloud-first sync pushed ${keys.length} change(s).`);
      // Adopt the server stamps just written: the local rows still carry
      // device-clock stamps, and a fast clock would otherwise keep
      // re-asserting this content over genuinely newer cloud edits.
      // Best-effort — a failed read leaves the old stamps, and the
      // next cycle retries; nothing is lost either way.
      try {
        const fresh = await get(ref(dbInstance, cp('customers')));
        if (fresh.exists() && fresh.val() && typeof fresh.val() === 'object') {
          const rows = fresh.val() as Record<string, Record<string, unknown>>;
          for (const path of keys) {
            const key = path.split('/').pop() ?? '';
            const stamp = parseCloudUpdatedAt(rows[key]?.updated_at);
            const localId = Number(key);
            if (stamp > 0 && Number.isFinite(localId) && localId > 0) {
              setCustomerUpdatedAt(localId, stamp);
            }
          }
        }
      } catch (adoptErr) {
        console.warn('[customers] Could not adopt server stamps after push:', adoptErr);
      }
    }
    recordSyncSuccess('customers');
    return { success: true, status: "ONLINE" };
  } catch (err) {
    console.error("Sync customers failed:", err);
    recordFailedWrite('customers');
    return { success: false, status: "OFFLINE" };
  }
}

const inFlightSyncs = new Set<string>();

export async function syncCustomerKhataToCloud(silent = false) {
  if (!dbInstance) {
    if (!silent) console.log("Sync skipped: Firebase DB offline (No .env credentials).");
    return { success: false, status: "OFFLINE" };
  }
  // Claim the in-flight mutex BEFORE awaiting auth so overlapping callers
  // cannot both slip past the guard while the first sign-in is in progress.
  if (inFlightSyncs.has('khata')) {
    return { success: true, status: "ONLINE" };
  }
  inFlightSyncs.add('khata');
  await authReady(); // Rules require a device identity before any read/write.
  try {
    const entries = getAllCustomerKhataEntries() as (CustomerKhataEntry & { sync_id?: string })[];

    if (entries.length === 0) {
      recordSyncSuccess('khata');
      return { success: true, status: "ONLINE" };
    }

    // Fetch deleted khata keys (tombstones) to avoid re-uploading deleted items.
    // Cached for 60s to avoid a read on every sync cycle.
    const deletedKeys: Set<string> = new Set();
    try {
      const delSnap = await get(ref(dbInstance, cp('deleted_khata_entries')));
      if (delSnap.exists() && delSnap.val()) {
        const val = delSnap.val();
        if (typeof val === 'object' && val !== null) {
          for (const [cId, keysObj] of Object.entries(val)) {
            if (keysObj && typeof keysObj === 'object') {
              for (const k of Object.keys(keysObj)) {
                deletedKeys.add(k);
              }
            } else if (keysObj === true) {
              deletedKeys.add(cId);
            }
          }
        }
      }
    } catch (dErr) {
      console.warn("Could not check deleted_khata_entries:", dErr);
    }

    // Delta push keyed by cloud path (customer_khata/<cid>/<syncKey>)
    const localHashes = new Map<string, number>();
    const payloads = new Map<string, Record<string, unknown>>();
    for (const e of entries) {
      if (!e || !e.customer_id) continue;
      const custKey = e.customer_id.toString();
      const syncKey = e.sync_id || (e.id ? `khata_${e.id}` : `khata_${e.type}_${e.amount}_${e.timestamp}`);

      // Never re-upload an entry that was marked deleted in cloud or local
      if (deletedKeys.has(syncKey) || (e.sync_id && deletedKeys.has(e.sync_id))) continue;

      const cloudKey = cp(`customer_khata/${custKey}/${syncKey}`);
      payloads.set(cloudKey, {
        id: syncKey,
        sync_id: syncKey,
        customer_id: e.customer_id,
        sale_id: e.sale_id || null,
        type: e.type,
        amount: e.amount,
        notes: e.notes || '',
        payment_method: e.payment_method || (e.type === 'LOAN' ? 'Credit / Loan' : 'Cash'),
        // v2.7.97: which credit this Wasool repays ('today' /
        // 'older'). Null on legacy rows; the phone reads null as
        // older unless its read-time match proves same-day.
        wasool_for: (e as { wasool_for?: string | null }).wasool_for ?? null,
        timestamp: e.timestamp
      });
      localHashes.set(cloudKey, hashValue(payloads.get(cloudKey)));
    }

    const nodeHash = combineHashes(localHashes);
    if (lastPushedNodeHash.get('khata') === nodeHash && lastPushedItemHashes.has('khata')) {
      recordSyncSuccess('khata');
      return { success: true, status: "ONLINE" };
    }

    // Compare against cloud state (fetch once per cycle when local hashes changed).
    // A failed READ here is not a failed write: bail without touching the
    // failed-write count (the finally below still releases the mutex).
    let khataSnap;
    try {
      khataSnap = await get(ref(dbInstance, cp('customer_khata')));
    } catch (readErr) {
      console.warn("Sync customer khata: could not read cloud state, skipping cycle:", readErr);
      return { success: false, status: "OFFLINE" };
    }
    const cloudHashes = new Map<string, number>();
    if (khataSnap.exists() && khataSnap.val() && typeof khataSnap.val() === 'object') {
      const kData = khataSnap.val() as Record<string, Record<string, unknown>>;
      for (const [custId, entriesMap] of Object.entries(kData)) {
        if (!entriesMap || typeof entriesMap !== 'object') continue;
        for (const [k, v] of Object.entries(entriesMap)) {
          if (v !== null && typeof v === 'object') {
            cloudHashes.set(cp(`customer_khata/${custId}/${k}`), hashValue(v));
          }
        }
      }
    }

    const updates: Record<string, unknown> = {};
    for (const [key, payload] of payloads) {
      if (cloudHashes.get(key) !== localHashes.get(key)) {
        updates[key] = payload;
      }
    }

    if (Object.keys(updates).length > 0) {
      const keys = Object.keys(updates);
      for (let i = 0; i < keys.length; i += CHUNK_SIZE) {
        const chunk: Record<string, unknown> = {};
        for (const k of keys.slice(i, i + CHUNK_SIZE)) chunk[k] = updates[k];
        await update(ref(dbInstance), chunk);
      }
      console.log(`[khata] Delta sync pushed ${keys.length} change(s).`);
    }

    lastPushedItemHashes.set('khata', localHashes);
    lastPushedNodeHash.set('khata', nodeHash);
    recordSyncSuccess('khata');
    return { success: true, status: "ONLINE" };
  } catch (err) {
    console.error("Sync customer khata failed:", err);
    recordFailedWrite('khata');
    return { success: false, status: "OFFLINE" };
  } finally {
    inFlightSyncs.delete('khata');
  }
}

export async function deleteCustomerKhataEntryFromCloud(customerId: number, syncId?: string) {
  if (!dbInstance) return;
  await authReady(); // Rules require a device identity before any write.
  try {
    if (syncId) {
      // Remove from customer_khata and register tombstone in deleted_khata_entries
      await set(ref(dbInstance, cp(`customer_khata/${customerId}/${syncId}`)), null);
      await set(ref(dbInstance, cp(`deleted_khata_entries/${customerId}/${syncId}`)), true);
    }
  } catch (err) {
    console.warn("Delete khata entry from cloud warning:", err);
    recordFailedWrite('khata');
  }
}

// --- Customer tombstones (v2.6.11) ---------------------------------------
// Deletes used to propagate in one direction only: the phone removed the
// cloud row, the desktop never learned, and its next push re-uploaded its
// stale local copy — deleted customers (Jane Smith, …) kept coming back,
// and a stale desktop row could overwrite a newer phone edit. The fix
// mirrors the khata tombstone pattern: whoever deletes a customer writes
// `deleted_customers/<key>`, and every device honors it before pushing.
// Tombstone writes are best-effort until the rules deploy lands (the node
// needs its line in database.rules.json); the cloud-key removals below
// work under the existing `customers` rules regardless.

/** Customer keys currently tombstoned in the cloud, refreshed by processDeletedCustomerTombstones(). */
const deletedCustomerKeys = new Set<string>();

/** Delete every locally-stored customer the cloud has tombstoned. */
async function processDeletedCustomerTombstones() {
  if (!dbInstance) return;
  await authReady(); // Rules require a device identity before any read.
  try {
    const snap = await get(ref(dbInstance, cp('deleted_customers')));
    if (snap.exists() && snap.val()) {
      const val = snap.val();
      if (typeof val === 'object' && val !== null) {
        for (const [key, v] of Object.entries(val as Record<string, unknown>)) {
          // Flat shape: deleted_customers/<customerKey> = { deleted_at }.
          // Liberal shape: deleted_customers/<group>/<customerKey> = true.
          const subKeys =
            v !== null && typeof v === 'object' && !('deleted_at' in (v as Record<string, unknown>))
              ? Object.keys(v as Record<string, unknown>)
              : [key];
          for (const k of subKeys) {
            deletedCustomerKeys.add(k);
            const numericKey = Number(k);
            if (!Number.isNaN(numericKey) && numericKey > 0) {
              try {
                deleteCustomer(numericKey);
              } catch (err) {
                console.warn(`Failed to delete tombstoned customer #${k}:`, err);
              }
            }
          }
        }
      }
    }
  } catch (err) {
    console.warn("Failed to process cloud deleted customers:", err);
  }
}

/**
 * Delete a customer everywhere: tombstone + cloud customer/khata rows.
 * The local row is deleted by the caller (deleteCustomer); this only
 * touches the cloud so the phone and other devices drop the record too.
 * Previously the desktop delete was local-only, so the phone kept
 * showing customers deleted on the desktop forever.
 */
export async function deleteCustomerFromCloud(customerId: number | string) {
  if (!dbInstance) return;
  await authReady(); // Rules require a device identity before any write.
  const key = String(customerId);
  try {
    await set(ref(dbInstance, cp(`deleted_customers/${key}`)), { deleted_at: Date.now() });
  } catch (err) {
    console.warn("Delete customer tombstone warning:", err);
  }
  try {
    await remove(ref(dbInstance, cp(`customers/${key}`)));
  } catch (err) {
    console.warn("Delete customer from cloud warning:", err);
    recordFailedWrite('customers');
  }
  try {
    await remove(ref(dbInstance, cp(`customer_khata/${key}`)));
  } catch (err) {
    console.warn("Delete customer khata from cloud warning:", err);
    recordFailedWrite('khata');
  }
}

export async function clearAllKhataFromCloudAndLocal() {
  clearAllKhataRecords();
  await authReady(); // Rules require a device identity before any write.
  if (dbInstance) {
    try {
      await set(ref(dbInstance, cp('customer_khata')), null);
      const custSnap = await get(ref(dbInstance, cp('customers')));
      if (custSnap.exists()) {
        const val = custSnap.val();
        if (typeof val === 'object' && val !== null) {
          for (const key of Object.keys(val)) {
            await set(ref(dbInstance, cp(`customers/${key}/balance`)), 0);
          }
        }
      }
      return { success: true, message: 'All Khata records and balances cleared from cloud and local.' };
    } catch (err) {
      console.error('Failed to clear cloud khata:', err);
      return { success: false, error: String(err) };
    }
  }
  return { success: true, message: 'Cleared locally (offline).' };
}

export async function syncVendorsToCloud(silent = false) {
  if (!dbInstance) {
    if (!silent) console.log("Sync skipped: Firebase DB offline (No .env credentials).");
    return { success: false, status: "OFFLINE" };
  }
  try {
    const vendors = getAllVendors() as Vendor[];
    const pushedVendors = await pushDelta(
      'vendors',
      cp('vendors'),
      vendors,
      (v) => String(v.id),
      (v) => ({
        id: v.id,
        name: v.name,
        contact: v.contact || '',
        category: v.category || ''
      }),
      { deleteMissing: false }
    );

    const pos = getAllPurchaseOrders() as PurchaseOrder[];
    const pushedPos = await pushDelta(
      'purchase_orders',
      cp('purchase_orders'),
      pos,
      (po) => String(po.id),
      (po) => ({
        id: po.id,
        vendor_id: po.vendor_id,
        vendor_name: po.vendor_name,
        contact_person: po.vendor_name || '',
        phone: '',
        status: po.status,
        total_cost: po.total_cost,
        total_amount: po.total_cost,
        paid_amount: po.paid_amount || 0,
        payment_status: po.payment_status || 'Unpaid',
        notes: po.notes || '',
        bill_url: po.bill_url || '',
        timestamp: po.timestamp,
        items: po.items || [],
        payments: po.payments || [],
        order_entries: po.order_entries || []
      }),
      { deleteMissing: false }
    );

    if (pushedVendors >= 0 && pushedPos >= 0) recordSyncSuccess('vendors');
    return { success: true, status: "ONLINE" };
  } catch (err) {
    console.error("Sync vendors failed:", err);
    recordFailedWrite('vendors');
    return { success: false, status: "OFFLINE" };
  }
}

// ============================================================================
// Cloud → Local Ingestion (per-node, hash-deduplicated, event-driven)
// ============================================================================

const lastIngestHash = new Map<string, number>();

/**
 * Route every cloud read/write through the active tenant.
 *
 * Passing null/undefined restores the legacy root (the seller's own data). All
 * delta caches are cleared because every cloud path changes with the tenant.
 */
export function setTenant(tenantId: string | null | undefined): void {
  const nextId = tenantId && tenantId.trim().length > 0 ? tenantId.trim() : null;
  if (nextId === activeTenantId) return;
  activeTenantId = nextId;
  tenantPrefix = nextId ? `tenants/${nextId}` : '';
  lastPushedItemHashes.clear();
  lastPushedNodeHash.clear();
  lastIngestHash.clear();
  stockBaselines.clear();
  // Admin stock sets belong to the previous tenant's products.
  takeAdminStockSets();
  console.log(`[Sync] Tenant routing: ${nextId ? `tenants/${nextId}` : 'legacy root (master)'}`);
}

/** Ingest a single cloud node only if its content actually changed since last time. */
async function ingestNode(name: string, path: string, handler: (val: unknown) => void | Promise<void>) {
  if (!dbInstance) return;
  await authReady(); // Rules require a device identity before any read.
  try {
    const snap = await get(ref(dbInstance, path));
    const raw = snap.exists() ? snap.val() : null;
    const h = raw !== null && typeof raw === 'object' ? hashValue(raw) : fnv1a(String(raw));
    if (lastIngestHash.get(name) === h) return; // No change (includes our own echo writes)
    lastIngestHash.set(name, h);
    await handler(raw);
  } catch (err) {
    console.warn(`Ingest [${name}] error:`, err);
  }
}

function ingestProducts(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const products = Object.values(raw as Record<string, unknown>);
  for (const p of products) {
    if (!p || typeof p !== 'object') continue;
    const rec = p as Record<string, unknown>;
    const barcode = typeof rec.barcode === 'string' ? rec.barcode : '';
    const name = typeof rec.name === 'string' ? rec.name : '';
    if (!barcode || !name) continue;

    const existing = getProductByBarcode(barcode) as Product | undefined;
    const cloudData = {
      name,
      barcode,
      price: Number(rec.price) || 0,
      stock: Number(rec.stock) || 0,
      category: typeof rec.category === 'string' ? rec.category : 'General',
      cost_price: Number(rec.cost_price) || 0,
    };
    if (existing) {
      // Stock reconciliation (Phase 3): never let a cloud stock
      // overwrite a local stock that moved since the baseline — that
      // local movement is a sale/return/receipt not yet pushed, and
      // adopting the cloud value would erase it locally before the
      // push ever sees it. Other fields still adopt.
      const decided = decideIngestStock(
        cloudData.stock,
        existing.stock,
        stockBaselines.get(String(existing.id)) ?? null,
      );
      const identical =
        existing.name === cloudData.name &&
        existing.price === cloudData.price &&
        existing.stock === decided.stock &&
        existing.category === cloudData.category &&
        (existing.cost_price || 0) === cloudData.cost_price;
      if (!identical) {
        updateProduct(
          existing.id,
          { ...cloudData, stock: decided.stock },
          { fromSync: true },
        );
      }
      stockBaselines.set(String(existing.id), decided.baseline);
    } else {
      addProduct(cloudData);
      const created = getProductByBarcode(barcode) as Product | undefined;
      if (created) stockBaselines.set(String(created.id), cloudData.stock);
    }
  }
}

function ingestCustomers(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const cloudCustomers: Record<string, unknown>[] = Array.isArray(raw)
    ? raw.filter(Boolean)
    : Object.entries(raw as Record<string, unknown>).map(([k, v]) => ({ id: k, ...(typeof v === 'object' && v !== null ? v : {}) }));

  // Cloud-first guard: never let a cloud row overwrite a newer local edit.
  // Local ages come from the rows themselves; a row the desktop edited
  // (rename, phone, email) carries a newer updated_at than the cloud row
  // it has not pushed yet, and the push below carries it up instead.
  const localAges = new Map<string, number>();
  for (const row of getAllCustomers() as Customer[]) {
    localAges.set(String(row.id), Number(row.updated_at) || 0);
  }

  for (const c of cloudCustomers) {
    if (!c || (!c.phone && !c.name)) continue;
    const key = String(c.id);
    if (deletedCustomerKeys.has(key)) continue;
    const custId = Number(c.id);
    const validId = !isNaN(custId) && custId > 0 ? custId : undefined;
    const cleanPhone = c.phone && String(c.phone).trim().length > 0 ? String(c.phone).trim() : undefined;
    const cloudUpdatedAt = parseCloudUpdatedAt(c.updated_at);
    if (validId !== undefined && !shouldApplyCloudCustomer(localAges.get(key), cloudUpdatedAt)) continue;

    try {
      upsertCustomer({
        id: validId,
        name: typeof c.name === 'string' ? c.name : `Customer #${c.id}`,
        phone: cleanPhone,
        email: typeof c.email === 'string' ? c.email : '',
        points: Number(c.points) || 0,
        balance: Number(c.balance) || 0,
        updatedAt: cloudUpdatedAt
      });
    } catch (err) {
      console.warn(`Failed to upsert cloud customer #${c.id}:`, err);
    }
  }
}

function ingestExpenses(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const expenses = Object.values(raw as Record<string, unknown>);
  const localExpenses = getAllExpenses() as Expense[];
  const localIdSet = new Set(localExpenses.map(e => e.id));
  const localMatchSet = new Set(localExpenses.map(e => `${e.amount}-${e.description?.trim().toLowerCase()}-${e.timestamp?.substring(0, 16)}`));

  for (const exp of expenses) {
    if (!exp || typeof exp !== 'object') continue;
    const rec = exp as Record<string, unknown>;
    if (!rec.amount) continue;
    const expId = Number(rec.id);
    const hasValidId = !isNaN(expId) && expId > 0;
    const desc = typeof rec.description === 'string' ? rec.description : '';
    const timestamp = typeof rec.timestamp === 'string' ? rec.timestamp : '';
    const key = `${Number(rec.amount)}-${desc.trim().toLowerCase()}-${timestamp.substring(0, 16)}`;

    // If already exists locally by id or by exact details and timestamp, skip
    if (hasValidId && localIdSet.has(expId)) continue;
    if (localMatchSet.has(key)) continue;

    upsertExpense({
      id: hasValidId ? expId : undefined,
      amount: Number(rec.amount) || 0,
      description: desc || 'Mobile Expense',
      category: typeof rec.category === 'string' ? rec.category : 'General',
      loggedBy: typeof rec.logged_by === 'string' ? rec.logged_by : 'Mobile Admin',
      timestamp: timestamp || undefined,
      // v2.7.96: the phone's payment method, so the desktop day model
      // buckets the expense to the same source. Absent = 'Cash'.
      paymentMethod: typeof rec.payment_method === 'string' ? rec.payment_method : undefined,
    });

    if (hasValidId) localIdSet.add(expId);
    localMatchSet.add(key);
  }
}

function ingestVendors(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const cloudVendors = Object.values(raw as Record<string, unknown>);
  const localVendors = getAllVendors() as Vendor[];
  const localNameSet = new Set(localVendors.map(v => v.name?.toLowerCase()));
  for (const cv of cloudVendors) {
    if (!cv || typeof cv !== 'object') continue;
    const rec = cv as Record<string, unknown>;
    if (!rec.name) continue;
    const vName = String(rec.name);
    if (localNameSet.has(vName.toLowerCase())) continue;
    addVendor({
      name: vName,
      contact: typeof rec.contact === 'string' ? rec.contact : '',
      category: typeof rec.category === 'string' ? rec.category : 'General',
    });
    localNameSet.add(vName.toLowerCase());
  }
}

function ingestPurchaseOrders(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const pos = Object.values(raw as Record<string, unknown>);
  for (const po of pos) {
    if (!po || typeof po !== 'object') continue;
    const rec = po as Record<string, unknown>;
    if (!rec.vendor_name) continue;
    try {
      upsertCloudPurchaseOrder(rec);
    } catch (err) {
      console.warn(`Failed to upsert cloud PO for vendor ${rec.vendor_name}:`, err);
    }
  }
}

function ingestSales(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const cloudSales: Record<string, unknown>[] = [];
  if (Array.isArray(raw)) {
    for (let i = 0; i < raw.length; i++) {
      if (raw[i]) cloudSales.push({ id: i, ...(raw[i] as Record<string, unknown>) });
    }
  } else {
    for (const [k, v] of Object.entries(raw as Record<string, unknown>)) {
      if (v && typeof v === 'object') {
        cloudSales.push({ id: (v as Record<string, unknown>).id || k, ...(v as Record<string, unknown>) });
      }
    }
  }

  for (const sale of cloudSales) {
    if (!sale || sale.id === undefined || sale.id === null) continue;
    try {
      upsertCloudSale(sale);
    } catch (err) {
      console.warn(`Failed to upsert cloud sale #${sale.id}:`, err);
    }
  }
}

function ingestKhata(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  for (const [custId, entries] of Object.entries(raw as Record<string, unknown>)) {
    if (!entries || typeof entries !== 'object') continue;
    const entriesList = Array.isArray(entries) ? entries : Object.values(entries as Record<string, unknown>);
    for (const e of entriesList) {
      if (!e || typeof e !== 'object') continue;
      // Non-numeric customer keys (legacy push keys) have no SQLite INTEGER
      // row, so upsert drops them silently — warn instead of losing the
      // entry quietly. (Current writers only produce numeric keys.)
      const numericKey = Number(custId);
      if (Number.isNaN(numericKey) || numericKey <= 0) {
        console.warn(`Khata entry for non-numeric customer key '${custId}' cannot be stored locally (SQLite id is INTEGER); skipping.`);
        continue;
      }
      try {
        upsertCloudKhataEntry({ customer_id: numericKey, ...(e as Record<string, unknown>) });
      } catch (err) {
        console.warn(`Failed to upsert cloud khata entry for customer #${custId}:`, err);
      }
    }
  }
  recalculateAllCustomerBalances();
}

function ingestDailyClosings(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const entries = Array.isArray(raw)
    ? raw.map((v, i) => [String(i), v] as const).filter(([, v]) => v && typeof v === 'object')
    : Object.entries(raw as Record<string, unknown>);
  for (const [key, v] of entries) {
    if (!v || typeof v !== 'object') continue;
    try {
      upsertCloudDailyClosing(key, v as Record<string, unknown>);
    } catch (err) {
      console.warn(`Failed to upsert cloud daily closing #${key}:`, err);
    }
  }
}

function ingestCashMovements(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const entries = Array.isArray(raw)
    ? raw.map((v, i) => [String(i), v] as const).filter(([, v]) => v && typeof v === 'object')
    : Object.entries(raw as Record<string, unknown>);
  for (const [key, v] of entries) {
    if (!v || typeof v !== 'object') continue;
    try {
      upsertCloudCashMovement(key, v as Record<string, unknown>);
    } catch (err) {
      console.warn(`Failed to upsert cloud cash movement #${key}:`, err);
    }
  }
}

function ingestDailyCashAdjustments(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const entries = Array.isArray(raw)
    ? raw.map((v, i) => [String(i), v] as const).filter(([, v]) => v && typeof v === 'object')
    : Object.entries(raw as Record<string, unknown>);
  for (const [key, v] of entries) {
    if (!v || typeof v !== 'object') continue;
    try {
      upsertCloudDailyCashAdjustment(key, v as Record<string, unknown>);
    } catch (err) {
      console.warn(`Failed to upsert cloud daily cash adjustment #${key}:`, err);
    }
  }
}

function ingestItemsToBring(raw: unknown) {
  if (!raw || typeof raw !== 'object') return;
  const entries = Array.isArray(raw)
    ? raw.map((v, i) => [String(i), v] as const).filter(([, v]) => v && typeof v === 'object')
    : Object.entries(raw as Record<string, unknown>);
  for (const [key, v] of entries) {
    if (!v || typeof v !== 'object') continue;
    try {
      upsertCloudItemToBring(key, v as Record<string, unknown>);
    } catch (err) {
      console.warn(`Failed to upsert cloud item to bring #${key}:`, err);
    }
  }
}

async function processDeletedKhataTombstones() {
  if (!dbInstance) return;
  await authReady(); // Rules require a device identity before any read.
  try {
    const delKhataSnap = await get(ref(dbInstance, cp('deleted_khata_entries')));
    if (delKhataSnap.exists() && delKhataSnap.val()) {
      const delVal = delKhataSnap.val();
      if (typeof delVal === 'object' && delVal !== null) {
        for (const [cId, keys] of Object.entries(delVal)) {
          if (keys && typeof keys === 'object') {
            for (const k of Object.keys(keys)) {
              deleteCustomerKhataBySyncId(k);
            }
          } else if (keys === true) {
            deleteCustomerKhataBySyncId(cId);
          }
        }
      }
    }
  } catch (dErr) {
    console.warn("Failed to process cloud deleted khata entries:", dErr);
  }
}

/** Full bidirectional pass: ingest everything that changed, then push local deltas. */
async function runFullSyncPass() {
  if (!dbInstance || isSyncing) return;
  isSyncing = true;
  try {
    await ingestNode('products', cp('products'), ingestProducts);
    await processDeletedCustomerTombstones();
    await ingestNode('customers', cp('customers'), ingestCustomers);
    await ingestNode('expenses', cp('expenses'), ingestExpenses);
    await ingestNode('vendors', cp('vendors'), ingestVendors);
    await ingestNode('purchase_orders', cp('purchase_orders'), ingestPurchaseOrders);
    await ingestNode('sales', cp('sales'), ingestSales);
    await ingestNode('daily_closings', cp('daily_closings'), ingestDailyClosings);
    await ingestNode('daily_cash_adjustments', cp('daily_cash_adjustments'), ingestDailyCashAdjustments);
    await ingestNode('cash_movements', cp('cash_movements'), ingestCashMovements);
    await ingestNode('items_to_bring', cp('items_to_bring'), ingestItemsToBring);
    await processDeletedKhataTombstones();
    await ingestNode('customer_khata', cp('customer_khata'), ingestKhata);

    // Push merged local state back (each is a no-op network-wise when unchanged).
    // "Last sync" must mean the pushes actually succeeded: the push functions
    // swallow their own errors and return { success: false }, so an
    // unconditional stamp here would report success for a failed cycle
    // (the failed-write pill would still show, but the timestamp would lie).
    const pushResults = [
      await syncSalesToCloud(true),
      await syncProductsToCloud(true),
      await syncExpensesToCloud(true),
      await syncCustomersToCloud(true),
      await syncCustomerKhataToCloud(true),
      await syncVendorsToCloud(true),
    ];
    if (pushResults.every((r) => r?.success)) recordSyncSuccess('all');
  } catch (err) {
    console.warn("Full sync pass error:", err);
  } finally {
    isSyncing = false;
  }
}

// ============================================================================
// Worker Startup
// ============================================================================

// Start periodic background sync worker & bidirectional realtime sync

/**
 * Manual "Sync now" (v2.7.5): run one full pass on demand. Returns
 * false when sync was never started (test profile / auth blocked) so
 * the UI can say so instead of spinning forever. A pass already in
 * flight makes this a no-op via runFullSyncPass's own guard.
 */
export async function requestFullSync(): Promise<boolean> {
  if (!dbInstance) return false;
  await runFullSyncPass();
  return true;
}

export function startSyncWorker(
  onStatusChange?: (status: string) => void,
  onDataIngested?: (collection: string) => void,
  onSyncHealthChanged?: (health: SyncHealthSnapshot) => void
) {
  if (onSyncHealthChanged) syncHealthReporter = onSyncHealthChanged;
  if (dbInstance && onStatusChange) {
    syncStatusReporter = onStatusChange;
    // Device identity first: until anonymous auth lands, the rules reject
    // reads (onValue listeners re-emit on their own once auth completes).
    void authReady();
    const connectedRef = ref(dbInstance, ".info/connected");
    // First connect after worker start runs the full pass (safety net
    // after offline periods). Later reconnects MUST NOT: the realtime
    // child listeners resume with deltas on their own, and a full get()
    // + hash of all thirteen collections on every reconnect is the
    // download/hash storm behind the laptop tap lag and the past
    // download-bandwidth overage (v2.7.89). See src/core/reconnectSync.ts.
    const reconnectGate = createReconnectFullPassGate();
    onValue(connectedRef, async (snap) => {
      if (snap.val() === true) {
        // Never report ONLINE while auth is terminally blocked: the socket
        // stays connected even when every read/write is rejected by rules.
        const status = authBlocked ? "AUTH_BLOCKED" : "ONLINE";
        console.log(`Firebase status: Connected (${status})`);
        onStatusChange(status);
        if (reconnectGate.shouldRunFullPass({ connected: true, authBlocked })) {
          await runFullSyncPass();
        }
      } else {
        console.log("Firebase status: Disconnected (Offline)");
        onStatusChange("OFFLINE");
      }
    });

    // Realtime listeners: each cloud change triggers a cheap, debounced ingest
    // of ONLY the node that changed (hash-deduplicated, so echo writes are free).
    // NOTE: `print_requests` stays at the ROOT so the mobile POS can trigger
    // the desktop printer regardless of tenant (it is an ephemeral command
    // queue, not business data).
    const watchedNodes: Array<[string, string]> = [
      ['products', cp('products')],
      ['customers', cp('customers')],
      ['customer_khata', cp('customer_khata')],
      ['expenses', cp('expenses')],
      ['vendors', cp('vendors')],
      ['purchase_orders', cp('purchase_orders')],
      ['sales', cp('sales')],
      ['daily_closings', cp('daily_closings')],
      ['daily_cash_adjustments', cp('daily_cash_adjustments')],
      ['cash_movements', cp('cash_movements')],
      ['items_to_bring', cp('items_to_bring')],
      ['deleted_khata_entries', cp('deleted_khata_entries')],
      ['deleted_customers', cp('deleted_customers')]
    ];

    const ingestHandlers: Record<string, (raw: unknown) => void | Promise<void>> = {
      products: ingestProducts,
      customers: ingestCustomers,
      expenses: ingestExpenses,
      vendors: ingestVendors,
      purchase_orders: ingestPurchaseOrders,
      sales: ingestSales,
      daily_closings: ingestDailyClosings,
      daily_cash_adjustments: ingestDailyCashAdjustments,
      cash_movements: ingestCashMovements,
      items_to_bring: ingestItemsToBring,
      customer_khata: async (raw) => {
        await processDeletedKhataTombstones();
        ingestKhata(raw);
      },
      deleted_khata_entries: async () => {
        await processDeletedKhataTombstones();
      },
      deleted_customers: async () => {
        await processDeletedCustomerTombstones();
      }
    };

    // Batched per-child ingest (v2.6.2): child-event snapshots ARE the data,
    // so the debounced handler runs on ONLY the children that changed — no
    // get() of the full node at all. The existing full-node handlers are
    // reused unchanged on the batch map (they already upsert record by
    // record), which is what makes this safe: no handler logic was rewritten.
    // The queue itself lives in src/core/batchQueue.ts (unit-tested); the
    // full pass on connect still uses ingestNode (full get + hash) as the
    // safety net after offline periods, untouched by this refactor.
    // Note: realtime batches bypass lastIngestHash, so a later full pass may
    // re-ingest once — idempotent upserts, no downloads beyond the pass's
    // own fetch.
    // Removal deletes apply ONLY to the two ingest-only tables below: the
    // desktop never writes those nodes, so a child_removed event can only
    // mean the phone deleted it. Every other node keeps the legacy
    // no-delete behavior (khata deletions still flow via tombstones).
    const batchQueue = createBatchQueue({
      debounceMs: 1000,
      onFlush: async (flush) => {
        if (flush.name === 'customer_khata') {
          await processDeletedKhataTombstones();
        }
        await ingestHandlers[flush.name](flush.records);
        if (flush.name === 'daily_closings') {
          for (const key of flush.removed) deleteCloudDailyClosing(key);
        } else if (flush.name === 'daily_cash_adjustments') {
          for (const key of flush.removed) deleteCloudDailyCashAdjustment(key);
        } else if (flush.name === 'cash_movements') {
          for (const key of flush.removed) deleteCloudCashMovement(key);
        } else if (flush.name === 'items_to_bring') {
          for (const key of flush.removed) deleteCloudItemToBring(key);
        }
      },
      onFlushed: (flush) => {
        recordSyncSuccess(flush.name);
        if (onDataIngested) onDataIngested(flush.name);
      },
      onError: (flush, err) => {
        console.warn(`Batched ingest [${flush.name}] error:`, err);
      },
    });

    try {
      for (const [name, path] of watchedNodes) {
        const nodeRef = ref(dbInstance, path);
        onChildAdded(nodeRef, (snap) =>
          batchQueue.enqueue(name, snap.key, snap.val(), false));
        onChildChanged(nodeRef, (snap) =>
          batchQueue.enqueue(name, snap.key, snap.val(), false));
        onChildRemoved(nodeRef, (snap) =>
          batchQueue.enqueue(name, snap.key, null, true));
      }

      // Realtime listener for Remote Print Requests sent from Mobile POS
      onValue(ref(dbInstance, 'print_requests'), async (snap) => {
        if (!snap.exists() || !snap.val()) return;
        const requests = snap.val();
        if (typeof requests !== 'object') return;

        for (const [key, req] of Object.entries(requests)) {
          const printJob = req as { status?: string; items?: { name?: string; qty?: number; price?: number }[]; payment?: { cashierName?: string }; sale_id?: number };
          if (printJob && printJob.status === 'PENDING') {
            try {
              // Import printer dynamically to avoid circular dependencies
              const { printReceipt } = await import('./printer');
              const items = Array.isArray(printJob.items) ? printJob.items : [];
              const payment = printJob.payment || {};
              const saleId = printJob.sale_id;
              const cashierName = payment.cashierName || 'Mobile Cashier';

              console.log(`[Remote Print] Printing receipt for Sale #${saleId} requested from mobile...`);
              await printReceipt(items, payment, saleId, cashierName);

              // Mark print job as COMPLETED and remove from queue
              if (dbInstance) {
                await set(ref(dbInstance, `print_requests/${key}`), null);
              }
            } catch (pErr) {
              console.error(`[Remote Print] Failed to print receipt for job ${key}:`, pErr);
              if (dbInstance) {
                await set(ref(dbInstance, `print_requests/${key}/status`), 'FAILED');
              }
            }
          }
        }
      });
    } catch (e) {
      console.warn("Realtime cloud listener registration error:", e);
    }
  } else if (!dbInstance && onStatusChange) {
    onStatusChange("OFFLINE");
  }

  // Periodic background delta push (self-skipping when nothing changed — near-zero cost)
  let tickCount = 0;
  setInterval(async () => {
    try {
      if (!dbInstance) return;
      await syncSalesToCloud(true);
      await syncProductsToCloud(true);
      await syncExpensesToCloud(true);
      await syncCustomersToCloud(true);
      await syncCustomerKhataToCloud(true);
      await syncVendorsToCloud(true);

      // Keep the WAL file compact (every ~20 min)
      tickCount++;
      if (tickCount % 20 === 0) {
        checkpointDb();
      }
    } catch (err) {
      console.warn("Background cloud sync error:", err);
    }
  }, 60000);
}
