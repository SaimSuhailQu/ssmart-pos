import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

Sale _sale({
  double total = 1000,
  String paymentMethod = 'Cash',
  List<PaymentDetail>? payments,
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
    timestamp: '2026-11-28T10:00:00',
    payments: payments,
  );
}

void main() {
  group('DashboardMetrics.fromSales payment attribution', () {
    test('split payments attribute each leg to its own method', () {
      final metrics = DashboardMetrics.fromSales([
        _sale(
          total: 1000,
          paymentMethod: 'Split',
          payments: [
            PaymentDetail(method: 'Cash', amount: 600),
            PaymentDetail(method: 'Online / Bank', amount: 400),
          ],
        ),
      ]);
      expect(metrics.revenueByPaymentMethod['Cash'], 600.0);
      expect(metrics.revenueByPaymentMethod['Online / Bank'], 400.0);
      expect(metrics.revenueByPaymentMethod.containsKey('Split'), isFalse);
      expect(metrics.totalRevenue, 1000.0);
    });

    test('sales without payment lines fall back to paymentMethod', () {
      final metrics = DashboardMetrics.fromSales([
        _sale(total: 500, paymentMethod: 'JazzCash'),
        _sale(total: 250, paymentMethod: ''),
      ]);
      expect(metrics.revenueByPaymentMethod['JazzCash'], 500.0);
      expect(metrics.revenueByPaymentMethod['Cash'], 250.0);
    });

    test('empty payment list falls back to paymentMethod', () {
      final metrics = DashboardMetrics.fromSales([
        _sale(total: 700, paymentMethod: 'Card', payments: []),
      ]);
      expect(metrics.revenueByPaymentMethod['Card'], 700.0);
    });
  });

  group('payment bucket predicates (Copy Note and card rows share them)', () {
    test('cash bucket: cash spellings only', () {
      final map = <String, double>{
        'Cash': 100.0,
        'Cash (Tomorrow)': 50.0,
        'CASH': 25.0,
        'Online / Bank': 400.0,
        'Khata (Udhaar)': 6510.0,
      };
      expect(cashBucketRevenue(map), 175.0);
      expect(onlineBucketRevenue(map), 400.0);
      expect(khataBucketRevenue(map), 6510.0);
    });

    test('online bucket: online, bank, card, jazz, easy', () {
      final map = <String, double>{
        'Online / Bank': 400.0,
        'JazzCash': 100.0,
        'EasyPaisa': 50.0,
        'Card': 200.0,
        'Bank Transfer': 300.0,
        'Cash': 100.0,
      };
      expect(onlineBucketRevenue(map), 1050.0);
      // 'JazzCash' contains 'cash', so it lands in the cash bucket too:
      // the long-standing Copy Note behavior, preserved deliberately.
      expect(cashBucketRevenue(map), 200.0);
      expect(khataBucketRevenue(map), 0.0);
    });

    test('khata bucket: khata and credit markers', () {
      final map = <String, double>{
        'Khata (Udhaar)': 6510.0,
        'Store Credit': 200.0,
        'Cash': 100.0,
      };
      expect(khataBucketRevenue(map), 6710.0);
    });

    test('unmatched methods land in no bucket; empty map is all zeros', () {
      final map = <String, double>{'Cheque': 500.0};
      expect(cashBucketRevenue(map), 0.0);
      expect(onlineBucketRevenue(map), 0.0);
      expect(khataBucketRevenue(map), 0.0);
      expect(cashBucketRevenue({}), 0.0);
      expect(onlineBucketRevenue({}), 0.0);
      expect(khataBucketRevenue({}), 0.0);
    });

    test('Dec 1 shape: all-khata day buckets to khata only', () {
      final metrics = DashboardMetrics.fromSales([
        _sale(total: 6510, paymentMethod: 'Khata (Udhaar)'),
      ]);
      final map = metrics.revenueByPaymentMethod;
      expect(cashBucketRevenue(map), 0.0);
      expect(onlineBucketRevenue(map), 0.0);
      expect(khataBucketRevenue(map), 6510.0);
    });

    test('mixed day with split legs buckets each leg once', () {
      final metrics = DashboardMetrics.fromSales([
        _sale(
          total: 1000,
          paymentMethod: 'Split',
          payments: [
            PaymentDetail(method: 'Cash', amount: 600),
            PaymentDetail(method: 'Card', amount: 400),
          ],
        ),
        _sale(total: 2000, paymentMethod: 'Khata (Udhaar)'),
        _sale(total: 500, paymentMethod: 'JazzCash'),
      ]);
      final map = metrics.revenueByPaymentMethod;
      // Cash leg 600 + JazzCash 500 ('jazzcash' contains 'cash').
      expect(cashBucketRevenue(map), 1100.0);
      expect(onlineBucketRevenue(map), 900.0);
      expect(khataBucketRevenue(map), 2000.0);
      expect(metrics.totalRevenue, 3500.0);
    });
  });

  group('DashboardDayTotals card figures (v2.7.44 unified model)', () {
    DailyClosingModel closing({double cash = 0, double online = 0}) {
      return DailyClosingModel(
        id: '1',
        date: '2026-11-28',
        total: cash + online,
        cashAmount: cash,
        onlineAmount: online,
        timestamp: '2026-11-28T22:00:00',
      );
    }

    DashboardDayTotals totals({
      List<Sale> sales = const [],
      List<DailyClosingModel> closings = const [],
    }) {
      return dashboardDayTotals(
        day: DateTime(2026, 11, 28),
        sales: sales,
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: closings,
      );
    }

    test('Dec 1 proof case: cards show effective in from the closing take', () {
      final t = totals(
        sales: [_sale(total: 6510, paymentMethod: 'Khata (Udhaar)')],
        closings: [closing(cash: 13600, online: 700)],
      );
      // Cash take 13600 with no cash bills/wasool: all unbilled.
      // Online take 700 likewise. Udhaar 6510 is of-which.
      expect(t.totalOffline, 13600.0);
      expect(t.totalOnline, 700.0);
      expect(t.totalSale, 20810.0);
      expect(t.usedClosingRecord, isTrue);
    });

    test('no closing: cards show recorded bills only', () {
      final t = totals(
        sales: [
          _sale(total: 100, paymentMethod: 'Cash'),
          _sale(total: 50, paymentMethod: 'JazzCash'),
        ],
      );
      expect(t.totalOffline, 100.0);
      expect(t.totalOnline, 50.0);
      expect(t.totalSale, 150.0);
      expect(t.usedClosingRecord, isFalse);
    });

    test('empty day shows 0/0', () {
      final t = totals();
      expect(t.totalOffline, 0.0);
      expect(t.totalOnline, 0.0);
      expect(t.totalSale, 0.0);
    });
  });
}
