import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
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
  double? khataReceivedSameDay,
  double khataReceivedOlder = 0,
  double khataLoans = 0,
  double vendorPayments = 0,
  double expenses = 0,
  double adjustmentsIn = 0,
  double adjustmentsOut = 0,
  double todayCashOut = 0,
  double savedCashOut = 0,
  double todayVendorPayments = 0,
  double todayExpenses = 0,
  double todayKhataLoans = 0,
  double extraCashSales = 0,
  double effectiveCashIn = 0,
  double expectedTillCash = 0,
  double cashShortage = 0,
  double closingCashBalance = 0,
  double? countedClosing,
  double onlineSales = 0,
  double onlineKhataReceived = 0,
  double? onlineKhataReceivedSameDay,
  double onlineKhataReceivedOlder = 0,
  double onlineKhataLoans = 0,
  double onlineVendorPayments = 0,
  double onlineExpenses = 0,
  double extraOnlineSales = 0,
  double effectiveOnlineIn = 0,
  double expectedTillOnline = 0,
  double onlineShortage = 0,
  double closingOnlineBalance = 0,
  double closingOnlineTake = 0,
  bool hasClosingRecord = false,
  List<CashFlowEvent> todaysEvents = const [],
  List<CashMovement> movementsToday = const [],
  double movementCashNet = 0,
  double movementOnlineNet = 0,
  List<SaleRefundOutflow> refundsToday = const [],
  double refundCashOut = 0,
  double refundOnlineOut = 0,
}) {
  return DailyCashSummary(
    day: DateTime(2026, 12, 3),
    openingCash: openingCash,
    openingOnline: openingOnline,
    cashSales: cashSales,
    cashSaleCount: 1,
    khataReceived: khataReceived,
    khataReceivedCount: 1,
    khataReceivedSameDay: khataReceivedSameDay ?? khataReceived,
    khataReceivedOlder: khataReceivedOlder,
    khataLoans: khataLoans,
    khataLoanCount: 1,
    vendorPayments: vendorPayments,
    vendorPaymentCount: 1,
    expenses: expenses,
    expenseCount: 1,
    adjustmentsIn: adjustmentsIn,
    adjustmentInCount: adjustmentsIn > 0 ? 1 : 0,
    adjustmentsOut: adjustmentsOut,
    adjustmentOutCount: adjustmentsOut > 0 ? 1 : 0,
    onlineSales: onlineSales,
    onlineSaleCount: 1,
    onlineKhataReceived: onlineKhataReceived,
    onlineKhataReceivedCount: 1,
    onlineKhataReceivedSameDay:
        onlineKhataReceivedSameDay ?? onlineKhataReceived,
    onlineKhataReceivedOlder: onlineKhataReceivedOlder,
    onlineKhataLoans: onlineKhataLoans,
    onlineKhataLoanCount: 1,
    onlineVendorPayments: onlineVendorPayments,
    onlineVendorPaymentCount: 1,
    onlineExpenses: onlineExpenses,
    onlineExpenseCount: 1,
    countedClosing: countedClosing,
    todaysEvents: todaysEvents,
    hasHistory: true,
    hasClosingRecord: hasClosingRecord,
    closingOnlineTake: closingOnlineTake,
    extraCashSales: extraCashSales,
    extraOnlineSales: extraOnlineSales,
    effectiveCashIn: effectiveCashIn,
    effectiveOnlineIn: effectiveOnlineIn,
    todayCashOut: todayCashOut,
    savedCashOut: savedCashOut,
    todayVendorPayments: todayVendorPayments,
    todayExpenses: todayExpenses,
    todayKhataLoans: todayKhataLoans,
    expectedTillCash: expectedTillCash,
    expectedTillOnline: expectedTillOnline,
    cashShortage: cashShortage,
    onlineShortage: onlineShortage,
    closingCashBalance: closingCashBalance,
    closingOnlineBalance: closingOnlineBalance,
    movementCashNet: movementCashNet,
    movementOnlineNet: movementOnlineNet,
    movementsToday: movementsToday,
    refundCashOut: refundCashOut,
    refundOnlineOut: refundOnlineOut,
    refundsToday: refundsToday,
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
      // In: 800 bills + 750 unbilled + 120 wasool = 1670.
      // Out: 300 vendor + 200 expense + 50 udhaar = 550.
      // Till: expected 800 + 120 − 550 = 370, counted 1120,
      // gap 750 = the unbilled sales. Balance 1000 + 1670 − 550.
      final s = _summary(
        openingCash: 1000,
        cashSales: 800,
        extraCashSales: 750,
        effectiveCashIn: 1670,
        khataReceived: 120,
        vendorPayments: 300,
        todayVendorPayments: 300,
        todayCashOut: 550,
        expenses: 200,
        todayExpenses: 200,
        khataLoans: 50,
        todayKhataLoans: 50,
        countedClosing: 1120,
        expectedTillCash: 370,
        closingCashBalance: 2120,
        hasClosingRecord: true,
      );
      await _pump(tester, s, CashDetailSide.cash);

      expect(find.text('Offline Cash'), findsOneWidget);
      expect(find.text('Cash POS Bills'), findsOneWidget);
      expect(find.text('Unbilled cash'),
          findsOneWidget);
      expect(
        find.text(
          "Cash wasool (today's credit — already counted in "
          'unbilled cash)',
        ),
        findsOneWidget,
      );
      expect(find.text('Total Offline In'), findsOneWidget);
      expect(find.text('Rs. 1,670'), findsOneWidget);
      // Rs. 1,120 renders twice in this fixture, legitimately: the
      // counted closing in the 22pt till figure, and today's net
      // cash (1,670 in − 550 out) in the balance block. Scope the
      // till-figure assertion to the 22pt text.
      expect(find.text('Rs. 1,120'), findsNWidgets(2));
      final counted = tester.widget<Text>(
        find.byWidgetPredicate(
          (w) =>
              w is Text &&
              w.data == 'Rs. 1,120' &&
              w.style?.fontSize == 22.0,
        ),
      );
      expect(counted.style?.fontSize, 22.0);
      expect(find.text('Vendor payments'), findsOneWidget);
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Udhaar out'), findsOneWidget);
      expect(find.text('Total out'), findsOneWidget);
      expect(find.text('Rs. 550'), findsOneWidget);
      expect(find.text('RECORDED / EXPECTED'), findsOneWidget);
      expect(find.text('COUNTED CLOSING CASH'), findsOneWidget);
      expect(
        find.text(AppDateUtils.formatCurrency(370)),
        findsOneWidget,
      );
      expect(
        find.text(
          'Counted is Rs. 750 more than expected — that extra is '
          'unbilled cash sales from the closing count.',
        ),
        findsOneWidget,
      );
      expect(find.text('Opening cash'), findsOneWidget);
      expect(find.text("Today's net cash"), findsOneWidget);
      expect(find.text('Closing cash balance'), findsOneWidget);
      expect(find.text(AppDateUtils.formatCurrency(2120)), findsOneWidget);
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
      // In: 400 bills + 0 unbilled + 150 wasool = 650.
      // Out: 900 vendor + 100 expense = 1000. Net -350.
      // Till (gross): expected 400 + 150 = 550, typed 200,
      // gap -350 = the online shortfall. Payouts enter neither side.
      // Balance -200 + 650 − 1000 = -550 (red).
      final s = _summary(
        openingOnline: -200,
        onlineSales: 400,
        extraOnlineSales: 0,
        effectiveOnlineIn: 650,
        onlineKhataReceived: 150,
        onlineVendorPayments: 900,
        onlineExpenses: 100,
        closingOnlineTake: 200,
        expectedTillOnline: 550,
        onlineShortage: 350,
        closingOnlineBalance: -550,
        hasClosingRecord: true,
      );
      await _pump(tester, s, CashDetailSide.online);

      expect(find.text('Online Cash'), findsOneWidget);
      expect(find.text('Online POS Bills'), findsOneWidget);
      expect(find.text('Unbilled online'),
          findsOneWidget);
      expect(
        find.text(
          "Online wasool (today's credit — already counted in "
          'unbilled online)',
        ),
        findsOneWidget,
      );
      expect(find.text('Total Online In'), findsOneWidget);
      expect(find.text('Rs. 650'), findsOneWidget);
      expect(find.text('Total out'), findsOneWidget);
      expect(find.text('Rs. 1,000'), findsOneWidget);
      expect(find.text('TYPED ONLINE CLOSING'), findsOneWidget);
      expect(find.text('RECORDED / EXPECTED'), findsOneWidget);
      expect(
        find.text(
          'Typed is Rs. 350 less than expected — today\'s online '
          'receipts are short by that much.',
        ),
        findsOneWidget,
      );
      expect(find.text('Opening online'), findsOneWidget);
      expect(find.text("Today's net online"), findsOneWidget);
      expect(find.text('Closing online balance'), findsOneWidget);
      expect(
        find.text(AppDateUtils.formatCurrency(-350)),
        findsOneWidget,
      );
      final balance = tester
          .widget<Text>(find.text(AppDateUtils.formatCurrency(-550)));
      expect(balance.style?.color, GraphiteTheme.danger);
      expect(
        find.text(
          'Online balance is -Rs. 550: across this month so far, '
          'Rs. 550 more online money has gone out than has come in.',
        ),
        findsOneWidget,
      );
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

  group('CashDetailView wasool rows (v2.7.202)', () {
    const cashSameDayClosed =
        "Cash wasool (today's credit — already counted in "
        'unbilled cash)';
    const cashOlder =
        'Cash wasool (older credit — to previous cash, '
        'not in total)';
    const onlineSameDayClosed =
        "Online wasool (today's credit — already counted in "
        'unbilled online)';
    const onlineOlder =
        'Online wasool (older credit — to previous online, '
        'not in total)';

    testWidgets('cash same-day only: labelled inside unbilled, '
        'total unchanged', (tester) async {
      // Dec 14 shape: counted 8,850 + 5,660 paid out = 14,510
      // unbilled; the 1,155 same-day wasool was in the count.
      await _pump(
        tester,
        _summary(
          extraCashSales: 14510,
          effectiveCashIn: 14510,
          khataReceived: 1155,
          vendorPayments: 660,
          khataLoans: 5000,
          todayVendorPayments: 660,
          todayKhataLoans: 5000,
          todayCashOut: 5660,
          countedClosing: 8850,
          hasClosingRecord: true,
        ),
        CashDetailSide.cash,
      );
      expect(find.text(cashSameDayClosed), findsOneWidget);
      expect(find.text('1,155'), findsOneWidget);
      expect(find.text(cashOlder), findsNothing);
      expect(find.text('Cash Khata Wasool'), findsNothing);
      expect(find.text('Rs. 14,510'), findsOneWidget);
    });

    testWidgets('cash older only: labelled to previous cash, '
        'total unchanged', (tester) async {
      await _pump(
        tester,
        _summary(
          cashSales: 1000,
          extraCashSales: 2000,
          effectiveCashIn: 3000,
          khataReceivedOlder: 700,
          vendorPayments: 500,
          todayVendorPayments: 500,
          todayCashOut: 500,
          countedClosing: 2600,
          hasClosingRecord: true,
        ),
        CashDetailSide.cash,
      );
      expect(find.text(cashOlder), findsOneWidget);
      expect(find.text('700'), findsOneWidget);
      expect(find.text(cashSameDayClosed), findsNothing);
      expect(find.text('Rs. 3,000'), findsOneWidget);
    });

    testWidgets('cash both legs: both labelled, total unchanged',
        (tester) async {
      await _pump(
        tester,
        _summary(
          cashSales: 1000,
          extraCashSales: 2000,
          effectiveCashIn: 3000,
          khataReceived: 300,
          khataReceivedOlder: 700,
          vendorPayments: 500,
          todayVendorPayments: 500,
          todayCashOut: 500,
          countedClosing: 2600,
          hasClosingRecord: true,
        ),
        CashDetailSide.cash,
      );
      expect(find.text(cashSameDayClosed), findsOneWidget);
      expect(find.text(cashOlder), findsOneWidget);
      expect(find.text('Rs. 3,000'), findsOneWidget);
    });

    testWidgets('cash neither leg: plain zero row stays',
        (tester) async {
      await _pump(
        tester,
        _summary(cashSales: 1000, effectiveCashIn: 1000, vendorPayments: 500, todayVendorPayments: 500, todayCashOut: 500),
        CashDetailSide.cash,
      );
      expect(find.text('Cash Khata Wasool'), findsOneWidget);
      expect(find.text(cashSameDayClosed), findsNothing);
      expect(find.text(cashOlder), findsNothing);
      expect(find.text('Rs. 1,000'), findsOneWidget);
    });

    testWidgets('cash same-day before a count: plain label, '
        'it sits in the total', (tester) async {
      await _pump(
        tester,
        _summary(
          cashSales: 1000,
          effectiveCashIn: 1300,
          khataReceived: 300,
          vendorPayments: 500,
          todayVendorPayments: 500,
          todayCashOut: 500,
        ),
        CashDetailSide.cash,
      );
      expect(
        find.text("Cash wasool (today's credit)"),
        findsOneWidget,
      );
      expect(find.text(cashSameDayClosed), findsNothing);
      expect(find.text('Rs. 1,300'), findsOneWidget);
    });

    testWidgets('online same-day only: labelled inside unbilled, '
        'total unchanged', (tester) async {
      await _pump(
        tester,
        _summary(
          onlineSales: 1000,
          extraOnlineSales: 2000,
          effectiveOnlineIn: 3000,
          onlineKhataReceived: 300,
          onlineVendorPayments: 500,
          closingOnlineTake: 2600,
          hasClosingRecord: true,
        ),
        CashDetailSide.online,
      );
      expect(find.text(onlineSameDayClosed), findsOneWidget);
      expect(find.text(onlineOlder), findsNothing);
      expect(find.text('Online Khata Wasool'), findsNothing);
      expect(find.text('Rs. 3,000'), findsOneWidget);
    });

    testWidgets('online older only: labelled to previous online, '
        'total unchanged', (tester) async {
      await _pump(
        tester,
        _summary(
          onlineSales: 1000,
          extraOnlineSales: 2000,
          effectiveOnlineIn: 3000,
          onlineKhataReceivedOlder: 700,
          onlineVendorPayments: 500,
          closingOnlineTake: 2600,
          hasClosingRecord: true,
        ),
        CashDetailSide.online,
      );
      expect(find.text(onlineOlder), findsOneWidget);
      expect(find.text('700'), findsOneWidget);
      expect(find.text(onlineSameDayClosed), findsNothing);
      expect(find.text('Rs. 3,000'), findsOneWidget);
    });

    testWidgets('online both legs: both labelled, total unchanged',
        (tester) async {
      await _pump(
        tester,
        _summary(
          onlineSales: 1000,
          extraOnlineSales: 2000,
          effectiveOnlineIn: 3000,
          onlineKhataReceived: 300,
          onlineKhataReceivedOlder: 700,
          onlineVendorPayments: 500,
          closingOnlineTake: 2600,
          hasClosingRecord: true,
        ),
        CashDetailSide.online,
      );
      expect(find.text(onlineSameDayClosed), findsOneWidget);
      expect(find.text(onlineOlder), findsOneWidget);
      expect(find.text('Rs. 3,000'), findsOneWidget);
    });

    testWidgets('online neither leg: plain zero row stays',
        (tester) async {
      await _pump(
        tester,
        _summary(onlineSales: 1000, effectiveOnlineIn: 1000, onlineVendorPayments: 500),
        CashDetailSide.online,
      );
      expect(find.text('Online Khata Wasool'), findsOneWidget);
      expect(find.text(onlineSameDayClosed), findsNothing);
      expect(find.text(onlineOlder), findsNothing);
      expect(find.text('Rs. 1,000'), findsOneWidget);
    });

    testWidgets('online same-day before a take: plain label, '
        'it sits in the total', (tester) async {
      await _pump(
        tester,
        _summary(
          onlineSales: 1000,
          effectiveOnlineIn: 1300,
          onlineKhataReceived: 300,
          onlineVendorPayments: 500,
        ),
        CashDetailSide.online,
      );
      expect(
        find.text("Online wasool (today's credit)"),
        findsOneWidget,
      );
      expect(find.text(onlineSameDayClosed), findsNothing);
      expect(find.text('Rs. 1,300'), findsOneWidget);
    });
  });

  group('CashDetailView workings (v2.7.61)', () {
    testWidgets('cash sheet itemises saved payouts, corrections, '
        'transfers and refunds', (tester) async {
      // Dec 4 shape: opening 10,000 + effective in 18,000 − saved
      // 5,000 + correction 300 − deposit 1,000 − refund 400 = 21,900.
      // Total out 5,400 already includes the 400 refund.
      final s = _summary(
        openingCash: 10000,
        khataReceived: 12900,
        extraCashSales: 5100,
        effectiveCashIn: 18000,
        vendorPayments: 5000,
        savedCashOut: 5000,
        adjustmentsIn: 300,
        countedClosing: 18000,
        expectedTillCash: 12900,
        closingCashBalance: 21900,
        hasClosingRecord: true,
        todaysEvents: [
          CashFlowEvent(
            kind: CashFlowKind.vendorPayment,
            day: DateTime(2026, 12, 3),
            amount: 5000,
            label: 'Hafiz Bilal',
            detail: '18:30 · PO #18 · Saved cash',
            timestamp: DateTime(2026, 12, 3, 18, 30),
            isSavedCash: true,
          ),
          CashFlowEvent(
            kind: CashFlowKind.adjustment,
            day: DateTime(2026, 12, 3),
            amount: 300,
            label: 'Found cash',
            detail: '17:00',
            timestamp: DateTime(2026, 12, 3, 17),
          ),
        ],
        movementsToday: const [
          CashMovement(
            id: 'm1',
            kind: CashMovementKind.deposit,
            sourcePool: '',
            amount: 1000,
            note: '',
            timestamp: '2026-12-03T16:00:00',
          ),
        ],
        movementCashNet: -1000,
        refundsToday: const [
          SaleRefundOutflow(
            saleId: 's-9',
            amount: 400,
            paymentMethod: 'Cash',
            timestamp: '2026-12-03T19:00:00',
          ),
        ],
        refundCashOut: 400,
      );
      await _pump(tester, s, CashDetailSide.cash);

      expect(find.text('SAVED-CASH PAYOUTS'), findsOneWidget);
      expect(
        find.text('Hafiz Bilal · 18:30 · PO #18 · Saved cash'),
        findsOneWidget,
      );
      expect(find.text('Total saved-cash out'), findsOneWidget);
      expect(find.text('CORRECTIONS'), findsOneWidget);
      expect(find.text('Found cash · Drawer · 17:00'), findsOneWidget);
      expect(find.text('CLOSED-DAY REFUNDS'), findsOneWidget);
      expect(find.text('Refund — sale #s-9 · 19:00'), findsOneWidget);
      // The Refunds label appears twice: the CASH OUT column row
      // and the breakdown total.
      expect(find.text('Refunds'), findsNWidgets(2));
      expect(
        find.text(
          'These rows break down figures already counted above — '
          'they are not added again.',
        ),
        findsOneWidget,
      );
      expect(find.text('POOL TRANSFERS'), findsOneWidget);
      expect(find.text('Cash → Online deposit · 16:00'), findsOneWidget);
      expect(find.text('-Rs. 1,000'), findsOneWidget);
      expect(
        find.text(
          'Closing cash balance = opening cash + today\'s net cash '
          '+ pool transfers.',
        ),
        findsOneWidget,
      );
      expect(find.text(AppDateUtils.formatCurrency(21900)), findsOneWidget);
      expect(
        find.text(
          'Counted is Rs. 5,100 more than expected — that extra is '
          'unbilled cash sales from the closing count.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('online sheet itemises transfers and refunds in the '
        'balance block', (tester) async {
      // Opening 2,770 + in 500 − out 2,000 + deposit 1,000 −
      // refund 200 = 2,070. The refund sits outside Total out.
      final s = _summary(
        openingOnline: 2770,
        extraOnlineSales: 500,
        effectiveOnlineIn: 500,
        onlineVendorPayments: 2000,
        closingOnlineTake: 500,
        expectedTillOnline: 0,
        closingOnlineBalance: 2070,
        hasClosingRecord: true,
        movementsToday: const [
          CashMovement(
            id: 'm1',
            kind: CashMovementKind.deposit,
            sourcePool: '',
            amount: 1000,
            note: '',
            timestamp: '2026-12-03T16:00:00',
          ),
        ],
        movementOnlineNet: 1000,
        refundsToday: const [
          SaleRefundOutflow(
            saleId: 's-9',
            amount: 200,
            paymentMethod: 'Bank Transfer',
            timestamp: '2026-12-03T19:00:00',
          ),
        ],
        refundOnlineOut: 200,
      );
      await _pump(tester, s, CashDetailSide.online);

      expect(find.text('POOL TRANSFERS'), findsOneWidget);
      expect(find.text('Cash → Online deposit · 16:00'), findsOneWidget);
      expect(find.text('CLOSED-DAY REFUNDS'), findsOneWidget);
      expect(find.text('Refund — sale #s-9 · 19:00'), findsOneWidget);
      expect(find.text('-Rs. 200'), findsOneWidget);
      expect(
        find.text(
          'Closing online balance = opening online + today\'s net '
          'online + pool transfers − refunds.',
        ),
        findsOneWidget,
      );
      expect(find.text(AppDateUtils.formatCurrency(2070)), findsOneWidget);
      expect(
        find.text(
          'Typed is Rs. 500 more than expected — that extra is '
          'unbilled online sales from the closing count.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('long labels wrap instead of truncating at 320pt',
        (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final s = _summary(
        openingCash: 1000,
        cashSales: 800,
        extraCashSales: 750,
        effectiveCashIn: 1670,
        khataReceived: 120,
        countedClosing: 1120,
        expectedTillCash: 370,
        closingCashBalance: 2120,
        hasClosingRecord: true,
      );
      await _pump(tester, s, CashDetailSide.cash);
      await tester.pump();

      expect(
        find.text('Unbilled cash'),
        findsOneWidget,
      );
      expect(find.text('COUNTED CLOSING CASH'), findsOneWidget);
      expect(find.text('RECORDED / EXPECTED'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
