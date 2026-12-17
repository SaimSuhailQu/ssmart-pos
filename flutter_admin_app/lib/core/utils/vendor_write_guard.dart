import 'dart:async';

import 'package:ssmart_pos_admin/core/utils/vendor_utils.dart' as vendor_utils;

/// Guarded vendor writes: bounded attempts, verify-against-the-server,
/// reconcile-to-server-truth (2026-12-10, v2.7.147).
///
/// The incident: on 2026-12-10 at 21:15-21:20 PKT the user added a bill
/// to Shani Wholesale, recorded a payment to Coca Cola Falak Naz, and
/// added a bill to Laal Traders. All three writes LANDED in live data
/// (Shani bill Rs. 4,980 at 21:13:40 + payment Rs. 4,980 at 21:14:06;
/// Falak payment Rs. 3,000 at 21:19:55; Laal bill Rs. 500 at 21:20:26)
/// — but the app showed "Adding bill failed: TimeoutException after
/// 0:00:25" for Shani and stuck "Recording payment…" / "Adding bill…"
/// spinners for the other two. The write itself was fast; only the
/// confirmation never came back inside the 25s UI bound, because the
/// path had unbounded steps: `_resolvePoRef` did an unbounded
/// direct `.get()` and, on a key miss, an unbounded FULL-COLLECTION
/// `.get()` on all of `purchase_orders` (33 POs with full history — a
/// big payload on a slow connection, on EVERY vendor write for a PO
/// whose key misses), then an unbounded `runTransaction`.
///
/// Worse, after a stall the app and the server disagreed and the user
/// could not tell what saved: screenshot 3 showed paid Rs. 746,939
/// while the server had Rs. 746,439 (a Rs. 500 Laal payment the app
/// counts but the server lacks), and screenshot 1 showed Shani billed
/// Rs. 11,940 vs Rs. 11,640 on the server. The card/header showed
/// locally-applied (pending) writes as if landed.
///
/// The discipline from here on:
///   1. Every step of the vendor write path is bounded and the whole
///      call settles inside the 25s UI bound (16s write + 4s verify).
///   2. A failed/stalled write is NEVER reported as failure before a
///      fresh server read says whether it landed: landed means the
///      user sees success, not a false failure.
///   3. After any stall the displayed PO is reconciled to the server
///      read, so the card and the header totals show server truth.
///   4. The PO-key fallback is a targeted server-side `id` query, never
///      a full-collection download.
///
/// This file holds the pure pieces (the PO mutations, the landed check,
/// the query helpers) and the attempt/verify/reconcile orchestration
/// with injectable seams, so all of it is unit-testable without
/// Firebase. `FirebaseService` wires the real database calls in.

/// Thrown when a vendor write failed AND a fresh server read could not
/// establish whether it landed. The outcome is genuinely unknown —
/// the write may already be on the server — so the message says so
/// plainly instead of claiming failure, and points at the safe retry:
/// the caller's idempotency id means a retry can never double-add the
/// bill or double-record the payment.
class VendorWriteUnconfirmedException implements Exception {
  VendorWriteUnconfirmedException(this.cause);

  final Object cause;

  @override
  String toString() =>
      'The write may already have landed but the connection stalled '
      'before it could be confirmed (cause: $cause). Check the vendor '
      'card — it now shows the server totals — and use Retry if the '
      'bill/payment is missing; a retry cannot add it twice.';
}

/// Apply a new bill/delivery entry to a PO map, returning the updated
/// map (the input is never mutated). Moved verbatim out of
/// `FirebaseService.addVendorOrderEntry`'s transaction closure so the
/// mutation is unit-testable.
///
/// Idempotent on [entryId]: when an entry with that id is already
/// recorded, neither the entry nor its amount is added twice — a first
/// attempt that landed but never confirmed cannot double-add the bill
/// when the user retries.
Map<String, dynamic> applyVendorBillToPo(
  Map<String, dynamic> poData, {
  required String poId,
  required int entryId,
  required double amount,
  String? notes,
  String? billUrl,
  required String stampIso,
  String? createdAtIso,
}) {
  final double totalCost =
      vendor_utils.poNum(poData['total_cost'] ?? poData['total_amount']);
  final double currentPaid = vendor_utils.poNum(poData['paid_amount']);

  final List<dynamic> currentEntries =
      vendor_utils.poList(poData['order_entries']);
  // Retry guard: an entry with this id is already recorded, so
  // neither the entry nor its amount is added twice.
  final alreadyRecorded = currentEntries.any(
      (e) => e is Map && (e['id']?.toString() == entryId.toString()));
  final double newTotalCost =
      alreadyRecorded ? totalCost : totalCost + amount;
  final String noteText =
      notes?.isNotEmpty == true ? notes! : 'Purchase order delivery / bill';
  if (!alreadyRecorded) {
    currentEntries.add({
      'id': entryId,
      'po_id': int.tryParse(poId) ?? poId,
      'vendor_id': poData['vendor_id'] ?? (int.tryParse(poId) ?? 0),
      'amount': amount,
      'notes': noteText,
      if (billUrl != null && billUrl.isNotEmpty) 'bill_url': billUrl,
      'timestamp': stampIso,
      // Entry moment for the edit/delete grace window. `timestamp`
      // remains the (possibly backdated) book date.
      'created_at': createdAtIso ?? stampIso,
    });
  }

  final String prevNotes = poData['notes']?.toString() ?? '';
  final updated = Map<String, dynamic>.from(poData);
  updated['total_cost'] = newTotalCost;
  updated['total_amount'] = newTotalCost;
  updated['payment_status'] =
      vendor_utils.poPaymentStatus(newTotalCost, currentPaid);
  updated['order_entries'] = currentEntries;
  updated['notes'] = !alreadyRecorded && notes?.isNotEmpty == true
      ? (prevNotes.isNotEmpty ? '$prevNotes | $noteText' : noteText)
      : prevNotes;
  return updated;
}

/// Apply a payment to a PO map, returning the updated map (the input is
/// never mutated). Moved verbatim out of
/// `FirebaseService.recordVendorPayment`'s transaction closure so the
/// mutation is unit-testable.
///
/// Idempotent on [paymentId]: when a payment with that id is already
/// recorded, it is not appended again — a first attempt that landed but
/// never confirmed cannot double-record the payment when the user
/// retries. (The `verifiedPaid <= 0` fallback is preserved verbatim:
/// when the payments sum to nothing, paid is recomputed from the
/// stored paid amount plus this payment.)
Map<String, dynamic> applyVendorPaymentToPo(
  Map<String, dynamic> poData, {
  required int paymentId,
  required double amount,
  required String paymentMethod,
  String? notes,
  String? receiptUrl,
  required String stampIso,
  String? createdAtIso,
}) {
  final double totalCost =
      vendor_utils.poNum(poData['total_cost'] ?? poData['total_amount']);

  final List<dynamic> currentPayments =
      vendor_utils.poList(poData['payments']);
  // Retry guard: a payment with this id is already recorded.
  final alreadyRecorded = currentPayments.any(
      (p) => p is Map && (p['id']?.toString() == paymentId.toString()));
  final String noteText = notes ?? 'Payment recorded from mobile app';
  if (!alreadyRecorded) {
    currentPayments.add({
      'id': paymentId,
      'amount': amount,
      'payment_method': paymentMethod,
      'notes': noteText,
      if (receiptUrl != null && receiptUrl.isNotEmpty)
        'receipt_url': receiptUrl,
      'timestamp': stampIso,
      // Entry moment for the edit/delete grace window. `timestamp`
      // remains the (possibly backdated) book date.
      'created_at': createdAtIso ?? stampIso,
    });
  }

  // Re-sum total paid from all payments to ensure consistency.
  double verifiedPaid = 0.0;
  for (final p in currentPayments) {
    if (p is Map) {
      verifiedPaid += vendor_utils.poNum(p['amount']);
    }
  }
  if (verifiedPaid <= 0) {
    verifiedPaid = vendor_utils.poNum(poData['paid_amount']) + amount;
  }

  final updated = Map<String, dynamic>.from(poData);
  updated['paid_amount'] = verifiedPaid;
  updated['payment_status'] =
      vendor_utils.poPaymentStatus(totalCost, verifiedPaid);
  updated['payments'] = currentPayments;
  return updated;
}

/// Does the PO map hold a row with id [recordId] in [listField]
/// ('order_entries' or 'payments')? The landed check after a stalled
/// write: exact id match only, same rule as the record lookup. Rows
/// stored as a keyed map carry their Firebase key as `id` (see
/// `poList`), so they are found here too.
bool poListContainsRecord(
  Map<String, dynamic> poData,
  String listField,
  int recordId,
) {
  final rows = vendor_utils.poList(poData[listField]);
  return rows.any(
      (row) => row is Map && row['id']?.toString() == recordId.toString());
}

/// Candidate `equalTo` values for the targeted PO-key lookup, in try
/// order. RTDB `equalTo` is type-sensitive and the stored `id` field is
/// an int on desktop-pushed POs and a string on some mobile-merged
/// ones, so a numeric poId is tried as an int first, then as a string;
/// a non-numeric poId has only the string form.
List<Object> poIdQueryValues(String poId) {
  final asInt = int.tryParse(poId);
  return asInt == null ? <Object>[poId] : <Object>[asInt, poId];
}

/// Extract the PO child key from a targeted `orderByChild('id')` query
/// result, or null when nothing matches. The query already filtered by
/// `id`, but the match is re-checked here (string-compared, so an int
/// `id` and a string `poId` still match) so a stray node can never be
/// returned as a guess. Map results yield their first matching entry
/// key; list results yield the first matching index.
String? poKeyFromIdQueryResult(dynamic queryValue, String poId) {
  if (queryValue is Map) {
    for (final entry in queryValue.entries) {
      final value = entry.value;
      if (value is Map && value['id']?.toString() == poId) {
        return entry.key.toString();
      }
    }
    return null;
  }
  if (queryValue is List) {
    for (var i = 0; i < queryValue.length; i++) {
      final value = queryValue[i];
      if (value is Map && value['id']?.toString() == poId) {
        return i.toString();
      }
    }
  }
  return null;
}

/// Run a vendor write with a verify-against-the-server on failure.
///
///   - [attempt] is the bounded write (resolve + transaction). When it
///     returns, the write is confirmed landed.
///   - [readPo] is a fresh server read of the PO (null when unreadable).
///   - [reconcile] pushes a server-read PO into the displayed list
///     state, so the card/header show server truth.
///   - [listField]/[recordId] identify the written row for the landed
///     check ('order_entries'/entry id, or 'payments'/payment id).
///
/// Outcomes: attempt success returns normally; a failed attempt whose
/// row IS on the server returns normally too (landed — report saved,
/// not failed); a failed attempt whose row is NOT on the server
/// rethrows the original error (genuinely failed, safe to retry); a
/// failed attempt with an unreadable server read throws
/// [VendorWriteUnconfirmedException] (outcome unknown — say so, and
/// let the caller's idempotent retry settle it). [reconcile] runs
/// whenever the server read succeeds, whether the write landed or not:
/// when it did not land, the displayed PO must stop showing a pending
/// local write the server lacks.
Future<void> runVendorWriteWithVerify({
  required Future<void> Function() attempt,
  required Future<({String key, Map<String, dynamic> data})?> Function()
      readPo,
  required void Function(String key, Map<String, dynamic> data) reconcile,
  required String listField,
  required int recordId,
}) async {
  try {
    await attempt();
    return;
  } catch (error) {
    // The attempt failed or stalled. A timed-out transaction may still
    // have landed server-side (2026-12-10: the Shani bill landed at
    // 21:13:40 while the UI reported failure at 21:15) — never report
    // failure without checking the server first.
    ({String key, Map<String, dynamic> data})? serverPo;
    try {
      serverPo = await readPo();
    } catch (_) {
      serverPo = null;
    }
    if (serverPo == null) {
      // The server could not be read at all: the outcome is genuinely
      // unknown. Say so plainly instead of claiming failure.
      throw VendorWriteUnconfirmedException(error);
    }
    try {
      reconcile(serverPo.key, serverPo.data);
    } catch (_) {
      // Best-effort only: the stream converges on the next child event
      // anyway, and a reconcile failure must never mask the outcome.
    }
    if (poListContainsRecord(serverPo.data, listField, recordId)) {
      return; // landed — report success, not failure
    }
    throw error; // confirmed not landed: the original failure stands
  }
}
