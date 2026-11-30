import 'package:flutter_test/flutter_test.dart';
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
}
