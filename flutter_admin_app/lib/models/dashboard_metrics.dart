import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// Payment-method revenue buckets shared by the Copy Note
/// (_copyDailySummary) and the Daily Closing card rows: one predicate
/// set, one source of truth, so the two can never disagree about a
/// day's split. Keys are matched case-insensitively by substring, and
/// each bucket sums its own matches independently — exactly as the
/// Copy Note always has. Note 'JazzCash' matches BOTH the cash bucket
/// (it contains 'cash') and the online bucket: that double count is
/// the long-standing Copy Note behavior, preserved here deliberately
/// so the rows and the note agree.
double cashBucketRevenue(Map<String, double> revenueByPaymentMethod) {
  return revenueByPaymentMethod.entries
      .where((e) => e.key.toLowerCase().contains('cash'))
      .fold<double>(0.0, (sum, e) => sum + e.value);
}

double onlineBucketRevenue(Map<String, double> revenueByPaymentMethod) {
  return revenueByPaymentMethod.entries
      .where(
        (e) =>
            e.key.toLowerCase().contains('online') ||
            e.key.toLowerCase().contains('bank') ||
            e.key.toLowerCase().contains('card') ||
            e.key.toLowerCase().contains('jazz') ||
            e.key.toLowerCase().contains('easy'),
      )
      .fold<double>(0.0, (sum, e) => sum + e.value);
}

double khataBucketRevenue(Map<String, double> revenueByPaymentMethod) {
  return revenueByPaymentMethod.entries
      .where(
        (e) =>
            e.key.toLowerCase().contains('khata') ||
            e.key.toLowerCase().contains('credit'),
      )
      .fold<double>(0.0, (sum, e) => sum + e.value);
}

/// The day's non-sales inputs the dashboard totals need, combined from
/// their own streams (see FirebaseService.getDashboardInputsStream).
class DashboardInputs {
  final List<ExpenseModel> expenses;
  final List<PurchaseOrderModel> orders;
  final List<KhataCashEntry> khata;
  final List<DailyClosingModel> closings;

  const DashboardInputs({
    this.expenses = const [],
    this.orders = const [],
    this.khata = const [],
    this.closings = const [],
  });
}

/// The five plain numbers on the dashboard (v2.7.30, Option A): the
/// hero Total Sale and the four Performance-grid cards, for ONE day.
/// Computed from the same predicates Daily Cash uses (cashFromSale /
/// onlineFromSale / khataEntryMovesCash / khataEntryMovesOnline), so
/// the dashboard can never disagree with Daily Cash about a day.
///
/// Total Sale = closing sale (the day's closing record split:
/// cash + online) + the day's expenses + the day's vendor payments
/// (all methods). Sale-linked udhaar is NOT added: it is the credit
/// part of the closing sale itself, so adding it counted the same
/// goods twice (v2.7.35 — Dec 4 showed Closing 10,200 + Udhaar
/// 10,200 + Vendor 2,000 = 22,400 for 10,200 of credit sales).
/// Udhaar is shown as an "of which" line under the total instead.
/// When the day has no closing record with a usable split, the
/// closing term falls back to the computed day sales total
/// (totalRevenue logic).
class DashboardDayTotals {
  /// Closing sale (online + offline) for the day, or the computed
  /// day sales total when no closing record exists.
  final double closingSale;

  /// Goods sold on credit from the day's sales: LOAN khata entries
  /// linked to a sale. Manual cash loans are excluded. This is the
  /// credit part of [closingSale] — shown as "of which", never added
  /// to [totalSale].
  final double saleLinkedUdhaar;

  /// All of the day's expenses, every payment method.
  final double expensesTotal;

  /// All of the day's vendor payments, every payment method, with the
  /// previous-day shift applied exactly as Daily Cash applies it.
  final double vendorPaymentsTotal;

  /// Online money in: online sales + online wasool.
  final double totalOnline;

  /// Cash money in: cash sales + cash wasool.
  final double totalOffline;

  /// True when [closingSale] came from the day's closing record.
  final bool usedClosingRecord;

  const DashboardDayTotals({
    required this.closingSale,
    required this.saleLinkedUdhaar,
    required this.expensesTotal,
    required this.vendorPaymentsTotal,
    required this.totalOnline,
    required this.totalOffline,
    required this.usedClosingRecord,
  });

  /// The hero number: one big total of everything today. Each rupee
  /// counts once: sale-linked udhaar is part of [closingSale], never
  /// an addend of its own.
  double get totalSale =>
      closingSale + expensesTotal + vendorPaymentsTotal;

  /// The hero subtext: the three addends, always shown so the total can
  /// be checked at a glance. Amounts are plain numbers (no "Rs.").
  String breakdownLine(String Function(double) formatAmount) {
    return 'Closing ${formatAmount(closingSale)} + '
        'Expenses ${formatAmount(expensesTotal)} + '
        'Vendor ${formatAmount(vendorPaymentsTotal)}';
  }

  /// The second subtext line, directly under [breakdownLine]: the
  /// credit part of the closing sale, always shown (even 0) so the
  /// relationship stays visible and nothing looks hidden.
  String ofWhichUdhaarLine(String Function(double) formatAmount) {
    return 'of which Udhaar ${formatAmount(saleLinkedUdhaar)} on credit';
  }
}

/// The effective Daily Cash day of a vendor payment record: the
/// previous-day shift applies to 'Cash (Previous Day)' (old label
/// 'Cash (Tomorrow)') payments exactly as in [buildCashFlowEvents];
/// every other method buckets to its timestamp day.
DateTime? vendorPaymentDay(Map<String, dynamic> payment) {
  final stampDay = cashFlowDay(payment['timestamp']);
  if (stampDay == null) return null;
  if (isPreviousDayCashMethod(payment['payment_method']?.toString())) {
    return stampDay.subtract(const Duration(days: 1));
  }
  return stampDay;
}

double _paymentAmount(Map<String, dynamic> payment) {
  final rawAmount = payment['amount'];
  return rawAmount is num
      ? rawAmount.toDouble()
      : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
}

/// The dashboard's five numbers for [day] (a local calendar day).
/// Pure: no streams, no Firebase, fully unit-testable.
DashboardDayTotals dashboardDayTotals({
  required DateTime day,
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required List<DailyClosingModel> closings,
}) {
  final dayKey = DateTime(day.year, day.month, day.day);
  var computedSalesTotal = 0.0;
  var totalOnline = 0.0;
  var totalOffline = 0.0;
  for (final s in sales) {
    if (cashFlowDay(s.timestamp) != dayKey) continue;
    computedSalesTotal += s.total;
    totalOnline += onlineFromSale(s);
    totalOffline += cashFromSale(s);
  }
  // Sale-linked udhaar ("of which", never an addend): entries the
  // shared predicate recognises directly consume their sale first, so
  // a second entry can never re-link the same sale; invisible-class
  // entries (no link, moves no cash, moves no online) link only
  // against a still-unmatched same-customer/day/amount sale. Each
  // sale satisfies at most one entry and each entry counts at most
  // once — smart dedup that never skips an entry outright (v2.7.43:
  // the shopkeeper's rule — check for duplication, but count the
  // sale exactly once instead of dropping it).
  final unmatchedSales = <Sale>[];
  for (final s in sales) {
    if (cashFlowDay(s.timestamp) == dayKey) unmatchedSales.add(s);
  }
  bool consumeMatchingSale(KhataCashEntry entry) {
    for (var i = 0; i < unmatchedSales.length; i++) {
      final s = unmatchedSales[i];
      final customer = s.customerId;
      if (customer == null || customer != entry.customerId) continue;
      if ((s.total - entry.amount).abs() >= 0.005) continue;
      unmatchedSales.removeAt(i);
      return true;
    }
    return false;
  }

  var saleLinkedUdhaar = 0.0;
  for (final k in khata) {
    if (cashFlowDay(k.timestamp) != dayKey) continue;
    if (k.isPayment) {
      if (khataEntryMovesOnline(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        totalOnline += k.amount;
      }
      if (khataEntryMovesCash(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        totalOffline += k.amount;
      }
    } else if (isSaleLinkedKhataEntry(k)) {
      saleLinkedUdhaar += k.amount;
      consumeMatchingSale(k);
    }
  }
  for (final k in khata) {
    if (cashFlowDay(k.timestamp) != dayKey) continue;
    if (k.isPayment) continue;
    if (isSaleLinkedKhataEntry(k)) continue;
    // Cash-moving and online-moving loans are never reclassified: a
    // manual cash loan keeps deducting from the drawer even when a
    // same-amount sale exists that day. Only the invisible class —
    // recognised by nothing, moving nothing — may link by match.
    if (khataEntryMovesCash(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    )) {
      continue;
    }
    if (khataEntryMovesOnline(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    )) {
      continue;
    }
    if (consumeMatchingSale(k)) saleLinkedUdhaar += k.amount;
  }
  var expensesTotal = 0.0;
  for (final e in expenses) {
    if (cashFlowDay(e.timestamp) != dayKey) continue;
    expensesTotal += e.amount;
  }
  var vendorPaymentsTotal = 0.0;
  for (final po in orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (vendorPaymentDay(pay) != dayKey) continue;
      final amount = _paymentAmount(pay);
      if (amount <= 0) continue;
      vendorPaymentsTotal += amount;
    }
  }
  // The closing record's own split wins when it carries one (same
  // latest-record rule as countedClosingForDay); otherwise the
  // computed day sales total is the closing term.
  final closing = latestClosingForDay(closings, dayKey);
  final split = (closing?.cashAmount ?? 0.0) + (closing?.onlineAmount ?? 0.0);
  final usedClosingRecord = closing != null && split > 0;
  return DashboardDayTotals(
    closingSale: usedClosingRecord ? split : computedSalesTotal,
    saleLinkedUdhaar: saleLinkedUdhaar,
    expensesTotal: expensesTotal,
    vendorPaymentsTotal: vendorPaymentsTotal,
    totalOnline: totalOnline,
    totalOffline: totalOffline,
    usedClosingRecord: usedClosingRecord,
  );
}

/// One row of the Total Sale history (v2.7.32): a day and its five
/// plain numbers, exactly as the hero shows them for that day.
class TotalSaleHistoryRow {
  final DateTime day;
  final DashboardDayTotals totals;

  const TotalSaleHistoryRow({required this.day, required this.totals});
}

/// The Total Sale history: [dashboardDayTotals] for each of the last
/// [daysBack] days, recent first, keeping only days with something to
/// show (a nonzero Total Sale, or a closing record). Pure: no streams,
/// no Firebase. Computed lazily when the history is opened, never on
/// every dashboard build.
List<TotalSaleHistoryRow> totalSaleHistory({
  required DateTime now,
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required List<DailyClosingModel> closings,
  int daysBack = 30,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final rows = <TotalSaleHistoryRow>[];
  for (var i = 0; i < daysBack; i++) {
    final day = today.subtract(Duration(days: i));
    final totals = dashboardDayTotals(
      day: day,
      sales: sales,
      expenses: expenses,
      orders: orders,
      khata: khata,
      closings: closings,
    );
    if (totals.totalSale != 0 || totals.usedClosingRecord) {
      rows.add(TotalSaleHistoryRow(day: day, totals: totals));
    }
  }
  return rows;
}

/// One plain-English line under the weekly chart, computed from the
/// sales on the wire — never hardcoded. Compares the last 7 days with
/// the 7 days before them when that older window has any sales on
/// record (with the 8-day dashboard window it usually does not, and
/// the line then simply states the 7-day total).
String weekSummaryLine(List<Sale> sales, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  var thisWeek = 0.0;
  var prevWeek = 0.0;
  for (final s in sales) {
    final d = cashFlowDay(s.timestamp);
    if (d == null) continue;
    final daysAgo = today.difference(d).inDays;
    if (daysAgo >= 0 && daysAgo < 7) {
      thisWeek += s.total;
    } else if (daysAgo >= 7 && daysAgo < 14) {
      prevWeek += s.total;
    }
  }
  final week = AppDateUtils.formatCurrency(thisWeek);
  if (prevWeek <= 0) {
    if (thisWeek <= 0) return 'No sales in the last 7 days.';
    return 'In the last 7 days you sold $week.';
  }
  final diff = thisWeek - prevWeek;
  if (diff > 0) {
    return 'In the last 7 days you sold $week, '
        '${AppDateUtils.formatCurrency(diff)} more than the 7 days before.';
  }
  if (diff < 0) {
    return 'In the last 7 days you sold $week, '
        '${AppDateUtils.formatCurrency(-diff)} less than the 7 days before.';
  }
  return 'In the last 7 days you sold $week, the same as the 7 days before.';
}
class ClosingCardSplit {
  final double cash;
  final double online;

  const ClosingCardSplit({required this.cash, required this.online});
}

/// Resolves the Daily Closing card's Cash/Online rows: the day's Daily
/// Closing record split wins when its parts sum > 0 (that record is
/// the same one the card's Counted figure is built from); otherwise
/// the day's bills split, via the Copy Note predicates above —
/// including the JazzCash double bucket. The Copy Note itself always
/// uses the bills split, so rows and note may differ on a day with a
/// closing entry; that is intended — the entry is the shopkeeper's
/// own record of the day's take.
ClosingCardSplit closingCardSplit({
  required double closingCashAmount,
  required double closingOnlineAmount,
  required Map<String, double> billsSplit,
}) {
  if (closingCashAmount + closingOnlineAmount > 0) {
    return ClosingCardSplit(
      cash: closingCashAmount,
      online: closingOnlineAmount,
    );
  }
  return ClosingCardSplit(
    cash: cashBucketRevenue(billsSplit),
    online: onlineBucketRevenue(billsSplit),
  );
}

/// Aggregated metrics for the dashboard
class DashboardMetrics {
  final double totalRevenue;
  final int transactionCount;
  final double averageTransactionValue;
  final Map<String, double> revenueByPaymentMethod;
  final List<DailyRevenue> dailyRevenue;
  final DateTime calculatedAt;

  DashboardMetrics({
    required this.totalRevenue,
    required this.transactionCount,
    required this.averageTransactionValue,
    required this.revenueByPaymentMethod,
    required this.dailyRevenue,
    DateTime? calculatedAt,
  }) : calculatedAt = calculatedAt ?? DateTime.now();

  /// Calculate metrics from a list of sales
  factory DashboardMetrics.fromSales(List<Sale> sales, {int daysHistory = 7}) {
    if (sales.isEmpty) {
      return DashboardMetrics(
        totalRevenue: 0.0,
        transactionCount: 0,
        averageTransactionValue: 0.0,
        revenueByPaymentMethod: {},
        dailyRevenue: [],
      );
    }

    // Calculate total revenue
    final totalRevenue = sales.fold<double>(
      0.0,
      (sum, sale) => sum + sale.total,
    );

    // Calculate transaction count
    final transactionCount = sales.length;

    // Calculate average transaction value
    final averageTransactionValue = transactionCount > 0 ? totalRevenue / transactionCount : 0.0;

    // Revenue by payment method: split payments contribute each leg
    // to its own method (mirroring cashFromSale in daily_cash.dart,
    // which counts only the cash leg). Only sales with no payment
    // lines fall back to attributing the whole total to
    // sale.paymentMethod.
    final revenueByPaymentMethod = <String, double>{};
    for (final sale in sales) {
      final payments = sale.payments;
      if (payments != null && payments.isNotEmpty) {
        for (final payment in payments) {
          final method =
              payment.method.isNotEmpty ? payment.method : 'Cash';
          revenueByPaymentMethod[method] =
              (revenueByPaymentMethod[method] ?? 0.0) + payment.amount;
        }
      } else {
        final method =
            sale.paymentMethod.isNotEmpty ? sale.paymentMethod : 'Cash';
        revenueByPaymentMethod[method] =
            (revenueByPaymentMethod[method] ?? 0.0) + sale.total;
      }
    }

    // Calculate daily revenue for last N days
    final dailyRevenue = _calculateDailyRevenue(sales, daysHistory);

    return DashboardMetrics(
      totalRevenue: totalRevenue,
      transactionCount: transactionCount,
      averageTransactionValue: averageTransactionValue,
      revenueByPaymentMethod: revenueByPaymentMethod,
      dailyRevenue: dailyRevenue,
    );
  }

  /// Calculate today's metrics from a list of sales using resilient timezone comparison
  factory DashboardMetrics.todayFromSales(List<Sale> sales) {
    final todaySales = sales.where((sale) {
      return AppDateUtils.isToday(sale.timestamp);
    }).toList();

    return DashboardMetrics.fromSales(todaySales, daysHistory: 1);
  }

  /// Calculate daily revenue breakdown
  static List<DailyRevenue> _calculateDailyRevenue(List<Sale> sales, int days) {
    final dailyMap = <String, double>{};
    final now = DateTime.now();

    // Initialize all days with 0
    for (int i = days - 1; i >= 0; i--) {
      final date = now.subtract(Duration(days: i));
      final dateKey = _dateKey(date);
      dailyMap[dateKey] = 0.0;
    }

    // Aggregate sales by day
    for (final sale in sales) {
      try {
        final saleDate = AppDateUtils.parseDateTime(sale.timestamp);
        if (saleDate == null) continue;
        final localDate = saleDate.isUtc ? saleDate.toLocal() : saleDate;
        final dateKey = _dateKey(localDate);

        // Only include if within the date range
        final daysAgo = now.difference(localDate).inDays;
        if (daysAgo < days && dailyMap.containsKey(dateKey)) {
          dailyMap[dateKey] = (dailyMap[dateKey] ?? 0.0) + sale.total;
        }
      } catch (e) {
        print('Error aggregating sale daily revenue: $e');
      }
    }

    // Convert to list and sort by date
    final result = dailyMap.entries
        .map(
          (entry) => DailyRevenue(
            date: _parseDate(entry.key),
            revenue: entry.value,
          ),
        )
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    return result;
  }

  /// Create a date key for grouping (YYYY-MM-DD)
  static String _dateKey(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  /// Parse date from key
  static DateTime _parseDate(String key) {
    final parts = key.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  /// Get the most popular payment method
  String get mostPopularPaymentMethod {
    if (revenueByPaymentMethod.isEmpty) return 'N/A';

    return revenueByPaymentMethod.entries
        .reduce((a, b) => a.value > b.value ? a : b)
        .key;
  }

  /// Get today's growth percentage compared to yesterday
  double? getTodayGrowth(DashboardMetrics yesterdayMetrics) {
    if (yesterdayMetrics.totalRevenue == 0) return null;

    final growth = ((totalRevenue - yesterdayMetrics.totalRevenue) /
                   yesterdayMetrics.totalRevenue) * 100;
    return growth;
  }
}

/// Daily revenue data point for charts
class DailyRevenue {
  final DateTime date;
  final double revenue;

  DailyRevenue({
    required this.date,
    required this.revenue,
  });

  /// Format date for display (e.g., "Mon", "Tue")
  String get dayLabel {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[date.weekday - 1];
  }

  /// Format date for display (e.g., "12/15")
  String get dateLabel {
    return '${date.month}/${date.day}';
  }
}
