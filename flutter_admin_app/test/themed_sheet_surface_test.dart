import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_sheet.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// v2.7.233: same theme in the Offline/Online Cash sheets (owner,
/// 2026-12-19, screenshots of both sheets plain black: "Apply same
/// theme in these screens as well"). The sheets were opaque
/// screenBase while the app carries the ASCII design behind
/// graphite-gradient cards. ThemedSheetSurface recreates the shell
/// stack inside the sheet — base, selected design, card gradient —
/// and respects the pattern-in-cards toggle through the gradient
/// alpha. Figures/wording unchanged.
DailyCashSummary _summary() {
  return DailyCashSummary(
    day: DateTime(2026, 12, 19),
    openingCash: 22315,
    openingOnline: 7930,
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
    hasHistory: true,
    closingCashBalance: 22315,
    closingOnlineBalance: 7930,
    movementsToday: const [],
  );
}

double _sheetGradientAlpha(WidgetTester tester) {
  final box = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox));
  for (final b in box) {
    final decoration = b.decoration;
    if (decoration is BoxDecoration && decoration.gradient != null) {
      return (decoration.gradient! as LinearGradient).colors.first.a;
    }
  }
  fail('no gradient DecoratedBox in themed sheet surface');
}

Future<void> _pumpCashSheet(WidgetTester tester, CashDetailSide side) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CashDetailSheetBody(
          child: CashDetailView(summary: _summary(), side: side),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() {
    AsciiBackgroundSettings.patternInCards.value = true;
    AsciiBackgroundSettings.design.value = asciiDesignById('waves');
  });
  tearDown(() {
    AsciiBackgroundSettings.patternInCards.value = true;
    AsciiBackgroundSettings.design.value = asciiDesignById('waves');
  });

  for (final entry in <(CashDetailSide, String, String)>[
    (CashDetailSide.cash, 'Offline Cash', AppDateUtils.formatCurrency(22315)),
    (CashDetailSide.online, 'Online Cash', AppDateUtils.formatCurrency(7930)),
  ]) {
    testWidgets('${entry.$2} sheet is themed, figures unchanged',
        (tester) async {
      await _pumpCashSheet(tester, entry.$1);
      expect(find.byType(ThemedSheetSurface), findsOneWidget);
      expect(find.byType(AsciiBackground), findsOneWidget);
      expect(_sheetGradientAlpha(tester),
          closeTo(GraphiteTheme.patternCardAlpha, 0.01));
      expect(find.text(entry.$2), findsOneWidget);
      expect(find.text(entry.$3), findsWidgets);
    });
  }

  testWidgets('toggle off: denser cardAlpha gradient, pattern behind',
      (tester) async {
    AsciiBackgroundSettings.patternInCards.value = false;
    await _pumpCashSheet(tester, CashDetailSide.cash);
    expect(find.byType(AsciiBackground), findsOneWidget);
    expect(_sheetGradientAlpha(tester),
        closeTo(GraphiteTheme.cardAlpha, 0.01));
  });

  testWidgets('design off: plain gradient surface, no pattern',
      (tester) async {
    AsciiBackgroundSettings.design.value = asciiDesignById('off');
    await _pumpCashSheet(tester, CashDetailSide.online);
    expect(find.byType(ThemedSheetSurface), findsOneWidget);
    expect(find.byType(AsciiBackground), findsNothing);
    expect(find.text('Online Cash'), findsOneWidget);
  });

  testWidgets('flipping the toggle rebuilds an open sheet',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PatternInCardsScope(
          notifier: AsciiBackgroundSettings.patternInCards,
          child: const Scaffold(
            body: ThemedSheetSurface(child: Text('Rs. 1,000')),
          ),
        ),
      ),
    );
    expect(_sheetGradientAlpha(tester),
        closeTo(GraphiteTheme.patternCardAlpha, 0.01));
    AsciiBackgroundSettings.patternInCards.value = false;
    await tester.pump();
    expect(_sheetGradientAlpha(tester),
        closeTo(GraphiteTheme.cardAlpha, 0.01));
    expect(find.text('Rs. 1,000'), findsOneWidget);
  });
}
