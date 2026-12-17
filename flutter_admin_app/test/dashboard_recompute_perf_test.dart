import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

// v2.7.209 golden tests: the day-bucketed DashboardDayTotalsCache and
// the shared-callback paths in weeklyChartRevenue / weekSummaryLine /
// totalSaleHistory must produce byte-identical figures to the old
// full-list computation, on a fixture exercising every money leg.
// A cache that can serve stale or shifted figures is worse than slow.

Sale _sale({
  required String id,
  double total = 1000,
  String paymentMethod = 'Cash',
  String? customerId,
  List<PaymentDetail>? payments,
  required String timestamp,
}) {
  return Sale(
    id: id,
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
    customerId: customerId,
    payments: payments,
  );
}

ExpenseModel _expense({
  required int id,
  double amount = 500,
  String paymentMethod = 'Cash',
  required String timestamp,
}) {
  return ExpenseModel(
    id: id,
    amount: amount,
    description: 'Expense $id',
    category: 'General',
    loggedBy: 'Test',
    timestamp: timestamp,
    paymentMethod: paymentMethod,
  );
}

PurchaseOrderModel _po({
  required int id,
  required List<Map<String, dynamic>> payments,
}) {
  return PurchaseOrderModel(
    id: id,
    vendorId: id,
    vendorName: 'Vendor $id',
    contactPerson: '',
    phone: '',
    email: '',
    notes: '',
    status: 'open',
    totalCost: 10000,
    paidAmount: 0,
    paymentStatus: 'unpaid',
    timestamp: '2026-12-01T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

KhataCashEntry _khata({
  required String key,
  required String type,
  required String paymentMethod,
  double amount = 800,
  String customerId = '1',
  dynamic saleId,
  required String timestamp,
  String? wasoolFor,
}) {
  return KhataCashEntry(
    customerId: customerId,
    key: key,
    type: type,
    amount: amount,
    paymentMethod: paymentMethod,
    timestamp: timestamp,
    saleId: saleId,
    wasoolFor: wasoolFor,
  );
}

DailyClosingModel _closing({
  required String date,
  required double cash,
  required double online,
}) {
  return DailyClosingModel(
    id: 'c-$date',
    date: date,
    total: cash + online,
    cashAmount: cash,
    onlineAmount: online,
    timestamp: '${date}T21:00:00',
  );
}

class _Fixture {
  final sales = <Sale>[
    _sale(id: 's1', total: 1200, timestamp: '2026-12-15T10:00:00'),
    _sale(
      id: 's2',
      total: 2000,
      paymentMethod: 'Khata (Udhaar)',
      customerId: '1',
      timestamp: '2026-12-15T11:00:00',
    ),
    _sale(
      id: 's3',
      total: 700,
      paymentMethod: 'Bank Transfer',
      timestamp: '2026-12-16T10:00:00',
    ),
    _sale(id: 's4', total: 910, timestamp: '2026-12-17T09:00:00'),
    _sale(
      id: 's5',
      total: 3130,
      paymentMethod: 'Khata (Udhaar)',
      customerId: '2',
      timestamp: '2026-12-17T12:00:00',
    ),
    // Outside every window below; must never leak into a day.
    _sale(id: 's-old', total: 9999, timestamp: '2026-11-20T10:00:00'),
    // Unparseable timestamp: excluded by both paths.
    _sale(id: 's-bad', total: 555, timestamp: 'not-a-date'),
  ];
  final expenses = <ExpenseModel>[
    _expense(id: 1, amount: 300, timestamp: '2026-12-15T12:00:00'),
    _expense(
      id: 2,
      amount: 450,
      paymentMethod: 'JazzCash',
      timestamp: '2026-12-16T12:00:00',
    ),
    _expense(
      id: 3,
      amount: 200,
      paymentMethod: 'Cash (Previous Day)',
      timestamp: '2026-12-17T12:00:00',
    ),
  ];
  final orders = <PurchaseOrderModel>[
    _po(id: 14, payments: [
      {
        'amount': 3010,
        'payment_method': 'Cash (Previous Day)',
        'timestamp': '2026-12-16T21:07:49',
      },
      {
        'amount': 1800,
        'payment_method': 'Cash',
        'timestamp': '2026-12-15T23:37:25',
      },
      {
        'amount': 100,
        'payment_method': 'Visa',
        'timestamp': '2026-12-17T10:00:00',
      },
    ]),
    _po(id: 15, payments: [
      {
        'amount': 2250,
        'payment_method': 'Bank Transfer',
        'timestamp': '2026-12-17T11:00:00',
      },
    ]),
  ];
  final khata = <KhataCashEntry>[
    _khata(
      key: 'khata_sale_s2_1',
      type: 'LOAN',
      paymentMethod: 'Khata (Udhaar)',
      amount: 2000,
      saleId: 's2',
      timestamp: '2026-12-15T11:00:00',
    ),
    _khata(
      key: 'k-manual-loan',
      type: 'LOAN',
      paymentMethod: 'Cash',
      amount: 500,
      customerId: '3',
      timestamp: '2026-12-16T13:00:00',
    ),
    _khata(
      key: 'k-legacy-wasool',
      type: 'PAYMENT',
      paymentMethod: 'Cash',
      amount: 500,
      customerId: '3',
      timestamp: '2026-12-16T18:00:00',
    ),
    _khata(
      key: 'k-wasool-older',
      type: 'PAYMENT',
      paymentMethod: 'Cash',
      amount: 1110,
      customerId: '4',
      timestamp: '2026-12-16T19:00:00',
      wasoolFor: 'older',
    ),
    _khata(
      key: 'k-wasool-today',
      type: 'PAYMENT',
      paymentMethod: 'Cash',
      amount: 60,
      customerId: '5',
      timestamp: '2026-12-17T20:00:00',
      wasoolFor: 'today',
    ),
    _khata(
      key: 'k-saved-loan',
      type: 'LOAN',
      paymentMethod: 'Cash (Previous Day)',
      amount: 8000,
      customerId: '6',
      timestamp: '2026-12-17T15:00:00',
    ),
    _khata(
      key: 'khata_sale_s5_1',
      type: 'LOAN',
      paymentMethod: 'Khata (Udhaar)',
      amount: 3130,
      customerId: '2',
      saleId: 's5',
      timestamp: '2026-12-17T12:00:00',
    ),
  ];
  final closings = <DailyClosingModel>[
    _closing(date: '2026-12-15', cash: 14440, online: 0),
    _closing(date: '2026-12-16', cash: 20500, online: 330),
  ];
  final movements = <CashMovement>[
    const CashMovement(
      id: 'm1',
      kind: CashMovementKind.deposit,
      sourcePool: 'cash',
      amount: 3000,
      note: '',
      timestamp: '2026-12-16T14:00:00',
    ),
  ];
  final adjustments = <DailyCashAdjustment>[
    const DailyCashAdjustment(
      id: 'a1',
      amount: 1200,
      reason: 'Correction',
      timestamp: '2026-12-16T12:00:00',
    ),
  ];

  DashboardDayTotalsCache cache() => DashboardDayTotalsCache(
        sales: sales,
        expenses: expenses,
        orders: orders,
        khata: khata,
        closings: closings,
        movements: movements,
        adjustments: adjustments,
      );

  DashboardDayTotals direct(
    DateTime day, {
    double openingCash = 0,
    double openingOnline = 0,
  }) =>
      dashboardDayTotals(
        day: day,
        sales: sales,
        expenses: expenses,
        orders: orders,
        khata: khata,
        closings: closings,
        movements: movements,
        adjustments: adjustments,
        openingCash: openingCash,
        openingOnline: openingOnline,
      );
}

void _expectSameTotals(DashboardDayTotals a, DashboardDayTotals b) {
  expect(a.totalSale, b.totalSale);
  expect(a.accounting.recordedBills, b.accounting.recordedBills);
  expect(a.accounting.cashBills, b.accounting.cashBills);
  expect(a.accounting.onlineBills, b.accounting.onlineBills);
  expect(a.accounting.udhaarBills, b.accounting.udhaarBills);
  expect(a.accounting.extraCashSales, b.accounting.extraCashSales);
  expect(a.accounting.extraOnlineSales, b.accounting.extraOnlineSales);
  expect(a.accounting.effectiveCashIn, b.accounting.effectiveCashIn);
  expect(a.accounting.effectiveOnlineIn, b.accounting.effectiveOnlineIn);
  expect(a.accounting.todayCashOut, b.accounting.todayCashOut);
  expect(a.accounting.savedCashOut, b.accounting.savedCashOut);
  expect(a.accounting.onlineOut, b.accounting.onlineOut);
  expect(a.accounting.cashOut, b.accounting.cashOut);
  expect(a.accounting.khataWasoolSameDayCash,
      b.accounting.khataWasoolSameDayCash);
  expect(
      a.accounting.khataWasoolOlderCash, b.accounting.khataWasoolOlderCash);
  expect(a.accounting.todayVendorPayments, b.accounting.todayVendorPayments);
  expect(a.accounting.savedVendorPayments, b.accounting.savedVendorPayments);
  expect(a.accounting.onlineVendorPayments, b.accounting.onlineVendorPayments);
  expect(a.accounting.todayKhataLoans, b.accounting.todayKhataLoans);
  expect(a.accounting.savedKhataLoans, b.accounting.savedKhataLoans);
  expect(a.accounting.todayDepositOut, b.accounting.todayDepositOut);
  expect(a.accounting.closingCash, b.accounting.closingCash);
  expect(a.accounting.closingOnline, b.accounting.closingOnline);
  expect(a.accounting.closingCashBalance, b.accounting.closingCashBalance);
  expect(a.accounting.closingOnlineBalance, b.accounting.closingOnlineBalance);
  expect(a.expensesTotal, b.expensesTotal);
  expect(a.vendorPaymentsTotal, b.vendorPaymentsTotal);
  expect(a.usedClosingRecord, b.usedClosingRecord);
  expect(a.transfersToday.length, b.transfersToday.length);
}

void main() {
  final now = DateTime(2026, 12, 17, 22, 56);

  group('DashboardDayTotalsCache golden equality (v2.7.209)', () {
    test('every day matches the full-list computation exactly', () {
      final f = _Fixture();
      final cache = f.cache();
      for (var ago = 0; ago < 10; ago++) {
        final day = DateTime(2026, 12, 17).subtract(Duration(days: ago));
        _expectSameTotals(cache.totalsFor(day), f.direct(day));
      }
    });

    test('opening-carrying variant matches too', () {
      final f = _Fixture();
      final cache = f.cache();
      final day = DateTime(2026, 12, 17);
      _expectSameTotals(
        cache.totalsFor(day, openingCash: 30260, openingOnline: 14400),
        f.direct(day, openingCash: 30260, openingOnline: 14400),
      );
    });

    test('memoised within a snapshot; openings are distinct entries', () {
      final f = _Fixture();
      final cache = f.cache();
      final day = DateTime(2026, 12, 17);
      expect(identical(cache.totalsFor(day), cache.totalsFor(day)), isTrue);
      expect(
        identical(
          cache.totalsFor(day),
          cache.totalsFor(day, openingCash: 1),
        ),
        isFalse,
      );
    });

    test('a new snapshot recomputes — no stale figures', () {
      final f = _Fixture();
      final day = DateTime(2026, 12, 17);
      final before = f.cache().totalsFor(day).totalSale;
      f.sales.add(_sale(id: 's6', total: 250, timestamp: '2026-12-17T21:00:00'));
      final after = f.cache().totalsFor(day).totalSale;
      expect(after, before + 250);
    });

    test('day slices preserve original order', () {
      final f = _Fixture();
      final cache = f.cache();
      expect(
        cache.salesOn(DateTime(2026, 12, 17)).map((s) => s.id),
        ['s4', 's5'],
      );
      expect(
        cache.khataOn(DateTime(2026, 12, 16)).map((k) => k.key),
        ['k-manual-loan', 'k-legacy-wasool', 'k-wasool-older'],
      );
      expect(cache.salesOn(DateTime(2026, 12, 1)), isEmpty);
    });
  });

  group('shared-callback paths match the direct paths', () {
    test('weeklyChartRevenue identical with and without cache', () {
      final f = _Fixture();
      final direct = weeklyChartRevenue(
        now: now,
        sales: f.sales,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        closings: f.closings,
        movements: f.movements,
        adjustments: f.adjustments,
      );
      final shared = weeklyChartRevenue(
        now: now,
        sales: f.sales,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        closings: f.closings,
        movements: f.movements,
        adjustments: f.adjustments,
        totalsForDay: f.cache().totalsFor,
      );
      expect(shared.length, direct.length);
      for (var i = 0; i < direct.length; i++) {
        expect(shared[i].date, direct[i].date);
        expect(shared[i].revenue, direct[i].revenue);
      }
    });

    test('weekSummaryLine identical with and without cache', () {
      final f = _Fixture();
      final direct = weekSummaryLine(
        f.sales,
        now,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        closings: f.closings,
        movements: f.movements,
        adjustments: f.adjustments,
      );
      final shared = weekSummaryLine(
        f.sales,
        now,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        closings: f.closings,
        movements: f.movements,
        adjustments: f.adjustments,
        totalsForDay: f.cache().totalsFor,
      );
      expect(shared, direct);
    });

    test('totalSaleHistory identical with shared totals/summary/breakdown',
        () {
      final f = _Fixture();
      final direct = totalSaleHistory(
        now: now,
        sales: f.sales,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        closings: f.closings,
        movements: f.movements,
        adjustments: f.adjustments,
      );
      final cache = f.cache();
      final cashEvents = buildCashFlowEvents(
        sales: f.sales,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        customerNames: const {},
        adjustments: f.adjustments,
      );
      final onlineEvents = buildOnlineFlowEvents(
        sales: f.sales,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        customerNames: const {},
      );
      final countedByDay = countedClosingsByDay(f.closings);
      final onlineAmountsByDay = onlineClosingAmountsByDay(f.closings);
      final recordsByDay = latestClosingsByDay(f.closings);
      final shared = totalSaleHistory(
        now: now,
        sales: f.sales,
        expenses: f.expenses,
        orders: f.orders,
        khata: f.khata,
        closings: f.closings,
        movements: f.movements,
        adjustments: f.adjustments,
        totalsForDay: cache.totalsFor,
        summaryForDay: (day) => summarizeDailyCash(
          day,
          cashEvents,
          countedClosingsByDay: countedByDay,
          onlineEvents: onlineEvents,
          onlineClosingAmountsByDay: onlineAmountsByDay,
          closingRecordsByDay: recordsByDay,
          movements: f.movements,
        ),
        breakdownForDay: (day) => dayUdhaarBreakdown(
          day: day,
          sales: cache.salesOn(day),
          khata: cache.khataOn(day),
        ),
      );
      expect(shared.length, direct.length);
      for (var i = 0; i < direct.length; i++) {
        expect(shared[i].day, direct[i].day);
        _expectSameTotals(shared[i].totals, direct[i].totals);
        expect(shared[i].closingCashBalance, direct[i].closingCashBalance);
        expect(shared[i].closingOnlineBalance, direct[i].closingOnlineBalance);
        expect(shared[i].openingCashBalance, direct[i].openingCashBalance);
        expect(
          shared[i].udhaarBreakdown.total,
          direct[i].udhaarBreakdown.total,
        );
        expect(
          shared[i].udhaarBreakdown.entries.length,
          direct[i].udhaarBreakdown.entries.length,
        );
      }
    });
  });
}
