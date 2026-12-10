import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';

/// Widget tests for the shared sheet-close path (v2.7.141).
///
/// The contract, from the user's own words ("It hangs while closing"):
/// Confirm dismisses the keyboard, the sheet snaps shut at once, the
/// save starts only AFTER the dismiss finishes, and the result lands on
/// the underlying screen — never silently, never on the dead sheet.

void main() {
  group('completeSheetSave', () {
    testWidgets('sheet closes promptly, save starts after, success shows on the screen',
        (tester) async {
      final events = <String>[];
      final saveGate = Completer<void>();
      final fieldFocus = FocusNode();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (screenContext) {
                return Center(
                  child: ElevatedButton(
                    key: const Key('open-sheet'),
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: screenContext,
                        builder: (sheetCtx) {
                          return Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextField(
                                  key: const Key('amount-field'),
                                  focusNode: fieldFocus,
                                  autofocus: true,
                                ),
                                ElevatedButton(
                                  key: const Key('confirm'),
                                  onPressed: () {
                                    unawaited(
                                      completeSheetSave<void>(
                                        sheetContext: sheetCtx,
                                        screenContext: screenContext,
                                        savedMessage: 'Entry saved',
                                        failedMessage: 'Entry failed',
                                        save: () async {
                                          events.add('save-started');
                                          await saveGate.future;
                                          events.add('save-done');
                                        },
                                      ),
                                    );
                                  },
                                  child: const Text('Confirm'),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      // The keyboard is up: the field is focused.
      expect(fieldFocus.hasFocus, isTrue);

      await tester.tap(find.byKey(const Key('confirm')));
      // One frame: the dismiss has begun (keyboard unfocused at once).
      await tester.pump();
      expect(fieldFocus.hasFocus, isFalse);
      // The sheet is still animating out and the save has NOT started:
      // no heavy work steals frames from the close.
      expect(find.byKey(const Key('confirm')), findsOneWidget);
      expect(events, isEmpty);

      // Drive the dismiss animation to completion, then let the save run.
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('confirm')), findsNothing);
      expect(events, ['save-started']);

      saveGate.complete();
      await tester.pumpAndSettle();
      expect(events, ['save-started', 'save-done']);
      // Success lands on the underlying screen, not the dead sheet.
      expect(find.text('Entry saved'), findsOneWidget);
      expect(find.text('Open sheet'), findsOneWidget);
    });

    testWidgets('failed save shows an error with retry on the screen; retry succeeds',
        (tester) async {
      var attempts = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (screenContext) {
                return Center(
                  child: ElevatedButton(
                    key: const Key('open-sheet'),
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: screenContext,
                        builder: (sheetCtx) {
                          return ElevatedButton(
                            key: const Key('confirm'),
                            onPressed: () {
                              unawaited(
                                completeSheetSave<void>(
                                  sheetContext: sheetCtx,
                                  screenContext: screenContext,
                                  savedMessage: 'Entry saved',
                                  failedMessage: 'Entry failed',
                                  save: () async {
                                    attempts++;
                                    if (attempts == 1) {
                                      throw Exception('offline');
                                    }
                                  },
                                ),
                              );
                            },
                            child: const Text('Confirm'),
                          );
                        },
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm')));
      await tester.pumpAndSettle();

      // The sheet is gone; the error is on the underlying screen with
      // a Retry action (the old code showed nothing at all).
      expect(find.byKey(const Key('confirm')), findsNothing);
      expect(find.text('Entry failed'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(attempts, 1);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('Entry saved'), findsOneWidget);
    });

    testWidgets('a stalled save times out and surfaces with retry, never hangs',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (screenContext) {
                return Center(
                  child: ElevatedButton(
                    key: const Key('open-sheet'),
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: screenContext,
                        builder: (sheetCtx) {
                          return ElevatedButton(
                            key: const Key('confirm'),
                            onPressed: () {
                              unawaited(
                                completeSheetSave<void>(
                                  sheetContext: sheetCtx,
                                  screenContext: screenContext,
                                  savedMessage: 'Entry saved',
                                  failedMessage: 'Entry failed',
                                  timeout: const Duration(milliseconds: 100),
                                  save: () => Completer<void>().future,
                                ),
                              );
                            },
                            child: const Text('Confirm'),
                          );
                        },
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm')));
      // Dismiss (~300ms) + timeout (100ms) + feedback.
      await tester.pumpAndSettle(const Duration(seconds: 2));
      expect(find.byKey(const Key('confirm')), findsNothing);
      expect(find.text('Entry failed'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('slow save shows a Saving indicator while it runs',
        (tester) async {
      final saveGate = Completer<void>();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (screenContext) {
                return Center(
                  child: ElevatedButton(
                    key: const Key('open-sheet'),
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: screenContext,
                        builder: (sheetCtx) {
                          return ElevatedButton(
                            key: const Key('confirm'),
                            onPressed: () {
                              unawaited(
                                completeSheetSave<void>(
                                  sheetContext: sheetCtx,
                                  screenContext: screenContext,
                                  savingMessage: 'Saving entry…',
                                  savedMessage: 'Entry saved',
                                  failedMessage: 'Entry failed',
                                  save: () => saveGate.future,
                                ),
                              );
                            },
                            child: const Text('Confirm'),
                          );
                        },
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm')));
      // Dismiss, then 700ms of a still-running save: the Saving…
      // snackbar must be up (it appears after 600ms of slowness).
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Saving entry…'), findsOneWidget);

      saveGate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Entry saved'), findsOneWidget);
    });
  });

  group('dismissSheetPromptly', () {
    testWidgets('pops the sheet and unfocuses, without starting any work',
        (tester) async {
      final fieldFocus = FocusNode();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (screenContext) {
                return Center(
                  child: ElevatedButton(
                    key: const Key('open-sheet'),
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: screenContext,
                        builder: (sheetCtx) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextField(focusNode: fieldFocus, autofocus: true),
                              ElevatedButton(
                                key: const Key('close'),
                                onPressed: () async {
                                  await dismissSheetPromptly(sheetCtx);
                                },
                                child: const Text('Close'),
                              ),
                            ],
                          );
                        },
                      );
                    },
                    child: const Text('Open sheet'),
                  ),
                );
              },
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open-sheet')));
      await tester.pumpAndSettle();
      expect(fieldFocus.hasFocus, isTrue);
      await tester.tap(find.byKey(const Key('close')));
      await tester.pumpAndSettle();
      expect(fieldFocus.hasFocus, isFalse);
      expect(find.byKey(const Key('close')), findsNothing);
      expect(find.text('Open sheet'), findsOneWidget);
    });
  });
}
