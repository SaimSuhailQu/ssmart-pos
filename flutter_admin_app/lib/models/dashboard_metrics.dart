import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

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

/// The Daily Closing card's Cash/Online row values.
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
