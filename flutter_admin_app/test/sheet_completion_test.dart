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
///
/// Timing notes (the test clock is fake, so pumps are explicit):
/// - `pumpAndSettle` is NOT used after a save: the "Saving…" snackbar
///   lives 30s and the error snackbar 10s, and settling would race
///   the fake clock past them (and trip the `!timersPending`
///   assertion on the 30s one). Explicit pumps keep the feedback
///   on screen while it is asserted.
/// - The error snackbar's text is "$failedMessage: $e", so the
///   assertions use `textContaining`, not an exact match.

/// Pumps in 50ms steps until the sheet (identified by [sheetKey]) is
/// gone, and asserts the save never started while the sheet was still
/// up: the pump index where the save first started must not be
/// earlier than the pump where the sheet disappeared, allowing one
/// frame of removal-timing slack (the route leaves the tree on the
/// same frame its animation finishes). The old, broken helper started
/// the save on the pop frame itself — five pumps before the sheet was
/// gone — so this still catches it.
Future<void> _pumpUntilSheetGone(
  WidgetTester tester,
  Key sheetKey,
  List<String> events,
) async {
  int? saveStartedAt;
  int? sheetGoneAt;
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (events.isNotEmpty && saveStartedAt == null) saveStartedAt = i;
    if (!tester.any(find.byKey(sheetKey)) && sheetGoneAt == null) {
      sheetGoneAt = i;
    }
    if (sheetGoneAt != null) break;
  }
  expect(sheetGoneAt, isNotNull, reason: 'sheet did not close');
  if (saveStartedAt != null) {
    expect(
      saveStartedAt,
      greaterThanOrEqualTo(sheetGoneAt! - 1),
      reason: 'save started while the sheet was still up',
    );
  }
}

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

      // The sheet closes over ~250ms; the save must not start while
      // any of it is still on screen.
      await _pumpUntilSheetGone(tester, const Key('confirm'), events);
      expect(events, ['save-started']);

      saveGate.complete();
      await tester.pump(const Duration(milliseconds: 500));
      expect(events, ['save-started', 'save-done']);
      // Success lands on the underlying screen, not the dead sheet.
      expect(find.text('Entry saved'), findsOneWidget);
      expect(find.text('Open sheet'), findsOneWidget);
      // Drain the overlay's 1100ms auto-dismiss timer: a raw
      // Future.delayed outlives the widget tree, and the test
      // harness fails teardown on a pending timer.
      await tester.pump(const Duration(milliseconds: 1500));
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
      await _pumpUntilSheetGone(tester, const Key('confirm'), <String>[]);
      // Let the failed save surface (the error snackbar animates in).
      await tester.pump(const Duration(milliseconds: 500));

      // The sheet is gone; the error is on the underlying screen with
      // a Retry action (the old code showed nothing at all).
      expect(find.byKey(const Key('confirm')), findsNothing);
      expect(find.textContaining('Entry failed'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(attempts, 1);

      await tester.tap(find.text('Retry'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(attempts, 2);
      expect(find.text('Entry saved'), findsOneWidget);
      // Drain the overlay's 1100ms auto-dismiss timer (see above).
      await tester.pump(const Duration(milliseconds: 1500));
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
      await _pumpUntilSheetGone(tester, const Key('confirm'), <String>[]);
      // Dismiss (~250ms) is done; the 100ms timeout fires next.
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('confirm')), findsNothing);
      expect(find.textContaining('Entry failed'), findsOneWidget);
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
      await _pumpUntilSheetGone(tester, const Key('confirm'), <String>[]);
      // 700ms of a still-running save: the Saving… snackbar must be
      // up (it appears after 600ms of slowness).
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Saving entry…'), findsOneWidget);

      saveGate.complete();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Entry saved'), findsOneWidget);
      // Drain the overlay's 1100ms auto-dismiss timer (see above).
      await tester.pump(const Duration(milliseconds: 1500));
    });

    testWidgets(
        'stale validation error shown before the save does not strand the Saving indicator',
        (tester) async {
      // 2026-12-10 (MQ Rs. 60 wasool): a "Please choose Cash or
      // Online" error from an earlier Confirm tap (before Cash was
      // picked) was still in the snackbar queue when the save
      // completed. The old hideCurrentSnackBar() hid the ERROR
      // snackbar instead of "Saving…", so the queued "Saving khata
      // entry…" surfaced afterwards and spun for its full 30s — and
      // the red error stayed on screen after a successful save.
      // The fix clears stale snackbars at attempt start and closes
      // the "Saving…" snackbar via its own controller.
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
                              // The stale error, shown on the shared
                              // messenger just before the save starts.
                              ScaffoldMessenger.of(sheetCtx).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Please choose Cash or Online for this wasool'),
                                ),
                              );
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
      await _pumpUntilSheetGone(tester, const Key('confirm'), <String>[]);
      // 300ms past the dismiss: the save attempt has started and
      // cleared the stale snackbar, and its 250ms exit animation has
      // finished — the text stays in the tree while animating out, so
      // a shorter pump still finds it. Still under the 600ms Saving…
      // timer, so the indicator has not appeared yet.
      await tester.pump(const Duration(milliseconds: 300));
      // The stale error must be gone before the save even shows its
      // own indicator: the attempt starts clean.
      expect(
        find.text('Please choose Cash or Online for this wasool'),
        findsNothing,
      );
      // 700ms of a still-running save: the Saving… snackbar is up.
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('Saving entry…'), findsOneWidget);

      saveGate.complete();
      await tester.pump(const Duration(milliseconds: 500));
      // The Saving… indicator is dismissed the moment the save
      // resolves — it must not linger, and the stale error must not
      // resurface after a successful save.
      expect(find.text('Saving entry…'), findsNothing);
      expect(
        find.text('Please choose Cash or Online for this wasool'),
        findsNothing,
      );
      expect(find.text('Entry saved'), findsOneWidget);
      // Drain the overlay's 1100ms auto-dismiss timer (see above).
      await tester.pump(const Duration(milliseconds: 1500));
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
