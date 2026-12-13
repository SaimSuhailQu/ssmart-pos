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

    test('the display label for saved cash still buckets as saved cash',
        () {
      // 'Cash (Saved / Prev. Day)' is the DISPLAY form and must
      // never be stored — but if any writer ever stores it, the
      // record must bucket as saved cash rather than vanishing
      // from every bucket.
      expect(isPreviousDayCashMethod('Cash (Saved / Prev. Day)'), isTrue);
      expect(isCashMethod('Cash (Saved / Prev. Day)'), isTrue);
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
      // The 1,000 Wasool is older (no same-day flag): it counts in
      // previous cash, never in today's cash in (v2.7.113) — so the
      // Wasool row is 0 and the total in is bills only. The closing
      // balance keeps the money: it is previous cash, not lost cash.
      expect(s.khataReceived, 0);
      expect(s.khataReceivedOlder, 1000);
      expect(s.khataLoans, 500);
      expect(s.vendorPayments, 2000);
      expect(s.expenses, 300);
      expect(s.totalIn, 5000);
      expect(s.totalOut, 2800);
      expect(s.net, 2200);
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
      // Today-scoped till gap: counted − expected (3200). Negative
      // means short; the old sign (expected − counted) is gone.
      expect(off.countedDifference, -200);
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
      // Today's cash in excludes the older 1,000 Wasool (v2.7.113):
      // bills 5,000 + corrections 2,000.
      expect(s.totalIn, 7000);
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
      // The take recovers the unbilled sales: the carried balance is
      // the take itself (no corrections in these events).
      expect(s1.closingCash, 5000);
      expect(s1.countedClosing, 5000);
      // Till gap: counted 5000 − expected 3200 = +1800 unbilled.
      expect(s1.countedDifference, 1800);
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
      // Today's net excludes the older 5 Wasool (v2.7.113): the
      // 600 loan is the only outflow. The counted difference is
      // untouched — the till check still reads the recorded flows.
      expect(s1.net, -600);
      // The take recovers the unbilled sales: the carried balance is
      // the take (14300), not the computed net.
      expect(s1.closingCash, 14300);
      expect(s1.countedClosing, 14300);
      expect(s1.countedDifference, 14300 - -595);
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

    test('closed days net their takes to the pool; nets after the last take still count', () {
      final events = [
        ...day1Events(),
        _event(CashFlowKind.cashSale, day2, 100,
            timestamp: DateTime(2026, 11, 29, 9)),
      ];
      final both = {
        DateTime(2026, 11, 28): 5000.0,
        DateTime(2026, 11, 29): 9000.0,
      };
      // Pool rule (v2.7.44): takes are today's cash only, excluding
      // carried-over cash, so each closed day nets its take: 5000 +
      // 9000. The old latest-anchor design is superseded.
      expect(
        summarizeDailyCash(day3, events, countedClosingsByDay: both)
            .openingCash,
        14000,
      );
      final onlyDay1 = {DateTime(2026, 11, 28): 5000.0};
      expect(
        summarizeDailyCash(day3, events, countedClosingsByDay: onlyDay1)
            .openingCash,
        5100,
      );
    });
  });

  group('opening online follows the pool rule (v2.7.44)', () {
    // v2.7.44 supersedes the v2.7.31 take-max design: a closed day
    // contributes its TYPED online take minus its online outflows,
    // an unclosed day its computed online in minus its outflows.
    // Takes are typed through onlineClosingAmountsByDay (or the
    // closing records in production); a cash-only counted map
    // contributes a zero online take for its days. The cash pool
    // sums takes the same way: each closed day nets today's cash
    // only, excluding carried-over cash.
    final dec1 = DateTime(2026, 12, 1);
    final dec2 = DateTime(2026, 12, 2);
    final dec3 = DateTime(2026, 12, 3);

    Map<DateTime, double> typedOnlineTakes() => {
          dec1: 700.0,
          dec2: 2070.0,
        };

    test('shopkeeper case: typed takes 700 + 2,070 open Dec 3 at 2,770', () {
      final onlineEvents = [
        _event(CashFlowKind.onlineSale, dec1, 700,
            timestamp: DateTime(2026, 12, 1, 10)),
        _event(CashFlowKind.onlineSale, dec2, 2070,
            timestamp: DateTime(2026, 12, 2, 11)),
      ];
      final s = summarizeDailyCash(
        dec3,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0, dec2: 15030.0},
        onlineEvents: onlineEvents,
        onlineClosingAmountsByDay: typedOnlineTakes(),
      );
      expect(s.openingOnline, 2770);
      // The cash pool sums the takes: today's cash only each day.
      expect(s.openingCash, 28630);
      expect(s.closingCash, 28630);
      // Dec 2 opens at Dec 1's take alone.
      final s2 = summarizeDailyCash(
        dec2,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0},
        onlineEvents: onlineEvents,
        onlineClosingAmountsByDay: typedOnlineTakes(),
      );
      expect(s2.openingOnline, 700);
      expect(s2.openingCash, 13600);
    });

    test('a cash-only counted map contributes a zero online take', () {
      // No onlineClosingAmountsByDay: the Dec 1 take carries online
      // 0, so the computed online in does NOT seed the opening. In
      // production the records map always carries the typed split.
      final s = summarizeDailyCash(
        dec3,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 13600.0, dec2: 15030.0},
        onlineEvents: [
          _event(CashFlowKind.onlineSale, dec1, 700,
              timestamp: DateTime(2026, 12, 1, 10)),
          _event(CashFlowKind.onlineSale, dec2, 2070,
              timestamp: DateTime(2026, 12, 2, 11)),
        ],
      );
      expect(s.openingOnline, 0);
      expect(s.openingCash, 28630);
    });

    test('online outflows on earlier days subtract from the typed take', () {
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
        onlineClosingAmountsByDay: typedOnlineTakes(),
      );
      // 700 + 2070 − 500.
      expect(s.openingOnline, 2270);
    });

    test('no closing records at all: pure computed chain', () {
      final onlineEvents = [
        _event(CashFlowKind.onlineSale, dec1, 700,
            timestamp: DateTime(2026, 12, 1, 10)),
      ];
      final withoutRecords = summarizeDailyCash(
        dec2,
        <CashFlowEvent>[],
        onlineEvents: onlineEvents,
      );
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
      // Cash still follows its pool chain; the typed online take
      // feeds only the online opening.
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

  group('saved cash (v2.7.44 no-shift)', () {
    test('Cash (Previous Day) is drawer cash, bucketed to its entry date as saved cash', () {
      expect(isCashMethod('Cash (Previous Day)'), isTrue);
      // Old stored value is the same method (v2.7.28 rename).
      expect(isCashMethod('Cash (Tomorrow)'), isTrue);
      expect(isPreviousDayCashMethod('Cash (Previous Day)'), isTrue);
      expect(isPreviousDayCashMethod('Cash (Tomorrow)'), isTrue);
      expect(isPreviousDayCashMethod('Cash'), isFalse);
      // A previous-day vendor payment dated Dec 2 stays on Dec 2
      // (v2.7.44: no day-shift for outflows) as a saved-cash outflow:
      // it deducts from the Cash Pool on its entry date and never
      // lands on Dec 1 or Dec 3.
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
        0,
      );
      final dec2 = summarizeDailyCash(DateTime(2026, 12, 2), events);
      expect(dec2.vendorPayments, 200);
      expect(dec2.savedCashOut, 200);
      expect(dec2.todayCashOut, 0);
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
        0,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 2), legacyEvents)
            .vendorPayments,
        200,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 2), legacyEvents)
            .savedCashOut,
        200,
      );
    });

    test('a saved-cash payment lowers the next day through the pool, never by shifting', () {
      // Day 1: 5000 cash sale. A 2000 saved-cash vendor payment
      // dated day 2 stays on day 2: day 1 closes at 5000, day 2
      // opens at 5000 and closes at 3000 after the saved payout.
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
      expect(summarizeDailyCash(day1, events).vendorPayments, 0);
      expect(summarizeDailyCash(day1, events).closingCash, 5000);
      expect(summarizeDailyCash(day2, events).openingCash, 5000);
      expect(summarizeDailyCash(day2, events).vendorPayments, 2000);
      expect(summarizeDailyCash(day2, events).savedCashOut, 2000);
      expect(summarizeDailyCash(day2, events).closingCash, 3000);
    });

    test('saved-cash payment on Dec 1 never enters November', () {
      // Payment dated Dec 1 with the saved-cash method stays on
      // Dec 1; November views never see it (existing month-boundary
      // chain rule, unchanged by v2.7.44).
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
        0,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 1), events).vendorPayments,
        200,
      );
    });

    test('khata entries keep their timestamp-day placement', () {
      // No read-side day-shift exists for khata entries: a Wasool
      // recorded with the saved-cash method counts on its timestamp
      // day. Only vendor/expense/loan OUTFLOWS use the saved bucket.
      final events = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: [
          KhataCashEntry(
            customerId: '1',
            key: 'k1',
            type: 'PAYMENT',
            amount: 5310,
            paymentMethod: 'Cash (Previous Day)',
            timestamp: '2026-12-03T10:00:00',
          ),
        ],
        customerNames: const {},
        adjustments: const [],
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 2), events).khataReceived,
        0,
      );
      // The entry is older Wasool (no same-day flag): it still lands
      // on its timestamp day — in the previous-cash leg, not in
      // today's cash in (v2.7.113).
      expect(
        summarizeDailyCash(DateTime(2026, 12, 3), events).khataReceived,
        0,
      );
      expect(
        summarizeDailyCash(DateTime(2026, 12, 3), events)
            .khataReceivedOlder,
        5310,
      );
    });

    test('legacy stored value renders as the saved-cash label', () {
      expect(
        displayPaymentMethod('Cash (Tomorrow)'),
        'Cash (Saved / Prev. Day)',
      );
      expect(
        displayPaymentMethod(' cash (tomorrow) '),
        'Cash (Saved / Prev. Day)',
      );
      expect(
        displayPaymentMethod('Cash (Previous Day)'),
        'Cash (Saved / Prev. Day)',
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

  group('DayAccounting unified model (v2.7.44)', () {
    DayAccounting parts({
      double openingCash = 0,
      double openingOnline = 0,
      double cashBills = 0,
      double onlineBills = 0,
      double udhaarBills = 0,
      double khataWasoolCash = 0,
      double khataWasoolOnline = 0,
      double todayCashOut = 0,
      double savedCashOut = 0,
      double onlineOut = 0,
      double? closingCash,
      double? closingOnline,
    }) {
      return DayAccounting.fromParts(
        day: DateTime(2026, 12, 4),
        cashBills: cashBills,
        onlineBills: onlineBills,
        udhaarBills: udhaarBills,
        khataWasoolCash: khataWasoolCash,
        khataWasoolOnline: khataWasoolOnline,
        todayCashOut: todayCashOut,
        savedCashOut: savedCashOut,
        onlineOut: onlineOut,
        closingCash: closingCash,
        closingOnline: closingOnline,
        openingCash: openingCash,
        openingOnline: openingOnline,
      );
    }

    test('Dec 4 regression: exact spec figures, hero equals closing headline', () {
      final a = parts(
        openingCash: 15640,
        openingOnline: -2650,
        udhaarBills: 14750,
        khataWasoolCash: 12900,
        onlineOut: 2000,
        closingCash: 18000,
        closingOnline: 500,
      );
      expect(a.hasClosing, isTrue);
      expect(a.extraCashSales, 5100);
      expect(a.effectiveCashSales, 5100);
      // Today's cash in is bills + unbilled only (v2.7.113): the
      // 12,900 older Wasool is previous cash, not today's cash in.
      // The balance keeps it whole (33,640) — only the bucket moves.
      expect(a.effectiveCashIn, 5100);
      expect(a.extraOnlineSales, 500);
      expect(a.effectiveOnlineSales, 500);
      expect(a.effectiveOnlineIn, 500);
      expect(a.totalSale, 20350);
      expect(a.cashShortage, 0);
      expect(a.onlineShortage, 0);
      expect(a.expectedTillCash, 12900);
      // The online till check compares the typed 500 against the
      // GROSS recorded inflow (0 bills + 0 wasool): the 2,000
      // online vendor payment is never subtracted from the expected
      // take.
      expect(a.expectedTillOnline, 0);
      expect(a.closingCashBalance, 33640);
      expect(a.closingOnlineBalance, -4150);
      expect(a.cashTillIdentityHolds, isTrue);
      expect(a.onlineTillIdentityHolds, isTrue);
    });

    test('Dec 8 (v2.7.115): the counted drawer is pure today\'s cash', () {
      // Live Dec 8, counted 2026-12-08 23:33 PKT: drawer 19,980,
      // all-udhaar bills 7,790, older Wasool 6,100 (500 + 4,500 +
      // 1,060 Babu Rao + 40 Sahib Khan) straight to the pile,
      // saved-cash out 17,570, opening 16,810 (the corrected Dec 7
      // closing). The take holds no older Wasool, so nothing is
      // subtracted: unbilled is the whole counted drawer.
      final a = DayAccounting.fromParts(
        day: DateTime(2026, 12, 8),
        openingCash: 16810,
        openingOnline: 11880,
        cashBills: 0,
        onlineBills: 0,
        udhaarBills: 7790,
        khataWasoolCash: 6100,
        khataWasoolOnline: 0,
        khataWasoolSameDayCash: 0,
        khataWasoolOlderCash: 6100,
        todayCashOut: 0,
        savedCashOut: 17570,
        onlineOut: 0,
        closingCash: 19980,
        closingOnline: 0,
      );
      expect(a.extraCashSales, 19980);
      expect(a.effectiveCashSales, 19980);
      expect(a.effectiveCashIn, 19980);
      expect(a.totalSale, 27770);
      expect(a.cashShortage, 0);
      expect(a.expectedTillCash, 0);
      // The balance keeps the older Wasool whole (the pile): 16,810
      // + 19,980 − 17,570 + 6,100 = 25,320 at this level; the 3,000
      // Cash → Online deposit movement lands in the summary and
      // brings it to 22,320 (see the summarize test below).
      expect(a.closingCashBalance, 25320);
      expect(a.cashTillIdentityHolds, isTrue);
      expect(a.onlineTillIdentityHolds, isTrue);
    });

    test('Dec 7 is locked: the older Wasool WAS in the drawer then', () {
      // Live Dec 7, before the practice changed: opening 9,694
      // (after the two −3,000 drawer corrections), cash bills 300,
      // udhaar 4,250, Wasool 9,820 (6,000 same-day + 3,820 older),
      // today's out 13,450, saved 2,000, counted drawer 12,320,
      // counted online 2,130. The old math subtracts the older
      // Wasool — and must keep doing so for this day.
      final a = DayAccounting.fromParts(
        day: DateTime(2026, 12, 7),
        openingCash: 9694,
        openingOnline: 0,
        cashBills: 300,
        onlineBills: 0,
        udhaarBills: 4250,
        khataWasoolCash: 9820,
        khataWasoolOnline: 0,
        khataWasoolSameDayCash: 6000,
        khataWasoolOlderCash: 3820,
        todayCashOut: 13450,
        savedCashOut: 2000,
        onlineOut: 0,
        closingCash: 12320,
        closingOnline: 2130,
      );
      expect(a.extraCashSales, 21650);
      expect(a.effectiveCashSales, 21950);
      expect(a.effectiveCashIn, 21950);
      expect(a.extraOnlineSales, 2130);
      expect(a.totalSale, 28330);
      expect(a.cashShortage, 0);
      expect(a.expectedTillCash, -9330);
      // Accounting level: 9,694 + 21,950 − 15,450 + 3,820 = 20,014;
      // the summary adds the Dec 7 adjustments (+6,386) and
      // movements (−9,590) to reach the locked closing 16,810.
      expect(a.closingCashBalance, 20014);
      expect(a.cashTillIdentityHolds, isTrue);
      expect(a.onlineTillIdentityHolds, isTrue);
    });

    test('(a) no-closing fallback: bills only, no vendor/expense double-count', () {
      final a = parts(
        openingCash: 1000,
        cashBills: 5000,
        onlineBills: 2000,
        todayCashOut: 2000,
        onlineOut: 500,
      );
      expect(a.hasClosing, isFalse);
      expect(a.extraCashSales, 0);
      expect(a.extraOnlineSales, 0);
      expect(a.totalSale, 7000);
      expect(a.effectiveCashIn, 5000);
      expect(a.closingCashBalance, 4000);
      expect(a.closingOnlineBalance, 1500);
    });

    test('(b) cash vendor payout recovered via closingCash + cashOut', () {
      final a = parts(
        cashBills: 5000,
        todayCashOut: 2000,
        closingCash: 3000,
      );
      expect(a.extraCashSales, 0);
      expect(a.effectiveCashIn, 5000);
      expect(a.cashShortage, 0);
      expect(a.closingCashBalance, 3000);
      expect(a.cashTillIdentityHolds, isTrue);
    });

    test('(c) true cash shortage, pool identity holds', () {
      final a = parts(
        openingCash: 1000,
        cashBills: 5000,
        khataWasoolCash: 1000,
        closingCash: 4000,
      );
      expect(a.extraCashSales, 0);
      expect(a.cashShortage, 2000);
      // The 1,000 Wasool is older (no split passed): it is previous
      // cash, not today's cash in (v2.7.113). The balance still
      // carries it — 1,000 opening + 5,000 in − 0 out + 1,000 older.
      expect(a.effectiveCashIn, 5000);
      expect(a.cashTillIdentityHolds, isTrue);
      // The pool gets the counted take, not the computed net.
      expect(a.closingCashBalance, 7000);
    });

    test('(c2) true online shortage, pool identity holds', () {
      final a = parts(
        openingOnline: 500,
        onlineBills: 2000,
        khataWasoolOnline: 500,
        closingOnline: 1000,
      );
      expect(a.extraOnlineSales, 0);
      expect(a.onlineShortage, 1500);
      expect(a.onlineTillIdentityHolds, isTrue);
      expect(a.closingOnlineBalance, 3000);
    });

    test('(c3) online shortage with onlineOut > 0: gross take, no outflow subtraction', () {
      // Regression (Phase 3 fix): the typed online take is GROSS
      // money received before online outflows, so the shortage is
      // gross expected inflow minus the take — onlineOut never
      // enters it. The old formula subtracted onlineOut and reported
      // 2000 here, breaking the till identity. The desktop mirror
      // (dayAccountingFromParts) always used the gross formula.
      final a = parts(
        openingOnline: 0,
        onlineBills: 4500,
        khataWasoolOnline: 0,
        onlineOut: 2000,
        closingOnline: 500,
      );
      expect(a.onlineShortage, 4000);
      expect(a.onlineTillIdentityHolds, isTrue);
      // The till check uses the same gross inflow as the shortage:
      // the 2,000 outflow is never subtracted from the expected take.
      expect(a.expectedTillOnline, 4500);
      // The carried-forward balance is opening + effective in − out
      // (2500), NOT opening + take − out: the 4000 shortage stays in
      // it. What the pool chain carries to tomorrow's opening is
      // opening + take − out (−1500) — see the pool-chain walk in
      // summarizeDailyCash and the pinned carryforward case in
      // fixtures/ledger_parity.json.
      expect(a.closingOnlineBalance, 2500);
      expect(a.openingOnline + (a.closingOnline ?? 0) - a.onlineOut, -1500);
    });

    test('(c4) onlineOut > 0, take covers the gross inflow: no shortage', () {
      // Mirror of (c3): a take at or above the gross expected inflow
      // is never short, however large the day's online outflows.
      final a = parts(
        openingOnline: 0,
        onlineBills: 4500,
        khataWasoolOnline: 0,
        onlineOut: 2000,
        closingOnline: 5000,
      );
      expect(a.onlineShortage, 0);
      expect(a.onlineTillIdentityHolds, isTrue);
      expect(a.extraOnlineSales, 500);
      expect(a.effectiveOnlineIn, 5000);
      expect(a.expectedTillOnline, 4500);
      expect(a.closingOnlineBalance, 3000);
      expect(a.openingOnline + (a.closingOnline ?? 0) - a.onlineOut, 3000);
    });

    test('(d) saved-cash outflow never enters todayCashOut or totalSale', () {
      final a = parts(
        cashBills: 5000,
        savedCashOut: 2000,
        closingCash: 5000,
      );
      expect(a.todayCashOut, 0);
      expect(a.savedCashOut, 2000);
      expect(a.totalSale, 5000);
      // The take already excludes the saved payout (pool money), so
      // the extra is zero and the balance carries the deduction.
      expect(a.extraCashSales, 0);
      expect(a.closingCashBalance, 3000);
    });

    test('(e) savedCashOut deducts from the pool on its entry date', () {
      // Dec 3 closed at take 10000 with a 2000 saved payout the same
      // day: Dec 4 opens at 8000. Pinned end to end through the
      // summarize chain below.
      final dec3 = DateTime(2026, 12, 3);
      final dec4 = DateTime(2026, 12, 4);
      final events = [
        _event(CashFlowKind.vendorPayment, dec3, 2000,
            timestamp: DateTime(2026, 12, 3, 10), isSavedCash: true),
      ];
      final takes = {
        dec3: 10000.0,
      };
      final s = summarizeDailyCash(
        dec4,
        events,
        countedClosingsByDay: takes,
      );
      expect(s.openingCash, 8000);
      expect(s.hasHistory, isTrue);
    });

    test('(f) pool identity on shortage and non-shortage days', () {
      final balanced = parts(
        openingCash: 100,
        cashBills: 1000,
        todayCashOut: 200,
        closingCash: 800,
      );
      expect(balanced.cashTillIdentityHolds, isTrue);
      final short = parts(
        openingCash: 100,
        cashBills: 1000,
        closingCash: 500,
      );
      expect(short.cashShortage, 500);
      expect(short.cashTillIdentityHolds, isTrue);
      final onlineBalanced = parts(
        openingOnline: 100,
        onlineBills: 1000,
        closingOnline: 1000,
      );
      expect(onlineBalanced.onlineTillIdentityHolds, isTrue);
      final onlineShort = parts(
        openingOnline: 100,
        onlineBills: 1000,
        closingOnline: 400,
      );
      expect(onlineShort.onlineShortage, 600);
      expect(onlineShort.onlineTillIdentityHolds, isTrue);
    });

    test('(g) post-closing payout guardrail: the take stands, the pool pays', () {
      // A saved-cash payout on an already-closed day never edits the
      // closing: the take is unchanged and tomorrow opens at
      // take − saved.
      final day1 = DateTime(2026, 12, 4);
      final day2 = DateTime(2026, 12, 5);
      final events = [
        _event(CashFlowKind.vendorPayment, day1, 1500,
            timestamp: DateTime(2026, 12, 4, 22), isSavedCash: true),
      ];
      final takes = {day1: 8000.0};
      final s1 = summarizeDailyCash(
        day1,
        events,
        countedClosingsByDay: takes,
      );
      expect(s1.countedClosing, 8000);
      expect(s1.tomorrowOpeningCash, 6500);
      expect(
        summarizeDailyCash(day2, events, countedClosingsByDay: takes)
            .openingCash,
        6500,
      );
    });

    test('wasool never inflates totalSale', () {
      final a = parts(
        cashBills: 1000,
        khataWasoolCash: 5000,
        khataWasoolOnline: 3000,
        onlineBills: 500,
      );
      expect(a.totalSale, 1500);
      // No split passed, so all Wasool is older: it counts in
      // previous cash, never in today's cash in (v2.7.113).
      expect(a.effectiveCashIn, 1000);
      expect(a.effectiveOnlineIn, 500);
    });

    test('udhaar is goods on credit only: manual loans never enter totalSale', () {
      // A manual cash loan lands in todayCashOut (via the builders),
      // never in udhaarBills — so it can only reduce the balance,
      // never inflate the sale.
      final a = parts(
        cashBills: 1000,
        todayCashOut: 500,
        closingCash: 500,
      );
      expect(a.totalSale, 1000);
      expect(a.closingCashBalance, 500);
    });
  });

  group('pool chain carries every movement (v2.7.61)', () {
    DailyClosingModel closing({
      required String date,
      required double cash,
      required double online,
    }) =>
        DailyClosingModel(
          id: 'c-$date',
          date: date,
          total: cash + online,
          cashAmount: cash,
          onlineAmount: online,
          timestamp: '${date}T21:00:00',
        );

    PurchaseOrderModel poWithPayments(
      List<Map<String, dynamic>> payments,
    ) =>
        PurchaseOrderModel(
          id: 18,
          vendorId: 34,
          vendorName: 'Hafiz Bilal',
          contactPerson: '',
          phone: '',
          email: '',
          notes: '',
          status: 'open',
          totalCost: 20000,
          paidAmount: 0,
          paymentStatus: 'unpaid',
          timestamp: '2026-11-20T09:00:00',
          items: const [],
          payments: payments,
          orderEntries: const [],
        );

    // Dec 4 as the shop lived it: a khata sale, 12,900 cash Wasool,
    // a 5,000 saved-cash vendor payout at 18:30, a 2,000 online
    // vendor payout, a +300 drawer correction, a 1,000 cash→online
    // deposit, and a 400 cash refund for a closed day's bill. Dec 1
    // anchors the chain with a counted 10,000.
    ({List<CashFlowEvent> events, List<CashFlowEvent> onlineEvents})
    buildInputs({required bool withSavedPayment}) {
      final payments = <Map<String, dynamic>>[
        {
          'amount': 2000,
          'payment_method': 'Bank Transfer',
          'timestamp': '2026-12-04T15:00:00',
        },
      ];
      if (withSavedPayment) {
        payments.add({
          'amount': 5000,
          'payment_method': 'Cash (Previous Day)',
          'timestamp': '2026-12-04T18:30:00',
        });
      }
      final sales = [
        Sale(
          id: 's-1',
          subtotal: 10000,
          tax: 0,
          discount: 0,
          total: 10000,
          paymentMethod: 'Cash',
          amountTendered: 10000,
          changeGiven: 0,
          timestamp: '2026-12-01T10:00:00',
        ),
        Sale(
          id: 's-2',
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
        ),
      ];
      final khata = [
        KhataCashEntry(
          customerId: 'c1',
          key: 'w1',
          type: 'PAYMENT',
          amount: 12900,
          paymentMethod: 'Cash',
          timestamp: '2026-12-04T13:00:00',
        ),
      ];
      final orders = [poWithPayments(payments)];
      final adjustments = [
        const DailyCashAdjustment(
          id: 'a1',
          amount: 300,
          reason: 'Found cash',
          timestamp: '2026-12-04T17:00:00',
        ),
      ];
      final events = buildCashFlowEvents(
        sales: sales,
        expenses: const [],
        orders: orders,
        khata: khata,
        customerNames: const {},
        adjustments: adjustments,
      );
      final onlineEvents = buildOnlineFlowEvents(
        sales: sales,
        expenses: const [],
        orders: orders,
        khata: khata,
        customerNames: const {},
      );
      return (events: events, onlineEvents: onlineEvents);
    }

    Map<DateTime, DailyClosingModel> closings() => latestClosingsByDay([
          closing(date: '2026-12-01', cash: 10000, online: 0),
          closing(date: '2026-12-04', cash: 18000, online: 500),
        ]);

    List<CashMovement> movements() => [
          const CashMovement(
            id: 'm1',
            kind: CashMovementKind.deposit,
            sourcePool: '',
            amount: 1000,
            note: '',
            timestamp: '2026-12-04T16:00:00',
          ),
        ];

    List<SaleRefundOutflow> refunds() => [
          const SaleRefundOutflow(
            saleId: 's-9',
            amount: 400,
            paymentMethod: 'Cash',
            timestamp: '2026-12-04T19:00:00',
          ),
        ];

    test('a closed day with a correction opens the next day whole', () {
      final inputs = buildInputs(withSavedPayment: true);
      final s4 = summarizeDailyCash(
        DateTime(2026, 12, 4),
        inputs.events,
        closingRecordsByDay: closings(),
        onlineEvents: inputs.onlineEvents,
        movements: movements(),
        refunds: refunds(),
      );
      final s5 = summarizeDailyCash(
        DateTime(2026, 12, 5),
        inputs.events,
        closingRecordsByDay: closings(),
        onlineEvents: inputs.onlineEvents,
        movements: movements(),
        refunds: refunds(),
      );
      // Dec 4: opening 10,000 + today's cash in 5,800 + older Wasool
      // 12,900 (previous cash, v2.7.113) − saved 5,000 − today's
      // out 700 (the 1,000 deposit, 300 of it correction-paired, is
      // operating out) + correction 300 − deposit 1,000 − refund
      // 400 = 21,900.
      expect(s4.closingCashBalance, 21900);
      expect(s4.tomorrowOpeningCash, 21900);
      // The chain must agree exactly: no 300 vanishes overnight.
      expect(s5.openingCash, 21900);
      expect(s5.openingCash, s4.closingCashBalance);
      // Online side likewise: 500 − 2,000 + 1,000 = −500.
      expect(s4.closingOnlineBalance, -500);
      expect(s5.openingOnline, -500);
      expect(s5.openingOnline, s4.closingOnlineBalance);
    });

    test('a saved-cash vendor payment reduces the next opening exactly',
        () {
      final withPayment = buildInputs(withSavedPayment: true);
      final withoutPayment = buildInputs(withSavedPayment: false);
      DailyCashSummary summarize(
        ({List<CashFlowEvent> events, List<CashFlowEvent> onlineEvents})
            inputs,
        DateTime day,
      ) =>
          summarizeDailyCash(
            day,
            inputs.events,
            closingRecordsByDay: closings(),
            onlineEvents: inputs.onlineEvents,
            movements: movements(),
            refunds: refunds(),
          );
      final s4 = summarize(withPayment, DateTime(2026, 12, 4));
      final s5 = summarize(withPayment, DateTime(2026, 12, 5));
      final s5b = summarize(withoutPayment, DateTime(2026, 12, 5));
      final s4b = summarize(withoutPayment, DateTime(2026, 12, 4));

      // The payout is visible on its own day, flagged saved-cash.
      expect(s4.savedCashOut, 5000);
      expect(
        s4.todaysEvents.any((e) =>
            e.kind == CashFlowKind.vendorPayment &&
            e.amount == 5000 &&
            e.isSavedCash),
        isTrue,
      );
      // It deducts from the pool on its entry date: the next
      // opening drops by exactly 5,000 — and the sale never moves
      // for the SAVED payout itself (the summarize path carries no
      // udhaar term, so the sale is effective cash in + effective
      // online in). The 1,000 deposit DOES move the sale by 700
      // (300 of it is correction-paired): effective in is 5,800
      // cash + 500 online = 6,300, the same with and without the
      // saved payout. The 12,900 older Wasool is previous cash
      // (v2.7.113), so it is out of the 5,800 — the old 18,700
      // counted it in today's cash.
      expect(s5.openingCash, s5b.openingCash - 5000);
      expect(
        s4.effectiveCashIn + s4.effectiveOnlineIn,
        s4b.effectiveCashIn + s4b.effectiveOnlineIn,
      );
      expect(s4.effectiveCashIn + s4.effectiveOnlineIn, 6300);
    });

    test('a payout stored under the display label still buckets saved',
        () {
      final events = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: [
          poWithPayments([
            {
              'amount': 5000,
              'payment_method': 'Cash (Saved / Prev. Day)',
              'timestamp': '2026-12-04T18:30:00',
            },
          ]),
        ],
        khata: const [],
        customerNames: const {},
        adjustments: const [],
      );
      expect(events, hasLength(1));
      expect(events.single.isSavedCash, isTrue);
      final accounting = computeDayAccounting(
        day: DateTime(2026, 12, 4),
        sales: const [],
        expenses: const [],
        orders: [
          poWithPayments([
            {
              'amount': 5000,
              'payment_method': 'Cash (Saved / Prev. Day)',
              'timestamp': '2026-12-04T18:30:00',
            },
          ]),
        ],
        khata: const [],
      );
      expect(accounting.savedCashOut, 5000);
      expect(accounting.todayCashOut, 0);
    });
  });

  group('drawer correction undo (v2.7.68)', () {
    final day = DateTime(2026, 12, 5);

    test('undo posts an equal-and-opposite correction for the same day',
        () {
      final undo = undoCorrectionFor(
        day: day,
        originalAmount: -5960,
        originalReason: 'Cash count 28,500, re-baseline to physical count',
      );
      expect(undo.day, day);
      expect(undo.amount, 5960);
      expect(
        undo.reason,
        'Undo of: Cash count 28,500, re-baseline to physical count',
      );
    });

    test('undo of a cash-added correction removes the same amount', () {
      final undo = undoCorrectionFor(
        day: day,
        originalAmount: 1000,
        originalReason: 'Float',
      );
      expect(undo.amount, -1000);
      expect(undo.reason, 'Undo of: Float');
    });

    test('empty original reason falls back to the default label', () {
      final undo = undoCorrectionFor(
        day: day,
        originalAmount: -500,
        originalReason: '  ',
      );
      expect(undo.reason, 'Undo of: Drawer correction');
    });

    test('the original record is left untouched by building its undo', () {
      const original = DailyCashAdjustment(
        id: 'adj-1',
        amount: -5960,
        reason: 'Cash count 28,500',
        timestamp: '2026-12-05T12:00:00',
      );
      undoCorrectionFor(
        day: day,
        originalAmount: original.amount,
        originalReason: original.reason,
      );
      expect(original.id, 'adj-1');
      expect(original.amount, -5960);
      expect(original.reason, 'Cash count 28,500');
      expect(original.timestamp, '2026-12-05T12:00:00');
    });

    test('an original plus its undo nets to zero', () {
      const originalAmount = -5960.0;
      final undo = undoCorrectionFor(
        day: day,
        originalAmount: originalAmount,
        originalReason: 'Re-baseline',
      );
      expect(originalAmount + undo.amount, 0);
    });

    test('undoing an undo restores the original amount', () {
      const originalAmount = -5960.0;
      final undo = undoCorrectionFor(
        day: day,
        originalAmount: originalAmount,
        originalReason: 'Re-baseline',
      );
      final undoOfUndo = undoCorrectionFor(
        day: day,
        originalAmount: undo.amount,
        originalReason: undo.reason,
      );
      expect(undoOfUndo.amount, originalAmount);
      expect(
        originalAmount + undo.amount + undoOfUndo.amount,
        originalAmount,
      );
    });

    test('adjustment events carry the stored correction id', () {
      final events = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: const [],
        customerNames: const {},
        adjustments: const [
          DailyCashAdjustment(
            id: 'adj-9',
            amount: -5960,
            reason: 'Cash count 28,500',
            timestamp: '2026-12-05T12:00:00',
          ),
        ],
      );
      final adjustment =
          events.singleWhere((e) => e.kind == CashFlowKind.adjustment);
      expect(adjustment.adjustmentId, 'adj-9');
      expect(adjustment.day, DateTime(2026, 12, 5));
      expect(adjustment.label, 'Cash count 28,500');
      // Every other kind carries no correction id.
      for (final e in events) {
        if (e.kind != CashFlowKind.adjustment) {
          expect(e.adjustmentId, isNull);
        }
      }
    });
  });

  group('saved-cash correction target (v2.7.200)', () {
    final day1 = DateTime(2026, 12, 13);
    final day2 = DateTime(2026, 12, 14);

    CashFlowEvent savedCorrection(double amount, {DateTime? day}) =>
        CashFlowEvent(
          kind: CashFlowKind.adjustment,
          day: day ?? day1,
          amount: amount,
          label: 'Correction using previous money',
          timestamp: DateTime(2026, 12, 13, 12),
          adjustmentBucket: CorrectionBucket.saved,
        );

    CashFlowEvent drawerCorrection(double amount, {DateTime? day}) =>
        CashFlowEvent(
          kind: CashFlowKind.adjustment,
          day: day ?? day1,
          amount: amount,
          label: 'Drawer correction',
          timestamp: DateTime(2026, 12, 13, 12),
        );

    test('a saved correction moves the pile, never the drawer', () {
      final base = summarizeDailyCash(day1, [
        _event(CashFlowKind.cashSale, day1, 5000,
            timestamp: DateTime(2026, 12, 13, 10)),
      ]);
      final s = summarizeDailyCash(day1, [
        _event(CashFlowKind.cashSale, day1, 5000,
            timestamp: DateTime(2026, 12, 13, 10)),
        savedCorrection(1200),
      ]);
      expect(s.savedAdjustmentsIn, 1200);
      expect(s.savedAdjustmentInCount, 1);
      expect(s.adjustmentsIn, 0);
      expect(s.adjustmentInCount, 0);
      // The closing moves by exactly the correction…
      expect(s.closingCash, base.closingCash + 1200);
      // …but today's drawer take and today's cash in do not.
      expect(s.closingCashTake, base.closingCashTake);
      expect(s.totalIn, base.totalIn);
      expect(s.effectiveCashIn, base.effectiveCashIn);
    });

    test('closing total is identical whichever bucket the correction picks',
        () {
      final drawer = summarizeDailyCash(day1, [
        _event(CashFlowKind.cashSale, day1, 5000,
            timestamp: DateTime(2026, 12, 13, 10)),
        drawerCorrection(1200),
      ]);
      final saved = summarizeDailyCash(day1, [
        _event(CashFlowKind.cashSale, day1, 5000,
            timestamp: DateTime(2026, 12, 13, 10)),
        savedCorrection(1200),
      ]);
      expect(saved.closingCash, drawer.closingCash);
      expect(saved.closingCashBalance, drawer.closingCashBalance);
      // Only the bucket split differs.
      expect(saved.savedAdjustmentsIn, 1200);
      expect(drawer.adjustmentsIn, 1200);
      expect(saved.adjustmentsIn, 0);
      expect(drawer.savedAdjustmentsIn, 0);
    });

    test('a saved correction on an earlier day carries into later openings',
        () {
      final s = summarizeDailyCash(day2, [savedCorrection(1200, day: day1)]);
      expect(s.openingCash, 1200);
      expect(s.hasHistory, isTrue);
      expect(s.closingCash, 1200);
    });

    test('a saved correction on a closed day opens the next day whole',
        () {
      final closings = latestClosingsByDay([
        DailyClosingModel(
          id: 'c-2026-12-13',
          date: '2026-12-13',
          total: 5000,
          cashAmount: 5000,
          onlineAmount: 0,
          timestamp: '2026-12-13T21:00:00',
        ),
      ]);
      final events = [
        _event(CashFlowKind.cashSale, day1, 5000,
            timestamp: DateTime(2026, 12, 13, 10)),
        savedCorrection(1200, day: day1),
      ];
      final s1 = summarizeDailyCash(day1, events, closingRecordsByDay: closings);
      final s2 = summarizeDailyCash(day2, events, closingRecordsByDay: closings);
      // Day 1: the drawer take is 5,000 — the sales. The 1,200 is
      // pile money, never in the drawer count, so the take holds
      // none of it and the correction adds it once: closing 6,200,
      // pile 1,200, drawer 5,000.
      expect(s1.closingCashTake, 5000);
      expect(s1.closingCash, 6200);
      expect(s1.closingCash - s1.closingCashTake, 1200);
      // The chain must agree exactly: no 1,200 vanishes overnight.
      expect(s2.openingCash, s1.closingCashBalance);
      expect(s2.openingCash, s1.tomorrowOpeningCash);
    });

    test('a saved correction never pairs with a drawer deposit', () {
      const deposit = CashMovement(
        id: 'm1',
        kind: CashMovementKind.deposit,
        sourcePool: '',
        amount: 1200,
        note: '',
        timestamp: '2026-12-13T16:00:00',
      );
      // The cap is drawer corrections only: a saved +1,200 pairs
      // with nothing, so the whole deposit stays operating out.
      expect(
        operatingDepositOut(
          [deposit],
          positiveCorrectionsOnDay(
            const [
              DailyCashAdjustment(
                id: 'a1',
                amount: 1200,
                reason: 'Correction using previous money',
                timestamp: '2026-12-13T12:00:00',
                bucket: CorrectionBucket.saved,
              ),
            ],
            day1,
          ),
        ),
        1200,
      );
      // The same amount as a drawer correction pairs fully.
      expect(
        operatingDepositOut(
          [deposit],
          positiveCorrectionsOnDay(
            const [
              DailyCashAdjustment(
                id: 'a2',
                amount: 1200,
                reason: 'Float',
                timestamp: '2026-12-13T12:00:00',
              ),
            ],
            day1,
          ),
        ),
        0,
      );
    });

    test('undo keeps the saved bucket', () {
      final undo = undoCorrectionFor(
        day: day1,
        originalAmount: 1200,
        originalReason: 'Correction using previous money',
        originalBucket: CorrectionBucket.saved,
      );
      expect(undo.bucket, CorrectionBucket.saved);
      expect(undo.amount, -1200);
      expect(1200 + undo.amount, 0);
    });

    test('legacy records without a bucket read as drawer', () {
      final legacy = DailyCashAdjustment.fromMap('k1', {
        'amount': 1200,
        'reason': 'Float',
        'timestamp': '2026-12-13T12:00:00',
      });
      expect(legacy.bucket, CorrectionBucket.drawer);
      final unknown = DailyCashAdjustment.fromMap('k2', {
        'amount': 1200,
        'reason': 'Float',
        'timestamp': '2026-12-13T12:00:00',
        'bucket': 'pile',
      });
      expect(unknown.bucket, CorrectionBucket.drawer);
      final saved = DailyCashAdjustment.fromMap('k3', {
        'amount': 1200,
        'reason': 'Correction using previous money',
        'timestamp': '2026-12-13T12:00:00',
        'bucket': 'saved',
      });
      expect(saved.bucket, CorrectionBucket.saved);
    });

    test('adjustment events carry the bucket into the list', () {
      final events = buildCashFlowEvents(
        sales: const [],
        expenses: const [],
        orders: const [],
        khata: const [],
        customerNames: const {},
        adjustments: const [
          DailyCashAdjustment(
            id: 'a1',
            amount: 1200,
            reason: 'Correction using previous money',
            timestamp: '2026-12-13T12:00:00',
            bucket: CorrectionBucket.saved,
          ),
          DailyCashAdjustment(
            id: 'a2',
            amount: -500,
            reason: 'Cash taken home',
            timestamp: '2026-12-13T12:00:00',
          ),
        ],
      );
      final savedEvent =
          events.singleWhere((e) => e.adjustmentId == 'a1');
      expect(savedEvent.adjustmentBucket, CorrectionBucket.saved);
      final drawerEvent =
          events.singleWhere((e) => e.adjustmentId == 'a2');
      expect(drawerEvent.adjustmentBucket, CorrectionBucket.drawer);
    });

    test('sentence form carries the article the drawer needs', () {
      expect(
        correctionBucketSentence(CorrectionBucket.drawer),
        'the drawer',
      );
      expect(
        correctionBucketSentence(CorrectionBucket.saved),
        "yesterday's saved cash",
      );
      expect(correctionBucketLabel(CorrectionBucket.drawer), 'Drawer');
      expect(
        correctionBucketLabel(CorrectionBucket.saved),
        "Yesterday's saved cash",
      );
    });

    test('confirm text names the target bucket', () {
      final saved = correctionConfirmText(
        added: true,
        amountText: 'Rs. 1,200',
        bucket: CorrectionBucket.saved,
        dayLabel: 'Sunday, 13 Dec 2026',
        reason: 'Correction using previous money',
      );
      expect(
        saved,
        contains("Add Rs. 1,200 to yesterday's saved cash on "
            'Sunday, 13 Dec 2026.'),
      );
      final drawer = correctionConfirmText(
        added: true,
        amountText: 'Rs. 1,200',
        bucket: CorrectionBucket.drawer,
        dayLabel: 'Sunday, 13 Dec 2026',
        reason: 'Float',
      );
      expect(
        drawer,
        contains('Add Rs. 1,200 to the drawer on Sunday, 13 Dec 2026.'),
      );
      final removed = correctionConfirmText(
        added: false,
        amountText: 'Rs. 500',
        bucket: CorrectionBucket.saved,
        dayLabel: 'Sunday, 13 Dec 2026',
        reason: 'Cash taken home',
      );
      expect(
        removed,
        contains("Remove Rs. 500 from yesterday's saved cash on "
            'Sunday, 13 Dec 2026.'),
      );
    });
  });

  group('wasool previous/today cash bucketing (v2.7.113)', () {
    final dec8 = DateTime(2026, 12, 8);

    CashFlowEvent wasool(double amount, {bool sameDay = false}) =>
        CashFlowEvent(
          kind: CashFlowKind.khataReceived,
          day: dec8,
          amount: amount,
          label: 'wasool',
          timestamp: DateTime(2026, 12, 8, 11),
          isSameDayWasool: sameDay,
        );

    test('Dec 8 shape: previous Wasool is out of today\'s cash in, drawer and total', () {
      // The user's screenshot, 2026-12-08 15:19 PKT: Wasool 6,060
      // entered as previous showed in today's CASH IN and in
      // "Today's drawer cash". Under the new rule it counts in
      // previous cash (the pile), never in today's cash.
      final s = summarizeDailyCash(dec8, [wasool(6060)]);
      expect(s.khataReceived, 0);
      expect(s.khataReceivedCount, 0);
      expect(s.khataReceivedOlder, 6060);
      expect(s.totalIn, 0);
      expect(s.effectiveCashIn, 0);
      expect(s.effectiveCashIn - s.todayCashOut, 0);
      // The money is still in the shop: the carried-forward balance
      // keeps it whole, so the pile — balance minus drawer — gains
      // exactly the 6,060.
      expect(s.closingCashBalance, 6060);
      expect(
        s.closingCashBalance - (s.effectiveCashIn - s.todayCashOut),
        6060,
      );
    });

    test('same-day Wasool still counts in today\'s cash in', () {
      final events = [
        _event(CashFlowKind.cashSale, dec8, 3000,
            timestamp: DateTime(2026, 12, 8, 10)),
        wasool(700, sameDay: true),
      ];
      final s = summarizeDailyCash(dec8, events);
      expect(s.khataReceived, 700);
      expect(s.khataReceivedCount, 1);
      expect(s.khataReceivedOlder, 0);
      expect(s.totalIn, 3700);
      expect(s.effectiveCashIn, 3700);
      expect(s.closingCashBalance, 3700);
    });

    test('online Wasool follows the same selection', () {
      final onlineEvents = [
        CashFlowEvent(
          kind: CashFlowKind.onlineSale,
          day: dec8,
          amount: 2000,
          label: 'online sale',
          timestamp: DateTime(2026, 12, 8, 10),
        ),
        CashFlowEvent(
          kind: CashFlowKind.onlineKhataReceived,
          day: dec8,
          amount: 700,
          label: 'wasool online',
          timestamp: DateTime(2026, 12, 8, 11),
        ),
        CashFlowEvent(
          kind: CashFlowKind.onlineKhataReceived,
          day: dec8,
          amount: 400,
          label: 'wasool online',
          timestamp: DateTime(2026, 12, 8, 12),
          isSameDayWasool: true,
        ),
      ];
      final s = summarizeDailyCash(
        dec8,
        const <CashFlowEvent>[],
        onlineEvents: onlineEvents,
      );
      expect(s.onlineKhataReceived, 400);
      expect(s.onlineKhataReceivedCount, 1);
      expect(s.onlineKhataReceivedOlder, 700);
      expect(s.onlineTotalIn, 2400);
      expect(s.effectiveOnlineIn, 2400);
      // The older 700 sits in the online pool, so the balance keeps
      // it: 2,000 bills + 400 same-day + 700 older.
      expect(s.closingOnlineBalance, 3100);
    });

    test('Dec 8 restated end to end: cash in 0, drawer 0, pile +6,060', () {
      // Opening 22,810 (the live Dec 7 closing record — its own
      // +6,000 double-count is a separate live-data item, untouched
      // here), saved-cash payouts 15,400, an owner draw of 3,000 out
      // of the cash pool, and the 6,060 Wasool as previous.
      final events = [
        wasool(6060),
        _event(CashFlowKind.vendorPayment, dec8, 15400,
            timestamp: DateTime(2026, 12, 8, 13), isSavedCash: true),
      ];
      const movements = [
        CashMovement(
          id: 'm-draw',
          kind: CashMovementKind.ownerDraw,
          sourcePool: 'cash',
          amount: 3000,
          note: 'Owner',
          timestamp: '2026-12-08T14:00:00',
        ),
      ];
      final s = summarizeDailyCash(
        dec8,
        events,
        countedClosingsByDay: {DateTime(2026, 12, 7): 22810},
        movements: movements,
      );
      expect(s.openingCash, 22810);
      expect(s.khataReceived, 0);
      expect(s.totalIn, 0);
      expect(s.effectiveCashIn, 0);
      expect(s.effectiveCashIn - s.todayCashOut, 0);
      expect(s.savedCashOut, 15400);
      expect(s.movementCashNet, -3000);
      expect(s.closingCashBalance, 10470);
      // Pile: balance 10,470 minus drawer 0 — 6,060 more than the
      // 4,410 the same day shows with no Wasool at all.
      expect(
        s.closingCashBalance - (s.effectiveCashIn - s.todayCashOut),
        10470,
      );
      final noWasool = summarizeDailyCash(
        dec8,
        events.sublist(1),
        countedClosingsByDay: {DateTime(2026, 12, 7): 22810},
        movements: movements,
      );
      expect(
        noWasool.closingCashBalance -
            (noWasool.effectiveCashIn - noWasool.todayCashOut),
        4410,
      );
    });

    test('Dec 8 restated end to end (v2.7.115): sale 27,770, pile 2,340, closing 22,320', () {
      // Live Dec 8 after the 23:33 count: drawer counted 19,980,
      // older Wasool 6,100 (500 + 4,500 + 1,060 Babu Rao + 40 Sahib
      // Khan) straight to the pile, saved-cash payouts 17,570, two
      // saved-cash deposits 500 + 2,500 (Cash → Online, pool
      // transfers −3,000). Opening 16,810 is the corrected Dec 7
      // closing balance, anchoring the chain the way the earlier
      // restated test anchored 22,810. The udhaar bills 7,790 are
      // not in the event list (it carries no udhaar classification)
      // — the sale total lives in the fromParts test above.
      final events = [
        wasool(500),
        wasool(4500),
        wasool(1060),
        wasool(40),
        _event(CashFlowKind.vendorPayment, dec8, 17570,
            timestamp: DateTime(2026, 12, 8, 13), isSavedCash: true),
      ];
      const movements = [
        CashMovement(
          id: 'm-dep-500',
          kind: CashMovementKind.deposit,
          sourcePool: 'cash',
          amount: 500,
          note: 'Deposit',
          timestamp: '2026-12-08T12:00:00',
          cashSource: 'saved',
        ),
        CashMovement(
          id: 'm-dep-2500',
          kind: CashMovementKind.deposit,
          sourcePool: 'cash',
          amount: 2500,
          note: 'Deposit',
          timestamp: '2026-12-08T12:00:00',
          cashSource: 'saved',
        ),
      ];
      final s = summarizeDailyCash(
        dec8,
        events,
        countedClosing: 19980,
        countedClosingsByDay: {DateTime(2026, 12, 7): 16810},
        movements: movements,
      );
      expect(s.openingCash, 16810);
      expect(s.khataReceived, 0);
      expect(s.khataReceivedOlder, 6100);
      // Recorded inflow is zero — no bills, no same-day Wasool —
      // but the counted drawer IS today's cash in.
      expect(s.totalIn, 0);
      expect(s.extraCashSales, 19980);
      expect(s.effectiveCashIn, 19980);
      expect(s.todayCashOut, 0);
      expect(s.savedCashOut, 17570);
      expect(s.movementCashNet, -3000);
      expect(s.closingCashBalance, 22320);
      // Pile: balance 22,320 minus drawer 19,980 — the 6,100 older
      // Wasool is in the pile, never subtracted from the drawer.
      expect(
        s.closingCashBalance - (s.effectiveCashIn - s.todayCashOut),
        2340,
      );
      expect(drawerCashUnrecorded(s), 19980);
      expect(drawerCashExtra(s), 19980);
    });

    test('the sale follows the take, not the leg (v2.7.99 under v2.7.115)', () {
      // v2.7.115: from Dec 8 the counted drawer holds same-day
      // Wasool only — older Wasool goes straight to the pile and was
      // never in the take. So the leg moves the TAKE, not the
      // inference: the same 6,000 of Wasool counts in the sale when
      // it is same-day (inside the take) and does not when it is
      // older (outside the take). The balance is identical either
      // way: the money came in both times.
      DayAccounting both({
        required double take,
        required double sameDay,
        required double older,
      }) {
        return DayAccounting.fromParts(
          day: dec8,
          cashBills: 300,
          onlineBills: 0,
          udhaarBills: 4250,
          khataWasoolCash: sameDay + older,
          khataWasoolOnline: 0,
          khataWasoolSameDayCash: sameDay,
          khataWasoolOlderCash: older,
          todayCashOut: 1000,
          savedCashOut: 0,
          onlineOut: 0,
          closingCash: take,
          closingOnline: 0,
          openingCash: 1000,
        );
      }

      // Same-day 6,000 inside a 12,000 take: unbilled is
      // 12,000 + 1,000 − 300 = 12,700.
      final today = both(take: 12000, sameDay: 6000, older: 3820);
      expect(today.totalSale, 17250);
      expect(today.effectiveCashIn, 13000);
      expect(today.closingCashBalance, 16820);
      expect(today.cashTillIdentityHolds, isTrue);

      // The same 6,000 as older Wasool: it leaves the drawer, so the
      // take is 6,000 lower — and the sale is 6,000 lower. The
      // balance is unchanged: the money is in the pile.
      final previous = both(take: 6000, sameDay: 0, older: 9820);
      expect(previous.totalSale, 11250);
      expect(previous.effectiveCashIn, 7000);
      expect(previous.closingCashBalance, 16820);
      expect(previous.cashTillIdentityHolds, isTrue);
    });

    test('Dec 9 opens at Dec 8\'s closing 22,320 (v2.7.117): the older Wasool stays in the chain',
        () {
      // Live Dec 8 after the 23:33 count (same events as the
      // restated test above): older Wasool 6,100 straight to the
      // pile, saved-cash payouts 17,570, two saved-cash deposits
      // 500 + 2,500. Before the fix the pool chain dropped the
      // older Wasool from the next opening — the take no longer
      // holds it (v2.7.115), but the chain's closed-day branch is
      // take-based — so Dec 8 closed 22,320 and Dec 9 opened
      // 16,220, 6,100 short. The chain now adds the day's older
      // Wasool back for days from 2026-12-08 onward.
      final events = [
        wasool(500),
        wasool(4500),
        wasool(1060),
        wasool(40),
        _event(CashFlowKind.vendorPayment, dec8, 17570,
            timestamp: DateTime(2026, 12, 8, 13), isSavedCash: true),
      ];
      const movements = [
        CashMovement(
          id: 'm-dep-500',
          kind: CashMovementKind.deposit,
          sourcePool: 'cash',
          amount: 500,
          note: 'Deposit',
          timestamp: '2026-12-08T12:00:00',
          cashSource: 'saved',
        ),
        CashMovement(
          id: 'm-dep-2500',
          kind: CashMovementKind.deposit,
          sourcePool: 'cash',
          amount: 2500,
          note: 'Deposit',
          timestamp: '2026-12-08T12:00:00',
          cashSource: 'saved',
        ),
      ];
      final s = summarizeDailyCash(
        DateTime(2026, 12, 9),
        events,
        countedClosingsByDay: {
          DateTime(2026, 12, 7): 16810,
          DateTime(2026, 12, 8): 19980,
        },
        movements: movements,
      );
      expect(s.openingCash, 22320);
    });
  });
}
