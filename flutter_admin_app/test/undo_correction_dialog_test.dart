import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_cash_screen.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// Pumps [UndoCorrectionConfirmDialog] through a real showDialog and
/// returns a future completing with the popped result.
Future<Future<bool?>> _showUndoDialog(
  WidgetTester tester, {
  required UndoDrawerCorrection undo,
  required double currentClosingBalance,
}) async {
  final completer = Completer<bool?>();
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => ElevatedButton(
          onPressed: () async {
            completer.complete(
              await showDialog<bool>(
                context: context,
                builder: (dialogCtx) => UndoCorrectionConfirmDialog(
                  undo: undo,
                  currentClosingBalance: currentClosingBalance,
                ),
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return completer.future;
}

void main() {
  final day = DateTime(2026, 12, 5);

  testWidgets(
      'undo confirm shows the exact opposite effect before saving, '
      'then confirms', (tester) async {
    final undo = undoCorrectionFor(
      day: day,
      originalAmount: -5960,
      originalReason: 'Cash count 28,500, re-baseline to physical count',
    );
    final shown = await _showUndoDialog(
      tester,
      undo: undo,
      currentClosingBalance: 34460,
    );

    expect(find.text('Undo this correction?'), findsOneWidget);
    expect(
      find.textContaining(
        'Cash added Rs. 5,960 to the drawer on Saturday, 5 Dec 2026',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Reason: Undo of: Cash count 28,500, re-baseline to physical count',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('The original stays in history.'),
        findsOneWidget);
    expect(
      find.textContaining(
        'Closing balance for this day: Rs. 34,460 → Rs. 40,420.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Post undo'));
    await tester.pumpAndSettle();
    expect(await shown, isTrue);
  });

  testWidgets('undo of a cash-added correction shows a removal',
      (tester) async {
    final undo = undoCorrectionFor(
      day: day,
      originalAmount: 1000,
      originalReason: 'Float',
    );
    final shown = await _showUndoDialog(
      tester,
      undo: undo,
      currentClosingBalance: 10000,
    );

    expect(
      find.textContaining(
        'Cash removed Rs. 1,000 from the drawer on Saturday, 5 Dec 2026',
      ),
      findsOneWidget,
    );

    expect(
      find.textContaining(
        'Closing balance for this day: Rs. 10,000 → Rs. 9,000.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Go back'));
    await tester.pumpAndSettle();
    expect(await shown, isFalse);
  });

  testWidgets('undo of a saved-cash correction names the pile',
      (tester) async {
    final undo = undoCorrectionFor(
      day: day,
      originalAmount: 1200,
      originalReason: 'Correction using previous money',
      originalBucket: CorrectionBucket.saved,
    );
    final shown = await _showUndoDialog(
      tester,
      undo: undo,
      currentClosingBalance: 10000,
    );

    expect(
      find.textContaining(
        'Cash removed Rs. 1,200 from yesterday\'s saved cash on '
        'Saturday, 5 Dec 2026',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Closing balance for this day: Rs. 10,000 → Rs. 8,800.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Post undo'));
    await tester.pumpAndSettle();
    expect(await shown, isTrue);
  });
}
