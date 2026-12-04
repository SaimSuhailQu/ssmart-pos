import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_hero_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_metric_card.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

DailyCashSummary _summary({
  double openingCash = 0,
  double openingOnline = 0,
  double cashSales = 0,
  double khataReceived = 0,
  double khataLoans = 0,
  double vendorPayments = 0,
  double expenses = 0,
  double onlineSales = 0,
  double onlineKhataReceived = 0,
  double onlineKhataLoans = 0,
  double onlineVendorPayments = 0,
  double onlineExpenses = 0,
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
    countedClosing: null,
    todaysEvents: const [],
    hasHistory: true,
  );
}

void main() {
  // HapticFeedback talks to the platform channel; without a mock
  // handler the awaited haptic in Pressable/hero gestures throws in
  // tests and the callback behind it never runs.
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async => null,
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('CashDetailView online side', () {
    testWidgets('negative expected online shows as -130 in red, never 0',
        (tester) async {
      // The shopkeeper's case: opening 2,770, online out 2,900.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashDetailView(
              summary: _summary(
                openingOnline: 2770,
                onlineVendorPayments: 2900,
              ),
              side: CashDetailSide.online,
            ),
          ),
        ),
      );

      final expectedText = AppDateUtils.formatCurrency(-130);
      expect(find.text('Online Cash'), findsOneWidget);
      expect(find.text('Opening online'), findsOneWidget);
      expect(find.text('ONLINE IN'), findsOneWidget);
      expect(find.text('ONLINE OUT'), findsOneWidget);
      expect(find.text('EXPECTED ONLINE'), findsOneWidget);
      expect(find.text(expectedText), findsOneWidget);
      final expectedWidget =
          tester.widget<Text>(find.text(expectedText));
      expect(expectedWidget.style?.color, GraphiteTheme.danger);
      // The groups are divider-separated.
      expect(find.byType(Divider), findsNWidgets(4));
    });

    testWidgets('online components sum to the expected total',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashDetailView(
              summary: _summary(
                openingOnline: 1000,
                onlineSales: 500,
                onlineKhataReceived: 100,
                onlineVendorPayments: 200,
                onlineExpenses: 50,
                onlineKhataLoans: 30,
              ),
              side: CashDetailSide.online,
            ),
          ),
        ),
      );

      // Total in 600, total out 280, expected 1,320.
      expect(find.text('Rs. 600'), findsOneWidget);
      expect(find.text('Rs. 280'), findsOneWidget);
      expect(
        find.text(AppDateUtils.formatCurrency(1320)),
        findsOneWidget,
      );
    });
  });

  group('CashDetailView cash side', () {
    testWidgets('cash components sum to the expected total', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CashDetailView(
              summary: _summary(
                openingCash: 100,
                cashSales: 500,
                khataReceived: 50,
                vendorPayments: 200,
                expenses: 30,
                khataLoans: 20,
              ),
              side: CashDetailSide.cash,
            ),
          ),
        ),
      );

      expect(find.text('Offline Cash'), findsOneWidget);
      expect(find.text('Opening cash'), findsOneWidget);
      expect(find.text('CASH IN'), findsOneWidget);
      expect(find.text('CASH OUT'), findsOneWidget);
      expect(find.text('EXPECTED'), findsOneWidget);
      // Total in 550, total out 250, expected 400.
      expect(find.text('Rs. 550'), findsOneWidget);
      expect(find.text('Rs. 250'), findsOneWidget);
      expect(
        find.text(AppDateUtils.formatCurrency(400)),
        findsOneWidget,
      );
      expect(find.byType(Divider), findsNWidgets(4));
    });
  });

  group('dashboard gestures', () {
    testWidgets('long-press on the hero opens the sale history',
        (tester) async {
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GraphiteHeroCard(
              revenue: 100,
              orderCount: 2,
              averageOrder: 50,
              deltaPct: 0,
              dateLabel: 'Thu, 3 Dec',
              onShowHistory: () => opened = true,
            ),
          ),
        ),
      );

      expect(find.text('Long-press for sale history'), findsOneWidget);
      // No pumpAndSettle: the hero's shimmer animation repeats
      // forever, so settling never happens. Explicit pumps flush the
      // awaited haptic + callback instead.
      await tester.longPress(find.byType(GraphiteHeroCard));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(opened, isTrue);
    });

    testWidgets('tap on a metric card fires onTap, long-press onLongPress',
        (tester) async {
      var tapped = false;
      var longPressed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GraphiteMetricCard(
              label: 'Total Online',
              value: 'Rs. 0.00',
              delta: '0.0% vs yesterday',
              icon: CupertinoIcons.money_dollar_circle_fill,
              onTap: () => tapped = true,
              onLongPress: () => longPressed = true,
            ),
          ),
        ),
      );

      await tester.tap(find.byType(GraphiteMetricCard));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
      expect(longPressed, isFalse);

      await tester.longPress(find.byType(GraphiteMetricCard));
      await tester.pumpAndSettle();
      expect(longPressed, isTrue);
    });
  });
}
