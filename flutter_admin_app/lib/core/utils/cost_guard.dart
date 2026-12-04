/// PO cost-price & margin-erosion guard (Phase 5).
///
/// Pure Dart — no Flutter dependency, so it is unit-testable. When a
/// vendor PO arrives with a unit cost different from the catalog cost,
/// the UI may offer a ONE-TAP weighted-average cost update. The offer
/// is always opt-in (explicit confirm in the UI); nothing here writes
/// anything, and selling prices are never touched.
///
/// Matching: cloud PO items (written by the desktop sync) carry
/// `product_id` (the SQLite product id), `qty`, `cost_price`,
/// `product_name` and `product_barcode`. Match by id first, then
/// barcode, then normalized name — a name-only match is the fallback
/// for items that carry no id, never the first choice.
library;

import 'package:ssmart_pos_admin/models/product.dart';

/// Weighted-average cost after receiving [receivedQty] units at
/// [newUnitCost] into [oldStock] units carried at [oldCost]:
///
///   (oldStock x oldCost + receivedQty x newUnitCost) / (oldStock + receivedQty)
///
/// Edge cases (never divide by zero):
/// - No units received ([receivedQty] <= 0): the average is the old
///   cost — there is nothing new to average in.
/// - No old stock ([oldStock] <= 0): the average is the new unit cost.
/// - Negative inputs are treated as zero.
double weightedAverageCost({
  required double oldStock,
  required double oldCost,
  required double receivedQty,
  required double newUnitCost,
}) {
  final stock = oldStock < 0 ? 0.0 : oldStock;
  final qty = receivedQty < 0 ? 0.0 : receivedQty;
  if (qty <= 0) return oldCost;
  if (stock <= 0) return newUnitCost;
  return (stock * oldCost + qty * newUnitCost) / (stock + qty);
}

/// True when two costs differ by more than half a paisa. Tiny float
/// dust from a recompute must never surface as a "cost changed" offer.
bool costChanged(double oldCost, double newCost) =>
    (oldCost - newCost).abs() > 0.005;

/// Margin-erosion predicate: the shop loses money (or makes nothing)
/// selling at [sellingPrice] when the unit cost is [unitCost].
/// Equality counts: selling AT cost is eroded, not merely break-even
/// in the shop's favour — there is no margin left for overhead.
bool isMarginEroded({
  required double sellingPrice,
  required double unitCost,
}) =>
    sellingPrice <= unitCost;

/// Unit cost of a stored PO item map. Accepts every key spelling the
/// writers use (`cost_price` from the desktop sync, camelCase from
/// older rows). Missing/unparseable reads as 0.
double poItemUnitCost(Map item) =>
    _asDouble(item['cost_price'] ??
        item['costPrice'] ??
        item['unit_cost'] ??
        item['unitCost']) ??
    0.0;

/// Received quantity of a stored PO item map. Missing/unparseable
/// reads as 1 (the sheet's long-standing display default); negative
/// quantities read as 0.
double poItemQty(Map item) {
  final q = _asDouble(item['qty'] ?? item['quantity']);
  if (q == null) return 1;
  return q < 0 ? 0 : q;
}

/// Catalog product id of a stored PO item map, when it carries one
/// (`product_id` from the desktop sync). Null when absent.
int? poItemProductId(Map item) {
  final raw = item['product_id'] ?? item['productId'];
  if (raw == null) return null;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString().trim());
}

/// Raw product-id string of a PO item (for syncKey matching when
/// the id is not numeric). Only `product_id`/`productId` count: the
/// item map's own `id` is the purchase_order_items ROW id, and
/// matching on it could pick an unrelated product with the same
/// numeric id. Null when the item carries no product id at all.
String? poItemProductIdRaw(Map item) {
  final raw = item['product_id'] ?? item['productId'];
  if (raw == null) return null;
  final s = raw.toString().trim();
  return s.isEmpty ? null : s;
}

/// Display name of a stored PO item map.
String poItemName(Map item) =>
    (item['product_name'] ?? item['productName'] ?? item['name'] ?? 'Item')
        .toString();

/// Barcode of a stored PO item map, when it carries one.
String? poItemBarcode(Map item) {
  final raw = item['product_barcode'] ?? item['productBarcode'] ?? item['barcode'];
  if (raw == null) return null;
  final s = raw.toString().trim();
  return s.isEmpty ? null : s;
}

String _normName(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Find the catalog product a PO item belongs to: numeric id first,
/// then syncKey string, then barcode, then normalized-name equality.
/// Null when nothing matches — the UI then shows no offer for the SKU
/// rather than guessing a product.
Product? findCatalogProductForPoItem({
  required List<Product> products,
  required Map item,
}) {
  final numericId = poItemProductId(item);
  if (numericId != null) {
    for (final p in products) {
      if (p.id == numericId) return p;
    }
  }
  final rawId = poItemProductIdRaw(item);
  if (rawId != null) {
    for (final p in products) {
      if (p.syncKey == rawId) return p;
    }
  }
  final barcode = poItemBarcode(item);
  if (barcode != null) {
    for (final p in products) {
      if (p.barcode.isNotEmpty && p.barcode.trim() == barcode) return p;
    }
  }
  final want = _normName(poItemName(item));
  if (want.isNotEmpty) {
    for (final p in products) {
      if (_normName(p.name) == want) return p;
    }
  }
  return null;
}

/// One opt-in cost-update offer for a matched PO item: the received
/// unit cost differs from the catalog cost, so a weighted average is
/// worth offering. [eroded] is true when the selling price is at or
/// below the NEW (weighted-average) cost.
class CostGuardOffer {
  final Product product;
  final double receivedQty;
  final double newUnitCost;
  final double weightedCost;
  final bool eroded;

  const CostGuardOffer({
    required this.product,
    required this.receivedQty,
    required this.newUnitCost,
    required this.weightedCost,
    required this.eroded,
  });
}

/// Offers for every matched PO item whose unit cost changed.
/// Unmatched items and unchanged costs produce no offer. Selling
/// prices are never part of the computation — only of [eroded].
List<CostGuardOffer> costGuardOffers({
  required List<dynamic> items,
  required List<Product> products,
}) {
  final offers = <CostGuardOffer>[];
  final seenProducts = <String>{};
  for (final raw in items) {
    if (raw is! Map) continue;
    final item = Map<String, dynamic>.from(raw);
    final product = findCatalogProductForPoItem(
      products: products,
      item: item,
    );
    if (product == null) continue;
    // One offer per SKU even if the PO lists it twice.
    if (!seenProducts.add(product.syncKey)) continue;
    final qty = poItemQty(item);
    if (qty <= 0) continue;
    final unitCost = poItemUnitCost(item);
    if (!costChanged(product.costPrice, unitCost)) continue;
    final weighted = weightedAverageCost(
      oldStock: product.stock.toDouble(),
      oldCost: product.costPrice,
      receivedQty: qty,
      newUnitCost: unitCost,
    );
    offers.add(CostGuardOffer(
      product: product,
      receivedQty: qty,
      newUnitCost: unitCost,
      weightedCost: weighted,
      eroded: isMarginEroded(
        sellingPrice: product.price,
        unitCost: weighted,
      ),
    ));
  }
  return offers;
}

double? _asDouble(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}
