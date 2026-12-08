import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/ai_brain_cards.dart';

/// The restyled Daily Closing (v2.7.109), pumped in isolation: the
/// dashboard screen itself needs live Firebase streams. The figures
/// below mirror Dec 7's live model — sale 28,330, cash in 21,950,
/// cash out 15,450, closing cash 16,810, closing online 11,880 — so
/// a layout or wording failure here is the failure the user would
/// see. The summary card is the same widget as the statement's, so
/// these tests pin the five-line shape and the tap hint; the pure
/// figure tests live in ai_brain_test.dart.

List<BrainFigure> _dec7ClosingSummary() => const [
      BrainFigure(
        id: 'totalSale',
        label: 'Total sale',
        value: 28330,
        highlight: true,
        whyTitle: 'Why is the sale 28,330?',
        whyBody: 'Bills 4,550 + unbilled cash 21,650 + unbilled online '
            '2,130 = 28,330.',
      ),
      BrainFigure(
        id: 'totalCashIn',
        label: 'Cash in',
        value: 21950,
        whyTitle: 'Why did 21,950 come in?',
        whyBody: 'Bills 300 + unbilled 21,650 = 21,950. The same-day '
            'wasool 6,000 is already inside the unbilled figure, so '
            'it is not listed again. The older wasool 3,820 went to '
            'previous cash (the pile), not today\'s cash in.',
      ),
      BrainFigure(
        id: 'totalCashOut',
        label: 'Cash out',
        value: 15450,
        whyTitle: 'Why did 15,450 go out?',
        whyBody: "Today's cash 13,450 + saved cash 2,000 = 15,450.",
      ),
      BrainFigure(
        id: 'closingCash',
        label: 'Closing cash',
        value: 16810,
        highlight: true,
        whyTitle: 'Why is the closing 16,810?',
        whyBody: 'Drawer 12,320 + pile 4,490 = 16,810.',
      ),
      BrainFigure(
        id: 'closingOnline',
        label: 'Closing online',
        value: 11880,
        highlight: true,
        whyTitle: 'Why is the closing online 11,880?',
        whyBody: 'Opening online 360 + today net 2,130 + pool '
            'transfers 9,390 = 11,880.',
      ),
    ];

Future<void> _pump(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: child),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('Daily Closing summary card — five lines (v2.7.109)', () {
    testWidgets('shows five lines and the tap hint, no "?"',
        (tester) async {
      final toggled = <int>[];
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7ClosingSummary(),
          openSections: const {},
          onToggleSection: toggled.add,
          hintText: 'Tap a line to open its full detail.',
          aboutBody: 'The day in five lines.',
        ),
      );

      expect(find.text('SUMMARY'), findsOneWidget);
      expect(find.text('Total sale'), findsOneWidget);
      expect(find.text('28,330'), findsOneWidget);
      expect(find.text('Cash in'), findsOneWidget);
      expect(find.text('21,950'), findsOneWidget);
      expect(find.text('Cash out'), findsOneWidget);
      expect(find.text('15,450'), findsOneWidget);
      expect(find.text('Closing cash'), findsOneWidget);
      expect(find.text('16,810'), findsOneWidget);
      expect(find.text('Closing online'), findsOneWidget);
      expect(find.text('11,880'), findsOneWidget);
      expect(
        find.text('Tap a line to open its full detail.'),
        findsOneWidget,
      );
      // The restyle drops every "?" circle.
      expect(find.text('?'), findsNothing);
    });

    testWidgets('tapping a line opens its detail section',
        (tester) async {
      final toggled = <int>[];
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7ClosingSummary(),
          openSections: const {},
          onToggleSection: toggled.add,
          hintText: 'Tap a line to open its full detail.',
          aboutBody: 'The day in five lines.',
        ),
      );

      await tester.tap(find.text('Cash in'));
      await tester.pump();
      expect(toggled, [1]);

      await tester.tap(find.text('Closing online'));
      await tester.pump();
      expect(toggled, [1, 4]);
    });

    testWidgets('long-pressing a line opens it too', (tester) async {
      final toggled = <int>[];
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7ClosingSummary(),
          openSections: const {},
          onToggleSection: toggled.add,
          hintText: 'Tap a line to open its full detail.',
          aboutBody: 'The day in five lines.',
        ),
      );

      await tester.longPress(find.text('Total sale'));
      await tester.pump();
      expect(toggled, [0]);
    });

    testWidgets('an open section shows a down chevron', (tester) async {
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7ClosingSummary(),
          openSections: const {1, 4},
          onToggleSection: (_) {},
          hintText: 'Tap a line to open its full detail.',
          aboutBody: 'The day in five lines.',
        ),
      );

      // Two sections open (down), three closed (right).
      expect(find.byIcon(CupertinoIcons.chevron_down), findsNWidgets(2));
      expect(find.byIcon(CupertinoIcons.chevron_right), findsNWidgets(3));
    });

    testWidgets('an unknown figure renders an em dash, never 0',
        (tester) async {
      final figures = _dec7ClosingSummary().toList();
      figures[3] = const BrainFigure(
        id: 'closingCash',
        label: 'Closing cash',
        value: null,
        highlight: true,
        whyTitle: 'Why is the closing not known yet?',
        whyBody: 'No closing counted yet.',
      );
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: figures,
          openSections: const {},
          onToggleSection: (_) {},
          hintText: 'Tap a line to open its full detail.',
          aboutBody: 'The day in five lines.',
        ),
      );

      expect(find.text('Closing cash'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
    });
  });

  group('BrainFiguresCard footer — SALE detail caption + Copy Note', () {
    testWidgets('footer renders below the total workings caption',
        (tester) async {
      await _pump(
        tester,
        BrainFiguresCard(
          title: 'Sale',
          figures: const [
            BrainFigure(
              id: 'recordedBills',
              label: 'Recorded POS bills',
              value: 4550,
              whyTitle: 'Why are the recorded bills 4,550?',
              whyBody: 'Cash 300 + online 0 + udhaar 4,250 = 4,550.',
            ),
            BrainFigure(
              id: 'totalSale',
              label: 'Total sale',
              value: 28330,
              highlight: true,
              whyTitle: 'Why is the sale 28,330?',
              whyBody: 'Bills 4,550 + unbilled cash 21,650 + unbilled '
                  'online 2,130 = 28,330.',
            ),
          ],
          cardWhyTitle: 'About this section',
          cardWhyBody: 'Billed sales plus sales with no bill.',
          footer: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("Wasool for today's credit counts in the sale."),
              Text('Copy Note'),
            ],
          ),
        ),
      );

      expect(find.text('SALE'), findsOneWidget);
      expect(find.text('Recorded POS bills'), findsOneWidget);
      expect(find.text('4,550'), findsOneWidget);
      expect(find.text('Total sale'), findsOneWidget);
      expect(find.text('28,330'), findsOneWidget);
      expect(
        find.text("Wasool for today's credit counts in the sale."),
        findsOneWidget,
      );
      expect(find.text('Copy Note'), findsOneWidget);
    });
  });
}
