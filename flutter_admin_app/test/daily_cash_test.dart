import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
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

  group('tomorrow cash', () {
    test('Cash (Tomorrow) is drawer cash, bucketed to the next day', () {
      expect(isCashMethod('Cash (Tomorrow)'), isTrue);
      expect(isTomorrowCashMethod('Cash (Tomorrow)'), isTrue);
      expect(isTomorrowCashMethod('Cash'), isFalse);
      expect(isTomorrowCashMethod('Bank Transfer'), isFalse);
      // A tomorrow payment on day 1 leaves day 1 untouched and lands
      // in day 2's summary when its event day is shifted by one.
      final day1 = DateTime(2026, 11, 28);
      final day2 = DateTime(2026, 11, 29);
      final events = [
        _event(CashFlowKind.vendorPayment, day2, 1500),
      ];
      expect(summarizeDailyCash(day1, events).vendorPayments, 0);
      expect(summarizeDailyCash(day2, events).vendorPayments, 1500);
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

  group('daily cash reset', () {
    // Mirrors tests/dailyCash.test.ts "fresh-start reset". The day-1
    // fixture nets +3200 (sales 5000, Wasool 1000, Udhaar 500,
    // vendor 2000, expense 300).
    final resetDay = DateTime(2026, 12, 1);
    const reset = DailyCashReset(
      effectiveDate: '2026-12-01',
      createdAt: '2026-11-30T23:00:00',
      createdBy: 'owner-uid',
      previousBalance: -650261,
    );

    List<CashFlowEvent> resetEvents() => [
          _event(CashFlowKind.cashSale, DateTime(2026, 11, 28), 5000,
              timestamp: DateTime(2026, 11, 28, 10)),
          _event(CashFlowKind.khataReceived, DateTime(2026, 11, 28), 1000,
              timestamp: DateTime(2026, 11, 28, 11)),
          _event(CashFlowKind.khataLoan, DateTime(2026, 11, 28), 500,
              timestamp: DateTime(2026, 11, 28, 12)),
          _event(CashFlowKind.vendorPayment, DateTime(2026, 11, 28), 2000,
              timestamp: DateTime(2026, 11, 28, 13)),
          _event(CashFlowKind.expense, DateTime(2026, 11, 28), 300,
              timestamp: DateTime(2026, 11, 28, 14)),
          // Manual cash Udhaar on Nov 30.
          _event(CashFlowKind.khataLoan, DateTime(2026, 11, 30), 13103,
              timestamp: DateTime(2026, 11, 30, 10)),
          // First post-reset trading: a cash sale on Dec 1.
          _event(CashFlowKind.cashSale, resetDay, 5000,
              timestamp: DateTime(2026, 12, 1, 10)),
        ];

    test('DailyCashReset.fromMap parses the marker defensively', () {
      final r = DailyCashReset.fromMap({
        'effectiveDate': '2026-12-01',
        'createdAt': '2026-11-30T23:00:00',
        'createdBy': 'uid-1',
        'previousBalance': '-650261',
      });
      expect(r.effectiveDate, '2026-12-01');
      expect(r.effectiveDay, DateTime(2026, 12, 1));
      expect(r.previousBalance, -650261);
      expect(r.createdBy, 'uid-1');
      final malformed = DailyCashReset.fromMap({'effectiveDate': 'bogus'});
      expect(malformed.effectiveDay, isNull);
      expect(dailyCashResetDay, DateTime(2026, 12, 1));
      expect(dayKeyOf(DateTime(2026, 12, 1)), '2026-12-01');
    });

    test('pre-reset days are unchanged', () {
      final events = resetEvents();
      final nov28 = summarizeDailyCash(
        DateTime(2026, 11, 28),
        events,
        reset: reset,
      );
      expect(nov28.openingCash, 0);
      expect(nov28.closingCash, 3200);
      expect(nov28.resetApplied, isFalse);
      final nov29 = summarizeDailyCash(
        DateTime(2026, 11, 29),
        events,
        reset: reset,
      );
      expect(nov29.openingCash, 3200);
      expect(nov29.hasHistory, isTrue);
      expect(nov29.resetApplied, isFalse);
    });

    test('the reset day opens at zero', () {
      final s = summarizeDailyCash(resetDay, resetEvents(), reset: reset);
      expect(s.openingCash, 0);
      expect(s.hasHistory, isFalse);
      expect(s.resetApplied, isTrue);
      expect(s.cashSales, 5000);
      expect(s.closingCash, 5000);
    });

    test('post-reset opening chains only from the reset date', () {
      final s = summarizeDailyCash(
        DateTime(2026, 12, 2),
        resetEvents(),
        reset: reset,
      );
      // Only the Dec 1 net (+5000) counts. The Nov 28 net (+3200)
      // and the Nov 30 Udhaar (-13103) are excluded.
      expect(s.openingCash, 5000);
      expect(s.hasHistory, isTrue);
      expect(s.resetApplied, isTrue);
      expect(s.closingCash, 5000);
      final noReset = summarizeDailyCash(DateTime(2026, 12, 2), resetEvents());
      expect(noReset.openingCash, 3200 - 13103 + 5000);
    });

    test('a late pre-reset entry never enters a post-reset opening', () {
      final events = [
        ...resetEvents(),
        // A Nov 30 cash sale recorded after the marker was written.
        _event(CashFlowKind.cashSale, DateTime(2026, 11, 30), 9999,
            timestamp: DateTime(2026, 11, 30, 23, 30)),
      ];
      final s = summarizeDailyCash(
        DateTime(2026, 12, 2),
        events,
        reset: reset,
      );
      expect(s.openingCash, 5000);
      // Nov 30 itself is untouched by the reset.
      final nov30 = summarizeDailyCash(
        DateTime(2026, 11, 30),
        events,
        reset: reset,
      );
      expect(nov30.openingCash, 3200);
      expect(nov30.resetApplied, isFalse);
    });

    test('adjustments respect the boundary', () {
      final events = [
        ...resetEvents(),
        // Pre-boundary correction: excluded from post-reset openings.
        _event(CashFlowKind.adjustment, DateTime(2026, 11, 28), 10000,
            timestamp: DateTime(2026, 11, 28, 9)),
        // Post-boundary correction: included.
        _event(CashFlowKind.adjustment, resetDay, -500,
            timestamp: DateTime(2026, 12, 1, 12)),
      ];
      final s = summarizeDailyCash(
        DateTime(2026, 12, 2),
        events,
        reset: reset,
      );
      expect(s.openingCash, 4500);
      expect(s.adjustmentsOut, 0);
      final dec1 = summarizeDailyCash(resetDay, events, reset: reset);
      expect(dec1.adjustmentsOut, 500);
    });

    test('malformed reset behaves as no reset', () {
      const bogus = DailyCashReset(effectiveDate: 'bogus');
      final s = summarizeDailyCash(
        DateTime(2026, 12, 2),
        resetEvents(),
        reset: bogus,
      );
      expect(s.openingCash, 3200 - 13103 + 5000);
      expect(s.resetApplied, isFalse);
    });
  });

  group('dashboardClosingDay', () {
    const reset = DailyCashReset(effectiveDate: '2026-12-01');
    final nov30 = DateTime(2026, 11, 30);

    test('no reset: the latest activity day', () {
      final events = [
        _event(CashFlowKind.khataLoan, nov30, 13103),
      ];
      expect(
        dashboardClosingDay(events, [], null, DateTime(2026, 12, 1)),
        nov30,
      );
    });

    test('before the reset date: the latest activity day', () {
      final events = [
        _event(CashFlowKind.khataLoan, nov30, 13103),
      ];
      expect(
        dashboardClosingDay(events, [], reset, DateTime(2026, 11, 30)),
        nov30,
      );
    });

    test('reset in effect, no post-reset activity: the baseline day', () {
      final events = [
        _event(CashFlowKind.khataLoan, nov30, 13103),
      ];
      expect(
        dashboardClosingDay(events, [], reset, DateTime(2026, 12, 1)),
        DateTime(2026, 12, 1),
      );
      expect(
        dashboardClosingDay(events, [], reset, DateTime(2026, 12, 3)),
        DateTime(2026, 12, 1),
      );
    });

    test('post-reset activity wins over the baseline', () {
      final events = [
        _event(CashFlowKind.khataLoan, nov30, 13103),
        _event(CashFlowKind.cashSale, DateTime(2026, 12, 2), 5000),
      ];
      expect(
        dashboardClosingDay(events, [], reset, DateTime(2026, 12, 3)),
        DateTime(2026, 12, 2),
      );
    });

    test('no activity at all, reset in effect: the baseline day', () {
      expect(
        dashboardClosingDay([], [], reset, DateTime(2026, 12, 1)),
        DateTime(2026, 12, 1),
      );
      expect(dashboardClosingDay([], [], null, DateTime(2026, 12, 1)), isNull);
    });
  });
}
