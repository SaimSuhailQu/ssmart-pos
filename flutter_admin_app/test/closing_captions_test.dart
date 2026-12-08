import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

DailyCashSummary _summary({
  DateTime? day,
  double openingCash = 0,
  double openingOnline = 0,
  double cashSales = 0,
  double khataReceived = 0,
  // The Wasool split (v2.7.97): when the caller passes a total
  // without the split, the whole total is OLDER credit — the legacy
  // default, same as DayAccounting.fromParts.
  double? khataReceivedSameDay,
  double? khataReceivedOlder,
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
    day: day ?? DateTime(2026, 12, 3),
    openingCash: openingCash,
    openingOnline: openingOnline,
    cashSales: cashSales,
    cashSaleCount: 1,
    khataReceived: khataReceived,
    khataReceivedCount: 1,
    khataReceivedSameDay: khataReceivedSameDay ?? 0,
    khataReceivedOlder:
        khataReceivedOlder ?? khataReceived - (khataReceivedSameDay ?? 0),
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
      // 15,640 - 3,000 - 5,842 (older wasool) + 7,210 = 14,008.
      expect(drawerCashUnrecorded(s), 14008);
      expect(drawerCashExtra(s), 14008);
      expect(
        drawerExtraCaption(s),
        'Counted Rs. 15,640 - cash bills Rs. 3,000 - older wasool '
        'Rs. 5,842 + today\'s cash out Rs. 7,210 = '
        'Rs. 14,008 unbilled cash sale.',
      );
    });

    test('from Dec 8 the caption shows no older-wasool subtraction (v2.7.115)', () {
      final s = _summary(
        day: DateTime(2026, 12, 8),
        cashSales: 0,
        khataReceived: 6100,
        khataReceivedOlder: 6100,
        todayCashOut: 0,
        countedClosing: 19980,
      );
      // 19,980 - 0 + 0 = 19,980: the older Wasool was never in the
      // drawer, so it is not subtracted — and the caption omits the
      // older-wasool term instead of printing a subtraction that
      // never happened.
      expect(drawerCashUnrecorded(s), 19980);
      expect(drawerCashExtra(s), 19980);
      expect(
        drawerExtraCaption(s),
        'Counted Rs. 19,980 - cash bills Rs. 0 + today\'s cash out '
        'Rs. 0 = Rs. 19,980 unbilled cash sale.',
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
      final s = _summary(
        openingOnline: 2770,
        onlineVendorPayments: 2900,
        closingOnlineTake: 0,
        expectedTillOnline: 0,
        closingOnlineBalance: -130,
        hasClosingRecord: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClosingOnlineSection(summary: s),
          ),
        ),
      );

      expect(
        find.text(negativeBalanceCaption(online: true, balance: -130)),
        findsOneWidget,
      );
      final figure = tester.widget<Text>(find.text('-Rs. 130'));
      expect(figure.style?.color, GraphiteTheme.danger);
      // The formula paragraphs live behind the (i) dialog now, not
      // in the section body.
      expect(find.text(onlineColumnsCaption), findsNothing);
      expect(
        find.text(expectedArithmeticCaption(online: true)),
        findsNothing,
      );
      expect(
        find.text(balanceArithmeticCaption(online: true)),
        findsNothing,
      );
    });

    testWidgets('positive online balance has no negative line',
        (tester) async {
      final s = _summary(
        onlineSales: 5310,
        onlineKhataReceived: 1000,
        onlineVendorPayments: 2000,
        onlineExpenses: 700,
        onlineKhataLoans: 350,
        effectiveOnlineIn: 6310,
        closingOnlineTake: 6310,
        expectedTillOnline: 6310,
        closingOnlineBalance: 3260,
        hasClosingRecord: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ClosingOnlineSection(summary: s),
          ),
        ),
      );

      expect(
        find.text(negativeBalanceCaption(online: true, balance: 3260)),
        findsNothing,
      );
      expect(find.text(onlineColumnsCaption), findsNothing);
      expect(
        find.text(balanceArithmeticCaption(online: true)),
        findsNothing,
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
      // The detail sheet states its own balance identity, not the
      // card's carried-forward formula.
      expect(
        find.text(sheetBalanceCaption(online: true)),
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
        find.text(negativeBalanceCaption(online: false, balance: -400)),
        findsOneWidget,
      );
      expect(find.text(cashColumnsCaption), findsOneWidget);
      expect(
        find.text(expectedArithmeticCaption(online: false)),
        findsOneWidget,
      );
    });
  });

  group('till gap caption states what the gap is', () {
    test('cash surplus is unbilled sales, never an anomaly', () {
      expect(
        tillGapCaption(
          counted: 1120,
          expected: 450,
          online: false,
        ),
        'Counted is Rs. 670 more than expected — that extra is '
        'unbilled cash sales from the closing count.',
      );
    });

    test('cash shortfall is a shortage', () {
      expect(
        tillGapCaption(
          counted: 300,
          expected: 450,
          online: false,
        ),
        'Counted is Rs. 150 less than expected — the drawer is '
        'short by that much.',
      );
    });

    test('equal counts match', () {
      expect(
        tillGapCaption(counted: 450, expected: 450, online: false),
        'Counted matches expected.',
      );
    });

    test('online surplus is unbilled sales, never an anomaly', () {
      expect(
        tillGapCaption(
          counted: 500,
          expected: 0,
          online: true,
          subject: 'Typed',
        ),
        'Typed is Rs. 500 more than expected — that extra is '
        'unbilled online sales from the closing count.',
      );
    });

    test('online shortfall is a shortage', () {
      expect(
        tillGapCaption(
          counted: 200,
          expected: 500,
          online: true,
          subject: 'Typed',
        ),
        'Typed is Rs. 300 less than expected — today\'s online '
        'receipts are short by that much.',
      );
    });

    test('online surplus against a gross expected is the unbilled take', () {
      // Typed 500 against gross expected 0 with a 2,000 payout on
      // the day: the payout enters neither side of the till check,
      // so the whole gap is the unbilled recovery.
      expect(
        tillGapCaption(
          counted: 500,
          expected: 0,
          online: true,
          subject: 'Typed',
        ),
        'Typed is Rs. 500 more than expected — that extra is '
        'unbilled online sales from the closing count.',
      );
    });
  });

  group('total sale headline caption', () {
    test('states the v2.7.99 wasool rule: today counts, older is inflow',
        () {
      // The old wording ("Wasool is inflow, never new sales") was
      // the pre-v2.7.99 rule and contradicted the sale once same-day
      // wasool started counting in it.
      expect(
        totalSaleHeadlineCaption,
        'Bills plus unbilled sales from the closing count. '
        'Wasool for today\'s credit counts in the sale; older '
        'wasool is inflow only.',
      );
      expect(totalSaleHeadlineCaption, isNot(contains('never new sales')));
    });
  });

  group('negative balance caption', () {
    test('online negative balance states the month-so-far meaning', () {
      expect(
        negativeBalanceCaption(online: true, balance: -4150),
        'Online balance is -Rs. 4,150: across this month so far, '
        'Rs. 4,150 more online money has gone out than has come in.',
      );
    });

    test('cash negative balance states the month-so-far meaning', () {
      expect(
        negativeBalanceCaption(online: false, balance: -400),
        'Cash balance is -Rs. 400: across this month so far, '
        'Rs. 400 more cash has gone out than has come in.',
      );
    });
  });
}
