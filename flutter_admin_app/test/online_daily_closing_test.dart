import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

Sale _sale({
  double total = 1000,
  String paymentMethod = 'Cash',
  List<PaymentDetail>? payments,
  String timestamp = '2026-12-02T10:00:00',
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
    timestamp: timestamp,
    payments: payments,
  );
}

ExpenseModel _expense({
  double amount = 500,
  String description = 'Test expense',
  String paymentMethod = 'Cash',
  String timestamp = '2026-12-02T11:00:00',
}) {
  return ExpenseModel(
    id: 1,
    amount: amount,
    description: description,
    category: 'General',
    loggedBy: 'Test',
    timestamp: timestamp,
    paymentMethod: paymentMethod,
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

KhataCashEntry _khata({
  required String type,
  required String paymentMethod,
  double amount = 800,
  dynamic saleId,
}) {
  return KhataCashEntry(
    customerId: '1',
    key: 'k1',
    type: type,
    amount: amount,
    paymentMethod: paymentMethod,
    timestamp: '2026-12-02T12:00:00',
    saleId: saleId,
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
  group('isOnlineMethod', () {
    test('online methods classify as online', () {
      expect(isOnlineMethod('Bank Transfer'), isTrue);
      expect(isOnlineMethod('JazzCash'), isTrue);
      expect(isOnlineMethod('EasyPaisa'), isTrue);
      expect(isOnlineMethod('Card'), isTrue);
      expect(isOnlineMethod('Cheque'), isTrue);
      expect(isOnlineMethod('Online'), isTrue);
      expect(isOnlineMethod('JazzCash / EasyPaisa'), isTrue);
      expect(isOnlineMethod(' bank transfer '), isTrue);
    });

    test('cash, credit and empty methods are not online', () {
      expect(isOnlineMethod('Cash'), isFalse);
      expect(isOnlineMethod('Cash (Tomorrow)'), isFalse);
      expect(isOnlineMethod('Cash (Previous Day)'), isFalse);
      expect(isOnlineMethod(''), isFalse);
      expect(isOnlineMethod(null), isFalse);
      expect(isOnlineMethod('Khata (Udhaar)'), isFalse);
      expect(isOnlineMethod('Credit / Loan'), isFalse);
    });

    test('cash and online predicates are disjoint', () {
      const methods = [
        'Cash',
        'Cash (Tomorrow)',
        'Cash (Previous Day)',
        '',
        'Bank Transfer',
        'JazzCash',
        'EasyPaisa',
        'Card',
        'Cheque',
        'Online',
        'JazzCash / EasyPaisa',
        'Khata (Udhaar)',
        'Credit / Loan',
        'Khata Bill #12',
      ];
      for (final m in methods) {
        expect(isCashMethod(m) && isOnlineMethod(m), isFalse,
            reason: '$m must not be both cash and online');
      }
    });
  });

  group('onlineFromSale', () {
    test('online sale counts the full total', () {
      expect(onlineFromSale(_sale(paymentMethod: 'Bank Transfer')), 1000);
      expect(onlineFromSale(_sale(paymentMethod: 'JazzCash')), 1000);
      expect(onlineFromSale(_sale(paymentMethod: 'Cash')), 0);
    });

    test('split payments contribute only their online legs', () {
      final s = _sale(
        total: 1000,
        payments: [
          PaymentDetail(method: 'Cash', amount: 400),
          PaymentDetail(method: 'JazzCash', amount: 600),
        ],
      );
      expect(onlineFromSale(s), 600);
      expect(cashFromSale(s), 400);
    });

    test('credit sales and previous-day legs contribute nothing online', () {
      expect(onlineFromSale(_sale(paymentMethod: 'Khata (Udhaar)')), 0);
      final s = _sale(
        total: 1000,
        payments: [
          PaymentDetail(method: 'Cash (Tomorrow)', amount: 1000),
        ],
      );
      expect(onlineFromSale(s), 0);
      expect(cashFromSale(s), 1000);
      final renamed = _sale(
        total: 1000,
        payments: [
          PaymentDetail(method: 'Cash (Previous Day)', amount: 1000),
        ],
      );
      expect(onlineFromSale(renamed), 0);
      expect(cashFromSale(renamed), 1000);
    });
  });

  group('khataEntryMovesOnline', () {
    test('online wasool moves online; cash wasool does not', () {
      expect(
        khataEntryMovesOnline(
            type: 'PAYMENT', paymentMethod: 'JazzCash', saleId: null),
        isTrue,
      );
      expect(
        khataEntryMovesOnline(
            type: 'PAYMENT', paymentMethod: 'Bank Transfer', saleId: null),
        isTrue,
      );
      expect(
        khataEntryMovesOnline(
            type: 'PAYMENT', paymentMethod: 'Cash', saleId: null),
        isFalse,
      );
    });

    test('manual online loan moves online; sale-linked and marker loans do not', () {
      expect(
        khataEntryMovesOnline(
            type: 'LOAN', paymentMethod: 'EasyPaisa', saleId: null),
        isTrue,
      );
      expect(
        khataEntryMovesOnline(
            type: 'LOAN', paymentMethod: 'EasyPaisa', saleId: 42),
        isFalse,
      );
      expect(
        khataEntryMovesOnline(
            type: 'LOAN', paymentMethod: 'Khata Bill #12', saleId: null),
        isFalse,
      );
      // 'Credit / Loan' says nothing about the medium: stays cash.
      expect(
        khataEntryMovesOnline(
            type: 'LOAN', paymentMethod: 'Credit / Loan', saleId: null),
        isFalse,
      );
    });

    test('no entry moves both cash and online', () {
      const cases = [
        ('PAYMENT', 'Cash', null),
        ('PAYMENT', 'JazzCash', null),
        ('PAYMENT', 'Bank Transfer', null),
        ('LOAN', 'Cash', null),
        ('LOAN', 'EasyPaisa', null),
        ('LOAN', 'Credit / Loan', null),
        ('LOAN', 'Credit / Loan', 42),
        ('LOAN', 'Khata Bill #12', null),
      ];
      for (final (type, method, saleId) in cases) {
        final cash = khataEntryMovesCash(
            type: type, paymentMethod: method, saleId: saleId);
        final online = khataEntryMovesOnline(
            type: type, paymentMethod: method, saleId: saleId);
        expect(cash && online, isFalse, reason: '$type/$method');
      }
    });
  });

  group('ExpenseModel paymentMethod', () {
    test('missing field reads as Cash (legacy default)', () {
      final e = ExpenseModel.fromJson('7', {
        'amount': 300,
        'description': 'Old expense',
        'category': 'General',
        'timestamp': '2026-11-01T10:00:00',
      });
      expect(e.paymentMethod, 'Cash');
    });

    test('both key spellings are read', () {
      final a = ExpenseModel.fromJson('7', {
        'amount': 300,
        'description': 'x',
        'category': 'General',
        'timestamp': '2026-11-01T10:00:00',
        'payment_method': 'JazzCash',
      });
      expect(a.paymentMethod, 'JazzCash');
      final b = ExpenseModel.fromJson('7', {
        'amount': 300,
        'description': 'x',
        'category': 'General',
        'timestamp': '2026-11-01T10:00:00',
        'paymentMethod': 'Card',
      });
      expect(b.paymentMethod, 'Card');
    });
  });

  group('event builders partition cash and online', () {
    test('mixed sources land in exactly one bucket each', () {
      final sales = [
        _sale(total: 1000, paymentMethod: 'Cash'),
        _sale(total: 2000, paymentMethod: 'Bank Transfer'),
        _sale(
          total: 1000,
          payments: [
            PaymentDetail(method: 'Cash', amount: 400),
            PaymentDetail(method: 'JazzCash', amount: 600),
          ],
        ),
      ];
      final expenses = [
        _expense(amount: 300, paymentMethod: 'Cash'),
        _expense(amount: 700, paymentMethod: 'JazzCash'),
      ];
      final orders = [
        _po(payments: [
          {
            'payment_method': 'Cash',
            'timestamp': '2026-12-02T09:00:00',
            'amount': 500,
          },
          {
            'payment_method': 'Bank Transfer',
            'timestamp': '2026-12-02T09:30:00',
            'amount': 900,
          },
          {
            'payment_method': 'Cash (Tomorrow)',
            'timestamp': '2026-12-02T09:45:00',
            'amount': 200,
          },
        ]),
      ];
      final khata = [
        _khata(type: 'PAYMENT', paymentMethod: 'Cash', amount: 100),
        _khata(type: 'PAYMENT', paymentMethod: 'JazzCash', amount: 250),
        _khata(type: 'LOAN', paymentMethod: 'Cash', amount: 150),
        _khata(type: 'LOAN', paymentMethod: 'EasyPaisa', amount: 350),
      ];
      const names = {'1': 'Test Customer'};

      final cashEvents = buildCashFlowEvents(
        sales: sales,
        expenses: expenses,
        orders: orders,
        khata: khata,
        customerNames: names,
        adjustments: const [],
      );
      final onlineEvents = buildOnlineFlowEvents(
        sales: sales,
        expenses: expenses,
        orders: orders,
        khata: khata,
        customerNames: names,
      );

      // Cash: sales 1000 + 400, vendor 500, wasool 100,
      // loan 150, expense 300. The previous-day 200 (dated Dec 2)
      // counts on Dec 1, not Dec 2 (v2.7.28: entered on the 3rd, it
      // counts on the 2nd).
      final day = DateTime(2026, 12, 2);
      final cashSummary = summarizeDailyCash(day, cashEvents);
      expect(cashSummary.cashSales, 1400);
      expect(cashSummary.khataReceived, 100);
      expect(cashSummary.khataLoans, 150);
      expect(cashSummary.vendorPayments, 500);
      expect(cashSummary.expenses, 300);
      expect(cashSummary.onlineSales, 0);
      expect(cashSummary.onlineExpenses, 0);
      // The previous-day 200 lands on Dec 1.
      expect(
        summarizeDailyCash(DateTime(2026, 12, 1), cashEvents).vendorPayments,
        200,
      );

      // Online: sales 2000 + 600, vendor 900, wasool 250, loan 350,
      // expense 700. No shift for any method: all bucket to Dec 2.
      final onlineSummary = summarizeDailyCash(
        day,
        cashEvents,
        onlineEvents: onlineEvents,
      );
      expect(onlineSummary.onlineSales, 2600);
      expect(onlineSummary.onlineKhataReceived, 250);
      expect(onlineSummary.onlineKhataLoans, 350);
      expect(onlineSummary.onlineVendorPayments, 900);
      expect(onlineSummary.onlineExpenses, 700);
      expect(onlineSummary.onlineTotalIn, 2850);
      expect(onlineSummary.onlineTotalOut, 1950);
      expect(onlineSummary.onlineNet, 900);
      // Cash side identical with online events attached.
      expect(onlineSummary.cashSales, 1400);
      expect(onlineSummary.expenses, 300);

      // The previous-day cash payment stays off Dec 2 (it counts on
      // Dec 1) and off Dec 3.
      final nextDay = summarizeDailyCash(DateTime(2026, 12, 3), cashEvents);
      expect(nextDay.vendorPayments, 0);
      // ...while the online vendor payment stays on Dec 2.
      expect(
        summarizeDailyCash(DateTime(2026, 12, 3), cashEvents,
                onlineEvents: onlineEvents)
            .onlineVendorPayments,
        0,
      );

      // No double count: each source record produced exactly one
      // event per bucket it touches (the split sale produces one
      // cash and one online event): 4 sale legs + 2 expenses +
      // 3 payments + 4 khata = 13.
      expect(cashEvents.length + onlineEvents.length, 13);
    });

    test('legacy expenses without a method stay cash-only', () {
      final legacy = ExpenseModel.fromJson('9', {
        'amount': 400,
        'description': 'Legacy',
        'category': 'General',
        'timestamp': '2026-12-02T11:00:00',
      });
      expect(legacy.paymentMethod, 'Cash');
      final cashEvents = buildCashFlowEvents(
        sales: const [],
        expenses: [legacy],
        orders: const [],
        khata: const [],
        customerNames: const {},
        adjustments: const [],
      );
      final onlineEvents = buildOnlineFlowEvents(
        sales: const [],
        expenses: [legacy],
        orders: const [],
        khata: const [],
        customerNames: const {},
      );
      expect(cashEvents.length, 1);
      expect(onlineEvents, isEmpty);
      expect(
        summarizeDailyCash(DateTime(2026, 12, 2), cashEvents).expenses,
        400,
      );
    });

    test('online expense never touches cash, even via summarize', () {
      final expenses = [_expense(amount: 700, paymentMethod: 'Bank Transfer')];
      final cashEvents = buildCashFlowEvents(
        sales: const [],
        expenses: expenses,
        orders: const [],
        khata: const [],
        customerNames: const {},
        adjustments: const [],
      );
      expect(cashEvents, isEmpty);
      final onlineEvents = buildOnlineFlowEvents(
        sales: const [],
        expenses: expenses,
        orders: const [],
        khata: const [],
        customerNames: const {},
      );
      final s = summarizeDailyCash(
        DateTime(2026, 12, 2),
        cashEvents,
        onlineEvents: onlineEvents,
      );
      expect(s.expenses, 0);
      expect(s.onlineExpenses, 700);
      expect(s.closingCash, 0);
      expect(s.onlineClosing, -700);
    });
  });

  group('online summary arithmetic and chain', () {
    test('expected online = opening + in - out; no record seeds the opening', () {
      final s = summarizeDailyCash(
        DateTime(2026, 12, 2),
        <CashFlowEvent>[],
        countedClosingsByDay: {DateTime(2026, 12, 1): 5000.0},
        onlineEvents: [
          _event(CashFlowKind.onlineSale, DateTime(2026, 12, 2), 800,
              timestamp: DateTime(2026, 12, 2, 10)),
          _event(CashFlowKind.onlineVendorPayment, DateTime(2026, 12, 2),
              300,
              timestamp: DateTime(2026, 12, 2, 11)),
        ],
      );
      // v2.7.29: Dec 1's closing record no longer seeds the online
      // opening — only earlier days' computed nets do, and there are
      // none here. The cash anchor is untouched.
      expect(s.openingOnline, 0);
      expect(s.onlineTotalIn, 800);
      expect(s.onlineTotalOut, 300);
      expect(s.onlineClosing, 500);
      // Cash Expected is untouched by online movement.
      expect(s.closingCash, 5000);
    });

    test('earlier days online nets carry forward; prior month does not', () {
      final dec1 = DateTime(2026, 12, 1);
      final dec3 = DateTime(2026, 12, 3);
      final s = summarizeDailyCash(
        dec3,
        <CashFlowEvent>[],
        countedClosingsByDay: {dec1: 5000.0},
        onlineEvents: [
          _event(CashFlowKind.onlineSale, DateTime(2026, 11, 30), 999,
              timestamp: DateTime(2026, 11, 30, 10)),
          _event(CashFlowKind.onlineSale, DateTime(2026, 12, 2), 600,
              timestamp: DateTime(2026, 12, 2, 10)),
          _event(CashFlowKind.onlineExpense, DateTime(2026, 12, 2), 200,
              timestamp: DateTime(2026, 12, 2, 11)),
        ],
      );
      // Only in-month earlier nets: 600 − 200. November's 999 stays
      // in November, and no closing record contributes anything.
      expect(s.openingOnline, 400);
    });
  });
}
