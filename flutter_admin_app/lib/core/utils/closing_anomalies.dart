import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

/// Read-only closing checks: warnings shown in the Daily Closing
/// dialog BEFORE the shopkeeper finalizes, for the day's own records.
///
/// The three checks (v2.7.36, batch 1 of the blueprint plan):
/// 1. Below-cost sales — a bill whose total is under the cost of the
///    catalog goods on it (general/free-form lines carry no cost and
///    are skipped; products with no cost price are skipped).
/// 2. Discount spikes — one bill discounted more than 20% of its
///    subtotal, or the day's discounts over 20% of the day's
///    subtotals. 20% is a starting line, not a rule the shopkeeper
///    set: it flags "look at this", never "this is wrong".
/// 3. Unverified khata entries — a ledger entry for the day whose
///    customer matches no customer record and carries no name-only
///    (quick khata) identity, so the debt has no home in the ledger.
///
/// Pure: no I/O, no writes, nothing is changed or blocked. The dialog
/// renders what this returns above Save and saves exactly as before
/// whether warnings exist or not. The caller filters nothing — this
/// function buckets by [day] itself, so a record dated another day
/// never warns here.

/// One warning: a plain-words title plus the figures behind it.
class ClosingAnomaly {
  final String title;
  final String detail;

  const ClosingAnomaly({required this.title, required this.detail});
}

/// The lists the dialog passes when it already holds the day's data
/// (tests, or a caller that streams the lists itself). When absent,
/// the dialog loads the same lists from FirebaseService itself.
class ClosingAnomalyInputs {
  final List<Sale> sales;
  final Map<int, double> costPrices;
  final List<KhataCashEntry> khataEntries;
  final Set<String> knownCustomerIds;

  const ClosingAnomalyInputs({
    required this.sales,
    required this.costPrices,
    required this.khataEntries,
    required this.knownCustomerIds,
  });
}

/// Discount share above which a bill (or the whole day) warns.
const double _discountSpikeRatio = 0.20;

/// At most this many per-bill warnings of one kind; the rest collapse
/// into one "+N more" line so a bad cost import cannot flood the
/// dialog with fifty warnings.
const int _maxItemWarnings = 5;

String _money(double amount) => AppDateUtils.formatCurrency(amount);

String _percent(double ratio) =>
    '${(ratio * 100).toStringAsFixed(0)}%';

List<ClosingAnomaly> closingAnomalies({
  required DateTime day,
  required List<Sale> sales,
  required Map<int, double> costPrices,
  required List<KhataCashEntry> khataEntries,
  required Set<String> knownCustomerIds,
}) {
  final dayStart = DateTime(day.year, day.month, day.day);
  final warnings = <ClosingAnomaly>[];

  bool isDay(DateTime? d) =>
      d != null &&
      d.year == dayStart.year &&
      d.month == dayStart.month &&
      d.day == dayStart.day;

  // --- 1. Below-cost bills -------------------------------------------
  final belowCost = <ClosingAnomaly>[];
  final discountSpikes = <ClosingAnomaly>[];
  var daySubtotal = 0.0;
  var dayDiscount = 0.0;
  for (final sale in sales) {
    if (!isDay(cashFlowDay(sale.timestamp))) continue;
    daySubtotal += sale.subtotal;
    dayDiscount += sale.discount;
    var cost = 0.0;
    for (final item in sale.items ?? const <SaleItem>[]) {
      if (item.productId <= 0) continue;
      final unitCost = costPrices[item.productId];
      if (unitCost == null || unitCost <= 0) continue;
      cost += unitCost * item.quantity;
    }
    // The bill total already reflects discount (and tax); a bill
    // under cost even with its tax included genuinely lost money.
    if (cost > 0 && sale.total < cost) {
      belowCost.add(ClosingAnomaly(
        title: 'A bill sold below cost',
        detail: 'Bill #${sale.id}: took ${_money(sale.total)}, '
            'cost ${_money(cost)} — ${_money(cost - sale.total)} '
            'under cost.',
      ));
    }
    // --- 2a. Per-bill discount spike ---------------------------------
    if (sale.subtotal > 0 &&
        sale.discount > 0 &&
        sale.discount / sale.subtotal > _discountSpikeRatio) {
      discountSpikes.add(ClosingAnomaly(
        title: 'A bill has a big discount',
        detail: 'Bill #${sale.id}: ${_money(sale.discount)} off a '
            '${_money(sale.subtotal)} bill '
            '(${_percent(sale.discount / sale.subtotal)}).',
      ));
    }
  }
  warnings.addAll(belowCost.take(_maxItemWarnings));
  if (belowCost.length > _maxItemWarnings) {
    warnings.add(ClosingAnomaly(
      title: 'More bills below cost',
      detail: '${belowCost.length - _maxItemWarnings} more bills sold '
          'below cost today.',
    ));
  }
  warnings.addAll(discountSpikes.take(_maxItemWarnings));
  if (discountSpikes.length > _maxItemWarnings) {
    warnings.add(ClosingAnomaly(
      title: 'More bills with big discounts',
      detail: '${discountSpikes.length - _maxItemWarnings} more bills '
          'with discounts over ${_percent(_discountSpikeRatio)}.',
    ));
  }

  // --- 2b. Day-level discount spike ----------------------------------
  if (daySubtotal > 0 &&
      dayDiscount > 0 &&
      dayDiscount / daySubtotal > _discountSpikeRatio) {
    warnings.add(ClosingAnomaly(
      title: 'Discounts are high today',
      detail: 'Total discounts ${_money(dayDiscount)} on '
          '${_money(daySubtotal)} of sales '
          '(${_percent(dayDiscount / daySubtotal)}).',
    ));
  }

  // --- 3. Unverified khata entries ------------------------------------
  final unverified = <ClosingAnomaly>[];
  for (final entry in khataEntries) {
    if (!isDay(cashFlowDay(entry.timestamp))) continue;
    final hasCustomer = knownCustomerIds.contains(entry.customerId);
    final hasName = entry.quickName.isNotEmpty ||
        QuickKhata.isQuickKey(entry.customerId);
    if (hasCustomer || hasName) continue;
    final kind = entry.isPayment ? 'Wasool' : 'Udhaar';
    unverified.add(ClosingAnomaly(
      title: 'A khata entry has no customer record',
      detail: '$kind of ${_money(entry.amount)} has no customer '
          'behind it — check the name before closing.',
    ));
  }
  warnings.addAll(unverified.take(_maxItemWarnings));
  if (unverified.length > _maxItemWarnings) {
    warnings.add(ClosingAnomaly(
      title: 'More khata entries without a customer',
      detail: '${unverified.length - _maxItemWarnings} more entries '
          'have no customer record.',
    ));
  }

  return warnings;
}
