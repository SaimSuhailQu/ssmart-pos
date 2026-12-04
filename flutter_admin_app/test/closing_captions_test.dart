import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

DailyCashSummary _summary({
  double openingCash = 0,
  double openingOnline = 0,
  double cashSales = 0,
  double khataReceived = 0,
  double khataLoans = 0,
  double vendorPayments = 0,
  double expenses = 0,
  double? countedClosing,
}) {
  return DailyCashSummary(
    day: DateTime(2026, 12, 3),
    openingCash: openingCash,
    openingOnline: openingOnline,
    cashSales: cashSales,
    cashSaleCount: 1,
    khataReceived: khataReceived,
    khataReceivedCount: 1,
    khataLoans: khataLoans,
    khataLoanCount: 1,
    vendorPayments: vendorPayments,
    vendorPaymentCount: 1,
    expenses: expenses,
    expenseCount: 1,
    adjustmentsIn: 0,
    adjustmentInCount: 0,
    adjustmentsOut: 0,
    adjustmentOutCount: 0,
    onlineSales: 0,
    onlineSaleCount: 1,
    onlineKhataReceived: 0,
    onlineKhataReceivedCount: 1,
    onlineKhataLoans: 0,
    onlineKhataLoanCount: 1,
    onlineVendorPayments: 0,
    onlineVendorPaymentCount: 1,
    onlineExpenses: 0,
    onlineExpenseCount: 1,
    countedClosing: countedClosing,
    todaysEvents: const [],
    hasHistory: true,
  );
}

void main() {
  group('counted gap caption', () {
    test('counted above expected says more, never a cause', () {
      expect(
        countedGapCaption(15640, 13662),
        'Counted is Rs. 1,978 more than expected.',
      );
    });

    test('counted below expected says less', () {
      expect(
        countedGapCaption(13000, 13662),
        'Counted is Rs. 662 less than expected.',
      );
    });

    test('equal counts match', () {
      expect(countedGapCaption(13662, 13662), 'Counted matches expected.');
    });
  });

  group('drawer arithmetic', () {
    test('extra is counted minus bills and wasool plus paid out', () {
      final s = _summary(
        cashSales: 3000,
        khataReceived: 5842,
        vendorPayments: 5260,
        expenses: 0,
        khataLoans: 1950,
        countedClosing: 15640,
      );
      // 15,640 - 3,000 - 5,842 + (5,260 + 0 + 1,950) = 14,008.
      expect(drawerCashUnrecorded(s), 14008);
      expect(drawerCashExtra(s), 14008);
      expect(totalSaleInclDrawerCash(s, 3020), 17028);
      expect(
        drawerExtraCaption(s),
        'Counted Rs. 15,640 - cash bills Rs. 3,000 - wasool '
        'Rs. 5,842 + paid out Rs. 7,210 = Rs. 14,008 extra sale.',
      );
    });

    test('negative unrecorded clamps to zero and says so', () {
      final s = _summary(
        cashSales: 3000,
        khataReceived: 0,
        countedClosing: 1000,
      );
      expect(drawerCashUnrecorded(s), -2000);
      expect(drawerCashExtra(s), 0);
      expect(totalSaleInclDrawerCash(s, 3020), 3020);
      expect(
        drawerExtraCaption(s),
        contains('Rs. -2,000 - below the recorded cash, so Rs. 0 added.'),
      );
    });

    test('no count means no drawer row', () {
      final s = _summary(cashSales: 3000);
      expect(drawerCashExtra(s), isNull);
      expect(totalSaleInclDrawerCash(s, 3020), isNull);
    });
  });

  group('online section captions', () {
    testWidgets('negative expected online explains itself in red',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ClosingOnlineSection(
              onlineSales: 0,
              onlineKhataReceived: 0,
              onlineVendorPayments: 2900,
              onlineExpenses: 0,
              onlineKhataLoans: 0,
              onlineTotalIn: 0,
              onlineTotalOut: 2900,
              expectedOnline: -130,
            ),
          ),
        ),
      );

      expect(find.text('Online spent more than came in.'), findsOneWidget);
      expect(
        find.text(
          'Expected online = opening online + online in - online out.',
        ),
        findsOneWidget,
      );
      final figure = tester.widget<Text>(find.text('Rs. -130'));
      expect(figure.style?.color, GraphiteTheme.danger);
      expect(find.byType(Divider), findsNWidgets(2));
    });

    testWidgets('positive expected online has no spent-more line',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ClosingOnlineSection(
              onlineSales: 5310,
              onlineKhataReceived: 1000,
              onlineVendorPayments: 2000,
              onlineExpenses: 700,
              onlineKhataLoans: 350,
              onlineTotalIn: 6310,
              onlineTotalOut: 3050,
              expectedOnline: 3260,
            ),
          ),
        ),
      );

      expect(find.text('Online spent more than came in.'), findsNothing);
      expect(
        find.text('Online in: sales and wasool. '
            'Online out: vendors, expenses, udhaar given.'),
        findsOneWidget,
      );
    });
  });

  group('detail view captions', () {
    testWidgets('online detail carries the same plain captions',
        (tester) async {
      final s = _summary(openingOnline: 2770, countedClosing: null);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashDetailView(summary: s, side: CashDetailSide.online),
          ),
        ),
      );

      expect(find.text(openingOnlineCaption), findsOneWidget);
      expect(find.text(onlineColumnsCaption), findsOneWidget);
      expect(
        find.text(
          'Expected online = opening online + online in - online out.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('cash detail explains a negative expected too',
        (tester) async {
      final s = _summary(
        openingCash: 100,
        cashSales: 0,
        vendorPayments: 500,
        countedClosing: null,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashDetailView(summary: s, side: CashDetailSide.cash),
          ),
        ),
      );

      expect(find.text('Cash spent more than came in.'), findsOneWidget);
      expect(find.text(openingCashCaption), findsOneWidget);
      expect(find.text(cashColumnsCaption), findsOneWidget);
    });
  });
}
