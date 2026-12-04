import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

/// Regression test (Phase 1): the LAST 7 DAYS chart consumes the
/// EXACT same unified day engine as the hero card
/// ([dashboardDayTotals] → [DayAccounting.totalSale]), including the
/// unbilled sales recovered from a Daily Closing count. The old
/// sales-only summation ([DashboardMetrics.fromSales]) barred such a
/// day at its recorded bills only, so the chart total disagreed with
/// the hero on any week with an unbilled closing.
///
/// Fixture week ending Thu 2026-12-03: Dec 2 has Rs. 8,000 of
/// recorded cash bills but a Rs. 12,000 counted closing — Rs. 4,000
/// of unbilled cash sales — and Dec 3 has Rs. 5,000 of cash bills.
Sale _sale({
  double total = 1000,
  String paymentMethod = 'Cash',
  String timestamp = '2026-12-02T10:00:00',
}) {
  return Sale(
    id: '1764000000000',
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    payments: null,
  );
}

DailyClosingModel _closing({
  required double cash,
  required double online,
  String date = '2026-12-02',
}) {
  return DailyClosingModel(
    id: 'c1',
    date: date,
    total: cash + online,
    cashAmount: cash,
    onlineAmount: online,
    timestamp: '${date}T21:00:00',
  );
}

void main() {
  final now = DateTime(2026, 12, 3, 12);
  final sales = [
    _sale(total: 8000, timestamp: '2026-12-02T10:00:00'),
    _sale(total: 5000, timestamp: '2026-12-03T10:00:00'),
  ];
  final closings = [_closing(cash: 12000, online: 0)];

  List<DailyRevenue> chartRows() => weeklyChartRevenue(
        now: now,
        sales: sales,
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: closings,
      );

  group('weeklyChartRevenue uses the unified hero engine', () {
    test('one row per day, oldest first, today last', () {
      final rows = chartRows();
      expect(rows.length, 7);
      expect(rows.first.date, DateTime(2026, 11, 27));
      expect(rows.last.date, DateTime(2026, 12, 3));
    });

    test('every row equals dashboardDayTotals totalSale for its day', () {
      final rows = chartRows();
      for (final row in rows) {
        final heroEngineTotal = dashboardDayTotals(
          day: row.date,
          sales: sales,
          expenses: const [],
          orders: const [],
          khata: const [],
          closings: closings,
        ).totalSale;
        expect(row.revenue, heroEngineTotal);
      }
    });

    test('a day with an unbilled closing bars at its full unified total', () {
      final rows = chartRows();
      final dec2 = rows.firstWhere((r) => r.date == DateTime(2026, 12, 2));
      // Recorded bills Rs. 8,000 + unbilled Rs. 4,000 from the count.
      expect(dec2.revenue, 12000);
    });

    test('chart total includes the unbilled sales; recorded bills do not', () {
      final rows = chartRows();
      final chartTotal = rows.fold<double>(0, (s, r) => s + r.revenue);
      expect(chartTotal, 17000);
      final recordedTotal = sales.fold<double>(0, (s, sale) => s + sale.total);
      expect(recordedTotal, 13000);
      expect(chartTotal, isNot(recordedTotal));
    });

    test('empty days still get a zero row', () {
      final rows = chartRows();
      final nov28 = rows.firstWhere((r) => r.date == DateTime(2026, 11, 28));
      expect(nov28.revenue, 0);
    });
  });

  group('weekSummaryLine states the same unified total', () {
    test('states the chart total, unbilled closing included', () {
      final line = weekSummaryLine(sales, now, closings: closings);
      expect(line, 'In the last 7 days you sold Rs. 17,000.');
      expect(
        line,
        contains(
          AppDateUtils.formatCurrency(
            chartRows().fold<double>(0, (s, r) => s + r.revenue),
          ),
        ),
      );
    });

    test('compares against the previous 7 days on the same engine', () {
      final withPrevWeek = [
        ...sales,
        _sale(total: 5000, timestamp: '2026-11-25T10:00:00'),
      ];
      final line = weekSummaryLine(withPrevWeek, now, closings: closings);
      expect(
        line,
        'In the last 7 days you sold Rs. 17,000, '
        'Rs. 12,000 more than the 7 days before.',
      );
    });
  });
}
