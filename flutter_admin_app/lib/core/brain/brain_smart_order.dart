/// The brain's smart ordering (v2.7.132, step 9 of the deep-AI
/// program, fifth item of the extended program): what to order, from
/// whom, when items run out — from sales speed.
///
/// Design — stated plainly:
///
/// 1. Sales-speed window: the last 7 days (today + the previous 6 —
///    the LAST 7 DAYS chart's window and the dashboard sales
///    stream's guaranteed window). Speed = units sold in the window
///    ÷ 7. Every flag and answer states the window, so the
///    shopkeeper sees exactly which days counted.
/// 2. Reorder point: fewer than 7 days of stock left — daysLeft =
///    stock ÷ speed < 7. Stock 0 is 0 days left, most urgent.
/// 3. Suggested quantity: enough to cover the next 14 days —
///    ceil(speed × 14 − stock), at least 1. A suggestion only,
///    stated as "order about N"; the owner decides.
/// 4. Vendor: the last supplier — the most recent purchase order
///    (by timestamp) whose items contain the product (productId
///    first, then the normalized name). No PO ever carried it →
///    "no supplier on the books", never invented.
/// 5. Speed unknown: no sales in the window → the item is not
///    flagged by this module and its speed is never guessed. The
///    catalog's own low-stock rule (stock < 15) already flags slow
///    movers through brainLowStock; this module names the
///    unknown-speed low items in the answer so the shopkeeper
///    still sees them.
/// 6. Matching sales to catalog: SaleItem.productId == Product.id;
///    fallback to the normalized name. A sale item matching nothing
///    is skipped — it cannot be attributed. A sale whose timestamp
///    cannot be read is skipped — its day cannot be proved.
/// 7. Surfaces: BrainFlags after the due reminders (money owed
///    outranks ordering), reaching the watch banner and the
///    statement flags footer. Red when out of stock, amber
///    otherwise. At most 5 flags, fewest days left first, then
///    lowest stock. The brain answers "what should I order?" from
///    the same list.
/// 8. It never moves money, writes an entry, places an order or
///    messages a vendor — it only recommends, and the owner
///    decides.
library;

import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// A quantity, without a trailing ".0": 2 a day, not 2.0.
String _qty(double v) =>
    v == v.roundToDouble() ? '${v.toInt()}' : v.toStringAsFixed(1);

/// Days of sales the speed is measured over — the LAST 7 DAYS
/// chart's window.
const int smartOrderSpeedWindowDays = 7;

/// Fewer than this many days of stock left means order now.
const double smartOrderReorderDays = 7.0;

/// The suggested quantity covers this many days of sales.
const int smartOrderCoverDays = 14;

/// Most order flags in one run — fewest days left first.
const int smartOrderMaxFlags = 5;

/// Below this stock an item is low — the catalog's own low-stock
/// rule (ai_brain.brainLowStockThreshold), kept in step with it.
const int smartOrderLowStockThreshold = 15;

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z ]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _daysWords(double daysLeft) {
  if (daysLeft < 1) return 'less than a day';
  final rounded = daysLeft.round();
  if (rounded <= 1) return 'about 1 day';
  return 'about $rounded days';
}

String _monthDay(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${d.day} ${months[d.month - 1]}';
}

/// One item to order: what it is, how fast it sells, when it runs
/// out, and who last supplied it. The title names the item, the
/// time left and the vendor in plain words.
class BrainSmartOrderItem {
  final String name;
  final int stock;
  final double unitsPerDay;
  final int unitsSold;
  final double daysLeft;
  final int suggestedQty;
  final String? vendorName;
  final DateTime? lastSuppliedDay;

  /// True when there is nothing left to sell.
  bool get outOfStock => stock <= 0;

  const BrainSmartOrderItem({
    required this.name,
    required this.stock,
    required this.unitsPerDay,
    required this.unitsSold,
    required this.daysLeft,
    required this.suggestedQty,
    this.vendorName,
    this.lastSuppliedDay,
  });

  String get title {
    final vendor = vendorName == null
        ? 'no supplier on the books'
        : 'order from $vendorName';
    if (outOfStock) return '$name is out of stock — $vendor';
    return '$name will run out in ${_daysWords(daysLeft)} — $vendor';
  }

  String get detail {
    final leftPhrase =
        outOfStock ? 'out of stock' : '${_daysWords(daysLeft)} left';
    final buf = StringBuffer(
        '$stock left, selling about ${_qty(unitsPerDay)} a day in the '
        'last $smartOrderSpeedWindowDays days — $leftPhrase. '
        'Order about $suggestedQty to cover the next 2 weeks');
    if (vendorName != null) {
      buf.write(' from $vendorName');
      if (lastSuppliedDay != null) {
        buf.write(' (last supplied ${_monthDay(lastSuppliedDay!)})');
      }
    } else {
      buf.write(' — no supplier on the books for it, check who sells it');
    }
    buf.write('.');
    return buf.toString();
  }

  String get question => 'What should I order?';

  /// One line of the "what should I order?" answer.
  String get answerLine {
    final vendor = vendorName == null
        ? 'no supplier on the books'
        : 'from $vendorName';
    final leftPhrase =
        outOfStock ? 'out of stock' : '${_daysWords(daysLeft)} left';
    return '$name — $stock left, $leftPhrase at '
        '${_qty(unitsPerDay)} a day, order about $suggestedQty $vendor';
  }
}

/// Everything the smart-order check found: the items to order now,
/// and the low items whose speed cannot be measured (no sales in
/// the window) — named so the shopkeeper still sees them, never
/// flagged with a guessed speed.
class BrainSmartOrderResult {
  final List<BrainSmartOrderItem> order;

  /// Low items (stock below the catalog's low-stock rule) with no
  /// sales in the window: (name, stock), lowest stock first.
  final List<({String name, int stock})> unknownSpeedLow;

  /// True when the catalog was read. False means the stock section
  /// is unknown, not empty — the answer says so instead of
  /// claiming nothing needs ordering.
  final bool stockLoaded;

  const BrainSmartOrderResult({
    this.order = const [],
    this.unknownSpeedLow = const [],
    this.stockLoaded = false,
  });

  bool get isEmpty => order.isEmpty && unknownSpeedLow.isEmpty;
}

/// Everything the smart-order check needs: the recent sales, the
/// catalog, and the purchase orders — all data the dashboard
/// already holds. [stockLoaded] false means the catalog has not
/// been read yet; the check then returns empty and the caller says
/// the stock list is not loaded, instead of claiming nothing needs
/// ordering.
class BrainSmartOrderInput {
  final DateTime day;
  final List<Sale> sales;
  final List<Product> products;
  final bool stockLoaded;
  final List<PurchaseOrderModel> orders;

  const BrainSmartOrderInput({
    required this.day,
    this.sales = const [],
    this.products = const [],
    this.stockLoaded = false,
    this.orders = const [],
  });
}

DateTime _poDay(PurchaseOrderModel po) {
  final parsed = cashFlowDay(po.timestamp);
  if (parsed != null) return parsed;
  return DateTime.fromMillisecondsSinceEpoch(0);
}

/// What to order, from whom, when items run out. Pure: no streams,
/// no Firebase. Never moves money, writes an entry, places an
/// order or messages a vendor — it only returns the recommendations;
/// the caller turns them into BrainFlags and the answer.
BrainSmartOrderResult brainSmartOrder(BrainSmartOrderInput input) {
  if (!input.stockLoaded || input.products.isEmpty) {
    return BrainSmartOrderResult(stockLoaded: input.stockLoaded);
  }
  final dayKey = DateTime(input.day.year, input.day.month, input.day.day);
  final windowStart = dayKey.subtract(
      const Duration(days: smartOrderSpeedWindowDays - 1));

  // The catalog, by id and by normalized name — a sale item
  // matches by id first, then by name.
  final byId = <int, Product>{};
  final byName = <String, Product>{};
  for (final p in input.products) {
    byId.putIfAbsent(p.id, () => p);
    byName.putIfAbsent(_norm(p.name), () => p);
  }

  // Units sold per product in the window. A sale whose day cannot
  // be read is skipped — its day cannot be proved — and so is a
  // sale item matching no catalog product.
  final sold = <Product, int>{};
  for (final sale in input.sales) {
    final day = cashFlowDay(sale.timestamp);
    if (day == null) continue;
    if (day.isBefore(windowStart) || day.isAfter(dayKey)) continue;
    for (final item in sale.items ?? const <SaleItem>[]) {
      if (item.quantity <= 0) continue;
      final product = item.productId > 0
          ? byId[item.productId] ?? byName[_norm(item.productName)]
          : byName[_norm(item.productName)];
      if (product == null) continue;
      sold[product] = (sold[product] ?? 0) + item.quantity;
    }
  }

  // The last supplier per product: the most recent purchase order
  // whose items contain it, by id first, then by name. An order
  // whose day cannot be read counts as the oldest — its recency
  // cannot be proved.
  final lastSupplier = <Product, ({String vendor, DateTime day})>{};
  for (final po in input.orders) {
    final vendor = po.vendorName.trim();
    if (vendor.isEmpty) continue;
    final poDay = _poDay(po);
    for (final raw in po.items) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final rawId = item['product_id'] ?? item['productId'];
      final id = rawId is num
          ? rawId.toInt()
          : int.tryParse(rawId?.toString() ?? '');
      Product? product;
      if (id != null && id > 0) {
        product = byId[id];
      }
      product ??= byName[_norm(
          item['product_name']?.toString() ??
              item['productName']?.toString() ??
              item['name']?.toString() ??
              '')];
      if (product == null) continue;
      final current = lastSupplier[product];
      if (current == null || poDay.isAfter(current.day)) {
        lastSupplier[product] = (vendor: vendor, day: poDay);
      }
    }
  }

  // The order list: a measured speed and fewer than 7 days of
  // stock left. Fewest days left first, then lowest stock, at
  // most 5.
  final order = <BrainSmartOrderItem>[];
  final unknownSpeedLow = <({String name, int stock})>[];
  for (final product in input.products) {
    final units = sold[product] ?? 0;
    if (units <= 0) {
      // No sales in the window: no speed to measure. Low ones are
      // named in the answer, never flagged with a guessed speed.
      if (product.stock < smartOrderLowStockThreshold) {
        unknownSpeedLow.add((name: product.name, stock: product.stock));
      }
      continue;
    }
    final speed = units / smartOrderSpeedWindowDays;
    final daysLeft =
        product.stock <= 0 ? 0.0 : product.stock / speed;
    if (daysLeft >= smartOrderReorderDays) continue;
    final supplier = lastSupplier[product];
    var suggested = (speed * smartOrderCoverDays - product.stock).ceil();
    if (suggested < 1) suggested = 1;
    // The last-supply day, when the order's day can be read: an
    // order with no readable day counts as the oldest, so its day
    // is never quoted as a date.
    DateTime? suppliedDay;
    if (supplier != null &&
        supplier.day.millisecondsSinceEpoch != 0) {
      suppliedDay = supplier.day;
    }
    order.add(BrainSmartOrderItem(
      name: product.name,
      stock: product.stock,
      unitsPerDay: speed,
      unitsSold: units,
      daysLeft: daysLeft,
      suggestedQty: suggested,
      vendorName: supplier?.vendor,
      lastSuppliedDay: suppliedDay,
    ));
  }
  order.sort((a, b) {
    final days = a.daysLeft.compareTo(b.daysLeft);
    if (days != 0) return days;
    return a.stock.compareTo(b.stock);
  });
  unknownSpeedLow.sort((a, b) => a.stock.compareTo(b.stock));
  return BrainSmartOrderResult(
    order: order.take(smartOrderMaxFlags).toList(),
    unknownSpeedLow: unknownSpeedLow,
    stockLoaded: true,
  );
}

/// The "what should I order?" answer in plain words, from the same
/// list the flags come from. A null result — or one whose catalog
/// was not read yet — says so, never a zero as a fact.
String brainSmartOrderAnswerText(BrainSmartOrderResult? result) {
  if (result == null || !result.stockLoaded) {
    return 'I have not read the stock list yet — open the dashboard '
        'and ask again.';
  }
  final buf = StringBuffer();
  if (result.order.isEmpty) {
    buf.write('Nothing to order right now — every item I can measure '
        'has more than a week of stock.');
  } else {
    buf.write('Order these now: ');
    buf.write(result.order.map((e) => e.answerLine).join('; '));
    buf.write('.');
  }
  if (result.unknownSpeedLow.isNotEmpty) {
    final names = result.unknownSpeedLow
        .take(5)
        .map((e) => '${e.name} (${e.stock} left)')
        .join(', ');
    final extra = result.unknownSpeedLow.length - 5;
    buf.write(' Also low, but no sales in the last '
        '$smartOrderSpeedWindowDays days so I can\'t say how fast '
        'they will run out: $names');
    if (extra > 0) buf.write(' and $extra more');
    buf.write('.');
  }
  return buf.toString();
}
