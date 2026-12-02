/// Pure purchase-order helpers, shared by the vendor flows. Moved verbatim
/// out of FirebaseService so they are unit-testable without Firebase.

/// Parse a Firebase numeric-ish value to double (num or numeric String).
double poNum(dynamic v) {
  if (v is num) return v.toDouble();
  if (v != null) return double.tryParse(v.toString()) ?? 0.0;
  return 0.0;
}

/// Normalize a Firebase list-or-map node into a growable List.
List<dynamic> poList(dynamic v) {
  final out = <dynamic>[];
  if (v is List) {
    out.addAll(v);
  } else if (v is Map) {
    v.forEach((_, item) {
      if (item != null) out.add(item);
    });
  }
  return out;
}

/// Resolve a record identifier passed by the UI into an index into a
/// [poList]-normalized payments/entries list, or -1 when the record is
/// not there. The sheet identifies a row as `row['id'] ?? idx`, so old
/// records stored without an `id` field arrive here as their list
/// index — and an id-only lookup could never find them, failing every
/// edit/delete with "record not found" even though the row is on
/// screen.
///
/// 1. Exact id match first: a row whose `id?.toString()` equals
///    `target.toString()`. An id always wins over a position.
/// 2. Positional fallback ONLY when [target] parses as a non-negative
///    integer index in bounds AND the row at that index has NO `id`
///    field (null or missing) — exactly the UI's `?? idx` case. When
///    the row at that index HAS an id, [target] is a stale or wrong id
///    and the answer stays -1, the previous behavior.
///
/// Never matches a row by amount or any other field. Non-map rows
/// never match either: they carry no `id` to compare, and the service
/// cannot edit them meaningfully.
int resolveVendorRecordIndex(List<dynamic> rows, dynamic target) {
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    if (row is Map && row['id']?.toString() == target.toString()) {
      return i;
    }
  }
  final index = _recordIndexTarget(target);
  if (index == null || index < 0 || index >= rows.length) return -1;
  final row = rows[index];
  if (row is Map && row['id'] == null) return index;
  return -1;
}

/// Parse an index target: ints as-is, integral doubles, and numeric
/// strings (trimmed). Anything else — including decimals and text —
/// is not an index.
int? _recordIndexTarget(dynamic target) {
  if (target is int) return target;
  if (target is double) {
    final truncated = target.truncate();
    return target == truncated.toDouble() ? truncated : null;
  }
  return int.tryParse(target.toString().trim());
}

/// Standard vendor payment status from billed vs paid totals.
String poPaymentStatus(double totalCost, double paidAmount) {
  if (totalCost > 0 && paidAmount >= totalCost) return 'Paid';
  if (paidAmount > 0) return 'Partially Paid';
  return 'Unpaid';
}

/// Balance due after correcting one payment's amount, clamped exactly
/// like [PurchaseOrderModel.balanceDue]: never below zero. Used for the
/// preview shown before a password-gated correction is confirmed.
double dueAfterPaymentCorrection(
  double totalCost,
  double paidAmount,
  double oldAmount,
  double newAmount,
) {
  final correctedPaid = paidAmount - oldAmount + newAmount;
  return (totalCost - correctedPaid).clamp(0.0, double.infinity);
}

/// Balance due after correcting one bill/order-entry amount, clamped
/// exactly like [PurchaseOrderModel.balanceDue].
double dueAfterEntryCorrection(
  double totalCost,
  double paidAmount,
  double oldAmount,
  double newAmount,
) {
  final correctedTotal = totalCost - oldAmount + newAmount;
  return (correctedTotal - paidAmount).clamp(0.0, double.infinity);
}
