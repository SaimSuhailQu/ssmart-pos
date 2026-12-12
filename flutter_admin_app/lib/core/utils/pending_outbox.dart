import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';

/// Durable offline outbox (v2.7.178): writes that could not be
/// server-verified because there was no connection are stored locally
/// as PENDING — visibly distinct from saved — and flushed with their
/// SAME key when the connection is back.
///
/// The history: since the server-verification program (v2.7.151–
/// v2.7.165) no write reports success without server proof (a REST
/// read, never the SDK's local copy). Offline or stalled, the verify
/// cannot run, so the write reported failure — the red "may already
/// have landed" banner — instead of saving. Before that, an offline
/// save showed success at once and usually synced later, and the shop
/// ran offline. The verification fix traded that away: there is NO
/// outbox in the app — the only queue is the Firebase SDK's own
/// persistence queue, and live evidence (2026-12-11, entry
/// khata_1796983845304_1904) proves a queued write can sit unflushed
/// for 5+ hours and then be gone entirely.
///
/// The rule this file exists to enforce (verified_sync_writes skill):
/// pending is pending, saved is server proof. A pending entry is
/// NEVER counted as saved money — totals and balances are computed
/// from server entries only; the pending row is shown separately with
/// a "Pending" mark. A flush re-issues the write with its SAME key
/// and the existing server verify, so it can never double-add.
///
/// Storage: one JSON file in the app documents directory (the same
/// pattern as BackupHistoryStore), written atomically (temp file +
/// rename) so a force-close mid-write cannot corrupt it. A missing,
/// empty or corrupt file settles to an empty outbox — the outbox must
/// never crash the app or block a save.

/// What kind of write is pending. Only kinds with a stable
/// idempotency key and a re-issue path live here.
enum PendingWriteKind {
  /// Money-mode khata entry (LOAN / PAYMENT). Key is the entry key
  /// minted once by the caller ([newKhataEntryKey]); the flush
  /// re-runs [FirebaseService.recordKhataTransaction] with it.
  khataMoney,

  /// The khata leg of a sale that already landed (Items-mode sale or
  /// checkout): the sale is on the server, its ledger entry is not.
  /// Key is the linked entry key (`khata_sale_<saleId>_<ms>`); the
  /// flush re-runs the leg helper with the same sale.
  khataSaleLeg,

  /// A whole sale (checkout or Items-mode khata entry) that never got
  /// server proof. Key is the checkout-attempt id ([clientTxId]) when
  /// present, else the sale id; the flush re-runs
  /// [FirebaseService.processMobileSale] with the same id, and the
  /// server-side claim dedups a sale that landed but never confirmed.
  sale,
}

/// One pending write. Immutable; [copyWith] makes the attempts bump.
class PendingWrite {
  const PendingWrite({
    required this.key,
    required this.kind,
    required this.customerId,
    required this.customerName,
    required this.amount,
    required this.type,
    required this.timestampIso,
    required this.createdAtMs,
    this.attempts = 0,
    required this.payload,
    this.duplicateSuspected = false,
    this.duplicateDetail,
    this.duplicateAllowed = false,
  });

  /// Idempotency key: the entry key, the linked leg key, or the
  /// checkout-attempt id. Never re-minted — a retry and the flush
  /// both reuse this exact key.
  final String key;

  final PendingWriteKind kind;

  /// Customer the write belongs to ('' when none, e.g. a cash sale).
  final String customerId;

  final String customerName;

  /// Amount in rupees, for the pending row display.
  final double amount;

  /// 'LOAN' or 'PAYMENT', for the pending row display.
  final String type;

  /// Book timestamp (ISO) of the write, for the pending row display
  /// and for ordering among server rows.
  final String timestampIso;

  /// When the write was queued (epoch millis); FIFO order is by this.
  final int createdAtMs;

  /// Flush attempts so far. At 5 the auto-flush stops retrying this
  /// item on its own (it stays listed; a manual Retry resets it).
  final int attempts;

  /// Kind-specific args needed to re-issue the write. The flush
  /// lives in FirebaseService; this map is just data. For khata
  /// kinds it also carries 'ledgerRow': the row map the detail
  /// sheet merges in (see [toLedgerRow]).
  final Map<String, dynamic> payload;

  /// Multi-device duplicate flag (v2.7.178): the flush found an
  /// entry just like this one already on the server (same customer,
  /// same day, same amount, same direction — entered on another
  /// device while this phone was offline). The item stays pending
  /// and is NEVER sent or dropped silently: the user picks "send
  /// anyway" (genuine repeat) or Discard.
  final bool duplicateSuspected;

  /// Plain-words sentence for the flag, from [DuplicateHit.describe]
  /// (e.g. 'Rs 500 loan (udhaar) already on this khata (12 Dec
  /// 2026).'); null when not suspected.
  final String? duplicateDetail;

  /// The user confirmed this flagged entry is a genuine repeat: the
  /// flush sends it with its ORIGINAL key, skipping the duplicate
  /// check. Never set by the flush itself — only by the explicit
  /// "send anyway" tap.
  final bool duplicateAllowed;

  static const _unset = Object();

  PendingWrite copyWith({
    int? attempts,
    bool? duplicateSuspected,
    Object? duplicateDetail = _unset,
    bool? duplicateAllowed,
  }) =>
      PendingWrite(
        key: key,
        kind: kind,
        customerId: customerId,
        customerName: customerName,
        amount: amount,
        type: type,
        timestampIso: timestampIso,
        createdAtMs: createdAtMs,
        attempts: attempts ?? this.attempts,
        payload: payload,
        duplicateSuspected: duplicateSuspected ?? this.duplicateSuspected,
        duplicateDetail: duplicateDetail == _unset
            ? this.duplicateDetail
            : duplicateDetail as String?,
        duplicateAllowed: duplicateAllowed ?? this.duplicateAllowed,
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'kind': kind.name,
        'customerId': customerId,
        'customerName': customerName,
        'amount': amount,
        'type': type,
        'timestampIso': timestampIso,
        'createdAtMs': createdAtMs,
        'attempts': attempts,
        'payload': payload,
        'duplicateSuspected': duplicateSuspected,
        'duplicateDetail': duplicateDetail,
        'duplicateAllowed': duplicateAllowed,
      };

  /// Tolerant parse: a malformed row returns null and is dropped by
  /// the loader, never a crash. Unknown kinds are dropped too.
  static PendingWrite? fromJson(dynamic value) {
    if (value is! Map) return null;
    try {
      final key = value['key']?.toString() ?? '';
      final kindName = value['kind']?.toString() ?? '';
      final kind = PendingWriteKind.values
          .where((k) => k.name == kindName)
          .firstOrNull;
      if (key.isEmpty || kind == null) return null;
      // A present-but-unparseable amount is corrupt data, not a
      // zero: drop the row. A missing amount defaults to 0.0 (the
      // 'missing optional fields' case below).
      final amountRaw = value['amount'];
      final double? amount = amountRaw == null
          ? 0.0
          : amountRaw is num
              ? amountRaw.toDouble()
              : double.tryParse(amountRaw.toString());
      if (amount == null) return null;
      final payloadRaw = value['payload'];
      // A present-but-not-a-map payload is corrupt data (the flush
      // needs the entry/sale JSON inside it): drop the row. A
      // missing payload defaults to empty.
      if (payloadRaw != null && payloadRaw is! Map) return null;
      final payload = payloadRaw is Map
          ? Map<String, dynamic>.from(payloadRaw)
          : <String, dynamic>{};
      return PendingWrite(
        key: key,
        kind: kind,
        customerId: value['customerId']?.toString() ?? '',
        customerName: value['customerName']?.toString() ?? '',
        amount: amount,
        type: value['type']?.toString() ?? 'LOAN',
        timestampIso: value['timestampIso']?.toString() ?? '',
        createdAtMs: (value['createdAtMs'] is num)
            ? (value['createdAtMs'] as num).toInt()
            : DateTime.now().millisecondsSinceEpoch,
        attempts: (value['attempts'] is num)
            ? (value['attempts'] as num).toInt()
            : 0,
        payload: payload,
        duplicateSuspected: value['duplicateSuspected'] == true,
        duplicateDetail: value['duplicateDetail']?.toString(),
        duplicateAllowed: value['duplicateAllowed'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// The row map the khata detail sheet merges into the server
  /// ledger for display, or null when this pending write has no
  /// ledger row (e.g. a cash sale). The row carries `'pending':
  /// true` so the sheet renders it distinctly and never counts it
  /// in the balance. Same shape as a server entry row (`key`,
  /// `sync_id`, `type`, `amount`, `timestamp`, `notes`,
  /// `payment_method`).
  Map<String, dynamic>? toLedgerRow() {
    final rowRaw = payload['ledgerRow'];
    if (rowRaw is Map) {
      final row = Map<String, dynamic>.from(rowRaw);
      row['key'] = key;
      row['pending'] = true;
      // The detail sheet shows the duplicate flag on the row and
      // offers "send anyway" / Discard from the row's tap dialog.
      if (duplicateSuspected) {
        row['duplicateSuspected'] = true;
        if (duplicateDetail != null) {
          row['duplicateDetail'] = duplicateDetail;
        }
      }
      return row;
    }
    return null;
  }
}

/// Merge [pending] into [existing] by key: an item already queued
/// (same key) is kept as-is — a re-enqueue after a stalled first
/// attempt must never duplicate or re-mint it. Result is FIFO
/// (oldest first).
List<PendingWrite> mergePendingWrites(
  List<PendingWrite> existing,
  PendingWrite incoming,
) {
  if (existing.any((p) => p.key == incoming.key)) {
    return List<PendingWrite>.unmodifiable(existing);
  }
  final merged = [...existing, incoming]
    ..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
  return List<PendingWrite>.unmodifiable(merged);
}

/// Merge pending rows into server ledger rows for display: server
/// rows first by their own order, pending rows interleaved by
/// timestamp (newest first, same as the ledger sort). Pending rows
/// keep their `'pending': true` flag; callers must compute balances
/// from the server rows only — this merge is display-only. A pending
/// row whose key the server already holds (landed while its removal
/// was in flight) shows once, as the server row.
List<Map<String, dynamic>> mergeLedgerRows(
  List<Map<String, dynamic>> serverRows,
  List<PendingWrite> pending,
) {
  final serverKeys = {
    for (final r in serverRows)
      r['key']?.toString() ??
          r['sync_id']?.toString() ??
          r['id']?.toString() ??
          '',
  };
  final rows = <Map<String, dynamic>>[...serverRows];
  for (final p in pending) {
    final row = p.toLedgerRow();
    if (row == null) continue;
    if (serverKeys.contains(row['key']?.toString())) continue;
    rows.add(row);
  }
  rows.sort((a, b) {
    final tA = a['timestamp']?.toString() ?? '';
    final tB = b['timestamp']?.toString() ?? '';
    return tB.compareTo(tA);
  });
  return rows;
}

/// Flush-time duplicate decision (v2.7.178, multi-device case):
/// given a pending item and the SERVER ledger rows for its customer
/// (tombstone-filtered, as [customerKhataEntriesFromData] returns
/// them), return the duplicate hit when the server already holds the
/// same entry — same day, same amount, same direction — or null when
/// the item may send.
///
/// Same rule as the entry card's guard (v2.7.140,
/// [findKhataDuplicate]): check for duplication, but NEVER just skip
/// an entry — the caller flags the item pending and asks the user.
/// Non-khata sales return null (no ledger entry to match; identical
/// cash sales in one day are routine, so flagging them would cry
/// wolf). Items already allowed (send-anyway) return null. The
/// item's own key is excluded, so a re-flush after a half-landed
/// first attempt never flags its own entry; for a sale the whole
/// `khata_sale_<saleId>_` prefix is excluded, since the leg key is
/// minted at flush time. An undatable entry returns null (fail-open).
DuplicateHit? findPendingFlushDuplicate(
  PendingWrite item,
  List<Map<String, dynamic>> serverRows,
) {
  if (item.duplicateAllowed) return null;
  final String type;
  final double amount;
  final String? excludeKey;
  final String? excludePrefix;
  if (item.kind == PendingWriteKind.khataMoney) {
    type = item.type;
    amount = item.amount;
    excludeKey = item.key;
    excludePrefix = null;
  } else if (item.kind == PendingWriteKind.khataSaleLeg) {
    type = 'LOAN';
    amount = item.amount;
    excludeKey = item.key;
    excludePrefix = null;
  } else {
    // Sale kind: only a khata-method sale has a ledger entry to
    // match against; a cash/online sale has none.
    final method = item.payload['paymentMethod']?.toString() ?? '';
    if (!isKhataPaymentMethod(method)) return null;
    type = 'LOAN';
    amount = item.amount;
    excludeKey = null;
    excludePrefix =
        'khata_sale_${item.payload['saleId']?.toString() ?? ''}_';
  }
  final when = DateTime.tryParse(item.timestampIso);
  if (when == null) return null;
  final date = DateTime(when.year, when.month, when.day);
  final rows = serverRows.where((row) {
    final key = row['key']?.toString() ??
        row['sync_id']?.toString() ??
        row['id']?.toString() ??
        '';
    if (excludeKey != null && key == excludeKey) return false;
    if (excludePrefix != null &&
        excludePrefix.isNotEmpty &&
        key.startsWith(excludePrefix)) {
      return false;
    }
    return true;
  }).toList();
  return findKhataDuplicate(
    entries: rows,
    amount: amount,
    date: date,
    type: type,
  );
}

/// True when [error] is a write the server itself refused (e.g. a
/// rules denial): such a write must fail plainly and is NEVER queued
/// as pending — re-issuing it would fail the same way forever. Every
/// other failure (timeout, socket, unknown) is treated as a
/// connection failure and may be queued: the flush re-issues with the
/// same key, and the server-side guard decides whether it landed.
bool isServerRefusedWrite(Object error) {
  return error is FirebaseException && error.code == 'permission-denied';
}

/// Thrown when a khata entry could not be server-verified because
/// there was no usable connection — but it is now durably queued in
/// the outbox instead of lost. NOT a failure: the entry will send
/// itself when the connection is back, with the same key. Callers
/// show this as "Pending", never as a red failure.
class KhataWritePendingException implements Exception {
  KhataWritePendingException(this.item, {this.note});

  /// The queued write (its key is the idempotency key for retries).
  final PendingWrite item;

  /// Optional caller message (e.g. the photo sheet's "N of M
  /// pending"); defaults to the single-entry wording below.
  final String? note;

  /// Plain-words message for snackbars: pending, never saved.
  String get message => toString();

  @override
  String toString() =>
      note ??
      'Khata entry pending — it will send when you\u2019re back online. '
          'It is NOT on the server yet.';
}

/// Thrown when a sale could not be server-verified because there was
/// no usable connection — but it is now durably queued in the outbox
/// instead of lost. Same contract as [KhataWritePendingException].
class SaleWritePendingException implements Exception {
  SaleWritePendingException(this.item, {this.note});

  final PendingWrite item;
  final String? note;

  /// Plain-words message for snackbars: pending, never saved.
  String get message => toString();

  @override
  String toString() =>
      note ??
      'Sale pending — it will send when you\u2019re back online. '
          'It is NOT on the server yet.';
}

/// Durable store for the outbox: one JSON file in the app documents
/// directory, written atomically (temp file + rename) so a
/// force-close mid-write cannot corrupt it. Best-effort throughout:
/// a missing, empty or corrupt file loads as an empty outbox, and a
/// failed save is swallowed (the in-memory list is still the truth
/// for this session). The directory provider is injectable so tests
/// can point at a temp dir.
class PendingOutboxStore {
  PendingOutboxStore({Future<Directory> Function()? directoryProvider})
      : _directoryProvider =
            directoryProvider ?? getApplicationDocumentsDirectory;

  static const String fileName = 'pending_outbox.json';
  static const int maxAttempts = 5;

  final Future<Directory> Function() _directoryProvider;

  Future<List<PendingWrite>> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return const <PendingWrite>[];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const <PendingWrite>[];
      return decoded
          .map(PendingWrite.fromJson)
          .whereType<PendingWrite>()
          .toList();
    } catch (_) {
      return const <PendingWrite>[];
    }
  }

  Future<void> save(List<PendingWrite> items) async {
    try {
      final file = await _file();
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        jsonEncode(items.map((p) => p.toJson()).toList()),
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (_) {
      // Best-effort: the in-memory outbox still works this session.
    }
  }

  Future<File> _file() async {
    final dir = await _directoryProvider();
    return File('${dir.path}/$fileName');
  }
}
