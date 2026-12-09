import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/brain/brain_anomaly_alerts.dart';
import 'package:ssmart_pos_admin/core/brain/brain_self_check.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

final _dec9 = DateTime(2026, 12, 9);

/// The usual week behind the day: seven days around Rs. 20,000 sale
/// and Rs. 5,000 out — the pattern the off-pattern rules compare
/// against.
const _usualSales = [20000.0, 19000.0, 21000.0, 20000.0, 22000.0, 18000.0, 20000.0];
const _usualOuts = [5000.0, 4500.0, 5500.0, 5000.0, 6000.0, 4000.0, 5000.0];

PurchaseOrderModel _po({
  required String vendorName,
  required double totalCost,
  required double paidAmount,
  required List<Map<String, dynamic>> payments,
}) {
  return PurchaseOrderModel(
    id: 18,
    vendorId: 34,
    vendorName: vendorName,
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: 'open',
    totalCost: totalCost,
    paidAmount: paidAmount,
    paymentStatus: 'unpaid',
    timestamp: '2026-12-09T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

BrainAnomalyAlertsInput _input({
  bool hasClosing = true,
  double displayedSale = 20000,
  double displayedCashOut = 5000,
  double? expectedTillCash,
  double? countedDrawer,
  double? appPile,
  double? countedPile,
  List<double> recentSales = _usualSales,
  List<double> recentCashOuts = _usualOuts,
  List<PurchaseOrderModel> orders = const [],
}) {
  return BrainAnomalyAlertsInput(
    day: _dec9,
    hasClosing: hasClosing,
    displayedSale: displayedSale,
    displayedCashOut: displayedCashOut,
    expectedTillCash: expectedTillCash,
    countedDrawer: countedDrawer,
    appPile: appPile,
    countedPile: countedPile,
    recentSales: recentSales,
    recentCashOuts: recentCashOuts,
    orders: orders,
  );
}

void main() {
  group('drawer gap', () {
    test('a gap above Rs. 500 is flagged with both figures named', () {
      // The Dec 5 shape: the books said 34,460, the count was 28,500.
      final found = brainAnomalyAlerts(_input(
        expectedTillCash: 34460,
        countedDrawer: 28500,
      ));
      expect(found, hasLength(1));
      final flag = found.single;
      expect(flag.severity, BrainAnomalySeverity.red);
      expect(flag.title, contains('5,960'));
      expect(flag.detail, contains('34,460'));
      expect(flag.detail, contains('28,500'));
      expect(flag.question, 'Is the cash right?');
    });

    test('a small gap stays silent', () {
      final found = brainAnomalyAlerts(_input(
        expectedTillCash: 20000,
        countedDrawer: 19900,
      ));
      expect(found, isEmpty);
    });

    test('an overage is not an anomaly — it is the unbilled sale', () {
      // The Dec 8 shape: the drawer holds far more than the bills
      // say, because the day sold 19,980 cash without bills. That
      // is the day model's unbilled sale, not missing money.
      final found = brainAnomalyAlerts(_input(
        expectedTillCash: 0,
        countedDrawer: 19980,
      ));
      expect(found, isEmpty);
    });

    test('no count means no gap flag', () {
      final found = brainAnomalyAlerts(_input());
      expect(found, isEmpty);
    });
  });

  group('pile gap', () {
    test('a pile gap above Rs. 500 is flagged with both figures named', () {
      // The Dec 7 shape: the app said 4,490, the count was 6,000.
      final found = brainAnomalyAlerts(_input(
        appPile: 4490,
        countedPile: 6000,
      ));
      expect(found, hasLength(1));
      final flag = found.single;
      expect(flag.severity, BrainAnomalySeverity.red);
      expect(flag.title, contains('1,510'));
      expect(flag.detail, contains('4,490'));
      expect(flag.detail, contains('6,000'));
      expect(flag.question, 'How big is the pile?');
    });

    test('a small pile gap stays silent', () {
      final found = brainAnomalyAlerts(_input(
        appPile: 4490,
        countedPile: 4590,
      ));
      expect(found, isEmpty);
    });

    test('an uncounted pile means no pile flag', () {
      final found = brainAnomalyAlerts(_input(appPile: 4490));
      expect(found, isEmpty);
    });
  });

  group('sale off-pattern', () {
    test('a sale more than double the usual is flagged', () {
      final found = brainAnomalyAlerts(_input(displayedSale: 60000));
      expect(found, hasLength(1));
      expect(found.single.severity, BrainAnomalySeverity.amber);
      expect(found.single.title, contains('above the usual'));
      expect(found.single.detail, contains('60,000'));
      expect(found.single.detail, contains('20,000'));
    });

    test('a sale less than half the usual is flagged', () {
      final found = brainAnomalyAlerts(_input(displayedSale: 5000));
      expect(found, hasLength(1));
      expect(found.single.severity, BrainAnomalySeverity.amber);
      expect(found.single.title, contains('below the usual'));
    });

    test('a sale inside the pattern stays silent', () {
      final found = brainAnomalyAlerts(_input(displayedSale: 22000));
      expect(found, isEmpty);
    });

    test('pattern rules need at least 3 prior days', () {
      final found = brainAnomalyAlerts(_input(
        displayedSale: 60000,
        recentSales: [20000.0, 19000.0],
      ));
      expect(found, isEmpty);
    });

    test('pattern rules run only on closed days', () {
      final found = brainAnomalyAlerts(_input(
        hasClosing: false,
        displayedSale: 60000,
      ));
      expect(found, isEmpty);
    });
  });

  group('payout off-pattern', () {
    test('a payout far above the usual is flagged', () {
      final found = brainAnomalyAlerts(_input(displayedCashOut: 20000));
      expect(found, hasLength(1));
      expect(found.single.severity, BrainAnomalySeverity.amber);
      expect(found.single.title, contains('payouts'));
      expect(found.single.detail, contains('20,000'));
      expect(found.single.detail, contains('5,000'));
    });

    test('a payout above the ratio but below the excess stays silent', () {
      // 7,000 is more than double a 3,000 median, but only 4,000
      // above it — below the Rs. 5,000 excess, so a lumpy vendor
      // payment does not flag.
      final found = brainAnomalyAlerts(_input(
        displayedCashOut: 7000,
        recentCashOuts: [3000.0, 3000.0, 3000.0],
      ));
      expect(found, isEmpty);
    });

    test('a payout inside the pattern stays silent', () {
      final found = brainAnomalyAlerts(_input(displayedCashOut: 5500));
      expect(found, isEmpty);
    });
  });

  group('vendor overpayment', () {
    test('an overpaid vendor payment is flagged', () {
      final found = brainAnomalyAlerts(_input(orders: [
        _po(
          vendorName: 'Test Vendor',
          totalCost: 10000,
          paidAmount: 12000,
          payments: [
            {
              'amount': 12000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-09T11:00:00',
            },
          ],
        ),
      ]));
      expect(found, hasLength(1));
      final flag = found.single;
      expect(flag.severity, BrainAnomalySeverity.red);
      expect(flag.title, contains('Test Vendor'));
      expect(flag.title, contains('2,000'));
      expect(flag.detail, contains('12,000'));
      expect(flag.detail, contains('10,000'));
    });

    test('a paid-in-full order is not an overpayment', () {
      final found = brainAnomalyAlerts(_input(orders: [
        _po(
          vendorName: 'Test Vendor',
          totalCost: 10000,
          paidAmount: 10000,
          payments: [
            {
              'amount': 10000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-09T11:00:00',
            },
          ],
        ),
      ]));
      expect(found, isEmpty);
    });

    test('an overpayment with no recent payment stays silent', () {
      final found = brainAnomalyAlerts(_input(orders: [
        _po(
          vendorName: 'Test Vendor',
          totalCost: 10000,
          paidAmount: 12000,
          payments: [
            {
              'amount': 12000,
              'payment_method': 'Cash',
              'timestamp': '2026-11-09T11:00:00',
            },
          ],
        ),
      ]));
      expect(found, isEmpty);
    });

    test('overpayment flags are capped at 3, worst first', () {
      Map<String, dynamic> payment() => {
            'amount': 1000,
            'payment_method': 'Cash',
            'timestamp': '2026-12-09T11:00:00',
          };
      final found = brainAnomalyAlerts(_input(orders: [
        _po(vendorName: 'Small', totalCost: 10000, paidAmount: 11000, payments: [payment()]),
        _po(vendorName: 'Biggest', totalCost: 10000, paidAmount: 15000, payments: [payment()]),
        _po(vendorName: 'Middle', totalCost: 10000, paidAmount: 13000, payments: [payment()]),
        _po(vendorName: 'Tiny', totalCost: 10000, paidAmount: 10500, payments: [payment()]),
      ]));
      expect(found, hasLength(3));
      expect(found[0].title, contains('Biggest'));
      expect(found[1].title, contains('Middle'));
      expect(found[2].title, contains('Small'));
    });
  });

  group('whole days', () {
    test('a normal day stays silent', () {
      expect(brainAnomalyAlerts(_input()), isEmpty);
    });

    test('a reconciled day stays silent', () {
      // Counted exactly what the books said, pile matches, sale and
      // payouts inside the pattern — nothing to flag.
      final found = brainAnomalyAlerts(_input(
        expectedTillCash: 20000,
        countedDrawer: 20000,
        appPile: 4490,
        countedPile: 4490,
      ));
      expect(found, isEmpty);
    });

    test('Dec 7 locked figures stay silent', () {
      // Dec 7: sale 28,330, closing 16,810 — a normal day by the
      // pattern rules, and no count gap is seeded here.
      final found = brainAnomalyAlerts(_input(
        displayedSale: 28330,
        displayedCashOut: 15450,
        recentSales: [16990.0, 17870.0, 20350.0, 28330.0, 20000.0],
        recentCashOuts: [12000.0, 15000.0, 11000.0, 13000.0, 14000.0],
      ));
      expect(found, isEmpty);
    });
  });

  group('flags', () {
    test('anomalies reach brainFlags after the self-check flag', () {
      final totals = dashboardDayTotals(
        day: _dec9,
        sales: [
          Sale(
            id: '1',
            subtotal: 20000,
            tax: 0,
            discount: 0,
            total: 20000,
            paymentMethod: 'Cash',
            amountTendered: 20000,
            changeGiven: 0,
            timestamp: '2026-12-09T10:00:00',
          ),
        ],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
      );
      final anomaly = brainAnomalyAlerts(_input(
        displayedSale: 60000,
      )).single;
      final data = BrainDayData(
        day: _dec9,
        totals: totals,
        closingCashBalance: 20000,
        khata: const [],
        selfCheck: const BrainSelfCheckResult([
          BrainSelfCheckMismatch(
            figure: 'sale',
            displayed: 20000,
            recomputed: 21000,
          ),
        ]),
        anomalies: [anomaly],
      );
      final flags = brainFlags(data);
      expect(flags.length, greaterThanOrEqualTo(2));
      expect(flags[0].title, contains('disagrees with the screen'));
      expect(flags[1].title, contains('above the usual'));
    });

    test('no anomalies means no anomaly flags', () {
      final totals = dashboardDayTotals(
        day: _dec9,
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
      );
      final data = BrainDayData(
        day: _dec9,
        totals: totals,
        closingCashBalance: null,
        khata: const [],
      );
      expect(brainFlags(data), isEmpty);
    });
  });
}
