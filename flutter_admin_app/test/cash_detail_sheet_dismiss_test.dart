import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_sheet.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

/// The three ways back from the Cash/Online detail sheets (v2.7.69):
/// a visible close button, slide-down to dismiss, and the iOS-style
/// left-edge swipe.
///
/// The chrome tests pump [CashDetailSheetBody] directly as a route
/// with a constructed summary, so they pin the dismissal gestures
/// without depending on the bottom-sheet route or the Firebase
/// stream. One wiring test at the bottom opens the real
/// [showCashDetailSheet] path with a fake service and pins that the
/// sheet and its close button appear.
class _FakeFirebaseService implements FirebaseService {
  @override
  // ignore: no_such_method_forbidden
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Stream<DailyCashSummary> getDailyCashDetailStream(DateTime day) =>
      Stream.value(_summary());
}

DailyCashSummary _summary() {
  return DailyCashSummary(
    day: DateTime(2026, 12, 5),
    openingCash: 34460,
    openingOnline: -4150,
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
    closingCashBalance: 34460,
    closingOnlineBalance: 0,
    movementsToday: const [],
  );
}

/// Pumps the sheet chrome as a pushed route with a constructed
/// summary, so dismissals are plain route pops.
Future<void> _pumpChrome(WidgetTester tester, CashDetailSide side) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CashDetailSheetBody(
                    child: CashDetailView(summary: _summary(), side: side),
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  for (final entry in <(CashDetailSide, String)>[
    (CashDetailSide.cash, 'Offline Cash'),
    (CashDetailSide.online, 'Online Cash'),
  ]) {
    final side = entry.$1;
    final title = entry.$2;

    testWidgets('X close button dismisses the $title sheet',
        (tester) async {
      await _pumpChrome(tester, side);
      expect(find.text(title), findsOneWidget);
      expect(find.byTooltip('Close'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
    });

    testWidgets('slide-down from the handle dismisses the $title sheet',
        (tester) async {
      await _pumpChrome(tester, side);
      expect(find.text(title), findsOneWidget);

      final scrollTop =
          tester.getTopLeft(find.byType(SingleChildScrollView));
      await tester.dragFrom(
        scrollTop + const Offset(400, 20),
        const Offset(0, 300),
      );
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
    });

    testWidgets('left-edge swipe-right dismisses the $title sheet',
        (tester) async {
      await _pumpChrome(tester, side);
      expect(find.text(title), findsOneWidget);

      await tester.dragFrom(const Offset(5, 300), const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(find.text(title), findsNothing);
    });

    testWidgets(
        'a short rightward drag from the left edge does NOT dismiss '
        'the $title sheet', (tester) async {
      await _pumpChrome(tester, side);
      expect(find.text(title), findsOneWidget);

      await tester.dragFrom(const Offset(5, 300), const Offset(20, 0));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    });
  }

  testWidgets(
      'showCashDetailSheet opens the sheet with its close button',
      (tester) async {
    await tester.pumpWidget(
      Provider<FirebaseService>.value(
        value: _FakeFirebaseService(),
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showCashDetailSheet(
                  context,
                  day: DateTime(2026, 12, 5),
                  side: CashDetailSide.cash,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(CashDetailSheet), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
  });
}
