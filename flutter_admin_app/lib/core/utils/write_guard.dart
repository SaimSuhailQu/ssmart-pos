import 'dart:async';

/// Generic server-verified write guard (v2.7.152): the .151 khata verify
/// and the .148 vendor verify, generalized for every write that reports
/// success.
///
/// The incident behind it: on 2026-12-10 at ~23:24 PKT the user recorded
/// a Rs. 60 Cash wasool for MQ. The app showed "Khata entry saved", asked
/// about a WhatsApp receipt, and the list card moved 6,903 -> 6,843 — but
/// the entry NEVER reached the server; on reopening the app MQ was back at
/// 6,903 with no wasool row. A write Future resolving is NOT proof the
/// server has the write. The khata path was fixed in .151 (verify the entry
/// on the server by key before any success) and the vendor paths in .148
/// (verify the row landed after a stall); every other write that reports
/// success had the same hole: sales, expenses, cash movements, daily
/// closings, vendors, customers, products.
///
/// The discipline from here on:
///   1. A write is only reported saved once a fresh server read says it
///      landed. [runWriteWithVerify] runs the bounded attempt, then the
///      verify; the outcomes are the same as the khata/vendor guards.
///   2. An attempt that returned normally but whose write the server does
///      not hold is a FAILURE, not a success — the caller's idempotent
///      retry (same clientTxId / entryKey / sale id) settles it, and can
///      never double-write.
///   3. An attempt whose outcome cannot be established (offline, or the
///      verify read itself failed) throws [WriteUnconfirmedException]:
///      the message says plainly the outcome is unknown instead of
///      claiming success or failure.
///   4. `verify` must never throw: map a failed read to
///      [WriteVerifyOutcome.unknown] inside the verify closure (and
///      [runWriteWithVerify] treats a throwing verify as unknown too).

/// Outcome of verifying one write against the server by key. Twin of
/// [KhataVerifyOutcome] in khata_write_guard.dart (same decision, kept
/// separate so the khata tests and messages stay untouched).
enum WriteVerifyOutcome {
  /// A fresh server read holds the write: it landed.
  landed,

  /// A fresh server read does not hold the write: it did not land (or
  /// has not flushed yet — the caller's idempotent retry settles it).
  notLanded,

  /// The server could not be read, or the phone is offline so a read
  /// would only return the locally-queued copy: the outcome is
  /// genuinely unknown.
  unknown,
}

/// Pure decision for [WriteVerifyOutcome]: [present] is what a bounded
/// fresh server read of the written node returned (null when the read
/// itself failed), [online] is whether the RTDB connection is up. An
/// offline read can only return the locally-queued copy, so it can never
/// confirm a landing — it is unknown, never landed.
WriteVerifyOutcome writeVerifyOutcome({
  required bool online,
  required bool? present,
}) {
  if (!online || present == null) return WriteVerifyOutcome.unknown;
  return present ? WriteVerifyOutcome.landed : WriteVerifyOutcome.notLanded;
}

/// Thrown when a write failed AND a fresh server read could not establish
/// whether it landed. The outcome is genuinely unknown — the write may
/// already be on the server — so the message says so plainly instead of
/// claiming success or failure, and points at the safe retry: the
/// caller's idempotency id means a retry can never double-write.
class WriteUnconfirmedException implements Exception {
  WriteUnconfirmedException(this.what, this.cause);

  /// What was being written, in plain words: 'sale', 'expense',
  /// 'daily closing'. Used in the message the user sees.
  final String what;
  final Object cause;

  @override
  String toString() =>
      'The $what may already have landed but the connection stalled '
      'before it could be confirmed (cause: $cause). Check the list — '
      'it now shows the server figures — and use Retry if the $what is '
      'missing; a retry cannot record it twice.';
}

/// Run a bounded write [attempt], then verify it landed on the server.
///
///   - [attempt] is the bounded write (its own timeout inside the 25s UI
///     bound). When it returns, the write is NOT yet confirmed — the
///     verify decides that.
///   - [verify] is a fresh server read of the written node by key,
///     returning landed / notLanded / unknown. It must not throw; a
///     throwing verify is treated as unknown.
///
/// Outcomes: attempt success + landed returns normally; attempt success
/// + notLanded throws a [StateError] (the write returned but the server
/// does not hold it — the MQ case — so the caller's retry settles it);
/// attempt throws + landed returns normally (landed — report saved, not
/// failed); attempt throws + notLanded rethrows the original error
/// (genuinely failed, safe to retry); anything + unknown throws
/// [WriteUnconfirmedException] (outcome unknown — say so plainly).
Future<void> runWriteWithVerify({
  required Future<void> Function() attempt,
  required Future<WriteVerifyOutcome> Function() verify,
  required String what,
}) async {
  Object? attemptError;
  try {
    await attempt();
  } catch (e) {
    attemptError = e;
  }
  WriteVerifyOutcome outcome;
  try {
    outcome = await verify();
  } catch (_) {
    outcome = WriteVerifyOutcome.unknown;
  }
  if (outcome == WriteVerifyOutcome.landed) return;
  if (attemptError != null) {
    if (outcome == WriteVerifyOutcome.unknown) {
      throw WriteUnconfirmedException(what, attemptError);
    }
    throw attemptError;
  }
  if (outcome == WriteVerifyOutcome.unknown) {
    throw WriteUnconfirmedException(what, 'verification read failed');
  }
  throw StateError(
    'The $what did not land on the server although the write returned. '
    'Use Retry; a retry cannot record it twice.',
  );
}
