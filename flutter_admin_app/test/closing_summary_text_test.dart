import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_closings_screen.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

Sale _creditSale(double total, String timestamp) {
  return Sale(
    id: 's-$timestamp',
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: 'Khata (Udhaar)',
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    customerId: 'c1',
    customerName: 'Jamshed Mamu',
  );
}

Sale _cashSale(double total, String timestamp) {
  return Sale(
    id: 's-$timestamp',
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: 'Cash',
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
  );
}

DailyClosingModel _closing({
  required double cash,
  required double online,
  String date = '2026-12-04',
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

PurchaseOrderModel _po(List<Map<String, dynamic>> payments) {
  return PurchaseOrderModel(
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
    timestamp: '2026-12-04T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

DashboardDayTotals _dec4Totals() {
  return dashboardDayTotals(
    day: DateTime(2026, 12, 4),
    sales: [_creditSale(14750, '2026-12-04T12:00:00')],
    expenses: const [],
    orders: [
      _po([
        {
          'amount': 2000,
          'payment_method': 'Bank Transfer',
          'timestamp': '2026-12-04T15:00:00',
        },
      ]),
    ],
    khata: [
      // Recorded khata wasool: without it the whole 18,000 counted
      // take would (correctly) read as unbilled sales.
      KhataCashEntry(
        customerId: 'c1',
        key: 'w1',
        type: 'PAYMENT',
        amount: 12900,
        paymentMethod: 'Cash',
        timestamp: '2026-12-04T13:00:00',
      ),
    ],
    closings: [_closing(cash: 18000, online: 500)],
  );
}

void main() {
  group('closingSummaryText', () {
    test('Dec 4: unified sale headline plus counted closing and till', () {
      final totals = _dec4Totals();
      expect(totals.totalSale, 20350);
      // The wasool-free Dec 4: the closing count alone recovers the
      // unbilled sales; the headline is the unified figure.
      final text = closingSummaryText(
        date: DateTime(2026, 12, 4),
        totals: totals,
        countedCash: 18000,
        countedOnline: 500,
      );
      expect(text, contains('Rs. 20,350'));
      expect(text, contains('Rs. 18,500'));
      expect(text, contains('Cash in Drawer Rs. 18,000'));
      expect(text, contains('Online / Bank Rs. 500'));
      expect(text, contains('Till check cash: balanced'));
      expect(text, contains('Till check online: balanced'));
      expect(text, contains('4/12/2026'));
    });

    test('shortage day names the shortfall on the right channel', () {
      final totals = dashboardDayTotals(
        day: DateTime(2026, 12, 3),
        sales: [_cashSale(5000, '2026-12-03T10:00:00')],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: [_closing(cash: 3000, online: 0, date: '2026-12-03')],
      );
      final text = closingSummaryText(
        date: DateTime(2026, 12, 3),
        totals: totals,
        countedCash: 3000,
        countedOnline: 0,
      );
      expect(text, contains('Till check cash: short Rs. 2,000'));
    });

    test('notes are included when present', () {
      final text = closingSummaryText(
        date: DateTime(2026, 12, 4),
        totals: _dec4Totals(),
        countedCash: 18000,
        countedOnline: 500,
        notes: 'Counted twice',
      );
      expect(text, contains('Counted twice'));
    });
  });

  group('inflowReconciliationLine', () {
    String line(DashboardDayTotals t) =>
        t.inflowReconciliationLine((v) => v.toStringAsFixed(0));

    test('Dec 4: older wasool is previous cash, not today\'s cash in', () {
      final totals = dashboardDayTotals(
        day: DateTime(2026, 12, 4),
        sales: [_creditSale(14750, '2026-12-04T12:00:00')],
        expenses: const [],
        orders: [
          _po([
            {
              'amount': 2000,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-04T15:00:00',
            },
          ]),
        ],
        khata: [
          // Recorded khata wasool: the 12,900 the history row hid.
          // It is older credit, so it counts in previous cash
          // (v2.7.113) — the cash-in line is the unbilled 5,100 only.
          KhataCashEntry(
            customerId: 'c1',
            key: 'w1',
            type: 'PAYMENT',
            amount: 12900,
            paymentMethod: 'Cash',
            timestamp: '2026-12-04T13:00:00',
          ),
        ],
        closings: [_closing(cash: 18000, online: 500)],
      );
      expect(totals.totalSale, 20350);
      expect(
        line(totals),
        'Cash in 5100 (unbilled 5100) • '
        'Online in 500 (unbilled 500)',
      );
    });

    test('unclosed day reconciles from recorded figures only', () {
      final totals = dashboardDayTotals(
        day: DateTime(2026, 12, 3),
        sales: [_cashSale(3000, '2026-12-03T10:00:00')],
        expenses: const [],
        orders: const [],
        khata: [
          KhataCashEntry(
            customerId: 'c1',
            key: 'w1',
            type: 'PAYMENT',
            amount: 700,
            paymentMethod: 'Cash',
            timestamp: '2026-12-03T13:00:00',
          ),
        ],
        closings: const [],
      );
      // The 700 Wasool is older credit: previous cash (v2.7.113),
      // so today's cash in is the 3,000 bills only.
      expect(
        line(totals),
        'Cash in 3000 (bills 3000) • Online in 0',
      );
    });

    test('zero-wasool closed day renders cleanly', () {
      final totals = dashboardDayTotals(
        day: DateTime(2026, 12, 3),
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: [_closing(cash: 5100, online: 0, date: '2026-12-03')],
      );
      expect(
        line(totals),
        'Cash in 5100 (unbilled 5100) • Online in 0',
      );
    });
  });
}
