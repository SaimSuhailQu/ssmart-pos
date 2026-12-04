import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// The reworked CashDetailView (v2.7.44) renders the shared
/// DailyCashSummary: in rows, out rows, the today-scoped till check,
/// and the carried-forward balance — cash and online mirroring each
/// other. These tests pin the rendered figures, not the arithmetic
/// (the model tests own that).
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

Future<void> _pump(WidgetTester tester, DailyCashSummary s,
    CashDetailSide side) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: CashDetailView(summary: s, side: side),
        ),
      ),
    ),
  );
}

void main() {
  group('CashDetailView cash side', () {
    testWidgets('renders in rows, till check, and balance', (tester) async {
      // In: 800 bills + 200 unbilled + 120 wasool = 1120.
      // Out: 300 vendor + 200 expense + 50 udhaar = 550.
      // Till: expected 450, counted 1120. Balance 1450.
      final s = _summary(
        openingCash: 1000,
        cashSales: 800,
        extraCashSales: 200,
        effectiveCashIn: 1120,
        khataReceived: 120,
        vendorPayments: 300,
        todayCashOut: 550,
        expenses: 200,
        khataLoans: 50,
        countedClosing: 1120,
        expectedTillCash: 450,
        closingCashBalance: 1450,
        hasClosingRecord: true,
      );
      await _pump(tester, s, CashDetailSide.cash);

      expect(find.text('Offline Cash'), findsOneWidget);
      expect(find.text('Cash POS Bills'), findsOneWidget);
      expect(find.text('Unbilled Cash Sales (from Daily Closing)'),
          findsOneWidget);
      expect(find.text('Cash Khata Wasool'), findsOneWidget);
      expect(find.text('Total Offline In'), findsOneWidget);
      // 'Rs. 1,120' legitimately appears twice: the 12px Total
      // Offline In total (effectiveCashIn) AND the 22px COUNTED
      // CLOSING CASH till figure (countedClosing) — two different
      // figures that are equal only because this fixture sets both
      // to 1120. Pin both renderings by font size, so neither can
      // silently duplicate or vanish.
      expect(find.text('Rs. 1,120'), findsNWidgets(2));
      final inAndCounted =
          tester.widgetList<Text>(find.text('Rs. 1,120')).toList();
      expect(inAndCounted.any((t) => t.style?.fontSize == 12.0), isTrue);
      expect(inAndCounted.any((t) => t.style?.fontSize == 22.0), isTrue);
      expect(find.text('Vendor payments'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Udhaar out'), findsOneWidget);
      expect(find.text('Total out'), findsOneWidget);
      expect(find.text('Rs. 550'), findsOneWidget);
      expect(find.text('EXPECTED (TODAY)'), findsOneWidget);
      expect(find.text('COUNTED CLOSING CASH'), findsOneWidget);
      expect(
        find.text(AppDateUtils.formatCurrency(450)),
        findsOneWidget,
      );
      expect(find.text('Counted is Rs. 670 more than expected.'),
          findsOneWidget);
      expect(find.text('Opening cash'), findsOneWidget);
      expect(find.text("Today's net cash"), findsOneWidget);
      expect(find.text('Closing cash balance'), findsOneWidget);
      expect(find.text(AppDateUtils.formatCurrency(1450)), findsOneWidget);
      // The saved-cash row appears only when there is saved cash out.
      expect(find.text('Saved cash out'), findsNothing);
    });

    testWidgets('saved-cash out shows as its own row', (tester) async {
      final s = _summary(
        openingCash: 5000,
        cashSales: 1000,
        effectiveCashIn: 1000,
        vendorPayments: 2200,
        todayCashOut: 200,
        savedCashOut: 2000,
        expenses: 200,
        countedClosing: 1000,
        expectedTillCash: 800,
        closingCashBalance: 3800,
        hasClosingRecord: true,
      );
      await _pump(tester, s, CashDetailSide.cash);

      expect(find.text('Saved cash out'), findsOneWidget);
      expect(find.text('2,000'), findsOneWidget);
      expect(
        find.text(AppDateUtils.formatCurrency(3800)),
        findsOneWidget,
      );
    });
  });

  group('CashDetailView online side', () {
    testWidgets('mirrors the cash side, typed take never clamped',
        (tester) async {
      // In: 400 bills + 100 unbilled + 150 wasool = 650.
      // Out: 900 vendor + 100 expense = 1000. Net -350.
      // Till: expected -500, typed 200. Balance -350 (red).
      final s = _summary(
        openingOnline: -200,
        onlineSales: 400,
        extraOnlineSales: 100,
        effectiveOnlineIn: 650,
        onlineKhataReceived: 150,
        onlineVendorPayments: 900,
        onlineExpenses: 100,
        closingOnlineTake: 200,
        expectedTillOnline: -500,
        closingOnlineBalance: -350,
        hasClosingRecord: true,
      );
      await _pump(tester, s, CashDetailSide.online);

      expect(find.text('Online Cash'), findsOneWidget);
      expect(find.text('Online POS Bills'), findsOneWidget);
      expect(find.text('Unbilled Online Sales (from Daily Closing)'),
          findsOneWidget);
      expect(find.text('Online Khata Wasool'), findsOneWidget);
      expect(find.text('Total Online In'), findsOneWidget);
      expect(find.text('Rs. 650'), findsOneWidget);
      expect(find.text('Total out'), findsOneWidget);
      expect(find.text('Rs. 1,000'), findsOneWidget);
      expect(find.text('TYPED ONLINE CLOSING'), findsOneWidget);
      expect(find.text('EXPECTED (TODAY)'), findsOneWidget);
      expect(find.text('Typed is Rs. 700 more than expected.'),
          findsOneWidget);
      expect(find.text('Opening online'), findsOneWidget);
      expect(find.text("Today's net online"), findsOneWidget);
      expect(find.text('Closing online balance'), findsOneWidget);
      // The net row and the balance row both render -350: the
      // balance is the LAST one.
      final balance = tester
          .widgetList<Text>(find.text(AppDateUtils.formatCurrency(-350)))
          .last;
      expect(balance.style?.color, isNotNull);
    });

    testWidgets('no closing typed says so', (tester) async {
      final s = _summary(openingOnline: 250);
      await _pump(tester, s, CashDetailSide.online);

      expect(
        find.text('No online closing typed for this day yet.'),
        findsOneWidget,
      );
    });
  });
}
