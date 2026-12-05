import 'package:flutter/services.dart';

/// Central haptic vocabulary for the app. Every touchable surface should
/// speak through these so feedback feels consistent and intentional.
///
///  - tap      : light tick for ordinary taps (cards, rows, chips)
///  - medium   : primary actions (New Bill, Copy Note, confirmations)
///  - heavy    : destructive / kill-switch moments
///  - select   : chart scrubbing, segmented controls, toggles
///  - success  : completed flows (copied, saved, synced)
class Haptics {
  Haptics._();

  /// Fire-and-forget: request the haptic and NEVER wait for the
  /// platform channel to answer, and swallow channel errors. A slow
  /// haptic tick on the device must never stall the tap, sheet, save,
  /// or navigation that follows it (v2.7.81: every `await Haptics.*`
  /// that gated a visible action was a stall — the tick is still
  /// requested, only the wait is gone). The haptic vocabulary below
  /// keeps returning Futures for callers that sequence knocks; every
  /// UI call site goes through [fire].
  static void fire(Future<void> haptic) {
    haptic.then((_) {}, onError: (_) {});
  }

  static Future<void> tap() => HapticFeedback.lightImpact();
  static Future<void> medium() => HapticFeedback.mediumImpact();
  static Future<void> heavy() => HapticFeedback.heavyImpact();
  static Future<void> select() => HapticFeedback.selectionClick();

  /// A tiny "done" flourish: medium knock followed by a light tick.
  static Future<void> success() async {
    await HapticFeedback.mediumImpact();
    await Future.delayed(const Duration(milliseconds: 60));
    await HapticFeedback.lightImpact();
  }

  /// Double-knock warning: confirmations, destructive previews.
  static Future<void> warning() async {
    await HapticFeedback.mediumImpact();
    await Future.delayed(const Duration(milliseconds: 90));
    await HapticFeedback.mediumImpact();
  }

  /// Heavy-then-medium buzz: validation failures, blocked actions.
  static Future<void> error() async {
    await HapticFeedback.heavyImpact();
    await Future.delayed(const Duration(milliseconds: 70));
    await HapticFeedback.mediumImpact();
  }
}
