import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/ai_brain_cards.dart';

/// The restyled Daily Statement (Variant S1, v2.7.104), pumped in
/// isolation: the dashboard screen itself needs live Firebase
/// streams. The figures below mirror Dec 7's live model — sale
/// 28,330, cash in 21,950, cash out 15,450, closing 16,810 — so a
/// layout or wording failure here is the failure the user would see.

List<BrainFigure> _dec7Summary() => const [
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
        highlight: false,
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
    ];

List<BrainFigure> _dec7SaleDetail() => const [
      BrainFigure(
        id: 'billedSales',
        label: 'Billed sales',
        value: 4550,
        sublabel: 'Cash bills 300 + Credit (udhaar) 4,250',
        whyTitle: 'Why are the billed sales 4,550?',
        whyBody: 'Cash 300 + online 0 + udhaar 4,250 = 4,550.',
      ),
      BrainFigure(
        id: 'unbilledCash',
        label: 'Unbilled cash',
        value: 21650,
        whyTitle: 'Why is the unbilled cash 21,650?',
        whyBody: 'Counted 12,320 + payouts 13,450 − billed cash 300 − '
            'older wasool 3,820 = 21,650.',
      ),
      BrainFigure(
        id: 'unbilledOnline',
        label: 'Unbilled online',
        value: 2130,
        whyTitle: 'Why is the unbilled online 2,130?',
        whyBody: 'Counted online 2,130 − online bills 0 − older wasool '
            'online 0 = 2,130.',
      ),
      BrainFigure(
        id: 'totalSale',
        label: 'Total sale',
        value: 28330,
        highlight: true,
        whyTitle: 'Why is the sale 28,330?',
        whyBody: 'Bills 4,550 (cash 300 + online 0 + udhaar 4,250) + '
            'unbilled cash 21,650 + unbilled online 2,130 = 28,330.',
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

/// Finds a caption's RichText by its plain text. `find.textContaining`
/// does not match the multi-span caption RichTexts, so the caption
/// asserts go through the widget itself.
Finder _captionContaining(String substring) => find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText().contains(substring),
    );

void main() {
  group('BrainStatementSummaryCard — S1 compact summary', () {
    testWidgets('shows four lines and the long-press hint, no "?"',
        (tester) async {
      final toggled = <int>[];
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7Summary(),
          openSections: const {},
          onToggleSection: toggled.add,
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
      expect(
        find.text('Long-press a line to open its full detail.'),
        findsOneWidget,
      );
      // The S1 restyle drops every "?" circle.
      expect(find.text('?'), findsNothing);
    });

    testWidgets('long-pressing a line opens its detail section',
        (tester) async {
      final toggled = <int>[];
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7Summary(),
          openSections: const {},
          onToggleSection: toggled.add,
        ),
      );

      await tester.longPress(find.text('Cash in'));
      await tester.pump();
      expect(toggled, [1]);

      await tester.longPress(find.text('Closing cash'));
      await tester.pump();
      expect(toggled, [1, 3]);
    });

    testWidgets('tapping a line opens it too', (tester) async {
      final toggled = <int>[];
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7Summary(),
          openSections: const {},
          onToggleSection: toggled.add,
        ),
      );

      await tester.tap(find.text('Total sale'));
      await tester.pump();
      expect(toggled, [0]);
    });

    testWidgets('an open section shows a down chevron', (tester) async {
      await _pump(
        tester,
        BrainStatementSummaryCard(
          figures: _dec7Summary(),
          openSections: const {1},
          onToggleSection: (_) {},
        ),
      );

      // One section open (down), three closed (right).
      expect(find.byIcon(CupertinoIcons.chevron_down), findsOneWidget);
      expect(find.byIcon(CupertinoIcons.chevron_right), findsNWidgets(3));
    });
  });

  group('BrainFiguresCard — S1 detail sub-card', () {
    testWidgets(
        'plain rows, total why as caption, no "?", no sublabels',
        (tester) async {
      await _pump(
        tester,
        BrainFiguresCard(
          title: 'Sale',
          figures: _dec7SaleDetail(),
          cardWhyTitle: 'About this section',
          cardWhyBody: 'Billed sales plus sales with no bill.',
        ),
      );

      expect(find.text('SALE'), findsOneWidget);
      expect(find.text('Billed sales'), findsOneWidget);
      expect(find.text('4,550'), findsOneWidget);
      expect(find.text('Unbilled cash'), findsOneWidget);
      expect(find.text('21,650'), findsOneWidget);
      expect(find.text('Total sale'), findsOneWidget);
      expect(find.text('28,330'), findsOneWidget);
      // The total's workings are a caption under the total,
      // always visible.
      expect(
        _captionContaining(
          'Bills 4,550 (cash 300 + online 0 + udhaar 4,250)',
        ),
        findsOneWidget,
      );
      // No "?" circles, and the billed-sales sublabel is not
      // rendered under the row.
      expect(find.text('?'), findsNothing);
      expect(
        find.text('Cash bills 300 + Credit (udhaar) 4,250'),
        findsNothing,
      );
    });

    testWidgets('tapping a leg row shows its workings, tap again hides',
        (tester) async {
      await _pump(
        tester,
        BrainFiguresCard(
          title: 'Sale',
          figures: _dec7SaleDetail(),
          cardWhyTitle: 'About this section',
          cardWhyBody: 'Billed sales plus sales with no bill.',
        ),
      );

      expect(
        _captionContaining('Cash 300 + online 0 + udhaar 4,250 = 4,550.'),
        findsNothing,
      );
      await tester.tap(find.text('Billed sales'));
      await tester.pump();
      expect(
        _captionContaining('Cash 300 + online 0 + udhaar 4,250 = 4,550.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Billed sales'));
      await tester.pump();
      expect(
        _captionContaining('Cash 300 + online 0 + udhaar 4,250 = 4,550.'),
        findsNothing,
      );
    });

    testWidgets('badges stay on the cash-out legs', (tester) async {
      await _pump(
        tester,
        BrainFiguresCard(
          title: 'Cash out',
          figures: const [
            BrainFigure(
              id: 'vendorPayments',
              label: 'Vendor payments',
              value: 4450,
              badge: "TODAY'S CASH",
              whyTitle: 'Why do vendor payments count in the sale?',
              whyBody: 'Vendor payments from today\'s drawer: 4,450.',
            ),
            BrainFigure(
              id: 'savedCashOut',
              label: 'Saved cash out',
              value: 2000,
              badge: 'SAVED CASH',
              badgeMuted: true,
              whyTitle: 'Why doesn\'t saved cash change the sale?',
              whyBody: 'Saved-cash payouts come from the pile.',
            ),
            BrainFigure(
              id: 'totalCashOut',
              label: 'Total cash out',
              value: 15450,
              highlight: true,
              whyTitle: 'Why did 15,450 go out?',
              whyBody: "Today's cash 13,450 + saved cash 2,000 = 15,450.",
            ),
          ],
          cardWhyTitle: 'About this section',
          cardWhyBody: 'Money out of the drawer, split by source.',
        ),
      );

      expect(find.text("TODAY'S CASH"), findsOneWidget);
      expect(find.text('SAVED CASH'), findsOneWidget);
      expect(find.text('15,450'), findsOneWidget);
    });
  });
}
