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
/// NEVER reported as saved — the save sheet and snackbar say Pending,
/// never Saved — but it DOES count in the shown balance/total at once
/// (v2.7.183, user 2026-12-12: "a wasool should deduct even before
/// it gets online"). The stored/server balance is only ever moved by
/// confirmed writes; the displayed figure is confirmed + pending,
/// computed locally through the delta helpers below, and ALWAYS
/// carries an amber "Pending" marker next to it while any pending
/// item is inside it. A flush re-issues the write with its SAME key
/// and the existing server verify, so it can never double-add — when
/// it lands, the pending row is removed at the same moment the server
/// ledger gains it, so the shown figure does not move. When the user
/// discards a pending entry, the delta drops with it and the UI says
/// the pending amount came off; it never silently stays deducted and
/// never silently reverts.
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

  /// An expense that never got server proof (v2.7.183). Key is
  /// 'expense_<expenseId>'; the flush re-runs
  /// [FirebaseService.addExpense] with the same id.
  expense,

  /// A cash movement (pool transfer / owner draw) that never got
  /// server proof (v2.7.183). Key is 'cash_<movementId>'; the flush
  /// re-runs [FirebaseService.addCashMovement] with the same id.
  cashMovement,

  /// A bill added to a vendor PO that never got server proof
  /// (v2.7.183). Key is 'vendor_bill_<entryId>'; the flush re-runs
  /// [FirebaseService.addVendorOrderEntry] with the same entry id,
  /// and the transaction's retry guard makes a landed-but-unconfirmed
  /// bill a no-op.
  vendorBill,

  /// A payment recorded on a vendor PO that never got server proof
  /// (v2.7.183). Key is 'vendor_payment_<paymentId>'; the flush
  /// re-runs [FirebaseService.recordVendorPayment] with the same
  /// payment id.
  vendorPayment,

  /// A vendor bill saved through [FirebaseService.saveVendorPurchaseOrder]
  /// (the vendors-screen Add Bill dialog: new PO, or a bill + payment
  /// merged into the vendor's PO) that never got server proof
  /// (v2.7.183). Key is 'vendor_po_<entryId>'; the flush re-calls
  /// saveVendorPurchaseOrder with the same args and the same entry id
  /// (and no explicit PO id, so the lookup runs again: a merge that
  /// landed is a no-op by its entry id, a fresh create that landed is
  /// found by vendor and merged the same way).
  vendorPo,

  /// A daily closing that never got server proof (v2.7.183). Key is
  /// 'closing_<closingId>'; the flush re-runs
  /// [FirebaseService.saveDailyClosing] with the same id.
  dailyClosing,

  /// A counted-pile save on a closing that never got server proof
  /// (v2.7.183). Key is 'pile_<closingId>'; the flush re-runs
  /// [FirebaseService.saveCountedPile] with the same closing id and
  /// value — the write is idempotent by nature (same field, same
  /// value), so it needs no duplicate check.
  countedPile,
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

  /// 'LOAN' or 'PAYMENT' for khata kinds; for the v2.7.183 kinds a
  /// short label ('EXPENSE', 'BILL', 'PAYMENT', 'CLOSING', or the
  /// cash-movement kind name) — the pending row display reads the
  /// payload's display row, not this field.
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
      // The grace window runs from original entry, including while
      // the row is still pending. Older queued payloads may not carry
      // createdAtIso; the outbox item's own creation time is then the
      // original entry moment and must not move on flush/retry.
      row['created_at'] ??= payload['createdAtIso'] ??
          DateTime.fromMillisecondsSinceEpoch(createdAtMs)
              .toIso8601String();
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

  /// The row map a non-khata list merges into its server rows for
  /// display (v2.7.183: expenses, cash movements, vendor bills /
  /// payments, closings), or null when this pending write has no
  /// display row. Same contract as [toLedgerRow]: the row carries
  /// `'pending': true` so the list renders it distinctly and never
  /// counts it in a total, and the duplicate flag when the flush set
  /// it. The row is the stored row shape, so it shows exactly what
  /// will land.
  Map<String, dynamic>? toDisplayRow() {
    final rowRaw = payload['displayRow'];
    if (rowRaw is Map) {
      final row = Map<String, dynamic>.from(rowRaw);
      row['key'] = key;
      row['pending'] = true;
      // Grace runs from original entry, including while pending:
      // carry created_at exactly like toLedgerRow does, falling back
      // to the outbox item's creation time for legacy payloads.
      row['created_at'] ??= payload['createdAtIso'] ??
          DateTime.fromMillisecondsSinceEpoch(createdAtMs)
              .toIso8601String();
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

  /// [toDisplayRow], or a row synthesised from the payload when the
  /// stored display row is missing (v2.7.205): a pending item that
  /// counts in the totals must ALWAYS render a tappable row — the
  /// missing-displayRow skip left items counted in the banner and
  /// totals with no row to tap, so Send anyway / Discard were
  /// unreachable ("nothing works", 2026-12-17). The synthesised row
  /// carries exactly what the list rows read: id, amount, notes,
  /// timestamp, payment method, plus the pending/duplicate flags.
  Map<String, dynamic> displayRowOrFallback() {
    final row = toDisplayRow();
    if (row != null) return row;
    final id = payload['entryId'] ??
        payload['paymentId'] ??
        payload['expenseId'] ??
        payload['movementId'] ??
        payload['closingId'] ??
        key;
    return {
      'id': id,
      'key': key,
      'pending': true,
      if (duplicateSuspected) 'duplicateSuspected': true,
      if (duplicateSuspected && duplicateDetail != null)
        'duplicateDetail': duplicateDetail,
      'amount': amount,
      'notes': payload['notes']?.toString() ??
          payload['note']?.toString() ??
          payload['description']?.toString() ??
          '',
      'note': payload['note']?.toString() ?? '',
      'description': payload['description']?.toString() ?? '',
      'category': payload['category']?.toString() ?? 'Others',
      'logged_by': payload['loggedBy']?.toString() ?? '',
      if (payload['kind'] != null) 'kind': payload['kind'],
      if (payload['sourcePool'] != null)
        'source_pool': payload['sourcePool'],
      if (payload['cashSource'] != null)
        'cash_source': payload['cashSource'],
      if (payload['dateKey'] != null) 'date': payload['dateKey'],
      if (kind == PendingWriteKind.dailyClosing) 'total': amount,
      if (payload['cashAmount'] != null)
        'cash_amount': payload['cashAmount'],
      if (payload['onlineAmount'] != null)
        'online_amount': payload['onlineAmount'],
      'timestamp': timestampIso.isNotEmpty
          ? timestampIso
          : DateTime.fromMillisecondsSinceEpoch(createdAtMs)
              .toIso8601String(),
      'created_at': payload['createdAtIso'] ??
          DateTime.fromMillisecondsSinceEpoch(createdAtMs)
              .toIso8601String(),
      'payment_method': payload['paymentMethod']?.toString() ?? 'Cash',
      if (payload['billUrl'] != null &&
          payload['billUrl'].toString().isNotEmpty)
        'bill_url': payload['billUrl'],
      if (payload['receiptUrl'] != null &&
          payload['receiptUrl'].toString().isNotEmpty)
        'receipt_url': payload['receiptUrl'],
    };
  }
}

/// Merge [pending] into [existing] by key: an item already queued
/// (same key) is kept as-is — a re-enqueue after a stalled first
/// attempt must never duplicate or re-mint it. Result is FIFO
/// (oldest first).
///
/// The result MUST stay growable (v2.7.186): the service holds the
/// merged list as its in-memory outbox and mutates it in place —
/// `removeWhere` in `_removePendingByKey` and index assignment in
/// the flush — so an unmodifiable result makes every verified write
/// report "failed" after it has already landed on the server
/// (2026-12-12 Shani bill + payment). The public `pendingOutbox`
/// getter is the read-only boundary; this merge is not.
List<PendingWrite> mergePendingWrites(
  List<PendingWrite> existing,
  PendingWrite incoming,
) {
  if (existing.any((p) => p.key == incoming.key)) {
    return List<PendingWrite>.of(existing);
  }
  final merged = [...existing, incoming]
    ..sort((a, b) => a.createdAtMs.compareTo(b.createdAtMs));
  return merged;
}

/// Remove the pending write with [key] from [list], never throwing:
/// cleanup must never fail the operation it cleans up after. On
/// v2.7.185 the same `removeWhere` threw "Cannot remove from an
/// unmodifiable list" after a sale had landed, and the throw aborted
/// `processMobileSale` before step 3 — the khata leg — so khata bills
/// saved as walk-in with no ledger entry (v2.7.189 repair). Returns
/// true when an entry was removed, false when the key was absent or
/// the list could not be mutated.
bool removePendingWriteByKey(List<PendingWrite> list, String key) {
  try {
    final before = list.length;
    list.removeWhere((p) => p.key == key);
    return list.length != before;
  } catch (_) {
    return false;
  }
}

/// Merge pending rows into server ledger rows for display: server
/// rows first by their own order, pending rows interleaved by
/// timestamp (newest first, same as the ledger sort). Pending rows
/// keep their `'pending': true` flag; this merge is display-only for
/// the ROWS — the balance is confirmed + [pendingKhataDelta], never a
/// sum over the merged rows (that would double-count once an entry
/// lands). A pending row whose key the server already holds (landed
/// while its removal was in flight) shows once, as the server row.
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

/// Pending-inclusive display deltas (v2.7.183): ONE place per kind
/// that turns pending items into the signed amount they contribute
/// to the shown balance/total, so list and detail can never disagree.
/// A duplicate-flagged item still counts until the user decides —
/// Discard drops its delta with it (and the UI says so), Send anyway
/// keeps it once it lands. Non-matching kinds contribute zero, so
/// callers can pass the whole outbox or a per-customer slice.

/// Signed khata balance delta of [pending] items for one customer:
/// LOAN adds, PAYMENT (wasool) subtracts. A khata sale leg adds its
/// total; a whole sale adds its total only when its method is a khata
/// method — a cash/online sale touches no ledger. A pending item the
/// server already holds is NOT in [pending] (callers dedupe by key),
/// so landing never double-counts.
double pendingKhataDelta(Iterable<PendingWrite> pending) {
  var delta = 0.0;
  for (final p in pending) {
    switch (p.kind) {
      case PendingWriteKind.khataMoney:
        delta += p.type.toUpperCase() == 'PAYMENT' ? -p.amount : p.amount;
      case PendingWriteKind.khataSaleLeg:
        delta += p.amount;
      case PendingWriteKind.sale:
        final method = p.payload['paymentMethod']?.toString() ?? '';
        if (isKhataPaymentMethod(method)) delta += p.amount;
      default:
        break;
    }
  }
  return delta;
}

/// Displayed khata balance: the confirmed ledger balance plus the
/// pending delta. List and detail both call this one helper with
/// their own confirmed figure.
double displayedKhataBalance(
  double confirmedBalance,
  Iterable<PendingWrite> pending,
) =>
    confirmedBalance + pendingKhataDelta(pending);

/// Total of pending expenses (all of them; callers filter first when
/// the shown total is a filtered one).
double pendingExpenseDelta(Iterable<PendingWrite> pending) =>
    pending
        .where((p) => p.kind == PendingWriteKind.expense)
        .fold<double>(0.0, (sum, p) => sum + p.amount);

/// Signed pool deltas of pending cash movements, mirroring
/// [movementCashDelta]/[movementOnlineDelta] from the payload kind +
/// source pool: a deposit moves cash -> online, a withdrawal the
/// reverse, an owner draw leaves its source pool.
({double cash, double online}) pendingCashDelta(
  Iterable<PendingWrite> pending,
) {
  var cash = 0.0;
  var online = 0.0;
  for (final p in pending) {
    if (p.kind != PendingWriteKind.cashMovement) continue;
    final kind = p.payload['kind']?.toString() ?? '';
    final pool = p.payload['sourcePool']?.toString() ?? 'cash';
    switch (kind) {
      case 'deposit':
        cash -= p.amount;
        online += p.amount;
      case 'withdrawal':
        cash += p.amount;
        online -= p.amount;
      case 'ownerDraw':
        if (pool == 'online') {
          online -= p.amount;
        } else {
          cash -= p.amount;
        }
    }
  }
  return (cash: cash, online: online);
}

/// THE one matcher for "this pending vendor item belongs to this
/// PO" (v2.7.205). The payload poId is the PO node key, falling
/// back to the numeric id, so both forms match; an empty payload
/// poId matches NOTHING (it used to match every PO whose key was
/// empty, counting in their totals with no row anywhere). The
/// totals delta, the PO sheet rows and the vendors banner all use
/// this, so they can never disagree about which PO an item is on —
/// the 2026-12-17 stuck Laal Traders bill counted in the totals
/// and the banner while no tappable row existed for it.
bool pendingVendorItemMatchesPo(
  PendingWrite item, {
  required String poKey,
  required String poId,
}) {
  if (item.kind != PendingWriteKind.vendorBill &&
      item.kind != PendingWriteKind.vendorPayment &&
      item.kind != PendingWriteKind.vendorPo) {
    return false;
  }
  final itemPoId = item.payload['poId']?.toString() ?? '';
  if (itemPoId.isEmpty) return false;
  return itemPoId == poKey || itemPoId == poId;
}

/// Pending vendor items for one PO, oldest first — the sheet's row
/// source and the delta's item source, one list for both.
List<PendingWrite> pendingVendorItemsForPo(
  Iterable<PendingWrite> pending, {
  required String poKey,
  required String poId,
}) =>
    pending
        .where((p) =>
            pendingVendorItemMatchesPo(p, poKey: poKey, poId: poId))
        .toList();

/// Pending billed/paid deltas for one purchase order: a pending bill
/// (or a pending whole-PO save) adds its total to billed; a pending
/// payment adds to paid; a pending whole-PO save also adds its paid
/// amount to paid. Only items whose payload poId matches [poId].
({double billed, double paid}) pendingVendorDelta(
  Iterable<PendingWrite> pending,
  String poId,
) {
  var billed = 0.0;
  var paid = 0.0;
  for (final p in pending) {
    if (poId.isEmpty || p.payload['poId']?.toString() != poId) continue;
    switch (p.kind) {
      case PendingWriteKind.vendorBill:
        billed += p.amount;
      case PendingWriteKind.vendorPayment:
        paid += p.amount;
      case PendingWriteKind.vendorPo:
        billed +=
            (p.payload['totalAmount'] as num?)?.toDouble() ?? p.amount;
        paid += (p.payload['paidAmount'] as num?)?.toDouble() ?? 0.0;
      default:
        break;
    }
  }
  return (billed: billed, paid: paid);
}

/// [pendingVendorDelta] over both PO key forms via the shared
/// matcher, counted once per item even when both forms are the
/// same string (v2.7.205). Callers use this instead of summing the
/// single-form delta twice.
({double billed, double paid}) pendingVendorDeltaForPo(
  Iterable<PendingWrite> pending, {
  required String poKey,
  required String poId,
}) {
  var billed = 0.0;
  var paid = 0.0;
  for (final p in pendingVendorItemsForPo(pending, poKey: poKey, poId: poId)) {
    switch (p.kind) {
      case PendingWriteKind.vendorBill:
        billed += p.amount;
      case PendingWriteKind.vendorPayment:
        paid += p.amount;
      case PendingWriteKind.vendorPo:
        billed +=
            (p.payload['totalAmount'] as num?)?.toDouble() ?? p.amount;
        paid += (p.payload['paidAmount'] as num?)?.toDouble() ?? 0.0;
      default:
        break;
    }
  }
  return (billed: billed, paid: paid);
}

/// True when the server node already holds THIS item's own record —
/// same id, same amount — so the write landed and only its outbox
/// removal was lost (v2.7.205). The flush clears such an item as
/// confirmed instead of duplicate-flagging it forever: the duplicate
/// check excludes the item's own id, but a second same-day
/// same-amount record still hits, and the item could then never
/// send, never clear, and (before the banner fix) never be decided.
/// Amount must match too — an id collision with a different amount
/// is the user's call, not a silent clear. Khata/sale kinds return
/// false (their re-issue is keyed and idempotent); a counted pile
/// likewise.
bool pendingItemAlreadyOnServer(PendingWrite item, dynamic serverValue) {
  if (serverValue == null) return false;
  final p = item.payload;
  bool sameAmount(dynamic raw) {
    final v = raw is num ? raw.toDouble() : double.tryParse('$raw');
    return v != null && (v - item.amount).abs() < 0.005;
  }

  switch (item.kind) {
    case PendingWriteKind.vendorBill:
    case PendingWriteKind.vendorPo:
      if (serverValue is! Map) return false;
      final entryId = p['entryId']?.toString() ?? '';
      if (entryId.isEmpty) return false;
      return _poListRows(serverValue['order_entries']).any(
        (r) => r['id']?.toString() == entryId && sameAmount(r['amount']),
      );
    case PendingWriteKind.vendorPayment:
      if (serverValue is! Map) return false;
      final paymentId = p['paymentId']?.toString() ?? '';
      if (paymentId.isEmpty) return false;
      return _poListRows(serverValue['payments']).any(
        (r) => r['id']?.toString() == paymentId && sameAmount(r['amount']),
      );
    case PendingWriteKind.expense:
      final expenseId = p['expenseId']?.toString() ?? '';
      if (expenseId.isEmpty) return false;
      return _nodeRows(serverValue).any(
        (r) =>
            (r['_nodeKey']?.toString() == expenseId ||
                r['id']?.toString() == expenseId) &&
            sameAmount(r['amount']),
      );
    case PendingWriteKind.cashMovement:
      final movementId = p['movementId']?.toString() ?? '';
      if (movementId.isEmpty) return false;
      return _nodeRows(serverValue).any(
        (r) =>
            (r['_nodeKey']?.toString() == movementId ||
                r['id']?.toString() == movementId) &&
            sameAmount(r['amount']),
      );
    case PendingWriteKind.dailyClosing:
      final closingId = p['closingId']?.toString() ?? '';
      if (closingId.isEmpty) return false;
      return _nodeRows(serverValue).any(
        (r) =>
            (r['_nodeKey']?.toString() == closingId ||
                r['id']?.toString() == closingId) &&
            (sameAmount(r['total']) || sameAmount(r['amount'])),
      );
    case PendingWriteKind.countedPile:
    case PendingWriteKind.khataMoney:
    case PendingWriteKind.khataSaleLeg:
    case PendingWriteKind.sale:
      return false;
  }
}

/// How many of [items] the flush is holding as possible duplicates.
int pendingHeldCount(Iterable<PendingWrite> items) =>
    items.where((p) => p.duplicateSuspected).length;

/// Banner wording for a pending list (v2.7.205): a duplicate-held
/// item is NEVER described as "will send when you are back online"
/// — it is online and waiting for the user's decision, and the
/// banner tap opens that decision. [singularNoun]/[pluralNoun] are
/// the screen's own words ('vendor bill/payment',
/// 'vendor bills/payments').
String pendingBannerText({
  required int count,
  required int heldCount,
  required String singularNoun,
  required String pluralNoun,
}) {
  final noun = count == 1 ? singularNoun : pluralNoun;
  if (heldCount > 0) {
    return count == 1
        ? '1 $noun pending — held as a possible duplicate. '
            'Tap to decide: send anyway or discard.'
        : '$count $noun pending — $heldCount held as possible '
            'duplicate${heldCount == 1 ? '' : 's'}. Tap to decide.';
  }
  return count == 1
      ? '1 $noun pending — will send when you are back online. '
          'Tap to retry or discard.'
      : '$count $noun pending — will send when you are back online. '
          'Tap to retry or discard.';
}

/// Snackbar wording after a flush attempt (v2.7.205): what remains
/// because it is duplicate-held is said plainly, never blamed on
/// the connection.
String pendingFlushSnackText({
  required int sent,
  required int stillPending,
  required int heldCount,
}) {
  if (stillPending == 0) {
    return sent == 1
        ? 'Pending entry sent and confirmed on the server.'
        : '$sent pending entries sent and confirmed on the server.';
  }
  if (heldCount > 0) {
    final held = heldCount == 1
        ? '1 held as a possible duplicate — tap the pending banner '
            'to decide: send anyway or discard.'
        : '$heldCount held as possible duplicates — tap the pending '
            'banner to decide.';
    return sent == 0 ? held : '$sent sent. $held';
  }
  return '$sent sent, $stillPending still pending — '
      'will retry when back online.';
}

/// Pending total of daily closings booked onto [dateKey]
/// ('yyyy-MM-dd'): a pending closing counts in that day's shown
/// total, marked Pending, until it lands. A counted pile is not a
/// total — it carries no amount into the day's figures.
double pendingClosingDelta(
  Iterable<PendingWrite> pending,
  String dateKey,
) {
  var delta = 0.0;
  for (final p in pending) {
    if (p.kind != PendingWriteKind.dailyClosing) continue;
    if (p.payload['dateKey']?.toString() != dateKey) continue;
    delta += p.amount;
  }
  return delta;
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
    // Batch-sale repair (v2.7.208): the bill belongs to an
    // already-standing ledger entry — that entry is the bill's
    // own debt record, never a duplicate of it, so it is excluded
    // from the match. A fresh batch bill (leg not yet written)
    // keeps the normal multi-device duplicate check.
    excludeKey = item.payload['createLedgerEntry'] == false
        ? item.payload['batchEntryKey']?.toString()
        : null;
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

/// Rows of one server node as plain maps (v2.7.183): a keyed map
/// yields one row per child with `'_nodeKey'` set to the child key;
/// a list yields one row per index. Non-map children are dropped.
/// The `'_nodeKey'` is how the flush excludes the item's own row
/// (cash movements and closings carry no id field of their own).
List<Map<String, dynamic>> _nodeRows(dynamic value) {
  final rows = <Map<String, dynamic>>[];
  if (value is Map) {
    for (final entry in value.entries) {
      if (entry.value is Map) {
        rows.add({
          ...Map<String, dynamic>.from(entry.value as Map),
          '_nodeKey': entry.key.toString(),
        });
      }
    }
  } else if (value is List) {
    for (var i = 0; i < value.length; i++) {
      if (value[i] is Map) {
        rows.add({
          ...Map<String, dynamic>.from(value[i] as Map),
          '_nodeKey': i.toString(),
        });
      }
    }
  }
  return rows;
}

/// Rows of one PO list field ('order_entries' or 'payments') as plain
/// maps. The field may be a list or a keyed map; non-map rows drop.
List<Map<String, dynamic>> _poListRows(dynamic value) {
  final rows = <Map<String, dynamic>>[];
  if (value is List) {
    for (final raw in value) {
      if (raw is Map) rows.add(Map<String, dynamic>.from(raw));
    }
  } else if (value is Map) {
    for (final raw in value.values) {
      if (raw is Map) rows.add(Map<String, dynamic>.from(raw));
    }
  }
  return rows;
}

/// Flush-time duplicate decision for the v2.7.183 kinds (expense,
/// cash movement, vendor bill / payment / PO, daily closing):
/// given a pending item and the SERVER node value the flush read
/// (REST, never the SDK cache), return the duplicate hit when the
/// server already holds the same record — or null when the item may
/// send. Same rule as [findPendingFlushDuplicate]: check, flag, NEVER
/// just skip — the caller flags the item pending and asks the user.
/// Khata kinds and sales are not handled here (they use
/// [findPendingFlushDuplicate] with the customer ledger rows), and a
/// counted pile needs no check (same closing id + same value is
/// idempotent by nature). An undatable entry or an unreadable node
/// returns null (fail-open).
DuplicateHit? findPendingFlushDuplicateForNode(
  PendingWrite item,
  dynamic serverValue,
) {
  if (item.duplicateAllowed) return null;
  if (serverValue == null) return null;
  final when = DateTime.tryParse(item.timestampIso);
  if (when == null) return null;
  final date = DateTime(when.year, when.month, when.day);
  final p = item.payload;
  switch (item.kind) {
    case PendingWriteKind.expense:
      final expenseId = p['expenseId']?.toString() ?? '';
      final rows = _nodeRows(serverValue).where((r) {
        if (expenseId.isEmpty) return true;
        return r['_nodeKey']?.toString() != expenseId &&
            r['id']?.toString() != expenseId;
      }).toList();
      return findExpenseDuplicate(
        expenses: rows,
        amount: item.amount,
        date: date,
        label: p['description']?.toString() ?? '',
      );
    case PendingWriteKind.cashMovement:
      final movementId = p['movementId']?.toString() ?? '';
      final rows = _nodeRows(serverValue).where((r) {
        if (movementId.isEmpty) return true;
        return r['_nodeKey']?.toString() != movementId &&
            r['id']?.toString() != movementId;
      }).toList();
      return findCashMovementDuplicate(
        movements: rows,
        amount: item.amount,
        date: date,
        kind: p['kind']?.toString() ?? '',
        sourcePool: p['sourcePool']?.toString() ?? 'cash',
      );
    case PendingWriteKind.vendorBill:
    case PendingWriteKind.vendorPo:
      if (serverValue is! Map) return null;
      final entryId = p['entryId']?.toString();
      final entries = _poListRows(serverValue['order_entries']).where((r) {
        if (entryId == null || entryId.isEmpty) return true;
        return r['id']?.toString() != entryId;
      }).toList();
      return findVendorBillDuplicate(
        entries: entries,
        amount: item.amount,
        date: date,
        poLabel: p['poLabel']?.toString(),
      );
    case PendingWriteKind.vendorPayment:
      if (serverValue is! Map) return null;
      final paymentId = p['paymentId']?.toString();
      final payments = _poListRows(serverValue['payments']).where((r) {
        if (paymentId == null || paymentId.isEmpty) return true;
        return r['id']?.toString() != paymentId;
      }).toList();
      return findVendorPaymentDuplicate(
        payments: payments,
        amount: item.amount,
        date: date,
        method: p['paymentMethod']?.toString() ?? 'Cash',
        poLabel: p['poLabel']?.toString(),
      );
    case PendingWriteKind.dailyClosing:
      final rows = _nodeRows(serverValue);
      return findClosingDuplicate(
        closings: rows,
        dateKey: p['dateKey']?.toString() ?? '',
        excludeKey: p['closingId']?.toString(),
      );
    case PendingWriteKind.countedPile:
    case PendingWriteKind.khataMoney:
    case PendingWriteKind.khataSaleLeg:
    case PendingWriteKind.sale:
      return null;
  }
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

/// What every pending exception carries: the queued write (its key
/// is the idempotency key for retries) and the plain-words message
/// for snackbars — pending, never saved. [runSaveWithFeedback] checks
/// this interface, so a new pending kind only needs a class below;
/// no call-site change.
abstract interface class PendingWriteException implements Exception {
  PendingWrite get item;
  String get message;
}

/// Thrown when a khata entry could not be server-verified because
/// there was no usable connection — but it is now durably queued in
/// the outbox instead of lost. NOT a failure: the entry will send
/// itself when the connection is back, with the same key. Callers
/// show this as "Pending", never as a red failure.
class KhataWritePendingException implements PendingWriteException {
  KhataWritePendingException(this.item, {this.note});

  /// The queued write (its key is the idempotency key for retries).
  @override
  final PendingWrite item;

  /// Optional caller message (e.g. the photo sheet's "N of M
  /// pending"); defaults to the single-entry wording below.
  final String? note;

  /// Plain-words message for snackbars: pending, never saved.
  @override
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
class SaleWritePendingException implements PendingWriteException {
  SaleWritePendingException(this.item, {this.note});

  @override
  final PendingWrite item;
  final String? note;

  /// Plain-words message for snackbars: pending, never saved.
  @override
  String get message => toString();

  @override
  String toString() =>
      note ??
      'Sale pending — it will send when you\u2019re back online. '
          'It is NOT on the server yet.';
}

/// Thrown when an expense could not be server-verified because there
/// was no usable connection — but it is now durably queued in the
/// outbox instead of lost (v2.7.183). Same contract as
/// [KhataWritePendingException].
class ExpenseWritePendingException implements PendingWriteException {
  ExpenseWritePendingException(this.item, {this.note});

  @override
  final PendingWrite item;
  final String? note;

  @override
  String get message => toString();

  @override
  String toString() =>
      note ??
      'Expense pending — it will send when you\u2019re back online. '
          'It is NOT on the server yet.';
}

/// Thrown when a cash movement could not be server-verified because
/// there was no usable connection — but it is now durably queued in
/// the outbox instead of lost (v2.7.183). Same contract as
/// [KhataWritePendingException].
class CashMovementWritePendingException implements PendingWriteException {
  CashMovementWritePendingException(this.item, {this.note});

  @override
  final PendingWrite item;
  final String? note;

  @override
  String get message => toString();

  @override
  String toString() =>
      note ??
      'Cash movement pending — it will send when you\u2019re back online. '
          'It is NOT on the server yet.';
}

/// Thrown when a vendor bill or payment could not be server-verified
/// because there was no usable connection — but it is now durably
/// queued in the outbox instead of lost (v2.7.183). Same contract as
/// [KhataWritePendingException].
class VendorWritePendingException implements PendingWriteException {
  VendorWritePendingException(this.item, {this.note});

  @override
  final PendingWrite item;
  final String? note;

  @override
  String get message => toString();

  @override
  String toString() =>
      note ??
      'Vendor bill/payment pending — it will send when you\u2019re back '
          'online. It is NOT on the server yet.';
}

/// Thrown when a daily closing (or its counted pile) could not be
/// server-verified because there was no usable connection — but it is
/// now durably queued in the outbox instead of lost (v2.7.183). Same
/// contract as [KhataWritePendingException].
class ClosingWritePendingException implements PendingWriteException {
  ClosingWritePendingException(this.item, {this.note});

  @override
  final PendingWrite item;
  final String? note;

  @override
  String get message => toString();

  @override
  String toString() =>
      note ??
      'Daily closing pending — it will send when you\u2019re back online. '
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
      // Growable (v2.7.186): the service holds the loaded list as its
      // in-memory outbox and mutates it in place (removeWhere /
      // index assignment), so a const empty list here made every
      // verified write fail after landing on a fresh install.
      if (!await file.exists()) return <PendingWrite>[];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return <PendingWrite>[];
      return decoded
          .map(PendingWrite.fromJson)
          .whereType<PendingWrite>()
          .toList();
    } catch (_) {
      return <PendingWrite>[];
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
