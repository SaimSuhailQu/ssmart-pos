import 'package:ssmart_pos_admin/models/customer.dart';

/// Name-only "quick khata" ledgers: khata for misc/minor people WITHOUT
/// creating a customer record.
///
/// A quick ledger lives under `customer_khata/<quickKey>` — the SAME tree
/// as normal ledgers, so every existing ledger reader (streams, tombstone
/// filtering, balance helper, Daily Cash) sees it with zero new nodes.
/// What makes it "quick" is only its key and the absence of a
/// `customers/<quickKey>` record:
///
/// - Keys are `quick_<16 hex chars of FNV-1a over the normalized name>`.
///   Real customer keys are numeric ids, millisecond timestamps, or
///   Firebase push keys (`-N...`) — none can start with `quick_`, so a
///   quick key can never collide with or be mistaken for a real customer.
/// - Normalization is trim + collapse whitespace + lowercase, so typing
///   "  ali  khan ", "Ali Khan" or "ALI KHAN" always lands on the same
///   ledger, on any device (FNV-1a is hand-rolled here because Dart's
///   String.hashCode is not stable across runs).
/// - Quick ledgers carry NO phone, so they never enter phone matching
///   (the v2.6.11 "0"-phone rule): nothing merges them with a customer.
/// - Writers must never create a `customers/<quickKey>` row for an
///   unpromoted quick ledger — see FirebaseService._isUnpromotedQuickKey.
///   Promotion (making a full customer) re-keys the history into a normal
///   numeric key via one atomic multi-path update; it never writes a
///   customer record under the quick key, because the desktop sync
///   ingests non-numeric customer keys as NEW local rows and would
///   duplicate the person.
class QuickKhata {
  static const String keyPrefix = 'quick_';

  static bool isQuickKey(String key) => key.startsWith(keyPrefix);

  /// Display form: trimmed, single spaces, original casing kept.
  static String normalizeName(String raw) =>
      raw.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// Key form: the display form, lowercased.
  static String normalizedKeyPart(String raw) =>
      normalizeName(raw).toLowerCase();

  /// Deterministic ledger key for a typed name. Same name (up to case
  /// and spacing) always yields the same key, on every device.
  static String keyForName(String rawName) {
    final normalized = normalizedKeyPart(rawName);
    // FNV-1a 64-bit. Dart ints wrap modulo 2^64, so the mask below
    // only keeps the value non-negative for the hex rendering.
    var hash = 0xcbf29ce484222325;
    for (final unit in normalized.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return '$keyPrefix${hash.toRadixString(16).padLeft(16, '0')}';
  }

  /// The display fallback [CustomerModel.fromJson] used to stamp on a
  /// nameless record (before v2.7.168). Never a real typed quick-khata
  /// name: writers must never stamp it as a `quick_name`, and readers
  /// must never let it outrank an older real name. (A bill picked from
  /// the nameless stray row stamped exactly this value onto Ramzan's
  /// newest entry in 2026-12-05, and the Khata page — which names a
  /// ledger from its newest entry — flipped from "Ramzan" back to
  /// "Customer".) Kept as the legacy poison value even though fromJson
  /// now stamps [CustomerModel.unnamedLabel] — old rows still carry it.
  static const String fallbackName = 'Customer';

  /// True when [name] is a real typed name worth stamping or
  /// displaying: non-empty and not one of the code fallbacks — neither
  /// the legacy 'Customer' poison nor the current 'Unnamed' label.
  static bool isUsableQuickName(String? name) =>
      name != null &&
      name.isNotEmpty &&
      name != fallbackName &&
      name != CustomerModel.unnamedLabel;

  /// Display name for a quick ledger from its kept (tombstone-filtered)
  /// entries: the newest entry's usable `quick_name`, with the same
  /// newest-wins / later-iteration-wins-on-ties rule the ledger stream
  /// always used. Entries stamped with the fallback are skipped, so a
  /// poisoned newest entry can't clobber an older real name; '' when
  /// no entry carries a usable name (the caller falls back to the
  /// generic label — no name is ever invented here).
  static String displayNameFromEntries(
    Iterable<Map<String, dynamic>> entries,
  ) {
    var displayName = '';
    var newestTs = '';
    for (final e in entries) {
      final ts = e['timestamp']?.toString() ?? '';
      final qn = e['quick_name']?.toString() ?? '';
      if (isUsableQuickName(qn) && ts.compareTo(newestTs) >= 0) {
        displayName = qn;
        newestTs = ts;
      }
    }
    return displayName;
  }

  /// A synthetic customer row so the existing khata UI (details sheet,
  /// transaction dialog, checkout picker) can work with a quick ledger
  /// unchanged. Phone/email are empty on purpose: no WhatsApp, no
  /// phone matching, no customer record.
  static CustomerModel asCustomer({
    required String key,
    required String displayName,
    double balance = 0,
  }) {
    return CustomerModel(
      id: key,
      key: key,
      name: displayName,
      phone: '',
      email: '',
      points: 0,
      balance: balance,
    );
  }

  /// Merge the `customers/` stream rows with the enumerated quick ledgers
  /// into the rows the Khata list renders: exactly one row per dbKey.
  ///
  /// A stray `customers/<quickKey>` record — written when another writer
  /// ingested a quick key as a customer row — shares its dbKey with the
  /// real quick ledger, and the stray carries no name, so
  /// [CustomerModel.fromJson] falls back to
  /// [CustomerModel.unnamedLabel]. Without this merge the same person renders twice: the nameless record and the
  /// ledger, and the headline total counts both balances. The ledger's
  /// synthetic row wins: the real display name from the newest entry's
  /// `quick_name` and the live tombstone-filtered balance. The stray
  /// record itself is NOT deleted here — it only stops rendering; its
  /// removal is a separate live-data decision.
  ///
  /// Rows with no ledger counterpart keep their position and values,
  /// including a quick-keyed row whose ledger currently has no entries
  /// (the enumeration skips empty ledgers). Order is preserved:
  /// customers in stream order, then ledgers in ledger order.
  static List<CustomerModel> mergeRows({
    required List<CustomerModel> customers,
    required List<QuickKhataLedger> ledgers,
  }) {
    final ledgerKeys = <String>{for (final l in ledgers) l.key};
    return <CustomerModel>[
      for (final c in customers)
        if (!ledgerKeys.contains(c.dbKey)) c,
      for (final l in ledgers) l.asCustomer,
    ];
  }
}

/// One quick ledger, as enumerated from the `customer_khata` tree: the
/// key, the name as first typed (from the newest entry's `quick_name`),
/// the tombstone-filtered balance, and the newest entry timestamp.
class QuickKhataLedger {
  final String key;
  final String displayName;
  final double balance;
  final int entryCount;
  final String lastTimestamp;

  const QuickKhataLedger({
    required this.key,
    required this.displayName,
    required this.balance,
    required this.entryCount,
    required this.lastTimestamp,
  });

  CustomerModel get asCustomer => QuickKhata.asCustomer(
        key: key,
        displayName: displayName,
        balance: balance,
      );
}
