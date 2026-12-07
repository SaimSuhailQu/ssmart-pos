import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

// v2.7.96: "today's cash or yesterday's cash" — the source selector
// on every money-out entry, and the corrected semantics: the choice
// DOES move totalSale and closing, because it decides whether an
// outflow enters the till-check out (todayCashOut) and whether it
// deducts from the Cash Pool (savedCashOut). The Dec 7 fixture below
// uses the CURRENT card figures (a 700 wasool landed after the first
// screenshot): Bills 4,550 = cash 300 + udhaar 4,250; unbilled cash
// 12,650; unbilled online 2,130; wasool 9,820; cash in 22,770; cash
// out 12,450; opening 9,694; closing 16,810; totalSale 19,330.
final _dec7 = DateTime(2026, 12, 7);
final _dec6 = DateTime(2026, 12, 6);

Sale _sale({
  double total = 1000,
  String paymentMethod = 'Cash',
  String timestamp = '2026-12-07T10:00:00',
}) {
  return Sale(
    id: '1765000000000',
    subtotal: total,
    tax: 0,
    discount: 0,
    total: total,
    paymentMethod: paymentMethod,
    amountTendered: total,
    changeGiven: 0,
    timestamp: timestamp,
  );
}

PurchaseOrderModel _po({
  required List<Map<String, dynamic>> payments,
}) {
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
    timestamp: '2026-12-07T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

KhataCashEntry _khata({
  required String type,
  required String paymentMethod,
  double amount = 800,
  String timestamp = '2026-12-07T12:00:00',
}) {
  return KhataCashEntry(
    customerId: '1',
    key: 'k1',
    type: type,
    amount: amount,
    paymentMethod: paymentMethod,
    timestamp: timestamp,
  );
}

DailyClosingModel _closing({
  required double cash,
  required double online,
}) {
  return DailyClosingModel(
    id: 'c1',
    date: '2026-12-07',
    total: cash + online,
    cashAmount: cash,
    onlineAmount: online,
    timestamp: '2026-12-07T21:00:00',
  );
}

CashFlowEvent _event(
  CashFlowKind kind,
  DateTime day,
  double amount, {
  DateTime? timestamp,
  bool isSavedCash = false,
}) {
  return CashFlowEvent(
    kind: kind,
    day: day,
    amount: amount,
    label: kind.name,
    timestamp: timestamp,
    isSavedCash: isSavedCash,
  );
}

CashMovement _movement(
  CashMovementKind kind,
  double amount, {
  String sourcePool = 'cash',
  String? cashSource,
}) {
  return CashMovement(
    id: 'm-${kind.name}-$amount',
    kind: kind,
    sourcePool: sourcePool,
    amount: amount,
    note: 'test',
    timestamp: '2026-12-07T12:00:00',
    cashSource: cashSource,
  );
}

/// The Dec 7 day through dashboardDayTotals: cash bills 300, udhaar
/// bills 4,250, wasool 9,820, vendor payments 4,450 (today) + 2,000
/// (saved), the 6,000 loan in [loanMethod], closing count 12,320
/// cash / 2,130 online.
DashboardDayTotals _dec7Totals({
  required String loanMethod,
  List<CashMovement> movements = const [],
}) {
  return dashboardDayTotals(
    day: _dec7,
    sales: [
      _sale(total: 300, paymentMethod: 'Cash'),
      _sale(total: 4250, paymentMethod: 'Khata (Udhaar)'),
    ],
    expenses: const [],
    orders: [
      _po(payments: [
        {
          'amount': 4450,
          'payment_method': 'Cash',
          'timestamp': '2026-12-07T11:00:00',
        },
        {
          'amount': 2000,
          'payment_method': 'Cash (Previous Day)',
          'timestamp': '2026-12-07T19:55:00',
        },
      ]),
    ],
    khata: [
      _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 9820),
      _khata(type: 'LOAN', paymentMethod: loanMethod, amount: 6000),
    ],
    closings: [_closing(cash: 12320, online: 2130)],
    movements: movements,
  );
}

/// The Dec 7 day through summarizeDailyCash: the Dec 6 counted
/// closing of 9,694 anchors the opening; the Dec 7 counted cash is
/// 12,320; movements are the two deposits (3,000 + 6,390) and the
/// 200 owner draw; corrections +6,390 / −4.
DailyCashSummary _dec7Summary({required bool loanSaved}) {
  final events = [
    _event(CashFlowKind.cashSale, _dec7, 300,
        timestamp: DateTime(2026, 12, 7, 10)),
    _event(CashFlowKind.khataReceived, _dec7, 9820,
        timestamp: DateTime(2026, 12, 7, 11)),
    _event(CashFlowKind.khataLoan, _dec7, 6000,
        timestamp: DateTime(2026, 12, 7, 12), isSavedCash: loanSaved),
    _event(CashFlowKind.vendorPayment, _dec7, 4450,
        timestamp: DateTime(2026, 12, 7, 13)),
    _event(CashFlowKind.vendorPayment, _dec7, 2000,
        timestamp: DateTime(2026, 12, 7, 19, 55), isSavedCash: true),
    _event(CashFlowKind.adjustment, _dec7, 6390,
        timestamp: DateTime(2026, 12, 7, 15)),
    _event(CashFlowKind.adjustment, _dec7, -4,
        timestamp: DateTime(2026, 12, 7, 16)),
  ];
  final movements = [
    _movement(CashMovementKind.deposit, 3000),
    _movement(CashMovementKind.deposit, 6390),
    _movement(CashMovementKind.ownerDraw, 200),
  ];
  return summarizeDailyCash(
    _dec7,
    events,
    countedClosing: 12320,
    countedClosingsByDay: {_dec6: 9694, _dec7: 12320},
    movements: movements,
  );
}

void main() {
  group('cash source derivation', () {
    test("today's cash stores as plain Cash", () {
      expect(cashMethodForSource(CashSource.today), 'Cash');
      expect(cashSourceForMethod('Cash'), CashSource.today);
    });

    test("yesterday's cash stores as Cash (Previous Day)", () {
      expect(
        cashMethodForSource(CashSource.saved),
        'Cash (Previous Day)',
      );
      expect(
        cashSourceForMethod('Cash (Previous Day)'),
        CashSource.saved,
      );
      // The legacy label maps to the same source — no migration.
      expect(cashSourceForMethod('Cash (Tomorrow)'), CashSource.saved);
    });

    test('non-cash methods have no source', () {
      expect(cashSourceForMethod('Bank Transfer'), isNull);
      expect(cashSourceForMethod('JazzCash'), isNull);
      expect(cashSourceForMethod('Card'), isNull);
      expect(cashSourceForMethod('Credit / Loan'), isNull);
    });
  });

  group('movement cash source', () {
    test('parses today / saved / absent / garbage', () {
      CashMovement? parse(String? source) {
        final map = <String, dynamic>{
          'kind': 'deposit',
          'source_pool': 'cash',
          'amount': 3000,
          'timestamp': '2026-12-07T12:00:00',
          if (source != null) 'cash_source': source,
        };
        return CashMovement.tryFromMap('m1', map);
      }

      expect(parse('today')?.cashSource, 'today');
      expect(parse('saved')?.cashSource, 'saved');
      expect(parse(null)?.cashSource, isNull);
      expect(parse('yesterday')?.cashSource, isNull);
      expect(parse('TODAY')?.cashSource, 'today');
    });

    test('display suffix is empty for legacy movements', () {
      expect(_movement(CashMovementKind.deposit, 3000).cashSourceSuffix, '');
      expect(
        _movement(CashMovementKind.deposit, 3000, cashSource: 'today')
            .cashSourceSuffix,
        " · Today's cash",
      );
      expect(
        _movement(CashMovementKind.deposit, 3000, cashSource: 'saved')
            .cashSourceSuffix,
        " · Yesterday's cash",
      );
    });

    test('a movement source never changes the pool deltas', () {
      final today = _movement(CashMovementKind.deposit, 3000, cashSource: 'today');
      final saved = _movement(CashMovementKind.deposit, 3000, cashSource: 'saved');
      final legacy = _movement(CashMovementKind.deposit, 3000);
      expect(movementCashDelta(today), movementCashDelta(legacy));
      expect(movementCashDelta(saved), movementCashDelta(legacy));
      expect(movementOnlineDelta(today), movementOnlineDelta(legacy));
    });
  });

  group('Dec 7 fixture — totalSale moves with the source', () {
    test('loan as today\'s cash: the live card figures', () {
      final t = _dec7Totals(loanMethod: 'Cash');
      expect(t.accounting.cashBills, 300);
      expect(t.accounting.udhaarBills, 4250);
      expect(t.accounting.khataWasoolCash, 9820);
      expect(t.accounting.todayCashOut, 10450);
      expect(t.accounting.savedCashOut, 2000);
      expect(t.accounting.extraCashSales, 12650);
      expect(t.accounting.extraOnlineSales, 2130);
      expect(t.accounting.effectiveCashIn, 22770);
      expect(t.accounting.cashOut, 12450);
      expect(t.totalSale, 19330);
    });

    test('loan as yesterday\'s cash: the figures MUST move', () {
      final t = _dec7Totals(loanMethod: 'Cash (Previous Day)');
      expect(t.accounting.todayCashOut, 4450);
      expect(t.accounting.savedCashOut, 8000);
      // The till check now expects 4,970, so only 6,650 of the
      // counted 12,320 is unbilled cash — 6,000 less than before.
      expect(t.accounting.extraCashSales, 6650);
      expect(t.accounting.effectiveCashIn, 16770);
      expect(t.totalSale, 13330);
    });

    test('on an unclosed day the split moves but the totals do not', () {
      // No closing record: the fallback total is the recorded bills
      // only, and the closing balance is opening + in − out — the
      // today/saved split cancels in both. This is the one place
      // where the choice genuinely does not move the figures.
      final today = dashboardDayTotals(
        day: _dec7,
        sales: [_sale(total: 300, paymentMethod: 'Cash')],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'amount': 1000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-07T11:00:00',
            },
          ]),
        ],
        khata: [_khata(type: 'LOAN', paymentMethod: 'Cash', amount: 6000)],
        closings: const [],
      );
      final saved = dashboardDayTotals(
        day: _dec7,
        sales: [_sale(total: 300, paymentMethod: 'Cash')],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'amount': 1000,
              'payment_method': 'Cash',
              'timestamp': '2026-12-07T11:00:00',
            },
          ]),
        ],
        khata: [
          _khata(
              type: 'LOAN',
              paymentMethod: 'Cash (Previous Day)',
              amount: 6000),
        ],
        closings: const [],
      );
      expect(today.totalSale, saved.totalSale);
      expect(today.accounting.closingCashBalance,
          saved.accounting.closingCashBalance);
      expect(today.accounting.todayCashOut, 7000);
      expect(saved.accounting.todayCashOut, 1000);
      expect(saved.accounting.savedCashOut, 6000);
    });
  });

  group('Dec 7 fixture — closing balance and the pile guard', () {
    test('loan as today\'s cash: closing 16,810, pile 4,490', () {
      final s = _dec7Summary(loanSaved: false);
      expect(s.openingCash, 9694);
      expect(s.hasHistory, isTrue);
      expect(s.extraCashSales, 12650);
      expect(s.todayCashOut, 10450);
      expect(s.savedCashOut, 2000);
      expect(s.movementCashNet, -9590);
      expect(s.closingCashBalance, 16810);
      // Opening 9,694 + net corrections 6,386 + transfers −9,590 −
      // saved out 2,000 = 4,490 available for a saved-cash payment.
      expect(availableSavedCashPile(s), 4490);
      // The 6,000 loan exceeds the pile — the guard must warn.
      expect(6000 > availableSavedCashPile(s), isTrue);
    });

    test('loan as yesterday\'s cash: closing 10,810, pile −1,510', () {
      final s = _dec7Summary(loanSaved: true);
      expect(s.extraCashSales, 6650);
      expect(s.todayCashOut, 4450);
      expect(s.savedCashOut, 8000);
      expect(s.closingCashBalance, 10810);
      // The pile after the loan: 4,490 − 6,000 = −1,510. The pile
      // could not fund this loan on the app's current figures.
      expect(availableSavedCashPile(s), -1510);
    });
  });

  group('Total Sale History transfers line', () {
    String fmt(double v) => v.toStringAsFixed(0);

    test('lists the day\'s deposits and owner draws', () {
      final t = _dec7Totals(
        loanMethod: 'Cash',
        movements: [
          _movement(CashMovementKind.deposit, 3000, cashSource: 'today'),
          _movement(CashMovementKind.deposit, 6390, cashSource: 'today'),
          _movement(CashMovementKind.ownerDraw, 200, cashSource: 'saved'),
        ],
      );
      expect(t.transfersLine(fmt), 'Transfers 9590 (deposit 9390 + owner draw 200)');
      // Display only: the line never moves the figures.
      expect(t.totalSale, 19330);
    });

    test('withdrawals list separately; empty days show nothing', () {
      final t = _dec7Totals(
        loanMethod: 'Cash',
        movements: [_movement(CashMovementKind.withdrawal, 1000)],
      );
      expect(t.transfersLine(fmt), 'Transfers 1000 (withdrawal 1000)');
      expect(_dec7Totals(loanMethod: 'Cash').transfersLine(fmt), '');
    });

    test('movements never change totalSale', () {
      final without = _dec7Totals(loanMethod: 'Cash');
      final withMovements = _dec7Totals(
        loanMethod: 'Cash',
        movements: [
          _movement(CashMovementKind.deposit, 3000),
          _movement(CashMovementKind.ownerDraw, 200),
        ],
      );
      expect(withMovements.totalSale, without.totalSale);
      expect(withMovements.accounting.extraCashSales,
          without.accounting.extraCashSales);
    });
  });
}
