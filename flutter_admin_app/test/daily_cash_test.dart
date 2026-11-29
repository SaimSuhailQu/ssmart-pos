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
}
