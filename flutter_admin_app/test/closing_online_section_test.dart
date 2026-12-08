import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// The Dec 4 day, as recorded: opening cash 21,460 / online −2,650;
/// no cash bills, 12,900 cash wasool (all older credit, so previous
/// cash under v2.7.113 — today's cash in is the 5,100 unbilled
/// only), counted 18,000 (5,100 unbilled); online take 500 (500
/// unbilled), 2,000 online vendor payment, 5,000 saved-cash payout.
/// Closing cash 34,460, online −4,150.
DailyCashSummary _dec4Summary() {
  return DailyCashSummary(
    day: DateTime(2026, 12, 4),
    openingCash: 21460,
    openingOnline: -2650,
    cashSales: 0,
    cashSaleCount: 0,
    khataReceived: 0,
    khataReceivedCount: 0,
    khataReceivedSameDay: 0,
    khataReceivedOlder: 12900,
    khataLoans: 0,
    khataLoanCount: 0,
    vendorPayments: 5000,
    vendorPaymentCount: 1,
    expenses: 0,
    expenseCount: 0,
    adjustmentsIn: 0,
    adjustmentInCount: 0,
    adjustmentsOut: 0,
    adjustmentOutCount: 0,
    onlineSales: 0,
    onlineKhataReceived: 0,
    onlineVendorPayments: 2000,
    onlineVendorPaymentCount: 1,
    onlineExpenses: 0,
    onlineKhataLoans: 0,
    countedClosing: 18000,
    todaysEvents: const [],
    hasHistory: true,
    hasClosingRecord: true,
    closingOnlineTake: 500,
    extraCashSales: 5100,
    extraOnlineSales: 500,
    effectiveCashIn: 5100,
    effectiveOnlineIn: 500,
    todayCashOut: 0,
    savedCashOut: 5000,
    todayVendorPayments: 0,
    todayExpenses: 0,
    todayKhataLoans: 0,
    savedVendorPayments: 5000,
    expectedTillCash: 12900,
    expectedTillOnline: 0,
    closingCashBalance: 34460,
    closingOnlineBalance: -4150,
  );
}

DailyCashSummary _emptySummary() {
  return DailyCashSummary(
    day: DateTime(2026, 12, 5),
    openingCash: 0,
    cashSales: 0,
    cashSaleCount: 0,
    khataReceived: 0,
    khataReceivedCount: 0,
    khataLoans: 0,
    khataLoanCount: 0,
    vendorPayments: 0,
    vendorPaymentCount: 0,
    expenses: 0,
    expenseCount: 0,
    adjustmentsIn: 0,
    adjustmentInCount: 0,
    adjustmentsOut: 0,
    adjustmentOutCount: 0,
    countedClosing: null,
    todaysEvents: const [],
    hasHistory: false,
  );
}

void main() {
  group('Dec 4 layout (v2.7.61 redesign)', () {
    testWidgets('cash container renders the exact Dec 4 figures',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ClosingCashSection(summary: _dec4Summary()),
            ),
          ),
        ),
      );

      expect(find.text('CASH'), findsOneWidget);
      expect(find.text('Bills'), findsOneWidget);
      expect(find.text('Unbilled cash'), findsOneWidget);
      expect(find.text('Wasool'), findsOneWidget);
      expect(find.text('Vendors'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Udhaar out'), findsOneWidget);
      // Flow totals: Total in 5,100 (today's cash in only — the
      // 12,900 older Wasool is previous cash), Total out 0 (today's
      // drawer only — the 5,000 saved payout lives in the
      // roll-forward).
      expect(find.text('Total in'), findsOneWidget);
      expect(find.text('Total out'), findsOneWidget);
      expect(find.textContaining('Drawer Count'), findsOneWidget);
      expect(find.text('+Rs. 5,100 unbilled'), findsOneWidget);
      expect(find.text('Opening cash'), findsOneWidget);
      expect(find.text("Today's drawer cash"), findsOneWidget);
      // The older Wasool rides the roll-forward as its own line so
      // the roll-forward still reconciles: 21,460 + 5,100 + 12,900
      // − 5,000 = 34,460.
      expect(find.text('Wasool to previous cash'), findsOneWidget);
      expect(find.text('Rs. 12,900'), findsOneWidget);
      expect(find.text('Saved-cash payouts'), findsOneWidget);
      expect(find.text('-Rs. 5,000'), findsOneWidget);
      expect(find.text('Closing cash balance'), findsOneWidget);
      expect(find.text('Rs. 34,460'), findsOneWidget);
      expect(find.text('Rs. 21,460'), findsOneWidget);
      // No formula paragraphs in the card body any more.
      expect(find.text(cashColumnsCaption), findsNothing);
      expect(find.text(expectedArithmeticCaption(online: false)),
          findsNothing);
      expect(find.text(balanceArithmeticCaption(online: false)),
          findsNothing);
    });

    testWidgets('online container renders the exact Dec 4 figures',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ClosingOnlineSection(summary: _dec4Summary()),
            ),
          ),
        ),
      );

      expect(find.text('ONLINE'), findsOneWidget);
      expect(find.text('Bills'), findsOneWidget);
      expect(find.text('Unbilled online'), findsOneWidget);
      expect(find.text('Wasool'), findsOneWidget);
      expect(find.textContaining('Received Online'), findsOneWidget);
      // Gross till check: typed 500 against expected 0 → +500.
      expect(find.text('+Rs. 500 unbilled'), findsOneWidget);
      expect(find.text('Opening online'), findsOneWidget);
      expect(find.text('-Rs. 2,650'), findsOneWidget);
      expect(find.text('Today net'), findsOneWidget);
      expect(find.text('-Rs. 1,500'), findsOneWidget);
      expect(find.text('Closing online balance'), findsOneWidget);
      expect(find.text('-Rs. 4,150'), findsOneWidget);
      expect(
        find.text(negativeBalanceCaption(online: true, balance: -4150)),
        findsOneWidget,
      );
      expect(find.text(onlineColumnsCaption), findsNothing);
      expect(find.text(expectedArithmeticCaption(online: true)),
          findsNothing);
      expect(find.text(balanceArithmeticCaption(online: true)),
          findsNothing);
    });

    testWidgets('(i) button opens the dialog with the full formulas',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ClosingCashSection(summary: _dec4Summary()),
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('How these figures work'));
      await tester.pumpAndSettle();

      expect(find.text('How these figures work'), findsOneWidget);
      expect(find.text(cashColumnsCaption), findsOneWidget);
      expect(find.text(expectedArithmeticCaption(online: false)),
          findsOneWidget);
      expect(find.text(balanceArithmeticCaption(online: false)),
          findsOneWidget);
      expect(find.text(onlineColumnsCaption), findsOneWidget);
      expect(find.text(expectedArithmeticCaption(online: true)),
          findsOneWidget);
      expect(find.text(balanceArithmeticCaption(online: true)),
          findsOneWidget);
    });
  });

  group('empty and negative days', () {
    testWidgets('empty day renders zeros and the no-count lines',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ClosingCashSection(summary: _emptySummary()),
                  ClosingOnlineSection(summary: _emptySummary()),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('No count recorded for this day yet.'),
          findsOneWidget);
      expect(
        find.text('No online closing typed for this day yet.'),
        findsOneWidget,
      );
      expect(find.textContaining('Rs. 0'), findsWidgets);
    });

    testWidgets('negative online balance shows the negative line',
        (tester) async {
      final s = _dec4Summary();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClosingOnlineSection(summary: s),
          ),
        ),
      );

      expect(
        find.text(negativeBalanceCaption(online: true, balance: -4150)),
        findsOneWidget,
      );
      final figure = tester.widget<Text>(find.text('-Rs. 4,150').first);
      expect(figure.style?.color, GraphiteTheme.danger);
    });

    testWidgets('shortage shows a red short pill, never an unbilled one',
        (tester) async {
      final s = DailyCashSummary(
        day: DateTime(2026, 12, 4),
        openingCash: 0,
        cashSales: 450,
        cashSaleCount: 1,
        khataReceived: 0,
        khataReceivedCount: 0,
        khataLoans: 0,
        khataLoanCount: 0,
        vendorPayments: 0,
        vendorPaymentCount: 0,
        expenses: 0,
        expenseCount: 0,
        adjustmentsIn: 0,
        adjustmentInCount: 0,
        adjustmentsOut: 0,
        adjustmentOutCount: 0,
        countedClosing: 300,
        todaysEvents: const [],
        hasHistory: true,
        hasClosingRecord: true,
        expectedTillCash: 450,
        closingCashBalance: -150,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ClosingCashSection(summary: s),
            ),
          ),
        ),
      );

      expect(find.text('-Rs. 150 short'), findsOneWidget);
      expect(find.textContaining('unbilled'), findsNothing);
    });
  });

  testWidgets('two-column labels wrap instead of truncating at 320pt',
      (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                ClosingCashSection(summary: _dec4Summary()),
                const SizedBox(height: 12),
                ClosingOnlineSection(summary: _dec4Summary()),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The exact labels the user saw cut off mid-word.
    expect(find.text('Unbilled online'), findsOneWidget);
    expect(find.text('Unbilled cash'), findsOneWidget);
    expect(find.text('CASH'), findsOneWidget);
    expect(find.text('ONLINE'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Amounts stay readable at the narrow width.
    expect(
      find.text(AppDateUtils.formatCurrency(34460)),
      findsOneWidget,
    );
  });
}
