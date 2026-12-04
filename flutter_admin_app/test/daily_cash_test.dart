import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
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

CashFlowEvent _event(
  CashFlowKind kind,
  DateTime day,
  double amount, {
  DateTime? timestamp,
}) {
  return CashFlowEvent(
    kind: kind,
    day: day,
    amount: amount,
    label: kind.name,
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
    timestamp: '2026-12-02T09:00:00',
    items: const [],
    payments: payments,
    orderEntries: const [],
  );
}

void main() {
  group('isCashMethod', () {
    test('cash spellings count as cash', () {
      expect(isCashMethod('Cash'), isTrue);
      expect(isCashMethod(' cash '), isTrue);
      expect(isCashMethod('CASH'), isTrue);
      expect(isCashMethod(''), isTrue);
      expect(isCashMethod(null), isTrue);
    });

    test('non-cash methods do not touch the drawer', () {
      expect(isCashMethod('Card'), isFalse);
      expect(isCashMethod('JazzCash'), isFalse);
      expect(isCashMethod('EasyPaisa'), isFalse);
      expect(isCashMethod('Bank Transfer'), isFalse);
      expect(isCashMethod('Khata (Udhaar)'), isFalse);
    });
  });

  group('cashFromSale', () {
    test('cash sale counts the full total', () {
      expect(cashFromSale(_sale(total: 1000)), 1000);
    });

    test('card, online and khata-credit sales add nothing', () {
      expect(cashFromSale(_sale(paymentMethod: 'Card')), 0);
      expect(cashFromSale(_sale(paymentMethod: 'JazzCash')), 0);
      expect(cashFromSale(_sale(paymentMethod: 'Bank Transfer')), 0);
      expect(cashFromSale(_sale(paymentMethod: 'Khata (Udhaar)')), 0);
    });

    test('split payments count only the cash part', () {
      final sale = _sale(
        total: 1000,
        paymentMethod: 'Split',
        payments: [
          PaymentDetail(method: 'Cash', amount: 400),
          PaymentDetail(method: 'Card', amount: 600),
        ],
      );
      expect(cashFromSale(sale), 400);
    });

    test('split payments with no cash part add nothing', () {
      final sale = _sale(
        total: 1000,
        paymentMethod: 'Split',
        payments: [
          PaymentDetail(method: 'Card', amount: 1000),
        ],
      );
      expect(cashFromSale(sale), 0);
    });
  });

  group('summarizeDailyCash', () {
    final day1 = DateTime(2026, 11, 28);
    final day2 = DateTime(2026, 11, 29);

    List<CashFlowEvent> day1Events() => [
          _event(CashFlowKind.cashSale, day1, 5000,
              timestamp: DateTime(2026, 11, 28, 10)),
          _event(CashFlowKind.khataReceived, day1, 1000,
              timestamp: DateTime(2026, 11, 28, 11)),
          _event(CashFlowKind.khataLoan, day1, 500,
              timestamp: DateTime(2026, 11, 28, 12)),
          _event(CashFlowKind.vendorPayment, day1, 2000,
              timestamp: DateTime(2026, 11, 28, 13)),
          _event(CashFlowKind.expense, day1, 300,
              timestamp: DateTime(2026, 11, 28, 14)),
        ];

    test('totals, closing and tomorrow opening for one day', () {
      final s = summarizeDailyCash(day1, day1Events());
      expect(s.openingCash, 0);
      expect(s.hasHistory, isFalse);
      expect(s.cashSales, 5000);
      expect(s.cashSaleCount, 1);
      expect(s.khataReceived, 1000);
      expect(s.khataLoans, 500);
      expect(s.vendorPayments, 2000);
      expect(s.expenses, 300);
      expect(s.totalIn, 6000);
      expect(s.totalOut, 2800);
      expect(s.net, 3200);
      expect(s.closingCash, 3200);
      expect(s.tomorrowOpeningCash, 3200);
      expect(s.tomorrow, DateTime(2026, 11, 29));
    });

    test('opening chains from earlier days, so a vendor payment reduces tomorrow', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.vendorPayment, day2, 1200,
            timestamp: DateTime(2026, 11, 29, 9)),
      ];
      final s = summarizeDailyCash(day2, events);
      expect(s.openingCash, 3200);
      expect(s.hasHistory, isTrue);
      expect(s.closingCash, 2000);
      expect(s.tomorrowOpeningCash, 2000);
    });

    test('later-day events do not leak into an earlier day', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.cashSale, day2, 9999),
      ];
      final s = summarizeDailyCash(day1, events);
      expect(s.cashSales, 5000);
      expect(s.closingCash, 3200);
    });

    test('counted closing passes through and difference is computed', () {
      final s = summarizeDailyCash(day1, day1Events(), countedClosing: 3200);
      expect(s.countedClosing, 3200);
      expect(s.countedDifference, 0);
      final off = summarizeDailyCash(day1, day1Events(), countedClosing: 3000);
      expect(off.countedDifference, 200);
      final none = summarizeDailyCash(day1, day1Events());
      expect(none.countedClosing, isNull);
      expect(none.countedDifference, isNull);
    });

    test("today's detail list is newest first", () {
      final s = summarizeDailyCash(day1, day1Events());
      expect(s.todaysEvents.length, 5);
      expect(s.todaysEvents.first.kind, CashFlowKind.expense);
      expect(s.todaysEvents.last.kind, CashFlowKind.cashSale);
    });

    test('positive correction adds cash, negative removes it', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.adjustment, day1, 2000,
            timestamp: DateTime(2026, 11, 28, 15)),
        _event(CashFlowKind.adjustment, day1, -500,
            timestamp: DateTime(2026, 11, 28, 16)),
      ];
      final s = summarizeDailyCash(day1, events);
      expect(s.adjustmentsIn, 2000);
      expect(s.adjustmentInCount, 1);
      expect(s.adjustmentsOut, 500);
      expect(s.adjustmentOutCount, 1);
      expect(s.totalIn, 8000);
      expect(s.totalOut, 3300);
      expect(s.closingCash, 4700);
    });

    test('a correction on an earlier day carries into later openings', () {
      final events = [
        _event(CashFlowKind.adjustment, day1, 10000,
            timestamp: DateTime(2026, 11, 28, 9)),
      ];
      final s = summarizeDailyCash(day2, events);
      expect(s.openingCash, 10000);
      expect(s.hasHistory, isTrue);
      expect(s.closingCash, 10000);
    });
  });

  group('counted closing chains the opening', () {
    // v2.7.13: the cash counted when the mart closes IS the closing
    // cash, so tomorrow opens with it. Mirrors
    // tests/dailyCash.test.ts "counted closing chains the opening".
    final day1 = DateTime(2026, 11, 28);
    final day2 = DateTime(2026, 11, 29);
    final day3 = DateTime(2026, 11, 30);

    List<CashFlowEvent> day1Events() => [
          _event(CashFlowKind.cashSale, day1, 5000,
              timestamp: DateTime(2026, 11, 28, 10)),
          _event(CashFlowKind.khataReceived, day1, 1000,
              timestamp: DateTime(2026, 11, 28, 11)),
          _event(CashFlowKind.khataLoan, day1, 500,
              timestamp: DateTime(2026, 11, 28, 12)),
          _event(CashFlowKind.vendorPayment, day1, 2000,
              timestamp: DateTime(2026, 11, 28, 13)),
          _event(CashFlowKind.expense, day1, 300,
              timestamp: DateTime(2026, 11, 28, 14)),
        ];

    test('counted closing chains to the next day opening', () {
      final anchors = {DateTime(2026, 11, 28): 5000.0};
      final events = day1Events();
      final s1 = summarizeDailyCash(
        day1,
        events,
        countedClosingsByDay: anchors,
      );
      expect(s1.openingCash, 0);
      expect(s1.closingCash, 3200);
      expect(s1.countedClosing, 5000);
      expect(s1.countedDifference, 3200 - 5000);
      expect(s1.tomorrowOpeningCash, 5000);
      final s2 = summarizeDailyCash(
        day2,
        events,
        countedClosingsByDay: anchors,
      );
      expect(s2.openingCash, 5000);
      expect(s2.hasHistory, isTrue);
      expect(s2.closingCash, 5000);
      expect(s2.tomorrowOpeningCash, 5000);
    });

    test('no counted closing falls back to the computed chain', () {
      final events = day1Events();
      // A counted closing from the prior month never anchors this month.
      final october = {DateTime(2026, 10, 31): 9999.0};
      expect(
        summarizeDailyCash(day2, events, countedClosingsByDay: october)
            .openingCash,
        3200,
      );
      // A counted closing on a LATER day does not reach back.
      final later = {day2: 9999.0};
      final s1 = summarizeDailyCash(
        day1,
        events,
        countedClosingsByDay: later,
      );
      expect(s1.openingCash, 0);
      expect(s1.countedClosing, isNull);
      // An explicitly empty map is the same fallback.
      expect(
        summarizeDailyCash(day2, events, countedClosingsByDay: {})
            .openingCash,
        3200,
      );
    });

    test('vendor payment today still reduces tomorrow opening when no count exists', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.vendorPayment, day1, 1200,
            timestamp: DateTime(2026, 11, 28, 15)),
      ];
      final october = {DateTime(2026, 10, 31): 9999.0};
      final s = summarizeDailyCash(
        day2,
        events,
        countedClosingsByDay: october,
      );
      expect(s.openingCash, 3200 - 1200);
      expect(s.closingCash, 3200 - 1200);
    });

    test('with a counted closing, today payment is already reflected in the count', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.vendorPayment, day1, 1200,
            timestamp: DateTime(2026, 11, 28, 15)),
      ];
      final anchors = {DateTime(2026, 11, 28): 5000.0};
      final s = summarizeDailyCash(
        day2,
        events,
        countedClosingsByDay: anchors,
      );
      expect(s.openingCash, 5000);
    });

    test('month-start opening is zero despite a counted November closing', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.cashSale, DateTime(2026, 12, 1), 5000,
            timestamp: DateTime(2026, 12, 1, 10)),
      ];
      final anchors = {DateTime(2026, 11, 30): 5000.0};
      final s1 = summarizeDailyCash(
        DateTime(2026, 12, 1),
        events,
        countedClosingsByDay: anchors,
      );
      expect(s1.openingCash, 0);
      expect(s1.hasHistory, isFalse);
      expect(s1.closingCash, 5000);
    });

    test('Dec 1 to Dec 2 worked example: recorded count chains', () {
      final dec1 = DateTime(2026, 12, 1);
      final dec2 = DateTime(2026, 12, 2);
      final events = [
        _event(CashFlowKind.khataReceived, dec1, 5,
            timestamp: DateTime(2026, 12, 1, 10)),
        _event(CashFlowKind.khataLoan, dec1, 600,
            timestamp: DateTime(2026, 12, 1, 11)),
      ];
      final anchors = {dec1: 14300.0};
      final s1 = summarizeDailyCash(
        dec1,
        events,
        countedClosingsByDay: anchors,
      );
      expect(s1.openingCash, 0);
      expect(s1.net, -595);
      expect(s1.closingCash, -595);
      expect(s1.countedClosing, 14300);
      expect(s1.countedDifference, -595 - 14300);
      expect(s1.tomorrowOpeningCash, 14300);
      final s2 = summarizeDailyCash(
        dec2,
        events,
        countedClosingsByDay: anchors,
      );
      expect(s2.openingCash, 14300);
      expect(s2.hasHistory, isTrue);
      expect(s2.closingCash, 14300);
      expect(s2.countedClosing, isNull);
    });

    test('latest counted day anchors; nets after it still count', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.cashSale, day2, 100,
            timestamp: DateTime(2026, 11, 29, 9)),
      ];
      final both = {
        DateTime(2026, 11, 28): 5000.0,
        DateTime(2026, 11, 29): 9000.0,
      };
      expect(
        summarizeDailyCash(day3, events, countedClosingsByDay: both)
            .openingCash,
        9000,
      );
      final onlyDay1 = {DateTime(2026, 11, 28): 5000.0};
      expect(
        summarizeDailyCash(day3, events, countedClosingsByDay: onlyDay1)
            .openingCash,
        5100,
      );
    });
  });

  group('opening online sums each earlier day: take minus outflows (v2.7.31)',
      () {
    // v2.7.31 (supersedes the v2.7.29 events-only sum and the v2.7.25
    // anchor design): a Daily Closing record holds ONLY its own day's
    // amounts, so no record anchors or supersedes earlier days.
    // Opening online is the SUM over all earlier days in the month,
    // from the 1st, of [that day's take − that day's online outflows]
    // — the app sums the days and subtracts the outflows. A day's
    // take is the larger of its typed closing onlineAmount (via
    // onlineClosingAmountsByDay) and its computed online in. The
    // tests below pass no typed takes, so they pin the computed-in
    // leg; the typed-take leg is covered in
    // online_daily_closing_test.dart. The cash chain keeps its own
    // counted-closing anchor untouched.
    final dec1 = DateTime(2026, 12, 1);
    final dec2 = DateTime(2026, 12, 2);
    final dec3 = DateTime(2026, 12, 3);

    test('shopkeeper case: Dec 1 online 700 + Dec 2 online 2,070 opens Dec 3 at 2,770',
        () {
      final onlineEvents = [
        _event(CashFlowKind.onlineSale, dec1, 700,
            timestamp: DateTime(2026, 12, 1, 10)),
        _event(CashFlowKind.onlineSale, dec2, 2070,
            timestamp: DateTime(2026, 12, 2, 11)),
      ];
      // Closing records exist for both days, as on the shopkeeper's
      // phone — they must not anchor or replace the computed chain.
      final s = summarizeDailyCash(
        dec3,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0, dec2: 15030.0},
        onlineEvents: onlineEvents,
      );
      expect(s.openingOnline, 2770);
      // The cash chain still uses its counted-closing anchor.
      expect(s.openingCash, 15030);
      // Expected stays drawer-only: online never enters closingCash.
      expect(s.closingCash, 15030);
      // Dec 2 opens at Dec 1's net alone.
      final s2 = summarizeDailyCash(
        dec2,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0},
        onlineEvents: onlineEvents,
      );
      expect(s2.openingOnline, 700);
    });

    test('online outflows on earlier days subtract from the chain', () {
      final onlineEvents = [
        _event(CashFlowKind.onlineSale, dec1, 700,
            timestamp: DateTime(2026, 12, 1, 10)),
        _event(CashFlowKind.onlineSale, dec2, 2070,
            timestamp: DateTime(2026, 12, 2, 11)),
        // A 500 online vendor payment on Dec 2 comes off the sum.
        _event(CashFlowKind.onlineVendorPayment, dec2, 500,
            timestamp: DateTime(2026, 12, 2, 12)),
        // The target day's own movements never enter its opening.
        _event(CashFlowKind.onlineSale, dec3, 999,
            timestamp: DateTime(2026, 12, 3, 10)),
      ];
      final s = summarizeDailyCash(
        dec3,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0, dec2: 15030.0},
        onlineEvents: onlineEvents,
      );
      // Nets, not sales only: 700 + 2070 − 500.
      expect(s.openingOnline, 2270);
    });

    test('no closing records at all: identical computed chain, not 0', () {
      final onlineEvents = [
        _event(CashFlowKind.onlineSale, dec1, 700,
            timestamp: DateTime(2026, 12, 1, 10)),
      ];
      final withRecords = summarizeDailyCash(
        dec2,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0},
        onlineEvents: onlineEvents,
      );
      final withoutRecords = summarizeDailyCash(
        dec2,
        <CashFlowEvent>[],
        onlineEvents: onlineEvents,
      );
      // The cash counted map never seeds the online opening: with or
      // without it the computed chain is identical. Typed online
      // takes arrive only via onlineClosingAmountsByDay (covered in
      // online_daily_closing_test.dart).
      expect(withRecords.openingOnline, 700);
      expect(withoutRecords.openingOnline, 700);
    });

    test('without online events the opening online is 0', () {
      final s = summarizeDailyCash(
        dec2,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0},
      );
      expect(s.openingCash, 13600);
      expect(s.openingOnline, 0);
    });

    test('a day with no online take still chains its neighbours', () {
      final s = summarizeDailyCash(
        dec3,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 5000.0},
        onlineEvents: [
          _event(CashFlowKind.onlineSale, dec2, 250,
              timestamp: DateTime(2026, 12, 2, 10)),
        ],
      );
      expect(s.openingCash, 5000);
      expect(s.openingOnline, 250);
    });

    test('a prior-month online net never enters the new month', () {
      final nov30 = DateTime(2026, 11, 30);
      final s = summarizeDailyCash(
        dec1,
        <CashFlowEvent>[],
        countedClosingsByDay: {nov30: 5000.0},
        onlineEvents: [
          _event(CashFlowKind.onlineSale, nov30, 700,
              timestamp: DateTime(2026, 11, 30, 10)),
        ],
      );
      expect(s.openingCash, 0);
      expect(s.openingOnline, 0);
    });

    test('typed online takes never move the cash chain', () {
      final s = summarizeDailyCash(
        dec2,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 5000.0},
        onlineEvents: const <CashFlowEvent>[],
        onlineClosingAmountsByDay: {dec1: 700.0},
      );
      // Cash still follows its counted-closing anchor; the typed
      // online take feeds only the online opening.
      expect(s.openingCash, 5000);
      expect(s.openingOnline, 700);
      expect(s.closingCash, 5000);
    });
  });

  group('countedClosingsByDay', () {
    List<DailyClosingModel> closings() => [
          DailyClosingModel(
            id: 'c1',
            date: '2026-11-28',
            total: 100,
            cashAmount: 100,
            timestamp: '2026-11-28T20:00:00',
          ),
          DailyClosingModel(
            id: 'c2',
            date: '2026-11-28',
            total: 700,
            timestamp: '2026-11-28T21:00:00',
          ),
          DailyClosingModel(
            id: 'c3',
            date: '2026-11-29',
            total: 0,
            timestamp: '2026-11-29T21:00:00',
          ),
          DailyClosingModel(
            id: 'c4',
            date: 'not-a-date',
            total: 9999,
            cashAmount: 9999,
            timestamp: '2026-11-29T21:00:00',
          ),
        ];

    test('latest record wins, cash amount preferred, non-positive ignored', () {
      final map = countedClosingsByDay(closings());
      expect(map[DateTime(2026, 11, 28)], 700);
      expect(map.containsKey(DateTime(2026, 11, 29)), isFalse);
      expect(map.length, 1);
    });

    test('countedClosingForDay agrees with the map', () {
      expect(
        countedClosingForDay(closings(), DateTime(2026, 11, 28)),
        700,
      );
      expect(
        countedClosingForDay(closings(), DateTime(2026, 11, 29)),
        isNull,
      );
    });
  });

  group('latestClosingForDay', () {
    test('latest record wins, malformed keys skipped, other days null', () {
      final closings = [
        DailyClosingModel(
          id: 'early',
          date: '2026-12-01',
          total: 100,
          cashAmount: 100,
          timestamp: '2026-12-01T20:00:00',
        ),
        DailyClosingModel(
          id: 'late',
          date: '2026-12-01',
          total: 14300,
          cashAmount: 13600,
          onlineAmount: 700,
          timestamp: '2026-12-01T21:00:00',
        ),
        DailyClosingModel(
          id: 'bad-date',
          date: 'not-a-date',
          total: 9999,
          cashAmount: 9999,
          timestamp: '2026-12-01T22:00:00',
        ),
      ];
      final record = latestClosingForDay(closings, DateTime(2026, 12, 1));
      expect(record?.id, 'late');
      expect(record?.cashAmount, 13600);
      expect(record?.onlineAmount, 700);
      expect(
        latestClosingForDay(closings, DateTime(2026, 12, 2)),
        isNull,
      );
    });

    test('same record feeds Counted and the card rows (Dec 1 case)', () {
      final closings = [
        DailyClosingModel(
          id: 'dec1',
          date: '2026-12-01',
          total: 14300,
          cashAmount: 13600,
          onlineAmount: 700,
          timestamp: '2026-12-01T21:00:00',
        ),
      ];
      final day = DateTime(2026, 12, 1);
      // Counted is the record's cash part (drawer cash only).
      expect(countedClosingForDay(closings, day), 13600);
      // The rows read the same record's split.
      final record = latestClosingForDay(closings, day);
      expect(record?.cashAmount, 13600);
      expect(record?.onlineAmount, 700);
      expect(record?.total, 14300);
    });
  });

  group('DailyCashAdjustment.fromMap', () {
    test('parses signed amounts and keeps the reason', () {
      final a = DailyCashAdjustment.fromMap('k1', {
        'amount': -750,
        'reason': 'Cash taken home',
        'timestamp': '2026-11-28T12:00:00.000',
      });
      expect(a.id, 'k1');
      expect(a.amount, -750);
      expect(a.reason, 'Cash taken home');
      expect(a.timestamp, '2026-11-28T12:00:00.000');
    });

    test('string amounts and missing fields do not crash', () {
      final a = DailyCashAdjustment.fromMap('k2', {'amount': '250.5'});
      expect(a.amount, 250.5);
      expect(a.reason, '');
      final empty = DailyCashAdjustment.fromMap('k3', {});
      expect(empty.amount, 0);
    });
  });

  group('previous-day cash', () {
    test('Cash (Previous Day) is drawer cash, bucketed to the previous day', () {
      expect(isCashMethod('Cash (Previous Day)'), isTrue);
      // Old stored value is the same method (v2.7.28 rename).
      expect(isCashMethod('Cash (Tomorrow)'), isTrue);
      expect(isPreviousDayCashMethod('Cash (Previous Day)'), isTrue);
      expect(isPreviousDayCashMethod('Cash (Tomorrow)'), isTrue);
      expect(isPreviousDayCashMethod('Cash'), isFalse);
      // A previous-day vendor payment dated Dec 2 counts on Dec 1, not
      // Dec 2 or Dec 3 (the user example: entered on the 3rd, it counts
      // on the 2nd).
      final events = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'payment_method': 'Cash (Previous Day)',
              'timestamp': '2026-12-02T09:45:00',
              'amount': 200,
            },
          ]),
        ],
        khata: const [],
        customerNames: const {},
        adjustments: const [],
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 1), events).vendorPayments,
        200,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 2), events).vendorPayments,
        0,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 3), events).vendorPayments,
        0,
      );
      // The old stored label buckets identically — no data migration.
      final legacyEvents = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'payment_method': 'Cash (Tomorrow)',
              'timestamp': '2026-12-02T09:45:00',
              'amount': 200,
            },
          ]),
        ],
        khata: const [],
        customerNames: const {},
        adjustments: const [],
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 1), legacyEvents)
            .vendorPayments,
        200,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 2), legacyEvents)
            .vendorPayments,
        0,
      );
    });

    test('opening chain recomputes: the payment lowers the previous day, and the next day opens from that closing', () {
      // Day 1: 5000 cash sale. A 2000 previous-day vendor payment dated
      // day 2 counts on day 1: day 1's closing is 3000; day 2 opens at
      // 3000 with 0 on its own row — the payment reaches day 2 only
      // through day 1's closing, never by landing on day 2 directly.
      final day1 = DateTime(2026, 11, 28);
      final day2 = DateTime(2026, 11, 29);
      final events = buildCashFlowEvents(
        sales: [_sale(total: 5000)],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'payment_method': 'Cash (Previous Day)',
              'timestamp': '2026-11-29T13:00:00',
              'amount': 2000,
            },
          ]),
        ],
        khata: const [],
        customerNames: const {},
        adjustments: const [],
      );
      expect(summarizeDailyCash(day1, events).vendorPayments, 2000);
      expect(summarizeDailyCash(day1, events).closingCash, 3000);
      expect(summarizeDailyCash(day2, events).openingCash, 3000);
      expect(summarizeDailyCash(day2, events).vendorPayments, 0);
    });

    test('previous-day shift into the prior month never enters the new month', () {
      // Payment dated Dec 1 with the previous-day method counts on
      // Nov 30; December views never see it (existing month-boundary
      // chain rule, unchanged by v2.7.28).
      final events = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'payment_method': 'Cash (Previous Day)',
              'timestamp': '2026-12-01T09:45:00',
              'amount': 200,
            },
          ]),
        ],
        khata: const [],
        customerNames: const {},
        adjustments: const [],
      );
      expect(
        summarizeDailyCash(DateTime(2026, 11, 30), events).vendorPayments,
        200,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 1), events).vendorPayments,
        0,
      );
    });

    test('legacy stored value renders as the new label', () {
      expect(displayPaymentMethod('Cash (Tomorrow)'), 'Cash (Previous Day)');
      expect(
        displayPaymentMethod(' cash (tomorrow) '),
        'Cash (Previous Day)',
      );
      expect(
        displayPaymentMethod('Cash (Previous Day)'),
        'Cash (Previous Day)',
      );
      expect(displayPaymentMethod('Cash'), 'Cash');
      expect(displayPaymentMethod('JazzCash'), 'JazzCash');
    });
  });

  group('khataEntryMovesCash', () {
    test('manual cash loan deducts; sale-linked credit loan does not', () {
      expect(
        khataEntryMovesCash(type: 'LOAN', paymentMethod: 'Cash', saleId: null),
        isTrue,
      );
      expect(
        khataEntryMovesCash(
          type: 'LOAN',
          paymentMethod: 'Credit / Loan',
          saleId: null,
        ),
        isTrue,
      );
      expect(
        khataEntryMovesCash(
          type: 'LOAN',
          paymentMethod: 'Credit / Loan',
          saleId: 42,
        ),
        isFalse,
      );
      expect(
        khataEntryMovesCash(
          type: 'LOAN',
          paymentMethod: 'Khata Bill #12',
          saleId: null,
        ),
        isFalse,
      );
      expect(
        khataEntryMovesCash(
          type: 'PAYMENT',
          paymentMethod: 'Cash',
          saleId: null,
        ),
        isTrue,
      );
      expect(
        khataEntryMovesCash(
          type: 'PAYMENT',
          paymentMethod: 'Bank Transfer',
          saleId: null,
        ),
        isFalse,
      );
    });
  });

  group('monthly reset', () {
    // Mirrors tests/dailyCash.test.ts "monthly reset". The Nov 28
    // fixture nets +3200 (sales 5000, Wasool 1000, Udhaar 500,
    // vendor 2000, expense 300).
    final oct31 = DateTime(2026, 10, 31);
    final nov28 = DateTime(2026, 11, 28);
    final nov29 = DateTime(2026, 11, 29);
    final nov30 = DateTime(2026, 11, 30);
    final dec1 = DateTime(2026, 12, 1);
    final dec2 = DateTime(2026, 12, 2);

    List<CashFlowEvent> monthlyEvents() => [
          _event(CashFlowKind.cashSale, nov28, 5000,
              timestamp: DateTime(2026, 11, 28, 10)),
          _event(CashFlowKind.khataReceived, nov28, 1000,
              timestamp: DateTime(2026, 11, 28, 11)),
          _event(CashFlowKind.khataLoan, nov28, 500,
              timestamp: DateTime(2026, 11, 28, 12)),
          _event(CashFlowKind.vendorPayment, nov28, 2000,
              timestamp: DateTime(2026, 11, 28, 13)),
          _event(CashFlowKind.expense, nov28, 300,
              timestamp: DateTime(2026, 11, 28, 14)),
          // An October cash sale: must never enter a November opening.
          _event(CashFlowKind.cashSale, oct31, 9999,
              timestamp: DateTime(2026, 10, 31, 10)),
          // A manual cash Udhaar on Nov 30.
          _event(CashFlowKind.khataLoan, nov30, 13103,
              timestamp: DateTime(2026, 11, 30, 10)),
          // First December trading: a cash sale on Dec 1.
          _event(CashFlowKind.cashSale, dec1, 5000,
              timestamp: DateTime(2026, 12, 1, 10)),
        ];

    test('the 1st opens at zero despite a negative November', () {
      final events = monthlyEvents();
      final s30 = summarizeDailyCash(nov30, events);
      expect(s30.openingCash, 3200);
      expect(s30.closingCash, 3200 - 13103);
      final s1 = summarizeDailyCash(dec1, events);
      expect(s1.openingCash, 0);
      expect(s1.hasHistory, isFalse);
      expect(s1.cashSales, 5000);
      expect(s1.closingCash, 5000);
    });

    test('a day opening counts its own month only', () {
      final events = monthlyEvents();
      expect(summarizeDailyCash(nov29, events).openingCash, 3200);
      expect(summarizeDailyCash(dec2, events).openingCash, 5000);
      expect(summarizeDailyCash(dec2, events).hasHistory, isTrue);
      final oct = summarizeDailyCash(oct31, events);
      expect(oct.openingCash, 0);
      expect(oct.closingCash, 9999);
    });

    test('a late prior-month entry counts to the prior month only', () {
      final events = [
        ...monthlyEvents(),
        // An October entry recorded after December began.
        _event(CashFlowKind.cashSale, DateTime(2026, 10, 15), 777,
            timestamp: DateTime(2026, 10, 15, 9)),
      ];
      expect(summarizeDailyCash(dec2, events).openingCash, 5000);
      expect(summarizeDailyCash(nov29, events).openingCash, 3200);
      expect(summarizeDailyCash(oct31, events).closingCash, 9999 + 777);
    });

    test('adjustments respect the month boundary', () {
      final events = [
        ...monthlyEvents(),
        // Pre-month correction: excluded from November and December.
        _event(CashFlowKind.adjustment, oct31, 10000,
            timestamp: DateTime(2026, 10, 31, 12)),
        // December correction: included from Dec 2 onward.
        _event(CashFlowKind.adjustment, dec1, -500,
            timestamp: DateTime(2026, 12, 1, 12)),
      ];
      expect(summarizeDailyCash(nov29, events).openingCash, 3200);
      expect(summarizeDailyCash(dec2, events).openingCash, 4500);
      expect(summarizeDailyCash(dec1, events).adjustmentsOut, 500);
    });
  });

  group('previous month summary', () {
    List<CashFlowEvent> novemberEvents() => [
          _event(CashFlowKind.cashSale, DateTime(2026, 11, 28), 5000),
          _event(CashFlowKind.khataReceived, DateTime(2026, 11, 28), 1000),
          _event(CashFlowKind.khataLoan, DateTime(2026, 11, 28), 500),
          _event(CashFlowKind.vendorPayment, DateTime(2026, 11, 28), 2000),
          _event(CashFlowKind.expense, DateTime(2026, 11, 28), 300),
          _event(CashFlowKind.khataLoan, DateTime(2026, 11, 30), 13103),
        ];

    List<DailyClosingModel> novemberClosings() => [
          DailyClosingModel(
            id: 'c1',
            date: '2026-11-28',
            total: 6000,
            timestamp: '2026-11-28T20:00:00',
          ),
          DailyClosingModel(
            id: 'c2',
            date: '2026-11-30',
            total: 6000,
            cashAmount: 5000,
            timestamp: '2026-11-30T21:00:00',
          ),
        ];

    test('totals, closing, counted, difference', () {
      final s = summarizeMonthCash(
        DateTime(2026, 11, 1),
        novemberEvents(),
        novemberClosings(),
      );
      expect(s.month, DateTime(2026, 11, 1));
      expect(s.cashIn, 6000);
      expect(s.cashOut, 2800 + 13103);
      expect(s.net, 6000 - 15903);
      expect(s.expectedClosing, 6000 - 15903);
      expect(s.countedClosing, 5000);
      expect(s.countedDifference, 6000 - 15903 - 5000);
      expect(s.hasActivity, isTrue);
      // Any day in the month selects the same month.
      final mid = summarizeMonthCash(
        DateTime(2026, 11, 15),
        novemberEvents(),
        novemberClosings(),
      );
      expect(mid.month, DateTime(2026, 11, 1));
    });

    test('a month with nothing: zeros, no activity', () {
      final s = summarizeMonthCash(
        DateTime(2026, 9, 1),
        novemberEvents(),
        novemberClosings(),
      );
      expect(s.hasActivity, isFalse);
      expect(s.net, 0);
      expect(s.countedClosing, isNull);
      expect(s.countedDifference, isNull);
    });

    test('previousMonthOf handles year boundaries', () {
      expect(previousMonthOf(DateTime(2026, 1, 15)), DateTime(2025, 12, 1));
      expect(previousMonthOf(DateTime(2026, 12, 15)), DateTime(2026, 11, 1));
    });
  });

  group('dashboardClosingDay', () {
    final nov30 = DateTime(2026, 11, 30);

    test('no activity at all: null', () {
      expect(dashboardClosingDay([], [], DateTime(2026, 12, 1)), isNull);
    });

    test('latest day in the current month wins', () {
      final events = [
        _event(CashFlowKind.khataLoan, nov30, 13103),
      ];
      expect(
        dashboardClosingDay(events, [], DateTime(2026, 11, 30)),
        nov30,
      );
      expect(
        dashboardClosingDay(
          [...events, _event(CashFlowKind.cashSale, DateTime(2026, 12, 2), 5000)],
          [],
          DateTime(2026, 12, 3),
        ),
        DateTime(2026, 12, 2),
      );
    });

    test('new month with no activity yet: the month-start baseline', () {
      final events = [
        _event(CashFlowKind.khataLoan, nov30, 13103),
      ];
      expect(
        dashboardClosingDay(events, [], DateTime(2026, 12, 1)),
        DateTime(2026, 12, 1),
      );
      expect(
        dashboardClosingDay(events, [], DateTime(2026, 12, 3)),
        DateTime(2026, 12, 1),
      );
    });
  });

  group('totalSaleInclDrawerCash', () {
    DailyCashSummary summary({
      double cashSales = 0,
      double khataReceived = 0,
      double khataLoans = 0,
      double vendorPayments = 0,
      double expenses = 0,
      double? countedClosing,
    }) {
      return DailyCashSummary(
        day: DateTime(2026, 12, 1),
        openingCash: 0,
        cashSales: cashSales,
        cashSaleCount: 0,
        khataReceived: khataReceived,
        khataReceivedCount: 0,
        khataLoans: khataLoans,
        khataLoanCount: 0,
        vendorPayments: vendorPayments,
        vendorPaymentCount: 0,
        expenses: expenses,
        expenseCount: 0,
        adjustmentsIn: 0,
        adjustmentInCount: 0,
        adjustmentsOut: 0,
        adjustmentOutCount: 0,
        countedClosing: countedClosing,
        todaysEvents: const [],
        hasHistory: false,
      );
    }

    test('worked example: recorded + counted pile minus cash bills and wasool plus payouts', () {
      // Recorded 6,510 + counted 14,300 − 0 cash bills − 5 wasool
      // + 600 out = 21,405.
      final s = summary(
        khataReceived: 5,
        vendorPayments: 600,
        countedClosing: 14300,
      );
      expect(totalSaleInclDrawerCash(s, 6510), 21405);
    });

    test('recorded cash bills are deducted to avoid double-counting', () {
      final s = summary(
        cashSales: 2000,
        khataReceived: 500,
        countedClosing: 10000,
      );
      // Unrecorded = 10000 − 2000 − 500 + 0 = 7500; total = 3000 + 7500.
      expect(totalSaleInclDrawerCash(s, 3000), 10500);
    });

    test('negative unrecorded cash clamps to zero', () {
      final s = summary(
        cashSales: 9000,
        countedClosing: 1000,
      );
      // Unrecorded = 1000 − 9000 = −8000 → clamped; total = recorded.
      expect(totalSaleInclDrawerCash(s, 9000), 9000);
    });

    test('no counted closing: null, the card hides the row', () {
      final s = summary(cashSales: 1000);
      expect(totalSaleInclDrawerCash(s, 1000), isNull);
    });
  });
}
