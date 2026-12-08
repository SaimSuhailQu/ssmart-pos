import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/total_sale_history_screen.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

Sale _sale({
  double total = 1000,
  String timestamp = '2026-12-03T10:00:00',
}) {
  return Sale(
    id: '1764000000000',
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

ExpenseModel _expense({
  double amount = 500,
  String timestamp = '2026-12-02T11:00:00',
}) {
  return ExpenseModel(
    id: 1,
    amount: amount,
    description: 'Test expense',
    category: 'General',
    loggedBy: 'Test',
    timestamp: timestamp,
    paymentMethod: 'Cash',
  );
}

DailyClosingModel _closing({
  required double cash,
  required double online,
  String date = '2026-12-02',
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
  group('totalSaleHistory', () {
    test('recent days first, only days with something to show', () {
      final rows = totalSaleHistory(
        now: DateTime(2026, 12, 4, 12),
        sales: [
          _sale(total: 3000, timestamp: '2026-12-03T10:00:00'),
          _sale(total: 1000, timestamp: '2026-12-02T10:00:00'),
        ],
        expenses: [_expense(amount: 500)],
        orders: [
          _po(payments: [
            {
              'amount': 2900,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-02T15:00:00',
            },
          ]),
        ],
        khata: const [],
        closings: [_closing(cash: 15030, online: 2070)],
      );
      // Dec 4 (today) and Dec 1 have no records: excluded.
      expect(rows.map((r) => r.day), [
        DateTime(2026, 12, 3),
        DateTime(2026, 12, 2),
      ]);
      // Dec 3: no closing record, falls back to the computed sales total.
      expect(rows[0].totals.totalSale, 3000);
      expect(rows[0].totals.usedClosingRecord, isFalse);
      // Dec 2: the closing take recovers gross sales (the 500 cash
      // expense is added back inside the extra); expenses/vendors are
      // never addends on top of the bills.
      expect(rows[1].totals.totalSale, 17600);
      expect(rows[1].totals.usedClosingRecord, isTrue);
    });

    test('each row total equals its three addends, udhaar as of-which', () {
      final rows = totalSaleHistory(
        now: DateTime(2026, 12, 4, 12),
        sales: [_sale(total: 4000, timestamp: '2026-12-03T10:00:00')],
        expenses: [_expense(amount: 250, timestamp: '2026-12-03T11:00:00')],
        orders: const [],
        khata: const [],
        closings: const [],
      );
      expect(rows, hasLength(1));
      final t = rows.single.totals;
      // v2.7.44: the expense is an outflow, never an addend — the
      // hero is the bills alone when no closing exists.
      expect(t.totalSale, 4000);
      expect(t.totalSale, t.closingSale);
      expect(t.expensesTotal, 250);
      expect(t.vendorPaymentsTotal, 0);
      expect(
        t.breakdownLine((v) => v.toStringAsFixed(0)),
        'Bills 4000 + Unbilled cash 0 + Unbilled online 0',
      );
      expect(
        t.ofWhichUdhaarLine((v) => v.toStringAsFixed(0)),
        'of which Udhaar 0 on credit',
      );
    });

    test('empty inputs give an empty history', () {
      expect(
        totalSaleHistory(
          now: DateTime(2026, 12, 4, 12),
          sales: const [],
          expenses: const [],
          orders: const [],
          khata: const [],
          closings: const [],
        ),
        isEmpty,
      );
    });

    test('daysBack bounds the window', () {
      final rows = totalSaleHistory(
        now: DateTime(2026, 12, 4, 12),
        sales: [_sale(total: 1000, timestamp: '2026-12-03T10:00:00')],
        expenses: const [],
        orders: const [],
        khata: const [],
        closings: const [],
        daysBack: 1,
      );
      // Only Dec 4 is in the window, and it has no records.
      expect(rows, isEmpty);
    });
  });

  group('history row wasool reconciliation line (v2.7.54)', () {
    testWidgets('Dec 4 row shows the wasool split and the 18,000 drawer',
        (tester) async {
      final sales = [
        Sale(
          id: 's-1',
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
      final rows = totalSaleHistory(
        now: DateTime(2026, 12, 5, 7),
        sales: sales,
        expenses: const [],
        orders: const [],
        khata: khata,
        closings: [_closing(cash: 18000, online: 500, date: '2026-12-04')],
      );
      expect(rows, hasLength(1));
      expect(rows.single.totals.totalSale, 20350);

      await tester.pumpWidget(
        MaterialApp(
          home: TotalSaleHistoryScreen(rows: rows),
        ),
      );

      // Sale decomposition unchanged.
      expect(
        find.text('Bills 14,750 + Unbilled cash 5,100 + Unbilled online 500'),
        findsOneWidget,
      );
      expect(
        find.text('of which Udhaar 14,750 on credit'),
        findsOneWidget,
      );
      // Wasool reconciliation: the 12,900 older Wasool is previous
      // cash (v2.7.113), so the cash-in line is the unbilled 5,100.
      expect(
        find.text(
          'Cash in 5,100 (unbilled 5,100) • '
          'Online in 500 (unbilled 500)',
        ),
        findsOneWidget,
      );
    });
  });

  group('history row outflow reconciliation line (v2.7.59)', () {
    testWidgets('Dec 4 row shows cash out 0 and the online vendor payout',
        (tester) async {
      final rows = totalSaleHistory(
        now: DateTime(2026, 12, 5, 7),
        sales: [
          Sale(
            id: 's-1',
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
        ],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'amount': 2000,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-04T15:00:00',
            },
          ]),
        ],
        khata: [
          KhataCashEntry(
            customerId: 'c1',
            key: 'w1',
            type: 'PAYMENT',
            amount: 12900,
            paymentMethod: 'Cash',
            timestamp: '2026-12-04T13:00:00',
          ),
        ],
        closings: [_closing(cash: 18000, online: 500, date: '2026-12-04')],
      );
      expect(rows, hasLength(1));
      expect(rows.single.totals.totalSale, 20350);

      await tester.pumpWidget(
        MaterialApp(
          home: TotalSaleHistoryScreen(rows: rows),
        ),
      );

      expect(
        find.text('Cash out 0 • Online out 2,000 (vendors 2,000)'),
        findsOneWidget,
      );
    });
  });

  group('history row lines wrap instead of truncating (v2.7.64)', () {
    testWidgets('long Dec 3 outflow line renders in full at phone width',
        (tester) async {
      // Narrow phone viewport, like the user's screenshot: the Dec 3
      // outflow line needs three lines here and used to ellipsize
      // mid-word at the card edge (maxLines: 2 + ellipsis).
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final rows = totalSaleHistory(
        now: DateTime(2026, 12, 5, 7),
        sales: [
          Sale(
            id: 's-3',
            subtotal: 3020,
            tax: 0,
            discount: 0,
            total: 3020,
            paymentMethod: 'Cash',
            amountTendered: 3020,
            changeGiven: 0,
            timestamp: '2026-12-03T10:00:00',
          ),
        ],
        expenses: const [],
        orders: [
          _po(payments: [
            {
              'amount': 5260,
              'payment_method': 'Cash',
              'timestamp': '2026-12-03T15:00:00',
            },
            {
              'amount': 19810,
              'payment_method': 'Cash (Previous Day)',
              'timestamp': '2026-12-03T16:00:00',
            },
            {
              'amount': 2900,
              'payment_method': 'Bank Transfer',
              'timestamp': '2026-12-03T17:00:00',
            },
          ]),
        ],
        khata: [
          KhataCashEntry(
            customerId: 'c2',
            key: 'l1',
            type: 'LOAN',
            amount: 1950,
            paymentMethod: 'Cash',
            timestamp: '2026-12-03T11:00:00',
          ),
        ],
        closings: const [],
      );
      expect(rows, hasLength(1));
      const outflowLine = 'Cash out 27,020 (vendors 5,260 + udhaar out '
          '1,950 + saved-cash 19,810) • Online out 2,900 (vendors 2,900)';
      expect(
        rows.single.totals.outflowReconciliationLine(
          AppDateUtils.formatAmount,
        ),
        outflowLine,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: TotalSaleHistoryScreen(rows: rows),
        ),
      );
      await tester.pumpAndSettle();

      // The full line is present, rendered without any ellipsis cap:
      // every subtext line on the row wraps onto as many lines as the
      // card width needs, so a long component list can never clip.
      expect(find.text(outflowLine), findsOneWidget);
      final lines = tester
          .widgetList<Text>(find.byType(Text))
          .where(
            (w) =>
                (w.data ?? '').startsWith('Bills ') ||
                (w.data ?? '').startsWith('of which Udhaar') ||
                (w.data ?? '').startsWith('Cash in ') ||
                (w.data ?? '').startsWith('Cash out '),
          )
          .toList();
      expect(lines, hasLength(4));
      for (final line in lines) {
        expect(line.maxLines, isNull);
        expect(line.overflow, isNot(TextOverflow.ellipsis));
      }
      // No RenderFlex overflow from the taller card.
      expect(tester.takeException(), isNull);
    });
  });
}
