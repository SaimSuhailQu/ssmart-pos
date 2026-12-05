import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_metric_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/performance_grid.dart';

/// The dashboard PERFORMANCE grid, pumped in isolation: the dashboard
/// screen itself needs live Firebase streams. The four cards below
/// mirror the dashboard's exactly — two carrying the "Tap or hold
/// for detail" hint, a long delta, and a wide value — so an
/// overflow here is the overflow the user saw (v2.7.55: the hint
/// row clipped half off the bottom edge at a fixed 1.22 aspect
/// ratio, which gave ~144px of card height against ~155px of
/// content on a 393pt phone).

List<Widget> _cards() => [
      GraphiteMetricCard(
        label: 'Total Online',
        value: 'Rs. 18,000',
        delta: '100.0% vs yesterday',
        deltaDirection: DeltaDirection.down,
        valueColor: Colors.green,
        icon: CupertinoIcons.money_dollar_circle_fill,
        hint: 'Tap or hold for detail',
      ),
      GraphiteMetricCard(
        label: 'Total Offline',
        value: 'Rs. 12,900',
        delta: '100.0% vs yesterday',
        deltaDirection: DeltaDirection.down,
        icon: CupertinoIcons.doc_text_fill,
        hint: 'Tap or hold for detail',
      ),
      GraphiteMetricCard(
        label: 'Total Udhaar',
        value: 'Rs. 77,728',
        delta: 'goods on credit',
        valueColor: Colors.red,
        icon: CupertinoIcons.chart_bar_fill,
      ),
      GraphiteMetricCard(
        label: 'Total Expenses',
        value: 'Rs. 4,650',
        delta: 'spent today',
        valueColor: Colors.red,
        icon: CupertinoIcons.creditcard_fill,
      ),
    ];

Future<void> _pumpGrid(
  WidgetTester tester, {
  required double width,
  List<Widget>? children,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: width,
            child: PerformanceGrid(children: children ?? _cards()),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('PerformanceGrid', () {
    for (final width in [320.0, 360.0, 393.0, 430.0]) {
      testWidgets('hint renders fully, no overflow at ${width}pt',
          (tester) async {
        await _pumpGrid(tester, width: width);

        // Both hint rows present, untruncated: an overflowed or
        // ellipsised render fails the test outright (RenderFlex
        // overflow is a test failure), and the rect check proves
        // the text sits inside the grid, not clipped at its edge.
        final hintFinder = find.text('Tap or hold for detail');
        expect(hintFinder, findsNWidgets(2));
        final gridRect = tester.getRect(find.byType(PerformanceGrid));
        for (var i = 0; i < 2; i++) {
          final hintRect = tester.getRect(hintFinder.at(i));
          expect(hintRect.bottom, lessThanOrEqualTo(gridRect.bottom));
          expect(hintRect.top, greaterThanOrEqualTo(gridRect.top));
        }
        // The values and labels all render too.
        expect(find.text('Rs. 18,000'), findsOneWidget);
        expect(find.text('TOTAL UDHAAR'), findsOneWidget);
      });
    }

    testWidgets('odd child count renders without overflow',
        (tester) async {
      await _pumpGrid(
        tester,
        width: 360,
        children: _cards().sublist(0, 3),
      );
      expect(find.text('Tap or hold for detail'), findsNWidgets(2));
      expect(find.text('TOTAL UDHAAR'), findsOneWidget);
    });
  });

  group('empty-morning delta', () {
    Future<void> pumpPair(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(
                width: 393,
                child: PerformanceGrid(
                  children: [
                    // Empty morning: neutral, no alarm.
                    GraphiteMetricCard(
                      label: 'Total Online',
                      value: 'Rs. 0',
                      delta: '— vs yesterday',
                      deltaDirection: DeltaDirection.none,
                      icon: CupertinoIcons.money_dollar_circle_fill,
                      hint: 'Tap or hold for detail',
                    ),
                    // First activity landed: the normal delta.
                    GraphiteMetricCard(
                      label: 'Total Offline',
                      value: 'Rs. 12,900',
                      delta: '100.0% vs yesterday',
                      deltaDirection: DeltaDirection.down,
                      icon: CupertinoIcons.doc_text_fill,
                      hint: 'Tap or hold for detail',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('empty card shows no red triangle, active card does',
        (tester) async {
      await pumpPair(tester);

      expect(find.text('— vs yesterday'), findsOneWidget);
      // Exactly one down triangle: the active card's. The empty
      // card renders no glyph at all.
      expect(find.text('▼'), findsOneWidget);
      expect(find.text('▲'), findsNothing);
      // The neutral delta is slate, never the danger red.
      final neutral = tester.widget<Text>(find.text('— vs yesterday'));
      expect(neutral.style?.color, GraphiteTheme.deltaFlat.color);
      final active = tester.widget<Text>(find.text('100.0% vs yesterday'));
      expect(active.style?.color, GraphiteTheme.deltaDown.color);
    });
  });
}
