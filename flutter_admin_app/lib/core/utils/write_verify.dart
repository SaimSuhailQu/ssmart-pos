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

/// Does the `products/<id>` row hold the product just written?
/// Compares every field the write sets (the name already formatted
/// by the service — the caller passes the formatted name here).
/// Numbers compare as doubles so an int-stored price matches a
/// double-written one.
bool productRowMatches(
  dynamic value, {
  required String name,
  required String barcode,
  required double price,
  required double costPrice,
  required int stock,
  required String category,
}) {
  if (value is! Map) return false;
  if (value['name'] != name) return false;
  if (value['barcode'] != barcode) return false;
  final storedPrice = value['price'];
  if (storedPrice is! num || storedPrice.toDouble() != price) return false;
  final storedCost = value['cost_price'];
  if (storedCost is! num || storedCost.toDouble() != costPrice) {
    return false;
  }
  final storedStock = value['stock'];
  if (storedStock is! num || storedStock.toInt() != stock) return false;
  if (value['category'] != category) return false;
  return true;
}

/// Does the `customers/<key>` row hold the customer just written?
/// `updated_at` is a server timestamp and is never compared — its
/// resolved value cannot be predicted, and it proves nothing about
/// the write.
bool customerRowMatches(
  dynamic value, {
  required String name,
  required String phone,
  required String email,
  required double balance,
  required int points,
}) {
  if (value is! Map) return false;
  if (value['name'] != name) return false;
  if (value['phone'] != phone) return false;
  if (value['email'] != email) return false;
  final storedBalance = value['balance'];
  if (storedBalance is! num || storedBalance.toDouble() != balance) {
    return false;
  }
  final storedPoints = value['points'];
  if (storedPoints is! num || storedPoints.toInt() != points) return false;
  return true;
}

/// Does the `vendors/<key>` row hold the vendor just written?
bool vendorRowMatches(
  dynamic value, {
  required String name,
  required String contact,
  required String category,
}) {
  if (value is! Map) return false;
  if (value['name'] != name) return false;
  if (value['contact'] != contact) return false;
  if (value['category'] != category) return false;
  return true;
}

/// Does the `customer_khata/<customer>/<entry>` row hold the edit
/// just written? [notes] and [paymentMethod] are only checked when
/// passed — an edit that did not touch them must not fail its verify
/// on a row that never had them.
bool khataEntryRowMatches(
  dynamic value, {
  required double amount,
  String? notes,
  String? paymentMethod,
}) {
  if (value is! Map) return false;
  final storedAmount = value['amount'];
  if (storedAmount is! num || storedAmount.toDouble() != amount) {
    return false;
  }
  if (notes != null && value['notes'] != notes) return false;
  if (paymentMethod != null &&
      value['payment_method'] != paymentMethod) {
    return false;
  }
  return true;
}

/// Does the `purchase_orders/<id>` row hold the PO just written?
/// The totals and the vendor name are the figures that matter — a
/// retry writes the same values, so a row from an earlier attempt
/// with the same id matches too, which is exactly the idempotent case.
bool poRowMatches(
  dynamic value, {
  required double totalCost,
  required double paidAmount,
  required String vendorName,
}) {
  if (value is! Map) return false;
  final storedTotal = value['total_cost'] ?? value['total_amount'];
  if (storedTotal is! num || storedTotal.toDouble() != totalCost) {
    return false;
  }
  final storedPaid = value['paid_amount'];
  if (storedPaid is! num || storedPaid.toDouble() != paidAmount) {
    return false;
  }
  if (value['vendor_name'] != vendorName) return false;
  return true;
}
