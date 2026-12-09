/// The brain's vendor price watch (v2.7.135, step 11 of the
/// deep-AI program, seventh item of the extended program): flags
/// when a vendor raises a price.
///
/// Design — stated plainly:
///
/// 1. Last price per vendor per item, from the purchase orders.
///    A vendor is their normalized name (POs carry vendorName;
///    vendorId can be 0 for desktop push keys, so the name is the
///    stable key — the same convention as smart ordering's
///    last-supplier lookup). An item is its catalog product id when
///    the line carries one, else its normalized name (same identity
///    as smart ordering). A price is the line's unit cost
///    ([poItemUnitCost]: cost_price / costPrice / unit_cost /
///    unitCost). Lines with no unit cost, or a zero quantity, are
///    skipped — they carry no price to compare.
/// 2. Chronology: orders are walked in bill-day order
///    ([cashFlowDay] on the timestamp); an order whose day cannot
///    be read counts as the oldest, the same convention as smart
///    ordering. Ties break on the order key so the walk is
///    deterministic. Within one order, lines for the same
///    (vendor, item) collapse to the first line's price — a bill
///    charges one price per item.
/// 3. A raise is the latest change only: for each (vendor, item)
///    the newest order's unit price is compared with the previous
///    order's unit price for that same vendor and item. An old
///    raise that stayed high is not re-flagged as a new event —
///    the flag stands until a newer order at the same or a lower
///    price arrives, which clears it (the newest price then equals
///    the previous one).
/// 4. Threshold: the new price must be more than 5% above the
///    previous AND at least Rs. 5 more. Both conditions, so a 5%
///    rule alone never nags on cheap items (Rs. 20 → Rs. 21.10)
///    and a Rs. 5 rule alone never nags on big ones (Rs. 10,000 →
///    Rs. 10,005). Rs. 100 → Rs. 120 (+20%, +20) flags; Rs. 100 →
///    Rs. 103 (+3%) stays silent.
/// 5. Severity: amber for a raise above the threshold; red when
///    the rise is 25% or more — a steep hike.
/// 6. First price is not a raise: no previous price for that
///    vendor and item stays silent. A different vendor charging
///    more is never blamed on the first vendor — the comparison is
///    strictly the same vendor and the same item.
/// 7. Surfaces: BrainFlags after the smart ordering (last of all
///    — a price rise is the least urgent thing the brain flags),
///    at most 5, biggest percentage rise first. Each names the
///    vendor, the item, the old price, the new price, the rise and
///    the bill date. The brain answers "did any vendor raise
///    prices?" from the same list.
/// 8. It never moves money, writes an entry or messages a vendor
///    — it only flags, and the owner decides what to do.
library;

import 'package:ssmart_pos_admin/core/utils/cost_guard.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

String _rs(double v) => AppDateUtils.formatCurrency(v);

/// A rise counts when the new price is more than this many percent
/// above the previous price for the same vendor and item.
const double priceWatchMinRisePct = 5.0;

/// ...and at least this many rupees more in absolute terms.
const double priceWatchMinRiseRs = 5.0;

/// At or above this rise, the hike is steep — a red flag, not amber.
const double priceWatchSteepRisePct = 25.0;

/// Most price-raise flags in one run — biggest rise first.
const int priceWatchMaxFlags = 5;

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String _pct(double v) =>
    v == v.roundToDouble() ? '${v.toInt()}%' : '${v.toStringAsFixed(1)}%';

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

/// One vendor raising one item's price: the vendor, the item, the
/// price before and the price now, and the bill that charged the
/// new price. The title names all four in plain words.
class BrainPriceRaise {
  final String vendorName;
  final String itemName;
  final double oldPrice;
  final double newPrice;

  /// The bill day of the order that charged the new price, or null
  /// when that order's day cannot be read — the date is then never
  /// quoted.
  final DateTime? billDay;

  /// True when the rise is steep — 25% or more.
  bool get steep => risePct >= priceWatchSteepRisePct;

  double get rise => newPrice - oldPrice;

  double get risePct => oldPrice > 0 ? rise / oldPrice * 100 : 0;

  const BrainPriceRaise({
    required this.vendorName,
    required this.itemName,
    required this.oldPrice,
    required this.newPrice,
    this.billDay,
  });

  String get title =>
      '$vendorName raised $itemName from ${_rs(oldPrice)} to '
      '${_rs(newPrice)}';

  String get detail {
    final buf = StringBuffer(
        '$vendorName charged ${_rs(newPrice)} for $itemName');
    if (billDay != null) buf.write(' on the ${_monthDay(billDay!)} bill');
    buf.write(', up ${_rs(rise)} (${_pct(risePct)}) from the '
        '${_rs(oldPrice)} they charged last time. ');
    buf.write(steep
        ? 'That is a steep hike — check the bill before you pay it.'
        : 'Check the bill before you pay it.');
    return buf.toString();
  }

  String get question => 'Did any vendor raise prices?';

  /// One line of the "did any vendor raise prices?" answer.
  String get answerLine =>
      '$vendorName — $itemName ${_rs(oldPrice)} → ${_rs(newPrice)} '
      '(+${_pct(risePct)})';
}

/// Everything the price watch found: the raises on the latest
/// bills, biggest rise first.
class BrainPriceWatchResult {
  final List<BrainPriceRaise> raises;

  const BrainPriceWatchResult({this.raises = const []});

  bool get isEmpty => raises.isEmpty;
}

/// Everything the price watch needs: all purchase orders — the
/// dashboard already holds them.
class BrainPriceWatchInput {
  final List<PurchaseOrderModel> orders;

  const BrainPriceWatchInput({this.orders = const []});
}

DateTime _poDay(PurchaseOrderModel po) {
  final parsed = cashFlowDay(po.timestamp);
  if (parsed != null) return parsed;
  return DateTime.fromMillisecondsSinceEpoch(0);
}

/// Which vendors raised which prices on their latest bills.
/// Pure: no streams, no Firebase. Never moves money, writes an
/// entry or messages a vendor — it only returns the raises; the
/// caller turns them into BrainFlags and the answer.
BrainPriceWatchResult brainPriceWatch(BrainPriceWatchInput input) {
  if (input.orders.isEmpty) return const BrainPriceWatchResult();

  // The orders, oldest first. An order whose day cannot be read
  // counts as the oldest — its recency cannot be proved — and the
  // key breaks ties so the walk is deterministic.
  final ordered = List<PurchaseOrderModel>.from(input.orders);
  ordered.sort((a, b) {
    final day = _poDay(a).compareTo(_poDay(b));
    if (day != 0) return day;
    return a.key.compareTo(b.key);
  });

  // The last price per (vendor, item), and the latest raise per
  // (vendor, item) — only the newest change counts, so an old
  // raise that stayed high is not re-flagged as a new event.
  final lastPrice = <String, double>{};
  final raises = <String, BrainPriceRaise>{};

  for (final po in ordered) {
    final vendor = po.vendorName.trim();
    if (vendor.isEmpty) continue;
    final poDay = _poDay(po);
    // One price per (vendor, item) on this bill: the first line
    // wins — a bill charges one price per item.
    final seenOnBill = <String>{};
    for (final raw in po.items) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final unitCost = poItemUnitCost(item);
      if (unitCost <= 0) continue;
      if (poItemQty(item) <= 0) continue;
      final id = poItemProductId(item);
      final identity = id != null && id > 0
          ? 'id:$id'
          : 'name:${_norm(poItemName(item))}';
      final key = '${_norm(vendor)}::$identity';
      if (!seenOnBill.add(key)) continue;
      final previous = lastPrice[key];
      if (previous != null) {
        final rise = unitCost - previous;
        if (rise > priceWatchMinRiseRs &&
            previous > 0 &&
            rise / previous * 100 > priceWatchMinRisePct) {
          raises[key] = BrainPriceRaise(
            vendorName: vendor,
            itemName: poItemName(item),
            oldPrice: previous,
            newPrice: unitCost,
            billDay: poDay.millisecondsSinceEpoch == 0 ? null : poDay,
          );
        } else {
          // A newer order at the same or a lower price clears the
          // old raise — the newest price now equals the previous
          // one, so there is no raise to report.
          raises.remove(key);
        }
      }
      lastPrice[key] = unitCost;
    }
  }

  final list = raises.values.toList();
  list.sort((a, b) => b.risePct.compareTo(a.risePct));
  return BrainPriceWatchResult(
    raises: list.take(priceWatchMaxFlags).toList(),
  );
}

/// The "did any vendor raise prices?" answer in plain words, from
/// the same list the flags come from. A null result — no orders
/// read — says no vendor raised a price, which is what the data
/// the brain has says; it never invents a raise.
String brainPriceWatchAnswerText(BrainPriceWatchResult? result) {
  if (result == null || result.raises.isEmpty) {
    return 'No vendor has raised a price on the latest bills — every '
        'item costs the same as the last time you bought it from '
        'that vendor.';
  }
  final buf = StringBuffer('Yes — these prices went up: ');
  buf.write(result.raises.map((e) => e.answerLine).join('; '));
  buf.write('.');
  return buf.toString();
}
