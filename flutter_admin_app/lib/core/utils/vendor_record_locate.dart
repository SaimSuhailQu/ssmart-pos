import 'package:ssmart_pos_admin/core/utils/rtdb_rest_read.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_utils.dart' as vendor_utils;

/// Server-truth locate for vendor bill/payment edit and delete
/// (v2.7.207).
///
/// Why REST, not SDK `get()`: the locate used to pre-read through the
/// RTDB SDK, whose latency-compensated cache can return an empty or
/// stale copy of a purchase order. On 2026-12-17 the owner tapped
/// Undo on a Laal Traders payment the server provably held, and the
/// app answered "that entry is no longer on this purchase order" —
/// the SDK read had not seen the row. The same untrusted-read class
/// was already removed from verified writes (v2.7.165), the khata
/// link repair (v2.7.196) and already-linked checks (v2.7.198);
/// vendor edit/delete locate was the leftover.
///
/// Contract: a record is declared absent only when a REST read of
/// the server proves it. An unreadable server is unknown, never
/// absent. A record the server holds but the write transaction then
/// refuses is reported as exactly that, with the diagnostic counts,
/// never as absence.
typedef RestJsonReader = Future<({bool ok, dynamic value})> Function(
  String path, {
  Duration timeout,
});

/// Diagnostic counts for a locate failure: what was looked for, how
/// many rows the server node holds, how many carry an id. Counts
/// only — no amounts, no record dumps — so a screenshot of the
/// dialog identifies the mechanism.
String vendorRecordNotFoundDetail(List<dynamic> rows, dynamic target) {
  var withId = 0;
  for (final row in rows) {
    if (row is Map && row['id'] != null) withId++;
  }
  return '(looked for $target among ${rows.length} records, '
      '$withId with IDs)';
}

/// The server was read successfully and does not hold the record.
/// This is the ONLY absence verdict the edit/delete paths may show.
class VendorRecordNotFoundException implements Exception {
  VendorRecordNotFoundException({
    required this.kind,
    required this.poId,
    required this.detail,
  });

  final String kind;
  final String poId;
  final String detail;

  @override
  String toString() =>
      'server-confirmed absent: $kind not found on PO #$poId $detail';
}

/// The server could not be read, so presence is unknown. Never
/// report this as absence and never write on top of it.
class VendorRecordLocateUnreadableException implements Exception {
  VendorRecordLocateUnreadableException({required this.poId});

  final String poId;

  @override
  String toString() =>
      "couldn't reach server truth for PO #$poId — presence unknown";
}

/// REST proved the server holds the record, but the atomic write
/// transaction aborted/refused anyway (the row vanished inside the
/// transaction's view, or the node shape was rejected). Honest
/// wording: the entry is there; the change was refused.
class VendorRecordTransactionRefusedException implements Exception {
  VendorRecordTransactionRefusedException({
    required this.kind,
    required this.poId,
    required this.detail,
  });

  final String kind;
  final String poId;
  final String detail;

  @override
  String toString() =>
      'server held the entry but the write was refused: '
      '$kind on PO #$poId $detail';
}

class LocatedVendorRecord {
  const LocatedVendorRecord({
    required this.poKey,
    required this.poData,
    required this.rows,
    required this.index,
  });

  /// The actual child key of the node holding the record — the
  /// transaction must address this key exactly, never re-resolve.
  final String poKey;
  final Map<String, dynamic> poData;
  final List<dynamic> rows;
  final int index;

  Map<String, dynamic> get record =>
      rows[index] is Map
          ? Map<String, dynamic>.from(rows[index] as Map)
          : <String, dynamic>{};
}

Map<String, dynamic>? _poMap(dynamic value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return null;
}

/// Locate [recordId] in [listField] ('payments' or 'order_entries')
/// of the PO addressed by [poId] (child key or `id` field), reading
/// only server truth via REST: the direct node first, then a
/// whole-collection REST scan for the node that actually holds the
/// record (duplicate PO copies exist in this data; the directly
/// addressed copy can be an empty shell). A scan hit is re-read
/// directly before it is trusted for the write.
Future<LocatedVendorRecord> locateVendorRecordOnServer({
  required RestJsonReader readJson,
  required String purchaseOrdersPath,
  required String poId,
  required String listField,
  required dynamic recordId,
  required String notFoundKind,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final direct = await readJson(
    '$purchaseOrdersPath/$poId',
    timeout: timeout,
  );
  Map<String, dynamic>? directData;
  List<dynamic> directRows = const [];
  if (direct.ok) {
    directData = _poMap(direct.value);
    if (directData != null) {
      directRows = vendor_utils.poList(directData[listField]);
      final idx = vendor_utils.resolveVendorRecordIndex(
        directRows,
        recordId,
      );
      if (idx != -1) {
        return LocatedVendorRecord(
          poKey: poId,
          poData: directData,
          rows: directRows,
          index: idx,
        );
      }
    }
  }

  // Direct node absent, empty of the record, or unreadable: scan the
  // collection on the server for the node holding the record.
  final scan = await readJson(purchaseOrdersPath, timeout: timeout);
  if (!scan.ok) {
    // Presence is unknown — an unreadable server proves nothing.
    throw VendorRecordLocateUnreadableException(poId: poId);
  }
  final collection = scan.value;
  final scannedKey = vendor_utils.findPoKeyHoldingRecord(
    collection,
    listField,
    recordId,
    poId,
    vendorId: directData?['vendor_id']?.toString(),
    vendorName: directData?['vendor_name']?.toString(),
  );
  if (scannedKey == null) {
    // Server read cleanly and no node holds the record: genuine
    // absence. Counts come from the addressed PO when it exists
    // (directly, or under its real key when poId was the id field).
    var rowsForDetail = directRows;
    if (directData == null) {
      final resolvedKey = vendor_utils.resolvePoChildKey(collection, poId);
      final node = resolvedKey == null
          ? null
          : _poMap(restBodyAsMap(collection)?[resolvedKey] ??
              (collection is List &&
                      int.tryParse(resolvedKey) != null &&
                      int.parse(resolvedKey) < collection.length
                  ? collection[int.parse(resolvedKey)]
                  : null));
      if (node != null) {
        rowsForDetail = vendor_utils.poList(node[listField]);
      }
    }
    throw VendorRecordNotFoundException(
      kind: notFoundKind,
      poId: poId,
      detail: vendorRecordNotFoundDetail(rowsForDetail, recordId),
    );
  }
  if (scannedKey == poId && direct.ok && directData != null) {
    // The scan says this node holds the record; the direct read of
    // the same node did not show it. Disagreement, not absence.
    throw VendorRecordTransactionRefusedException(
      kind: notFoundKind,
      poId: poId,
      detail: vendorRecordNotFoundDetail(directRows, recordId),
    );
  }

  // Re-read the holding node directly; never trust the scan snapshot
  // for the write.
  final reRead = await readJson(
    '$purchaseOrdersPath/$scannedKey',
    timeout: timeout,
  );
  if (!reRead.ok) {
    throw VendorRecordLocateUnreadableException(poId: poId);
  }
  final reData = _poMap(reRead.value);
  final reRows =
      reData == null ? const <dynamic>[] : vendor_utils.poList(reData[listField]);
  final reIdx = vendor_utils.resolveVendorRecordIndex(reRows, recordId);
  if (reData == null || reIdx == -1) {
    // The scan held it a moment ago; the direct re-read does not.
    // That is a server disagreement, not proven absence.
    throw VendorRecordTransactionRefusedException(
      kind: notFoundKind,
      poId: poId,
      detail: vendorRecordNotFoundDetail(reRows, recordId),
    );
  }
  return LocatedVendorRecord(
    poKey: scannedKey,
    poData: reData,
    rows: reRows,
    index: reIdx,
  );
}

enum VendorDeleteVerifyOutcome { landed, notLanded, unknown }

/// Post-delete server proof: the record must be gone from the PO on
/// a fresh REST read AND the stored totals must match the surviving
/// rows (paid_amount against payments; total_cost/total_amount
/// against order_entries), so "removed" is never reported from
/// local state or from a half-applied write. [expectedPaid] /
/// [expectedBilled] pin the exact figure the delete should have
/// produced when the caller knows it.
Future<({VendorDeleteVerifyOutcome outcome, Map<String, dynamic>? poData})>
    verifyVendorRecordDeletedOnServer({
  required RestJsonReader readJson,
  required String purchaseOrdersPath,
  required String poKey,
  required String listField,
  required dynamic recordId,
  double? expectedPaid,
  double? expectedBilled,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final read = await readJson(
    '$purchaseOrdersPath/$poKey',
    timeout: timeout,
  );
  if (!read.ok) {
    return (outcome: VendorDeleteVerifyOutcome.unknown, poData: null);
  }
  final data = _poMap(read.value);
  if (data == null) {
    // The whole PO vanished — that is not the delete we performed.
    return (outcome: VendorDeleteVerifyOutcome.notLanded, poData: null);
  }
  final rows = vendor_utils.poList(data[listField]);
  if (vendor_utils.resolveVendorRecordIndex(rows, recordId) != -1) {
    return (outcome: VendorDeleteVerifyOutcome.notLanded, poData: data);
  }
  double sumOf(String field) {
    var total = 0.0;
    for (final row in vendor_utils.poList(data[field])) {
      if (row is Map) total += vendor_utils.poNum(row['amount']);
    }
    return total;
  }

  bool close(double a, double b) => (a - b).abs() < 0.01;
  // Only the total this delete recomputes is pinned: a payment
  // delete re-sums paid_amount, a bill delete re-sums billed. The
  // other total is untouched by the write and may carry a legacy
  // mismatch that must not veto a proven removal.
  if (listField == 'payments') {
    final paid = vendor_utils.poNum(data['paid_amount']);
    if (!close(paid, sumOf('payments'))) {
      return (outcome: VendorDeleteVerifyOutcome.notLanded, poData: data);
    }
    if (expectedPaid != null && !close(paid, expectedPaid)) {
      return (outcome: VendorDeleteVerifyOutcome.notLanded, poData: data);
    }
  } else {
    final billed =
        vendor_utils.poNum(data['total_cost'] ?? data['total_amount']);
    if (!close(billed, sumOf('order_entries'))) {
      return (outcome: VendorDeleteVerifyOutcome.notLanded, poData: data);
    }
    if (expectedBilled != null && !close(billed, expectedBilled)) {
      return (outcome: VendorDeleteVerifyOutcome.notLanded, poData: data);
    }
  }
  return (outcome: VendorDeleteVerifyOutcome.landed, poData: data);
}
