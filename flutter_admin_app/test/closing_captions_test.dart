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
  double todayCashOut = 0,
  double savedCashOut = 0,
  double extraCashSales = 0,
  double effectiveCashIn = 0,
  double expectedTillCash = 0,
  double closingCashBalance = 0,
  double? countedClosing,
  double onlineSales = 0,
  double onlineKhataReceived = 0,
  double onlineKhataLoans = 0,
  double onlineVendorPayments = 0,
  double onlineExpenses = 0,
  double extraOnlineSales = 0,
  double effectiveOnlineIn = 0,
  double expectedTillOnline = 0,
  double closingOnlineBalance = 0,
  double closingOnlineTake = 0,
  bool hasClosingRecord = false,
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
    onlineSales: onlineSales,
    onlineSaleCount: 1,
    onlineKhataReceived: onlineKhataReceived,
    onlineKhataReceivedCount: 1,
    onlineKhataLoans: onlineKhataLoans,
    onlineKhataLoanCount: 1,
    onlineVendorPayments: onlineVendorPayments,
    onlineVendorPaymentCount: 1,
    onlineExpenses: onlineExpenses,
    onlineExpenseCount: 1,
    countedClosing: countedClosing,
    todaysEvents: const [],
    hasHistory: true,
    hasClosingRecord: hasClosingRecord,
    closingOnlineTake: closingOnlineTake,
    extraCashSales: extraCashSales,
    extraOnlineSales: extraOnlineSales,
    effectiveCashIn: effectiveCashIn,
    effectiveOnlineIn: effectiveOnlineIn,
    todayCashOut: todayCashOut,
    savedCashOut: savedCashOut,
    expectedTillCash: expectedTillCash,
    expectedTillOnline: expectedTillOnline,
    closingCashBalance: closingCashBalance,
    closingOnlineBalance: closingOnlineBalance,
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
    test('extra is counted minus bills and wasool plus today cash out', () {
      final s = _summary(
        cashSales: 3000,
        khataReceived: 5842,
        todayCashOut: 7210,
        countedClosing: 15640,
      );
      // 15,640 - 3,000 - 5,842 + 7,210 = 14,008.
      expect(drawerCashUnrecorded(s), 14008);
      expect(drawerCashExtra(s), 14008);
      expect(
        drawerExtraCaption(s),
        'Counted Rs. 15,640 - cash bills Rs. 3,000 - wasool '
        'Rs. 5,842 + today\'s cash out Rs. 7,210 = '
        'Rs. 14,008 unbilled cash sale.',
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
      expect(
        drawerExtraCaption(s),
        contains('Rs. 2,000 short, so Rs. 0 added.'),
      );
    });

    test('saved-cash out never enters the drawer arithmetic', () {
      // A 2000 saved-cash payout comes from the pool, not today's
      // drawer: the drawer extra ignores it entirely.
      final s = _summary(
        cashSales: 3000,
        khataReceived: 0,
        savedCashOut: 2000,
        countedClosing: 5000,
      );
      expect(drawerCashUnrecorded(s), 2000);
      expect(drawerCashExtra(s), 2000);
    });

    test('no count means no drawer row', () {
      final s = _summary(cashSales: 3000);
      expect(drawerCashExtra(s), isNull);
    });
  });

  group('online section captions', () {
    testWidgets('negative online balance explains itself in red',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClosingOnlineSection(
              onlineSales: 0,
              onlineKhataReceived: 0,
              onlineVendorPayments: 2900,
              onlineExpenses: 0,
              onlineKhataLoans: 0,
              onlineTotalIn: 0,
              onlineTotalOut: 2900,
              typedOnlineClosing: 0,
              expectedTillOnline: -2900,
              openingOnline: 2770,
              closingOnlineBalance: -130,
            ),
          ),
        ),
      );

      expect(
        find.text(negativeExpectedCaption(online: true)),
        findsOneWidget,
      );
      expect(
        find.text(expectedArithmeticCaption(online: true)),
        findsOneWidget,
      );
      expect(find.text(onlineColumnsCaption), findsOneWidget);
      final figure = tester.widget<Text>(find.text('Rs. -130'));
      expect(figure.style?.color, GraphiteTheme.danger);
      // Three dividers: above the columns, above the till figures,
      // above the balance rows.
      expect(find.byType(Divider), findsNWidgets(3));
    });

    testWidgets('positive online balance has no negative line',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClosingOnlineSection(
              onlineSales: 5310,
              extraOnlineSales: 0,
              onlineKhataReceived: 1000,
              onlineVendorPayments: 2000,
              onlineExpenses: 700,
              onlineKhataLoans: 350,
              onlineTotalIn: 6310,
              onlineTotalOut: 3050,
              typedOnlineClosing: 6310,
              expectedTillOnline: 3260,
              openingOnline: 0,
              closingOnlineBalance: 3260,
            ),
          ),
        ),
      );

      expect(
        find.text(negativeExpectedCaption(online: true)),
        findsNothing,
      );
      expect(find.text(onlineColumnsCaption), findsOneWidget);
      expect(
        find.text(balanceArithmeticCaption(online: true)),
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
            body: SingleChildScrollView(
              child: CashDetailView(summary: s, side: CashDetailSide.online),
            ),
          ),
        ),
      );

      expect(find.text(onlineColumnsCaption), findsOneWidget);
      expect(
        find.text(expectedArithmeticCaption(online: true)),
        findsOneWidget,
      );
      expect(
        find.text(balanceArithmeticCaption(online: true)),
        findsOneWidget,
      );
      expect(
        find.text('No online closing typed for this day yet.'),
        findsOneWidget,
      );
    });

    testWidgets('cash detail explains a negative balance in red',
        (tester) async {
      final s = _summary(
        openingCash: 100,
        cashSales: 0,
        vendorPayments: 500,
        todayCashOut: 500,
        countedClosing: null,
        closingCashBalance: -400,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CashDetailView(summary: s, side: CashDetailSide.cash),
            ),
          ),
        ),
      );

      expect(
        find.text(negativeExpectedCaption(online: false)),
        findsOneWidget,
      );
      expect(find.text(cashColumnsCaption), findsOneWidget);
      expect(
        find.text(expectedArithmeticCaption(online: false)),
        findsOneWidget,
      );
    });
  });
}
