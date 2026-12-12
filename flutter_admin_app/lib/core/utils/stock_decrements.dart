import 'package:ssmart_pos_admin/models/sale.dart';

/// Group a sale's line items into one stock decrement per product
/// (v2.7.199, whole-app perf sweep).
///
/// Why: the checkout stock loop used to run one RTDB transaction per
/// LINE item, sequentially — a 20-line cart meant 20 serial round
/// trips before the sale finished. Grouping sums the quantities per
/// product: the result is identical (sequential decrements of q1 then
/// q2 leave stock − (q1 + q2), exactly what one decrement of q1 + q2
/// does), and it removes the only same-product concurrency the
/// parallel loop would otherwise have.
///
/// Safety of running the per-product transactions concurrently: an
/// RTDB transaction is atomic per location and auto-retries on
/// conflict, so concurrent transactions on DIFFERENT product nodes
/// cannot interfere with each other, and same-node concurrency is
/// gone by construction (one transaction per product). The handler is
/// a pure function of the current stock (current − qty, clamped at
/// 0), so a retry re-reads the latest value and still applies
/// exactly once. Custom / daily-closing items (productId <= 0) carry
/// no stock and are skipped, as before.
Map<int, int> groupStockDecrements(List<SaleItem> items) {
  final out = <int, int>{};
  for (final item in items) {
    if (item.productId <= 0) continue;
    out[item.productId] = (out[item.productId] ?? 0) + item.quantity;
  }
  return out;
}
