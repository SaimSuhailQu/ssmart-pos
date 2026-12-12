import 'package:ssmart_pos_admin/core/demo_mode.dart';

/// Firebase Realtime Database path constants
/// These paths must match the Electron POS app's sync structure.
///
/// Every value is a getter that prepends [DemoMode.prefix]: while test
/// mode is on, all data paths resolve under `demo/` and the root nodes
/// are never read or written. In real mode the prefix is empty, so the
/// paths are byte-identical to the old constants.
///
/// These were `static const` before; they are getters now because the
/// prefix depends on runtime state. Audit (v2.6.12 work): no call site
/// used them in a const context — no switch/case, no const constructor
/// argument, no const collection literal — except one `const` map in
/// FirebaseService.fetchBusinessDataForExport, which became `final`.
class FirebasePaths {
  static String _p(String node) => '${DemoMode.prefix}$node';

  // Sales data path - synced from Electron POS
  static String get sales => _p('sales');

  // Connection status path. The SDK's special `.info` path: it is NOT
  // a data node and must NEVER be prefixed.
  static const String connectionInfo = '.info/connected';

  // Products/Catalog data path
  static String get products => _p('products');

  // Active sync paths matching POS
  static String get expenses => _p('expenses');
  static String get customers => _p('customers');
  static String get vendors => _p('vendors');
  static String get purchaseOrders => _p('purchase_orders');
  static String get cashierSessions => _p('cashier_sessions');
  static String get users => _p('users');
  static String get printRequests => _p('print_requests');
  static String get dailyClosings => _p('daily_closings');
  static String get dailyCashAdjustments => _p('daily_cash_adjustments');
  static String get cashMovements => _p('cash_movements');
  static String get itemsToBring => _p('items_to_bring');
  // Delete markers: a device deleting a customer writes here first so
  // other devices honor the delete instead of re-uploading a stale copy.
  static String get deletedCustomers => _p('deleted_customers');

  /// Per-customer khata ledger entries.
  static String get khata => _p('customer_khata');

  /// Tombstones for deleted khata entries.
  static String get deletedKhataEntries => _p('deleted_khata_entries');

  /// Checkout-attempt claims: `sale_tx/<clientTxId>` holds
  /// `{sale_id, created_at}` for the sale one attempt id produced, so
  /// a retried submit with the same id returns the original sale
  /// instead of writing a second one (see `RtdbCheckoutTxStore`).
  static String get saleTx => _p('sale_tx');

  /// The claim node for one checkout-attempt id.
  static String saleTxEntry(String clientTxId) => '$saleTx/$clientTxId';

  /// [node] under an explicit namespace. Teardown of the namespace being
  /// left behind (keepSynced off, listener cancel) must address the OLD
  /// paths, which the getters above — reflecting the CURRENT flag —
  /// no longer describe.
  static String inNamespace(String node, bool demo) =>
      demo ? 'demo/$node' : node;

  /// Get sales path by ID
  static String saleById(String saleId) => '$sales/$saleId';

  /// Get khata path for one customer
  static String khataByCustomer(String customerId) => '$khata/$customerId';

  /// Get khata path for one ledger entry
  static String khataEntry(String customerId, String entryKey) =>
      '$khata/$customerId/$entryKey';

  /// Get deleted-entries path for one customer
  static String deletedKhataEntriesByCustomer(String customerId) =>
      '$deletedKhataEntries/$customerId';

  /// Get tombstone path for one deleted ledger entry
  static String deletedKhataEntry(String customerId, String entryKey) =>
      '$deletedKhataEntries/$customerId/$entryKey';
}

/// Firebase configuration keys from environment
class FirebaseEnvKeys {
  static const String apiKey = 'FIREBASE_API_KEY';
  static const String authDomain = 'FIREBASE_AUTH_DOMAIN';
  static const String databaseUrl = 'FIREBASE_DATABASE_URL';
  static const String projectId = 'FIREBASE_PROJECT_ID';
  static const String storageBucket = 'FIREBASE_STORAGE_BUCKET';
  static const String messagingSenderId = 'FIREBASE_MESSAGING_SENDER_ID';
  static const String appId = 'FIREBASE_APP_ID';
  static const String measurementId = 'FIREBASE_MEASUREMENT_ID';
  static const String serverClientId = 'GOOGLE_SERVER_CLIENT_ID';
}

/// Fallback Firebase configuration when .env is absent or partially configured
class FirebaseDefaultConfig {
  static const String apiKey = 'AIzaSyBBXuvZ1GCj9v-ZfgIFdmxT7fqBck1GJ6c';
  static const String authDomain = 'ssmart-c6e43.firebaseapp.com';
  static const String databaseUrl = 'https://ssmart-c6e43-default-rtdb.firebaseio.com';
  static const String projectId = 'ssmart-c6e43';
  static const String storageBucket = 'ssmart-c6e43.firebasestorage.app';
  static const String messagingSenderId = '3113728357';
  static const String appId = '1:3113728357:web:9f26cd9bf162ab9f60c98c';
  static const String measurementId = 'G-9LVJLM3R6H';
  // Web OAuth client ID for Google sign-in on Android (google_sign_in v7
  // requires serverClientId when google-services.json is not bundled).
  // Find it in: Google Cloud Console > APIs & Services > Credentials >
  // OAuth 2.0 Client IDs > "Web client" for this Firebase project.
  static const String serverClientId =
      '3113728357-6oa94bop9p3i4do6cirels6hj431rffr.apps.googleusercontent.com';
}

/// Owner / master account allowlist for the mobile admin app.
///
/// Only these accounts may sign in: anyone else is rejected at login and any
/// other signed-in session is signed out on app start. This is what makes the
/// admin app the OWNER app instead of "any Gmail can be admin" (with the
/// Google provider enabled, Firebase would otherwise accept every account).
/// Add more emails here only if you genuinely want co-owners.
class OwnerConfig {
  static const String ownerEmail = 'saim.suhail.5@gmail.com';

  static const List<String> masterEmails = <String>[ownerEmail];

  static bool isMasterEmail(String? email) {
    if (email == null) return false;
    final e = email.trim().toLowerCase();
    return masterEmails.contains(e);
  }

  /// RTDB node holding the owner-managed allowed-admin list. This is
  /// an identity node, not shop data, so it is NEVER demo-prefixed
  /// (see [FirebasePaths._p]): the same accounts may sign in whether
  /// the app is in real or test mode.
  static const String allowedAdminsNode = 'allowed_admins';

  /// RTDB node holding access requests: Google accounts that signed
  /// in, are not the owner and are not on the allowed list, and asked
  /// the owner to let them in (v2.7.187). Key = the same email key as
  /// the allowlist (normalized email, '.' -> ','); value is
  /// `{email, requestedAt}`. One request per email — a re-sign-in
  /// never duplicates it. An identity node like [allowedAdminsNode]:
  /// NEVER demo-prefixed. Only the owner reads the whole node; a
  /// requester reads ONLY their own key (see the Console rules — the
  /// repo rules file is NOT deployed, so the two small Console
  /// additions are what make this node work live).
  static const String accessRequestsNode = 'access_requests';

  /// Normalize an email for allowlist comparison and storage: trim +
  /// lowercase. The owner email is stored normalized too.
  static String normalizeAdminEmail(String email) =>
      email.trim().toLowerCase();

  /// Encode an email as an RTDB key: normalize first (trim + lowercase),
  /// then `.` becomes `,` — the Firebase-documented email allowlist
  /// convention (the rules file reverses it with
  /// `replace('.', ',')`). Normalizing here, not at the call site,
  /// keeps the key identical wherever it is built — including the
  /// rules' own `auth.token.email.replace('.', ',')`, which must match
  /// the stored key or an allowed admin is denied at the rules layer.
  /// Injective over valid emails: `,` never appears in a valid
  /// addr-spec, so two different emails can never collide on one key.
  static String encodeAdminEmailKey(String email) =>
      normalizeAdminEmail(email).replaceAll('.', ',');

  /// True when [email] looks like a deliverable address (local@domain.tld).
  /// Used only by the add-account form; the sign-in check never rejects
  /// on shape — it rejects on absence from the list.
  static bool looksLikeEmail(String email) {
    final e = email.trim();
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e);
  }
}

/// Gate for every `ts`-based sales query in the app (scoped date views
/// and the recent-window offline cache). See sales_ts_range.dart for the
/// full rule. DO NOT flip this to true on backfill alone: it also
/// requires every shop device to run v2.6.3+, so new writes carry `ts`.
/// While false, date views filter full history client-side and the sales
/// offline cache syncs the whole node — slower, but nothing is dropped.
class SalesTsConfig {
  static const bool backfillComplete = false;

  /// Offline-cache window in days, used for the sales keepSynced query
  /// once [backfillComplete] is true.
  static const int recentWindowDays = 30;
}

/// App-wide constants
class AppConstants {
  // Pagination
  static const int transactionsPerPage = 20;
  static const int recentTransactionsLimit = 10;

  // Refresh intervals
  static const Duration metricsRefreshInterval = Duration(minutes: 1);

  // Chart configuration
  static const int chartDaysHistory = 7;

  // Currency
  static const String currencySymbol = 'PKR';
  static const String currencyLocale = 'en_PK';
}
