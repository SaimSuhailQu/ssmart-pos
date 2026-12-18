import 'dart:async';
import 'dart:math';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';
import 'package:ssmart_pos_admin/core/backup_trigger_bus.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/demo_mode.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';
import 'package:ssmart_pos_admin/core/utils/batch_sale_repair.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_write_guard.dart';
import 'package:ssmart_pos_admin/core/utils/ledger_shape.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/khata_stream_builders.dart';
import 'package:ssmart_pos_admin/core/utils/read_bounds.dart';
import 'package:ssmart_pos_admin/core/utils/rtdb_rest_read.dart';
import 'package:ssmart_pos_admin/core/utils/perf_timings.dart';
import 'package:ssmart_pos_admin/core/utils/stock_decrements.dart';
import 'package:ssmart_pos_admin/core/utils/checkout_tx.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_record_locate.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_utils.dart' as vendor_utils;
import 'package:ssmart_pos_admin/core/utils/vendor_write_guard.dart';
import 'package:ssmart_pos_admin/core/utils/write_guard.dart';
import 'package:ssmart_pos_admin/core/utils/write_verify.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/sales_ts_range.dart';
import 'package:ssmart_pos_admin/core/utils/incremental_collection.dart';
import 'package:ssmart_pos_admin/core/utils/shared_replay_stream.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/services/checkout_tx_store.dart';
import 'package:ssmart_pos_admin/models/item_to_bring.dart';

/// Service class for Firebase Realtime Database operations
/// Handles all interactions with Firebase including real-time streams and data queries
class FirebaseService {
  final FirebaseDatabase _database;

  /// Server-truth reader for write verification and the stored-balance
  /// repair (v2.7.165): REST, not SDK `get()` — see [RtdbRestReader].
  /// Built lazily; the ID token is fetched fresh on every read, and the
  /// URL is the database this service writes to, so the REST call can
  /// never address a different database than the SDK writes.
  RtdbRestReader? _serverTruthReaderCache;
  RtdbRestReader get _serverTruthReader =>
      _serverTruthReaderCache ??= RtdbRestReader(
        getIdToken: () async {
          final user = FirebaseAuth.instance.currentUser;
          if (user == null) return null;
          return user.getIdToken();
        },
        databaseUrl: _restDatabaseUrl,
      );

  /// The database URL the SDK is connected to, from the initialized
  /// app options; the compiled-in default when the options carry none.
  String get _restDatabaseUrl {
    try {
      final url = Firebase.app().options.databaseURL;
      if (url != null && url.isNotEmpty) return url;
    } catch (_) {}
    return FirebaseDefaultConfig.databaseUrl;
  }

  // Connection status
  ConnectionStatus _currentStatus = ConnectionStatus.connecting;

  /// Last time the RTDB connection was confirmed up. Null until the
  /// first online confirmation this session. While online the live
  /// streams keep data flowing, so the last online moment is the
  /// last sync moment the offline banner reports.
  DateTime? _lastOnlineAt;
  DateTime? get lastOnlineAt => _lastOnlineAt;

  /// Whether the phone is currently known to be offline.
  bool get isOffline => _currentStatus == ConnectionStatus.offline;
  final _connectionStatusController = StreamController<ConnectionStatus>.broadcast();

  /// Sales already produced by a checkout-attempt id this session, so
  /// an offline retry (where the RTDB claim cannot run) still returns
  /// the original sale instead of writing a second one. One entry per
  /// checkout attempt; the map lives only as long as the session.
  final Map<String, Sale> _completedTxSales = {};

  /// The checkout-attempt claim store (a fresh adapter per use; it
  /// holds no state beyond the database handle).
  CheckoutTxStore get _txStore => RtdbCheckoutTxStore(_database);

  // In-memory caches to prevent screen blinking and redundant queries
  List<Sale>? _cachedSales;
  DateTime? _cacheTimestamp;
  static const _cacheDuration = Duration(minutes: 5);

  List<Product>? _cachedProducts;
  List<ExpenseModel>? _cachedExpenses;
  List<CustomerModel>? _cachedCustomers;
  List<VendorModel>? _cachedVendors;
  List<PurchaseOrderModel>? _cachedPurchaseOrders;

  // Shared incremental collections: ONE Firebase child-event subscription
  // per collection, shared by all UI listeners (see
  // incremental_collection.dart). This is what keeps downloads near
  // one-child-per-change instead of one full node per change per listener.
  //
  // Sales ordering is shared with the ts-scoped streams below so both
  // order identically: newest-first by parsed string timestamp,
  // unparseable rows sink to the bottom.
  static int _compareSalesByTimestampDesc(Sale a, Sale b) {
    try {
      final dateA = AppDateUtils.parseDateTime(a.timestamp);
      final dateB = AppDateUtils.parseDateTime(b.timestamp);
      if (dateA == null && dateB == null) return 0;
      if (dateA == null) return 1;
      if (dateB == null) return -1;
      return dateB.compareTo(dateA);
    } catch (e) {
      return 0;
    }
  }

  // Namespace epoch: the demo flag can flip while this service lives
  // (entering/exiting test mode does not restart the app, and this
  // Provider-created service lives for the whole session). Collections,
  // the khata listeners and the keepSynced bindings are all bound to
  // the namespace that was current when they were created, so every
  // collection access first checks the epoch and rebinds everything
  // when it moved. One-shot ref() calls need no check: they resolve
  // their path through FirebasePaths at call time. There is never a
  // second live collection instance: rebind disposes the old one
  // before any getter creates its replacement.
  bool _boundDemo = DemoMode.isDemo;

  IncrementalCollection<Sale>? _salesCollectionInstance;
  IncrementalCollection<Sale> get _salesCollection {
    _ensureNamespaceBindings();
    return _salesCollectionInstance ??= IncrementalCollection<Sale>(
      ref: _database.ref(FirebasePaths.sales),
      parse: (key, value) => Sale.fromJson(key, value),
      compare: _compareSalesByTimestampDesc,
    );
  }

  IncrementalCollection<Product>? _productsCollectionInstance;
  IncrementalCollection<Product> get _productsCollection {
    _ensureNamespaceBindings();
    return _productsCollectionInstance ??= IncrementalCollection<Product>(
      ref: _database.ref(FirebasePaths.products),
      parse: (key, value) => Product.fromJson(key, value),
      compare: (a, b) => a.name.compareTo(b.name),
    );
  }

  IncrementalCollection<ExpenseModel>? _expensesCollectionInstance;
  IncrementalCollection<ExpenseModel> get _expensesCollection {
    _ensureNamespaceBindings();
    return _expensesCollectionInstance ??=
        IncrementalCollection<ExpenseModel>(
      ref: _database.ref(FirebasePaths.expenses),
      parse: (key, value) => ExpenseModel.fromJson(key, value),
      compare: (a, b) => b.timestamp.compareTo(a.timestamp),
    );
  }

  IncrementalCollection<CustomerModel>? _customersCollectionInstance;
  IncrementalCollection<CustomerModel> get _customersCollection {
    _ensureNamespaceBindings();
    return _customersCollectionInstance ??=
        IncrementalCollection<CustomerModel>(
      ref: _database.ref(FirebasePaths.customers),
      parse: (key, value) => CustomerModel.fromJson(key, value),
      compare: (a, b) => b.balance.compareTo(a.balance),
      // Balances come from the always-fresh in-memory khata cache (zero extra
      // reads), applied at emit time exactly like the old stream did.
      decorate: (key, model) {
        final liveBalances = _khataBalanceCache;
        if (liveBalances.containsKey(key)) {
          return model.copyWith(balance: liveBalances[key]!);
        }
        if (liveBalances.containsKey(model.id)) {
          return model.copyWith(balance: liveBalances[model.id]!);
        }
        return model;
      },
    );
  }

  IncrementalCollection<VendorModel>? _vendorsCollectionInstance;
  IncrementalCollection<VendorModel> get _vendorsCollection {
    _ensureNamespaceBindings();
    return _vendorsCollectionInstance ??= IncrementalCollection<VendorModel>(
      ref: _database.ref(FirebasePaths.vendors),
      parse: (key, value) => VendorModel.fromJson(key, value),
      compare: (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
  }

  IncrementalCollection<PurchaseOrderModel>? _purchaseOrdersCollectionInstance;
  IncrementalCollection<PurchaseOrderModel> get _purchaseOrdersCollection {
    _ensureNamespaceBindings();
    return _purchaseOrdersCollectionInstance ??=
        IncrementalCollection<PurchaseOrderModel>(
      ref: _database.ref(FirebasePaths.purchaseOrders),
      parse: (key, value) => PurchaseOrderModel.fromJson(key, value),
      compare: (a, b) => b.timestamp.compareTo(a.timestamp),
    );
  }

  IncrementalCollection<ItemToBring>? _itemsToBringCollectionInstance;
  IncrementalCollection<ItemToBring> get _itemsToBringCollection {
    _ensureNamespaceBindings();
    return _itemsToBringCollectionInstance ??=
        IncrementalCollection<ItemToBring>(
      ref: _database.ref(FirebasePaths.itemsToBring),
      parse: (key, value) => ItemToBring.fromJson(key, value),
      compare: (a, b) {
        if (a.isBrought != b.isBrought) {
          return a.isBrought ? 1 : -1;
        }
        return b.createdAt.compareTo(a.createdAt);
      },
    );
  }

  IncrementalCollection<DailyClosingModel>? _dailyClosingsCollectionInstance;
  IncrementalCollection<DailyClosingModel> get _dailyClosingsCollection {
    _ensureNamespaceBindings();
    return _dailyClosingsCollectionInstance ??=
        IncrementalCollection<DailyClosingModel>(
      ref: _database.ref(FirebasePaths.dailyClosings),
      parse: (key, value) => DailyClosingModel.fromJson(key, value),
      compare: (a, b) => b.date.compareTo(a.date),
    );
  }

  /// Rebind lazily when the demo flag moved since these bindings were
  /// created. Called from every collection getter, so a flag flip can
  /// never leave a stale-namespace subscription serving the UI — the
  /// first collection access after the flip rebinds everything first.
  void _ensureNamespaceBindings() {
    if (_boundDemo == DemoMode.isDemo) return;
    _rebindNamespace();
  }

  /// Rebind every namespace-bound subscription to the namespace that is
  /// current NOW. A no-op when already current. Called explicitly when
  /// leaving test mode (the exit banner) and lazily from the collection
  /// getters, so exiting test mode takes effect on next use even if the
  /// explicit call is ever skipped.
  void rebindToCurrentNamespace() {
    if (_boundDemo == DemoMode.isDemo) return;
    _rebindNamespace();
  }

  /// Claim `tenantOwners/master` for [uid] when nobody has claimed it
  /// yet. The UID-locked database rules (v2.7.0) admit only the uid
  /// recorded here to the master business nodes; the owner's phone
  /// app is the one place allowed to make the first claim, because
  /// its sign-in already enforces the owner allowlist. First write
  /// wins (the rules reject overwriting another uid), so a second
  /// device or a wrong account can never steal it — and if the wrong
  /// account ever does claim it first, deleting the node in the
  /// console and signing in on the phone re-claims it. Best-effort
  /// and idempotent: never throws, safe to call on every launch.
  /// [uid] must be the signed-in Firebase user's uid; null is a no-op.
  Future<void> ensureMasterOwnership(String? uid) async {
    if (uid == null || uid.isEmpty) return;
    try {
      final ref = _database.ref('tenantOwners/master');
      // Bounded (v2.7.158): an unbounded claim read at launch could
      // stall startup; best-effort either way, so a timeout just
      // skips the claim this launch.
      final snap = await ref.get().timeout(const Duration(seconds: 5));
      if (!snap.exists) {
        await ref.set(uid).timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      // Best-effort: sync and login must never depend on the claim.
    }
  }

  void _rebindNamespace() {
    // 1. Stop background-syncing the namespace being left.
    _applyOfflineSyncing(_boundDemo, false);
    // 2. Drop the collections bound to it (their Firebase subscriptions
    // detach and their state clears, so no stale child can resurface).
    _disposeCollections();
    // 3. Drop the khata listeners and cached balances bound to it: the
    // customers decorator reads this cache, so a stale-namespace cache
    // would decorate real customers with demo balances (or vice versa).
    _cancelKhataCacheListeners();
    _khataBalanceCache.clear();
    clearCache();
    // 4. Flip the epoch, then bind the new namespace.
    _boundDemo = DemoMode.isDemo;
    _applyOfflineSyncing(_boundDemo, true);
    _initializeKhataBalanceCache();
  }

  void _disposeCollections() {
    // Cancel the products warm-up first: it holds a listener on the
    // old instance's stream, and must not keep the discarded instance
    // (or its namespace) alive. It restarts lazily on the next
    // getProductsStream() call, against the rebound instance.
    _cancelProductsWarmup();
    _salesCollectionInstance?.dispose();
    _salesCollectionInstance = null;
    _productsCollectionInstance?.dispose();
    _productsCollectionInstance = null;
    _expensesCollectionInstance?.dispose();
    _expensesCollectionInstance = null;
    _customersCollectionInstance?.dispose();
    _customersCollectionInstance = null;
    _vendorsCollectionInstance?.dispose();
    _vendorsCollectionInstance = null;
    _purchaseOrdersCollectionInstance?.dispose();
    _purchaseOrdersCollectionInstance = null;
    _itemsToBringCollectionInstance?.dispose();
    _itemsToBringCollectionInstance = null;
    _dailyClosingsCollectionInstance?.dispose();
    _dailyClosingsCollectionInstance = null;
    // Shared whole-node streams (v2.7.231) are namespace-bound the
    // same way: drop them so no stale-namespace value can replay.
    _allKhataShared?.dispose();
    _allKhataShared = null;
    _quickKhataShared?.dispose();
    _quickKhataShared = null;
    _cashMovementsShared?.dispose();
    _cashMovementsShared = null;
    _adjustmentsShared?.dispose();
    _adjustmentsShared = null;
  }

  // Shared whole-node streams (v2.7.231, hang/delay refinement):
  // ONE onValue listener + ONE parse per change, replayed to every
  // subscriber. Before this, each subscriber to the all-khata /
  // quick-khata streams attached its own listener on the whole
  // customer_khata node and re-parsed every entry on every change.
  SharedReplayStream<List<KhataCashEntry>>? _allKhataShared;
  SharedReplayStream<List<QuickKhataLedger>>? _quickKhataShared;
  SharedReplayStream<List<CashMovement>>? _cashMovementsShared;
  SharedReplayStream<List<DailyCashAdjustment>>? _adjustmentsShared;

  // Live Khata balance cache (customer_id -> balance). Maintained
  // INCREMENTALLY: per-customer child events recompute only the customer
  // that changed, instead of re-scanning the whole ledger on every khata
  // write (the old onValue listener did a full pass per event, which is
  // what made the ledger feel heavy as it grew).
  final Map<String, double> _khataBalanceCache = <String, double>{};
  // Session cache for [_isUnpromotedQuickKey] (v2.7.166): a quick
  // key's customers-row existence cannot change within a session —
  // promotion deletes the quick node, so later saves use the new
  // numeric key — so the bounded existence read runs once per key
  // instead of once per save. Only successful reads are cached: a
  // failed read (offline) still fails closed every time rather than
  // poisoning the session with a stale answer.
  final Map<String, bool> _unpromotedQuickKeyCache = <String, bool>{};
  StreamSubscription<DatabaseEvent>? _khataChildAdded;
  StreamSubscription<DatabaseEvent>? _khataChildChanged;
  StreamSubscription<DatabaseEvent>? _khataChildRemoved;
  // Per-customer deleted-entry keys (`deleted_khata_entries`), kept
  // live so the list cache excludes tombstones exactly like the
  // detail stream does (2026-12-10: Jamshed's card read 26,770
  // counting a tombstoned Rs. 250 PAYMENT; his detail read 27,020,
  // correctly excluding it). A deleted entry resurrected by a stale
  // device push must stop counting on the card the moment its
  // tombstone arrives — never only after a restart.
  final Map<String, Set<String>> _khataTombstoneCache =
      <String, Set<String>>{};
  StreamSubscription<DatabaseEvent>? _khataTombstonesAdded;
  StreamSubscription<DatabaseEvent>? _khataTombstonesChanged;
  StreamSubscription<DatabaseEvent>? _khataTombstonesRemoved;

  List<Sale>? get cachedSales => _cachedSales;
  List<Product>? get cachedProducts => _cachedProducts;
  List<ExpenseModel>? get cachedExpenses => _cachedExpenses;
  List<CustomerModel>? get cachedCustomers => _cachedCustomers;
  List<VendorModel>? get cachedVendors => _cachedVendors;
  List<PurchaseOrderModel>? get cachedPurchaseOrders => _cachedPurchaseOrders;

  FirebaseService(this._database) {
    _initializeConnectionListener();
    _applyOfflineSyncing(DemoMode.isDemo, true);
    _initializeKhataBalanceCache();
    // Offline outbox (v2.7.178): load any pending writes queued in a
    // previous session and flush them if already online.
    unawaited(_initOutbox());
  }

  /// Keep an always-fresh in-memory map of customer khata balances.
  ///
  /// Child listeners are attached BEFORE the initial full load: any change
  /// landing between attach and snapshot is covered by its child event, and
  /// the snapshot overwrites with the same values, so no update is missed.
  /// (onChildAdded also fires once per existing child on attach, so the
  /// initial load is a second, consistent pass, not the only one.)
  void _initializeKhataBalanceCache() {
    // Cancel-first: rebind calls this again for the new namespace, and
    // a second attach without cancelling would double-count listeners
    // against the old namespace.
    _cancelKhataCacheListeners();
    try {
      final khataRef = _database.ref(FirebasePaths.khata);
      _khataChildAdded = khataRef.onChildAdded.listen((event) {
        _updateKhataCacheForCustomer(
            event.snapshot.key, event.snapshot.value);
      });
      _khataChildChanged = khataRef.onChildChanged.listen((event) {
        _updateKhataCacheForCustomer(
            event.snapshot.key, event.snapshot.value);
      });
      _khataChildRemoved = khataRef.onChildRemoved.listen((event) {
        final key = event.snapshot.key;
        if (key != null) _khataBalanceCache.remove(key);
      });
      // Tombstone listeners: keep the per-customer deleted-key map
      // fresh, and recompute that customer's cached balance whenever
      // it changes (a delete lands, or a stale push resurrects one).
      final deletedRef = _database.ref(FirebasePaths.deletedKhataEntries);
      _khataTombstonesAdded = deletedRef.onChildAdded.listen((event) {
        _onKhataTombstonesChanged(event.snapshot.key, event.snapshot.value);
      });
      _khataTombstonesChanged =
          deletedRef.onChildChanged.listen((event) {
        _onKhataTombstonesChanged(event.snapshot.key, event.snapshot.value);
      });
      _khataTombstonesRemoved =
          deletedRef.onChildRemoved.listen((event) {
        final key = event.snapshot.key;
        if (key != null) {
          _khataTombstoneCache.remove(key);
          unawaited(_refreshKhataCacheForCustomer(key));
        }
      });
      // Load tombstones BEFORE the bulk khata read, so the first
      // consistent cache pass already excludes them. (The khata
      // child listeners above are the first pass; the bulk load
      // below is the second, consistent one.)
      _loadKhataTombstones().then((_) {
        // Bounded (v2.7.158): a stalled bulk load must not hang the
        // cache warm-up forever; the existing catchError below still
        // prints and the child listeners repair the cache as events
        // arrive.
        khataRef.get().timeout(const Duration(seconds: 15)).then((snap) {
          final data = snap.value;
          if (data is Map) {
            data.forEach((cId, entries) {
              _khataBalanceCache[cId.toString()] = _clampedKhataBalance(
                entries,
                deletedKeys: _khataTombstoneCache[cId.toString()],
              );
            });
          } else if (data is List) {
            for (int i = 0; i < data.length; i++) {
              _khataBalanceCache[i.toString()] = _clampedKhataBalance(
                data[i],
                deletedKeys: _khataTombstoneCache[i.toString()],
              );
            }
          }
          // The customers list decorates from this cache at emit time:
          // refresh it once the bulk load lands, so cards that emitted
          // before the cache was ready pick up their ledger balances.
          _customersCollectionInstance?.refresh();
          // Self-heal stored balances that drifted from their ledgers
          // (2026-12-10: 18 customers stored 0 vs positive ledgers).
          _maybeRepairStoredKhataBalances();
        }).catchError((e) {
          print('Khata balance cache initial load error: $e');
        });
      });
    } catch (e) {
      print('Khata balance cache error: $e');
    }
  }

  /// One bounded read of the whole tombstone node into
  /// [_khataTombstoneCache]. Never throws: on failure the cache stays
  /// empty (balances compute without tombstones, as before) and the
  /// live listeners above still repair it as events arrive.
  Future<void> _loadKhataTombstones() async {
    try {
      final snap = await _database
          .ref(FirebasePaths.deletedKhataEntries)
          .get()
          .timeout(const Duration(seconds: 10));
      if (!snap.exists || snap.value is! Map) return;
      (snap.value as Map).forEach((cId, entries) {
        final keys = <String>{};
        if (entries is Map) {
          entries.forEach((k, v) {
            if (v == true || v != null) keys.add(k.toString());
          });
        }
        _khataTombstoneCache[cId.toString()] = keys;
      });
    } catch (_) {
      // Best-effort: the live listeners repair the map as events arrive.
    }
  }

  /// A customer's tombstone set changed: record it, then recompute
  /// that customer's cached balance from a fresh ledger read so the
  /// card moves at once (a delete, or a resurrected entry, must not
  /// wait for a restart to show on the list).
  void _onKhataTombstonesChanged(String? customerId, Object? value) {
    if (customerId == null) return;
    final keys = <String>{};
    if (value is Map) {
      value.forEach((k, v) {
        if (v == true || v != null) keys.add(k.toString());
      });
    }
    _khataTombstoneCache[customerId] = keys;
    unawaited(_refreshKhataCacheForCustomer(customerId));
  }

  /// Recompute one customer's cached balance from a fresh ledger read
  /// (bounded; best-effort — a failed read leaves the cached figure,
  /// the next khata child event repairs it).
  Future<void> _refreshKhataCacheForCustomer(String customerId) async {
    try {
      final snap = await _database
          .ref(FirebasePaths.khataByCustomer(customerId))
          .get()
          .timeout(const Duration(seconds: 5));
      if (snap.exists) {
        _updateKhataCacheForCustomer(customerId, snap.value);
      }
    } catch (_) {
      // Best-effort: the cached figure stands until the next event.
    }
  }

  /// Cancel the khata child listeners (if any) without touching the
  /// cached balances. The cache itself is cleared by the caller when
  /// the namespace changes; plain dispose keeps it simple and drops
  /// everything with the service. The tombstone map is cleared here
  /// too: it is namespace-bound like the balance cache, and a stale
  /// set would wrongly exclude entries in the new namespace.
  void _cancelKhataCacheListeners() {
    _khataChildAdded?.cancel();
    _khataChildAdded = null;
    _khataChildChanged?.cancel();
    _khataChildChanged = null;
    _khataChildRemoved?.cancel();
    _khataChildRemoved = null;
    _khataTombstonesAdded?.cancel();
    _khataTombstonesAdded = null;
    _khataTombstonesChanged?.cancel();
    _khataTombstonesChanged = null;
    _khataTombstonesRemoved?.cancel();
    _khataTombstonesRemoved = null;
    _khataTombstoneCache.clear();
  }

  /// Recompute one customer's cached balance from that customer's entries.
  /// When the value actually moves, the customers list is re-emitted: it
  /// decorates from this cache, but no customers child event fires for a
  /// khata write, so without the refresh a fresh ledger entry never moves
  /// the displayed card balance until the customers node itself changes.
  /// The customer's tombstones are applied here, exactly as the detail
  /// stream applies them — list and detail now read the same balance
  /// (2026-12-10: Jamshed's card counted a tombstoned Rs. 250 PAYMENT
  /// the detail excluded, 26,770 vs 27,020).
  void _updateKhataCacheForCustomer(String? key, Object? entries) {
    if (key == null) return;
    final next = _clampedKhataBalance(
      entries,
      deletedKeys: _khataTombstoneCache[key],
    );
    if (_khataBalanceCache[key] != next) {
      _khataBalanceCache[key] = next;
      _customersCollectionInstance?.refresh();
    }
  }

  /// Ledger semantics: udhaar is what the customer owes. A customer who
  /// overpaid has a negative ledger value — it must never drag the
  /// shop-wide "total udhaar" figure below zero.
  double _clampedKhataBalance(
    Object? entries, {
    Set<String>? deletedKeys,
  }) {
    final bal = khataBalanceFromEntries(entries, deletedKeys: deletedKeys);
    return bal > 0 ? bal : 0.0;
  }

  /// Tombstone keys for one customer's deleted khata entries, best-effort:
  /// an unreadable tombstone node degrades to "no tombstones" (the
  /// recompute still runs) instead of failing the whole write.
  /// Bounded: a stalled read degrades the same way instead of hanging
  /// the save that is waiting on it.
  Future<Set<String>> _deletedKhataKeys(String customerId) async {
    try {
      final delSnap = await _database
          .ref(FirebasePaths.deletedKhataEntriesByCustomer(customerId))
          .get()
          .timeout(const Duration(seconds: 5));
      if (!delSnap.exists || delSnap.value is! Map) return <String>{};
      final keys = <String>{};
      (delSnap.value as Map).forEach((k, v) {
        if (v == true || v != null) keys.add(k.toString());
      });
      return keys;
    } catch (_) {
      return <String>{};
    }
  }

  /// Authoritative balance for one customer, read from the ledger AFTER
  /// a write — with a guard against the stale read that stranded real
  /// debt at 0 (2026-12-10: a Rs. 1 Items-mode udhaar landed in the
  /// ledger, then the post-write recompute's `get()` missed the
  /// just-written entry and persisted balance 0).
  ///
  /// Audit (v2.7.165): this ledger read is still an SDK `get()`, which
  /// can reflect a pending local copy — but every save-flow caller runs
  /// it only AFTER a REST-verified write, so the entry it must contain
  /// is server-confirmed by then and a read including it is correct;
  /// the mustContainKey + knownEntryDelta + floor guards cover a stale
  /// read missing it. The one residual is the tombstone read
  /// ([_deletedKhataKeys]): a pending local tombstone can exclude an
  /// entry the server still holds, persisting a low balance — the
  /// REST-based repair ([repairStoredKhataBalances]) raises it back
  /// from true server state on the next launch. The read stays SDK
  /// here deliberately: switching the hot save-path recompute to REST
  /// would add a second network round-trip to every khata save for no
  /// additional proof once the write itself is REST-verified.
  ///
  /// When [mustContainKey] names the entry just written and the first
  /// snapshot does not contain it, the read is retried once; if it is
  /// still missing, the balance is computed from the snapshot PLUS the
  /// known entry ([knownEntryDelta], +amount for a LOAN, −amount for a
  /// PAYMENT) and never below [floor] (the optimistic balance). A stale
  /// read must never overwrite a true balance with a lower one.
  /// Returns null when the ledger cannot be read at all.
  Future<double?> _authoritativeKhataBalance(
    String customerId, {
    String? mustContainKey,
    double? knownEntryDelta,
    double? floor,
  }) async {
    try {
      // The tombstone read and the ledger read are independent: start
      // both before awaiting either, so two serial round trips on
      // every khata save become one (v2.7.197 perf). Either failing
      // keeps the old behaviour — the tombstone read already returns
      // {} on failure, and a failed ledger read still yields null
      // from the outer catch.
      final ref = _database.ref(FirebasePaths.khataByCustomer(customerId));
      final deletedKeysFuture = _deletedKhataKeys(customerId);
      final snapFuture = ref.get().timeout(const Duration(seconds: 10));
      final deletedKeys = await deletedKeysFuture;
      var snap = await snapFuture;
      var value = snap.value;
      if (mustContainKey != null &&
          value is Map &&
          !ledgerContainsEntry(value, mustContainKey)) {
        // One bounded re-read: the first may have been served from a
        // stale replica / queued write. If it is still missing, the
        // guarded computation below adds the known entry instead of
        // persisting a balance that pretends it does not exist.
        try {
          snap = await ref.get().timeout(const Duration(seconds: 10));
          value = snap.value;
        } catch (_) {}
      }
      if (value == null || (value is Map && value.isEmpty)) {
        // No ledger at all: the known entry is the whole balance.
        if (knownEntryDelta != null) {
          final only = knownEntryDelta;
          return floor != null && only < floor ? floor : only;
        }
        return null;
      }
      return guardedKhataBalance(
        value,
        deletedKeys: deletedKeys,
        mustContainKey: mustContainKey,
        knownEntryDelta: knownEntryDelta,
        floor: floor,
      );
    } catch (_) {
      return null;
    }
  }

  /// Live connectivity check for write verification: `.info/connected`
  /// is maintained by the RTDB client itself, so a bounded `get()` on
  /// it returns the current state without a server round-trip. Falls
  /// back to the listener-tracked status when the read itself fails.
  Future<bool> _isConnectedNow() async {
    try {
      final snap = await _database
          .ref(FirebasePaths.connectionInfo)
          .get()
          .timeout(const Duration(seconds: 2));
      return snap.value as bool? ?? false;
    } catch (_) {
      return _currentStatus == ConnectionStatus.online;
    }
  }

  /// Verify one node exists on the server, by reference — the generic
  /// form of the khata entry verify below (v2.7.152, hardened v2.7.165):
  /// a write Future resolving is NOT proof the server has the write
  /// (2026-12-10 MQ case), so every write that reports success verifies
  /// this way. v2.7.165: the read is a REST GET ([RtdbRestReader]), not
  /// an SDK `get()` — with persistence on, an SDK `get()` can return
  /// the phone's own pending local write as if the server had it
  /// (2026-12-11: a fresh Sahib Khan Rs. 330 wasool showed "Khata
  /// entry saved" while the server had nothing — the verify's SDK
  /// `get()` read the pending copy back as "landed"). REST never
  /// touches the SDK cache, so a 200 holding the node proves the server
  /// has it and a 200 holding null proves it does not. Two bounded
  /// reads (~3s each, 1s apart): a read that finds the node confirms
  /// the landing; a read that cannot complete is unknown — never
  /// success. The `.info/connected` check is only a fast path now, not
  /// a trust anchor: a stale-true flag cannot fake a REST 200, and a
  /// stale-false flag only costs a retry. `online: true` in the decision
  /// is earned by the REST 200 itself — a live server round-trip.
  /// See [writeVerifyOutcome].
  Future<WriteVerifyOutcome> _verifyNodeOnServer(
    DatabaseReference ref,
  ) async {
    if (!await _isConnectedNow()) return WriteVerifyOutcome.unknown;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (!await _isConnectedNow()) {
          return WriteVerifyOutcome.unknown;
        }
      }
      final read = await _serverTruthReader.readJson(ref.path);
      if (!read.ok) continue; // Stalled/unreadable: one retry, then unknown.
      return writeVerifyOutcome(
        online: true,
        present: read.value != null,
      );
    }
    return WriteVerifyOutcome.unknown;
  }

  /// Verify a DELETE landed: the node must be GONE on a fresh server
  /// read. Mirror of [_verifyNodeOnServer] with the sense inverted —
  /// a read that still finds the node is notLanded, a read that cannot
  /// complete is unknown, never success. v2.7.165: REST, for the same
  /// reason — an SDK `get()` can return the pending local delete as
  /// "gone" while the server still holds the node.
  Future<WriteVerifyOutcome> _verifyNodeGoneOnServer(
    DatabaseReference ref,
  ) async {
    if (!await _isConnectedNow()) return WriteVerifyOutcome.unknown;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (!await _isConnectedNow()) {
          return WriteVerifyOutcome.unknown;
        }
      }
      final read = await _serverTruthReader.readJson(ref.path);
      if (!read.ok) continue; // Stalled/unreadable: one retry, then unknown.
      // REST 200 holding null: the server has nothing at the node.
      return read.value == null
          ? WriteVerifyOutcome.landed
          : WriteVerifyOutcome.notLanded;
    }
    return WriteVerifyOutcome.unknown;
  }

  /// Verify an EDIT landed: a fresh server read of the node must hold
  /// what was written, decided by [matches] (a pure row-match check —
  /// see write_verify.dart). Existence alone would prove nothing here:
  /// the pre-edit row would satisfy it too. A read that cannot complete
  /// is unknown, never success. v2.7.165: REST, for the same reason —
  /// an SDK `get()` can return the pending local edit as a "match"
  /// while the server still holds the old row.
  Future<WriteVerifyOutcome> _verifyNodeMatches(
    DatabaseReference ref,
    bool Function(dynamic value) matches,
  ) async {
    if (!await _isConnectedNow()) return WriteVerifyOutcome.unknown;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(seconds: 1));
        if (!await _isConnectedNow()) {
          return WriteVerifyOutcome.unknown;
        }
      }
      final read = await _serverTruthReader.readJson(ref.path);
      if (!read.ok) continue; // Stalled/unreadable: one retry, then unknown.
      if (read.value == null) {
        return WriteVerifyOutcome.notLanded;
      }
      return matches(read.value)
          ? WriteVerifyOutcome.landed
          : WriteVerifyOutcome.notLanded;
    }
    return WriteVerifyOutcome.unknown;
  }

  /// Verify one khata entry against the server by key, after the
  /// write. 2026-12-10 (MQ Rs. 60 wasool): the entry `set()` resolved
  /// and the app reported success, but the entry never reached the
  /// server — on reopen MQ was back at 6,903 with no wasool row. A
  /// write future resolving is NOT proof the server has the entry, so
  /// no khata save reports success until this says landed. v2.7.165:
  /// the read underneath is REST, so a pending local copy can no longer
  /// fake a landing (2026-12-11 fresh-entry case). Delegates to
  /// [_verifyNodeOnServer]; see [khataVerifyOutcome] for the pure
  /// decision.
  Future<KhataVerifyOutcome> _verifyKhataEntryOnServer(
    String customerId,
    String entryKey,
  ) async {
    final outcome = await _verifyNodeOnServer(
      _database.ref(FirebasePaths.khataEntry(customerId, entryKey)),
    );
    switch (outcome) {
      case WriteVerifyOutcome.landed:
        return KhataVerifyOutcome.landed;
      case WriteVerifyOutcome.notLanded:
        return KhataVerifyOutcome.notLanded;
      case WriteVerifyOutcome.unknown:
        return KhataVerifyOutcome.unknown;
    }
  }

  /// Move the in-memory khata balance cache — and the customer list
  /// that decorates from it — to the new balance NOW, so the card
  /// shows the entry at once. No server round-trip.
  ///
  /// v2.7.166: this used to also `update()` the stored balance on
  /// the server — one full round-trip per save — and the
  /// authoritative persist one step later wrote the SAME node and
  /// fields with the recomputed value. The server write was pure
  /// duplication: the list reads this cache (updated synchronously
  /// above), the detail reads the ledger stream, and nothing reads
  /// the stored field between the two writes. The server write now
  /// happens exactly once per save, in [_persistKhataBalance] —
  /// which callers feed with the optimistic value as fallback when
  /// the ledger cannot be re-read, so the failure case still lands
  /// the optimistic balance on the server exactly as before.
  /// ([skipCustomerWrite] is gone with the write: cache-only needs
  /// no skip — the cache holds quick ledgers too.)
  Future<void> _optimisticKhataBalance(
    String customerId,
    double newBalance,
  ) async {
    _khataBalanceCache[customerId] =
        newBalance > 0 ? newBalance : 0.0;
    _customersCollectionInstance?.refresh();
  }

  /// Persist an authoritatively recomputed balance for one customer:
  /// the stored field, the cache, and the displayed list move together.
  /// A null [balance] means the ledger could not be read — nothing is
  /// persisted, so a stale read can never overwrite a true balance.
  /// Callers that need the failure case to still land a balance pass
  /// the optimistic value as fallback instead of null (v2.7.166:
  /// the pre-.166 optimistic server write landed it in exactly that
  /// case — the fallback preserves the server state, it does not
  /// invent a new one).
  Future<void> _persistKhataBalance(
    String customerId,
    double? balance, {
    required bool skipCustomerWrite,
  }) async {
    if (balance == null) return;
    _khataBalanceCache[customerId] = balance > 0 ? balance : 0.0;
    _customersCollectionInstance?.refresh();
    if (!skipCustomerWrite) {
      try {
        await _database
            .ref('${FirebasePaths.customers}/$customerId')
            .update({
              'balance': balance,
              'updated_at': ServerValue.timestamp,
            })
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        // Best-effort: the cache already carries the right figure for
        // this session; the next ledger read repairs the stored field.
      }
    }
  }

  bool _khataRepairAttempted = false;

  /// One-shot self-heal for stored customer balances that drifted from
  /// their ledgers (2026-12-10: 18 customers stored 0 while their
  /// ledgers said they owed real money, after stale-read recomputes
  /// persisted 0 — and Jamshed stored 31,770 against a 27,020 ledger,
  /// +5,000 of old incremental drift). Reads every customers row +
  /// every ledger once, computes each ledger balance (tombstones
  /// excluded), and writes the computed balance wherever it differs —
  /// in BOTH directions. A lowering is only written from a fresh,
  /// online re-read of that customer's ledger that agrees with the
  /// bulk figure, so a stale bulk snapshot can never write a balance
  /// down; offline, lowerings are skipped and repaired on the next
  /// online session. Ledger entries are never touched. Returns the
  /// number of rows repaired; idempotent (a second run finds nothing
  /// to do). Best-effort: never throws.
  Future<int> repairStoredKhataBalances() async {
    int repaired = 0;
    try {
      // v2.7.165: these bulk reads are REST ([RtdbRestReader]), not SDK
      // `get()` — an SDK read can reflect a pending local write, so a
      // repair computed from it can "confirm" a balance that includes
      // an entry the server never got. Proven 2026-12-11: a fresh
      // Sahib Khan Rs. 330 wasool never landed, yet the post-save
      // recompute (SDK read) persisted a 0 stored balance against a
      // 330 ledger. With REST reads the repair sees true server state,
      // so it raises that 0 back to 330 on the next launch.
      // The three bulk reads are independent: start all three before
      // awaiting any, so three serial REST round trips on the launch
      // repair become one (v2.7.197 perf). readJson never throws — an
      // unreadable read reports ok:false — so the checks below behave
      // exactly as before.
      final customersFuture = _serverTruthReader.readJson(
        FirebasePaths.customers,
        timeout: const Duration(seconds: 10),
      );
      final khataFuture = _serverTruthReader.readJson(
        FirebasePaths.khata,
        timeout: const Duration(seconds: 10),
      );
      final deletedFuture = _serverTruthReader.readJson(
        FirebasePaths.deletedKhataEntries,
        timeout: const Duration(seconds: 10),
      );
      final customersRead = await customersFuture;
      final khataRead = await khataFuture;
      final deletedRead = await deletedFuture;
      if (!customersRead.ok || customersRead.value == null) return 0;
      if (!khataRead.ok || !deletedRead.ok) return 0;
      final customers = restBodyAsMap(customersRead.value);
      if (customers == null) return 0;
      final khata = restBodyAsMap(khataRead.value) ?? <String, dynamic>{};
      final deleted =
          restBodyAsMap(deletedRead.value) ?? <String, dynamic>{};
      for (final entry in customers.entries) {
        final key = entry.key.toString();
        final row = entry.value;
        if (row is! Map) continue;
        final storedRaw = row['balance'];
        final stored = storedRaw is num
            ? storedRaw.toDouble()
            : (double.tryParse(storedRaw?.toString() ?? '') ?? 0.0);
        final tombstones = <String>{};
        final delForCustomer = deleted[key];
        if (delForCustomer is Map) {
          delForCustomer.forEach((k, v) {
            if (v == true || v != null) tombstones.add(k.toString());
          });
        }
        final computed = khataBalanceFromEntries(
          khata[key],
          deletedKeys: tombstones,
        );
        if ((computed - stored).abs() < 0.01) continue;
        if (computed < stored) {
          // Lowering (2026-12-10: Jamshed stored 31,770 vs ledger
          // 27,020): only from a fresh, online re-read that agrees
          // with the bulk figure — a stale bulk snapshot must never
          // write a balance DOWN. Offline, the lowering waits for
          // the next online session; the raise path below still runs.
          if (!await _isConnectedNow()) continue;
          final fresh = await _freshKhataBalance(key);
          if (fresh == null || (fresh - computed).abs() > 0.01) continue;
        }
        try {
          await _database
              .ref('${FirebasePaths.customers}/$key')
              .update({
                'balance': computed,
                'updated_at': ServerValue.timestamp,
              })
              .timeout(const Duration(seconds: 10));
          _khataBalanceCache[key] =
              computed > 0 ? computed : 0.0;
          repaired++;
        } catch (_) {
          // One failed row must not block the rest.
        }
      }
      if (repaired > 0) _customersCollectionInstance?.refresh();
    } catch (_) {
      // Best-effort: the cache already shows ledger balances.
    }
    return repaired;
  }

  /// Fresh tombstone-aware ledger balance for one customer, from
  /// targeted reads (not the bulk snapshot): the lowering guard for
  /// [repairStoredKhataBalances]. A missing ledger is a 0 balance;
  /// null when either read fails, so a failed guard never authorises
  /// a lowering. v2.7.165: the ledger read is REST ([RtdbRestReader]),
  /// so a pending local entry cannot inflate the fresh figure — the
  /// bulk read is REST too, and the two must agree on server truth.
  /// The tombstone read stays an SDK `get()` ([_deletedKhataKeys]): a
  /// pending local tombstone can only make this figure LOWER, which
  /// blocks a lowering (fail-closed) and can never authorise a wrong
  /// one.
  Future<double?> _freshKhataBalance(String customerId) async {
    try {
      final read = await _serverTruthReader.readJson(
        FirebasePaths.khataByCustomer(customerId),
        timeout: const Duration(seconds: 10),
      );
      if (!read.ok) return null;
      if (read.value == null) return 0.0;
      final deletedKeys = await _deletedKhataKeys(customerId);
      return khataBalanceFromEntries(read.value, deletedKeys: deletedKeys);
    } catch (_) {
      return null;
    }
  }

  /// Fire-and-forget repair trigger: once per session, after the khata
  /// cache's initial load lands. Best-effort; never throws into startup.
  void _maybeRepairStoredKhataBalances() {
    if (_khataRepairAttempted) return;
    _khataRepairAttempted = true;
    unawaited(_repairStoredKhataBalancesIfDrifted());
  }

  /// v2.7.166: the full repair downloads the customers, khata and
  /// tombstone nodes over REST on EVERY launch, even when there is
  /// nothing to heal. Gate it behind the drift the SDK-side data
  /// already shows: the ledger balances are in [_khataBalanceCache]
  /// (warmed by the bulk load just before this runs) and the stored
  /// balances come from one cheap SDK read of the small, keepSynced
  /// customers node. No drift → no REST reads at all. Drift → the
  /// full REST repair, unchanged. A gate-read failure skips the
  /// repair this launch (the same outcome as a failed REST repair).
  /// Edge case, documented on [khataStoredBalancesDrifted]: a
  /// pending local write can make the SDK view agree while the
  /// server disagrees, delaying a heal by one launch — the repair
  /// is best-effort and reruns next launch.
  Future<void> _repairStoredKhataBalancesIfDrifted() async {
    try {
      final snap = await _database
          .ref(FirebasePaths.customers)
          .get()
          .timeout(const Duration(seconds: 5));
      if (!snap.exists || snap.value is! Map) return;
      final stored = <String, double>{};
      for (final entry in (snap.value as Map).entries) {
        final row = entry.value;
        if (row is! Map) continue;
        final raw = row['balance'];
        final value = raw is num
            ? raw.toDouble()
            : (double.tryParse(raw?.toString() ?? '') ?? 0.0);
        stored[entry.key.toString()] = value;
      }
      if (!khataStoredBalancesDrifted(
        stored: stored,
        ledger: _khataBalanceCache,
      )) {
        return;
      }
    } catch (_) {
      return;
    }
    await repairStoredKhataBalances();
  }

  // [demo] is the namespace these bindings address, NOT necessarily
  // the current flag: rebind turns the OLD namespace off before the
  // epoch flips, so the paths must be built explicitly via
  // FirebasePaths.inNamespace. The node names below intentionally
  // mirror the FirebasePaths getters (same literals); the getters are
  // the source of truth for call sites, this list only for sync setup.
  static const _offlineSyncedNodes = <String>[
    'products',
    'expenses',
    'customers',
    'vendors',
    'purchase_orders',
    'daily_closings',
    'daily_cash_adjustments',
  ];

  /// Automatically caches all records to local disk so app works 100% offline
  ///
  /// SALES WINDOW (why the sales lines differ): keepSynced(true) on the
  /// whole sales ref syncs the ENTIRE node in the background on every
  /// app start — on a fresh install that is the full-history download
  /// the 10 GB quota breach came from. Keys cannot fix this: mobile
  /// sales use ms-timestamp keys but desktop sales use SQLite integer
  /// ids ("1", "2", "10"), and RTDB orders keys lexicographically, so
  /// limitToLast by key returns a lexicographic mix, not the newest
  /// sales. The only chronological field shared by all writers is `ts`
  /// — which pre-backfill sales lack. So the window is gated behind
  /// SalesTsConfig.backfillComplete exactly like the scoped views: while
  /// the flag is false the full ref stays synced (no recent sale can be
  /// missed); once it flips, only the last 30 days stay synced and the
  /// full-ref sync is explicitly switched off. The window's lower bound
  /// is computed once per launch (see recentWindowStartMs). `customer_khata`
  /// stays on the full ref on purpose: it is one small node.
  ///
  /// Honest boundary: this stops the BACKGROUND full-node sync. The live
  /// full-history stream (transactions "All" list) still downloads the
  /// node on first attach while any screen listens to it — that goes
  /// away only when the last full-stream consumer moves to a scoped
  /// stream.
  void _applyOfflineSyncing(bool demo, bool enabled) {
    try {
      final path = (String node) => FirebasePaths.inNamespace(node, demo);
      if (SalesTsConfig.backfillComplete) {
        // Full-ref sync OFF first so the two do not overlap.
        _database.ref(path('sales')).keepSynced(false);
        // The scoped query is its own keepSynced binding: disabling must
        // switch it off too, or the old namespace keeps syncing.
        _database
            .ref(path('sales'))
            .orderByChild('ts')
            .startAt(recentWindowStartMs(days: SalesTsConfig.recentWindowDays))
            .keepSynced(enabled);
      } else {
        _database.ref(path('sales')).keepSynced(enabled);
      }
      for (final node in _offlineSyncedNodes) {
        _database.ref(path(node)).keepSynced(enabled);
      }
      _database.ref(path('customer_khata')).keepSynced(enabled);
    } catch (e) {
      print('keepSynced error: $e');
    }
  }

  /// Initialize connection status listener
  void _initializeConnectionListener() {
    final connectedRef = _database.ref(FirebasePaths.connectionInfo);
    connectedRef.onValue.listen((event) {
      final wasOnline = _currentStatus == ConnectionStatus.online;
      final isConnected = event.snapshot.value as bool? ?? false;
      _currentStatus = isConnected ? ConnectionStatus.online : ConnectionStatus.offline;
      if (isConnected) _lastOnlineAt = DateTime.now();
      if (!_connectionStatusController.isClosed) {
        _connectionStatusController.add(_currentStatus);
      }
      // Offline outbox (v2.7.178): the moment the connection is back,
      // send whatever was queued while offline — in order, same keys.
      if (isConnected && !wasOnline) {
        unawaited(flushOutbox());
      }
    });
  }

  /// Current connection status
  ConnectionStatus get currentStatus => _currentStatus;

  /// Get connection status stream (seeded with current state)
  Stream<ConnectionStatus> get connectionStatusStream async* {
    yield _currentStatus;
    yield* _connectionStatusController.stream;
  }

  // ------------------------------------------------------------------
  // Offline outbox (v2.7.178): pending is a real state, saved is
  // server proof.
  //
  // A write that cannot be server-verified because there is no
  // connection is stored durably (JSON file, survives force-close
  // and restart) instead of being lost with the red banner, and
  // flushed with its SAME key when the connection is back. The
  // flush re-issues through the normal verified write paths, so the
  // existing guard + REST verify decides whether it landed — a
  // queued SDK write flushing late can never double-add, because
  // every path is keyed (khata entry key, linked leg key, checkout
  // clientTxId). Pending entries are NEVER counted as saved money:
  // balances and totals are computed from server entries only; the
  // UI shows pending rows separately with a "Pending" mark.
  // ------------------------------------------------------------------

  final PendingOutboxStore _outboxStore = PendingOutboxStore();
  List<PendingWrite> _pendingOutbox = [];
  bool _outboxLoaded = false;
  bool _outboxFlushing = false;

  /// A flush was requested while one was running (e.g. a save failed
  /// verification mid-flush and queued a new item): the running flush
  /// holds a snapshot taken before the enqueue, so without this the
  /// new item would sit pending with no further trigger while the
  /// phone stays online. Set by the early return, consumed once at
  /// the end of the running flush.
  bool _outboxFlushRequested = false;

  /// Bumps on every outbox change (enqueue, flush, discard, retry).
  /// UI that merges pending rows (the khata detail sheet) listens
  /// to this and rebuilds; the service itself is not a ChangeNotifier.
  final ValueNotifier<int> outboxVersion = ValueNotifier<int>(0);

  /// Pending writes, oldest first. Read-only view of the in-memory
  /// list (which mirrors the durable file).
  List<PendingWrite> get pendingOutbox =>
      List<PendingWrite>.unmodifiable(_pendingOutbox);

  /// Pending writes for one customer (khata kinds + khata-method
  /// sales). Cash sales carry no customer and never appear here.
  List<PendingWrite> pendingForCustomer(String customerId) =>
      _pendingOutbox.where((p) => p.customerId == customerId).toList();

  /// Pending writes of one kind (v2.7.183): the expenses screen, the
  /// Daily Cash movements card, the vendor sheets and the closings
  /// log each merge their kind into their own list for display.
  /// Oldest first, like [pendingOutbox].
  List<PendingWrite> pendingForKind(PendingWriteKind kind) =>
      _pendingOutbox.where((p) => p.kind == kind).toList();

  /// Load the durable outbox from the previous session, then flush
  /// if already online. Best-effort: a corrupt file loads empty.
  Future<void> _initOutbox() async {
    _pendingOutbox = await _outboxStore.load();
    _outboxLoaded = true;
    _notifyOutboxChanged(persist: false);
    if (_pendingOutbox.isNotEmpty && !isOffline) {
      unawaited(flushOutbox());
    }
  }

  void _notifyOutboxChanged({bool persist = true}) {
    if (persist) unawaited(_outboxStore.save(_pendingOutbox));
    outboxVersion.value++;
  }

  /// Queue [item] durably (dedupe by key: a re-enqueue after a
  /// stalled first attempt keeps the original item, never a second
  /// row for the same write). Persists, notifies the UI, and — when
  /// online — tries to flush at once, so a write that vanished
  /// while online (the 2026-12-11 case) recovers without waiting
  /// for a reconnect. Returns the queued item (the existing one on
  /// a duplicate key).
  Future<PendingWrite> enqueuePendingWrite(PendingWrite item) async {
    final existing =
        _pendingOutbox.where((p) => p.key == item.key).firstOrNull;
    if (existing != null) return existing;
    _pendingOutbox = mergePendingWrites(_pendingOutbox, item);
    _notifyOutboxChanged();
    if (!isOffline) unawaited(flushOutbox());
    return item;
  }

  /// Drop the pending item with [key] (it landed through another
  /// path — a manual retry, or the flush itself). No-op when absent.
  /// Never throws: cleanup must never fail the operation it cleans
  /// up after — on v2.7.185 this `removeWhere` threw after a sale
  /// had landed and aborted `processMobileSale` before the khata
  /// leg, so khata bills saved as walk-in (v2.7.189 repair).
  void _removePendingByKey(String key) {
    if (removePendingWriteByKey(_pendingOutbox, key)) {
      _notifyOutboxChanged();
    }
  }

  /// Remove a pending write the user explicitly discards (a
  /// mistyped offline entry should not sit pending forever). The
  /// entry never lands; the caller confirms first.
  void discardPending(String key) {
    _removePendingByKey(key);
  }

  /// Flush the outbox, oldest first. One flush at a time; a flush
  /// already running returns without doing anything (the running
  /// one covers the same items). Each item is re-issued through its
  /// normal verified write path with its SAME key. A failed item
  /// stays pending with its attempts bumped; after two consecutive
  /// failures the loop stops (the connection is likely still down —
  /// the next reconnect retries). Items at the attempt cap are
  /// skipped by the automatic flush (a manual [retryPending] resets
  /// them). Returns how many landed and how many are still pending.
  Future<({int sent, int stillPending})> flushOutbox(
      {String? onlyKey}) async {
    if (_outboxFlushing || !_outboxLoaded) {
      // A flush already running covers the same items — but a new
      // item queued mid-flush is NOT in its snapshot, so remember
      // to run once more when it finishes (see _outboxFlushRequested).
      if (_outboxFlushing) _outboxFlushRequested = true;
      return (sent: 0, stillPending: _pendingOutbox.length);
    }
    if (isOffline) {
      return (sent: 0, stillPending: _pendingOutbox.length);
    }
    _outboxFlushing = true;
    var sent = 0;
    var consecutiveFailures = 0;
    try {
      final items = _pendingOutbox
          .where((p) => onlyKey == null || p.key == onlyKey)
          .toList()
        ..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
      for (final item in items) {
        if (isOffline) break;
        // Poison guard: an item that failed 5 automatic attempts is
        // left alone until the user retries it by hand.
        if (onlyKey == null &&
            item.attempts >= PendingOutboxStore.maxAttempts) {
          continue;
        }
        // The user may have discarded this item while an earlier
        // item was flushing — never send a discarded write.
        if (!_pendingOutbox.any((p) => p.key == item.key)) continue;
        // Server verdict (v2.7.205): one read decides three ways.
        // Landed — the server already holds this item's own record
        // (same id, same amount), so only its outbox removal was
        // lost: clear it as confirmed, even when send-anyway was
        // tapped, so it can never double-write. Duplicate — the
        // multi-device check (v2.7.178): another device may have
        // entered the same entry while this phone was offline; a
        // hit flags the item and the loop moves on — NOT sent, NOT
        // dropped, NOT a connection failure. Clear — send normally;
        // an old flag clears when its lookalike is gone.
        final verdict = await _flushServerVerdict(item);
        if (verdict.landed) {
          _removePendingByKey(item.key);
          sent++;
          consecutiveFailures = 0;
          continue;
        }
        if (!item.duplicateAllowed) {
          final hit = verdict.hit;
          if (hit != null) {
            final index =
                _pendingOutbox.indexWhere((p) => p.key == item.key);
            if (index >= 0) {
              _pendingOutbox[index] = item.copyWith(
                duplicateSuspected: true,
                duplicateDetail: hit.describe(),
              );
            }
            _notifyOutboxChanged();
            consecutiveFailures = 0;
            continue;
          }
          if (item.duplicateSuspected) {
            final index =
                _pendingOutbox.indexWhere((p) => p.key == item.key);
            if (index >= 0) {
              _pendingOutbox[index] = item.copyWith(
                duplicateSuspected: false,
                duplicateDetail: null,
              );
            }
            _notifyOutboxChanged();
          }
        }
        if (!_pendingOutbox.any((p) => p.key == item.key)) continue;
        final ok = await _flushOne(item);
        if (ok) {
          sent++;
          consecutiveFailures = 0;
        } else {
          consecutiveFailures++;
          if (consecutiveFailures >= 2) break;
        }
      }
    } finally {
      _outboxFlushing = false;
      // A flush was requested while this one ran: run once more so
      // the items queued mid-flush get their turn. Bounded: the flag
      // is only set by a NEW request during a pass, never by a pass
      // itself.
      if (_outboxFlushRequested && !isOffline) {
        _outboxFlushRequested = false;
        unawaited(flushOutbox());
      }
    }
    return (sent: sent, stillPending: _pendingOutbox.length);
  }

  /// Retry one pending item now (the detail sheet's per-row Retry).
  /// Resets the attempt cap so a poison-guarded item can go again.
  /// Returns how many landed and how many are still pending, like
  /// [flushOutbox].
  Future<({int sent, int stillPending})> retryPending(String key) async {
    final index = _pendingOutbox.indexWhere((p) => p.key == key);
    if (index < 0) return (sent: 0, stillPending: _pendingOutbox.length);
    _pendingOutbox[index] = _pendingOutbox[index].copyWith(attempts: 0);
    _notifyOutboxChanged();
    return flushOutbox(onlyKey: key);
  }

  /// The user's "send anyway" for a duplicate-flagged item: the
  /// entry is a genuine repeat (two Rs. 500 loans to the same person
  /// on the same day do happen). Marks the item allowed and flushes
  /// just it, with its ORIGINAL key — the send is still once, and the
  /// write path's own server verify still applies.
  Future<({int sent, int stillPending})> sendPendingAnyway(String key) async {
    final index = _pendingOutbox.indexWhere((p) => p.key == key);
    if (index < 0) return (sent: 0, stillPending: _pendingOutbox.length);
    _pendingOutbox[index] =
        _pendingOutbox[index].copyWith(duplicateAllowed: true);
    _notifyOutboxChanged();
    return flushOutbox(onlyKey: key);
  }

  /// Server verdict for one flush item (v2.7.178 duplicate read;
  /// v2.7.205 landed clear): reads the server node that would hold
  /// a matching record (REST, never the SDK cache — the SDK can
  /// return this phone's own queued copy) and decides landed
  /// ([pendingItemAlreadyOnServer]: the item's own record is
  /// already there, so the flush clears it as confirmed),
  /// duplicate ([findPendingFlushDuplicate] for khata/sale,
  /// [findPendingFlushDuplicateForNode] for the rest), or clear.
  /// An unreadable server is clear (fail-open: it must never block
  /// the flush; the write then verifies normally and its own guard
  /// still protects it). Non-khata sales skip the read entirely.
  /// For vendor kinds the PO is resolved to its child key first
  /// (key lookup only) and the PO itself is read by REST, so a
  /// locally-queued transaction can never pose as a landed row.
  Future<({bool landed, DuplicateHit? hit})> _flushServerVerdict(
      PendingWrite item) async {
    const clear = (landed: false, hit: null);
    try {
      switch (item.kind) {
        case PendingWriteKind.khataMoney:
        case PendingWriteKind.khataSaleLeg:
          if (item.customerId.isEmpty) return clear;
          final read = await _serverTruthReader.readJson(
            FirebasePaths.khataByCustomer(item.customerId),
            timeout: const Duration(seconds: 10),
          );
          if (!read.ok || read.value == null) return clear;
          final deletedKeys = await _deletedKhataKeys(item.customerId);
          final rows = customerKhataEntriesFromData(read.value, deletedKeys);
          return (landed: false, hit: findPendingFlushDuplicate(item, rows));
        case PendingWriteKind.sale:
          final method = item.payload['paymentMethod']?.toString() ?? '';
          if (!isKhataPaymentMethod(method)) return clear;
          if (item.customerId.isEmpty) return clear;
          final saleRead = await _serverTruthReader.readJson(
            FirebasePaths.khataByCustomer(item.customerId),
            timeout: const Duration(seconds: 10),
          );
          if (!saleRead.ok || saleRead.value == null) return clear;
          final saleDeletedKeys = await _deletedKhataKeys(item.customerId);
          final saleRows =
              customerKhataEntriesFromData(saleRead.value, saleDeletedKeys);
          return (
            landed: false,
            hit: findPendingFlushDuplicate(item, saleRows)
          );
        case PendingWriteKind.expense:
          final expenseRead = await _serverTruthReader.readJson(
            FirebasePaths.expenses,
            timeout: const Duration(seconds: 10),
          );
          if (!expenseRead.ok || expenseRead.value == null) return clear;
          if (pendingItemAlreadyOnServer(item, expenseRead.value)) {
            return (landed: true, hit: null);
          }
          return (
            landed: false,
            hit: findPendingFlushDuplicateForNode(item, expenseRead.value)
          );
        case PendingWriteKind.cashMovement:
          final cashRead = await _serverTruthReader.readJson(
            FirebasePaths.cashMovements,
            timeout: const Duration(seconds: 10),
          );
          if (!cashRead.ok || cashRead.value == null) return clear;
          if (pendingItemAlreadyOnServer(item, cashRead.value)) {
            return (landed: true, hit: null);
          }
          return (
            landed: false,
            hit: findPendingFlushDuplicateForNode(item, cashRead.value)
          );
        case PendingWriteKind.vendorBill:
        case PendingWriteKind.vendorPayment:
        case PendingWriteKind.vendorPo:
          final poId = item.payload['poId']?.toString() ?? '';
          if (poId.isEmpty) return clear;
          final poRef = await _resolvePoRef(
            poId,
            deadline: DateTime.now().add(const Duration(seconds: 10)),
          );
          final poRead = await _serverTruthReader.readJson(
            poRef.path,
            timeout: const Duration(seconds: 10),
          );
          if (!poRead.ok || poRead.value == null) return clear;
          if (pendingItemAlreadyOnServer(item, poRead.value)) {
            return (landed: true, hit: null);
          }
          return (
            landed: false,
            hit: findPendingFlushDuplicateForNode(item, poRead.value)
          );
        case PendingWriteKind.dailyClosing:
          final closingRead = await _serverTruthReader.readJson(
            FirebasePaths.dailyClosings,
            timeout: const Duration(seconds: 10),
          );
          if (!closingRead.ok || closingRead.value == null) return clear;
          if (pendingItemAlreadyOnServer(item, closingRead.value)) {
            return (landed: true, hit: null);
          }
          return (
            landed: false,
            hit: findPendingFlushDuplicateForNode(item, closingRead.value)
          );
        case PendingWriteKind.countedPile:
          // Same closing id + same value is idempotent by nature;
          // no duplicate check.
          return clear;
      }
    } catch (_) {
      return clear;
    }
  }

  void _bumpPendingAttempts(PendingWrite item) {
    final index = _pendingOutbox.indexWhere((p) => p.key == item.key);
    if (index < 0) return;
    _pendingOutbox[index] =
        _pendingOutbox[index].copyWith(attempts: item.attempts + 1);
    _notifyOutboxChanged();
  }

  /// Key of an already-pending leg for [saleId], if any: a retry of
  /// a sale whose leg is queued must re-issue with THAT key, never
  /// mint fresh — otherwise two pending legs queue for one sale and
  /// two flushes could write it twice under two keys.
  String? _pendingLegKeyFor(String saleId) => _pendingOutbox
      .where((p) =>
          p.kind == PendingWriteKind.khataSaleLeg &&
          p.payload['saleId']?.toString() == saleId)
      .firstOrNull
      ?.key;

  /// Re-issue one pending write through its normal verified path.
  /// True when it landed (the item is removed); false when it stays
  /// pending (attempts bumped). Never throws: a flush failure is
  /// data, not a crash.
  Future<bool> _flushOne(PendingWrite item) async {
    try {
      switch (item.kind) {
        case PendingWriteKind.khataMoney:
          final p = item.payload;
          await recordKhataTransaction(
            customerId: p['customerId']?.toString() ?? item.customerId,
            customerName: p['customerName']?.toString() ?? item.customerName,
            currentBalance: await _flushKhataBase(item),
            amount: (p['amount'] is num)
                ? (p['amount'] as num).toDouble()
                : item.amount,
            type: p['type']?.toString() ?? item.type,
            paymentMethod: p['paymentMethod']?.toString() ?? 'Cash',
            notes: p['notes']?.toString(),
            entryDate: p['entryDateIso'] != null
                ? DateTime.tryParse(p['entryDateIso'].toString())
                : null,
            wasoolFor: p['wasoolFor']?.toString(),
            entryKey: item.key,
          );
          // recordKhataTransaction clears the item on success too;
          // this covers it by the outbox key in any case.
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.khataSaleLeg:
          final sale = _saleFromPendingPayload(item.payload);
          if (sale == null) {
            // Corrupt payload (cannot happen from our own builder,
            // but the file is user data): count it toward the cap so
            // it stops being retried on every reconnect.
            _bumpPendingAttempts(item);
            return false;
          }
          final leg = await _recordKhataSaleEntry(
            sale: sale,
            customerId: item.customerId,
            customerName:
                item.payload['customerName']?.toString() ?? item.customerName,
            khataNotes: item.payload['khataNotes']?.toString(),
            // The flush re-issues with the pending item's OWN key:
            // minting fresh here would leave the item uncleared and
            // let a later flush write the leg again under a new key.
            entryKey: item.key,
          );
          if (leg.error == null && !leg.unconfirmed) {
            _removePendingByKey(item.key);
            return true;
          }
          _bumpPendingAttempts(item);
          return false;
        case PendingWriteKind.sale:
          final p = item.payload;
          // Batch-paste bill (v2.7.208): re-run its own writer so
          // the deterministic claim, the customer stamp and the
          // repair's no-second-ledger-entry rule all hold on flush.
          if (p['batchEntryKey'] != null) {
            await recordBatchKhataUdhaarBill(
              customerId: p['customerId']?.toString() ?? item.customerId,
              customerName:
                  p['customerName']?.toString() ?? item.customerName,
              amount: _toDouble(p['total']),
              timestampIso:
                  p['timestampIso']?.toString() ?? item.timestampIso,
              entryKey: p['batchEntryKey'].toString(),
              createLedgerEntry: p['createLedgerEntry'] != false,
              note: p['batchNote']?.toString(),
            );
            _removePendingByKey(item.key);
            return true;
          }
          final result = await processMobileSale(
            items: _saleItemsFromPendingPayload(p),
            subtotal: _toDouble(p['subtotal']),
            discount: _toDouble(p['discount']),
            tax: _toDouble(p['tax']),
            total: _toDouble(p['total']),
            paymentMethod: p['paymentMethod']?.toString() ?? 'Cash',
            amountTendered: _toDouble(p['amountTendered']),
            changeGiven: _toDouble(p['changeGiven']),
            cashierName: p['cashierName']?.toString(),
            customerId: p['customerId']?.toString(),
            customerName: p['customerName']?.toString(),
            customerPhone: p['customerPhone']?.toString(),
            khataNotes: p['khataNotes']?.toString(),
            entryDate: p['entryDateIso'] != null
                ? DateTime.tryParse(p['entryDateIso'].toString())
                : null,
            clientTxId: p['clientTxId']?.toString(),
          );
          // The sale landed (processMobileSale only returns normally
          // then) — the sale item is done by its outbox key, which
          // is the attempt id, NOT the fresh sale id minted inside
          // the re-run (a null-txId retry mints a new sale id, so
          // removing by the re-run's key would miss it). A pending
          // leg is its own outbox item already; a plain leg failure
          // is a server refusal, reported at save time, not a flush
          // concern.
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.expense:
          final ep = item.payload;
          await addExpense(
            amount: (ep['amount'] is num)
                ? (ep['amount'] as num).toDouble()
                : item.amount,
            description: ep['description']?.toString() ?? '',
            category: ep['category']?.toString() ?? 'Others',
            loggedBy: ep['loggedBy']?.toString() ?? 'Mobile Admin',
            paymentMethod: ep['paymentMethod']?.toString() ?? 'Cash',
            expenseId: ep['expenseId']?.toString() ?? item.key,
          );
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.cashMovement:
          final cp = item.payload;
          final cashKind = tryParseCashMovementKind(
                  cp['kind']?.toString() ?? '') ??
              CashMovementKind.deposit;
          await addCashMovement(
            day: cp['dayIso'] != null
                ? DateTime.tryParse(cp['dayIso'].toString()) ??
                    DateTime.now()
                : DateTime.now(),
            kind: cashKind,
            sourcePool: cp['sourcePool']?.toString() ?? 'cash',
            amount: (cp['amount'] is num)
                ? (cp['amount'] as num).toDouble()
                : item.amount,
            note: cp['note']?.toString() ?? '',
            cashSource: cp['cashSource']?.toString(),
            movementId: cp['movementId']?.toString() ?? item.key,
          );
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.vendorBill:
          final vp = item.payload;
          await addVendorOrderEntry(
            poId: vp['poId']?.toString() ?? '',
            amount: (vp['amount'] is num)
                ? (vp['amount'] as num).toDouble()
                : item.amount,
            notes: vp['notes']?.toString(),
            billUrl: vp['billUrl']?.toString(),
            entryDate: vp['entryDateIso'] != null
                ? DateTime.tryParse(vp['entryDateIso'].toString())
                : null,
            entryId: (vp['entryId'] is num)
                ? (vp['entryId'] as num).toInt()
                : int.tryParse(vp['entryId']?.toString() ?? ''),
            createdAt: DateTime.tryParse(
                  vp['createdAtIso']?.toString() ?? '',
                ) ??
                DateTime.fromMillisecondsSinceEpoch(item.createdAtMs),
          );
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.vendorPayment:
          final vpp = item.payload;
          await recordVendorPayment(
            poId: vpp['poId']?.toString() ?? '',
            vendorId: (vpp['vendorId'] is num)
                ? (vpp['vendorId'] as num).toInt()
                : (int.tryParse(vpp['vendorId']?.toString() ?? '') ?? 0),
            amount: (vpp['amount'] is num)
                ? (vpp['amount'] as num).toDouble()
                : item.amount,
            paymentMethod: vpp['paymentMethod']?.toString() ?? 'Cash',
            notes: vpp['notes']?.toString(),
            receiptUrl: vpp['receiptUrl']?.toString(),
            entryDate: vpp['entryDateIso'] != null
                ? DateTime.tryParse(vpp['entryDateIso'].toString())
                : null,
            paymentId: (vpp['paymentId'] is num)
                ? (vpp['paymentId'] as num).toInt()
                : int.tryParse(vpp['paymentId']?.toString() ?? ''),
            createdAt: DateTime.tryParse(
                  vpp['createdAtIso']?.toString() ?? '',
                ) ??
                DateTime.fromMillisecondsSinceEpoch(item.createdAtMs),
          );
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.vendorPo:
          final vpo = item.payload;
          await saveVendorPurchaseOrder(
            vendorId: (vpo['vendorId'] is num)
                ? (vpo['vendorId'] as num).toInt()
                : (int.tryParse(vpo['vendorId']?.toString() ?? '')),
            vendorName: vpo['vendorName']?.toString() ?? '',
            contactPerson: vpo['contactPerson']?.toString(),
            phone: vpo['phone']?.toString(),
            email: vpo['email']?.toString(),
            totalAmount: (vpo['totalAmount'] is num)
                ? (vpo['totalAmount'] as num).toDouble()
                : item.amount,
            paidAmount: _toDouble(vpo['paidAmount']),
            status: vpo['status']?.toString(),
            paymentStatus: vpo['paymentStatus']?.toString() ?? 'Unpaid',
            notes: vpo['notes']?.toString(),
            billUrl: vpo['billUrl']?.toString(),
            items: vpo['items'] is List
                ? List<dynamic>.from(vpo['items'] as List)
                : null,
            payments: vpo['payments'] is List
                ? List<dynamic>.from(vpo['payments'] as List)
                : null,
            orderEntries: vpo['orderEntries'] is List
                ? List<dynamic>.from(vpo['orderEntries'] as List)
                : null,
            entryDate: vpo['entryDateIso'] != null
                ? DateTime.tryParse(vpo['entryDateIso'].toString())
                : null,
            entryId: (vpo['entryId'] is num)
                ? (vpo['entryId'] as num).toInt()
                : int.tryParse(vpo['entryId']?.toString() ?? ''),
            createdAt: DateTime.tryParse(
                  vpo['createdAtIso']?.toString() ?? '',
                ) ??
                DateTime.fromMillisecondsSinceEpoch(item.createdAtMs),
          );
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.dailyClosing:
          final dp = item.payload;
          await saveDailyClosing(
            id: dp['closingId']?.toString() ?? item.key,
            date: dp['dateIso'] != null
                ? DateTime.tryParse(dp['dateIso'].toString()) ??
                    DateTime.now()
                : DateTime.now(),
            total: (dp['total'] is num)
                ? (dp['total'] as num).toDouble()
                : item.amount,
            cashAmount: _toDouble(dp['cashAmount']),
            onlineAmount: _toDouble(dp['onlineAmount']),
            notes: dp['notes']?.toString(),
            loggedBy: dp['loggedBy']?.toString() ?? 'Admin',
          );
          _removePendingByKey(item.key);
          return true;
        case PendingWriteKind.countedPile:
          final pp = item.payload;
          await saveCountedPile(
            closingId: pp['closingId']?.toString() ?? '',
            amount: (pp['amount'] is num)
                ? (pp['amount'] as num).toDouble()
                : item.amount,
          );
          _removePendingByKey(item.key);
          return true;
      }
    } on PendingWriteException {
      // The re-issued write went pending again (still no usable
      // connection): bump attempts and stay queued.
      _bumpPendingAttempts(item);
      return false;
    } catch (_) {
      _bumpPendingAttempts(item);
      return false;
    }
  }

  /// Fresh balance base for a flushed khata entry: the live cache
  /// first, then one bounded stored-balance read, then the value
  /// recorded when the entry was queued. The authoritative recompute
  /// inside recordKhataTransaction still decides from the ledger.
  Future<double> _flushKhataBase(PendingWrite item) async {
    final cached = _khataBalanceCache[item.customerId];
    if (cached != null) return cached;
    final stored = await _storedKhataBalance(item.customerId);
    if (stored != null) return stored;
    final payload = item.payload['currentBalance'];
    if (payload is num) return payload.toDouble();
    return 0;
  }

  Sale? _saleFromPendingPayload(Map<String, dynamic> payload) {
    try {
      final saleRaw = payload['sale'];
      final saleId = payload['saleId']?.toString() ??
          (saleRaw is Map ? saleRaw['id']?.toString() : null) ??
          '';
      if (saleRaw is! Map || saleId.isEmpty) return null;
      return Sale.fromJson(saleId, Map<dynamic, dynamic>.from(saleRaw));
    } catch (_) {
      return null;
    }
  }

  List<SaleItem> _saleItemsFromPendingPayload(Map<String, dynamic> p) {
    final raw = p['items'];
    if (raw is! List) return const <SaleItem>[];
    final items = <SaleItem>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      try {
        items.add(SaleItem.fromJson(Map<dynamic, dynamic>.from(entry)));
      } catch (_) {}
    }
    return items;
  }

  static double _toDouble(dynamic value) =>
      value is num ? value.toDouble() : 0.0;

  /// Enqueue a Money-mode pending item and return it (the queued
  /// item — the existing one on a duplicate key). Thin wrapper over
  /// [enqueuePendingWrite] so the three pending paths in
  /// [recordKhataTransaction] share one call shape.
  Future<PendingWrite> _enqueueKhataMoneyPending({
    required String customerId,
    required String customerName,
    required double currentBalance,
    required double amount,
    required String type,
    required String paymentMethod,
    String? notes,
    DateTime? entryDate,
    String? wasoolFor,
    required String entryKey,
    required Map<String, dynamic> entryJson,
  }) =>
      enqueuePendingWrite(_khataMoneyPending(
        customerId: customerId,
        customerName: customerName,
        currentBalance: currentBalance,
        amount: amount,
        type: type,
        paymentMethod: paymentMethod,
        notes: notes,
        entryDate: entryDate,
        wasoolFor: wasoolFor,
        entryKey: entryKey,
        entryJson: entryJson,
      ));

  /// Build the pending item for a Money-mode khata entry that could
  /// not be server-verified. The entry JSON rides in the payload so
  /// the detail sheet can show the pending row exactly as it will
  /// land (same key, same book date, same method).
  PendingWrite _khataMoneyPending({
    required String customerId,
    required String customerName,
    required double currentBalance,
    required double amount,
    required String type,
    required String paymentMethod,
    String? notes,
    DateTime? entryDate,
    String? wasoolFor,
    required String entryKey,
    required Map<String, dynamic> entryJson,
  }) {
    return PendingWrite(
      key: entryKey,
      kind: PendingWriteKind.khataMoney,
      customerId: customerId,
      customerName: customerName,
      amount: amount,
      type: type,
      timestampIso: entryJson['timestamp']?.toString() ??
          DateTime.now().toIso8601String(),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: {
        'customerId': customerId,
        'customerName': customerName,
        'currentBalance': currentBalance,
        'amount': amount,
        'type': type,
        'paymentMethod': paymentMethod,
        'notes': notes,
        'entryDateIso': entryDate?.toIso8601String(),
        'wasoolFor': wasoolFor,
        'entryKey': entryKey,
        'entryJson': entryJson,
        'ledgerRow': {
          ...entryJson,
          'key': entryKey,
        },
      },
    );
  }

  /// Build the pending item for a khata sale leg that could not be
  /// server-verified. The sale JSON rides in the payload so the
  /// flush can re-run the leg with the same sale.
  PendingWrite _khataLegPending({
    required Sale sale,
    required String customerId,
    String? customerName,
    String? khataNotes,
    required String entryKey,
  }) {
    final notes =
        'Mobile POS Checkout: ${sale.items?.map((i) => '${i.quantity}x ${i.productName}').join(', ') ?? ''}${khataNotes != null && khataNotes.isNotEmpty ? ' — $khataNotes' : ''}';
    return PendingWrite(
      key: entryKey,
      kind: PendingWriteKind.khataSaleLeg,
      customerId: customerId,
      customerName: customerName ?? '',
      amount: sale.total,
      type: 'LOAN',
      timestampIso: sale.timestamp,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: {
        'sale': sale.toJson(),
        'saleId': sale.id,
        'customerId': customerId,
        'customerName': customerName,
        'khataNotes': khataNotes,
        'ledgerRow': khataSaleEntryJson(
          entryKey: entryKey,
          saleId: sale.id,
          customerId: customerId,
          amount: sale.total,
          notes: notes,
          timestamp: sale.timestamp,
          createdAt: DateTime.now().toIso8601String(),
          customerName: customerName,
        ),
      },
    );
  }

  /// Build the pending item for a whole sale that could not be
  /// server-verified. The key is the checkout-attempt id when the
  /// caller passed one (the idempotency token), else the sale id.
  PendingWrite _salePending({
    required String saleId,
    required String? clientTxId,
    required List<SaleItem> items,
    required double subtotal,
    required double discount,
    required double tax,
    required double total,
    required String paymentMethod,
    required double amountTendered,
    required double changeGiven,
    String? cashierName,
    String? customerId,
    String? customerName,
    String? customerPhone,
    String? khataNotes,
    DateTime? entryDate,
    required String timestampIso,
    // Batch-paste bill (v2.7.208): the ledger entry key this bill
    // belongs to, and whether landing it must also write the
    // ledger leg (fresh paste) or not (repair — the entry already
    // stands, so no display ledger row either: a pending-inclusive
    // balance must never count the debt twice).
    String? batchEntryKey,
    bool createLedgerEntry = true,
    String? batchNote,
  }) {
    final key = (clientTxId != null && clientTxId.isNotEmpty)
        ? clientTxId
        : saleId;
    Map<String, dynamic>? ledgerRow;
    if (createLedgerEntry &&
        isKhataPaymentMethod(paymentMethod) &&
        customerId != null &&
        customerId.isNotEmpty) {
      // Display-only row for the khata leg this sale will create
      // when it lands. It carries NO id/sync_id: the leg key is
      // minted when the flush actually runs the leg helper, so a
      // key stamped here would be a fake. toLedgerRow() sets the
      // row's key to this pending item's key (the clientTxId).
      final isQuick = QuickKhata.isQuickKey(customerId);
      ledgerRow = {
        'type': 'LOAN',
        'amount': total,
        'payment_method': 'Khata Bill #$saleId',
        'notes': 'Mobile POS Checkout: '
            '${items.map((i) => '${i.quantity}x ${i.productName}').join(', ')}'
            '${khataNotes != null && khataNotes.isNotEmpty ? ' — $khataNotes' : ''}',
        'timestamp': timestampIso,
        'created_at': DateTime.now().toIso8601String(),
        if (isQuick) 'quick': true,
        if (isQuick && QuickKhata.isUsableQuickName(customerName))
          'quick_name': customerName,
      };
    }
    return PendingWrite(
      key: key,
      kind: PendingWriteKind.sale,
      customerId: customerId ?? '',
      customerName: customerName ?? '',
      amount: total,
      type: 'LOAN',
      timestampIso: timestampIso,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: {
        'saleId': saleId,
        'clientTxId': clientTxId,
        'items': items.map((i) => i.toJson()).toList(),
        'subtotal': subtotal,
        'discount': discount,
        'tax': tax,
        'total': total,
        'paymentMethod': paymentMethod,
        'amountTendered': amountTendered,
        'changeGiven': changeGiven,
        'cashierName': cashierName,
        'customerId': customerId,
        'customerName': customerName,
        'customerPhone': customerPhone,
        'khataNotes': khataNotes,
        'entryDateIso': entryDate?.toIso8601String(),
        'timestampIso': timestampIso,
        if (batchEntryKey != null) 'batchEntryKey': batchEntryKey,
        if (batchEntryKey != null) 'createLedgerEntry': createLedgerEntry,
        if (batchNote != null) 'batchNote': batchNote,
        if (ledgerRow != null) 'ledgerRow': ledgerRow,
      },
    );
  }

  /// Build the pending item for an expense that could not be
  /// server-verified (v2.7.183). The key is 'expense_<expenseId>';
  /// the display row is the stored row shape, so the expenses list
  /// shows exactly what will land.
  PendingWrite _expensePending({
    required String expenseId,
    required double amount,
    required String description,
    required String category,
    required String loggedBy,
    required String paymentMethod,
    required String timestampIso,
  }) {
    return PendingWrite(
      key: 'expense_$expenseId',
      kind: PendingWriteKind.expense,
      customerId: '',
      customerName: '',
      amount: amount,
      type: 'EXPENSE',
      timestampIso: timestampIso,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: {
        'expenseId': expenseId,
        'amount': amount,
        'description': description,
        'category': category,
        'loggedBy': loggedBy,
        'paymentMethod': paymentMethod,
        'displayRow': {
          'id': int.tryParse(expenseId) ?? expenseId,
          'amount': amount,
          'description': description,
          'category': category,
          'logged_by': loggedBy,
          'timestamp': timestampIso,
          'payment_method': paymentMethod,
        },
      },
    );
  }

  /// Build the pending item for a cash movement that could not be
  /// server-verified (v2.7.183). The key is 'cash_<movementId>'.
  PendingWrite _cashMovementPending({
    required String movementId,
    required CashMovementKind kind,
    required String sourcePool,
    required double amount,
    required String note,
    String? cashSource,
    required String timestampIso,
    required DateTime day,
  }) {
    return PendingWrite(
      key: 'cash_$movementId',
      kind: PendingWriteKind.cashMovement,
      customerId: '',
      customerName: '',
      amount: amount,
      type: kind.name,
      timestampIso: timestampIso,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: {
        'movementId': movementId,
        'kind': kind.name,
        'sourcePool': sourcePool,
        'amount': amount,
        'note': note,
        'cashSource': cashSource,
        'dayIso': DateTime(day.year, day.month, day.day).toIso8601String(),
        'displayRow': {
          'id': movementId,
          'kind': kind.name,
          'source_pool': sourcePool,
          'amount': amount,
          'note': note,
          'timestamp': timestampIso,
          if (cashSource != null) 'cash_source': cashSource,
        },
      },
    );
  }

  /// Build the pending item for a vendor bill (addVendorOrderEntry)
  /// that could not be server-verified (v2.7.183). The key is
  /// 'vendor_bill_<entryId>'.
  PendingWrite _vendorBillPending({
    required String poId,
    required String vendorName,
    required int entryId,
    required double amount,
    String? notes,
    String? billUrl,
    DateTime? entryDate,
    required String stampIso,
    required String createdAtIso,
  }) {
    return PendingWrite(
      key: 'vendor_bill_$entryId',
      kind: PendingWriteKind.vendorBill,
      customerId: '',
      customerName: vendorName,
      amount: amount,
      type: 'BILL',
      timestampIso: stampIso,
      createdAtMs:
          DateTime.tryParse(createdAtIso)?.millisecondsSinceEpoch ??
              DateTime.now().millisecondsSinceEpoch,
      payload: {
        'poId': poId,
        'entryId': entryId,
        'amount': amount,
        'notes': notes,
        'billUrl': billUrl,
        'entryDateIso': entryDate?.toIso8601String(),
        'createdAtIso': createdAtIso,
        'poLabel': 'PO #$poId',
        'displayRow': {
          'id': entryId,
          'po_id': int.tryParse(poId) ?? poId,
          'amount': amount,
          'notes': notes ?? 'Purchase order delivery / bill',
          if (billUrl != null && billUrl.isNotEmpty) 'bill_url': billUrl,
          'timestamp': stampIso,
          'created_at': createdAtIso,
        },
      },
    );
  }

  /// Build the pending item for a vendor payment (recordVendorPayment)
  /// that could not be server-verified (v2.7.183). The key is
  /// 'vendor_payment_<paymentId>'.
  PendingWrite _vendorPaymentPending({
    required String poId,
    required int vendorId,
    required String vendorName,
    required int paymentId,
    required double amount,
    required String paymentMethod,
    String? notes,
    String? receiptUrl,
    DateTime? entryDate,
    required String stampIso,
    required String createdAtIso,
  }) {
    return PendingWrite(
      key: 'vendor_payment_$paymentId',
      kind: PendingWriteKind.vendorPayment,
      customerId: '',
      customerName: vendorName,
      amount: amount,
      type: 'PAYMENT',
      timestampIso: stampIso,
      createdAtMs:
          DateTime.tryParse(createdAtIso)?.millisecondsSinceEpoch ??
              DateTime.now().millisecondsSinceEpoch,
      payload: {
        'poId': poId,
        'vendorId': vendorId,
        'paymentId': paymentId,
        'amount': amount,
        'paymentMethod': paymentMethod,
        'notes': notes,
        'receiptUrl': receiptUrl,
        'entryDateIso': entryDate?.toIso8601String(),
        'createdAtIso': createdAtIso,
        'poLabel': 'PO #$poId',
        'displayRow': {
          'id': paymentId,
          'amount': amount,
          'payment_method': paymentMethod,
          'notes': notes ?? 'Payment recorded from mobile app',
          if (receiptUrl != null && receiptUrl.isNotEmpty)
            'receipt_url': receiptUrl,
          'timestamp': stampIso,
          'created_at': createdAtIso,
        },
      },
    );
  }

  /// Build the pending item for a vendor bill saved through
  /// saveVendorPurchaseOrder (new PO, or a bill + payment merged
  /// into the vendor's PO) that could not be server-verified
  /// (v2.7.183). The key is 'vendor_po_<entryId>'; the flush re-calls
  /// saveVendorPurchaseOrder with the same args and the same entry
  /// id (and no explicit PO id, so the lookup runs again).
  PendingWrite _vendorPoPending({
    required String poId,
    required int entryId,
    int? vendorId,
    required String vendorName,
    String? contactPerson,
    String? phone,
    String? email,
    required double totalAmount,
    required double paidAmount,
    String? status,
    required String paymentStatus,
    String? notes,
    String? billUrl,
    List<dynamic>? items,
    List<dynamic>? payments,
    List<dynamic>? orderEntries,
    DateTime? entryDate,
    required String stampIso,
    required String createdAtIso,
  }) {
    return PendingWrite(
      key: 'vendor_po_$entryId',
      kind: PendingWriteKind.vendorPo,
      customerId: '',
      customerName: vendorName,
      amount: totalAmount,
      type: 'BILL',
      timestampIso: stampIso,
      createdAtMs:
          DateTime.tryParse(createdAtIso)?.millisecondsSinceEpoch ??
              DateTime.now().millisecondsSinceEpoch,
      payload: {
        'poId': poId,
        'entryId': entryId,
        'vendorId': vendorId,
        'vendorName': vendorName,
        'contactPerson': contactPerson,
        'phone': phone,
        'email': email,
        'totalAmount': totalAmount,
        'paidAmount': paidAmount,
        'status': status,
        'paymentStatus': paymentStatus,
        'notes': notes,
        'billUrl': billUrl,
        'items': items,
        'payments': payments,
        'orderEntries': orderEntries,
        'entryDateIso': entryDate?.toIso8601String(),
        'createdAtIso': createdAtIso,
        'poLabel': 'PO #$poId',
        'displayRow': {
          'id': entryId,
          'po_id': int.tryParse(poId) ?? poId,
          'amount': totalAmount,
          'notes': notes ?? 'New order delivery / bill',
          if (billUrl != null && billUrl.isNotEmpty) 'bill_url': billUrl,
          'timestamp': stampIso,
          'created_at': createdAtIso,
        },
      },
    );
  }

  /// Build the pending item for a daily closing that could not be
  /// server-verified (v2.7.183). The key is 'closing_<closingId>'.
  PendingWrite _dailyClosingPending({
    required String closingId,
    required DateTime date,
    required double total,
    required double cashAmount,
    required double onlineAmount,
    String? notes,
    required String loggedBy,
    required String timestampIso,
  }) {
    final dateKey =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    return PendingWrite(
      key: 'closing_$closingId',
      kind: PendingWriteKind.dailyClosing,
      customerId: '',
      customerName: '',
      amount: total,
      type: 'CLOSING',
      timestampIso: timestampIso,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: {
        'closingId': closingId,
        'dateKey': dateKey,
        'dateIso': date.toIso8601String(),
        'total': total,
        'cashAmount': cashAmount,
        'onlineAmount': onlineAmount,
        'notes': notes,
        'loggedBy': loggedBy,
        'displayRow': {
          'id': closingId,
          'date': dateKey,
          'total': total,
          'cash_amount': cashAmount,
          'online_amount': onlineAmount,
          'notes': notes ?? '',
          'logged_by': loggedBy,
          'timestamp': timestampIso,
        },
      },
    );
  }

  /// Build the pending item for a counted-pile save that could not
  /// be server-verified (v2.7.183). The key is 'pile_<closingId>'.
  PendingWrite _countedPilePending({
    required String closingId,
    required double amount,
    required String dateKey,
  }) {
    return PendingWrite(
      key: 'pile_$closingId',
      kind: PendingWriteKind.countedPile,
      customerId: '',
      customerName: '',
      amount: amount,
      type: 'PILE',
      timestampIso: DateTime.now().toIso8601String(),
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      payload: {
        'closingId': closingId,
        'amount': amount,
        'dateKey': dateKey,
        'displayRow': {
          'id': closingId,
          'date': dateKey,
          'counted_pile': amount,
          'timestamp': DateTime.now().toIso8601String(),
        },
      },
    );
  }

  /// Get real-time stream of all sales
  /// This stream will emit new data whenever sales are added/modified in Firebase
  Stream<List<Sale>> getSalesStream() {
    return _salesCollection.stream.map((sales) {
      _cachedSales = sales;
      _cacheTimestamp = DateTime.now();
      return sales;
    }).handleError((error) {
      print('Error in sales stream: $error');
      return _cachedSales ?? <Sale>[];
    });
  }

  /// Get sales for today only.
  ///
  /// BEFORE the ts backfill is complete (SalesTsConfig.backfillComplete
  /// == false) this is the old full-history stream filtered client-side:
  /// slower, but it cannot drop pre-`ts` sales. AFTER the flag flips it
  /// becomes a server-side ts query for local today — and the old
  /// full-history filter is NOT re-applied on top, because `ts` is the
  /// canonical instant: the string timestamp disagrees with it by up to
  /// 5h for desktop-written sales (desktop space strings are UTC, the
  /// phone parses them as local — see the v2.6.3 notes), so a second
  /// string filter could drop sales the ts window correctly included.
  Stream<List<Sale>> getTodaysSalesStream() {
    if (!SalesTsConfig.backfillComplete) {
      return getSalesStream().map((sales) {
        return sales.where((sale) => AppDateUtils.isToday(sale.timestamp)).toList();
      });
    }
    final now = DateTime.now();
    return getSalesInTsRangeStream(
      DateTime(now.year, now.month, now.day),
      DateTime(now.year, now.month, now.day + 1),
    );
  }

  /// Get sales for a specific date range. Callers pass LOCAL-midnight
  /// bounds (today/week/month windows); the scoped form covers
  /// [start, end). Same gating as getTodaysSalesStream: full-history
  /// client-side filtering until the backfill flag flips. Note the one
  /// boundary change in scoped form: a sale stamped exactly at `start`
  /// is INCLUDED (the legacy form's isAfter excluded it).
  Stream<List<Sale>> getSalesInRangeStream(DateTime start, DateTime end) {
    if (!SalesTsConfig.backfillComplete) {
      return getSalesStream().map((sales) {
        return sales.where((sale) {
          final saleDate = AppDateUtils.parseDateTime(sale.timestamp);
          if (saleDate == null) return false;
          final local = saleDate.isUtc ? saleDate.toLocal() : saleDate;
          return local.isAfter(start) && local.isBefore(end);
        }).toList();
      });
    }
    return getSalesInTsRangeStream(start, end);
  }

  /// The stream the dashboard listens to. The dashboard only ever shows
  /// today, yesterday, and the last-7-days chart, so a 7-day ts window
  /// covers everything it displays (the chart rows are built from the
  /// unified day engine over these sales plus the closing records).
  /// Before the flag flips this is the full-history stream, unchanged.
  Stream<List<Sale>> getDashboardSalesStream() {
    if (!SalesTsConfig.backfillComplete) return getSalesStream();
    final now = DateTime.now();
    return getSalesInTsRangeStream(
      DateTime(now.year, now.month, now.day - 7),
      DateTime(now.year, now.month, now.day + 1),
    );
  }

  /// Server-side ts-range stream: only sales whose `ts` falls in
  /// [start, end) cross the wire. Window-bounded, so a change costs the
  /// window, not the node.
  ///
  /// Implemented on Query.onValue rather than the shared incremental
  /// collections on purpose: scoped streams are created per view with
  /// varying ranges, and IncrementalCollection's shared-instance model
  /// (one instance per collection, DatabaseReference-typed) does not fit
  /// per-range queries. The cost is a re-download of the WINDOW on each
  /// change — bounded by the window, far below full history. A future
  /// step could generalize IncrementalCollection to Query and get child
  /// events here too.
  ///
  /// NEVER call this for a range that may contain pre-`ts` sales except
  /// behind SalesTsConfig.backfillComplete (see sales_ts_range.dart):
  /// sales without `ts` are invisible to orderByChild('ts'). The
  /// flag-gated wrappers above are the only callers views should use.
  Stream<List<Sale>> getSalesInTsRangeStream(DateTime start, DateTime end) {
    // The only stream that bypasses the shared collections: make sure
    // the namespace bindings (khata listeners, keepSynced) match the
    // current flag before serving a scoped query from it.
    _ensureNamespaceBindings();
    final range = tsRangeForLocalRange(start, end);
    final query = _database
        .ref(FirebasePaths.sales)
        .orderByChild('ts')
        .startAt(range.startMs)
        .endBefore(range.endMs);
    return query.onValue.map((event) {
      final value = event.snapshot.value;
      if (value is! Map) return <Sale>[];
      final sales = <Sale>[];
      for (final entry in value.entries) {
        try {
          sales.add(Sale.fromJson(
            entry.key.toString(),
            entry.value as Map<dynamic, dynamic>,
          ));
        } catch (e) {
          print('Skipping unparseable sale ${entry.key}: $e');
        }
      }
      sales.sort(_compareSalesByTimestampDesc);
      return sales;
    }).handleError((error) {
      print('Error in ts-range sales stream: $error');
      return <Sale>[];
    });
  }

  /// Get a single sale by ID
  Future<Sale?> getSaleById(String saleId) async {
    try {
      final saleRef = _database.ref(FirebasePaths.saleById(saleId));
      // Bounded (v2.7.152): this sits on the checkout retry path — a
      // stalled read must not hang the retry. A timeout reads as "no
      // sale found", and the caller finishes the write under the
      // claimed id, so a slow read can never lose the sale.
      final snapshot =
          await saleRef.get().timeout(const Duration(seconds: 5));

      if (!snapshot.exists) {
        return null;
      }

      return Sale.fromJson(
        saleId,
        snapshot.value as Map<dynamic, dynamic>,
      );
    } catch (e) {
      print('Error fetching sale $saleId: $e');
      return null;
    }
  }

  /// Get paginated sales
  /// Useful for loading transactions in batches
  Future<List<Sale>> getPaginatedSales({
    required int limit,
    String? startAfterKey,
  }) async {
    try {
      var query = _database.ref(FirebasePaths.sales).orderByKey().limitToFirst(limit);

      if (startAfterKey != null) {
        query = query.startAfter(startAfterKey);
      }

      final snapshot =
          await query.get().timeout(const Duration(seconds: 10));

      if (!snapshot.exists) {
        return [];
      }

      final salesMap = snapshot.value as Map<dynamic, dynamic>;
      return salesMap.entries
          .map(
            (entry) => Sale.fromJson(
              entry.key.toString(),
              entry.value as Map<dynamic, dynamic>,
            ),
          )
          .toList();
    } catch (e) {
      print('Error fetching paginated sales: $e');
      return [];
    }
  }

  /// Get today's total revenue
  Future<double> getTodaysRevenue() async {
    try {
      // Bounded (v2.7.160): a stream that never emits hung this
      // read; the catch below still returns 0.0 on failure.
      final todaysSales = await getTodaysSalesStream()
          .first
          .timeout(const Duration(seconds: 5));
      return todaysSales.fold<double>(0.0, (sum, sale) => sum + sale.total);
    } catch (e) {
      print('Error calculating todays revenue: $e');
      return 0.0;
    }
  }

  /// Check if cache is valid
  bool get _isCacheValid {
    if (_cachedSales == null || _cacheTimestamp == null) {
      return false;
    }
    final age = DateTime.now().difference(_cacheTimestamp!);
    return age < _cacheDuration;
  }

  /// Get cached sales if available and valid
  List<Sale>? getCachedSales() {
    return _isCacheValid ? _cachedSales : null;
  }

  /// Clear all in-memory caches
  void clearCache() {
    _cachedSales = null;
    _cacheTimestamp = null;
    _cachedProducts = null;
    _cachedExpenses = null;
    _cachedCustomers = null;
    _cachedVendors = null;
    _cachedPurchaseOrders = null;
  }

  /// Test connection to Firebase
  Future<bool> testConnection() async {
    try {
      final connectedRef = _database.ref(FirebasePaths.connectionInfo);
      // Bounded (v2.7.158): a connection test that never returns
      // proves nothing.
      final snapshot =
          await connectedRef.get().timeout(const Duration(seconds: 5));
      return snapshot.value as bool? ?? false;
    } catch (e) {
      print('Connection test failed: $e');
      return false;
    }
  }

  /// Get real-time stream of all products (items catalog)
  Stream<List<Product>> getProductsStream() {
    final stream = _productsCollection.stream.map((products) {
      _cachedProducts = products;
      return products;
    }).handleError((error) {
      print('Error in products stream: $error');
      return _cachedProducts ?? <Product>[];
    });
    // Keep the collection attached for the session (see
    // [_ensureProductsWarmup]): reopening billing must not re-sync.
    _ensureProductsWarmup();
    return stream;
  }

  /// Session-level products warm-up (v2.7.86): one held subscription
  /// to the products collection so reopening billing is instant after
  /// the first sync. The collection detaches after its grace period
  /// once its last listener leaves and drops state; without this,
  /// every billing open re-synced the whole catalog (~0.5s of
  /// false-empty + hang in the 2026-12-06 video). Started lazily on
  /// the first [getProductsStream] call — the first sync is
  /// unavoidable, the data has to arrive once — and cancelled whenever
  /// the collections are disposed (namespace rebind or service
  /// dispose), so it can never serve stale-namespace data. Products
  /// only: the screen the user opens dozens of times a day.
  StreamSubscription<List<Product>>? _productsWarmupSub;

  void _ensureProductsWarmup() {
    if (_productsWarmupSub != null) return;
    _productsWarmupSub = _productsCollection.stream.listen(
      (products) {
        _cachedProducts = products;
      },
      onError: (_) {},
    );
  }

  void _cancelProductsWarmup() {
    _productsWarmupSub?.cancel();
    _productsWarmupSub = null;
  }

  /// Get real-time stream of all expenses
  Stream<List<ExpenseModel>> getExpensesStream() {
    return _expensesCollection.stream.map((list) {
      _cachedExpenses = list;
      return list;
    }).handleError((err) {
      print('Error in expenses stream: $err');
      return _cachedExpenses ?? <ExpenseModel>[];
    });
  }

  /// Get real-time stream of all customers with live dynamically-computed Khata balances
  Stream<List<CustomerModel>> getCustomersStream() {
    return _customersCollection.stream.map((list) {
      _cachedCustomers = list;
      return list;
    }).handleError((err) {
      print('Error in customers stream: $err');
      return _cachedCustomers ?? <CustomerModel>[];
    });
  }

  /// Combines a data `onValue` stream with a tombstone `onValue`
  /// stream, caching the latest tombstone value (v2.7.81). The khata
  /// streams used to run `await deletedRef.get()` inside `asyncMap`
  /// on EVERY data event, so each emission waited on a network
  /// round-trip before the screen could show it. Now both sides are
  /// listeners: a data event emits at once from the cached
  /// tombstones, and a tombstone event re-emits the current data
  /// with the new filter. Until the first tombstone event arrives
  /// the build runs with a null tombstone value, which the builders
  /// treat as "no tombstones" — the same degrade the old per-event
  /// fetch fallback produced. A tombstone-listener error degrades
  /// the same way and re-emits; a data-stream error emits [empty].
  /// Row building is pure (see khata_stream_builders.dart); this
  /// only wires the two listeners and their lifecycle.
  Stream<T> _streamWithCachedTombstones<T>({
    required DatabaseReference dataRef,
    required DatabaseReference deletedRef,
    required T Function(dynamic data, dynamic deletedValue) build,
    required T Function() empty,
    required String errorLabel,
  }) {
    late final StreamController<T> controller;
    StreamSubscription<DatabaseEvent>? dataSub;
    StreamSubscription<DatabaseEvent>? deletedSub;
    dynamic latestData;
    var hasData = false;
    dynamic latestDeleted;
    var hasDeleted = false;

    void emit() {
      if (!hasData || controller.isClosed) return;
      try {
        controller.add(build(latestData, hasDeleted ? latestDeleted : null));
      } catch (e) {
        print('$errorLabel build error: $e');
        if (!controller.isClosed) controller.add(empty());
      }
    }

    controller = StreamController<T>(
      onListen: () {
        dataSub = dataRef.onValue.listen(
          (event) {
            latestData = event.snapshot.value;
            hasData = true;
            emit();
          },
          onError: (Object e) {
            print('Error in $errorLabel: $e');
            if (!controller.isClosed) controller.add(empty());
          },
        );
        deletedSub = deletedRef.onValue.listen(
          (event) {
            latestDeleted = event.snapshot.value;
            hasDeleted = true;
            emit();
          },
          onError: (Object e) {
            print('Error fetching deleted khata entries: $e');
            hasDeleted = false;
            latestDeleted = null;
            emit();
          },
        );
      },
      onCancel: () async {
        await dataSub?.cancel();
        await deletedSub?.cancel();
      },
    );
    return controller.stream;
  }

  /// Get real-time stream of audit entries for a specific customer's khata
  Stream<List<Map<String, dynamic>>> getCustomerKhataStream(String customerId) {
    final khataRef = _database.ref(FirebasePaths.khataByCustomer(customerId));
    final deletedRef =
        _database.ref(FirebasePaths.deletedKhataEntriesByCustomer(customerId));

    // Combine stream with deleted keys check to prevent resurrection.
    // Tombstones ride a cached listener (see
    // _streamWithCachedTombstones): a khata snapshot never waits on a
    // per-event `.get()` round-trip before the screen can show it.
    return _streamWithCachedTombstones<List<Map<String, dynamic>>>(
      dataRef: khataRef,
      deletedRef: deletedRef,
      errorLabel: 'customer khata stream',
      empty: () => <Map<String, dynamic>>[],
      build: (data, deletedValue) => customerKhataEntriesFromData(
        data,
        deletedKeysFromValue(deletedValue),
      ),
    );
  }

  /// Real-time stream of EVERY khata entry across all customers, for the
  /// Daily Cash page. Mirrors getCustomerKhataStream's rules: tombstoned
  /// entries (deleted_khata_entries) are excluded and entries dedupe by
  /// sync_id/id/raw key within each customer.
  Stream<List<KhataCashEntry>> getAllKhataEntriesStream() {
    _ensureNamespaceBindings();
    // Shared (v2.7.231): one whole-node listener + one parse for
    // every subscriber, latest value replayed on listen. The parse
    // is timed so Settings -> Speed timings shows its real cost.
    return (_allKhataShared ??= SharedReplayStream<List<KhataCashEntry>>(
      () => _streamWithCachedTombstones<List<KhataCashEntry>>(
        dataRef: _database.ref(FirebasePaths.khata),
        deletedRef: _database.ref(FirebasePaths.deletedKhataEntries),
        errorLabel: 'all-khata stream',
        empty: () => <KhataCashEntry>[],
        build: (data, deletedValue) => PerfTimings.timeSync(
          'khata.allEntries.parse',
          () => allKhataEntriesFromData(
            data,
            deletedByCustomerFromValue(deletedValue),
          ),
        ),
      ),
    ))
        .stream;
  }

  /// True when [key] is a quick-khata ledger key with NO customer record
  /// yet (unpromoted). Writers must never touch `customers/<key>` for
  /// such a key: the write would create a phantom customer row for a
  /// person who was never added as a customer, and phone matching
  /// could then merge it. Fails closed (assumes unpromoted) when the
  /// existence read itself fails. Only ever called for quick keys.
  Future<bool> _isUnpromotedQuickKey(String key) async {
    if (!QuickKhata.isQuickKey(key)) return false;
    final cached = _unpromotedQuickKeyCache[key];
    if (cached != null) return cached;
    try {
      // Bounded (v2.7.158): called on the khata write path, so a
      // stalled read must fail closed (assume unpromoted) instead of
      // holding the save.
      final snap = await _database
          .ref('${FirebasePaths.customers}/$key')
          .get()
          .timeout(const Duration(seconds: 5));
      final unpromoted = !snap.exists;
      _unpromotedQuickKeyCache[key] = unpromoted;
      return unpromoted;
    } catch (_) {
      return true;
    }
  }

  /// Real-time stream of name-only quick-khata ledgers: every child of
  /// `customer_khata` whose key starts with `quick_`, with its display
  /// name (newest entry's `quick_name`), tombstone-filtered balance,
  /// and entry count. No customer record is read or created here.
  Stream<List<QuickKhataLedger>> getQuickKhataLedgersStream() {
    _ensureNamespaceBindings();
    // Shared like the all-khata stream above (v2.7.231).
    return (_quickKhataShared ??=
            SharedReplayStream<List<QuickKhataLedger>>(
      () => _streamWithCachedTombstones<List<QuickKhataLedger>>(
        dataRef: _database.ref(FirebasePaths.khata),
        deletedRef: _database.ref(FirebasePaths.deletedKhataEntries),
        errorLabel: 'quick khata stream',
        empty: () => <QuickKhataLedger>[],
        build: (data, deletedValue) => PerfTimings.timeSync(
          'khata.quickLedgers.parse',
          () => quickKhataLedgersFromData(
            data,
            deletedByCustomerFromValue(deletedValue),
          ),
        ),
      ),
    ))
        .stream;
  }

  /// Promote a quick ledger to a full customer, safely: the history is
  /// COPIED (same entry keys/sync_ids, `customer_id` re-pointed, quick
  /// tags dropped) under a fresh numeric key, the quick node is
  /// removed, and tombstones are written for the old keys — all in ONE
  /// atomic multi-path update, so a failure changes nothing and a retry
  /// is safe. No history row is rewritten in place, and no customer
  /// record is ever written under the quick key (the desktop sync
  /// would ingest a non-numeric customer key as a brand-new local row
  /// and duplicate the person). Returns the new customer key.
  Future<String> promoteQuickKhata({
    required String quickKey,
    required String displayName,
    required String phone,
    int? expectedEntryCount,
  }) async {
    // Bounded (v2.7.158): a stalled ledger read or multi-path update
    // must not hold the promote action forever.
    final snap = await _database
        .ref(FirebasePaths.khataByCustomer(quickKey))
        .get()
        .timeout(const Duration(seconds: 10));
    final deleted = await _deletedKhataKeys(quickKey);
    // v2.7.168: validate the snapshot BEFORE building any write. On
    // 2026-12-11 the read came back shaped like the whole khata book
    // (children were other customers' ledgers, not entries) and the
    // promote copied them under the new customer, then deleted the real
    // ledger — four customers (Waleed, Naji, Ramzan, Imam) lost their
    // history. The validator refuses on any ledger-shaped child or on
    // an entry-count mismatch, and nothing is written or deleted.
    // [expectedEntryCount] is the count the promote dialog showed; when
    // supplied, a read that disagrees with it is refused too.
    final validation = validateLedgerSnapshotForPromote(
      snapshotValue: snap.exists ? snap.value : null,
      deletedKeys: deleted,
      expectedEntryCount: expectedEntryCount,
    );
    if (!validation.valid) {
      throw PromoteRefusedException(validation.reason);
    }
    final entries = validation.entries;
    final balance = khataBalanceFromEntries(entries);
    final newKey = DateTime.now().millisecondsSinceEpoch.toString();
    final updates = <String, Object?>{};
    updates['${FirebasePaths.customers}/$newKey'] = {
      'id': int.tryParse(newKey) ?? newKey,
      'name': displayName,
      'phone': phone,
      'email': '',
      'balance': balance,
      'points': 0,
      'updated_at': ServerValue.timestamp,
    };
    for (final entry in entries.entries) {
      final copy = Map<String, dynamic>.from(entry.value);
      copy['customer_id'] = int.tryParse(newKey) ?? newKey;
      copy.remove('quick');
      copy.remove('quick_name');
      updates[FirebasePaths.khataEntry(newKey, entry.key)] = copy;
      updates[FirebasePaths.deletedKhataEntry(quickKey, entry.key)] = true;
    }
    updates[FirebasePaths.khataByCustomer(quickKey)] = null;
    await _database.ref().update(updates).timeout(const Duration(seconds: 10));
    return newKey;
  }

  /// Delete a whole quick ledger: tombstone every entry key first (so a
  /// stale device can never resurrect an entry), then remove the node.
  /// Never touches the customers node — quick ledgers have no record.
  /// v2.7.168: the snapshot is shape-validated first, same as promote —
  /// a whole-book-shaped read must never tombstone customer keys as if
  /// they were entries.
  Future<void> deleteQuickKhataLedger(String quickKey) async {
    // Bounded (v2.7.158), same as promote above.
    final snap = await _database
        .ref(FirebasePaths.khataByCustomer(quickKey))
        .get()
        .timeout(const Duration(seconds: 10));
    final validation = validateLedgerSnapshotForPromote(
      snapshotValue: snap.exists ? snap.value : null,
      deletedKeys: <String>{},
    );
    if (!validation.valid) {
      throw PromoteRefusedException(validation.reason);
    }
    final updates = <String, Object?>{};
    if (snap.exists && snap.value is Map) {
      (snap.value as Map).forEach((k, v) {
        if (v is! Map) return;
        final rawKey = k.toString();
        final e = Map<String, dynamic>.from(v);
        updates[FirebasePaths.deletedKhataEntry(quickKey, rawKey)] = true;
        final syncId = e['sync_id']?.toString() ?? '';
        if (syncId.isNotEmpty && syncId != rawKey) {
          updates[FirebasePaths.deletedKhataEntry(quickKey, syncId)] = true;
        }
        final id = e['id']?.toString() ?? '';
        if (id.isNotEmpty && id != rawKey && id != syncId) {
          updates[FirebasePaths.deletedKhataEntry(quickKey, id)] = true;
        }
      });
    }
    updates[FirebasePaths.khataByCustomer(quickKey)] = null;
    // Bounded (v2.7.158): the tombstone-then-remove update must not
    // hold the delete action forever.
    await _database.ref().update(updates).timeout(const Duration(seconds: 10));
  }

  /// Dry-run plan for the 2026-12-11 promote-disaster repair
  /// (v2.7.168): for each of the four victims, what the cleanup would
  /// delete (nested garbage ledger copies + junk customer-key
  /// tombstones) and what it would keep (real entries added after the
  /// promote, if any). Read-only — no writes. The execution step
  /// re-plans fresh before writing, so a shown plan can never go stale.
  /// True when the customer record `customers/<customerKey>` exists.
  /// The promote repair's restore step refuses without one (v2.7.176):
  /// entries restored under a missing record would be orphaned — the
  /// Waleed/Naji/Imam situation, where the records are gone and no
  /// restore runs. Read-only; never creates anything.
  Future<bool> customerRecordExists(String customerKey) async {
    final snap = await _database
        .ref('${FirebasePaths.customers}/$customerKey')
        .get()
        .timeout(const Duration(seconds: 10));
    return snap.exists;
  }

  Future<List<PromoteRepairPlan>> planPromoteRepair() async {
    final plans = <PromoteRepairPlan>[];
    for (final victim in promoteDisasterVictims) {
      final ledgerSnap = await _database
          .ref(FirebasePaths.khataByCustomer(victim.newKey))
          .get()
          .timeout(const Duration(seconds: 10));
      final tombs = await _deletedKhataKeys(victim.quickKey);
      double storedBalance = 0;
      try {
        final customerSnap = await _database
            .ref('${FirebasePaths.customers}/${victim.newKey}/balance')
            .get()
            .timeout(const Duration(seconds: 5));
        final raw = customerSnap.value;
        storedBalance = raw is num
            ? raw.toDouble()
            : (double.tryParse(raw?.toString() ?? '') ?? 0);
      } catch (_) {
        storedBalance = 0;
      }
      plans.add(buildPromoteRepairPlan(
        victim: victim,
        ledgerSnapshot: ledgerSnap.exists ? ledgerSnap.value : null,
        tombstoneKeys: tombs,
        storedBalance: storedBalance,
      ));
    }
    return plans;
  }

  /// Execute the promote-disaster repair (v2.7.168). Deliberate and
  /// user-triggered only — never on launch, never automatic. Re-plans
  /// fresh, then per victim: deletes ONLY the nested garbage children
  /// and the junk tombstones, leaves the customer record in place, and
  /// re-persists the stored balance from the kept entries when it
  /// differs. Every delete is REST-verified (garbage gone from the
  /// ledger node, junk keys gone from the tombstone node) before the
  /// victim is reported cleaned; a verify that cannot confirm is a
  /// failure, never success. A plan with unclassifiable children is
  /// skipped, never forced. The victims' original entries are NOT
  /// restored here — they are gone from the server and come back only
  /// through [restoreKhataEntries] with backup/paper data.
  Future<List<PromoteRepairOutcome>> executePromoteRepair() async {
    final plans = await planPromoteRepair();
    final outcomes = <PromoteRepairOutcome>[];
    for (final plan in plans) {
      final victim = plan.victim;
      if (!plan.hasWork) {
        outcomes.add(PromoteRepairOutcome(
          victim: victim,
          status: PromoteRepairStatus.alreadyClean,
          detail: 'Nothing to clean — no wrong copies or junk markers '
              'were found for ${victim.displayName}.',
        ));
        continue;
      }
      if (!plan.isSafeToExecute) {
        outcomes.add(PromoteRepairOutcome(
          victim: victim,
          status: PromoteRepairStatus.skipped,
          detail: 'Skipped: the ledger holds rows that are neither real '
              'entries nor wrong copies (${plan.unclassifiableChildKeys.join(', ')}). '
              'A human must look first.',
        ));
        continue;
      }
      final updates = <String, Object?>{};
      for (final child in plan.garbageChildKeys) {
        updates[FirebasePaths.khataEntry(victim.newKey, child)] = null;
      }
      for (final tomb in plan.junkTombstoneKeys) {
        updates[FirebasePaths.deletedKhataEntry(victim.quickKey, tomb)] =
            null;
      }
      try {
        await _database
            .ref()
            .update(updates)
            .timeout(const Duration(seconds: 15));
      } catch (e) {
        outcomes.add(PromoteRepairOutcome(
          victim: victim,
          status: PromoteRepairStatus.failed,
          detail: 'The cleanup write failed ($e). Nothing was confirmed '
              'removed; try again.',
        ));
        continue;
      }
      final ledgerGone = await _verifyNodeMatches(
        _database.ref(FirebasePaths.khataByCustomer(victim.newKey)),
        (value) => repairGarbageGone(value, plan.garbageChildKeys),
      );
      final tombsGone = plan.junkTombstoneKeys.isEmpty
          ? WriteVerifyOutcome.landed
          : await _verifyNodeMatches(
              _database.ref(
                  FirebasePaths.deletedKhataEntriesByCustomer(
                      victim.quickKey)),
              (value) =>
                  repairJunkTombstonesGone(value, plan.junkTombstoneKeys),
            );
      if (ledgerGone != WriteVerifyOutcome.landed ||
          tombsGone != WriteVerifyOutcome.landed) {
        outcomes.add(PromoteRepairOutcome(
          victim: victim,
          status: PromoteRepairStatus.failed,
          detail: 'The cleanup write returned but the server could not '
              'confirm the wrong copies are gone for '
              '${victim.displayName}. Check the ledger before retrying.',
        ));
        continue;
      }
      if ((plan.storedBalance - plan.keptBalance).abs() >= 0.01) {
        try {
          await _persistKhataBalanceVerified(victim.newKey, plan.keptBalance);
        } catch (e) {
          outcomes.add(PromoteRepairOutcome(
            victim: victim,
            status: PromoteRepairStatus.failed,
            detail: 'The wrong copies are gone for ${victim.displayName}, '
                'but the balance could not be re-saved ($e). The ledger '
                'is right; the shown balance may lag until the next save.',
          ));
          continue;
        }
      }
      outcomes.add(PromoteRepairOutcome(
        victim: victim,
        status: PromoteRepairStatus.cleaned,
        detail: 'Removed ${plan.garbageChildKeys.length} wrong '
            '${plan.garbageChildKeys.length == 1 ? 'copy' : 'copies'} and '
            '${plan.junkTombstoneKeys.length} junk '
            '${plan.junkTombstoneKeys.length == 1 ? 'marker' : 'markers'} '
            'for ${victim.displayName}. Their original entries are still '
            'missing — they come back from the Dec 8 backup or the paper '
            'book, not from this cleanup.',
      ));
    }
    return outcomes;
  }

  /// Persist one customer's stored balance, server-verified. Used by
  /// the repair/restore paths only — the ordinary save paths keep their
  /// own recompute. Named distinctly from [_persistKhataBalance]
  /// (best-effort, used by the save paths): the repair must not report
  /// a balance as repaired until the server proves it holds it.
  Future<void> _persistKhataBalanceVerified(
      String customerKey, double balance) async {
    final ref =
        _database.ref('${FirebasePaths.customers}/$customerKey/balance');
    await runWriteWithVerify(
      attempt: () => ref.set(balance).timeout(const Duration(seconds: 10)),
      verify: () => _verifyNodeMatches(
        ref,
        (value) =>
            value is num && (value.toDouble() - balance).abs() < 0.01,
      ),
      what: 'balance',
    );
  }

  /// Restore khata entries by their ORIGINAL keys (v2.7.168) — the
  /// mechanism the promote-disaster recovery consumes. [entries] are
  /// rows from a verified source only: the Dec 8 phone Drive backup
  /// (`ssmart-pos-backup-20261208-1229-phone.json`) or the paper book
  /// amounts. Each row must carry its original key in `id` (or `key` /
  /// `sync_id`) plus amount/type/timestamp; rows that are not
  /// entry-shaped are refused, never invented. Never double-adds: a
  /// key the server already holds is left untouched (REST presence
  /// check first), and every write is REST-verified before it is
  /// reported restored. The stored balance is recomputed from the
  /// ledger afterwards when it changed.
  Future<RestoreKhataEntriesResult> restoreKhataEntries({
    required String customerKey,
    required List<Map<String, dynamic>> entries,
  }) async {
    final outcomes = <RestoreKhataEntryOutcome>[];
    for (final raw in entries) {
      final entryKey = (raw['id'] ?? raw['key'] ?? raw['sync_id'])
              ?.toString() ??
          '';
      if (entryKey.isEmpty || !isEntryShaped(raw)) {
        outcomes.add(RestoreKhataEntryOutcome(
          entryKey: entryKey.isEmpty ? '(no key)' : entryKey,
          status: RestoreEntryStatus.refused,
          detail: 'Refused: the row does not look like a khata entry.',
        ));
        continue;
      }
      final ref =
          _database.ref(FirebasePaths.khataEntry(customerKey, entryKey));
      final present = await _serverTruthReader.readJson(ref.path);
      if (!present.ok) {
        outcomes.add(RestoreKhataEntryOutcome(
          entryKey: entryKey,
          status: RestoreEntryStatus.unknown,
          detail: 'The server could not be read, so it is unknown whether '
              'this entry is already there. Nothing was written.',
        ));
        continue;
      }
      if (present.value != null) {
        outcomes.add(RestoreKhataEntryOutcome(
          entryKey: entryKey,
          status: RestoreEntryStatus.alreadyPresent,
          detail: 'Already on the server — left untouched.',
        ));
        continue;
      }
      final entry = Map<String, dynamic>.from(raw)
        ..['customer_id'] = int.tryParse(customerKey) ?? customerKey
        ..remove('quick')
        ..remove('quick_name');
      try {
        await runWriteWithVerify(
          attempt: () => ref.set(entry).timeout(const Duration(seconds: 15)),
          verify: () => _verifyNodeMatches(
            ref,
            (value) =>
                value is Map &&
                (value['id']?.toString() == entryKey ||
                    value['sync_id']?.toString() == entryKey),
          ),
          what: 'khata entry $entryKey',
        );
        outcomes.add(RestoreKhataEntryOutcome(
          entryKey: entryKey,
          status: RestoreEntryStatus.restored,
          detail: 'Restored and server-verified.',
        ));
      } catch (e) {
        outcomes.add(RestoreKhataEntryOutcome(
          entryKey: entryKey,
          status: RestoreEntryStatus.failed,
          detail: 'The restore write did not confirm ($e).',
        ));
      }
    }
    if (outcomes.any((o) => o.status == RestoreEntryStatus.restored)) {
      try {
        final read = await _serverTruthReader
            .readJson(FirebasePaths.khataByCustomer(customerKey));
        if (!read.ok) {
          throw WriteUnconfirmedException(
              'balance', 'balance read failed');
        }
        final balance = khataBalanceFromEntries(read.value);
        await _persistKhataBalanceVerified(customerKey, balance);
      } catch (e) {
        outcomes.add(RestoreKhataEntryOutcome(
          entryKey: '(balance)',
          status: RestoreEntryStatus.failed,
          detail: 'Entries restored, but the balance could not be '
              're-saved ($e). The ledger is right; the shown balance may '
              'lag until the next save.',
        ));
      }
    }
    return RestoreKhataEntriesResult(outcomes: outcomes);
  }

  /// Get real-time stream of all registered vendors
  Stream<List<VendorModel>> getVendorsStream() {
    return _vendorsCollection.stream.map((list) {
      _cachedVendors = list;
      return list;
    }).handleError((err) {
      print('Error in vendors stream: $err');
      return _cachedVendors ?? <VendorModel>[];
    });
  }

  /// Get real-time stream of all vendors and purchase orders
  Stream<List<PurchaseOrderModel>> getPurchaseOrdersStream() {
    return _purchaseOrdersCollection.stream.map((list) {
      _cachedPurchaseOrders = list;
      return list;
    }).handleError((err) {
      print('Error in POs stream: $err');
      return _cachedPurchaseOrders ?? <PurchaseOrderModel>[];
    });
  }

  // ============================================================================
  // MOBILE CRUD OPERATIONS (Products, Customers, Khata Loans, Expenses, Vendors)
  // ============================================================================

  /// Product CRUD. v2.7.157 (production batch 3): server-verified —
  /// the row must be on the server before success is reported. The
  /// caller mints one id per dialog for a new product (the add/edit
  /// dialog passes its own id); a retry with the same id writes the
  /// same node and can never duplicate the product.
  Future<void> saveProduct({
    String? id,
    required String name,
    required String barcode,
    required double price,
    required double costPrice,
    required int stock,
    required String category,
  }) async {
    final formattedName = name.trim().replaceAllMapped(
      RegExp(r'\b[a-z]'),
      (match) => match.group(0)!.toUpperCase(),
    );
    final String prodId = id ?? DateTime.now().millisecondsSinceEpoch.toString();
    final productRef = _database.ref('${FirebasePaths.products}/$prodId');
    await runWriteWithVerify(
      attempt: () => productRef.set({
        'id': int.tryParse(prodId) ?? prodId,
        'name': formattedName,
        'barcode': barcode,
        'price': price,
        'cost_price': costPrice,
        'stock': stock,
        'category': category,
      }).timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeMatches(
        productRef,
        (value) => productRowMatches(
          value,
          name: formattedName,
          barcode: barcode,
          price: price,
          costPrice: costPrice,
          stock: stock,
          category: category,
        ),
      ),
      what: 'product',
    );
  }

  /// v2.7.157: server-verified — the row must be gone on a fresh
  /// server read before success is reported.
  Future<void> deleteProduct(String id) async {
    final ref = _database.ref('${FirebasePaths.products}/$id');
    await runWriteWithVerify(
      attempt: () => ref.remove().timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeGoneOnServer(ref),
      what: 'product',
    );
  }

  /// Phase 5 cost guard: update ONLY a product's cost_price, in place.
  /// Unlike [saveProduct] this never rewrites name/price/stock/category
  /// (and never re-formats the name) — the weighted-average offer must
  /// change the cost and nothing else, and must never change the
  /// selling price. [productKey] is the product's node key
  /// ([Product.syncKey]). The desktop sync picks the new cost up as a
  /// normal product update.
  Future<void> updateProductCostPrice({
    required String productKey,
    required double costPrice,
  }) async {
    await _database
        .ref('${FirebasePaths.products}/$productKey')
        .update({'cost_price': costPrice});
  }

  // ============================================================================
  // ITEMS TO BRING OPERATIONS
  // ============================================================================

  Stream<List<ItemToBring>> getItemsToBringStream() {
    return _itemsToBringCollection.stream;
  }

  Future<void> saveItemToBring({
    String? id,
    required String name,
    String quantity = '',
    String note = '',
  }) async {
    final String itemId = id ?? DateTime.now().millisecondsSinceEpoch.toString();
    final ref = _database.ref('${FirebasePaths.itemsToBring}/$itemId');

    // Editing an existing item must preserve its brought state and
    // original creation time: always writing is_brought:false + a fresh
    // created_at un-brought a ticked item and re-dated it on every edit.
    // Only new items get the fresh defaults.
    final Map<String, dynamic> payload = {
      'id': itemId,
      'name': name.trim(),
      'quantity': quantity.trim(),
      'note': note.trim(),
    };
    if (id == null) {
      payload['is_brought'] = false;
      payload['created_at'] = DateTime.now().millisecondsSinceEpoch;
    } else {
      try {
        // Bounded (v2.7.158): a stalled read falls back to the plain
        // field update below instead of holding the edit; a stalled
        // update fails the edit plainly instead of hanging it.
        final snap =
            await ref.get().timeout(const Duration(seconds: 5));
        if (!snap.exists || snap.value is! Map) {
          payload['is_brought'] = false;
          payload['created_at'] = DateTime.now().millisecondsSinceEpoch;
        }
        // Existing node: leave is_brought / created_at untouched by
        // simply not including them in the update.
      } catch (_) {
        // Unreadable node: fall back to a plain field update rather
        // than failing the edit or resetting its state blindly.
      }
    }
    await ref.update(payload).timeout(const Duration(seconds: 10));
  }

  Future<void> toggleItemBrought(String id, bool isBrought) async {
    final ref = _database.ref('${FirebasePaths.itemsToBring}/$id');
    await ref.update({
      'is_brought': isBrought,
      'brought_at': isBrought ? DateTime.now().millisecondsSinceEpoch : null,
    }).timeout(const Duration(seconds: 10));
  }

  Future<void> deleteItemToBring(String id) async {
    await _database
        .ref('${FirebasePaths.itemsToBring}/$id')
        .remove()
        .timeout(const Duration(seconds: 10));
  }

  /// True when [method] is a khata-credit method: the sale must land in
  /// a customer's ledger, so it needs a picked customer. Shared by the
  /// checkout gate and the ledger write below — one predicate, so the
  /// two can never disagree about what counts as Khata.
  static bool isKhataPaymentMethod(String method) {
    final m = method.toLowerCase();
    return m.contains('khata') || m.contains('udhaar') || m.contains('loan');
  }

  /// The ledger-entry JSON for a sale-linked Khata entry: the exact
  /// shape [processMobileSale] step 3 writes, shared with
  /// [moveSaleToKhata] so a corrected sale and a fresh Khata sale
  /// produce indistinguishable ledger rows (same key shape, same
  /// 'Khata Bill #…' marker, same sale timestamp/day). [notes] is
  /// the fully formed note line; [createdAt] the recording moment.
  static Map<String, dynamic> khataSaleEntryJson({
    required String entryKey,
    required String saleId,
    required String customerId,
    required double amount,
    required String notes,
    required String timestamp,
    required String createdAt,
    String? customerName,
  }) {
    final isQuick = QuickKhata.isQuickKey(customerId);
    return {
      'id': entryKey,
      'sync_id': entryKey,
      'customer_id': int.tryParse(customerId) ?? customerId,
      'type': 'LOAN',
      'amount': amount,
      'payment_method': 'Khata Bill #$saleId',
      'notes': notes,
      'timestamp': timestamp,
      // Recording moment for the 30-minute edit lock (the timestamp
      // above is the picked entry date when backdating): see
      // khataEntryRecordedAt.
      'created_at': createdAt,
      // Quick ledgers carry their typed name on every entry so Daily
      // Cash and the ledger list can label them without a customer
      // record. Sale-linked entries move no cash either way (the
      // 'Khata Bill #…' marker) — see khataEntryMovesCash.
      if (isQuick) 'quick': true,
      // Never stamp the 'Customer' fallback (or an empty name): the
      // entry then inherits its display from older entries instead of
      // poisoning the newest-name derivation. See
      // QuickKhata.isUsableQuickName.
      if (isQuick && QuickKhata.isUsableQuickName(customerName))
        'quick_name': customerName,
    };
  }

  /// True when a customer's ledger snapshot already holds a
  /// sale-linked entry for [saleId]. Delegates to the single
  /// implementation in khata_utils ([hasSaleLinkedEntry]) — the
  /// service, the link repair and the tests all read the same
  /// matcher. (v2.7.197: moved, not copied.)
  static bool hasLinkedKhataEntry(dynamic entries, String saleId) =>
      hasSaleLinkedEntry(entries, saleId);

  /// The key of the sale-linked entry for [saleId] in a ledger
  /// snapshot, if any. Delegates to [linkedSaleEntryKey] in
  /// khata_utils (v2.7.197: moved, not copied).
  static String? linkedKhataEntryKey(dynamic entries, String saleId) =>
      linkedSaleEntryKey(entries, saleId);

  /// Key of the sale-linked entry for [saleId] in [customerId]'s
  /// ledger, from server truth first (REST): an SDK `get()` can
  /// return a stale snapshot that hides a leg the server holds —
  /// proven 2026-12-12, when a one-shot re-read returned an
  /// all-zero sale for a bill the server held in full — and a
  /// missed leg here mints a fresh key, a second leg for one sale,
  /// double debt. Unreadable REST falls back to the SDK read (the
  /// pre-v2.7.197 behaviour), never to skipping the guard; a failed
  /// SDK read also yields null, and the caller proceeds to its own
  /// guard/verify. Null means no leg found.
  Future<String?> _linkedEntryKeyForSale(
    String customerId,
    String saleId,
  ) async {
    try {
      final read = await _serverTruthReader.readJson(
        FirebasePaths.khataByCustomer(customerId),
        timeout: const Duration(seconds: 5),
      );
      if (read.ok) {
        // A 200 holding null means the server holds no ledger: no leg.
        if (read.value == null) return null;
        return linkedSaleEntryKey(read.value, saleId);
      }
    } catch (_) {
      // Fall through to the SDK read below.
    }
    try {
      final ledgerSnap = await _database
          .ref(FirebasePaths.khataByCustomer(customerId))
          .get()
          .timeout(const Duration(seconds: 10));
      if (ledgerSnap.exists) {
        return linkedKhataEntryKey(ledgerSnap.value, saleId);
      }
    } catch (_) {
      // Best-effort guard read: a failed read must not block the write
      // below — the entry key is unique, so a duplicate write cannot
      // collide; the guard only saves a re-write.
    }
    return null;
  }

  /// The Khata leg of a Khata sale: write the sale-linked ledger entry
  /// for [sale], then move the balance — optimistically first (same
  /// treatment Money mode has), authoritatively after.
  ///
  /// Safe to call twice for one sale: an existing linked entry is
  /// detected (key prefix or 'Khata Bill #…' marker) and the write is
  /// skipped, so a retry after a partial first attempt never doubles
  /// the debt — it finishes the missing leg instead. Returns an error
  /// string when the entry could not be created, null on success.
  /// The sale itself is never touched here.
  ///
  /// Result: `error` is a plain failure message (the leg genuinely
  /// failed and was NOT queued); `unconfirmed` means the leg could
  /// not be server-verified because there was no usable connection —
  /// it is durably queued in the outbox ([pending]) instead of lost,
  /// and the flush re-issues it with the same key. Callers report
  /// `unconfirmed` as "pending", never as failure.
  ///
  /// [entryKey]: when the outbox flush (or a retry of a sale whose
  /// leg is already pending) re-issues this leg, the SAME key as the
  /// pending item — minting fresh here would queue a second pending
  /// leg for one sale and let two flushes write it twice under two
  /// keys. Null on a normal call: the key is minted fresh (or taken
  /// from an existing linked entry).
  Future<({String? error, bool unconfirmed, PendingWrite? pending})>
      _recordKhataSaleEntry({
    required Sale sale,
    required String customerId,
    String? customerName,
    String? khataNotes,
    String? entryKey,
  }) async {
    final skipCustomerWrite = await _isUnpromotedQuickKey(customerId);
    // A retry (or another path) may already hold a linked entry for
    // this sale. The guard read alone is NEVER proof it is on the
    // server: offline it can return the locally-queued copy of an
    // entry the server never got (2026-12-10 MQ case) — the same
    // hole v2.7.164 closes in Money mode (recordKhataTransaction),
    // where a retry reported "saved" for an entry the server never
    // had. So a guard hit only ever earns a fresh server check on
    // the linked entry's own key ([decideAlreadyWrittenAction]):
    // landed → balance only; not landed → re-issue set() with the
    // SAME key (idempotent — a fresh key here would risk a second
    // row for the same sale when the queued first write later
    // flushes); unknown → unconfirmed, never success.
    // Server-truth guard read (REST first, SDK fallback): a stale SDK
    // snapshot hiding a leg mints a fresh key — a second leg for one
    // sale. See [_linkedEntryKeyForSale].
    final existingLinkedKey =
        await _linkedEntryKeyForSale(customerId, sale.id);
    if (existingLinkedKey != null) {
      final guardCheck = await _verifyKhataEntryOnServer(
          customerId, existingLinkedKey);
      switch (decideAlreadyWrittenAction(guardCheck)) {
        case AlreadyWrittenAction.skipWrite:
          final calc = await _authoritativeKhataBalance(customerId);
          await _persistKhataBalance(customerId, calc,
              skipCustomerWrite: skipCustomerWrite);
          // The leg is on the server — including a manual retry of a
          // pending leg, or the outbox flush: clear its pending item.
          _removePendingByKey(existingLinkedKey);
          return (error: null, unconfirmed: false, pending: null);
        case AlreadyWrittenAction.rewriteAndVerify:
          break; // Fall through: re-issue set() with the same key below.
        case AlreadyWrittenAction.unconfirmed:
          // Offline/stalled guard read: queue the leg durably with
          // the SAME key instead of failing. The flush's server check
          // decides (landed -> skip, missing -> re-issue), so this
          // can never double-add.
          final pending = await enqueuePendingWrite(_khataLegPending(
            sale: sale,
            customerId: customerId,
            customerName: customerName,
            khataNotes: khataNotes,
            entryKey: existingLinkedKey,
          ));
          return (error: null, unconfirmed: true, pending: pending);
      }
    }

    final String resolvedEntryKey = entryKey ??
        existingLinkedKey ??
        'khata_sale_${sale.id}_${DateTime.now().millisecondsSinceEpoch}';
    final notes =
        'Mobile POS Checkout: ${sale.items?.map((i) => '${i.quantity}x ${i.productName}').join(', ') ?? ''}${khataNotes != null && khataNotes.isNotEmpty ? ' — $khataNotes' : ''}';
    try {
      final khataRef =
          _database.ref(FirebasePaths.khataEntry(customerId, resolvedEntryKey));
      await khataRef
          .set(khataSaleEntryJson(
            entryKey: resolvedEntryKey,
            saleId: sale.id,
            customerId: customerId,
            amount: sale.total,
            notes: notes,
            timestamp: sale.timestamp,
            createdAt: DateTime.now().toIso8601String(),
            customerName: customerName,
          ))
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      print('Khata credit sale update warning: $e');
      // A write the server itself refused fails plainly and is never
      // queued; anything else is a connection failure — queue the leg
      // durably with the same key instead of losing it.
      if (isServerRefusedWrite(e)) {
        return (error: 'Khata ledger write failed: $e', unconfirmed: false, pending: null);
      }
      final pending = await enqueuePendingWrite(_khataLegPending(
        sale: sale,
        customerId: customerId,
        customerName: customerName,
        khataNotes: khataNotes,
        entryKey: resolvedEntryKey,
      ));
      return (error: null, unconfirmed: true, pending: pending);
    }

    // Verify on the server before any optimistic write or persist,
    // and before reporting success — the same discipline as Money
    // mode (2026-12-10 MQ case: a set() resolved while the entry
    // never landed). A verify failure returns the error string so
    // the sheet reports failure with retry: the sale itself is
    // already recorded, and the retry (same clientTxId) finishes the
    // missing ledger leg instead of double-writing it.
    final verified = await _verifyKhataEntryOnServer(customerId, resolvedEntryKey);
    if (verified != KhataVerifyOutcome.landed) {
      // Unknown (server unreadable) or not landed (the write
      // resolved but the server does not hold it): queue the leg
      // durably with the same key instead of failing. The flush
      // re-issues and the server check decides.
      final pending = await enqueuePendingWrite(_khataLegPending(
        sale: sale,
        customerId: customerId,
        customerName: customerName,
        khataNotes: khataNotes,
        entryKey: resolvedEntryKey,
      ));
      return (error: null, unconfirmed: true, pending: pending);
    }

    // Optimistic balance, same as Money mode (recordKhataTransaction
    // step 2): the card moves NOW from the known new balance — the
    // list used to lag a full server round-trip behind the ledger.
    // Base is the in-memory cache (ledger-derived, always fresh);
    // a cold cache falls back to one bounded stored-balance read.
    // v2.7.166: cache-only now — the old network write to this same
    // node was duplicated by the persist below.
    double? base = _khataBalanceCache[customerId];
    base ??= await _storedKhataBalance(customerId);
    if (base != null) {
      await _optimisticKhataBalance(customerId, base + sale.total);
    }

    // Authoritative recompute, guarded against the stale read that
    // stranded real debt at 0 (2026-12-10): the just-written entry
    // must be in the snapshot, or the balance is computed from the
    // snapshot plus the known entry and never below the optimistic
    // figure. A null result means the ledger could not be read — the
    // optimistic value is persisted as fallback (v2.7.166: the
    // pre-.166 optimistic server write landed it in exactly that
    // case, and the server state must not change with the removed
    // duplicate write).
    final calc = await _authoritativeKhataBalance(
      customerId,
      mustContainKey: entryKey,
      knownEntryDelta: sale.total,
      floor: base != null ? base + sale.total : null,
    );
    await _persistKhataBalance(
      customerId,
      calc ?? (base != null ? base + sale.total : null),
      skipCustomerWrite: skipCustomerWrite,
    );
    // Landed — including a manual retry of a pending leg, or the
    // outbox flush: clear its pending item.
    _removePendingByKey(resolvedEntryKey);
    return (error: null, unconfirmed: false, pending: null);
  }

  /// Mirror rows for [customerId]: `customers` rows (other than the
  /// customer's own key) whose `id` field equals [customerId], with
  /// their stored balances. Targeted `orderByChild('id')` queries
  /// (the .157 vendor pattern), 5s each; a failed query degrades to
  /// "no mirror", never a hang. The legacy numeric-id mirror is a
  /// desktop-era shape — the row key and the `id` field disagree —
  /// so the lookup is by field, not by key.
  Future<Map<String, Object?>> _legacyMirrorCustomerBalances(
    String customerId,
  ) async {
    final mirrors = <String, Object?>{};
    final base = _database.ref(FirebasePaths.customers);
    for (final value in legacyMirrorIdQueryValues(customerId)) {
      try {
        final snap = await base
            .orderByChild('id')
            .equalTo(value)
            .limitToFirst(10)
            .get()
            .timeout(const Duration(seconds: 5));
        if (snap.exists && snap.value is Map) {
          for (final e in (snap.value as Map).entries) {
            final k = e.key.toString();
            if (k != customerId && e.value is Map) {
              mirrors[k] = (e.value as Map)['balance'];
            }
          }
        }
      } catch (_) {}
    }
    return mirrors;
  }

  /// One bounded read of a customer's stored balance field. Null when
  /// unreadable (offline, missing row) — callers treat that as "no
  /// optimistic base", never as a zero balance.
  Future<double?> _storedKhataBalance(String customerId) async {
    try {
      final snap = await _database
          .ref('${FirebasePaths.customers}/$customerId/balance')
          .get()
          .timeout(const Duration(seconds: 5));
      if (!snap.exists || snap.value == null) return null;
      final v = snap.value;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString());
    } catch (_) {
      return null;
    }
  }

  /// Process & Complete a Mobile POS Sale Transaction.
  ///
  /// Returns the recorded sale plus [khataError] when the payment was
  /// Khata and the ledger entry could not be created (no customer
  /// picked, or the write failed). The sale and stock moves happen
  /// before the ledger write, so a ledger failure is reported, never
  /// swallowed: the caller must tell the cashier the sale is recorded
  /// but the debt has no ledger trace yet.
  Future<
      ({
        Sale sale,
        String? khataError,
        bool khataPending,
        PendingWrite? khataPendingItem,
      })> processMobileSale({
    required List<SaleItem> items,
    required double subtotal,
    required double discount,
    required double tax,
    required double total,
    required String paymentMethod,
    required double amountTendered,
    required double changeGiven,
    String? cashierName,
    String? customerId,
    String? customerName,
    String? customerPhone,
    // Optional note typed by the cashier (Khata Entry dialog Items
    // mode). Appended to the auto-generated ledger notes; null/empty
    // keeps the checkout wording byte-identical.
    String? khataNotes,
    // Backdated Khata Entry dialog sale (v2.7.34; checkout never
    // passes this): the picked book date at noon local for BOTH the
    // sale and its ledger entry, so the whole transaction counts on
    // the picked day's card. Null = today, stamped now, exactly as
    // before. Sale/entry ids stay now-based so backdated rows can
    // never collide.
    DateTime? entryDate,
    // Checkout-attempt id (v2.7.36): one UUID per checkout attempt,
    // minted when the payment modal opens. A retried submit carrying
    // the SAME id must produce exactly one sale; a new checkout gets
    // a new id. Null/blank = pre-idempotency caller: saves exactly
    // as before, without retry protection.
    String? clientTxId,
  }) async {
    String saleId = DateTime.now().millisecondsSinceEpoch.toString();

    // Idempotency, before anything is written: a retried submit with
    // an already-claimed id returns the sale the first attempt wrote.
    // Order matters — the session cache first (it also covers the
    // offline case, where the RTDB claim cannot run), then the RTDB
    // claim when online. A claim whose sale never landed (the first
    // attempt died between claim and write) finishes the write under
    // the CLAIMED sale id, so a third retry still finds one sale.
    // True concurrency (two in-flight submits with one id) is
    // excluded by the synchronous submit lock in the checkout UI
    // plus UUID uniqueness; the claim covers sequential retries,
    // which is the real double-tap / flaky-reconnect case.
    final String? txId = isClientTxId(clientTxId) ? clientTxId : null;
    if (txId != null) {
      final cached = _completedTxSales[txId];
      if (cached != null) {
        return (
          sale: cached,
          khataError: null,
          khataPending: false,
          khataPendingItem: null,
        );
      }
      if (!isOffline) {
        final existingId = await _txStore.claim(txId, saleId);
        if (existingId != null) {
          final fetched = await getSaleById(existingId);
          // An all-zero read is a stale re-read, not a real sale:
          // never cache it, never trust its (default-Cash) method —
          // fall through and finish the write under the claimed id,
          // exactly as for a missing sale (v2.7.197 review).
          final existing =
              (fetched != null && !fetched.isEmptyRead) ? fetched : null;
          if (existing != null) {
            _completedTxSales[txId] = existing;
            // The sale is on the server (claimed + read back): a
            // pending sale item for this attempt is done.
            _removePendingByKey(txId);
            // A first attempt may have died after the sale landed but
            // before its ledger entry: a retry must not report success
            // while the debt is missing. Finish the khata leg instead.
            String? retryError;
            var retryPending = false;
            PendingWrite? retryPendingItem;
            if (isKhataPaymentMethod(existing.paymentMethod) &&
                customerId != null &&
                customerId.isNotEmpty) {
              final leg = await _recordKhataSaleEntry(
                sale: existing,
                customerId: customerId,
                customerName: customerName,
                khataNotes: khataNotes,
                // A retry of a sale whose leg is already pending
                // re-issues with THAT key, never fresh (see
                // _pendingLegKeyFor).
                entryKey: _pendingLegKeyFor(existing.id),
              );
              retryError = leg.error;
              retryPending = leg.unconfirmed;
              retryPendingItem = leg.pending;
            }
            return (
              sale: existing,
              khataError: retryError,
              khataPending: retryPending,
              khataPendingItem: retryPendingItem,
            );
          }
          saleId = existingId;
        }
      }
    }
    final String timestamp = entryDate == null
        ? DateTime.now().toIso8601String()
        : DateTime(entryDate.year, entryDate.month, entryDate.day, 12)
            .toIso8601String();

    final sale = Sale(
      id: saleId,
      subtotal: subtotal,
      discount: discount,
      tax: tax,
      total: total,
      paymentMethod: paymentMethod,
      amountTendered: amountTendered,
      changeGiven: changeGiven,
      timestamp: timestamp,
      storeBranch: 'Mobile POS App',
      userName: cashierName ?? 'Mobile Cashier',
      items: items,
      payments: [
        PaymentDetail(
          method: paymentMethod,
          amount: total,
        ),
      ],
      clientTxId: txId,
    );

    // 1. Push Sale transaction to Firebase, then verify it landed on
    // the server before reporting success. Bounded (12s write + ~5s
    // verify, inside the 25s UI bound): a stalled write must surface
    // as a failure the caller can retry (same clientTxId makes the
    // retry idempotent) instead of hanging the save forever — and a
    // `set()` that resolves is NOT proof the server has the sale
    // (2026-12-10 MQ case: the khata entry resolved, the receipt
    // showed, and the server never got it). A verified landing is the
    // only success; a failed attempt whose sale IS on the server also
    // returns normally (landed — report saved, not failed); an
    // unreadable verify reports the outcome as unknown, never success.
    // The pending key for this sale: the checkout-attempt id when the
    // caller passed one (the idempotency token), else the sale id.
    final pendingKey = txId ?? saleId;
    Future<PendingWrite> queueSalePending() => enqueuePendingWrite(
          _salePending(
            saleId: saleId,
            clientTxId: txId,
            items: items,
            subtotal: subtotal,
            discount: discount,
            tax: tax,
            total: total,
            paymentMethod: paymentMethod,
            amountTendered: amountTendered,
            changeGiven: changeGiven,
            cashierName: cashierName,
            customerId: customerId,
            customerName: customerName,
            customerPhone: customerPhone,
            khataNotes: khataNotes,
            entryDate: entryDate,
            timestampIso: timestamp,
          ),
        );
    try {
      await runWriteWithVerify(
        what: 'sale',
        attempt: () => _database
            .ref('${FirebasePaths.sales}/$saleId')
            .set(sale.toJson())
            .timeout(const Duration(seconds: 12)),
        verify: () =>
            _verifyNodeOnServer(_database.ref(FirebasePaths.saleById(saleId))),
      );
    } on WriteUnconfirmedException {
      // No usable connection (or the verify read failed): queue the
      // whole sale durably with the same attempt id instead of
      // losing it. The flush re-runs this same function; the
      // server-side claim dedups a sale that landed but never
      // confirmed.
      throw SaleWritePendingException(await queueSalePending());
    } on StateError {
      // The write returned but the server does not hold the sale
      // (the vanished-write case): queue it the same way.
      throw SaleWritePendingException(await queueSalePending());
    } catch (e) {
      // A write the server itself refused fails plainly and is never
      // queued; anything else is a connection failure — queue it.
      if (isServerRefusedWrite(e)) rethrow;
      throw SaleWritePendingException(await queueSalePending());
    }
    if (txId != null) _completedTxSales[txId] = sale;
    // Landed: a pending sale item for this attempt (a manual retry
    // of a pending sale, or the outbox flush) is done.
    _removePendingByKey(pendingKey);

    // 2. Decrement inventory for catalog items — one transaction per
    // DISTINCT product, concurrently, under the one shared deadline
    // ([_decrementStockForSale]). Was one sequential transaction per
    // LINE item: a 20-line cart paid 20 serial round trips before the
    // sale finished. See the method for the safety argument.
    final stockDeadline = DateTime.now().add(stockLoopBudget);
    final skippedStock = await _decrementStockForSale(items, stockDeadline);
    if (skippedStock.isNotEmpty) {
      print(
        'Inventory update skipped (stock-loop deadline '
        '${stockLoopBudget.inSeconds}s): $skippedStock',
      );
    }

    // 3. If payment is Khata (Udhaar / Credit), record in customer ledger.
    // The helper writes the entry, moves the balance optimistically
    // (cache + stored field, so the card shows it at once), then
    // recomputes authoritatively with a guard against the stale read
    // that stranded real debt at 0 (2026-12-10). It is also safe to
    // call twice for one sale (a retry finishes a missing leg instead
    // of doubling the debt).
    String? khataError;
    var khataPending = false;
    PendingWrite? khataPendingItem;
    if (isKhataPaymentMethod(paymentMethod)) {
      if (customerId == null || customerId.isEmpty) {
        khataError =
            'No customer was picked for this Khata sale, so no ledger entry was created.';
      } else {
        final leg = await _recordKhataSaleEntry(
          sale: sale,
          customerId: customerId,
          customerName: customerName,
          khataNotes: khataNotes,
          // A retry of a sale whose leg is already pending re-issues
          // with THAT key, never fresh (see _pendingLegKeyFor).
          entryKey: _pendingLegKeyFor(sale.id),
        );
        khataError = leg.error;
        khataPending = leg.unconfirmed;
        khataPendingItem = leg.pending;
      }
    }

    // The sale is written (khata trouble or not): announce it to the
    // debounced auto-backup scheduler. Never throws into the sale flow.
    try {
      BackupTriggerBus.onSaleSaved?.call();
    } catch (_) {}
    return (
      sale: sale,
      khataError: khataError,
      khataPending: khataPending,
      khataPendingItem: khataPendingItem,
    );
  }

  /// The khata bill for one batch-paste udhaar line (v2.7.208):
  /// a general-items sale on 'Khata (Udhaar)', customer stamped,
  /// carrying [timestampIso] (today now, or noon on the backdated
  /// book date, or — repair — the already-pasted entry's own
  /// timestamp), so the goods count in that day's udhaarBills and
  /// total sale exactly like a checkout khata bill. No stock moves
  /// (productId 0 is excluded from stock decrements by
  /// construction) and no cash moves.
  ///
  /// Idempotent by [entryKey]: the deterministic attempt id
  /// ([batchSaleClientTxId]) claims exactly one sale, so a retry,
  /// an offline flush, or a re-run of the repair can never mint a
  /// second bill for the same line/entry — the sale can never
  /// double-count. [createLedgerEntry] true (fresh paste) also
  /// writes the sale-linked ledger leg through
  /// [_recordKhataSaleEntry] (its own guard makes a retry finish
  /// a missing leg instead of doubling the debt); false (repair
  /// of an already-pasted entry) writes NO ledger entry — the
  /// debt already stands, only the missing bill is created, and
  /// the day model matches the existing entry to this sale
  /// (same customer, amount, day) counting it exactly once.
  ///
  /// Offline/unconfirmed: throws [SaleWritePendingException] with
  /// the bill durably queued (same attempt id); the flush re-runs
  /// this method. A leg that cannot be server-verified returns
  /// khataPending, never a silent success.
  Future<
      ({
        Sale sale,
        String? khataError,
        bool khataPending,
        PendingWrite? khataPendingItem,
      })> recordBatchKhataUdhaarBill({
    required String customerId,
    required String customerName,
    required double amount,
    required String timestampIso,
    required String entryKey,
    required bool createLedgerEntry,
    String? note,
  }) async {
    final txId = batchSaleClientTxId(entryKey);
    final items = [
      SaleItem(
        productId: 0,
        productName: 'General items',
        productCategory: 'General',
        quantity: 1,
        price: amount,
      ),
    ];
    final khataNotes = (note == null || note.isEmpty)
        ? kBatchKhataPasteNotesMarker
        : '$kBatchKhataPasteNotesMarker: $note';

    Future<
        ({
          Sale sale,
          String? khataError,
          bool khataPending,
          PendingWrite? khataPendingItem,
        })> finish(Sale sale) async {
      if (!createLedgerEntry) {
        return (
          sale: sale,
          khataError: null,
          khataPending: false,
          khataPendingItem: null,
        );
      }
      final leg = await _recordKhataSaleEntry(
        sale: sale,
        customerId: customerId,
        customerName: customerName,
        khataNotes: khataNotes,
        entryKey: _pendingLegKeyFor(sale.id),
      );
      return (
        sale: sale,
        khataError: leg.error,
        khataPending: leg.unconfirmed,
        khataPendingItem: leg.pending,
      );
    }

    var saleId = DateTime.now().millisecondsSinceEpoch.toString();
    final cached = _completedTxSales[txId];
    if (cached != null) return finish(cached);
    if (!isOffline) {
      final existingId = await _txStore.claim(txId, saleId);
      if (existingId != null) {
        final fetched = await getSaleById(existingId);
        final existing =
            (fetched != null && !fetched.isEmptyRead) ? fetched : null;
        if (existing != null) {
          _completedTxSales[txId] = existing;
          _removePendingByKey(txId);
          return finish(existing);
        }
        // Claimed but never landed: finish under the claimed id.
        saleId = existingId;
      }
    }

    final sale = Sale(
      id: saleId,
      subtotal: amount,
      discount: 0,
      tax: 0,
      total: amount,
      paymentMethod: 'Khata (Udhaar)',
      amountTendered: 0,
      changeGiven: 0,
      timestamp: timestampIso,
      storeBranch: 'Mobile POS App',
      userName: 'Batch khata paste',
      customerId: customerId,
      customerName: customerName,
      items: items,
      payments: [PaymentDetail(method: 'Khata (Udhaar)', amount: amount)],
      clientTxId: txId,
    );

    Future<PendingWrite> queueSalePending() => enqueuePendingWrite(
          _salePending(
            saleId: saleId,
            clientTxId: txId,
            items: items,
            subtotal: amount,
            discount: 0,
            tax: 0,
            total: amount,
            paymentMethod: 'Khata (Udhaar)',
            amountTendered: 0,
            changeGiven: 0,
            cashierName: 'Batch khata paste',
            customerId: customerId,
            customerName: customerName,
            customerPhone: null,
            khataNotes: khataNotes,
            entryDate: DateTime.tryParse(timestampIso),
            timestampIso: timestampIso,
            batchEntryKey: entryKey,
            createLedgerEntry: createLedgerEntry,
            batchNote: note,
          ),
        );
    try {
      await runWriteWithVerify(
        what: 'sale',
        attempt: () => _database
            .ref('${FirebasePaths.sales}/$saleId')
            .set(sale.toJson())
            .timeout(const Duration(seconds: 12)),
        verify: () =>
            _verifyNodeOnServer(_database.ref(FirebasePaths.saleById(saleId))),
      );
    } on WriteUnconfirmedException {
      throw SaleWritePendingException(await queueSalePending());
    } on StateError {
      throw SaleWritePendingException(await queueSalePending());
    } catch (e) {
      if (isServerRefusedWrite(e)) rethrow;
      throw SaleWritePendingException(await queueSalePending());
    }
    _completedTxSales[txId] = sale;
    _removePendingByKey(txId);
    try {
      BackupTriggerBus.onSaleSaved?.call();
    } catch (_) {}
    return finish(sale);
  }

  /// Decrement stock for one sale: one RTDB transaction per DISTINCT
  /// product, run concurrently under the one shared [stockLoopBudget]
  /// deadline (v2.7.199). Returns the product ids whose decrement was
  /// skipped (deadline exhausted) so the caller can name them.
  ///
  /// Was: one sequential transaction per LINE item — a 20-line cart
  /// paid 20 serial round trips (~1–3s each) before the sale
  /// finished, and the same product on two lines paid twice. Lines
  /// are now grouped first ([groupStockDecrements] — same result,
  /// fewer transactions) and the per-product transactions run
  /// together, so the loop costs ~one transaction instead of the sum.
  ///
  /// Safety (the v2.7.197 review called parallelisation "unsafe"
  /// without proof — here is the proof): an RTDB transaction is
  /// atomic per location and auto-retries on conflict, so concurrent
  /// transactions on DIFFERENT product nodes cannot interfere; and
  /// same-node concurrency is gone by construction, because grouping
  /// leaves exactly one transaction per product. The handler is a
  /// pure function of the current stock (current − qty, clamped at
  /// 0), so a retry re-reads the latest value and still applies
  /// exactly once. The Phase 3 contract is unchanged: this is still
  /// the PHONE side of stock sync (a transaction, never an absolute
  /// set or get-then-update), the desktop still reconciles as
  /// server-side increments, and a manual recount is still the only
  /// absolute stock write. Each transaction stays best-effort: a
  /// failure or timeout skips that product and names it, never the
  /// sale. The loop's wall time is recorded
  /// (`checkout.stockLoop`) for the perf-timings recorder.
  Future<List<int>> _decrementStockForSale(
    List<SaleItem> items,
    DateTime stockDeadline,
  ) async {
    final decrements = groupStockDecrements(items);
    if (decrements.isEmpty) return const [];
    final stopwatch = Stopwatch()..start();
    final skipped = <int>[];
    await Future.wait(decrements.entries.map((entry) async {
      final pid = entry.key;
      final qty = entry.value;
      try {
        final slice = stockTxSlice(stockDeadline.difference(DateTime.now()));
        if (slice <= Duration.zero) {
          skipped.add(pid);
          return;
        }
        final prodRef = _database.ref('${FirebasePaths.products}/$pid/stock');
        await prodRef
            .runTransaction((current) {
              final currentStock = current is int
                  ? current
                  : (int.tryParse(current?.toString() ?? '0') ?? 0);
              final newStock = (currentStock - qty).clamp(0, 999999);
              return Transaction.success(newStock);
            })
            .timeout(slice);
      } catch (e) {
        print('Inventory update warning for product $pid: $e');
      }
    }));
    stopwatch.stop();
    PerfTimings.record('checkout.stockLoop', stopwatch.elapsed);
    return skipped;
  }

  /// Delete a transaction/sale from Firebase Realtime Database
  Future<void> deleteSale(String saleId) async {
    // Bounded (v2.7.152): an unbounded remove hung the delete path.
    await _database
        .ref('${FirebasePaths.sales}/$saleId')
        .remove()
        .timeout(const Duration(seconds: 10));
    _cachedSales?.removeWhere((s) => s.id == saleId);
  }

  /// Move a cash sale onto Khata: re-bucket the sale record to
  /// 'Khata (Udhaar)' and create the linked ledger entry for
  /// [customerId], exactly as a fresh Khata checkout would have.
  ///
  /// Built for the payment-sheet retry bug (2026-12-05): the sheet
  /// reset its method to Cash on reopen, so a Khata sale saved as
  /// cash with no ledger trace. The correction must move the amount
  /// between buckets without changing the day total or the stock:
  /// no new sale is written, no stock move runs, and the entry
  /// carries the sale's own timestamp so it counts on the sale's day.
  ///
  /// Fail-closed guards: the sale must exist and still be cash-like;
  /// a sale that already has a linked khata entry for the customer
  /// is refused (a second entry would double the debt), which also
  /// makes a double-tap safe — the second attempt finds the first
  /// attempt's entry and refuses. When the ledger write fails, the
  /// sale record is rolled back to its original method so a
  /// khata-method sale is never left without its ledger entry.
  /// Returns the created ledger entry key.
  Future<String> moveSaleToKhata({
    required String saleId,
    required String customerId,
    String? customerName,
    String? customerPhone,
  }) async {
    final sale = await getSaleById(saleId);
    // An all-zero read is a stale re-read, not a real sale (2026-12-12:
    // a one-shot re-read returned total 0, no items, no payments for a
    // bill the server held in full) — refuse it as "not found" instead
    // of flipping the sale's method and writing a Rs. 0 leg for it.
    if (sale == null || sale.isEmptyRead) {
      throw StateError('Sale $saleId was not found.');
    }
    if (isKhataPaymentMethod(sale.paymentMethod)) {
      throw StateError('Sale $saleId is already on Khata.');
    }
    if (!isCashMethod(sale.paymentMethod)) {
      throw StateError(
        'Only cash sales can be moved to Khata '
        '(this one is ${sale.paymentMethod}).',
      );
    }
    final legs = sale.payments;
    if (legs != null && legs.isNotEmpty && !isCashMethod(legs.first.method)) {
      throw StateError(
        'Sale $saleId has an inconsistent payment record; refusing to move it.',
      );
    }
    // Server-truth already-linked check (REST first, SDK fallback):
    // a stale SDK snapshot hiding a leg would write a second leg for
    // one sale. See [_linkedEntryKeyForSale].
    if (await _linkedEntryKeyForSale(customerId, saleId) != null) {
      throw StateError(
        'Sale $saleId already has a khata ledger entry for this customer.',
      );
    }

    final moved = sale.withKhataMethod();
    final originalMethod = sale.paymentMethod;
    final originalPayments =
        sale.payments?.map((p) => p.toJson()).toList();
    final saleRef = _database.ref(FirebasePaths.saleById(saleId));
    // Bounded (v2.7.158): the re-bucket update and the ledger write
    // must fail plainly on a stall instead of holding the move; the
    // rollback below is bounded the same way.
    await saleRef.update({
      'payment_method': moved.paymentMethod,
      'payments': moved.payments!.map((p) => p.toJson()).toList(),
      'customer_id': customerId,
      if ((customerName ?? sale.customerName) != null)
        'customer_name': customerName ?? sale.customerName,
      if ((customerPhone ?? sale.customerPhone) != null)
        'customer_phone': customerPhone ?? sale.customerPhone,
    }).timeout(const Duration(seconds: 10));

    final entryKey =
        'khata_sale_${saleId}_${DateTime.now().millisecondsSinceEpoch}';
    try {
      final itemsNote = (sale.items == null || sale.items!.isEmpty)
          ? 'Mobile POS Checkout'
          : 'Mobile POS Checkout: ${sale.items!.map((i) => '${i.quantity}x ${i.productName}').join(', ')}';
      await _database.ref(FirebasePaths.khataEntry(customerId, entryKey)).set(
            khataSaleEntryJson(
              entryKey: entryKey,
              saleId: saleId,
              customerId: customerId,
              amount: sale.total,
              notes: itemsNote,
              timestamp: sale.timestamp,
              createdAt: DateTime.now().toIso8601String(),
              customerName: customerName ?? sale.customerName,
            ),
          ).timeout(const Duration(seconds: 10));
    } catch (e) {
      // Roll the sale record back: a khata-method sale with no ledger
      // entry would strand the debt. Best-effort; the error surfaces.
      try {
        await saleRef.update({
          'payment_method': originalMethod,
          if (originalPayments != null) 'payments': originalPayments,
        }).timeout(const Duration(seconds: 5));
      } catch (_) {}
      rethrow;
    }

    // Balance recompute, guarded like the other khata write paths:
    // the just-written entry must be in the snapshot, or the balance
    // is computed from the snapshot plus the known entry and never
    // below the optimistic figure — a stale read must never strand
    // real debt at 0 (2026-12-10). The cache moves too, so the card
    // shows the entry at once.
    try {
      final skipCustomerWrite = await _isUnpromotedQuickKey(customerId);
      final base = _khataBalanceCache[customerId] ??
          await _storedKhataBalance(customerId);
      if (base != null) {
        await _optimisticKhataBalance(customerId, base + sale.total);
      }
      final calc = await _authoritativeKhataBalance(
        customerId,
        mustContainKey: entryKey,
        knownEntryDelta: sale.total,
        floor: base != null ? base + sale.total : null,
      );
      // v2.7.166: the optimistic value is the persist fallback when
      // the ledger could not be re-read — the pre-.166 optimistic
      // server write landed it in exactly that case.
      await _persistKhataBalance(
        customerId,
        calc ?? (base != null ? base + sale.total : null),
        skipCustomerWrite: skipCustomerWrite,
      );
    } catch (e) {
      print('Move-to-Khata balance recompute warning: $e');
    }

    final cached = _cachedSales;
    if (cached != null) {
      final index = cached.indexWhere((s) => s.id == saleId);
      if (index >= 0) {
        // The cached copy must match the record: same re-bucketed
        // method/legs, plus the picked customer's attribution.
        cached[index] = Sale(
          id: moved.id,
          subtotal: moved.subtotal,
          tax: moved.tax,
          discount: moved.discount,
          total: moved.total,
          paymentMethod: moved.paymentMethod,
          amountTendered: moved.amountTendered,
          changeGiven: moved.changeGiven,
          timestamp: moved.timestamp,
          storeBranch: moved.storeBranch,
          userId: moved.userId,
          userName: moved.userName,
          customerId: customerId,
          customerName: customerName ?? moved.customerName,
          customerPhone: customerPhone ?? moved.customerPhone,
          items: moved.items,
          payments: moved.payments,
          clientTxId: moved.clientTxId,
        );
      }
    }
    try {
      BackupTriggerBus.onSaleSaved?.call();
    } catch (_) {}
    return entryKey;
  }

  /// Link an already-Khata sale that has no ledger entry to a
  /// customer: write the missing sale-linked leg for [customerId]
  /// without touching the sale record itself.
  ///
  /// Built for the v2.7.185 consequence (2026-12-12): on .185,
  /// `_removePendingByKey` threw after the sale landed and aborted
  /// `processMobileSale` before step 3, so khata bills saved as
  /// walk-in with no ledger entry — and the sale carries no customer
  /// fields, so only the shopkeeper can say who the bill was for.
  /// The leg is goods on credit, NOT a Money loan: it moves no cash,
  /// no drawer, no pile — the sale already counts in Bills, the leg
  /// only records who owes it. The entry carries the sale's own
  /// timestamp, so it counts on the sale's day (a backdated bill
  /// links onto its backdated day).
  ///
  /// [amount] is the credit leg to record — the Day Udhaar row's
  /// amount (the sale total minus its cash/online legs); for a
  /// full-khata bill that is the sale total. Refused when the amount
  /// is not positive or exceeds the bill as corroborated by the
  /// sale's own data ([linkAmountRefusal]).
  ///
  /// [sale] is the already-loaded Sale the Day Udhaar screen holds
  /// (v2.7.196): the screen's sales list comes from the stream,
  /// which parses the sale correctly, so the supplied sale is the
  /// trustworthy source for the guard and the leg. The one-shot SDK
  /// re-read in [getSaleById] returned an all-zero sale (total 0, no
  /// items, no payments) for 1797090829616 on .194 AND .195 while the
  /// server holds the sale in full and the stream parses it — both
  /// releases trusted that re-read, so both refused the link. The
  /// re-read is now only a fallback when no Sale is supplied; the
  /// link never depends on it.
  ///
  /// Fail-closed idempotency: a sale that already has a linked khata
  /// entry for the customer is refused (a second entry would double
  /// the debt), which also makes a double-tap safe — the second
  /// attempt finds the first attempt's entry and refuses. The write
  /// itself reuses `_recordKhataSaleEntry`, whose guard + server
  /// verify is the second layer: a leg already on the server is
  /// never written twice. Returns the created ledger entry key
  /// together with the write outcome (`error` / `unconfirmed` /
  /// `pending`, same meanings as `_recordKhataSaleEntry`).
  Future<({
    String? error,
    bool unconfirmed,
    PendingWrite? pending,
    String? entryKey,
  })> linkSaleToCustomer({
    required String saleId,
    required String customerId,
    String? customerName,
    required double amount,
    Sale? sale,
  }) async {
    // Prefer the already-loaded Sale: it comes from the sales stream,
    // which parses the bill correctly. The one-shot re-read is only
    // a fallback, and a fallback that returns an all-zero sale is
    // still refused by the guard below — never silently linked.
    final loadedSale = sale ?? await getSaleById(saleId);
    if (loadedSale == null) {
      throw StateError('Sale $saleId was not found.');
    }
    // The Day Udhaar row amount is computed from this same sale and
    // is trustworthy input — it is the amount to link, not a reason
    // to re-read and refuse. The guard only ever refuses an amount
    // no figure in the sale corroborates.
    final refusal = linkAmountRefusal(loadedSale, amount);
    if (refusal != null) {
      throw StateError(refusal);
    }
    // Server-truth already-linked check (REST first, SDK fallback):
    // a stale SDK snapshot hiding a leg would write a second leg for
    // one sale. See [_linkedEntryKeyForSale].
    if (await _linkedEntryKeyForSale(customerId, saleId) != null) {
      throw StateError(
        'Sale $saleId already has a khata ledger entry for this customer.',
      );
    }
    final entryKey = _pendingLegKeyFor(saleId) ??
        'khata_sale_${saleId}_${DateTime.now().millisecondsSinceEpoch}';
    final leg = await _recordKhataSaleEntry(
      // The leg records the credit portion only: a full-khata bill's
      // total, a split bill's khata share. The copied sale keeps the
      // sale's id, timestamp and items, so the entry, the balance
      // math and a later outbox replay all see the same amount.
      sale: loadedSale.copyWith(total: amount),
      customerId: customerId,
      customerName: customerName,
      khataNotes: 'Linked from Day Udhaar',
      entryKey: entryKey,
    );
    return (
      error: leg.error,
      unconfirmed: leg.unconfirmed,
      pending: leg.pending,
      entryKey: entryKey,
    );
  }

  /// Get real-time stream of dedicated Daily Closings
  Stream<List<DailyClosingModel>> getDailyClosingsStream() {
    return _dailyClosingsCollection.stream;
  }

  /// Live drawer summary for [day] (local calendar day). Combines the
  /// sales, expenses, purchase-order, khata, customer and daily-closings
  /// streams and recomputes whenever any of them emits. The cash rules
  /// live in models/daily_cash.dart; the counted closing figure from a
  /// Daily Closing record is comparison-only and never part of the math.
  /// Live stream of manual drawer corrections (see daily_cash.dart).
  /// An empty node yields an empty list, never an error.
  Stream<List<DailyCashAdjustment>> getDailyCashAdjustmentsStream() {
    _ensureNamespaceBindings();
    // Shared (v2.7.231): one listener + parse, replayed.
    return (_adjustmentsShared ??=
            SharedReplayStream<List<DailyCashAdjustment>>(
      () => _database
          .ref(FirebasePaths.dailyCashAdjustments)
          .onValue
          .map((event) {
      final data = event.snapshot.value;
      if (data == null) return <DailyCashAdjustment>[];
      final out = <DailyCashAdjustment>[];
      if (data is Map) {
        data.forEach((key, value) {
          if (value is Map) {
            out.add(DailyCashAdjustment.fromMap(
                key.toString(), Map<dynamic, dynamic>.from(value)));
          }
        });
      } else if (data is List) {
        for (var i = 0; i < data.length; i++) {
          final value = data[i];
          if (value is Map) {
            out.add(DailyCashAdjustment.fromMap(
                i.toString(), Map<dynamic, dynamic>.from(value)));
          }
        }
      }
      return out;
          }),
    ))
        .stream;
  }

  /// Mints a push key under `daily_cash_adjustments` without writing:
  /// the correction dialog keeps it for the sheet's lifetime, and an
  /// undo keeps its `undo_<originalId>` key, so a retry after an
  /// unconfirmed write reuses the same node and can never double-add
  /// the correction. Push keys are minted client-side; minting alone
  /// writes nothing.
  String mintDailyCashAdjustmentId() =>
      _database.ref(FirebasePaths.dailyCashAdjustments).push().key ?? '';

  /// Save a manual correction for [day]. [amount] is signed:
  /// positive adds cash, negative removes it. [bucket] is which cash
  /// the correction targets (v2.7.200): the drawer (the default, and
  /// what every record written before the bucket existed means) or
  /// yesterday's saved cash (the pile). The timestamp is noon local
  /// on [day], so the correction buckets to that day under the
  /// UTC-to-local rule every other writer uses.
  ///
  /// Server-verified (v2.7.200): the write is only reported saved
  /// once a fresh REST read holds the node ([runWriteWithVerify],
  /// the same guard the cash-movement write uses) — the bare
  /// `push().set()` it replaced could resolve from the local copy
  /// while the server never got the correction. A refused write
  /// (e.g. the database rules for the node have not been deployed
  /// yet) throws and the caller surfaces it; an outcome that cannot
  /// be established throws [WriteUnconfirmedException] and the
  /// caller retries with the SAME [adjustmentId], so the retry
  /// writes the same node and can never double-add. No new rules
  /// are needed for the `bucket` field: the node has no field
  /// whitelist, only read/write.
  Future<void> addDailyCashAdjustment({
    required DateTime day,
    required double amount,
    required String reason,
    CorrectionBucket bucket = CorrectionBucket.drawer,
    String? adjustmentId,
  }) async {
    final at = DateTime(day.year, day.month, day.day, 12);
    final id = (adjustmentId ?? '').trim();
    final ref = id.isEmpty
        ? _database.ref(FirebasePaths.dailyCashAdjustments).push()
        : _database.ref('${FirebasePaths.dailyCashAdjustments}/$id');
    final what = bucket == CorrectionBucket.saved
        ? 'saved cash correction'
        : 'drawer correction';
    await runWriteWithVerify(
      attempt: () => ref.set({
        'amount': amount,
        'reason': reason,
        'timestamp': at.toIso8601String(),
        'logged_by': 'Mobile Admin',
        'bucket': bucket.name,
      }).timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeOnServer(ref),
      what: what,
    );
  }

  /// Live stream of pool transfers / owner draws (see daily_cash.dart).
  /// An empty node yields an empty list, never an error. Records with
  /// an unrecognised kind or a non-positive amount are skipped — the
  /// direction must never be guessed. Until the `cash_movements`
  /// rules line is deployed the read is refused and callers degrade
  /// to "no movements", exactly like the corrections node.
  Stream<List<CashMovement>> getCashMovementsStream() {
    _ensureNamespaceBindings();
    // Shared (v2.7.231): one listener + parse, replayed.
    return (_cashMovementsShared ??=
            SharedReplayStream<List<CashMovement>>(
      () => _database.ref(FirebasePaths.cashMovements).onValue.map((event) {
      final data = event.snapshot.value;
      if (data == null) return <CashMovement>[];
      final out = <CashMovement>[];
      if (data is Map) {
        data.forEach((key, value) {
          if (value is Map) {
            final m = CashMovement.tryFromMap(
              key.toString(),
              Map<dynamic, dynamic>.from(value),
            );
            if (m != null) out.add(m);
          }
        });
      } else if (data is List) {
        for (var i = 0; i < data.length; i++) {
          final value = data[i];
          if (value is Map) {
            final m = CashMovement.tryFromMap(
              i.toString(),
              Map<dynamic, dynamic>.from(value),
            );
            if (m != null) out.add(m);
          }
        }
      }
      return out;
          }),
    ))
        .stream;
  }

  /// Save a pool transfer / owner draw for [day]. [amount] must be
  /// positive. The timestamp is noon local on [day], so the movement
  /// buckets to that day under the UTC-to-local rule every other
  /// writer uses. [sourcePool] is 'cash' or 'online' and is only
  /// meaningful for owner draws. Throws when the write is refused
  /// (e.g. the database rules for the new node have not been
  /// deployed yet) — the caller surfaces it.
  /// v2.7.154: the write is server-verified before success is reported
  /// (the MQ lesson — a `set()` resolving is not proof the server has
  /// it). [movementId] is the idempotency key, minted once per dialog by
  /// the caller: a retry after a stalled write reuses it, so it can
  /// never record the movement twice. Null keeps the old push-key
  /// behaviour for legacy callers.
  Future<void> addCashMovement({
    required DateTime day,
    required CashMovementKind kind,
    required String sourcePool,
    required double amount,
    required String note,
    // v2.7.96: which cash the movement came out of ('today' or
    // 'saved'), recorded at entry time. Display only — the pool
    // booking is unchanged — so null for legacy callers.
    String? cashSource,
    String? movementId,
  }) async {
    final at = DateTime(day.year, day.month, day.day, 12);
    final ref = movementId != null
        ? _database.ref('${FirebasePaths.cashMovements}/$movementId')
        : _database.ref(FirebasePaths.cashMovements).push();
    // The idempotency key is the caller-provided id when present, else
    // the push key — push keys are minted client-side once, so
    // re-issuing with the same key writes the same node and can never
    // double-add the movement.
    final String resolvedMovementId = movementId ?? ref.key ?? '';
    final payload = {
      'kind': kind.name,
      'source_pool': sourcePool,
      'amount': amount,
      'note': note,
      'timestamp': at.toIso8601String(),
      'logged_by': 'Mobile Admin',
      if (cashSource != null) 'cash_source': cashSource,
    };
    Future<PendingWrite> queueCashPending() => enqueuePendingWrite(
          _cashMovementPending(
            movementId: resolvedMovementId,
            kind: kind,
            sourcePool: sourcePool,
            amount: amount,
            note: note,
            cashSource: cashSource,
            timestampIso: at.toIso8601String(),
            day: day,
          ),
        );
    try {
      await runWriteWithVerify(
        attempt: () =>
            ref.set(payload).timeout(const Duration(seconds: 12)),
        verify: () => _verifyNodeOnServer(ref),
        what: 'cash movement',
      );
    } on WriteUnconfirmedException {
      throw CashMovementWritePendingException(await queueCashPending());
    } on StateError {
      throw CashMovementWritePendingException(await queueCashPending());
    } catch (e) {
      if (isServerRefusedWrite(e)) rethrow;
      throw CashMovementWritePendingException(await queueCashPending());
    }
    _removePendingByKey('cash_$resolvedMovementId');
  }

  /// One-shot snapshot of the business collections for a full-data
  /// backup export. Licensing, user and session nodes are deliberately
  /// NOT included: a backup file gets shared around, and those nodes
  /// must never travel in one. Each node is read separately so one
  /// denied node (e.g. daily_cash_adjustments before its rules deploy)
  /// degrades to an _error entry instead of failing the whole export.
  Future<Map<String, dynamic>> fetchBusinessDataForExport() async {
    final nodes = <String, String>{
      'sales': FirebasePaths.sales,
      'products': FirebasePaths.products,
      'customers': FirebasePaths.customers,
      'customer_khata': FirebasePaths.khata,
      'expenses': FirebasePaths.expenses,
      'vendors': FirebasePaths.vendors,
      'purchase_orders': FirebasePaths.purchaseOrders,
      'daily_closings': FirebasePaths.dailyClosings,
      'items_to_bring': FirebasePaths.itemsToBring,
      'daily_cash_adjustments': FirebasePaths.dailyCashAdjustments,
      'cash_movements': FirebasePaths.cashMovements,
      // Delete markers: without them a restored snapshot could bring
      // back customers and khata entries that were deleted on purpose.
      'deleted_customers': FirebasePaths.deletedCustomers,
      'deleted_khata_entries': FirebasePaths.deletedKhataEntries,
    };
    final entries = await Future.wait(nodes.entries.map((e) async {
      try {
        // Bounded (v2.7.158): one denied or stalled node degrades to
        // an _error entry instead of hanging the whole export; the
        // reads run concurrently, so the wall time is one timeout,
        // not thirteen.
        final snap = await _database
            .ref(e.value)
            .get()
            .timeout(const Duration(seconds: 30));
        return MapEntry(e.key, snap.value);
      } catch (err) {
        return MapEntry(e.key, {'_error': err.toString()});
      }
    }));
    return Map.fromEntries(entries);
  }

  Stream<DailyCashSummary> getDailyCashStream(DateTime day) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final controller = StreamController<DailyCashSummary>.broadcast();
    List<Sale>? sales;
    List<ExpenseModel>? expenses;
    List<PurchaseOrderModel>? orders;
    List<KhataCashEntry>? khata;
    List<CustomerModel>? customers;
    List<DailyClosingModel>? closings;
    List<DailyCashAdjustment>? adjustments;
    List<CashMovement>? movements;
    var started = false;
    final subscriptions = <StreamSubscription>[];

    void _emitDailyCashBody() {
      final names = <String, String>{};
      for (final c in customers!) {
        names[c.id.toString()] = c.name;
        names[c.dbKey] = c.name;
      }
      // Quick-khata ledgers have no customer record, so their display
      // names come from the entries themselves; without this, Daily
      // Cash events for quick ledgers fall back to 'Customer <key>'.
      for (final k in khata!) {
        if (k.quickName.isNotEmpty) {
          names.putIfAbsent(k.customerId, () => k.quickName);
        }
      }
      // One shared computation: the event mapping lives in
      // buildCashFlowEvents (daily_cash.dart) so the Daily Cash page
      // and the dashboard closing card can never drift apart. The
      // online list is passed too (v2.7.44): the Daily Cash screen
      // shows the ONLINE IN section and the carried-forward balances
      // from the same summary.
      final events = buildCashFlowEvents(
        sales: sales!,
        expenses: expenses!,
        orders: orders!,
        khata: khata!,
        customerNames: names,
        adjustments: adjustments!,
      );
      final onlineEvents = buildOnlineFlowEvents(
        sales: sales!,
        expenses: expenses!,
        orders: orders!,
        khata: khata!,
        customerNames: names,
      );
      controller.add(
        summarizeDailyCash(
          dayStart,
          events,
          countedClosingsByDay: countedClosingsByDay(closings!),
          onlineEvents: onlineEvents,
          onlineClosingAmountsByDay: onlineClosingAmountsByDay(closings!),
          closingRecordsByDay: latestClosingsByDay(closings!),
          movements: movements!,
        ),
      );
    }

    void emitIfReady() {
      if (sales == null ||
          expenses == null ||
          orders == null ||
          khata == null ||
          customers == null ||
          closings == null ||
          adjustments == null ||
          movements == null ||
          controller.isClosed) {
        return;
      }
      // A single malformed record must never kill the screen: if the
      // shared computation throws on the live data, degrade to an
      // empty day for this emission (the next source change retries)
      // and log the error for diagnosis. Figures for well-formed data
      // are untouched — the helper above is the existing computation,
      // verbatim.
      try {
        _emitDailyCashBody();
      } catch (e, st) {
        print('getDailyCashStream: degrading to empty day: $e $st');
        if (!controller.isClosed) {
          controller.add(
            DailyCashSummary(
              day: dayStart,
              openingCash: 0,
              cashSales: 0,
              cashSaleCount: 0,
              khataReceived: 0,
              khataReceivedCount: 0,
              khataLoans: 0,
              khataLoanCount: 0,
              vendorPayments: 0,
              vendorPaymentCount: 0,
              expenses: 0,
              expenseCount: 0,
              adjustmentsIn: 0,
              adjustmentInCount: 0,
              adjustmentsOut: 0,
              adjustmentOutCount: 0,
              countedClosing: null,
              todaysEvents: const [],
              hasHistory: false,
            ),
          );
        }
      }
    }

    controller.onListen = () {
      if (started) return;
      started = true;
      subscriptions.addAll([
        getSalesStream().listen(
          (v) {
            sales = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash sales stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            sales = <Sale>[];
            emitIfReady();
          },
        ),
        getExpensesStream().listen(
          (v) {
            expenses = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash expenses stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            expenses = <ExpenseModel>[];
            emitIfReady();
          },
        ),
        getPurchaseOrdersStream().listen(
          (v) {
            orders = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash orders stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            orders = <PurchaseOrderModel>[];
            emitIfReady();
          },
        ),
        getAllKhataEntriesStream().listen(
          (v) {
            khata = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash khata stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            khata = <KhataCashEntry>[];
            emitIfReady();
          },
        ),
        getCustomersStream().listen(
          (v) {
            customers = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash customers stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            customers = <CustomerModel>[];
            emitIfReady();
          },
        ),
        getDailyClosingsStream().listen(
          (v) {
            closings = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash closings stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            closings = <DailyClosingModel>[];
            emitIfReady();
          },
        ),
        getDailyCashAdjustmentsStream().listen(
          (v) {
            adjustments = v;
            emitIfReady();
          },
          // The corrections node needs a rules deploy; until then the
          // read is refused. Degrade to "no corrections" instead of
          // hanging the whole page on one missing node.
          onError: (e) {
            print('Daily cash adjustments stream error: $e');
            adjustments = [];
            emitIfReady();
          },
        ),
        getCashMovementsStream().listen(
          (v) {
            movements = v;
            emitIfReady();
          },
          // Same degrade as the corrections node: a refused
          // cash_movements node (rules not deployed yet) means "no
          // movements", never a hung stream.
          onError: (e) {
            print('Daily cash movements stream error: $e');
            movements = [];
            emitIfReady();
          },
        ),
      ]);
    };
    controller.onCancel = () async {
      // Re-listenable: a StreamBuilder that unmounts and remounts
      // (date navigation, mode toggle) must re-attach cleanly instead
      // of throwing "Stream has already been listened to". Reset the
      // start-once flag and the cached lists so the next listen
      // replays every source from scratch. Snapshot the subscription
      // list first: a re-listen racing these cancels must not have
      // its fresh subscriptions wiped by the trailing clear().
      started = false;
      sales = null;
      expenses = null;
      orders = null;
      khata = null;
      customers = null;
      closings = null;
      adjustments = null;
      movements = null;
      final toCancel = subscriptions.toList();
      subscriptions.clear();
      for (final s in toCancel) {
        await s.cancel();
      }
    };
    return controller.stream;
  }

  /// Per-day Daily Cash summary WITH the online section, for the
  /// dashboard's Total Online / Total Offline tap detail (v2.7.32).
  /// [getDailyCashStream] deliberately reads cash only (the Daily Cash
  /// drawer view), so a detail that must show the online side needs
  /// its own stream: the same seven sources and the same shared
  /// computation, plus the online event list — exactly as
  /// [getLatestDailyCashStream] builds it, but summarized for the
  /// requested [day] instead of the latest activity day. No new
  /// computation: [buildCashFlowEvents], [buildOnlineFlowEvents] and
  /// [summarizeDailyCash] are shared verbatim, so the detail can never
  /// disagree with the Daily Closing card.
  Stream<DailyCashSummary> getDailyCashDetailStream(DateTime day) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final controller = StreamController<DailyCashSummary>.broadcast();
    List<Sale>? sales;
    List<ExpenseModel>? expenses;
    List<PurchaseOrderModel>? orders;
    List<KhataCashEntry>? khata;
    List<CustomerModel>? customers;
    List<DailyClosingModel>? closings;
    List<DailyCashAdjustment>? adjustments;
    List<CashMovement>? movements;
    var started = false;
    final subscriptions = <StreamSubscription>[];

    void _emitDailyCashDetailBody() {
      final names = <String, String>{};
      for (final c in customers!) {
        names[c.id.toString()] = c.name;
        names[c.dbKey] = c.name;
      }
      // Quick-khata ledgers have no customer record, so their display
      // names come from the entries themselves; without this, Daily
      // Cash events for quick ledgers fall back to 'Customer <key>'.
      for (final k in khata!) {
        if (k.quickName.isNotEmpty) {
          names.putIfAbsent(k.customerId, () => k.quickName);
        }
      }
      final events = buildCashFlowEvents(
        sales: sales!,
        expenses: expenses!,
        orders: orders!,
        khata: khata!,
        customerNames: names,
        adjustments: adjustments!,
      );
      final onlineEvents = buildOnlineFlowEvents(
        sales: sales!,
        expenses: expenses!,
        orders: orders!,
        khata: khata!,
        customerNames: names,
      );
      controller.add(
        summarizeDailyCash(
          dayStart,
          events,
          countedClosingsByDay: countedClosingsByDay(closings!),
          onlineEvents: onlineEvents,
          onlineClosingAmountsByDay: onlineClosingAmountsByDay(closings!),
          closingRecordsByDay: latestClosingsByDay(closings!),
          movements: movements!,
        ),
      );
    }

    void emitIfReady() {
      if (sales == null ||
          expenses == null ||
          orders == null ||
          khata == null ||
          customers == null ||
          closings == null ||
          adjustments == null ||
          movements == null ||
          controller.isClosed) {
        return;
      }
      // Same degrade as getDailyCashStream: a throw in the shared
      // computation degrades to an empty day for this emission (the
      // next source change retries) and the error is logged.
      try {
        _emitDailyCashDetailBody();
      } catch (e, st) {
        print('getDailyCashDetailStream: degrading to empty day: $e $st');
        if (!controller.isClosed) {
          controller.add(
            DailyCashSummary(
              day: dayStart,
              openingCash: 0,
              cashSales: 0,
              cashSaleCount: 0,
              khataReceived: 0,
              khataReceivedCount: 0,
              khataLoans: 0,
              khataLoanCount: 0,
              vendorPayments: 0,
              vendorPaymentCount: 0,
              expenses: 0,
              expenseCount: 0,
              adjustmentsIn: 0,
              adjustmentInCount: 0,
              adjustmentsOut: 0,
              adjustmentOutCount: 0,
              countedClosing: null,
              todaysEvents: const [],
              hasHistory: false,
            ),
          );
        }
      }
    }

    controller.onListen = () {
      if (started) return;
      started = true;
      subscriptions.addAll([
        getSalesStream().listen(
          (v) {
            sales = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash detail sales stream error: $e');
            sales = <Sale>[];
            emitIfReady();
          },
        ),
        getExpensesStream().listen(
          (v) {
            expenses = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash detail expenses stream error: $e');
            expenses = <ExpenseModel>[];
            emitIfReady();
          },
        ),
        getPurchaseOrdersStream().listen(
          (v) {
            orders = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash detail orders stream error: $e');
            orders = <PurchaseOrderModel>[];
            emitIfReady();
          },
        ),
        getAllKhataEntriesStream().listen(
          (v) {
            khata = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash detail khata stream error: $e');
            khata = <KhataCashEntry>[];
            emitIfReady();
          },
        ),
        getCustomersStream().listen(
          (v) {
            customers = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash detail customers stream error: $e');
            customers = <CustomerModel>[];
            emitIfReady();
          },
        ),
        getDailyClosingsStream().listen(
          (v) {
            closings = v;
            emitIfReady();
          },
          onError: (e) {
            print('Daily cash detail closings stream error: $e');
            closings = <DailyClosingModel>[];
            emitIfReady();
          },
        ),
        getDailyCashAdjustmentsStream().listen(
          (v) {
            adjustments = v;
            emitIfReady();
          },
          // The corrections node needs a rules deploy; until then the
          // read is refused. Degrade to "no corrections" instead of
          // hanging the sheet on one missing node.
          onError: (e) {
            print('Daily cash detail adjustments stream error: $e');
            adjustments = [];
            emitIfReady();
          },
        ),
        getCashMovementsStream().listen(
          (v) {
            movements = v;
            emitIfReady();
          },
          // Same degrade as the corrections node: a refused
          // cash_movements node (rules not deployed yet) means "no
          // movements", never a hung stream.
          onError: (e) {
            print('Daily cash detail movements stream error: $e');
            movements = [];
            emitIfReady();
          },
        ),
      ]);
    };
    controller.onCancel = () async {
      // Re-listenable: same reset as getDailyCashStream, so a sheet
      // that is dismissed and reopened replays every source.
      started = false;
      sales = null;
      expenses = null;
      orders = null;
      khata = null;
      customers = null;
      closings = null;
      adjustments = null;
      movements = null;
      final toCancel = subscriptions.toList();
      subscriptions.clear();
      for (final s in toCancel) {
        await s.cancel();
      }
    };
    return controller.stream;
  }

  /// Dashboard inputs stream (v2.7.30): the non-sales sources the
  /// dashboard's five plain numbers need (expenses, purchase orders,
  /// khata entries, closing records), combined the same way as
  /// [getLatestDailyCashStream] — one emission once every source has
  /// delivered, re-emitted on any change, degraded to empty lists
  /// (never a hung stream) when a source errors. Sales come from the
  /// dashboard's own sales stream, not from here.
  Stream<DashboardInputs> getDashboardInputsStream() {
    final controller = StreamController<DashboardInputs>.broadcast();
    List<ExpenseModel>? expenses;
    List<PurchaseOrderModel>? orders;
    List<KhataCashEntry>? khata;
    List<DailyClosingModel>? closings;
    List<CashMovement>? movements;
    List<DailyCashAdjustment>? adjustments;
    var started = false;
    final subscriptions = <StreamSubscription>[];

    void emitIfReady() {
      if (expenses == null ||
          orders == null ||
          khata == null ||
          closings == null ||
          movements == null ||
          adjustments == null ||
          controller.isClosed) {
        return;
      }
      controller.add(
        DashboardInputs(
          expenses: expenses!,
          orders: orders!,
          khata: khata!,
          closings: closings!,
          movements: movements!,
          adjustments: adjustments!,
        ),
      );
    }

    controller.onListen = () {
      if (started) return;
      started = true;
      subscriptions.addAll([
        getExpensesStream().listen(
          (v) {
            expenses = v;
            emitIfReady();
          },
          onError: (e) {
            print('Dashboard inputs expenses stream error: $e');
            expenses = <ExpenseModel>[];
            emitIfReady();
          },
        ),
        getPurchaseOrdersStream().listen(
          (v) {
            orders = v;
            emitIfReady();
          },
          onError: (e) {
            print('Dashboard inputs orders stream error: $e');
            orders = <PurchaseOrderModel>[];
            emitIfReady();
          },
        ),
        getAllKhataEntriesStream().listen(
          (v) {
            khata = v;
            emitIfReady();
          },
          onError: (e) {
            print('Dashboard inputs khata stream error: $e');
            khata = <KhataCashEntry>[];
            emitIfReady();
          },
        ),
        getDailyClosingsStream().listen(
          (v) {
            closings = v;
            emitIfReady();
          },
          onError: (e) {
            print('Dashboard inputs closings stream error: $e');
            closings = <DailyClosingModel>[];
            emitIfReady();
          },
        ),
        // v2.7.96: pool transfers for the Total Sale History card's
        // transfers line. A refused read (rules) degrades to no
        // movements, exactly like the other inputs.
        getCashMovementsStream().listen(
          (v) {
            movements = v;
            emitIfReady();
          },
          onError: (e) {
            print('Dashboard inputs movements stream error: $e');
            movements = <CashMovement>[];
            emitIfReady();
          },
        ),
        // v2.7.97: drawer corrections for the correction-paired
        // deposit cap. Same degrade-to-empty contract as movements.
        getDailyCashAdjustmentsStream().listen(
          (v) {
            adjustments = v;
            emitIfReady();
          },
          onError: (e) {
            print('Dashboard inputs adjustments stream error: $e');
            adjustments = <DailyCashAdjustment>[];
            emitIfReady();
          },
        ),
      ]);
    };
    controller.onCancel = () async {
      started = false;
      expenses = null;
      orders = null;
      khata = null;
      closings = null;
      movements = null;
      adjustments = null;
      final toCancel = subscriptions.toList();
      subscriptions.clear();
      for (final s in toCancel) {
        await s.cancel();
      }
    };
    return controller.stream;
  }

  /// Dashboard latest-closing stream: the same sources as
  /// [getDailyCashStream], summarized for the day [dashboardClosingDay]
  /// picks: the latest day with drawer activity, or the month-start
  /// baseline day in a new month with no activity yet. Emits null
  /// once all sources have delivered and there is nothing at all
  /// (fresh shop, no records yet) — the dashboard card shows its
  /// "no closing recorded yet" state then.
  /// The drawer math is shared ([buildCashFlowEvents] /
  /// [summarizeDailyCash]), so the dashboard card and the Daily Cash
  /// page can never disagree.
  Stream<LatestClosingSnapshot?> getLatestDailyCashStream() {
    final controller = StreamController<LatestClosingSnapshot?>.broadcast();
    List<Sale>? sales;
    List<ExpenseModel>? expenses;
    List<PurchaseOrderModel>? orders;
    List<KhataCashEntry>? khata;
    List<CustomerModel>? customers;
    List<DailyClosingModel>? closings;
    List<DailyCashAdjustment>? adjustments;
    List<CashMovement>? movements;
    var started = false;
    final subscriptions = <StreamSubscription>[];

    void _emitLatestClosingBody() {
      final names = <String, String>{};
      for (final c in customers!) {
        names[c.id.toString()] = c.name;
        names[c.dbKey] = c.name;
      }
      // Quick-khata ledgers have no customer record, so their display
      // names come from the entries themselves; without this, Daily
      // Cash events for quick ledgers fall back to 'Customer <key>'.
      for (final k in khata!) {
        if (k.quickName.isNotEmpty) {
          names.putIfAbsent(k.customerId, () => k.quickName);
        }
      }
      final events = buildCashFlowEvents(
        sales: sales!,
        expenses: expenses!,
        orders: orders!,
        khata: khata!,
        customerNames: names,
        adjustments: adjustments!,
      );
      // The online event list partitions the same sources (see
      // buildOnlineFlowEvents): it feeds the card's ONLINE section and
      // the opening-online chain, and joins the cash events only for
      // picking the card's day — an online-only day is a real activity
      // day for the card now.
      final onlineEvents = buildOnlineFlowEvents(
        sales: sales!,
        expenses: expenses!,
        orders: orders!,
        khata: khata!,
        customerNames: names,
      );
      // In a new month with no activity yet, the card shows the
      // month-start baseline instead of last month's closing.
      final latestDay = dashboardClosingDay(
        [...events, ...onlineEvents],
        closings!,
        DateTime.now(),
      );
      if (latestDay == null) {
        controller.add(null);
        return;
      }
      var netSales = 0.0;
      final daySales = <Sale>[];
      for (final s in sales!) {
        final d = cashFlowDay(s.timestamp);
        if (d == null) continue;
        if (d.year == latestDay.year &&
            d.month == latestDay.month &&
            d.day == latestDay.day) {
          netSales += s.total;
          daySales.add(s);
        }
      }
      controller.add(
        LatestClosingSnapshot(
          day: latestDay,
          summary: summarizeDailyCash(
            latestDay,
            events,
            countedClosingsByDay: countedClosingsByDay(closings!),
            onlineEvents: onlineEvents,
            onlineClosingAmountsByDay: onlineClosingAmountsByDay(closings!),
            closingRecordsByDay: latestClosingsByDay(closings!),
          movements: movements!,
          ),
          netSales: netSales,
          // Same day's sales, same attribution as the Copy Note's
          // metrics: the FALLBACK for the card's Cash/Online rows (used
          // when the day has no closing-entry split) and the Copy
          // Note's own split.
          revenueByPaymentMethod: DashboardMetrics.fromSales(
            daySales,
            daysHistory: 1,
          ).revenueByPaymentMethod,
          // The day's own closing record, when one exists: the SAME
          // record Counted is built from (latest wins — see
          // latestClosingForDay), so the rows show its split.
          closingCashAmount:
              latestClosingForDay(closings!, latestDay)?.cashAmount ?? 0.0,
          closingOnlineAmount:
              latestClosingForDay(closings!, latestDay)?.onlineAmount ?? 0.0,
          // The closing day's unified day model: the card headline
          // and breakdown read this, so they match the hero exactly
          // when the closing is today's.
          totals: dashboardDayTotals(
            day: latestDay,
            sales: sales!,
            expenses: expenses!,
            orders: orders!,
            khata: khata!,
            closings: closings!,
            movements: movements!,
            adjustments: adjustments!,
          ),
        ),
      );
    }

    void emitIfReady() {
      if (sales == null ||
          expenses == null ||
          orders == null ||
          khata == null ||
          customers == null ||
          closings == null ||
          adjustments == null ||
          movements == null ||
          controller.isClosed) {
        return;
      }
      // Same degrade as getDailyCashStream: a throw in the shared
      // computation hides the card (null = "nothing recorded") for
      // this emission instead of killing the dashboard, and the error
      // is logged. Figures for well-formed data are untouched — the
      // helper above is the existing computation, verbatim.
      try {
        _emitLatestClosingBody();
      } catch (e, st) {
        print('getLatestDailyCashStream: degrading to null: $e $st');
        if (!controller.isClosed) {
          controller.add(null);
        }
      }
    }

    controller.onListen = () {
      if (started) return;
      started = true;
      subscriptions.addAll([
        getSalesStream().listen(
          (v) {
            sales = v;
            emitIfReady();
          },
          onError: (e) {
            print('Latest closing sales stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            sales = <Sale>[];
            emitIfReady();
          },
        ),
        getExpensesStream().listen(
          (v) {
            expenses = v;
            emitIfReady();
          },
          onError: (e) {
            print('Latest closing expenses stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            expenses = <ExpenseModel>[];
            emitIfReady();
          },
        ),
        getPurchaseOrdersStream().listen(
          (v) {
            orders = v;
            emitIfReady();
          },
          onError: (e) {
            print('Latest closing orders stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            orders = <PurchaseOrderModel>[];
            emitIfReady();
          },
        ),
        getAllKhataEntriesStream().listen(
          (v) {
            khata = v;
            emitIfReady();
          },
          onError: (e) {
            print('Latest closing khata stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            khata = <KhataCashEntry>[];
            emitIfReady();
          },
        ),
        getCustomersStream().listen(
          (v) {
            customers = v;
            emitIfReady();
          },
          onError: (e) {
            print('Latest closing customers stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            customers = <CustomerModel>[];
            emitIfReady();
          },
        ),
        getDailyClosingsStream().listen(
          (v) {
            closings = v;
            emitIfReady();
          },
          onError: (e) {
            print('Latest closing closings stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            closings = <DailyClosingModel>[];
            emitIfReady();
          },
        ),
        getDailyCashAdjustmentsStream().listen(
          (v) {
            adjustments = v;
            emitIfReady();
          },
          // Same degrade as getDailyCashStream: a refused corrections
          // node means "no corrections", never a hung stream.
          onError: (e) {
            print('Latest closing adjustments stream error: $e');
            adjustments = [];
            emitIfReady();
          },
        ),
        getCashMovementsStream().listen(
          (v) {
            movements = v;
            emitIfReady();
          },
          // Same degrade as the corrections node: a refused
          // cash_movements node (rules not deployed yet) means "no
          // movements", never a hung stream.
          onError: (e) {
            print('Latest closing movements stream error: $e');
            movements = [];
            emitIfReady();
          },
        ),
      ]);
    };
    controller.onCancel = () async {
      // Re-listenable: same reset as getDailyCashStream — a remount
      // re-attaches cleanly instead of throwing "Stream has already
      // been listened to". Snapshot the list first so a re-listen
      // racing these cancels keeps its fresh subscriptions.
      started = false;
      sales = null;
      expenses = null;
      orders = null;
      khata = null;
      customers = null;
      closings = null;
      adjustments = null;
      movements = null;
      final toCancel = subscriptions.toList();
      subscriptions.clear();
      for (final s in toCancel) {
        await s.cancel();
      }
    };
    return controller.stream;
  }

  /// Previous-month totals for the Daily Cash screen's summary card:
  /// the same seven sources as [getDailyCashStream], aggregated by
  /// [summarizeMonthCash]. Emits null once all sources have delivered
  /// and the month has no drawer activity — the card hides then.
  Stream<MonthCashSummary?> getMonthCashStream(DateTime month) {
    final monthStart = DateTime(month.year, month.month, 1);
    final controller = StreamController<MonthCashSummary?>.broadcast();
    List<Sale>? sales;
    List<ExpenseModel>? expenses;
    List<PurchaseOrderModel>? orders;
    List<KhataCashEntry>? khata;
    List<CustomerModel>? customers;
    List<DailyClosingModel>? closings;
    List<DailyCashAdjustment>? adjustments;
    List<CashMovement>? movements;
    var started = false;
    final subscriptions = <StreamSubscription>[];

    void _emitMonthCashBody() {
      final names = <String, String>{};
      for (final c in customers!) {
        names[c.id.toString()] = c.name;
        names[c.dbKey] = c.name;
      }
      // Quick-khata ledgers have no customer record, so their display
      // names come from the entries themselves; without this, Daily
      // Cash events for quick ledgers fall back to 'Customer <key>'.
      for (final k in khata!) {
        if (k.quickName.isNotEmpty) {
          names.putIfAbsent(k.customerId, () => k.quickName);
        }
      }
      final events = buildCashFlowEvents(
        sales: sales!,
        expenses: expenses!,
        orders: orders!,
        khata: khata!,
        customerNames: names,
        adjustments: adjustments!,
      );
      final summary = summarizeMonthCash(
        monthStart,
        events,
        closings!,
        movements: movements!,
      );
      controller.add(summary.hasActivity ? summary : null);
    }

    void emitIfReady() {
      if (sales == null ||
          expenses == null ||
          orders == null ||
          khata == null ||
          customers == null ||
          closings == null ||
          adjustments == null ||
          movements == null ||
          controller.isClosed) {
        return;
      }
      // Same degrade as getDailyCashStream: a throw in the shared
      // computation hides the card (null = no activity) for this
      // emission instead of killing the screen, and the error is
      // logged. Figures for well-formed data are untouched — the
      // helper above is the existing computation, verbatim.
      try {
        _emitMonthCashBody();
      } catch (e, st) {
        print('getMonthCashStream: degrading to null: $e $st');
        if (!controller.isClosed) {
          controller.add(null);
        }
      }
    }

    controller.onListen = () {
      if (started) return;
      started = true;
      subscriptions.addAll([
        getSalesStream().listen(
          (v) {
            sales = v;
            emitIfReady();
          },
          onError: (e) {
            print('Month cash sales stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            sales = <Sale>[];
            emitIfReady();
          },
        ),
        getExpensesStream().listen(
          (v) {
            expenses = v;
            emitIfReady();
          },
          onError: (e) {
            print('Month cash expenses stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            expenses = <ExpenseModel>[];
            emitIfReady();
          },
        ),
        getPurchaseOrdersStream().listen(
          (v) {
            orders = v;
            emitIfReady();
          },
          onError: (e) {
            print('Month cash orders stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            orders = <PurchaseOrderModel>[];
            emitIfReady();
          },
        ),
        getAllKhataEntriesStream().listen(
          (v) {
            khata = v;
            emitIfReady();
          },
          onError: (e) {
            print('Month cash khata stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            khata = <KhataCashEntry>[];
            emitIfReady();
          },
        ),
        getCustomersStream().listen(
          (v) {
            customers = v;
            emitIfReady();
          },
          onError: (e) {
            print('Month cash customers stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            customers = <CustomerModel>[];
            emitIfReady();
          },
        ),
        getDailyClosingsStream().listen(
          (v) {
            closings = v;
            emitIfReady();
          },
          onError: (e) {
            print('Month cash closings stream error: $e');
            // Degrade like the adjustments source: a refused or
            // failed source means "no records from it", never a
            // page hung forever waiting for emitIfReady().
            closings = <DailyClosingModel>[];
            emitIfReady();
          },
        ),
        getDailyCashAdjustmentsStream().listen(
          (v) {
            adjustments = v;
            emitIfReady();
          },
          // Same degrade as getDailyCashStream: a refused corrections
          // node means "no corrections", never a hung stream.
          onError: (e) {
            print('Month cash adjustments stream error: $e');
            adjustments = [];
            emitIfReady();
          },
        ),
        getCashMovementsStream().listen(
          (v) {
            movements = v;
            emitIfReady();
          },
          // Same degrade as the corrections node: a refused
          // cash_movements node (rules not deployed yet) means "no
          // movements", never a hung stream.
          onError: (e) {
            print('Month cash movements stream error: $e');
            movements = [];
            emitIfReady();
          },
        ),
      ]);
    };
    controller.onCancel = () async {
      // Re-listenable: the Previous Month card's StreamBuilder mounts
      // only while the selected day is in the current month, so date
      // navigation unmounts and remounts it — a remount must
      // re-attach cleanly instead of throwing "Stream has already
      // been listened to". Same reset as getDailyCashStream; snapshot
      // the list first so a re-listen racing these cancels keeps its
      // fresh subscriptions.
      started = false;
      sales = null;
      expenses = null;
      orders = null;
      khata = null;
      customers = null;
      closings = null;
      adjustments = null;
      movements = null;
      final toCancel = subscriptions.toList();
      subscriptions.clear();
      for (final s in toCancel) {
        await s.cancel();
      }
    };
    return controller.stream;
  }

  /// Save or update a dedicated Daily Closing record
  /// v2.7.154: the write is server-verified before success is reported
  /// (the MQ lesson — a `set()` resolving is not proof the server has
  /// it). [id] is the idempotency key, minted once per dialog by the
  /// caller for a new closing: a retry after a stalled write reuses it,
  /// so it can never record the closing twice. The backup announcement
  /// fires only after the verify passes — a closing the server does not
  /// hold is not a day's work worth snapshotting.
  Future<DailyClosingModel> saveDailyClosing({
    String? id,
    required DateTime date,
    required double total,
    double cashAmount = 0.0,
    double onlineAmount = 0.0,
    String? notes,
    String loggedBy = 'Admin',
  }) async {
    final String closingId = id ?? DateTime.now().millisecondsSinceEpoch.toString();
    final String dateKey = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final String timestamp = date.toIso8601String();

    final model = DailyClosingModel(
      id: closingId,
      date: dateKey,
      total: total,
      cashAmount: cashAmount,
      onlineAmount: onlineAmount,
      notes: notes?.trim() ?? '',
      loggedBy: loggedBy,
      timestamp: timestamp,
    );

    final ref = _database.ref('${FirebasePaths.dailyClosings}/$closingId');
    Future<PendingWrite> queueClosingPending() => enqueuePendingWrite(
          _dailyClosingPending(
            closingId: closingId,
            date: date,
            total: total,
            cashAmount: cashAmount,
            onlineAmount: onlineAmount,
            notes: notes,
            loggedBy: loggedBy,
            timestampIso: timestamp,
          ),
        );
    try {
      await runWriteWithVerify(
        attempt: () =>
            ref.set(model.toJson()).timeout(const Duration(seconds: 12)),
        verify: () => _verifyNodeMatches(
          ref,
          (value) => closingRowMatches(value, total: total),
        ),
        what: 'daily closing',
      );
    } on WriteUnconfirmedException {
      // No usable connection (or the verify read failed): queue the
      // closing durably with the same id instead of losing it. The
      // flush re-runs this same function; the id makes a retry
      // overwrite the same node, never a second closing for the day.
      throw ClosingWritePendingException(await queueClosingPending());
    } on StateError {
      throw ClosingWritePendingException(await queueClosingPending());
    } catch (e) {
      if (isServerRefusedWrite(e)) rethrow;
      throw ClosingWritePendingException(await queueClosingPending());
    }
    // Landed: a pending closing item for this id (a manual retry of
    // a pending closing, or the outbox flush) is done.
    _removePendingByKey('closing_$closingId');
    // The closing is saved: announce it to the debounced auto-backup
    // scheduler (Phase 4). Never throws into the closing flow, and
    // the scheduler runs the backup fire-and-forget, so saving can
    // never block or fail because a backup failed or the device is
    // offline. Deletes deliberately do not announce: removing a
    // closing is not a day's work worth snapshotting on its own.
    try {
      BackupTriggerBus.onClosingSaved?.call();
    } catch (_) {}
    return model;
  }

  /// Save the saved pile the shopkeeper counted by hand for one day
  /// (v2.7.100, the AI brain's pile check). A single-field set on the
  /// day's closing record — never a full-record rewrite, so the take
  /// and the notes another device saved are untouched. Rides the
  /// existing `daily_closings` node, so no new rules allowance is
  /// needed. The dashboard inputs stream re-emits with the new
  /// field, and the brain compares it against the app's pile.
  /// v2.7.154: server-verified before success is reported — the field
  /// is re-read and must hold the count just written. The same closing
  /// id and the same value on a retry make it idempotent by nature.
  Future<void> saveCountedPile({
    required String closingId,
    required double amount,
  }) async {
    final ref = _database
        .ref('${FirebasePaths.dailyClosings}/$closingId/counted_pile');
    Future<PendingWrite> queuePilePending() => enqueuePendingWrite(
          _countedPilePending(
            closingId: closingId,
            amount: amount,
            // No date known here; the closings screen matches the
            // pending pile to its closing card by closing id.
            dateKey: '',
          ),
        );

    try {
      await runWriteWithVerify(
        attempt: () => ref.set(amount).timeout(const Duration(seconds: 12)),
        verify: () => _verifyNodeMatches(
          ref,
          (value) => countedPileMatches(value, amount),
        ),
        what: 'counted pile',
      );
    } on WriteUnconfirmedException {
      throw ClosingWritePendingException(await queuePilePending());
    } on StateError {
      throw ClosingWritePendingException(await queuePilePending());
    } catch (e) {
      if (isServerRefusedWrite(e)) rethrow;
      throw ClosingWritePendingException(await queuePilePending());
    }
    _removePendingByKey('pile_$closingId');
  }

  /// Delete a Daily Closing record from Firebase Realtime Database.
  /// v2.7.154: server-verified — the node must be gone on a fresh
  /// server read before success is reported.
  Future<void> deleteDailyClosing(String closingId) async {
    final ref = _database.ref('${FirebasePaths.dailyClosings}/$closingId');
    await runWriteWithVerify(
      attempt: () => ref.remove().timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeGoneOnServer(ref),
      what: 'daily closing',
    );
  }

  /// Manually log a Daily Closing Sale transaction
  Future<Sale> saveManualDailyClosingSale({
    required double total,
    double cashAmount = 0.0,
    double onlineAmount = 0.0,
    DateTime? date,
    String? notes,
    String cashierName = 'Admin (Manual Closing)',
  }) async {
    final String saleId = DateTime.now().millisecondsSinceEpoch.toString();
    final DateTime closingDate = date ?? DateTime.now();
    final String timestamp = closingDate.toIso8601String();

    String paymentMethod = 'Cash';
    final List<PaymentDetail> payments = [];

    if (cashAmount > 0 && onlineAmount > 0) {
      paymentMethod = 'Split';
      payments.add(PaymentDetail(method: 'Cash', amount: cashAmount));
      payments.add(PaymentDetail(method: 'Online / Bank', amount: onlineAmount));
    } else if (onlineAmount > 0) {
      paymentMethod = 'Online / Bank';
      payments.add(PaymentDetail(method: 'Online / Bank', amount: total));
    } else {
      paymentMethod = 'Cash';
      payments.add(PaymentDetail(method: 'Cash', amount: total));
    }

    final closingItem = SaleItem(
      productId: 0,
      productName: notes?.isNotEmpty == true ? 'Daily Closing: $notes' : 'Daily Closing Sales Note',
      productCategory: 'Daily Closing',
      productBarcode: 'MANUAL-CLOSING',
      quantity: 1,
      price: total,
    );

    final sale = Sale(
      id: saleId,
      subtotal: total,
      discount: 0,
      tax: 0,
      total: total,
      paymentMethod: paymentMethod,
      amountTendered: total,
      changeGiven: 0,
      timestamp: timestamp,
      storeBranch: 'Main Store Register',
      userName: cashierName,
      items: [closingItem],
      payments: payments,
    );

    // Verified on the server before reporting success (v2.7.152): a
    // `set()` that resolves is not proof the server has the sale
    // (2026-12-10 MQ case). Bounded 12s write + ~5s verify.
    await runWriteWithVerify(
      what: 'sale',
      attempt: () => _database
          .ref('${FirebasePaths.sales}/$saleId')
          .set(sale.toJson())
          .timeout(const Duration(seconds: 12)),
      verify: () =>
          _verifyNodeOnServer(_database.ref(FirebasePaths.saleById(saleId))),
    );
    // A closing writes a sale record too: same auto-backup announcement.
    try {
      BackupTriggerBus.onSaleSaved?.call();
    } catch (_) {}
    return sale;
  }

  /// Customer & Khata CRUD. v2.7.157 (production batch 3):
  /// server-verified — the row must hold the new fields on a fresh
  /// server read before success is reported (existence alone would
  /// prove nothing for an edit: the pre-edit row would satisfy it
  /// too). The caller mints one key per dialog for a new customer;
  /// a retry with the same key writes the same node and can never
  /// duplicate the customer. `updated_at` is a server timestamp and
  /// is never compared by the verify.
  Future<void> saveCustomer({
    String? id,
    String? key,
    required String name,
    required String phone,
    required String email,
    double balance = 0,
    int points = 0,
  }) async {
    // [key] is the authoritative RTDB node (customers/<key>). [id] is only a
    // legacy business identifier and may not match the node. Key schemes:
    // desktop pushes customers keyed by SQLite numeric id, mobile creates
    // millisecond-timestamp keys; push-key customers may exist from older
    // versions and are the reason key/id mismatches are handled defensively.
    final String custKey = (key != null && key.isNotEmpty)
        ? key
        : (id != null && int.tryParse(id) != null ? id : null) ??
            DateTime.now().millisecondsSinceEpoch.toString();
    final String custId = id ?? custKey;
    final custRef = _database.ref('${FirebasePaths.customers}/$custKey');
    await runWriteWithVerify(
      attempt: () => custRef.set({
        'id': int.tryParse(custId) ?? custId,
        'name': name,
        'phone': phone,
        'email': email,
        'balance': balance,
        'points': points,
        // Last-edit stamp: the desktop's cloud-first sync compares this so
        // a stale device can never overwrite a newer edit from the phone.
        'updated_at': ServerValue.timestamp,
      }).timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeMatches(
        custRef,
        (value) => customerRowMatches(
          value,
          name: name,
          phone: phone,
          email: email,
          balance: balance,
          points: points,
        ),
      ),
      what: 'customer',
    );
  }

  /// v2.7.157: server-verified — every addressed node must be gone on
  /// a fresh server read before success is reported. The tombstones
  /// stay best-effort (they are written first so a stale desktop copy
  /// can never resurrect the delete), but each tombstone write is
  /// bounded so a stall there cannot hang the delete either.
  Future<void> deleteCustomer(String id, {String? key}) async {
    // Try both the RTDB node key and the legacy id: desktop-created customers
    // use numeric ids, mobile-created ones use millisecond ids (and legacy
    // push-key customers may exist). Removing only one path is why deletes
    // previously looked like no-ops.
    final paths = <String>{
      if (key != null && key.isNotEmpty) key,
      id,
    };
    // Tombstone FIRST: the desktop honors deleted_customers before pushing,
    // so a delete can never be resurrected by a stale desktop copy. The
    // write is best-effort until the rules deploy lands; the removals
    // below still run if it fails.
    for (final p in paths) {
      try {
        await _database
            .ref('${FirebasePaths.deletedCustomers}/$p')
            .set({'deleted_at': DateTime.now().millisecondsSinceEpoch}).timeout(
                const Duration(seconds: 12));
      } catch (e) {
        print('Delete customer tombstone warning: $e');
      }
    }
    final refs = [
      for (final p in paths) _database.ref('${FirebasePaths.customers}/$p'),
      for (final p in paths)
        _database.ref(FirebasePaths.khataByCustomer(p)),
    ];
    await runWriteWithVerify(
      attempt: () async {
        for (final ref in refs) {
          await ref.remove().timeout(const Duration(seconds: 12));
        }
      },
      verify: () async {
        if (!await _isConnectedNow()) return WriteVerifyOutcome.unknown;
        for (final ref in refs) {
          final outcome = await _verifyNodeGoneOnServer(ref);
          if (outcome != WriteVerifyOutcome.landed) return outcome;
        }
        return WriteVerifyOutcome.landed;
      },
      what: 'customer',
    );
  }

  /// Record Loan / Payment in Customer Khata (Money mode) and return
  /// the true post-save balance.
  ///
  /// Verified-save discipline (2026-12-10, MQ Rs. 60 wasool): the
  /// entry is only reported saved once it is verified on the server by
  /// key ([_verifyKhataEntryOnServer]), and nothing optimistic is
  /// written or persisted before that — the list showed 6,843 for a
  /// wasool the server never got, then snapped back to 6,903 on
  /// reopen. On verify failure the call throws: a write the server
  /// itself refused fails plainly (never queued), while a write that
  /// could not be verified because there is no usable connection
  /// (guard unreadable, set stalled, verify unreadable or not
  /// landed) is queued durably in the offline outbox and throws
  /// [KhataWritePendingException] (v2.7.178) — pending, never saved,
  /// sent with the same key when the connection is back. The receipt
  /// dialog is never shown on either throw. Returns the post-save
  /// balance computed from the verified ledger, so the receipt can
  /// never show a stale stream `.first` figure (the old receipt said
  /// Rs. 6,903, the pre-save balance, instead of 6,843).
  Future<double> recordKhataTransaction({
    required String customerId,
    required String customerName,
    required double currentBalance,
    required double amount,
    required String type, // 'LOAN' (Udhaar Diya) or 'PAYMENT' (Wasool Hua)
    required String paymentMethod,
    String? notes,
    // Backdated entry (v2.7.34, same convention as the vendor
    // backdate writers): the picked book date at noon local; null =
    // today, stamped now. The entry counts on the picked day's card
    // because Daily Cash reads `timestamp`; `created_at` below keeps
    // the 30-minute edit lock running from the recording moment, not
    // the picked date. Row keys stay now-based so backdated rows can
    // never collide.
    DateTime? entryDate,
    // Which credit this Wasool repays (v2.7.97): 'today' for credit
    // given today, 'older' for previous days' credit. Required by
    // the entry sheet for PAYMENT entries (it defaults 'older');
    // null on LOAN entries and on legacy callers, which the
    // read-time matcher treats as older unless proven same-day.
    String? wasoolFor,
    // Idempotency key for a retried save (v2.7.141): the caller mints
    // one key per attempt ([newKhataEntryKey]) and reuses it on retry.
    // When the entry already exists, the server check decides: a
    // server-confirmed entry skips the write (a first attempt that
    // landed but never confirmed cannot double-write); a guard hit
    // the server lacks re-issues set() on the same key and verifies
    // (v2.7.164 — the guard read alone is never proof). Null =
    // legacy callers: a fresh key is minted, as before.
    String? entryKey,
  }) async {
    // 1. Save khata entry audit record with unique key
    final String key = entryKey ?? newKhataEntryKey();
    final entryRef = _database.ref(FirebasePaths.khataEntry(customerId, key));
    final bool isQuickLedger = QuickKhata.isQuickKey(customerId);
    final String entryStampIso = entryDate == null
        ? DateTime.now().toIso8601String()
        : DateTime(entryDate.year, entryDate.month, entryDate.day, 12)
            .toIso8601String();
    // The entry payload, built once: the set() below writes it, and
    // the outbox (v2.7.178) stores it so a pending row shows exactly
    // what will land and the flush re-issues the same entry.
    final entryJson = <String, dynamic>{
      'id': key,
      'sync_id': key,
      'customer_id': int.tryParse(customerId) ?? customerId,
      'type': type,
      'amount': amount,
      'payment_method': paymentMethod,
      'notes': notes ?? (type == 'LOAN' ? 'Mobile App Udhaar Entry' : 'Mobile App Loan Repayment'),
      'timestamp': entryStampIso,
      // Which credit this Wasool repays (v2.7.97): 'today' counts
      // in today's sale, 'older' is old-debt recovery. Written on
      // PAYMENT entries only; LOAN entries carry none.
      if (type == 'PAYMENT' && wasoolFor != null) 'wasool_for': wasoolFor,
      // Recording moment for the 30-minute edit lock: see
      // khataEntryRecordedAt. Always written, backdated or not.
      'created_at': DateTime.now().toIso8601String(),
      // Quick ledgers carry their typed name on every entry so the
      // ledger list and Daily Cash can label them with no customer
      // record. Manual cash Udhaar/Wasool entries move drawer cash
      // exactly like normal khata (khataEntryMovesCash).
      if (isQuickLedger) 'quick': true,
      // Same guard as khataSaleEntryJson: never stamp the 'Customer'
      // fallback — an entry with no usable name inherits its display
      // from older entries instead of poisoning the derivation.
      if (isQuickLedger && QuickKhata.isUsableQuickName(customerName))
        'quick_name': customerName,
    };
    // Instant balance (v2.7.231, "khatas payments etc doesn't lands
    // instantly"): move the in-memory balance cache BEFORE any
    // network step, so the card/total moves on the tap, not after
    // guard-read + set + REST verify + ledger re-read. This is the
    // pending-counts rule the owner set: the entry counts at once,
    // marked by the saving/pending banner until server proof; it is
    // never reported "saved" from this local move. A server-REFUSED
    // write reverts the cache below; a queued pending entry keeps
    // it (and discard reverts through the outbox path).
    final double optimisticBalance =
        type == 'LOAN' ? currentBalance + amount : currentBalance - amount;
    final double? previousCachedBalance = _khataBalanceCache[customerId];
    unawaited(_optimisticKhataBalance(customerId, optimisticBalance));
    void revertOptimisticBalance() {
      if (previousCachedBalance != null) {
        _khataBalanceCache[customerId] = previousCachedBalance;
      } else {
        _khataBalanceCache[customerId] =
            currentBalance > 0 ? currentBalance : 0.0;
      }
      _customersCollectionInstance?.refresh();
    }

    // Retry guard: an entry with this key already exists when the
    // first attempt landed but never confirmed. The guard read alone
    // is NEVER proof: it can return the locally-queued copy of an
    // entry the server never got, and `.info/connected` can say
    // online on a dead socket — together they used to skip the write
    // AND the verify and report "Khata entry saved" for an entry
    // the server never had (2026-12-11, khata_1796983845304_1904:
    // first attempt stalled, the retry saw the entry in the phone's
    // own memory, skipped the real write, showed saved; live data:
    // the key is nowhere on the server and zero wasools landed
    // that day). So a guard hit only ever earns a fresh server
    // check ([decideAlreadyWrittenAction]): landed → skip the
    // write; not landed → re-issue set() with the SAME key
    // (idempotent) and verify; unknown → unconfirmed, never success.
    final alreadyWritten = entryKey != null &&
        await entryRef
            .get()
            .timeout(const Duration(seconds: 5))
            .then((s) => s.exists)
            .catchError((_) => false);
    var needsWrite = true;
    if (alreadyWritten) {
      final guardCheck = await _verifyKhataEntryOnServer(customerId, key);
      switch (decideAlreadyWrittenAction(guardCheck)) {
        case AlreadyWrittenAction.skipWrite:
          needsWrite = false;
        case AlreadyWrittenAction.rewriteAndVerify:
          needsWrite = true;
        case AlreadyWrittenAction.unconfirmed:
          // Offline/stalled guard read: queue durably instead of
          // failing. The entry may or may not be on the server; the
          // flush's server check decides (landed -> skip the write,
          // missing -> re-issue with the SAME key), so this can never
          // double-add.
          final pending = await _enqueueKhataMoneyPending(
            customerId: customerId,
            customerName: customerName,
            currentBalance: currentBalance,
            amount: amount,
            type: type,
            paymentMethod: paymentMethod,
            notes: notes,
            entryDate: entryDate,
            wasoolFor: wasoolFor,
            entryKey: key,
            entryJson: entryJson,
          );
          throw KhataWritePendingException(pending);
      }
    }
    if (needsWrite) {
      try {
        await entryRef.set(entryJson).timeout(const Duration(seconds: 15));
      } catch (e) {
        // A write the server itself refused (e.g. rules) fails
        // plainly and is never queued; anything else (stall,
        // timeout, dropped connection) is a connection failure —
        // queue it and let the flush re-issue with the same key.
        if (isServerRefusedWrite(e)) {
          revertOptimisticBalance();
          rethrow;
        }
        final pending = await _enqueueKhataMoneyPending(
          customerId: customerId,
          customerName: customerName,
          currentBalance: currentBalance,
          amount: amount,
          type: type,
          paymentMethod: paymentMethod,
          notes: notes,
          entryDate: entryDate,
          wasoolFor: wasoolFor,
          entryKey: key,
          entryJson: entryJson,
        );
        throw KhataWritePendingException(pending);
      }

      // Verify on the server BEFORE any optimistic write or persist,
      // and before reporting success. A set() that resolves is not
      // proof the entry landed (2026-12-10 MQ case: the wasool
      // resolved, the receipt showed, and the server never got it).
      final verified = await _verifyKhataEntryOnServer(customerId, key);
      if (verified != KhataVerifyOutcome.landed) {
        // Unknown: the server could not be read (offline/stalled).
        // Not landed: the write resolved but the server does not
        // hold it (the 2026-12-11 vanished-write case). Both queue
        // durably with the same key instead of failing: the flush
        // re-issues and the server check decides.
        final pending = await _enqueueKhataMoneyPending(
          customerId: customerId,
          customerName: customerName,
          currentBalance: currentBalance,
          amount: amount,
          type: type,
          paymentMethod: paymentMethod,
          notes: notes,
          entryDate: entryDate,
          wasoolFor: wasoolFor,
          entryKey: key,
          entryJson: entryJson,
        );
        throw KhataWritePendingException(pending);
      }
    }

    // Balance recompute in the BACKGROUND (v2.7.231): the entry is
    // server-verified above, so the save can report now. The
    // authoritative ledger re-read + stored-balance persist + legacy
    // mirror sync used to add 2-3 sequential round trips to what
    // the UI waited on after proof; they still run, unawaited, and
    // the khata child-event cache listener converges the card the
    // same way. The returned balance is the optimistic figure
    // (currentBalance +/- amount): identical to the recompute
    // unless another device edited the same ledger concurrently, in
    // which case the background recompute corrects the card.
    unawaited(() async {
      try {
        final skipCustomerWrite = await _isUnpromotedQuickKey(customerId);
        final calc = await _authoritativeKhataBalance(
          customerId,
          mustContainKey: key,
          knownEntryDelta: type == 'LOAN' ? amount : -amount,
          floor: optimisticBalance,
        );
        await _persistKhataBalance(customerId, calc ?? optimisticBalance,
            skipCustomerWrite: skipCustomerWrite);
        final numericId = int.tryParse(customerId);
        if (numericId == null && !isQuickLedger) {
          final mirrors = await _legacyMirrorCustomerBalances(customerId);
          for (final mirror in mirrors.entries) {
            unawaited(_database
                .ref('${FirebasePaths.customers}/${mirror.key}/balance')
                .set(mirror.value)
                .timeout(const Duration(seconds: 5))
                .catchError((_) {}));
          }
        }
      } catch (_) {
        // Best-effort: the entry itself is verified landed; the
        // cache listener and stored-balance repair converge figures.
      }
    }());
    // Landed through this call — including a manual retry of a
    // pending entry, or the outbox flush: the pending item for this
    // key is done. (The flush calls this same function, so this one
    // line clears the item whichever path landed it.)
    _removePendingByKey(key);
    // Post-save balance for the receipt: the optimistic figure,
    // returned once the entry itself is server-verified (the
    // background recompute above corrects any concurrent drift).
    return optimisticBalance;
  }

  /// Update an existing Customer Khata entry (allowed within 30 minutes of creation)
  /// v2.7.157 (production batch 3): server-verified — the pre-read is
  /// bounded (5s), the edit itself is a bounded update (12s) and the
  /// entry row must hold the new amount on a fresh server read before
  /// success is reported. The sale sync and the balance recompute stay
  /// best-effort (already try/catch-wrapped), but their reads are
  /// bounded too, so a stall there cannot hold the edit past the
  /// bound after the entry itself has landed.
  Future<void> updateKhataTransaction({
    required String customerId,
    required String entryKey,
    required double newAmount,
    String? notes,
    String? paymentMethod,
  }) async {
    final entryRef = _database.ref(FirebasePaths.khataEntry(customerId, entryKey));
    final snap = await entryRef.get().timeout(const Duration(seconds: 5));
    if (!snap.exists || snap.value == null) {
      throw Exception('Khata transaction record not found.');
    }

    final entryData = Map<String, dynamic>.from(snap.value as Map);
    // The 30-minute lock runs from when the entry was RECORDED, not
    // the day it belongs to: backdated entries carry a past date in
    // `timestamp` and would otherwise be instantly uneditable. See
    // khataEntryRecordedAt for the source order (created_at, then the
    // epoch in the entry key, then timestamp for legacy rows).
    final entryTime = khataEntryRecordedAt(entryData, entryKey: entryKey);

    if (entryTime != null) {
      final diff = DateTime.now().difference(entryTime.isUtc ? entryTime.toLocal() : entryTime);
      if (diff.inMinutes > 30) {
        throw Exception('Khata entries can only be edited within 30 minutes of creation.');
      }
    }

    final Map<String, dynamic> updates = {
      'amount': newAmount,
    };
    if (notes != null) updates['notes'] = notes;
    if (paymentMethod != null) updates['payment_method'] = paymentMethod;

    await runWriteWithVerify(
      attempt: () => entryRef.update(updates).timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeMatches(
        entryRef,
        (value) => khataEntryRowMatches(
          value,
          amount: newAmount,
          notes: notes,
          paymentMethod: paymentMethod,
        ),
      ),
      what: 'khata entry',
    );

    // Sale-linked entries (khata_sale_<saleId>_…) MUST stay in step
    // with their sale: a 2026-12-10 entry read Rs. 35 while its sale
    // read Rs. 25, and the day's sale total and the ledger disagreed
    // by Rs. 10 with no code path able to explain it at creation
    // (both derive from the same total in processMobileSale). The only
    // in-app path to a mismatch is this edit itself — the amount
    // changes here while the sale keeps the old total. So an edit of
    // a sale-linked entry carries the linked sale with it: total (and
    // the single payment leg, the subtotal when there is no discount
    // or tax, and a lone item line's price) move to the new amount.
    // Best-effort: a sale-sync failure never fails the entry edit
    // that already landed.
    final linkedSaleId = saleIdFromKhataSaleKey(
      entryKey,
      entryData['payment_method']?.toString(),
    );
    if (linkedSaleId != null) {
      try {
        await _syncSaleTotalToKhataEdit(linkedSaleId, newAmount);
      } catch (e) {
        print('Sale sync on khata edit warning: $e');
      }
    }

    // Recalculate customer balance from all entries (shared helper,
    // tombstoned entries excluded). Skipped for unpromoted quick
    // ledgers: no customers/<key> row exists to update. The reads are
    // bounded (5s) so a stall here cannot hold the verified edit
    // past the bound — a timeout just warns, and the stream converges
    // on the next child event anyway.
    try {
      final khataSnap = await _database.ref(FirebasePaths.khataByCustomer(customerId)).get().timeout(const Duration(seconds: 5));
      if (khataSnap.exists && khataSnap.value != null) {
        final double calcBal = khataBalanceFromEntries(
          khataSnap.value,
          deletedKeys: await _deletedKhataKeys(customerId),
        );
        if (!await _isUnpromotedQuickKey(customerId)) {
          await _database.ref('${FirebasePaths.customers}/$customerId').update({'balance': calcBal, 'updated_at': ServerValue.timestamp});
        }
      }
    } catch (e) {
      print('Recalculate balance on edit warning: $e');
    }
  }

  /// Carry a sale-linked khata edit onto its sale: total, the payment
  /// leg, and — when the sale has no discount/tax and a single item
  /// line — the subtotal and that line's unit price. Keeps the sale
  /// and the ledger telling the same story after a price correction.
  Future<void> _syncSaleTotalToKhataEdit(
      String saleId, double newAmount) async {
    final sale = await getSaleById(saleId);
    if (sale == null) return;
    final saleRef = _database.ref(FirebasePaths.saleById(saleId));
    final Map<String, Object?> saleUpdates = {'total': newAmount};
    final legs = sale.payments;
    if (legs != null && legs.isNotEmpty) {
      saleUpdates['payments'] = legs
          .map((p) => p.toJson()..['amount'] = newAmount)
          .toList();
    }
    if (sale.discount == 0 && sale.tax == 0) {
      saleUpdates['subtotal'] = newAmount;
    }
    final items = sale.items;
    if (items != null && items.length == 1 && items.first.quantity > 0) {
      final line = items.first;
      saleUpdates['items'] = [
        {
          ...line.toJson(),
          'price': newAmount / line.quantity,
        }
      ];
    }
    await saleRef.update(saleUpdates);
    final cached = _cachedSales;
    if (cached != null) {
      final index = cached.indexWhere((s) => s.id == saleId);
      if (index >= 0) {
        cached[index] = sale.copyWith(total: newAmount);
      }
    }
  }

  /// Delete a Customer Khata entry and recalculate live balance in real time.
  /// v2.7.157 (production batch 3): server-verified — the entry node
  /// must be gone on a fresh server read before success is reported.
  /// The tombstone stays best-effort (bounded, so a stall there cannot
  /// hang the delete), and the balance recompute reads are bounded too.
  Future<void> deleteKhataTransaction({
    required String customerId,
    required String entryKey,
    String? rawKey,
  }) async {
    // 1. Remove from customer_khata
    final entryRef =
        _database.ref(FirebasePaths.khataEntry(customerId, entryKey));
    final rawRef = rawKey != null && rawKey != entryKey
        ? _database.ref(FirebasePaths.khataEntry(customerId, rawKey))
        : null;
    await runWriteWithVerify(
      attempt: () async {
        await entryRef.remove().timeout(const Duration(seconds: 12));
        if (rawRef != null) {
          await rawRef.remove().timeout(const Duration(seconds: 12));
        }
      },
      verify: () async {
        if (!await _isConnectedNow()) return WriteVerifyOutcome.unknown;
        final outcome = await _verifyNodeGoneOnServer(entryRef);
        if (outcome != WriteVerifyOutcome.landed) return outcome;
        if (rawRef == null) return WriteVerifyOutcome.landed;
        return _verifyNodeGoneOnServer(rawRef);
      },
      what: 'khata entry',
    );

    // 2. Mark immutable tombstone so Desktop Sync Engine never re-uploads it
    try {
      await _database.ref(FirebasePaths.deletedKhataEntry(customerId, entryKey)).set(true).timeout(const Duration(seconds: 12));
      if (rawKey != null && rawKey != entryKey) {
        await _database.ref(FirebasePaths.deletedKhataEntry(customerId, rawKey)).set(true).timeout(const Duration(seconds: 12));
      }
    } catch (e) {
      print('Warning writing deleted_khata_entries tombstone: $e');
    }

    // Recalculate customer balance from all remaining entries. The
    // reads are bounded (5s) so a stall here cannot hold the verified
    // delete past the bound — a timeout just warns, and the stream
    // converges on the next child event anyway.
    try {
      final khataSnap = await _database.ref(FirebasePaths.khataByCustomer(customerId)).get().timeout(const Duration(seconds: 5));
      final delSnap = await _database.ref(FirebasePaths.deletedKhataEntriesByCustomer(customerId)).get().timeout(const Duration(seconds: 5));
      final Set<String> deletedKeys = {};
      if (delSnap.exists && delSnap.value is Map) {
        (delSnap.value as Map).forEach((k, v) {
          if (v == true || v != null) deletedKeys.add(k.toString());
        });
      }

      // Shared helper with the tombstones just written, so the deleted
      // entry is excluded from the recomputed balance even if the
      // remove above has not propagated yet. Skipped for unpromoted
      // quick ledgers: no customers/<key> row exists to update.
      final double calcBal = khataBalanceFromEntries(
        khataSnap.exists ? khataSnap.value : null,
        deletedKeys: deletedKeys,
      );
      if (!await _isUnpromotedQuickKey(customerId)) {
        // Bounded (v2.7.158): a stalled balance write must not hold
        // the delete past its bound; the surrounding try/catch still
        // prints the warning.
        await _database
            .ref('${FirebasePaths.customers}/$customerId')
            .update({'balance': calcBal, 'updated_at': ServerValue.timestamp})
            .timeout(const Duration(seconds: 5));
      }
    } catch (e) {
      print('Recalculate balance on delete warning: $e');
    }
  }

  Future<void> clearAllKhataRecords() async {
    // 1. Remove all audit entries
    // Bounded (v2.7.158): a stalled remove must fail the clear-all
    // plainly instead of hanging it.
    await _database
        .ref(FirebasePaths.khata)
        .remove()
        .timeout(const Duration(seconds: 10));

    // 2. Reset all customer balances to 0 — one multi-path update
    // instead of one write per customer (v2.7.158): the old loop
    // fired an unbounded update per customer, so a large customer
    // list stalled the clear-all for minutes.
    final custSnap = await _database
        .ref(FirebasePaths.customers)
        .get()
        .timeout(const Duration(seconds: 15));
    if (custSnap.exists && custSnap.value != null) {
      final val = custSnap.value;
      if (val is Map) {
        final updates = <String, Object?>{};
        for (final key in val.keys) {
          updates['${FirebasePaths.customers}/$key/balance'] = 0;
          updates['${FirebasePaths.customers}/$key/updated_at'] =
              ServerValue.timestamp;
        }
        if (updates.isNotEmpty) {
          await _database
              .ref()
              .update(updates)
              .timeout(const Duration(seconds: 10));
        }
      }
    }
  }

  /// Expense CRUD
  /// Add an expense. [expenseId] is the idempotency key (v2.7.141):
  /// the caller mints one id per attempt and reuses it on retry, so a
  /// first attempt that landed but never confirmed cannot double-add
  /// the expense (`set` at a fixed key is a re-write, not a new row).
  /// Null = legacy callers: a fresh id is minted, as before.
  /// v2.7.154: the write is server-verified before success is reported
  /// (the MQ lesson — a `set()` resolving is not proof the server has
  /// it). [expenseId] is the idempotency key, minted once per attempt
  /// by the caller (the expenses dialog mints it once per Confirm; the
  /// brain passes the parsed command's clientTxId, minted once per
  /// entry): a retry after a stalled write reuses it, so it can never
  /// record the expense twice.
  Future<void> addExpense({
    required double amount,
    required String description,
    required String category,
    String loggedBy = 'Mobile Admin',
    String paymentMethod = 'Cash',
    String? expenseId,
  }) async {
    final String expId =
        expenseId ?? DateTime.now().millisecondsSinceEpoch.toString();
    final expenseRef = _database.ref('${FirebasePaths.expenses}/$expId');
    // Stamped once here so the pending row and the flushed write
    // carry the same timestamp.
    final String timestampIso = DateTime.now().toIso8601String();
    Future<PendingWrite> queueExpensePending() => enqueuePendingWrite(
          _expensePending(
            expenseId: expId,
            amount: amount,
            description: description,
            category: category,
            loggedBy: loggedBy,
            paymentMethod: paymentMethod,
            timestampIso: timestampIso,
          ),
        );
    try {
      await runWriteWithVerify(
        attempt: () => expenseRef.set({
          'id': int.tryParse(expId) ?? expId,
          'amount': amount,
          'description': description,
          'category': category,
          'logged_by': loggedBy,
          'timestamp': timestampIso,
          'payment_method': paymentMethod,
        }).timeout(const Duration(seconds: 12)),
        verify: () => _verifyNodeOnServer(expenseRef),
        what: 'expense',
      );
    } on WriteUnconfirmedException {
      // No usable connection (or the verify read failed): queue the
      // expense durably with the same id instead of losing it. The
      // flush re-runs this same function; the id makes a retry a
      // no-op when the row already landed.
      throw ExpenseWritePendingException(await queueExpensePending());
    } on StateError {
      // The write returned but the server does not hold the row (the
      // vanished-write case): queue it the same way.
      throw ExpenseWritePendingException(await queueExpensePending());
    } catch (e) {
      // A write the server itself refused fails plainly and is never
      // queued; anything else is a connection failure — queue it.
      if (isServerRefusedWrite(e)) rethrow;
      throw ExpenseWritePendingException(await queueExpensePending());
    }
    // Landed: a pending expense item for this id (a manual retry of
    // a pending expense, or the outbox flush) is done.
    _removePendingByKey('expense_$expId');
  }

  /// v2.7.154: server-verified — the row must be gone on a fresh
  /// server read before success is reported.
  Future<void> deleteExpense(String id) async {
    final ref = _database.ref('${FirebasePaths.expenses}/$id');
    await runWriteWithVerify(
      attempt: () => ref.remove().timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeGoneOnServer(ref),
      what: 'expense',
    );
  }

  /// Edit an expense in place: amount, description, category and
  /// payment method. The id, timestamp and logged-by stay untouched, so
  /// an edit never rewrites the expense's history. [paymentMethod] is
  /// only written when passed, so older callers leave legacy rows
  /// method-less (read as 'Cash'). v2.7.154: server-verified — the row
  /// must hold the new fields on a fresh server read before success is
  /// reported (existence alone would prove nothing: the pre-edit row
  /// would satisfy it too). An edit writes the same row, so its retry
  /// is safe.
  Future<void> updateExpense({
    required String id,
    required double amount,
    required String description,
    required String category,
    String? paymentMethod,
  }) async {
    final update = <String, dynamic>{
      'amount': amount,
      'description': description,
      'category': category,
    };
    if (paymentMethod != null) update['payment_method'] = paymentMethod;
    final ref = _database.ref('${FirebasePaths.expenses}/$id');
    await runWriteWithVerify(
      attempt: () => ref.update(update).timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeMatches(
        ref,
        (value) => expenseRowMatches(
          value,
          amount: amount,
          description: description,
          category: category,
          paymentMethod: paymentMethod,
        ),
      ),
      what: 'expense',
    );
  }

  /// Vendor CRUD. v2.7.157 (production batch 3): server-verified —
  /// the row must hold the new fields on a fresh server read before
  /// success is reported (existence alone would prove nothing for an
  /// edit: the pre-edit row would satisfy it too). The caller mints
  /// one key per dialog for a new vendor; a retry with the same key
  /// writes the same node and can never duplicate the vendor.
  Future<void> saveVendor({
    String? id,
    String? key,
    required String name,
    required String contact,
    required String category,
  }) async {
    // [key] is the authoritative RTDB node (vendors/<key>). Numeric ids parsed
    // from desktop push keys would target a nonexistent node: edits duplicated
    // vendors and deletes silently did nothing.
    final String vendorKey = (key != null && key.isNotEmpty)
        ? key
        : (id != null && int.tryParse(id) != null ? id : null) ??
            DateTime.now().millisecondsSinceEpoch.toString();
    final String vendorId = id ?? vendorKey;
    final vendorRef = _database.ref('${FirebasePaths.vendors}/$vendorKey');
    final String trimmedName = name.trim();
    final String trimmedContact = contact.trim();
    final String trimmedCategory =
        category.trim().isNotEmpty ? category.trim() : 'General';
    await runWriteWithVerify(
      attempt: () => vendorRef.set({
        'id': int.tryParse(vendorId) ?? vendorId,
        'name': trimmedName,
        'contact': trimmedContact,
        'category': trimmedCategory,
      }).timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeMatches(
        vendorRef,
        (value) => vendorRowMatches(
          value,
          name: trimmedName,
          contact: trimmedContact,
          category: trimmedCategory,
        ),
      ),
      what: 'vendor',
    );
  }

  /// v2.7.157: server-verified — every addressed node must be gone on
  /// a fresh server read before success is reported.
  Future<void> deleteVendor(String id, {String? key}) async {
    // Remove under both the node key and legacy id so desktop push-key vendors
    // are actually deleted instead of silently surviving.
    final paths = <String>{
      if (key != null && key.isNotEmpty) key,
      id,
    };
    final refs = [
      for (final p in paths) _database.ref('${FirebasePaths.vendors}/$p'),
    ];
    await runWriteWithVerify(
      attempt: () async {
        for (final ref in refs) {
          await ref.remove().timeout(const Duration(seconds: 12));
        }
      },
      verify: () async {
        if (!await _isConnectedNow()) return WriteVerifyOutcome.unknown;
        for (final ref in refs) {
          final outcome = await _verifyNodeGoneOnServer(ref);
          if (outcome != WriteVerifyOutcome.landed) return outcome;
        }
        return WriteVerifyOutcome.landed;
      },
      what: 'vendor',
    );
  }

  /// Vendor & Restock Purchase Orders CRUD.
  ///
  /// [entryId] is the idempotency key for the order entry this call
  /// appends (v2.7.157): the caller mints one id per dialog and reuses
  /// it on retry. The merge path skips the append when an entry with
  /// that id is already recorded, so a retried save can never
  /// double-add the bill. Null = legacy callers: a fresh id is minted
  /// once per call, as before.
  Future<void> saveVendorPurchaseOrder({
    String? id,
    int? vendorId,
    required String vendorName,
    String? contactPerson,
    String? phone,
    String? email,
    required double totalAmount,
    required double paidAmount,
    String? status,
    required String paymentStatus,
    String? notes,
    String? billUrl,
    List<dynamic>? items,
    List<dynamic>? payments,
    List<dynamic>? orderEntries,
    // Backdated entry: new rows carry the picked book date (noon local).
    // Null = today, stamped now. Only used when creating/accumulating;
    // edits keep their existing rows untouched.
    DateTime? entryDate,
    int? entryId,
    // Original entry moment, preserved by the pending flush. Null on
    // a fresh save = now. This drives the edit/delete grace window;
    // [entryDate] remains the book date.
    DateTime? createdAt,
  }) async {
    final DateTime createdAtDate = createdAt ?? DateTime.now();
    final String createdAtIso = createdAtDate.toIso8601String();
    // If no explicit ID is provided, check if a unified PO already exists for this vendor
    String? targetPoId = id;
    Map<String, dynamic>? existingData;

    if (targetPoId == null) {
      // 1. Check in-memory cached POs
      PurchaseOrderModel? existingModel;
      if (_cachedPurchaseOrders != null && _cachedPurchaseOrders!.isNotEmpty) {
        try {
          existingModel = _cachedPurchaseOrders!.firstWhere(
            (p) => (vendorId != null && vendorId != 0 && p.vendorId == vendorId) ||
                (p.vendorName.trim().toLowerCase() == vendorName.trim().toLowerCase() && vendorName.trim().isNotEmpty),
          );
        } catch (_) {}
      }

      // 2. If not found in cache, check directly in RTDB
      if (existingModel != null) {
        targetPoId = existingModel.key.isNotEmpty ? existingModel.key : existingModel.id.toString();
        existingData = {
          'id': existingModel.id,
          'vendor_id': existingModel.vendorId,
          'vendor_name': existingModel.vendorName,
          'contact_person': existingModel.contactPerson,
          'phone': existingModel.phone,
          'email': existingModel.email,
          'total_cost': existingModel.totalCost,
          'total_amount': existingModel.totalCost,
          'paid_amount': existingModel.paidAmount,
          'payment_status': existingModel.paymentStatus,
          'status': existingModel.status,
          if (existingModel.createdAt != null)
            'created_at': existingModel.createdAt,
          'notes': existingModel.notes,
          'bill_url': existingModel.billUrl,
          'items': existingModel.items,
          'payments': existingModel.payments,
          'order_entries': existingModel.orderEntries,
        };
      } else {
        try {
          // v2.7.157: with a known vendor id, ask the server for that
          // vendor's PO first (targeted orderByChild query, the
          // _queryPoKeyById shape — no .indexOn rule exists yet, so the
          // server scans, but the client only receives the matching
          // node). Only when that finds nothing does the
          // name-matching scan run, and it is bounded (10s): a
          // case-insensitive name match has no exact-query equivalent.
          if (vendorId != null && vendorId != 0) {
            final found = await _queryPoByVendorId(vendorId);
            if (found != null) {
              targetPoId = found.$1;
              existingData = found.$2;
            }
          }
          if (targetPoId == null) {
            final snap = await _database
                .ref(FirebasePaths.purchaseOrders)
                .get()
                .timeout(const Duration(seconds: 10));
            if (snap.exists && snap.value != null) {
              final val = snap.value;
              if (val is Map) {
                for (final entry in val.entries) {
                  if (entry.value is Map) {
                    final m = Map<String, dynamic>.from(entry.value as Map);
                    final vName = m['vendor_name']?.toString().trim().toLowerCase() ?? '';
                    final vId = m['vendor_id'] is int ? m['vendor_id'] : int.tryParse(m['vendor_id']?.toString() ?? '');
                    if ((vendorId != null && vendorId != 0 && vId == vendorId) ||
                        (vName.isNotEmpty && vName == vendorName.trim().toLowerCase())) {
                      targetPoId = entry.key.toString();
                      existingData = m;
                      break;
                    }
                  }
                }
              } else if (val is List) {
                for (int i = 0; i < val.length; i++) {
                  if (val[i] is Map) {
                    final m = Map<String, dynamic>.from(val[i] as Map);
                    final vName = m['vendor_name']?.toString().trim().toLowerCase() ?? '';
                    final vId = m['vendor_id'] is int ? m['vendor_id'] : int.tryParse(m['vendor_id']?.toString() ?? '');
                    if ((vendorId != null && vendorId != 0 && vId == vendorId) ||
                        (vName.isNotEmpty && vName == vendorName.trim().toLowerCase())) {
                      targetPoId = m['id']?.toString() ?? i.toString();
                      existingData = m;
                      break;
                    }
                  }
                }
              }
            }
          }
        } catch (e) {
          print('Error querying existing PO for vendor: $e');
        }
      }
    }

    // Determine final PO ID
    final String poId = targetPoId ?? DateTime.now().millisecondsSinceEpoch.toString();
    final poRef = _database.ref('${FirebasePaths.purchaseOrders}/$poId');

    // One entry id per call (v2.7.183): hoisted so the offline-outbox
    // pending item carries the same id the merge/create branches use.
    // Was minted separately in each branch (same value either way);
    // a flush re-call passes it back as [entryId], so a landed bill
    // is a no-op instead of a second bill.
    final int resolvedEntryId =
        entryId ?? DateTime.now().millisecondsSinceEpoch;

    // Stamp for rows this call creates: the picked book date at noon
    // local time when backdating, otherwise right now. Row ids stay
    // now-based so backdated rows can never collide.
    final String entryStampIso = entryDate == null
        ? DateTime.now().toIso8601String()
        : DateTime(entryDate.year, entryDate.month, entryDate.day, 12)
            .toIso8601String();

    // Queue helper for the offline outbox (v2.7.183): the pending
    // item carries every arg, so the flush re-calls this same
    // function with the same entry id and no explicit PO id — the
    // lookup runs again, a merge that landed is a no-op by its entry
    // id, and a fresh create that landed is found by vendor and
    // merged the same way.
    Future<PendingWrite> queuePoPending() => enqueuePendingWrite(
          _vendorPoPending(
            poId: poId,
            entryId: resolvedEntryId,
            vendorId: vendorId,
            vendorName: vendorName,
            contactPerson: contactPerson,
            phone: phone,
            email: email,
            totalAmount: totalAmount,
            paidAmount: paidAmount,
            status: status,
            paymentStatus: paymentStatus,
            notes: notes,
            billUrl: billUrl,
            items: items,
            payments: payments,
            orderEntries: orderEntries,
            entryDate: entryDate,
            stampIso: entryStampIso,
            createdAtIso: createdAtIso,
          ),
        );

    // Everything from here on — the existing-PO fetch, the merge
    // transaction and the create set — is one guarded write (v2.7.183):
    // a stall or an unreadable server queues the bill durably with
    // the same entry id instead of losing it, and the flush re-calls
    // this same function. A write the server itself refused is never
    // queued.
    try {
    // Fetch existing node data if targetPoId already existed and existingData not already loaded.
    // Bounded (5s): a stall here fails the call rather than hanging
    // it — proceeding with no existing data would overwrite the PO's
    // history with only the new bill.
    if (targetPoId != null && (existingData == null || existingData['payments'] == null)) {
      final snap = await poRef.get().timeout(const Duration(seconds: 5));
      if (snap.exists && snap.value != null) {
        existingData = _safeExtractPO(snap.value, poId: targetPoId, vendorId: vendorId);
      }
    }

    final int finalVendorId = vendorId ??
        (existingData != null && existingData['vendor_id'] is int
            ? existingData['vendor_id'] as int
            : int.tryParse(existingData?['vendor_id']?.toString() ?? '') ?? (int.tryParse(poId) ?? 0));

    // If merging into an existing PO without explicit edit, do it as an atomic
    // transaction so a stale read can never wipe the PO's history.
    // v2.7.157 (production batch 3): bounded end to end (16s) and
    // verified against the server when it stalls, the .148 pattern —
    // a landed-but-unconfirmed merge reports saved instead of failed,
    // and the displayed PO is reconciled to server truth either way.
    // The entry id is minted once per call (or taken from the caller's
    // [entryId]); when an entry with that id is already recorded the
    // merge is a no-op — neither the entry, its payment, nor its
    // amount is added twice — so a retried save with the same id can
    // never double-add the bill.
    if (id == null && existingData != null) {
      final String nowIso = entryStampIso;
      final String entryNotes =
          notes?.isNotEmpty == true ? notes! : 'New order delivery / bill';
      final String payNotes = notes?.isNotEmpty == true
          ? 'Payment for $notes'
          : 'Payment against order bill';

      final deadline = DateTime.now().add(_vendorWriteDeadline);
      await runVendorWriteWithVerify(
        attempt: () => _transactPurchaseOrder(
          poId,
          (poData) {
            final double prevCost =
                _poNum(poData['total_cost'] ?? poData['total_amount']);
            final double prevPaid = _poNum(poData['paid_amount']);

            final List<dynamic> currentEntries =
                _poList(poData['order_entries']);
            // Retry guard (same shape as applyVendorBillToPo): an
            // entry with this id is already recorded, so neither the
            // entry, its payment, nor its amount is added twice.
            final alreadyRecorded = currentEntries.any((e) =>
                e is Map && e['id']?.toString() == resolvedEntryId.toString());
            final double newTotalCost =
                alreadyRecorded ? prevCost : prevCost + totalAmount;
            final double newPaidAmount =
                alreadyRecorded ? prevPaid : prevPaid + paidAmount;

            if (!alreadyRecorded) {
              currentEntries.add({
                'id': resolvedEntryId,
                'po_id': int.tryParse(poId) ?? poId,
                'vendor_id': poData['vendor_id'] ?? finalVendorId,
                'amount': totalAmount,
                'notes': entryNotes,
                if (billUrl != null && billUrl.isNotEmpty)
                  'bill_url': billUrl,
                'timestamp': nowIso,
                'created_at': createdAtIso,
              });
            }

            final List<dynamic> currentPayments =
                _poList(poData['payments']);
            if (!alreadyRecorded && paidAmount > 0) {
              currentPayments.add({
                'id': resolvedEntryId,
                'amount': paidAmount,
                'payment_method': 'Cash',
                'notes': payNotes,
                'timestamp': nowIso,
                'created_at': createdAtIso,
              });
            }

            final String prevNotes = poData['notes']?.toString() ?? '';
            final updated = Map<String, dynamic>.from(poData);
            updated['total_cost'] = newTotalCost;
            updated['total_amount'] = newTotalCost;
            updated['paid_amount'] = newPaidAmount;
            updated['payment_status'] =
                _poPaymentStatus(newTotalCost, newPaidAmount);
            updated['notes'] = !alreadyRecorded && notes?.isNotEmpty == true
                ? (prevNotes.isNotEmpty ? '$prevNotes | $notes' : notes!)
                : prevNotes;
            updated['order_entries'] = currentEntries;
            updated['payments'] = currentPayments;
            if (billUrl != null && billUrl.isNotEmpty) {
              updated['bill_url'] = billUrl;
            }
            if (phone != null && phone.isNotEmpty) updated['phone'] = phone;
            if (email != null && email.isNotEmpty) updated['email'] = email;
            if (contactPerson != null && contactPerson.isNotEmpty) {
              updated['contact_person'] = contactPerson;
            }
            return updated;
          },
          deadline: deadline,
        ),
        readPo: () => _readPoFromServer(poId),
        reconcile: (key, data) => _reconcilePurchaseOrderFromServer(key, data),
        listField: 'order_entries',
        recordId: resolvedEntryId,
      );

      // Landed: a pending PO item for this entry id (a manual retry
      // of a pending bill, or the outbox flush) is done.
      _removePendingByKey('vendor_po_$resolvedEntryId');
      return;
    }

    // Creating fresh PO or editing explicit PO by ID. The initial
    // rows carry the same [entryId] the merge path uses (v2.7.157):
    // a fresh create whose set lands but whose verify stalls is
    // retried through the merge path, which finds the PO by vendor
    // and skips the already-recorded entry — the bill is never added
    // twice.
    List<dynamic> poPayments = payments ?? [];
    if (id == null && existingData == null && poPayments.isNotEmpty) {
      poPayments = poPayments.map((row) {
        if (row is! Map) return row;
        final copy = Map<String, dynamic>.from(row);
        copy['created_at'] ??= createdAtIso;
        return copy;
      }).toList();
    }
    if (poPayments.isEmpty && existingData != null && existingData['payments'] != null) {
      if (existingData['payments'] is List) {
        poPayments = List.from(existingData['payments'] as List);
      } else if (existingData['payments'] is Map) {
        (existingData['payments'] as Map).forEach((_, v) {
          if (v != null) poPayments.add(v);
        });
      }
    }
    if (poPayments.isEmpty && paidAmount > 0) {
      poPayments = [
        {
          'id': resolvedEntryId,
          'amount': paidAmount,
          'payment_method': 'Cash',
          'notes': 'Initial deposit / payment',
          'timestamp': entryStampIso,
          'created_at': createdAtIso,
        }
      ];
    }

    List<dynamic> poEntries = orderEntries ?? [];
    if (id == null && existingData == null && poEntries.isNotEmpty) {
      poEntries = poEntries.map((row) {
        if (row is! Map) return row;
        final copy = Map<String, dynamic>.from(row);
        copy['created_at'] ??= createdAtIso;
        return copy;
      }).toList();
    }
    if (poEntries.isEmpty && totalAmount > 0) {
      poEntries = [
        {
          'id': resolvedEntryId,
          'po_id': int.tryParse(poId) ?? poId,
          'vendor_id': finalVendorId,
          'amount': totalAmount,
          'notes': notes?.isNotEmpty == true ? notes : 'Initial order delivery',
          if (billUrl != null && billUrl.isNotEmpty) 'bill_url': billUrl,
          'timestamp': entryStampIso,
          'created_at': createdAtIso,
        }
      ];
    }

    // Determine normalized payment status
    String calcPaymentStatus = paymentStatus;
    if (totalAmount > 0) {
      if (paidAmount >= totalAmount) {
        calcPaymentStatus = 'Paid';
      } else if (paidAmount > 0) {
        calcPaymentStatus = 'Partially Paid';
      } else {
        calcPaymentStatus = 'Unpaid';
      }
    }

    final payload = {
      'id': int.tryParse(poId) ?? poId,
      'vendor_id': finalVendorId,
      'vendor_name': vendorName,
      'contact_person': (contactPerson != null && contactPerson.trim().isNotEmpty) ? contactPerson.trim() : vendorName,
      'phone': phone ?? '',
      'email': email ?? '',
      'total_cost': totalAmount,
      'total_amount': totalAmount,
      'paid_amount': paidAmount,
      'status': status ?? 'Pending',
      'payment_status': calcPaymentStatus,
      'notes': notes ?? '',
      'bill_url': billUrl ?? (existingData?['bill_url']?.toString()),
      'items': items ?? [],
      'payments': poPayments,
      'order_entries': poEntries,
      'timestamp': entryStampIso,
      if (existingData?['created_at'] != null)
        'created_at': existingData!['created_at']
      else if (id == null)
        'created_at': createdAtIso,
    };

    // v2.7.157 (production batch 3): server-verified — the row must
    // hold the written totals and vendor name on a fresh server read
    // before success is reported. An edit writes the same row, so its
    // retry is safe; a fresh create retried after a stall finds the
    // PO by vendor and merges with the same entry id (see above).
    await runWriteWithVerify(
      attempt: () => poRef.set(payload).timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeMatches(
        poRef,
        (value) => poRowMatches(
          value,
          totalCost: totalAmount,
          paidAmount: paidAmount,
          vendorName: vendorName,
        ),
      ),
      what: 'purchase order',
    );

    // Also auto-sync vendor into vendors collection if not present.
    // Best-effort and bounded (5s read, 12s write): a stall here
    // must never hold the verified PO save past the bound.
    if (vendorName.trim().isNotEmpty) {
      try {
        final vendorSearchRef = _database.ref('${FirebasePaths.vendors}/$finalVendorId');
        final snap = await vendorSearchRef.get().timeout(const Duration(seconds: 5));
        if (!snap.exists) {
          await vendorSearchRef.set({
            'id': finalVendorId,
            'name': vendorName.trim(),
            'contact': phone ?? '',
            'category': 'General',
          }).timeout(const Duration(seconds: 12));
        }
      } catch (e) {
        print('Vendor auto-sync warning: $e');
      }
    }
    // Landed: a pending PO item for this entry id (a manual retry of
    // a pending bill, or the outbox flush) is done.
    _removePendingByKey('vendor_po_$resolvedEntryId');
    } on VendorWriteUnconfirmedException {
      // No usable connection (or the server could not be read): queue
      // the bill durably with the same entry id instead of losing it.
      // The flush re-calls this same function; the merge's retry guard
      // makes a landed-but-unconfirmed bill a no-op.
      throw VendorWritePendingException(await queuePoPending());
    } on WriteUnconfirmedException {
      throw VendorWritePendingException(await queuePoPending());
    } on StateError {
      // The write returned but the server does not hold the PO (the
      // vanished-write case): queue it the same way.
      throw VendorWritePendingException(await queuePoPending());
    } catch (e) {
      // A write the server itself refused fails plainly and is never
      // queued; anything else (including a stalled existing-PO fetch)
      // is a connection failure — queue it.
      if (isServerRefusedWrite(e)) rethrow;
      throw VendorWritePendingException(await queuePoPending());
    }
  }

  // Thin wrappers over the pure, unit-tested helpers in vendor_utils.dart.
  double _poNum(dynamic v) => vendor_utils.poNum(v);
  List<dynamic> _poList(dynamic v) => vendor_utils.poList(v);
  int _resolveVendorRecordIndex(List<dynamic> rows, dynamic target) =>
      vendor_utils.resolveVendorRecordIndex(rows, target);

  /// Diagnostic counts for a record-not-found error (shared with
  /// the REST locate; see vendor_record_locate.dart).
  String _recordNotFoundDetail(List<dynamic> rows, dynamic target) =>
      vendorRecordNotFoundDetail(rows, target);

  String _poPaymentStatus(double totalCost, double paidAmount) =>
      vendor_utils.poPaymentStatus(totalCost, paidAmount);

  /// Whole-call budget for one vendor add-bill / record-payment write
  /// (resolve + transaction), 2026-12-10, v2.7.147. The verify re-read
  /// after a stall gets its own 4s, so a call settles within 20s — inside
  /// the 25s UI bound of `runSaveWithFeedback` — instead of hanging
  /// past it and reporting a landed write as failed.
  static const Duration _vendorWriteDeadline = Duration(seconds: 16);

  /// One bounded server read. With [deadline] null (legacy callers) the
  /// read is unbounded, exactly as before. With a deadline, the step is
  /// capped at 5s so one slow read cannot eat the whole write budget —
  /// the transaction still needs its share.
  Future<DataSnapshot> _boundedGet(
    DatabaseReference ref,
    DateTime? deadline,
  ) {
    final future = ref.get();
    if (deadline == null) return future;
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) {
      throw TimeoutException('Timed out waiting for the vendor record', left);
    }
    final step = left < const Duration(seconds: 5)
        ? left
        : const Duration(seconds: 5);
    return future.timeout(step);
  }

  /// Targeted server-side lookup of a PO's child key by its `id` field.
  /// Tries the int form first, then the string form — RTDB `equalTo`
  /// is type-sensitive and the stored `id` is an int on desktop-pushed
  /// POs and a string on some mobile-merged ones. Returns null when
  /// nothing matches (the caller falls back to the direct ref, which
  /// surfaces a clear not-found error) — never a guess, and never a
  /// full-collection download. A failed or slow query degrades to
  /// "not found" the same way.
  /// Targeted lookup of a vendor's PO by `vendor_id` (v2.7.157):
  /// the no-id save path asks the server for the vendor's PO instead
  /// of downloading the whole collection. Same shape as
  /// [_queryPoKeyById] — no `.indexOn` rule exists yet, so the server
  /// scans, but the client only receives the matching node. Returns
  /// the child key and the PO map, or null when nothing matches.
  /// The match is re-checked here (string-compared, so an int
  /// `vendor_id` and a string form still match).
  Future<(String, Map<String, dynamic>)?> _queryPoByVendorId(
    int vendorId,
  ) async {
    final base = _database.ref(FirebasePaths.purchaseOrders);
    try {
      final snap = await base
          .orderByChild('vendor_id')
          .equalTo(vendorId)
          .limitToFirst(1)
          .get()
          .timeout(const Duration(seconds: 5));
      final value = snap.value;
      if (value is Map) {
        for (final entry in value.entries) {
          if (entry.value is Map) {
            final m = Map<String, dynamic>.from(entry.value as Map);
            final vId = m['vendor_id'] is int
                ? m['vendor_id'] as int
                : int.tryParse(m['vendor_id']?.toString() ?? '');
            if (vId == vendorId) {
              return (entry.key.toString(), m);
            }
          }
        }
      }
      if (value is List) {
        for (var i = 0; i < value.length; i++) {
          if (value[i] is Map) {
            final m = Map<String, dynamic>.from(value[i] as Map);
            final vId = m['vendor_id'] is int
                ? m['vendor_id'] as int
                : int.tryParse(m['vendor_id']?.toString() ?? '');
            if (vId == vendorId) {
              return (i.toString(), m);
            }
          }
        }
      }
    } catch (_) {
      // A failed targeted query falls through to the bounded scan
      // in the caller, exactly as a cache miss does.
    }
    return null;
  }

  Future<String?> _queryPoKeyById(String poId, DateTime deadline) async {
    final base = _database.ref(FirebasePaths.purchaseOrders);
    for (final value in poIdQueryValues(poId)) {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) return null;
      final step = left < const Duration(seconds: 5)
          ? left
          : const Duration(seconds: 5);
      try {
        final snap = await base
            .orderByChild('id')
            .equalTo(value)
            .limitToFirst(1)
            .get()
            .timeout(step);
        final key = poKeyFromIdQueryResult(snap.value, poId);
        if (key != null) return key;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Resolve the real Firebase node for a PO. The UI addresses nodes by
  /// child KEY (`po.key`), the ledger flow by the `id` field (`po.id`),
  /// and the two can differ (desktop pushes keyed by its SQLite id;
  /// mobile merges can leave key and `id` field out of line). So: the
  /// direct child (key addressing) wins when it holds a PO map; otherwise
  /// the ref is built from the matched ENTRY KEY — never from the `id`
  /// field, which addresses the wrong node whenever key != id. No vendor
  /// fallback: writing to a PO matched only by vendor could hit a
  /// different PO of the same vendor. Unresolvable here means the
  /// caller's direct ref, which surfaces a clear not-found error
  /// instead of silently touching the wrong node.
  ///
  /// [deadline] bounds the reads for the vendor add-bill /
  /// record-payment path (2026-12-10, v2.7.147): with a deadline the
  /// key-miss fallback is a targeted server-side `id` query, never the
  /// old full-collection download — that download (33 POs with full
  /// history, on a slow connection, on EVERY key-miss write) is what
  /// stalled the Shani/Falak/Laal writes past the 25s UI bound. No
  /// `.indexOn` rule for `id` exists yet, so the server scans, but the
  /// client only receives the matching node. Without a deadline the
  /// original unbounded full-collection scan runs. Vendor
  /// edit/delete no longer resolves through here at all (v2.7.207):
  /// its locate is REST and the transaction addresses the exact
  /// located key.
  Future<DatabaseReference> _resolvePoRef(
    String poId, {
    int? vendorId,
    DateTime? deadline,
  }) async {
    final poRef = _database.ref('${FirebasePaths.purchaseOrders}/$poId');
    final snapshot = await _boundedGet(poRef, deadline);
    if (snapshot.exists && snapshot.value != null && snapshot.value is Map) {
      return poRef;
    }
    if (deadline != null) {
      final key = await _queryPoKeyById(poId, deadline);
      if (key != null) {
        return _database.ref('${FirebasePaths.purchaseOrders}/$key');
      }
      return poRef;
    }
    final allSnap = await _database.ref(FirebasePaths.purchaseOrders).get();
    if (allSnap.exists && allSnap.value != null) {
      final resolvedKey =
          vendor_utils.resolvePoChildKey(allSnap.value, poId);
      if (resolvedKey != null) {
        return _database.ref(
            '${FirebasePaths.purchaseOrders}/$resolvedKey');
      }
    }
    return poRef;
  }

  /// Locate [recordId] in [listField] ('payments' or
  /// 'order_entries') of the PO addressed by [poId], reading SERVER
  /// TRUTH via REST (v2.7.207) — never SDK `get()`, whose
  /// latency-compensated cache returned an empty/stale PO copy on
  /// 2026-12-17 and declared a Laal Traders payment the server held
  /// "no longer on this purchase order". Direct node first, then a
  /// whole-collection REST scan for the node actually holding the
  /// record (duplicate PO copies; the addressed copy can be an empty
  /// shell), re-read directly before the write. Absence is declared
  /// only on a clean REST read; an unreadable server throws
  /// presence-unknown. See vendor_record_locate.dart.
  Future<LocatedVendorRecord> _locateVendorRecord({
    required String poId,
    required String listField,
    required dynamic recordId,
    required String notFoundKind,
    DateTime? deadline,
  }) {
    var timeout = const Duration(seconds: 5);
    if (deadline != null) {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        throw TimeoutException(
          'Timed out waiting for the vendor record',
          left,
        );
      }
      timeout = left < timeout ? left : timeout;
    }
    return locateVendorRecordOnServer(
      readJson: (path, {timeout = const Duration(seconds: 3)}) =>
          _serverTruthReader.readJson(path, timeout: timeout),
      purchaseOrdersPath: FirebasePaths.purchaseOrders,
      poId: poId,
      listField: listField,
      recordId: recordId,
      notFoundKind: notFoundKind,
      timeout: timeout,
    );
  }

  /// Run [mutate] as an atomic Firebase transaction against the live server
  /// state of the PO node. The mutate callback receives the fresh server-side
  /// PO map and must return the full replacement map (or null to abort).
  ///
  /// This replaces the old get-then-update pattern, which could read a stale
  /// snapshot, compute totals from zero, and permanently wipe billing/payment
  /// history from the cloud node (lost update).
  Future<void> _transactPurchaseOrder(
    String poId,
    Map<String, dynamic>? Function(Map<String, dynamic> poData) mutate, {
    int? vendorId,
    DateTime? deadline,
    // v2.7.207: [poId] is already the exact child key proven by the
    // REST locate to hold the record. Address it directly — never
    // re-resolve through an SDK read that could land on an empty
    // duplicate copy and abort a valid edit/delete.
    bool exactKey = false,
    // The caller's honest abort error (record absent inside the
    // transaction, grace closed), evaluated when the transaction
    // does not commit. Null = generic concurrent-change error.
    Object? Function()? abortError,
  }) async {
    final targetRef = exactKey
        ? _database.ref('${FirebasePaths.purchaseOrders}/$poId')
        : await _resolvePoRef(poId, vendorId: vendorId, deadline: deadline);
    Object? lastError;
    for (var attempt = 1; ; attempt++) {
      try {
        var tx = targetRef.runTransaction((Object? current) {
          // Only transact on a well-formed PO map node; anything else aborts
          // rather than risk reshaping the node.
          if (current == null || current is! Map) return Transaction.abort();
          final poData = _safeExtractPO(current, poId: poId);
          if (poData == null) return Transaction.abort();
          final mutated = mutate(Map<String, dynamic>.from(poData));
          if (mutated == null) return Transaction.abort();
          return Transaction.success(mutated);
        });
        if (deadline != null) {
          final left = deadline.difference(DateTime.now());
          if (left <= Duration.zero) {
            throw TimeoutException('Vendor write timed out', left);
          }
          tx = tx.timeout(left);
        }
        final result = await tx;
        if (!result.committed) {
          throw abortError?.call() ??
              Exception(
                'Purchase Order #$poId could not be updated (it changed during the write). Please retry.',
              );
        }
        return;
      } catch (e) {
        lastError = e;
        // A timeout means the server may still be applying this
        // transaction: never stack a second transaction on top of one
        // that may land. The caller's verify decides the truth.
        if (e is TimeoutException) break;
        // Legacy callers (no deadline): single attempt, exactly as before.
        if (deadline == null) break;
        // Bounded retry budget: at most 2 attempts, and only when the
        // deadline still allows a meaningful one — a fast failure
        // (e.g. aborted on a concurrent change) is worth one retry.
        if (attempt >= 2) break;
        if (deadline.difference(DateTime.now()) <
            const Duration(seconds: 2)) {
          break;
        }
      }
    }
    throw lastError!;
  }

  /// Fresh server read of one PO after a stalled write, for the
  /// landed-or-not verify. REST (v2.7.207), never SDK `get()` — the
  /// latency-compensated cache can hand back an empty/stale copy and
  /// flip a landed write to "not landed" (the same class that broke
  /// vendor edit/delete locate on 2026-12-17). Direct node first;
  /// when [poId] is the `id` field rather than the child key, a
  /// collection REST scan resolves the real key. Returns null when
  /// the PO cannot be read at all — outcome unknown — never throws.
  Future<({String key, Map<String, dynamic> data})?> _readPoFromServer(
    String poId, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final direct = await _serverTruthReader.readJson(
        '${FirebasePaths.purchaseOrders}/$poId',
        timeout: timeout,
      );
      if (direct.ok && direct.value is Map) {
        return (
          key: poId,
          data: Map<String, dynamic>.from(direct.value as Map),
        );
      }
      if (!direct.ok) return null;
      final scan = await _serverTruthReader.readJson(
        FirebasePaths.purchaseOrders,
        timeout: timeout,
      );
      if (!scan.ok) return null;
      final key = vendor_utils.resolvePoChildKey(scan.value, poId);
      if (key == null) return null;
      final node = restBodyAsMap(scan.value)?[key];
      if (node is! Map) return null;
      return (key: key, data: Map<String, dynamic>.from(node));
    } catch (_) {
      return null;
    }
  }

  /// Push a server-read PO into the displayed list state, so the card
  /// and the header totals show server truth after a stall — not a
  /// pending local write the server lacks (2026-12-10: the Laal card
  /// showed a Rs. 500 payment the server did not have). Best-effort:
  /// never throws into the write flow (the stream converges on the
  /// next child event anyway).
  void _reconcilePurchaseOrderFromServer(
    String key,
    Map<String, dynamic> data,
  ) {
    try {
      final cached = _cachedPurchaseOrders;
      if (cached != null) {
        final model = PurchaseOrderModel.fromJson(key, data);
        final idx = cached.indexWhere(
          (p) => p.key == key || p.id.toString() == data['id']?.toString(),
        );
        if (idx != -1) {
          cached[idx] = model;
        } else {
          cached.add(model);
        }
      }
      _purchaseOrdersCollectionInstance?.applyServerValue(key, data);
    } catch (_) {
      // Best-effort only.
    }
  }

  /// Vendor name for a PO id from the in-memory cache, for pending
  /// row display labels (v2.7.183). Best-effort: '' when the PO is
  /// not cached — the sheets render their own vendor name anyway.
  String _vendorNameForPo(String poId) {
    try {
      final cached = _cachedPurchaseOrders;
      final match = cached
          ?.where((p) => p.key == poId || p.id.toString() == poId)
          .firstOrNull;
      return match?.vendorName ?? '';
    } catch (_) {
      return '';
    }
  }


  /// Instant vendor totals (v2.7.231): apply the same pure mutation
  /// the transaction will run to the cached PO and push it into the
  /// displayed list BEFORE any network step, so billed/paid/due move
  /// on the tap. Pending-counts honesty: the saving/pending banner
  /// still owns the saved-vs-pending verdict; server truth
  /// (child event / reconcile) overwrites this on landing. Returns a
  /// revert closure for a server-REFUSED write; a queued pending
  /// write keeps the optimistic totals (discard reverts via outbox).
  void Function()? _optimisticPoMutation(
    String poId,
    Map<String, dynamic> Function(Map<String, dynamic> poData) mutate,
  ) {
    try {
      final cached = _cachedPurchaseOrders;
      final match = cached
          ?.where((p) => p.key == poId || p.id.toString() == poId)
          .firstOrNull;
      if (match == null) return null;
      final original = match.toJson();
      final mutated = mutate(Map<String, dynamic>.from(original));
      _reconcilePurchaseOrderFromServer(match.key, mutated);
      return () => _reconcilePurchaseOrderFromServer(match.key, original);
    } catch (_) {
      return null;
    }
  }

  /// Add a new Bill / Delivery entry onto a Vendor's Purchase Order
  /// Add a bill/delivery line to a purchase order.
  ///
  /// [entryId] is the idempotency key (v2.7.141): the caller mints one
  /// id per attempt and reuses it on retry. When an entry with that id
  /// already exists, the append is skipped — a first attempt that
  /// landed but never confirmed cannot double-add the bill.
  /// Null = legacy callers: a fresh id is minted, as before.
  Future<void> addVendorOrderEntry({
    required String poId,
    required double amount,
    String? notes,
    String? billUrl,
    // Backdated entry: the bill's book date. Null = today, stamped now.
    DateTime? entryDate,
    int? entryId,
    // Original entry moment, preserved by the pending flush. Null on
    // a fresh entry (including each bulk-import row) = now.
    DateTime? createdAt,
  }) async {
    final DateTime createdAtDate = createdAt ?? DateTime.now();
    final String createdAtIso = createdAtDate.toIso8601String();
    // Generated once outside the transaction: the transaction function may run
    // multiple times and must stay pure.
    final int id = entryId ?? DateTime.now().millisecondsSinceEpoch;
    final String stampIso = entryDate == null
        ? createdAtIso
        : DateTime(entryDate.year, entryDate.month, entryDate.day, 12)
            .toIso8601String();

    // Bounded end to end (16s) and verified against the server when it
    // stalls: a landed-but-unconfirmed bill reports saved instead of
    // failed, and the displayed PO is reconciled to server truth either
    // way. The whole call settles inside the 25s UI bound.
    final deadline = DateTime.now().add(_vendorWriteDeadline);
    Future<PendingWrite> queueBillPending() => enqueuePendingWrite(
          _vendorBillPending(
            poId: poId,
            vendorName: _vendorNameForPo(poId),
            entryId: id,
            amount: amount,
            notes: notes,
            billUrl: billUrl,
            entryDate: entryDate,
            stampIso: stampIso,
            createdAtIso: createdAtIso,
          ),
        );
    final revertBill = _optimisticPoMutation(
      poId,
      (poData) => applyVendorBillToPo(
        poData,
        poId: poId,
        entryId: id,
        amount: amount,
        notes: notes,
        billUrl: billUrl,
        stampIso: stampIso,
        createdAtIso: createdAtIso,
      ),
    );
    try {
      await runVendorWriteWithVerify(
        attempt: () => _transactPurchaseOrder(
          poId,
          (poData) => applyVendorBillToPo(
            poData,
            poId: poId,
            entryId: id,
            amount: amount,
            notes: notes,
            billUrl: billUrl,
            stampIso: stampIso,
            createdAtIso: createdAtIso,
          ),
          deadline: deadline,
        ),
        readPo: () => _readPoFromServer(poId),
        reconcile: (key, data) => _reconcilePurchaseOrderFromServer(key, data),
        listField: 'order_entries',
        recordId: id,
      );
    } on VendorWriteUnconfirmedException {
      // No usable connection (or the server could not be read): queue
      // the bill durably with the same entry id instead of losing it.
      // The flush re-runs this same function; the transaction's retry
      // guard makes a landed-but-unconfirmed bill a no-op.
      throw VendorWritePendingException(await queueBillPending());
    } catch (e) {
      // A write the server itself refused fails plainly and is never
      // queued; anything else is a connection failure — queue it.
      if (isServerRefusedWrite(e)) {
        revertBill?.call();
        rethrow;
      }
      throw VendorWritePendingException(await queueBillPending());
    }
    // Landed: a pending bill item for this entry id (a manual retry
    // of a pending bill, or the outbox flush) is done.
    _removePendingByKey('vendor_bill_$id');
  }

  /// Record Partial or Full Payment on a Purchase Order.
  ///
  /// [paymentId] is the idempotency key (v2.7.141): the caller mints one
  /// id per attempt and reuses it on retry. When a payment with that id
  /// already exists, the append is skipped — a first attempt that
  /// landed but never confirmed cannot double-record the payment.
  /// Null = legacy callers: a fresh id is minted, as before.
  Future<void> recordVendorPayment({
    required String poId,
    required int vendorId,
    required double amount,
    required String paymentMethod,
    String? notes,
    String? receiptUrl,
    // Backdated entry: the payment's book date. Null = today, stamped now.
    DateTime? entryDate,
    int? paymentId,
    // Original entry moment, preserved by the pending flush. Null on
    // a fresh entry (including each bulk-import row) = now.
    DateTime? createdAt,
  }) async {
    final DateTime createdAtDate = createdAt ?? DateTime.now();
    final String createdAtIso = createdAtDate.toIso8601String();
    final int id = paymentId ?? DateTime.now().millisecondsSinceEpoch;
    final String stampIso = entryDate == null
        ? createdAtIso
        : DateTime(entryDate.year, entryDate.month, entryDate.day, 12)
            .toIso8601String();

    // Bounded end to end (16s) and verified against the server when it
    // stalls: a landed-but-unconfirmed payment reports saved instead of
    // failed, and the displayed PO is reconciled to server truth either
    // way. The whole call settles inside the 25s UI bound.
    final deadline = DateTime.now().add(_vendorWriteDeadline);
    Future<PendingWrite> queuePaymentPending() => enqueuePendingWrite(
          _vendorPaymentPending(
            poId: poId,
            vendorId: vendorId,
            vendorName: _vendorNameForPo(poId),
            paymentId: id,
            amount: amount,
            paymentMethod: paymentMethod,
            notes: notes,
            receiptUrl: receiptUrl,
            entryDate: entryDate,
            stampIso: stampIso,
            createdAtIso: createdAtIso,
          ),
        );
    final revertPayment = _optimisticPoMutation(
      poId,
      (poData) => applyVendorPaymentToPo(
        poData,
        paymentId: id,
        amount: amount,
        paymentMethod: paymentMethod,
        notes: notes,
        receiptUrl: receiptUrl,
        stampIso: stampIso,
        createdAtIso: createdAtIso,
      ),
    );
    try {
      await runVendorWriteWithVerify(
        attempt: () => _transactPurchaseOrder(
          poId,
          (poData) => applyVendorPaymentToPo(
            poData,
            paymentId: id,
            amount: amount,
            paymentMethod: paymentMethod,
            notes: notes,
            receiptUrl: receiptUrl,
            stampIso: stampIso,
            createdAtIso: createdAtIso,
          ),
          vendorId: vendorId,
          deadline: deadline,
        ),
        readPo: () => _readPoFromServer(poId),
        reconcile: (key, data) => _reconcilePurchaseOrderFromServer(key, data),
        listField: 'payments',
        recordId: id,
      );
    } on VendorWriteUnconfirmedException {
      // No usable connection (or the server could not be read): queue
      // the payment durably with the same payment id instead of
      // losing it. The flush re-runs this same function; the
      // transaction's retry guard makes a landed-but-unconfirmed
      // payment a no-op.
      throw VendorWritePendingException(await queuePaymentPending());
    } catch (e) {
      // A write the server itself refused fails plainly and is never
      // queued; anything else is a connection failure — queue it.
      if (isServerRefusedWrite(e)) {
        revertPayment?.call();
        rethrow;
      }
      throw VendorWritePendingException(await queuePaymentPending());
    }
    // Landed: a pending payment item for this payment id (a manual
    // retry of a pending payment, or the outbox flush) is done.
    _removePendingByKey('vendor_payment_$id');
  }

  /// Delete a recorded vendor payment (30-minute grace unless bypassed).
  ///
  /// v2.7.207: the locate reads server truth via REST (never SDK
  /// `get()` — see [_locateVendorRecord]), the transaction addresses
  /// the exact located key, and success is reported only after a
  /// fresh REST read proves the payment gone and paid_amount
  /// recomputed. A transaction abort after REST proved the payment
  /// present is reported as a refused change with diagnostic
  /// counts, never as absence.
  Future<void> deleteVendorPayment({
    required String poId,
    required dynamic paymentId,
    bool bypassTimeCheck = false,
  }) async {
    final located = await _locateVendorRecord(
      poId: poId,
      listField: 'payments',
      recordId: paymentId,
      notFoundKind: 'Payment record',
    );
    if (!bypassTimeCheck &&
        isVendorRecordPastGraceWindow(located.record)) {
      throw Exception(
        'This payment was entered more than 30 minutes ago, so the '
        'admin password is needed to delete it.',
      );
    }
    // Expected paid after removal, from the server rows just read.
    var expectedPaid = 0.0;
    for (var i = 0; i < located.rows.length; i++) {
      final row = located.rows[i];
      if (i != located.index && row is Map) {
        expectedPaid += _poNum(row['amount']);
      }
    }
    Object? abortError;
    await runWriteWithVerify(
      attempt: () => _transactPurchaseOrder(
        located.poKey,
        (poData) {
          final currentPayments = _poList(poData['payments']);
          final payIndex =
              _resolveVendorRecordIndex(currentPayments, paymentId);
          if (payIndex == -1) {
            abortError = VendorRecordTransactionRefusedException(
              kind: 'Payment record',
              poId: poId,
              detail: _recordNotFoundDetail(currentPayments, paymentId),
            );
            return null;
          }
          final targetPay = currentPayments[payIndex] is Map
              ? Map<String, dynamic>.from(currentPayments[payIndex] as Map)
              : <String, dynamic>{};
          if (!bypassTimeCheck &&
              isVendorRecordPastGraceWindow(targetPay)) {
            abortError = Exception(
              'This payment was entered more than 30 minutes ago, so '
              'the admin password is needed to delete it.',
            );
            return null;
          }
          currentPayments.removeAt(payIndex);
          final totalCost =
              _poNum(poData['total_cost'] ?? poData['total_amount']);
          var verifiedPaid = 0.0;
          for (final p in currentPayments) {
            if (p is Map) verifiedPaid += _poNum(p['amount']);
          }
          final updated = Map<String, dynamic>.from(poData);
          updated['paid_amount'] = verifiedPaid;
          updated['payment_status'] =
              _poPaymentStatus(totalCost, verifiedPaid);
          updated['payments'] = currentPayments;
          return updated;
        },
        exactKey: true,
        abortError: () => abortError,
      ),
      verify: () async {
        final result = await verifyVendorRecordDeletedOnServer(
          readJson: (path, {timeout = const Duration(seconds: 3)}) =>
              _serverTruthReader.readJson(path, timeout: timeout),
          purchaseOrdersPath: FirebasePaths.purchaseOrders,
          poKey: located.poKey,
          listField: 'payments',
          recordId: paymentId,
          expectedPaid: expectedPaid,
        );
        if (result.poData != null) {
          _reconcilePurchaseOrderFromServer(located.poKey, result.poData!);
        }
        return switch (result.outcome) {
          VendorDeleteVerifyOutcome.landed => WriteVerifyOutcome.landed,
          VendorDeleteVerifyOutcome.notLanded =>
            WriteVerifyOutcome.notLanded,
          VendorDeleteVerifyOutcome.unknown => WriteVerifyOutcome.unknown,
        };
      },
      what: 'payment',
    );
  }

  /// Update a recorded vendor payment (30-minute grace unless bypassed).
  /// v2.7.207: REST locate, exact-key transaction, REST post-edit
  /// proof — same server-truth contract as [deleteVendorPayment].
  Future<void> updateVendorPayment({
    required String poId,
    required dynamic paymentId,
    required double newAmount,
    String? newMethod,
    String? newNotes,
    bool bypassTimeCheck = false,
    // Audit suffix appended to the payment's notes when this update passed
    // the admin-password gate (old records). Never set for young records,
    // so their notes stay exactly as typed.
    String? auditNote,
  }) async {
    final located = await _locateVendorRecord(
      poId: poId,
      listField: 'payments',
      recordId: paymentId,
      notFoundKind: 'Payment record',
    );
    if (!bypassTimeCheck &&
        isVendorRecordPastGraceWindow(located.record)) {
      throw Exception(
        'This payment was entered more than 30 minutes ago, so the '
        'admin password is needed to edit it.',
      );
    }
    Object? abortError;
    await runWriteWithVerify(
      attempt: () => _transactPurchaseOrder(
        located.poKey,
        (poData) {
          final currentPayments = _poList(poData['payments']);
          final payIndex =
              _resolveVendorRecordIndex(currentPayments, paymentId);
          if (payIndex == -1) {
            abortError = VendorRecordTransactionRefusedException(
              kind: 'Payment record',
              poId: poId,
              detail: _recordNotFoundDetail(currentPayments, paymentId),
            );
            return null;
          }
          final targetPay = currentPayments[payIndex] is Map
              ? Map<String, dynamic>.from(currentPayments[payIndex] as Map)
              : <String, dynamic>{};
          if (!bypassTimeCheck &&
              isVendorRecordPastGraceWindow(targetPay)) {
            abortError = Exception(
              'This payment was entered more than 30 minutes ago, so '
              'the admin password is needed to edit it.',
            );
            return null;
          }
          targetPay['amount'] = newAmount;
          if (newMethod != null) targetPay['payment_method'] = newMethod;
          if (newNotes != null || auditNote != null) {
            final base = newNotes ?? targetPay['notes']?.toString() ?? '';
            targetPay['notes'] =
                auditNote != null ? '$base$auditNote' : base;
          }
          currentPayments[payIndex] = targetPay;
          final totalCost =
              _poNum(poData['total_cost'] ?? poData['total_amount']);
          var verifiedPaid = 0.0;
          for (final p in currentPayments) {
            if (p is Map) verifiedPaid += _poNum(p['amount']);
          }
          final updated = Map<String, dynamic>.from(poData);
          updated['paid_amount'] = verifiedPaid;
          updated['payment_status'] =
              _poPaymentStatus(totalCost, verifiedPaid);
          updated['payments'] = currentPayments;
          return updated;
        },
        exactKey: true,
        abortError: () => abortError,
      ),
      verify: () async {
        // The edited row must hold the new amount on a fresh REST
        // read; existence alone would prove nothing.
        final read = await _serverTruthReader.readJson(
          '${FirebasePaths.purchaseOrders}/${located.poKey}',
          timeout: const Duration(seconds: 5),
        );
        if (!read.ok) return WriteVerifyOutcome.unknown;
        if (read.value is! Map) return WriteVerifyOutcome.notLanded;
        final data = Map<String, dynamic>.from(read.value as Map);
        _reconcilePurchaseOrderFromServer(located.poKey, data);
        final rows = _poList(data['payments']);
        final idx = _resolveVendorRecordIndex(rows, paymentId);
        if (idx == -1) return WriteVerifyOutcome.notLanded;
        final row = rows[idx];
        if (row is! Map) return WriteVerifyOutcome.notLanded;
        return (_poNum(row['amount']) - newAmount).abs() < 0.01
            ? WriteVerifyOutcome.landed
            : WriteVerifyOutcome.notLanded;
      },
      what: 'payment',
    );
  }

  /// Delete one order entry (bill) from a PO (30-minute grace unless
  /// bypassed). v2.7.207: REST locate, exact-key transaction, and
  /// post-delete REST proof that the bill is gone and billed
  /// recomputed — same contract as [deleteVendorPayment].
  Future<void> deleteVendorOrderEntry({
    required String poId,
    required dynamic entryId,
    bool bypassTimeCheck = false,
  }) async {
    final deadline = DateTime.now().add(_vendorWriteDeadline);
    final located = await _locateVendorRecord(
      poId: poId,
      listField: 'order_entries',
      recordId: entryId,
      notFoundKind: 'Order entry record',
      deadline: deadline,
    );
    if (!bypassTimeCheck &&
        isVendorRecordPastGraceWindow(located.record)) {
      throw Exception(
        'This bill was entered more than 30 minutes ago, so the '
        'admin password is needed to delete it.',
      );
    }
    var expectedBilled = 0.0;
    for (var i = 0; i < located.rows.length; i++) {
      final row = located.rows[i];
      if (i != located.index && row is Map) {
        expectedBilled += _poNum(row['amount']);
      }
    }
    Object? abortError;
    await runWriteWithVerify(
      attempt: () => _transactPurchaseOrder(
        located.poKey,
        (poData) {
          final currentEntries = _poList(poData['order_entries']);
          final entryIndex =
              _resolveVendorRecordIndex(currentEntries, entryId);
          if (entryIndex == -1) {
            abortError = VendorRecordTransactionRefusedException(
              kind: 'Order entry record',
              poId: poId,
              detail: _recordNotFoundDetail(currentEntries, entryId),
            );
            return null;
          }
          final targetEntry = currentEntries[entryIndex] is Map
              ? Map<String, dynamic>.from(currentEntries[entryIndex] as Map)
              : <String, dynamic>{};
          if (!bypassTimeCheck &&
              isVendorRecordPastGraceWindow(targetEntry)) {
            abortError = Exception(
              'This bill was entered more than 30 minutes ago, so the '
              'admin password is needed to delete it.',
            );
            return null;
          }
          currentEntries.removeAt(entryIndex);
          var newTotalCost = 0.0;
          for (final e in currentEntries) {
            if (e is Map) newTotalCost += _poNum(e['amount']);
          }
          final currentPaid = _poNum(poData['paid_amount']);
          final updated = Map<String, dynamic>.from(poData);
          updated['total_cost'] = newTotalCost;
          updated['total_amount'] = newTotalCost;
          updated['payment_status'] =
              _poPaymentStatus(newTotalCost, currentPaid);
          updated['order_entries'] = currentEntries;
          return updated;
        },
        deadline: deadline,
        exactKey: true,
        abortError: () => abortError,
      ),
      verify: () async {
        final result = await verifyVendorRecordDeletedOnServer(
          readJson: (path, {timeout = const Duration(seconds: 3)}) =>
              _serverTruthReader.readJson(path, timeout: timeout),
          purchaseOrdersPath: FirebasePaths.purchaseOrders,
          poKey: located.poKey,
          listField: 'order_entries',
          recordId: entryId,
          expectedBilled: expectedBilled,
        );
        if (result.poData != null) {
          _reconcilePurchaseOrderFromServer(located.poKey, result.poData!);
        }
        return switch (result.outcome) {
          VendorDeleteVerifyOutcome.landed => WriteVerifyOutcome.landed,
          VendorDeleteVerifyOutcome.notLanded =>
            WriteVerifyOutcome.notLanded,
          VendorDeleteVerifyOutcome.unknown => WriteVerifyOutcome.unknown,
        };
      },
      what: 'order entry',
    );
  }

  /// Update Purchase Order Status (e.g. 'Pending' -> 'Received')
  Future<void> updatePurchaseOrderStatus(String poId, String newStatus) async {
    final poRef = _database.ref('${FirebasePaths.purchaseOrders}/$poId');
    await poRef.update({
      'status': newStatus,
    });
  }

  /// Delete a whole Purchase Order. v2.7.157 (production batch 3):
  /// server-verified — the pre-read is bounded (5s), the remove is
  /// bounded (12s), and the node must be gone on a fresh server read
  /// before success is reported.
  Future<void> deleteVendorPurchaseOrder(String id, {bool bypassTimeCheck = false}) async {
    final poRef = _database.ref('${FirebasePaths.purchaseOrders}/$id');
    if (!bypassTimeCheck) {
      final snap = await poRef.get().timeout(const Duration(seconds: 5));
      if (snap.exists && snap.value != null) {
        final poData = _safeExtractPO(snap.value, poId: id);
        if (poData != null) {
          if (isVendorRecordPastGraceWindow(poData)) {
            throw Exception(
                'This purchase order was entered more than 30 minutes ago, '
                'so the admin password is needed to delete it.');
          }
        }
      }
    }
    await runWriteWithVerify(
      attempt: () => poRef.remove().timeout(const Duration(seconds: 12)),
      verify: () => _verifyNodeGoneOnServer(poRef),
      what: 'purchase order',
    );
  }

  /// Request printing a receipt from the computer printer connected via USB
  Future<void> requestRemotePrint({required Sale sale}) async {
    await _writePrintRequest(sale);
  }

  /// Same as [requestRemotePrint], but then polls the request node for the
  /// real outcome. The desktop's contract in `src/syncEngine.ts`: on a
  /// successful print it DELETES the node; on failure it writes
  /// `status: 'FAILED'` and leaves the node. So a vanished node means
  /// printed, FAILED means the desktop could not print, and a node still
  /// PENDING when the timeout expires means "sent, status unknown"
  /// (desktop offline, or still working) — never a claimed success.
  Future<PrintRequestOutcome> requestRemotePrintWithStatus({
    required Sale sale,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final printReqId = await _writePrintRequest(sale);
    final ref = _database.ref('${FirebasePaths.printRequests}/$printReqId');
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      await Future.delayed(const Duration(seconds: 1));
      try {
        // Bounded (v2.7.158): one stalled poll read must not eat the
        // whole wait — the catch below keeps polling until the
        // deadline, which still reports "sent, status unknown".
        final snap = await ref.get().timeout(const Duration(seconds: 2));
        if (!snap.exists || snap.value == null) {
          return PrintRequestOutcome.printed;
        }
        if (snap.value is Map) {
          final status =
              (snap.value as Map)['status']?.toString().toUpperCase();
          if (status == 'FAILED' || status == 'ERROR') {
            return PrintRequestOutcome.failed;
          }
          if (status == 'COMPLETED' || status == 'DONE') {
            return PrintRequestOutcome.printed;
          }
        }
      } catch (_) {
        // A failed poll read is not a failed print: keep waiting until
        // the timeout, which reports "sent, status unknown".
      }
    }
    return PrintRequestOutcome.unknown;
  }

  Future<String> _writePrintRequest(Sale sale) async {
    final String printReqId = 'print_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';
    final printRef = _database.ref('${FirebasePaths.printRequests}/$printReqId');

    final itemsPayload = (sale.items ?? []).map((i) => {
      'name': i.productName,
      'price': i.price,
      'qty': i.quantity,
      'total': i.total,
    },).toList();

    // Bounded (v2.7.158): a stalled print-request write must fail
    // plainly instead of holding the print.
    await printRef.set({
      'id': printReqId,
      'sale_id': sale.id,
      'timestamp': DateTime.now().toIso8601String(),
      'status': 'PENDING',
      'items': itemsPayload,
      'payment': {
        'subtotal': sale.subtotal,
        'discount': sale.discount,
        'tax': sale.tax,
        'total': sale.total,
        'change': sale.changeGiven,
        'cashierName': sale.userName ?? 'Mobile Cashier',
        'customerName': sale.customerName ?? '',
        'payments': [
          {
            'method': sale.paymentMethod,
            'amount': sale.amountTendered > 0 ? sale.amountTendered : sale.total,
          }
        ],
      },
    }).timeout(const Duration(seconds: 10));
    return printReqId;
  }

  /// Safely extracts a Purchase Order Map whether Firebase RTDB returns a Map, List, or nested structure
  Map<String, dynamic>? _safeExtractPO(dynamic rawValue, {String? poId, int? vendorId}) {
    if (rawValue == null) return null;
    if (rawValue is Map) {
      return Map<String, dynamic>.from(rawValue);
    }
    if (rawValue is List) {
      // 1. Search items for matching id FIRST: list position is not
      // identity — holes from deletions shift positions away from ids,
      // so an unverified index can return a different PO.
      for (final item in rawValue) {
        if (item is Map) {
          final itemId = item['id']?.toString();
          if (poId != null && itemId == poId) {
            return Map<String, dynamic>.from(item);
          }
        }
      }
      // 2. Integer index, only when the element there carries no
      // conflicting id field (absent id, or the id matches poId).
      final int? index = poId != null ? int.tryParse(poId) : null;
      if (index != null && index >= 0 && index < rawValue.length && rawValue[index] is Map) {
        final idField = (rawValue[index] as Map)['id']?.toString();
        if (idField == null || idField == poId) {
          return Map<String, dynamic>.from(rawValue[index] as Map);
        }
      }
      // 3. Search items for matching vendorId
      if (vendorId != null && vendorId != 0) {
        for (final item in rawValue) {
          if (item is Map) {
            final vId = item['vendor_id'] is int
                ? item['vendor_id']
                : int.tryParse(item['vendor_id']?.toString() ?? '');
            if (vId == vendorId) {
              return Map<String, dynamic>.from(item);
            }
          }
        }
      }
      // No blind fallback: returning the first map here once handed a
      // caller the wrong PO. No match means null and a clear error.
    }
    return null;
  }

  /// Dispose resources
  void dispose() {
    _disposeCollections();
    _cancelKhataCacheListeners();
    _connectionStatusController.close();
  }
}

/// Outcome of a remote (desktop) print request, as polled by
/// [FirebaseService.requestRemotePrintWithStatus]. [unknown] means the
/// request was sent but the desktop had not confirmed either way when
/// the poll timed out — report it as "sent, status unknown", never as
/// printed.
enum PrintRequestOutcome {
  printed,
  failed,
  unknown,
}

/// Connection status enum
enum ConnectionStatus {
  online,
  offline,
  connecting,
}

/// Extension to get display string for connection status
extension ConnectionStatusExtension on ConnectionStatus {
  String get displayName {
    switch (this) {
      case ConnectionStatus.online:
        return 'Online';
      case ConnectionStatus.offline:
        return 'Offline';
      case ConnectionStatus.connecting:
        return 'Connecting...';
    }
  }

  bool get isOnline => this == ConnectionStatus.online;
}
