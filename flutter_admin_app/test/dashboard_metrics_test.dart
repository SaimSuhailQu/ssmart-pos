import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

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

  group('dayHasNoActivityYet', () {
    DashboardDayTotals dayTotals({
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

    DailyClosingModel zeroClosing() => DailyClosingModel(
          id: 'c0',
          date: '2026-11-28',
          total: 0,
          cashAmount: 0,
          onlineAmount: 0,
          timestamp: '2026-11-28T18:00:00',
        );

    test('empty morning has no activity', () {
      expect(
        dayHasNoActivityYet(totals: dayTotals(), billCount: 0),
        isTrue,
      );
    });

    test('a bill counts as activity', () {
      final t = dayTotals(
        sales: [_sale(total: 1000, paymentMethod: 'Cash')],
      );
      expect(dayHasNoActivityYet(totals: t, billCount: 1), isFalse);
    });

    test('a zero closing record is no closing, so the morning stays neutral',
        () {
      // closingTake: a record with a zero split and a zero total is
      // not a usable closing — the day is treated as unclosed, the
      // same rule closedDays and the closing card use.
      final t = dayTotals(closings: [zeroClosing()]);
      expect(t.totalSale, 0.0);
      expect(t.usedClosingRecord, isFalse);
      expect(dayHasNoActivityYet(totals: t, billCount: 0), isTrue);
    });

    test('a recorded nonzero closing counts as activity', () {
      final t = dayTotals(
        closings: [
          DailyClosingModel(
            id: 'c1',
            date: '2026-11-28',
            total: 500,
            cashAmount: 500,
            onlineAmount: 0,
            timestamp: '2026-11-28T18:00:00',
          ),
        ],
      );
      expect(t.usedClosingRecord, isTrue);
      expect(dayHasNoActivityYet(totals: t, billCount: 0), isFalse);
    });

    test('yesterday-only activity does not count for today', () {
      // The sale is stamped 2026-11-28; asked about the 29th, the
      // same inputs must read as an empty day — no leakage across
      // the midnight boundary.
      final tomorrow = dashboardDayTotals(
        day: DateTime(2026, 11, 29),
        sales: [_sale(total: 1000, paymentMethod: 'Cash')],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
      );
      expect(tomorrow.totalSale, 0.0);
      expect(
        dayHasNoActivityYet(totals: tomorrow, billCount: 0),
        isTrue,
      );
    });
  });

  group('outflow reconciliation line (v2.7.59)', () {
    DashboardDayTotals dayTotals({
      List<Sale> sales = const [],
      List<ExpenseModel> expenses = const [],
      List<PurchaseOrderModel> orders = const [],
      List<KhataCashEntry> khata = const [],
      List<DailyClosingModel> closings = const [],
    }) {
      return dashboardDayTotals(
        day: DateTime(2026, 12, 4),
        sales: sales,
        expenses: expenses,
        orders: orders,
        khata: khata,
        closings: closings,
      );
    }

    Sale khataSale() => Sale(
          id: 's-1',
          subtotal: 14750,
          tax: 0,
          discount: 0,
          total: 14750,
          paymentMethod: 'Khata (Udhaar)',
          amountTendered: 14750,
          changeGiven: 0,
          timestamp: '2026-12-04T12:00:00',
          customerId: 'c1',
          customerName: 'Jamshed Mamu',
        );

    KhataCashEntry wasool() => KhataCashEntry(
          customerId: 'c1',
          key: 'w1',
          type: 'PAYMENT',
          amount: 12900,
          paymentMethod: 'Cash',
          timestamp: '2026-12-04T13:00:00',
        );

    DailyClosingModel closing() => DailyClosingModel(
          id: 'c1',
          date: '2026-12-04',
          total: 18500,
          cashAmount: 18000,
          onlineAmount: 500,
          timestamp: '2026-12-04T21:00:00',
        );

    PurchaseOrderModel po(List<Map<String, dynamic>> payments) =>
        PurchaseOrderModel(
          id: 18,
          vendorId: 34,
          vendorName: 'Test Vendor',
          contactPerson: '',
          phone: '',
          email: '',
          notes: '',
          status: 'open',
          totalCost: 10000,
          paidAmount: 0,
          paymentStatus: 'unpaid',
          timestamp: '2026-12-02T09:00:00',
          items: const [],
          payments: payments,
          orderEntries: const [],
        );

    ExpenseModel expense({
      required double amount,
      required String paymentMethod,
    }) =>
        ExpenseModel(
          id: 1,
          amount: amount,
          description: 'Test expense',
          category: 'General',
          loggedBy: 'Test',
          timestamp: '2026-12-04T11:00:00',
          paymentMethod: paymentMethod,
        );

    test('Dec 4 as recorded: zero cash out reads as 0, online vendor shown',
        () {
      final t = dayTotals(
        sales: [khataSale()],
        khata: [wasool()],
        orders: [
          po([
            {
              'amount': 2000,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-04T15:00:00',
            },
          ]),
        ],
        closings: [closing()],
      );
      expect(t.totalSale, 20350);
      expect(t.accounting.extraCashSales, 5100);
      expect(
        t.outflowReconciliationLine(AppDateUtils.formatAmount),
        'Cash out 0 • Online out 2,000 (vendors 2,000)',
      );
    });

    test("a today's-drawer vendor payment raises cash out and the unbilled figure",
        () {
      final t = dayTotals(
        sales: [khataSale()],
        khata: [wasool()],
        orders: [
          po([
            {
              'amount': 2000,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-04T15:00:00',
            },
            {
              'amount': 5000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-04T16:00:00',
            },
          ]),
        ],
        closings: [closing()],
      );
      // (18,000 + 5,000) - 12,900 = 10,100 unbilled; sale follows.
      expect(t.accounting.extraCashSales, 10100);
      expect(t.totalSale, 25350);
      expect(
        t.outflowReconciliationLine(AppDateUtils.formatAmount),
        'Cash out 5,000 (vendors 5,000) • Online out 2,000 (vendors 2,000)',
      );
    });

    test('a saved-cash payout shows under saved-cash and leaves the sale unchanged',
        () {
      final t = dayTotals(
        sales: [khataSale()],
        khata: [wasool()],
        orders: [
          po([
            {
              'amount': 2000,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-04T15:00:00',
            },
            {
              'amount': 3000,
              'payment_method': 'Cash (Previous Day)',
              'timestamp': '2026-12-04T16:00:00',
            },
          ]),
        ],
        closings: [closing()],
      );
      expect(t.accounting.extraCashSales, 5100);
      expect(t.totalSale, 20350);
      expect(
        t.outflowReconciliationLine(AppDateUtils.formatAmount),
        'Cash out 3,000 (saved-cash 3,000) • Online out 2,000 (vendors 2,000)',
      );
    });

    test('every leg shows where nonzero, and outflows are never sale addends',
        () {
      final t = dayTotals(
        sales: [
          Sale(
            id: 's-2',
            subtotal: 4000,
            tax: 0,
            discount: 0,
            total: 4000,
            paymentMethod: 'Cash',
            amountTendered: 4000,
            changeGiven: 0,
            timestamp: '2026-12-04T10:00:00',
          ),
        ],
        expenses: [
          expense(amount: 500, paymentMethod: 'Cash'),
          expense(amount: 300, paymentMethod: 'Bank Transfer'),
        ],
        khata: [
          KhataCashEntry(
            customerId: 'c2',
            key: 'l1',
            type: 'LOAN',
            amount: 1000,
            paymentMethod: 'Cash',
            timestamp: '2026-12-04T11:00:00',
          ),
        ],
        orders: [
          po([
            {
              'amount': 700,
              'payment_method': 'Cash',
              'timestamp': '2026-12-04T15:00:00',
            },
          ]),
        ],
      );
      // No closing record: the hero is the bills alone.
      expect(t.totalSale, 4000);
      expect(
        t.outflowReconciliationLine(AppDateUtils.formatAmount),
        'Cash out 2,200 (vendors 700 + expenses 500 + udhaar out 1,000) • '
        'Online out 300 (expenses 300)',
      );
    });
  });
}
