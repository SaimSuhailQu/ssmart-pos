/// The brain's understood-entry card asks Cash or Online on every
/// wasool (v2.7.120) — Confirm stays blocked until the channel is
/// picked, and a channel the words named arrives pre-picked.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/ai_brain_cards.dart';

void main() {
  Future<void> openSheet(
    WidgetTester tester, {
    required Future<BrainAnswer> Function(String question) onAsk,
    required Future<bool> Function(ParsedCommand entry) onConfirmEntry,
    required String initialQuestion,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showBrainAskSheet(
                context,
                onAsk: onAsk,
                initialQuestion: initialQuestion,
                onConfirmEntry: onConfirmEntry,
              ),
              child: const Text('Ask'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
  }

  BrainAnswer wasoolAnswer({String? method}) {
    return BrainAnswer(
      text: method == null
          ? 'Jamshad Mamu paid back Rs. 5,000.'
          : 'Jamshad Mamu paid back Rs. 5,000 ($method).',
      kind: BrainAnswerKind.entry,
      entry: ParsedCommand(
        action: CommandAction.khataWasool,
        entityName: 'Jamshad Mamu',
        entityId: 'c1',
        amount: 5000,
        preview: 'Record Rs 5000 received (wasool) from Jamshad Mamu',
        confident: true,
        method: method,
      ),
    );
  }

  testWidgets(
    'wasool with no channel blocks Confirm until Cash or Online is picked',
    (tester) async {
      ParsedCommand? confirmed;
      await openSheet(
        tester,
        onAsk: (_) async => wasoolAnswer(),
        onConfirmEntry: (entry) async {
          confirmed = entry;
          return true;
        },
        initialQuestion: 'jamshad wasool 5000',
      );

      expect(find.text('Wasool received as'), findsOneWidget);
      expect(find.text('Choose Cash or Online above first.'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNull,
      );
      expect(confirmed, isNull);

      // Pick Cash → Confirm enables and writes Cash.
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      expect(find.text('Choose Cash or Online above first.'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.method, 'Cash');
    },
  );

  testWidgets(
    'picking Online then JazzCash writes the online channel',
    (tester) async {
      ParsedCommand? confirmed;
      await openSheet(
        tester,
        onAsk: (_) async => wasoolAnswer(),
        onConfirmEntry: (entry) async {
          confirmed = entry;
          return true;
        },
        initialQuestion: 'jamshad wasool 5000',
      );

      await tester.tap(find.text('Online'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JazzCash'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.method, 'JazzCash');
    },
  );

  testWidgets(
    'wasool with a detected channel arrives pre-picked and confirms',
    (tester) async {
      ParsedCommand? confirmed;
      await openSheet(
        tester,
        onAsk: (_) async => wasoolAnswer(method: 'JazzCash'),
        onConfirmEntry: (entry) async {
          confirmed = entry;
          return true;
        },
        initialQuestion: 'jamshad wasool 5000 by jazzcash',
      );

      expect(find.text('Wasool received as'), findsOneWidget);
      expect(find.text('Choose Cash or Online above first.'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.method, 'JazzCash');
    },
  );

  BrainAnswer saleAnswer({
    String? method,
    bool ambiguous = false,
  }) {
    return BrainAnswer(
      text: method == null
          ? 'Sell 2 × Atta for Rs. 500 at Rs. 250 each, as you said.'
          : 'Sell 2 × Atta for Rs. 500 at Rs. 250 each, as you said ($method).',
      kind: BrainAnswerKind.entry,
      entry: ParsedCommand(
        action: CommandAction.sale,
        entityName: 'Lays Classic',
        entityId: '3',
        amount: ambiguous ? 150 : 500,
        preview: ambiguous
            ? 'Sell 3 × Lays Classic for Rs 150'
            : 'Sell 2 × Atta for Rs 500',
        confident: true,
        method: method,
        saleItems: [
          ParsedSaleItem(
            productId: ambiguous ? 3 : 1,
            productName: ambiguous ? 'Lays Classic' : 'Atta',
            quantity: ambiguous ? 3 : 2,
            unitPrice: ambiguous ? 50 : 250,
            priceFromWords: true,
            stock: 100,
            ambiguous: ambiguous,
            candidates: ambiguous
                ? const [ProductEntry(4, 'Lays Masala', 50, 80)]
                : const [],
          ),
        ],
      ),
    );
  }

  testWidgets(
    'a sale with no channel blocks Confirm until Cash or Online is picked',
    (tester) async {
      ParsedCommand? confirmed;
      await openSheet(
        tester,
        onAsk: (_) async => saleAnswer(),
        onConfirmEntry: (entry) async {
          confirmed = entry;
          return true;
        },
        initialQuestion: 'sold 2 atta for 500',
      );

      expect(find.text('Paid as'), findsOneWidget);
      expect(find.text('Choose Cash or Online above first.'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNull,
      );
      expect(confirmed, isNull);

      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.method, 'Cash');
      expect(confirmed!.saleItems.first.productName, 'Atta');
    },
  );

  testWidgets(
    'an ambiguous sale asks which item and never guesses',
    (tester) async {
      ParsedCommand? confirmed;
      await openSheet(
        tester,
        onAsk: (_) async => saleAnswer(method: 'Cash', ambiguous: true),
        onConfirmEntry: (entry) async {
          confirmed = entry;
          return true;
        },
        initialQuestion: 'sold 3 lays 150',
      );

      expect(find.text('Which one did you mean?'), findsOneWidget);
      expect(find.text('Pick which item you mean above first.'),
          findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNull,
      );
      expect(confirmed, isNull);

      // Pick the rival — Confirm enables and writes that product.
      await tester.tap(find.text('Lays Masala — Rs. 50'));
      await tester.pumpAndSettle();
      expect(find.text('Pick which item you mean above first.'),
          findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.saleItems.first.productName, 'Lays Masala');
      expect(confirmed!.saleItems.first.productId, 4);
      expect(confirmed!.saleItems.first.ambiguous, false);
    },
  );

  testWidgets(
    'a duplicate warning shows on the card and Confirm still saves it anyway',
    (tester) async {
      ParsedCommand? confirmed;
      await openSheet(
        tester,
        onAsk: (_) async => BrainAnswer(
          text: 'Jamshad Mamu paid back Rs. 5,000.',
          kind: BrainAnswerKind.entry,
          entry: ParsedCommand(
            action: CommandAction.khataWasool,
            entityName: 'Jamshad Mamu',
            entityId: 'c1',
            amount: 5000,
            preview: 'Record Rs 5000 received (wasool) from Jamshad Mamu',
            confident: true,
          ),
          entryDuplicate: DuplicateHit(
            kind: 'khata',
            amount: 5000,
            date: DateTime(2026, 12, 10),
            label: 'PAYMENT',
          ),
        ),
        onConfirmEntry: (entry) async {
          confirmed = entry;
          return true;
        },
        initialQuestion: 'jamshad wasool 5000',
      );

      // The warning names the existing record; nothing is blocked.
      expect(
        find.textContaining('This looks like the one you already entered'),
        findsOneWidget,
      );
      expect(find.textContaining('wasool already on this khata'),
          findsOneWidget);
      expect(
        find.textContaining('Tap Confirm to save it anyway'),
        findsOneWidget,
      );

      // Pick Cash → Confirm enables and writes — the warning never blocks.
      // The warning row makes the card taller, so Confirm sits below
      // the fold of the 800x600 test viewport — scroll it into view
      // first, as a shopkeeper would on a small phone (the sheet
      // scrolls). The app code is unchanged.
      await tester.tap(find.text('Cash'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm'))
            .onPressed,
        isNotNull,
      );
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Confirm'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.method, 'Cash');
    },
  );

  testWidgets(
    'no duplicate means no warning on the card',
    (tester) async {
      await openSheet(
        tester,
        onAsk: (_) async => wasoolAnswer(method: 'Cash'),
        onConfirmEntry: (_) async => true,
        initialQuestion: 'jamshad wasool 5000 by cash',
      );

      expect(
        find.textContaining('This looks like the one you already entered'),
        findsNothing,
      );
    },
  );
}
