import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';

/// Shape guards for khata-ledger snapshots (v2.7.168).
///
/// The incident behind them: on 2026-12-11 the user promoted four quick
/// ledgers to full customers (Waleed, Naji, Ramzan, Imam). Each promote
/// copied the WRONG data under the new customer key — 16-19 nested copies
/// of other customers' whole ledgers, each parsing as a 0-amount entry —
/// and then deleted the real ledger. The `promoteQuickKhata` code reads
/// correctly (`.ref(khataByCustomer(quickKey)).get()`, iterate children
/// as entries), yet the snapshot behaved as a whole/subset node; the
/// exact runtime trigger (stale cache? `.get()` semantics?) is unproven.
/// So the guard does not depend on the trigger: it validates the SHAPE
/// of what was read before any write, and refuses — changing nothing —
/// when the shape is wrong. A validate-then-write promote can never
/// repeat the disaster whatever the read returns.
///
/// The same classifiers drive the repair plan for the four victims:
/// garbage children (ledger-shaped) are deleted, real entries (if any
/// were added after the promote) are kept, and junk tombstones
/// (customer keys, not entry keys) are removed.

/// Thrown when a promote (or quick-ledger delete) is refused because
/// the ledger read did not come back shaped like one person's entries.
/// The message is plain words: it says what was wrong and that nothing
/// was changed, so the safe move (open the ledger again and retry) is
/// obvious. Never claims success or failure of a write — no write ran.
class PromoteRefusedException implements Exception {
  PromoteRefusedException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// True when [value] looks like one khata ENTRY: it carries an amount
/// plus its kind and date (or a `khata_`-prefixed id/sync_id, which
/// covers legacy rows whose type was never stamped — the balance helper
/// still reads a missing type as LOAN).
///
/// A whole LEDGER map never satisfies this: its top level holds
/// `customer_id` plus entry children, never `amount`/`type`. That is
/// the whole discrimination — the 2026-12-11 garbage children all
/// failed it, and every real entry passes it.
bool isEntryShaped(Map value) {
  final amount = value['amount'];
  final hasAmount = amount is num ||
      (amount is String && double.tryParse(amount) != null);
  if (!hasAmount) return false;
  final type = value['type']?.toString() ?? '';
  final timestamp = value['timestamp']?.toString() ?? '';
  if (type.isNotEmpty && timestamp.isNotEmpty) return true;
  final id = value['id']?.toString() ?? '';
  final syncId = value['sync_id']?.toString() ?? '';
  return id.startsWith('khata_') || syncId.startsWith('khata_');
}

/// True when the child [value] under key [key] looks like a whole
/// LEDGER, not one entry: a Map that is not entry-shaped and either
/// carries the key of a customer (`quick_...`) or holds entry-shaped
/// children of its own. Non-maps and empty maps are never ledger-shaped.
///
/// Recursive (v2.7.176): a copy of a copy counts too. The 2026-12-12
/// Ramzan plan was blocked by child `1797010256957` (Naji's new key) —
/// a node whose children are themselves whole ledgers, not entries —
/// so the one-level check called it "neither a real entry nor a wrong
/// copy" and the cleanup refused to run. A node is ledger-shaped when
/// any descendant at any depth is entry-shaped (or carries a customer
/// key), so nested copies of any depth are garbage. The depth bound
/// ([_maxLedgerNestingDepth]) keeps a pathological nest from recursing
/// without end; past it the node is not ledger-shaped, so it stays
/// unclassifiable and the guard still refuses — fail closed, never
/// forced. A node that is itself entry-shaped is never ledger-shaped.
const int _maxLedgerNestingDepth = 8;

bool isLedgerShapedChild(String key, dynamic value, {int depth = 0}) {
  if (value is! Map) return false;
  final map = Map<String, dynamic>.from(value);
  if (map.isEmpty) return false;
  if (isEntryShaped(map)) return false;
  if (QuickKhata.isQuickKey(key)) return true;
  if (depth >= _maxLedgerNestingDepth) return false;
  for (final child in map.entries) {
    final childValue = child.value;
    if (childValue is! Map) continue;
    final childMap = Map<String, dynamic>.from(childValue);
    if (isEntryShaped(childMap)) return true;
    if (isLedgerShapedChild(child.key.toString(), childMap,
        depth: depth + 1)) {
      return true;
    }
  }
  return false;
}

/// Outcome of validating a ledger snapshot for promote/delete.
class LedgerSnapshotValidation {
  const LedgerSnapshotValidation({
    required this.valid,
    required this.reason,
    this.entries = const {},
  });

  /// False when the snapshot must not be acted on.
  final bool valid;

  /// Plain-words refusal reason when [valid] is false; '' when valid.
  final String reason;

  /// Tombstone-filtered, validated entries (empty when invalid).
  final Map<String, Map<String, dynamic>> entries;
}

/// Validate a ledger snapshot before a promote (or quick-ledger
/// delete) acts on it. Every Map child must be entry-shaped; a single
/// ledger-shaped (or otherwise non-entry) child refuses the whole
/// operation, and so does an entry count that disagrees with
/// [expectedEntryCount] when one is supplied (the dialog shows the
/// ledger's entry count, so a mismatch means the read is stale or
/// wrong). Scalars and empty maps are skipped, matching the stream
/// builders. A null snapshot is a valid empty ledger — promoting an
/// empty ledger still creates the customer with balance 0.
///
/// A List snapshot (RTDB array coercion) is normalised to indexed
/// entries first, so a legitimately list-shaped ledger is not refused
/// for its shape alone.
LedgerSnapshotValidation validateLedgerSnapshotForPromote({
  required dynamic snapshotValue,
  required Set<String> deletedKeys,
  int? expectedEntryCount,
}) {
  Map<dynamic, dynamic>? snapshotMap;
  if (snapshotValue == null) {
    snapshotMap = null;
  } else if (snapshotValue is Map) {
    snapshotMap = snapshotValue;
  } else if (snapshotValue is List) {
    snapshotMap = <dynamic, dynamic>{
      for (var i = 0; i < snapshotValue.length; i++)
        if (snapshotValue[i] != null) i.toString(): snapshotValue[i],
    };
  } else {
    return const LedgerSnapshotValidation(
      valid: false,
      reason: 'The ledger could not be read — it did not come back as '
          'entries. Nothing was changed; open the ledger again and retry.',
    );
  }
  final entries = <String, Map<String, dynamic>>{};
  if (snapshotMap != null) {
    for (final kv in snapshotMap.entries) {
      final rawKey = kv.key.toString();
      final v = kv.value;
      if (v is! Map) continue;
      if (v.isEmpty) continue;
      final map = Map<String, dynamic>.from(v);
      if (isLedgerShapedChild(rawKey, map)) {
        return LedgerSnapshotValidation(
          valid: false,
          reason: 'The ledger read came back shaped like the whole khata '
              'book, not one person\'s ledger (child "$rawKey" looks like '
              'another customer\'s ledger). Nothing was changed — '
              'promoting now would copy the wrong history.',
        );
      }
      if (!isEntryShaped(map)) {
        return LedgerSnapshotValidation(
          valid: false,
          reason: 'The ledger read came back with a row ("$rawKey") that '
              'does not look like a khata entry. Nothing was changed — '
              'promoting now would copy the wrong history.',
        );
      }
      final syncId = map['sync_id']?.toString() ?? '';
      final id = map['id']?.toString() ?? '';
      if (deletedKeys.contains(rawKey) ||
          (syncId.isNotEmpty && deletedKeys.contains(syncId)) ||
          (id.isNotEmpty && deletedKeys.contains(id))) {
        continue;
      }
      entries[rawKey] = map;
    }
  }
  if (expectedEntryCount != null && entries.length != expectedEntryCount) {
    return LedgerSnapshotValidation(
      valid: false,
      reason: 'The ledger showed $expectedEntryCount '
          '${expectedEntryCount == 1 ? 'entry' : 'entries'} but the read '
          'found ${entries.length}. Nothing was changed — open the ledger '
          'again and retry.',
    );
  }
  return LedgerSnapshotValidation(valid: true, reason: '', entries: entries);
}

/// One victim of the 2026-12-11 promote disaster: the new full-customer
/// key the promote created and the quick key whose real ledger it
/// deleted.
class PromoteVictim {
  const PromoteVictim({
    required this.newKey,
    required this.quickKey,
    required this.displayName,
  });

  /// `customers/<newKey>` — the full-customer record (kept by the repair).
  final String newKey;

  /// The deleted quick ledger key; its junk tombstones live under
  /// `deleted_khata_entries/<quickKey>/`.
  final String quickKey;

  final String displayName;
}

/// The four quick ledgers promoted on 2026-12-11 ~22:30-22:31 PKT whose
/// histories the promote bug replaced with nested copies of other
/// customers' ledgers. Keys verified against live server data
/// (FNV-1a of the normalized names). The repair plans are built from
/// this registry — never from a fresh scan, so a future promote can
/// never be mistaken for one of these four.
const List<PromoteVictim> promoteDisasterVictims = <PromoteVictim>[
  PromoteVictim(
    newKey: '1797010244990',
    quickKey: 'quick_704a6fc80be18f0b',
    displayName: 'Waleed',
  ),
  PromoteVictim(
    newKey: '1797010256957',
    quickKey: 'quick_c4b1b9ba8e592865',
    displayName: 'Naji',
  ),
  PromoteVictim(
    newKey: '1797010264433',
    quickKey: 'quick_148fbf0bcf2415a0',
    displayName: 'Ramzan',
  ),
  PromoteVictim(
    newKey: '1797010275649',
    quickKey: 'quick_ee17a1c576987969',
    displayName: 'Imam',
  ),
];

/// True when a tombstone key is junk written by the bad promote: a
/// customer key, not an entry key. Entry keys always start with
/// `khata_` (fresh `khata_<ms>_<rand>`, sale-linked
/// `khata_sale_<saleId>_...`, and their sync_id/id twins), so a
/// `quick_...` key or a bare numeric key under
/// `deleted_khata_entries/<quickKey>/` can only be a customer key the
/// promote tombstoned by mistake. Anything else is kept — fail closed.
bool isJunkTombstoneKey(String key) {
  if (key.isEmpty) return false;
  if (QuickKhata.isQuickKey(key)) return true;
  return key.codeUnits.every((c) => c >= 0x30 && c <= 0x39);
}

/// What the repair would do for one victim, computed from live reads
/// only — no writes. The execution step re-plans fresh before writing,
/// so a plan shown to the user can never go stale.
class PromoteRepairPlan {
  const PromoteRepairPlan({
    required this.victim,
    required this.garbageChildKeys,
    required this.junkTombstoneKeys,
    required this.keptEntryKeys,
    required this.keptBalance,
    required this.storedBalance,
    required this.unclassifiableChildKeys,
  });

  final PromoteVictim victim;

  /// Ledger-shaped children under `customer_khata/<newKey>` to delete.
  final List<String> garbageChildKeys;

  /// Customer-key tombstones under
  /// `deleted_khata_entries/<quickKey>/` to delete.
  final List<String> junkTombstoneKeys;

  /// Real entries under `customer_khata/<newKey>` to keep (added after
  /// the promote, if any — the victims' original entries are gone from
  /// the server and are restored separately, never invented here).
  final List<String> keptEntryKeys;

  /// Balance of the kept entries.
  final double keptBalance;

  /// Stored `balance` field on `customers/<newKey>` at plan time.
  final double storedBalance;

  /// Non-empty Map children that are neither entry-shaped nor
  /// ledger-shaped. A plan with any is unsafe to execute — a human
  /// must look first.
  final List<String> unclassifiableChildKeys;

  bool get isSafeToExecute => unclassifiableChildKeys.isEmpty;

  bool get hasWork =>
      garbageChildKeys.isNotEmpty || junkTombstoneKeys.isNotEmpty;
}

/// Build the repair plan for one victim from a live ledger snapshot
/// and the live tombstone set. Pure — no reads, no writes.
PromoteRepairPlan buildPromoteRepairPlan({
  required PromoteVictim victim,
  required dynamic ledgerSnapshot,
  required Set<String> tombstoneKeys,
  double storedBalance = 0,
}) {
  final garbage = <String>[];
  final kept = <String>[];
  final unclassifiable = <String>[];
  final keptEntries = <String, Map<String, dynamic>>{};
  if (ledgerSnapshot is Map) {
    ledgerSnapshot.forEach((k, v) {
      final key = k.toString();
      if (v is! Map) return;
      if ((v as Map).isEmpty) return;
      final map = Map<String, dynamic>.from(v);
      if (isLedgerShapedChild(key, map)) {
        garbage.add(key);
      } else if (isEntryShaped(map)) {
        kept.add(key);
        keptEntries[key] = map;
      } else {
        unclassifiable.add(key);
      }
    });
  } else if (ledgerSnapshot is List) {
    for (var i = 0; i < ledgerSnapshot.length; i++) {
      final v = ledgerSnapshot[i];
      if (v is! Map || v.isEmpty) continue;
      final map = Map<String, dynamic>.from(v);
      final key = i.toString();
      if (isLedgerShapedChild(key, map)) {
        garbage.add(key);
      } else if (isEntryShaped(map)) {
        kept.add(key);
        keptEntries[key] = map;
      } else {
        unclassifiable.add(key);
      }
    }
  }
  final junkTombs =
      tombstoneKeys.where(isJunkTombstoneKey).toList()..sort();
  garbage.sort();
  kept.sort();
  unclassifiable.sort();
  return PromoteRepairPlan(
    victim: victim,
    garbageChildKeys: garbage,
    junkTombstoneKeys: junkTombs,
    keptEntryKeys: kept,
    keptBalance: khataBalanceFromEntries(keptEntries),
    storedBalance: storedBalance,
    unclassifiableChildKeys: unclassifiable,
  );
}

/// REST-verify matcher for the repair: the ledger node holds no garbage
/// child anymore. A null node (every child was garbage) passes.
bool repairGarbageGone(dynamic value, List<String> garbageKeys) {
  if (value == null) return true;
  if (value is! Map) return false;
  return garbageKeys.every((k) => !value.containsKey(k));
}

/// REST-verify matcher for the repair: the tombstone node holds no junk
/// key anymore. A null node (only junk was there) passes.
bool repairJunkTombstonesGone(dynamic value, List<String> junkKeys) {
  if (value == null) return true;
  if (value is! Map) return false;
  return junkKeys.every((k) => !value.containsKey(k));
}

/// Outcome of one victim's repair execution.
enum PromoteRepairStatus {
  /// Garbage + junk tombstones deleted and server-verified.
  cleaned,

  /// Nothing to delete — the ledger was already clean.
  alreadyClean,

  /// Not executed: the plan was unsafe (unclassifiable children) or a
  /// step failed; [detail] says why.
  skipped,

  /// The delete ran but the server verify did not confirm it.
  failed,
}

class PromoteRepairOutcome {
  const PromoteRepairOutcome({
    required this.victim,
    required this.status,
    required this.detail,
  });

  final PromoteVictim victim;
  final PromoteRepairStatus status;
  final String detail;
}

/// Outcome of restoring one entry by its original key.
enum RestoreEntryStatus {
  /// Written and server-verified.
  restored,

  /// The key already holds an entry — left untouched, never double-added.
  alreadyPresent,

  /// Refused: the supplied row is not entry-shaped.
  refused,

  /// The server could not be read, so presence could not be established.
  unknown,

  /// The write ran but the server verify did not confirm it.
  failed,
}

class RestoreKhataEntryOutcome {
  const RestoreKhataEntryOutcome({
    required this.entryKey,
    required this.status,
    required this.detail,
  });

  final String entryKey;
  final RestoreEntryStatus status;
  final String detail;
}

/// Outcome of a whole restore batch.
class RestoreKhataEntriesResult {
  const RestoreKhataEntriesResult({required this.outcomes});

  final List<RestoreKhataEntryOutcome> outcomes;

  int get restoredCount => outcomes
      .where((o) => o.status == RestoreEntryStatus.restored)
      .length;

  int get alreadyPresentCount => outcomes
      .where((o) => o.status == RestoreEntryStatus.alreadyPresent)
      .length;
}
