/// The brain's understood-entry card asks Cash or Online on every
/// wasool (v2.7.120) — Confirm stays blocked until the channel is
/// picked, and a channel the words named arrives pre-picked.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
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
}
