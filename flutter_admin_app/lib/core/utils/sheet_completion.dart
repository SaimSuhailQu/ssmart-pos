import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/widgets/success_overlay.dart';

/// One close discipline for every sheet and dialog in the app
/// (2026-12-10: the sluggish-close fix, v2.7.141).
///
/// The broken idiom was copied into ~20 sheets: `Navigator.pop(ctx)`
/// followed immediately — on the same frame — by an awaited Firebase
/// save, with the result guarded by `if (!context.mounted) return;`
/// on the sheet's own (now unmounted) context. Two things went wrong
/// at once: the save's stream rebuilds landed mid-dismiss and the
/// sheet froze half-closed for ~1s, and the success/error feedback
/// was dead code, so the user got zero confirmation.
///
/// The discipline, in this order:
///   1. Dismiss the keyboard FIRST (an open keyboard fights the
///      sheet-dismiss animation and is half the "freezes half-closed"
///      symptom on its own).
///   2. Pop at once — never hold the sheet open for the save.
///   3. Start the work only AFTER the dismiss animation has finished
///      (the route's transition animation reaching `dismissed`), so no
///      Firebase write or stream rebuild can steal frames from it.
///      NOTE: `Route.popped` does NOT wait for this — it completes
///      when `didPop` is called, i.e. on the pop frame itself, before
///      the reverse animation has run. Waiting on it (as v2.7.141
///      first did) starts the save on the same frame as the pop and
///      reproduces the exact jank this fix exists to kill; the
///      transition-animation listener below is what actually waits.
///   4. Deliver the result on the UNDERLYING screen, from a context
///      captured before the sheet opened — a brief "Saving…" indicator
///      only when the save is slow, the saved confirmation when it
///      lands, an error with a Retry action when it fails or times out.
///      Never silent.
///
/// Callers capture the screen context before opening the sheet
/// (`final screenContext = context;` — inside a `StatefulBuilder` the
/// builder parameter named `context` shadows it) and pass the sheet's
/// own context as [sheetContext].
///
/// [completeSheetSave] is the full flow for save sheets; [dismissSheetPromptly]
/// is the bare close for sheets whose work is a navigation or an
/// external-app launch (WhatsApp, route push) rather than a save.

/// Dismiss the keyboard, pop the sheet/dialog at once, and wait until
/// the dismiss animation has fully finished. The caller starts its
/// work only after this returns, so nothing competes with the animation.
Future<void> dismissSheetPromptly(BuildContext sheetContext) async {
  FocusScope.of(sheetContext).unfocus();
  final route = ModalRoute.of(sheetContext);
  Navigator.of(sheetContext).pop();
  if (route == null) {
    // No route (already gone): still yield a beat so the save does
    // not start on the pop frame.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return;
  }
  final animation = route.animation;
  if (animation == null) {
    // No transition animation to wait on: yield a beat so the save
    // does not start on the pop frame.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return;
  }
  if (animation.status == AnimationStatus.dismissed) return;
  // `Route.popped` completes on the pop frame itself, before the
  // reverse animation runs — it cannot be the wait. Listen for the
  // transition animation actually reaching dismissed instead, with a
  // bounded fallback so a vetoed pop can never hang the caller.
  final done = Completer<void>();
  void onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !done.isCompleted) {
      animation.removeStatusListener(onStatus);
      done.complete();
    }
  }

  animation.addStatusListener(onStatus);
  await done.future.timeout(
    const Duration(seconds: 2),
    onTimeout: () {
      animation.removeStatusListener(onStatus);
    },
  );
}

/// Runs [save] with the result reported on the live [screenContext]:
///   - slow save (>600ms): a "Saving…" snackbar while it runs;
///   - success: [onSaved] with the result (defaults to the success
///     overlay with [savedMessage]);
///   - pending (v2.7.178, offline outbox): the save could not be
///     server-verified because there is no usable connection, so the
///     write is queued durably on this phone — an amber "Pending"
///     snackbar with a Retry action, never a failure frame, and
///     [onPending] with the queued item so the caller can clear its
///     form exactly as on a save;
///   - failure or timeout: an error snackbar with a Retry action that
///     re-runs [save] and reports the same way.
/// The save is bounded by [timeout] (default 25s): a stalled write
/// surfaces as an error with retry instead of hanging forever.
/// Returns after the first attempt settles; a retry runs later from
/// the snackbar action. Callers must dismiss their sheet BEFORE
/// calling this (see [completeSheetSave] for the combined flow, or
/// [dismissSheetPromptly] twice when two sheets stack).
Future<void> runSaveWithFeedback<T>({
  required BuildContext screenContext,
  required Future<T> Function() save,
  Future<void> Function(T result)? onSaved,
  Future<void> Function(PendingWrite item)? onPending,
  Duration timeout = const Duration(seconds: 25),
  String savingMessage = 'Saving…',
  String savedMessage = 'Saved',
  String failedMessage = 'Save failed',
  String Function(Object error)? failureMessageForError,
}) async {
  Future<void> attempt() async {
    if (!screenContext.mounted) return;
    final messenger = ScaffoldMessenger.of(screenContext);
    // Clear stale transient messages first: a validation error from a
    // previous Confirm tap ("Please choose Cash or Online", 2026-12-10)
    // otherwise survives the sheet pop, sits ahead of the "Saving…"
    // snackbar in the queue, and is still on screen after a successful
    // save. The save starts clean; its own feedback owns the queue
    // from here on.
    messenger.clearSnackBars();
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>?
        indicatorController;
    final indicatorTimer = Timer(const Duration(milliseconds: 600), () {
      if (!screenContext.mounted) return;
      indicatorController = messenger.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              Text(savingMessage),
            ],
          ),
          duration: const Duration(seconds: 30),
        ),
      );
    });
    try {
      final result = await save().timeout(timeout);
      indicatorTimer.cancel();
      if (!screenContext.mounted) return;
      // Dismiss THIS snackbar via its own controller: the old
      // hideCurrentSnackBar() hid whatever snackbar was current, and
      // when a stale message was queued ahead of "Saving…" it hid the
      // stale one instead — the queued "Saving…" then surfaced after
      // the save and spun for its full 30s with nothing left to
      // dismiss it (2026-12-10: MQ Rs. 60 wasool, "Saving khata
      // entry…" still spinning 13+ s after the entry saved).
      // close() is synchronous (void), not a Future — no await.
      indicatorController?.close();
      if (onSaved != null) {
        await onSaved(result);
      } else {
        await showSuccessOverlay(screenContext, message: savedMessage);
      }
    } catch (e) {
      indicatorTimer.cancel();
      if (!screenContext.mounted) return;
      indicatorController?.close();
      // Pending, not failure (v2.7.178, extended v2.7.183): the write
      // is durably queued on this phone and the outbox sends it when
      // back online. Amber, never red — the old red "may already have
      // landed" banner is what told the user offline was broken. Retry
      // re-runs the same save with the same idempotency key, so it can
      // never double-write; the flush will send it anyway on
      // reconnect. Any pending kind reports through the shared
      // [PendingWriteException] interface (khata, sale, expense, cash
      // movement, vendor, closing).
      if (e is PendingWriteException) {
        final item = e.item;
        if (onPending != null) {
          await onPending(item);
          if (!screenContext.mounted) return;
        }
        messenger.showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor: AppTheme.warningOrange,
            duration: const Duration(seconds: 10),
            action: SnackBarAction(
              label: 'Retry',
              textColor: Colors.white,
              onPressed: () {
                unawaited(attempt());
              },
            ),
          ),
        );
        return;
      }
      messenger.showSnackBar(
        SnackBar(
          content: Text(failureMessageForError?.call(e) ?? '$failedMessage: $e'),
          backgroundColor: AppTheme.errorRed,
          duration: const Duration(seconds: 10),
          action: SnackBarAction(
            label: 'Retry',
            textColor: Colors.white,
            onPressed: () {
              // Re-run the same save (callers close over the same
              // idempotency key, so a retry never double-writes) and
              // report the same way.
              unawaited(attempt());
            },
          ),
        ),
      );
    }
  }

  await attempt();
}

/// Pop the sheet at once, then run [save] after the dismiss finishes,
/// reporting the outcome on the live [screenContext] (see
/// [runSaveWithFeedback] for the reporting contract).
Future<void> completeSheetSave<T>({
  required BuildContext sheetContext,
  required BuildContext screenContext,
  required Future<T> Function() save,
  Future<void> Function(T result)? onSaved,
  Future<void> Function(PendingWrite item)? onPending,
  Duration timeout = const Duration(seconds: 25),
  String savingMessage = 'Saving…',
  String savedMessage = 'Saved',
  String failedMessage = 'Save failed',
}) async {
  await dismissSheetPromptly(sheetContext);
  await runSaveWithFeedback<T>(
    screenContext: screenContext,
    save: save,
    onSaved: onSaved,
    onPending: onPending,
    timeout: timeout,
    savingMessage: savingMessage,
    savedMessage: savedMessage,
    failedMessage: failedMessage,
  );
}
