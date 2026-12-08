import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

// v2.7.97: wasool counts in the sale ONLY for credit given TODAY
// (same-day); wasool for older credit never counts. Today's-cash
// deposits are operating out (they leave the drawer), net of the
// correction-paired portion; drawer corrections never inflate the
// sale. v2.7.113: wasool counts in TODAY's cash in only when it is
// for credit given today; wasool for older credit is previous cash
// (the pile), never today's cash in. The Dec 7 fixture below uses
// the CURRENT card figures (a 700 wasool landed after the first
// screenshot): Bills 4,550 = cash 300 + udhaar 4,250; wasool 9,820
// = same-day 6,000 (the loan repayment) + older 3,820; deposits
// 3,000 (today's) + 6,390 (correction-paired, excluded); cash in
// 21,950; cash out 15,450; opening 9,694; closing 16,810; totalSale
// 28,330.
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
  String key = 'k1',
  String? wasoolFor,
}) {
  return KhataCashEntry(
    customerId: '1',
    key: key,
    type: type,
    amount: amount,
    paymentMethod: paymentMethod,
    timestamp: timestamp,
    wasoolFor: wasoolFor,
  );
}

DailyClosingModel _closing({
  required double cash,
  required double online,
  double? countedPile,
}) {
  return DailyClosingModel(
    id: 'c1',
    date: '2026-12-07',
    total: cash + online,
    cashAmount: cash,
    onlineAmount: online,
    timestamp: '2026-12-07T21:00:00',
    countedPile: countedPile,
  );
}

CashFlowEvent _event(
  CashFlowKind kind,
  DateTime day,
  double amount, {
  DateTime? timestamp,
  bool isSavedCash = false,
  bool isSameDayWasool = false,
}) {
  return CashFlowEvent(
    kind: kind,
    day: day,
    amount: amount,
    label: kind.name,
    timestamp: timestamp,
    isSavedCash: isSavedCash,
    isSameDayWasool: isSameDayWasool,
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
/// bills 4,250, wasool 9,820 = same-day 6,000 (the loan repayment —
/// the read-time match proves it: same customer, same day, same
/// amount as the 6,000 loan) + older 3,820, vendor payments 4,450
/// (today) + 2,000 (saved), the 6,000 loan in [loanMethod], closing
/// count 12,320 cash / 2,130 online. The movements default to the
/// day's transfers (3,000 + 6,390 deposits, 200 owner draw) and the
/// adjustments to the day's corrections (+6,390 / −4): the 6,390
/// deposit is correction-paired and excluded, so only the 3,000
/// deposit counts as operating out.
DashboardDayTotals _dec7Totals({
  required String loanMethod,
  // Null = the day's real transfers/corrections (see
  // _dec7Movements/_dec7Adjustments); pass an explicit list — even
  // empty — to override.
  List<CashMovement>? movements,
  List<DailyCashAdjustment>? adjustments,
}) {
  final moves = movements ?? _dec7Movements();
  final adjs = adjustments ?? _dec7Adjustments();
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
      // Two entries, not one 9,820: the 6,000 repayment matches the
      // 6,000 loan (same customer/day/amount) and counts as
      // same-day; the 3,820 has no match and is older.
      _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 6000, key: 'w1'),
      _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 3820, key: 'w2'),
      _khata(type: 'LOAN', paymentMethod: loanMethod, amount: 6000, key: 'l1'),
    ],
    closings: [_closing(cash: 12320, online: 2130)],
    movements: moves,
    adjustments: adjs,
  );
}

List<CashMovement> _dec7Movements() => [
      _movement(CashMovementKind.deposit, 3000, cashSource: 'today'),
      _movement(CashMovementKind.deposit, 6390, cashSource: 'today'),
      _movement(CashMovementKind.ownerDraw, 200, cashSource: 'saved'),
    ];

List<DailyCashAdjustment> _dec7Adjustments() => [
      DailyCashAdjustment(
        id: 'a1',
        amount: 6390,
        reason: 'Re-baseline',
        timestamp: '2026-12-07T15:00:00',
      ),
      DailyCashAdjustment(
        id: 'a2',
        amount: -4,
        reason: 'Correction',
        timestamp: '2026-12-07T16:00:00',
      ),
    ];

/// The Dec 7 day through summarizeDailyCash: the Dec 6 counted
/// closing of 9,694 anchors the opening; the Dec 7 counted cash is
/// 12,320; movements are the two deposits (3,000 + 6,390) and the
/// 200 owner draw; corrections +6,390 / −4. The wasool is two
/// events — 6,000 same-day (the loan repayment) + 3,820 older —
/// so the unbilled sale recovers the same-day wasool.
DailyCashSummary _dec7Summary({required bool loanSaved}) {
  final events = [
    _event(CashFlowKind.cashSale, _dec7, 300,
        timestamp: DateTime(2026, 12, 7, 10)),
    _event(CashFlowKind.khataReceived, _dec7, 6000,
        timestamp: DateTime(2026, 12, 7, 11), isSameDayWasool: true),
    _event(CashFlowKind.khataReceived, _dec7, 3820,
        timestamp: DateTime(2026, 12, 7, 11, 30)),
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
      // The wasool split: the 6,000 repayment matches the 6,000
      // loan (same customer/day/amount) and counts in the sale;
      // the 3,820 has no match and is older.
      expect(t.accounting.khataWasoolSameDayCash, 6000);
      expect(t.accounting.khataWasoolOlderCash, 3820);
      // Vendors 4,450 + loan 6,000 + the 3,000 today's-cash deposit
      // (the 6,390 deposit is correction-paired and excluded).
      expect(t.accounting.todayDepositOut, 3000);
      expect(t.accounting.todayCashOut, 13450);
      expect(t.accounting.savedCashOut, 2000);
      // (12,320 + 13,450) − (300 + 3,820) = 21,650.
      expect(t.accounting.extraCashSales, 21650);
      expect(t.accounting.extraOnlineSales, 2130);
      // Today's cash in is bills + unbilled only (v2.7.113): the
      // 3,820 older Wasool is previous cash, not today's cash in.
      expect(t.accounting.effectiveCashIn, 21950);
      expect(t.accounting.cashOut, 15450);
      // 4,550 billed + 21,650 unbilled cash + 2,130 unbilled online.
      expect(t.totalSale, 28330);
    });

    test('loan as yesterday\'s cash: the figures MUST move', () {
      final t = _dec7Totals(loanMethod: 'Cash (Previous Day)');
      expect(t.accounting.todayCashOut, 7450);
      expect(t.accounting.savedCashOut, 8000);
      // The till check now expects −3,330, so 15,650 of the counted
      // 12,320 is unbilled cash — 6,000 less than before.
      expect(t.accounting.extraCashSales, 15650);
      // Today's cash in is bills + unbilled only (v2.7.113).
      expect(t.accounting.effectiveCashIn, 15950);
      expect(t.totalSale, 22330);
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
      expect(s.extraCashSales, 21650);
      expect(s.khataReceivedSameDay, 6000);
      expect(s.khataReceivedOlder, 3820);
      // The summary's Wasool row is today's cash in only (v2.7.113):
      // the 6,000 same-day leg. The 3,820 older leg rides the
      // roll-forward as previous cash.
      expect(s.khataReceived, 6000);
      expect(s.todayDepositOut, 3000);
      expect(s.todayCashOut, 13450);
      expect(s.savedCashOut, 2000);
      expect(s.movementCashNet, -9590);
      // The closing and the pile do NOT move under the new rule:
      // the cash that came in is the same — only the split between
      // "sale" and "old recovery" moves.
      expect(s.closingCashBalance, 16810);
      // Opening 9,694 + net corrections 6,386 + transfers −9,590 −
      // saved out 2,000 = 4,490 available for a saved-cash payment.
      expect(availableSavedCashPile(s), 4490);
      // The 6,000 loan exceeds the pile — the guard must warn.
      expect(6000 > availableSavedCashPile(s), isTrue);
      // The drawer/pile split the card shows: drawer 12,320, pile
      // 4,490, total 16,810.
      expect(s.closingCashTake, 12320);
      expect(s.closingCash - s.closingCashTake, 4490);
    });

    test('loan as yesterday\'s cash: closing 10,810, pile −1,510', () {
      final s = _dec7Summary(loanSaved: true);
      expect(s.extraCashSales, 15650);
      expect(s.todayCashOut, 7450);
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
      // The deposits are operating out now (v2.7.97): the 3,000
      // today's-cash deposit raises the sale; the 6,390 deposit is
      // correction-paired and does not.
      expect(t.totalSale, 28330);
    });

    test('withdrawals list separately; empty days show nothing', () {
      final t = _dec7Totals(
        loanMethod: 'Cash',
        movements: [_movement(CashMovementKind.withdrawal, 1000)],
      );
      expect(t.transfersLine(fmt), 'Transfers 1000 (withdrawal 1000)');
      expect(
        _dec7Totals(loanMethod: 'Cash', movements: const [])
            .transfersLine(fmt),
        '',
      );
    });

    test('a today\'s-cash deposit raises the sale; saved-cash and owner draws do not', () {
      // No movements and no corrections: the sale is the bills +
      // the unbilled recovery with vendors + loan as today's out.
      final without = _dec7Totals(
        loanMethod: 'Cash',
        movements: const [],
        adjustments: const [],
      );
      expect(without.totalSale, 25330);
      expect(without.accounting.extraCashSales, 18650);
      // A 3,000 deposit from today's cash leaves the drawer, so it
      // enters the till check and the sale exactly like a vendor
      // payment: +3,000.
      final withDeposit = _dec7Totals(
        loanMethod: 'Cash',
        movements: [_movement(CashMovementKind.deposit, 3000, cashSource: 'today')],
        adjustments: const [],
      );
      expect(withDeposit.totalSale, 28330);
      expect(withDeposit.accounting.todayDepositOut, 3000);
      // The same deposit from saved cash never touches the drawer.
      final withSavedDeposit = _dec7Totals(
        loanMethod: 'Cash',
        movements: [_movement(CashMovementKind.deposit, 3000, cashSource: 'saved')],
        adjustments: const [],
      );
      expect(withSavedDeposit.totalSale, 25330);
      expect(withSavedDeposit.accounting.todayDepositOut, 0);
      // An owner draw moves money between pools, never the sale.
      final withDraw = _dec7Totals(
        loanMethod: 'Cash',
        movements: [_movement(CashMovementKind.ownerDraw, 200, cashSource: 'today')],
        adjustments: const [],
      );
      expect(withDraw.totalSale, 25330);
      // A legacy deposit (no source recorded) counts as today's
      // cash: it left the drawer and the shop had no source
      // recording then.
      final withLegacyDeposit = _dec7Totals(
        loanMethod: 'Cash',
        movements: [_movement(CashMovementKind.deposit, 3000)],
        adjustments: const [],
      );
      expect(withLegacyDeposit.totalSale, 28330);
    });

    test('a today\'s-cash deposit on an unclosed day never counts twice', () {
      // No closing record: there is no counted take to infer from,
      // so the deposit cannot raise the sale — but it is already a
      // pool movement (movementCashNet), so the unclosed-day
      // add-back in fromParts keeps it from being subtracted twice
      // from the balance. The sale is the bills only; the balance
      // is the bills + wasool − the event outflows.
      final t = dashboardDayTotals(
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
          _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 6000, key: 'w1'),
          _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 3820, key: 'w2'),
          _khata(type: 'LOAN', paymentMethod: 'Cash', amount: 6000, key: 'l1'),
        ],
        closings: const [],
        movements: [_movement(CashMovementKind.deposit, 1000, cashSource: 'today')],
        adjustments: const [],
      );
      expect(t.totalSale, 4550);
      expect(t.accounting.todayDepositOut, 1000);
      expect(t.accounting.todayCashOut, 11450);
      // 0 + (300 + 9,820) − (11,450 + 2,000) + 1,000 add-back.
      expect(t.accounting.closingCashBalance, -2330);
    });
  });

  group('wasool split — same-day vs older (v2.7.97)', () {
    DashboardDayTotals dayWithWasool(List<KhataCashEntry> khata) {
      return dashboardDayTotals(
        day: _dec7,
        sales: [_sale(total: 300, paymentMethod: 'Cash')],
        expenses: const [],
        orders: const [],
        khata: khata,
        closings: [_closing(cash: 12320, online: 2130)],
        movements: const [],
        adjustments: const [],
      );
    }

    test('an explicit today field counts in the sale without a loan', () {
      final t = dayWithWasool([
        _khata(
            type: 'PAYMENT',
            paymentMethod: 'Cash',
            amount: 5000,
            key: 'w1',
            wasoolFor: 'today'),
      ]);
      expect(t.accounting.khataWasoolSameDayCash, 5000);
      expect(t.accounting.khataWasoolOlderCash, 0);
      // (12,320 − 300) = 12,020 unbilled — the 5,000 wasool is
      // inside it. The cash that came in is the same either way.
      expect(t.accounting.extraCashSales, 12020);
      expect(t.accounting.effectiveCashIn, 12320);
      expect(t.totalSale, 14450);
    });

    test('an explicit older field never counts in the sale', () {
      final t = dayWithWasool([
        _khata(
            type: 'PAYMENT',
            paymentMethod: 'Cash',
            amount: 5000,
            key: 'w1',
            wasoolFor: 'older'),
      ]);
      expect(t.accounting.khataWasoolSameDayCash, 0);
      expect(t.accounting.khataWasoolOlderCash, 5000);
      expect(t.accounting.extraCashSales, 7020);
      // The older Wasool is previous cash (v2.7.113): today's cash
      // in is bills + unbilled only. The sale never moves.
      expect(t.accounting.effectiveCashIn, 7320);
      expect(t.totalSale, 9450);
    });

    test('a legacy entry with no field defaults to older', () {
      final t = dayWithWasool([
        _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 5000, key: 'w1'),
      ]);
      expect(t.accounting.khataWasoolOlderCash, 5000);
      expect(t.totalSale, 9450);
    });

    test('a legacy entry matching a same-day loan counts as today', () {
      final t = dayWithWasool([
        _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 5000, key: 'w1'),
        _khata(type: 'LOAN', paymentMethod: 'Cash', amount: 5000, key: 'l1'),
      ]);
      expect(t.accounting.khataWasoolSameDayCash, 5000);
      expect(t.accounting.khataWasoolOlderCash, 0);
      // The loan itself is today's cash out (5,000), so the
      // unbilled recovery is (12,320 + 5,000) − 300 = 17,020.
      expect(t.accounting.extraCashSales, 17020);
      expect(t.totalSale, 19450);
    });

    test('one loan proves only one repayment — the second is older', () {
      final t = dayWithWasool([
        _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 5000, key: 'w1'),
        _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 5000, key: 'w2'),
        _khata(type: 'LOAN', paymentMethod: 'Cash', amount: 5000, key: 'l1'),
      ]);
      expect(t.accounting.khataWasoolSameDayCash, 5000);
      expect(t.accounting.khataWasoolOlderCash, 5000);
      expect(t.totalSale, 14450);
    });

    test('a different customer or amount never matches', () {
      final t = dayWithWasool([
        _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 5000, key: 'w1'),
        _khata(
            type: 'LOAN', paymentMethod: 'Cash', amount: 4000, key: 'l1'),
      ]);
      expect(t.accounting.khataWasoolOlderCash, 5000);
      // The 4,000 loan is today's out, so the unbilled is
      // (12,320 + 4,000) − (300 + 5,000) = 11,020.
      expect(t.accounting.extraCashSales, 11020);
      expect(t.totalSale, 13450);
    });

    test('online wasool follows the same split; deposits never subtract', () {
      // Online wasool 5,000 for today: the online take 2,130 is
      // unbilled online sales in full — nothing is subtracted.
      final today = dayWithWasool([
        _khata(
            type: 'PAYMENT',
            paymentMethod: 'Bank Transfer',
            amount: 5000,
            key: 'w1',
            wasoolFor: 'today'),
      ]);
      expect(today.accounting.extraOnlineSales, 2130);
      expect(today.accounting.onlineShortage, 0);
      // The same wasool for older credit: the take falls short of
      // the recorded online inflow, so the unbilled clamps to 0
      // and the shortage is the exact variance.
      final older = dayWithWasool([
        _khata(
            type: 'PAYMENT',
            paymentMethod: 'Bank Transfer',
            amount: 5000,
            key: 'w1',
            wasoolFor: 'older'),
      ]);
      expect(older.accounting.extraOnlineSales, 0);
      expect(older.accounting.onlineShortage, 2870);
    });
  });

  group('clamp and shortage flag', () {
    test('a counted take below the recorded inflow clamps to 0 and flags the variance', () {
      final t = dashboardDayTotals(
        day: _dec7,
        sales: [_sale(total: 300, paymentMethod: 'Cash')],
        expenses: const [],
        orders: const [],
        khata: [
          _khata(
              type: 'PAYMENT',
              paymentMethod: 'Cash',
              amount: 5000,
              key: 'w1',
              wasoolFor: 'older'),
        ],
        closings: [_closing(cash: 1000, online: 2130)],
        movements: const [],
        adjustments: const [],
      );
      // Recorded inflow 5,300 against a counted 1,000: no unbilled
      // sale, and the shortage is the exact 4,300 variance.
      expect(t.accounting.extraCashSales, 0);
      expect(t.accounting.cashShortage, 4300);
      expect(t.totalSale, 2430);
    });
  });

  group('restatement defaults — unproven wasool stays older', () {
    test('Dec 4 stays 20,350 when no same-day match is proven', () {
      // Dec 4 as recorded: no cash/online bills, udhaar 14,750,
      // wasool 12,900 with no field and no matching loan, closing
      // 18,000 cash / 500 online. All wasool is older, so the
      // locked figure stands exactly.
      final t = dashboardDayTotals(
        day: DateTime(2026, 12, 4),
        sales: [
          _sale(
              total: 14750,
              paymentMethod: 'Khata (Udhaar)',
              timestamp: '2026-12-04T10:00:00'),
        ],
        expenses: const [],
        orders: const [],
        khata: [
          _khata(
              type: 'PAYMENT',
              paymentMethod: 'Cash',
              amount: 12900,
              key: 'w1',
              timestamp: '2026-12-04T12:00:00'),
        ],
        closings: [
          DailyClosingModel(
            id: 'c4',
            date: '2026-12-04',
            total: 18500,
            cashAmount: 18000,
            onlineAmount: 500,
            timestamp: '2026-12-04T21:00:00',
          ),
        ],
        movements: const [],
        adjustments: const [],
      );
      expect(t.accounting.khataWasoolOlderCash, 12900);
      expect(t.accounting.extraCashSales, 5100);
      expect(t.totalSale, 20350);
    });
  });

  group('drawer/pile split (v2.7.97 scope addition)', () {
    String fmt(double v) => v.toStringAsFixed(0);

    test('Dec 7 history row: drawer 12,320 + pile 4,490 = 16,810', () {
      final rows = totalSaleHistory(
        now: _dec7,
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
          _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 6000, key: 'w1'),
          _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 3820, key: 'w2'),
          _khata(type: 'LOAN', paymentMethod: 'Cash', amount: 6000, key: 'l1'),
        ],
        closings: [
          _closing(cash: 12320, online: 2130),
          // The Dec 6 counted closing anchors the opening chain,
          // so the row's balance is the true 16,810, not the
          // opening-0 model figure. Its online take (360, Dec 6's
          // opening online) anchors the opening online the same
          // way, so the row's online balance is the true 11,880
          // (360 opening + 2,130 in + 9,390 deposits) — not the
          // 2,130 take.
          DailyClosingModel(
            id: 'c6',
            date: '2026-12-06',
            total: 10054,
            cashAmount: 9694,
            onlineAmount: 360,
            timestamp: '2026-12-06T21:00:00',
          ),
        ],
        movements: _dec7Movements(),
        adjustments: _dec7Adjustments(),
        daysBack: 1,
      );
      expect(rows.length, 1);
      expect(rows.first.day, _dec7);
      expect(rows.first.closingCashBalance, 16810);
      // The online closing is a BALANCE (v2.7.112): 11,880, never
      // the day's 2,130 online take.
      expect(rows.first.closingOnlineBalance, 11880);
      expect(
        rows.first.totals.balancesLine(fmt, rows.first.closingCashBalance),
        'Drawer 12320 + Pile 4490 = 16810',
      );
      expect(rows.first.totals.totalSale, 28330);
    });

    test('Dec 7 history row: a counted pile never moves the balances', () {
      // The live Dec 7 closing carries counted_pile 6,000. It is
      // a hand count to state in words, never an amount to add:
      // the closing already includes the pile, so adding it would
      // double-count (16,810 + 6,000 = the wrong 22,810).
      final rows = totalSaleHistory(
        now: _dec7,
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
          _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 6000, key: 'w1'),
          _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 3820, key: 'w2'),
          _khata(type: 'LOAN', paymentMethod: 'Cash', amount: 6000, key: 'l1'),
        ],
        closings: [
          _closing(cash: 12320, online: 2130, countedPile: 6000),
          DailyClosingModel(
            id: 'c6',
            date: '2026-12-06',
            total: 10054,
            cashAmount: 9694,
            onlineAmount: 360,
            timestamp: '2026-12-06T21:00:00',
          ),
        ],
        movements: _dec7Movements(),
        adjustments: _dec7Adjustments(),
        daysBack: 1,
      );
      expect(rows.length, 1);
      expect(rows.first.closingCashBalance, 16810);
      expect(rows.first.closingOnlineBalance, 11880);
      expect(rows.first.totals.totalSale, 28330);
    });

    test('the inflow line lists today\'s cash in only — older wasool is previous cash', () {
      final t = _dec7Totals(loanMethod: 'Cash');
      expect(
        t.inflowReconciliationLine(fmt),
        'Cash in 21950 (bills 300 + unbilled 21650)'
        ' • Online in 2130 (unbilled 2130)',
      );
      expect(
        t.outflowReconciliationLine(fmt),
        'Cash out 15450 (vendors 4450 + udhaar out 6000 + deposits 3000 + saved-cash 2000)'
        ' • Online out 0',
      );
    });
  });
}
