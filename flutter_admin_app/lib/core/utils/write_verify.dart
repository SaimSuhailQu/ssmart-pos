/// Pure row-match checks for the server-verified writes (v2.7.154,
/// production-readiness batch 2): after a bounded write, the verify
/// re-reads the node from the server and these decide whether the read
/// holds what was written. Existence alone proves an add landed, but an
/// edit can only be proven by its fields — the old row would satisfy an
/// existence check too.
///
/// All three take the raw `DataSnapshot.value` (a Map, or the bare field
/// value for [countedPileMatches]) and return false for anything
/// malformed, so a bad read is notLanded, never a crash.

/// Does the `expenses/<id>` row hold the update just written?
/// [paymentMethod] is only checked when passed — older callers leave
/// legacy rows method-less, and an edit that did not touch the method
/// must not fail its verify on a row that never had one.
bool expenseRowMatches(
  dynamic value, {
  required double amount,
  required String description,
  required String category,
  String? paymentMethod,
}) {
  if (value is! Map) return false;
  final storedAmount = value['amount'];
  if (storedAmount is! num || storedAmount.toDouble() != amount) {
    return false;
  }
  if (value['description'] != description) return false;
  if (value['category'] != category) return false;
  if (paymentMethod != null && value['payment_method'] != paymentMethod) {
    return false;
  }
  return true;
}

/// Does the `daily_closings/<id>` row hold the closing just written?
/// The total is the figure that matters — a retry writes the same
/// values, so a row from an earlier attempt with the same id matches
/// too, which is exactly the idempotent case.
bool closingRowMatches(
  dynamic value, {
  required double total,
}) {
  if (value is! Map) return false;
  final storedTotal = value['total'];
  if (storedTotal is! num || storedTotal.toDouble() != total) return false;
  return true;
}

/// Does the `daily_closings/<id>/counted_pile` field hold the count
/// just written? The field value is read bare (a number, not a row).
bool countedPileMatches(dynamic value, double amount) {
  if (value is! num) return false;
  return value.toDouble() == amount;
}
