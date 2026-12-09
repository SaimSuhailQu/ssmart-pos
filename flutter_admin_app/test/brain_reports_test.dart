import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_reports.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

final _dec9 = DateTime(2026, 12, 9);

Sale _sale({
  required double total,
  required String timestamp,
}) {
  return Sale(
    id: '1765000000000',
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

PurchaseOrderModel _po({
  required String vendorName,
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
    totalCost: 100000,
    paidAmount: 0,
    paymentStatus: 'unpaid',
    timestamp: '2026-12-05T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

/// Seven recent days, Dec 3–9, plus two November rows for the
/// last-month coverage test. Dec 7 and Dec 8 carry the locked
/// figures (sale 28,330 and 27,770) — the reports read them, they
/// never move them.
List<BrainReportDay> _recentDays() {
  BrainReportDay row(
    int day, {
    required double sale,
    required double cashIn,
    double vendorPayments = 0,
  }) =>
      BrainReportDay(
        day: DateTime(2026, 12, day),
        totalSale: sale,
        cashIn: cashIn,
        onlineIn: 0,
        cashOut: 0,
        vendorPayments: vendorPayments,
        expenses: 0,
      );
  return [
    row(9, sale: 20000, cashIn: 15000, vendorPayments: 2000),
    row(8, sale: 27770, cashIn: 19980, vendorPayments: 3000),
    row(7, sale: 28330, cashIn: 21950, vendorPayments: 6450),
    row(6, sale: 16990, cashIn: 15450, vendorPayments: 1000),
    row(5, sale: 17870, cashIn: 14000),
    row(4, sale: 20350, cashIn: 18000, vendorPayments: 4000),
    row(3, sale: 12000, cashIn: 10000, vendorPayments: 500),
    const BrainReportDay(
      day: DateTime(2026, 11, 28),
      totalSale: 9000,
      cashIn: 8000,
      onlineIn: 0,
      cashOut: 0,
      vendorPayments: 0,
      expenses: 0,
    ),
    const BrainReportDay(
      day: DateTime(2026, 11, 15),
      totalSale: 11000,
      cashIn: 9000,
      onlineIn: 0,
      cashOut: 0,
      vendorPayments: 0,
      expenses: 0,
    ),
  ];
}

List<PurchaseOrderModel> _orders() => [
      _po(vendorName: 'Falak Naz', payments: [
        {
          'amount': 8520,
          'payment_method': 'Cash',
          'timestamp': '2026-12-05T11:00:00',
        },
        {
          'amount': 5000,
          'payment_method': 'Cash',
          'timestamp': '2026-12-08T11:00:00',
        },
      ]),
      _po(vendorName: 'Lays Distribution', payments: [
        {
          'amount': 7060,
          'payment_method': 'Cash',
          'timestamp': '2026-12-06T11:00:00',
        },
      ]),
      _po(vendorName: 'Laal Traders', payments: [
        {
          'amount': 4000,
          'payment_method': 'Cash',
          'timestamp': '2026-12-04T11:00:00',
        },
        {
          'amount': 2000,
          'payment_method': 'Cash',
          'timestamp': '2026-12-09T11:00:00',
        },
      ]),
    ];

BrainReportsInput _input({
  List<BrainReportDay>? recentDays,
  List<PurchaseOrderModel>? orders,
  DashboardDayTotals? todayTotals,
  DashboardDayTotals? yesterdayTotals,
}) {
  return BrainReportsInput(
    day: _dec9,
    todayTotals: todayTotals,
    yesterdayTotals: yesterdayTotals,
    recentDays: recentDays ?? _recentDays(),
    historyStart: DateTime(2026, 11, 10),
    orders: orders ?? _orders(),
  );
}

DashboardDayTotals _totalsFor(DateTime day, double cashSale) {
  return dashboardDayTotals(
    day: day,
    sales: [
      _sale(
        total: cashSale,
        timestamp:
            '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}T10:00:00',
      ),
    ],
    expenses: const [],
    orders: const [],
    khata: const [],
    closings: const [],
  );
}

void main() {
  group('window ranges', () {
    test('last 7 days is today plus the previous 6', () {
      final r = brainReportWindowRange(BrainReportWindow.last7, _dec9);
      expect(r.start, DateTime(2026, 12, 3));
      expect(r.end, DateTime(2026, 12, 9));
    });

    test('this month is the 1st to today', () {
      final r =
          brainReportWindowRange(BrainReportWindow.thisMonth, _dec9);
      expect(r.start, DateTime(2026, 12, 1));
      expect(r.end, DateTime(2026, 12, 9));
    });

    test('last month is the whole previous calendar month', () {
      final r =
          brainReportWindowRange(BrainReportWindow.lastMonth, _dec9);
      expect(r.start, DateTime(2026, 11, 1));
      expect(r.end, DateTime(2026, 11, 30));
    });
  });

  group('sale windows', () {
    test('last 7 days totals the right sale with the range stated',
        () {
      final report = reportSaleWindow(_input(), BrainReportWindow.last7)!;
      expect(report.total, 143310);
      expect(report.askedStart, DateTime(2026, 12, 3));
      expect(report.askedEnd, DateTime(2026, 12, 9));
      expect(report.isPartial, isFalse);
      expect(report.text, contains('143,310'));
      expect(report.text, contains('3 Dec'));
      expect(report.text, contains('9 Dec'));
    });

    test('this month totals the month to date', () {
      final report =
          reportSaleWindow(_input(), BrainReportWindow.thisMonth)!;
      expect(report.total, 143310);
      expect(report.isPartial, isFalse);
    });

    test('last month is partial and says as far back as it has', () {
      final report =
          reportSaleWindow(_input(), BrainReportWindow.lastMonth)!;
      // Only the November rows the history holds: 15th + 28th.
      expect(report.total, 20000);
      expect(report.isPartial, isTrue);
      expect(report.coveredStart, DateTime(2026, 11, 10));
      expect(report.coveredEnd, DateTime(2026, 11, 30));
      expect(report.text, contains('as far back as I have'));
      expect(report.text, contains('10 Nov'));
    });

    test('no recent days means no report, never a zero', () {
      expect(
        reportSaleWindow(
          _input(recentDays: []),
          BrainReportWindow.last7,
        ),
        isNull,
      );
    });
  });

  group('best day', () {
    test('best day this month names Dec 7 and its sale', () {
      final best = reportBestDay(_input(), BrainReportWindow.thisMonth)!;
      expect(best.day, DateTime(2026, 12, 7));
      expect(best.sale, 28330);
    });

    test('best day last 7 days is Dec 7', () {
      final best = reportBestDay(_input(), BrainReportWindow.last7)!;
      expect(best.day, DateTime(2026, 12, 7));
      expect(best.sale, 28330);
    });

    test('a window with no sales has no best day', () {
      final input = _input(recentDays: [
        const BrainReportDay(
          day: DateTime(2026, 12, 9),
          totalSale: 0,
          cashIn: 0,
          onlineIn: 0,
          cashOut: 0,
          vendorPayments: 0,
          expenses: 0,
        ),
      ]);
      expect(
        reportBestDay(input, BrainReportWindow.last7),
        isNull,
      );
    });
  });

  group('vendor spend', () {
    test('vendor spend last 7 days reads the orders directly', () {
      // Falak 8,520 + 5,000, Lays 7,060, Laal 4,000 + 2,000.
      expect(
        reportVendorSpend(_input(), BrainReportWindow.last7),
        26580,
      );
    });

    test('vendor spend this month is the same window here', () {
      expect(
        reportVendorSpend(_input(), BrainReportWindow.thisMonth),
        26580,
      );
    });

    test('vendor spend with no orders is a real zero', () {
      expect(
        reportVendorSpend(_input(orders: []), BrainReportWindow.last7),
        0,
      );
    });
  });

  group('vendor paid by name', () {
    test('Falak this month totals both payments', () {
      final report = reportVendorPaid(
        _input(),
        ['falak'],
        BrainReportWindow.thisMonth,
      );
      expect(report.vendorName, 'Falak Naz');
      expect(report.total, 13520);
      expect(report.text, contains('Falak Naz'));
      expect(report.text, contains('13,520'));
      expect(report.text, contains('this month'));
    });

    test('a short name matches by substring', () {
      final report = reportVendorPaid(
        _input(),
        ['lays'],
        BrainReportWindow.thisMonth,
      );
      expect(report.vendorName, 'Lays Distribution');
      expect(report.total, 7060);
    });

    test('an unknown vendor says so, never a guessed total', () {
      final report = reportVendorPaid(
        _input(),
        ['unknown', 'vendor'],
        BrainReportWindow.thisMonth,
      );
      expect(report.isUnknown, isTrue);
      expect(report.text, contains('don\'t have a vendor by that name'));
    });

    test('two vendors sharing a name are ambiguous, never guessed',
        () {
      final orders = [
        ..._orders(),
        _po(vendorName: 'Falak Traders', payments: [
          {
            'amount': 1000,
            'payment_method': 'Cash',
            'timestamp': '2026-12-06T11:00:00',
          },
        ]),
      ];
      final report = reportVendorPaid(
        _input(orders: orders),
        ['falak'],
        BrainReportWindow.thisMonth,
      );
      expect(report.isAmbiguous, isTrue);
      expect(report.ambiguousNames, contains('Falak Naz'));
      expect(report.ambiguousNames, contains('Falak Traders'));
      expect(report.text, contains('which one did you mean'));
    });
  });

  group('cash taken', () {
    test('cash taken today reads the day totals', () {
      final input = _input(
        todayTotals: _totalsFor(DateTime(2026, 12, 9), 5000),
      );
      expect(
        reportCashTaken(input, BrainReportWindow.today),
        5000,
      );
    });

    test('cash taken yesterday reads yesterday totals', () {
      final input = _input(
        yesterdayTotals: _totalsFor(DateTime(2026, 12, 8), 19980),
      );
      expect(
        reportCashTaken(input, BrainReportWindow.yesterday),
        19980,
      );
    });

    test('cash taken last 7 days sums the rows', () {
      expect(
        reportCashTaken(_input(), BrainReportWindow.last7),
        114380,
      );
    });

    test('cash taken yesterday with no yesterday totals is null',
        () {
      expect(
        reportCashTaken(_input(), BrainReportWindow.yesterday),
        isNull,
      );
    });

    test('cash taken over a window with no rows is null', () {
      expect(
        reportCashTaken(
          _input(recentDays: []),
          BrainReportWindow.last7,
        ),
        isNull,
      );
    });
  });
}
