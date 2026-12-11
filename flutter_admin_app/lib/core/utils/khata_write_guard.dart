import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';

/// Guarded khata writes: server-verified saves, truthful receipt
/// balances, one balance source (2026-12-10, v2.7.149).
///
/// The incident: on 2026-12-10 at ~23:24 PKT the user recorded a Rs. 60
/// Cash wasool (Older credit) for MQ. The app showed "Khata entry
/// saved", asked about a WhatsApp receipt, and the list card moved
/// 6,903 -> 6,843 — but the entry NEVER reached the server. Live data
/// (customer_khata/5, 137 rows, ledger 6,903; no Dec-10-23h key; not
/// under another customer; not tombstoned) proves it: on reopening the
/// app MQ was back at 6,903 with no wasool entry. The save reported
/// success for a locally-queued write instead of a server-acknowledged
/// one. The same video showed "Saving khata entry..." spinning 13+ s
/// after the save, the receipt saying "New balance: Rs. 6,903" (the
/// pre-save figure), and the MQ detail screen agreeing with the server
/// (6,903, no row) while the list showed the optimistic 6,843.
///
/// The same evening the user added that "the cash given udhaar out does
/// the same" (the LOAN Money-mode flow hangs identically — same shared
/// save path) and that "the cash inside and outside is different":
/// Jamshed Mamu's list card showed Rs. 26,770 while his detail screen
/// showed Rs. 27,020. Live data settles that one too: the server ledger
/// sums to 26,770 over all rows, but 27,020 once the tombstoned Rs. 250
/// PAYMENT (2026-09-28, resurrected by a stale push) is excluded — the
/// detail stream excludes tombstones, the in-memory khata balance
/// cache (which the list decorates from) did not. The stored
/// customers/7 balance is a third number again (31,770, +5,000 of old
/// incremental drift the raise-only repair could never lower).
///
/// The discipline from here on:
///   1. A khata save (PAYMENT or LOAN, Money or Items mode) is only
///      reported saved once the entry is verified on the server by
///      key. A write that never lands reports failure with a safe
///      retry (the idempotency key is reused, so a retry can never
///      double-write); an unreadable verify reports the outcome as
///      unknown in plain words instead of claiming success.
///   2. Nothing optimistic is persisted before verification: the
///      in-memory cache and the stored balance move only after the
///      server confirms the entry, so the list can never show a
///      balance the server does not have.
///   3. The receipt "New balance" is the balance the verified save
///      itself computed from the ledger — never a stale stream `.first`
///      emission overriding correct arithmetic.
///   4. List and detail read the same balance: the khata balance
///      cache applies the same tombstone filter as the detail stream,
///      and the stored-balance repair reconciles in BOTH directions
///      (guarded by a fresh re-read for lowerings), so a stored field
///      can no longer sit 5,000 above its ledger forever.
///   5. The "Saving..." indicator is dismissed by its own controller,
///      never by hiding whatever snackbar happens to be current (see
///      sheet_completion.dart) — a stale validation error queued ahead
///      of it can no longer leave it spinning for its full 30s.
///
/// This file holds the pure pieces (the verify outcome decision, the
/// receipt-balance choice, the unconfirmed-write exception) so they are
/// unit-testable without Firebase. `FirebaseService` wires the real
/// database calls in.

/// Thrown when a khata entry write failed AND a fresh server read could
/// not establish whether it landed. The outcome is genuinely unknown —
/// the write may already be on the server — so the message says so
/// plainly instead of claiming success or failure, and points at the
/// safe retry: the caller's idempotency key means a retry can never
/// double-write the entry.
class KhataWriteUnconfirmedException implements Exception {
  KhataWriteUnconfirmedException(this.cause);

  final Object cause;

  @override
  String toString() =>
      'The entry may already have landed but the connection stalled '
      'before it could be confirmed (cause: $cause). Check the khata '
      'card — it now shows the server balance — and use Retry if the '
      'entry is missing; a retry cannot add it twice.';
}

/// Outcome of verifying one khata entry against the server by key.
enum KhataVerifyOutcome {
  /// A fresh server read holds the entry: the write landed.
  landed,

  /// A fresh server read does not hold the entry: the write did not
  /// land (or has not flushed yet — the caller's idempotent retry
  /// settles it).
  notLanded,

  /// The server could not be read, or the phone is offline so a read
  /// would only return the locally-queued copy: the outcome is
  /// genuinely unknown.
  unknown,
}

/// Pure decision for [KhataVerifyOutcome]: [entryPresent] is what a
/// bounded fresh server read of the entry by key returned (null when
/// the read itself failed), [online] is whether the RTDB connection
/// is up. An offline read can only return the locally-queued copy, so
/// it can never confirm a landing — it is unknown, never landed.
KhataVerifyOutcome khataVerifyOutcome({
  required bool online,
  required bool? entryPresent,
}) {
  if (!online || entryPresent == null) return KhataVerifyOutcome.unknown;
  return entryPresent
      ? KhataVerifyOutcome.landed
      : KhataVerifyOutcome.notLanded;
}

/// What to do when the retry guard found the entry key already
/// present. The guard read alone is never proof: it can return the
/// phone's own locally-queued copy of an entry the server never got
/// (2026-12-11: a retry reported "Khata entry saved" for
/// khata_1796983845304_1904 while the server had nothing — the first
/// attempt had stalled, the retry saw the entry in the phone's own
/// memory, skipped the write and the verify). Only a fresh server
/// check decides.
enum AlreadyWrittenAction {
  /// The server has the entry: skip the write, proceed to balances.
  skipWrite,

  /// The server lacks it: the guard saw the queued copy — re-issue
  /// set() with the same key (idempotent) and verify after.
  rewriteAndVerify,

  /// The server could not be read: unconfirmed, never success.
  unconfirmed,
}

/// Decide the retry-guard action from the fresh server check
/// ([KhataVerifyOutcome] from the server verify). The guard read
/// itself is never an input: a "found" from the phone's own cache is
/// exactly what this decision exists to distrust.
AlreadyWrittenAction decideAlreadyWrittenAction(KhataVerifyOutcome serverCheck) {
  switch (serverCheck) {
    case KhataVerifyOutcome.landed:
      return AlreadyWrittenAction.skipWrite;
    case KhataVerifyOutcome.notLanded:
      return AlreadyWrittenAction.rewriteAndVerify;
    case KhataVerifyOutcome.unknown:
      return AlreadyWrittenAction.unconfirmed;
  }
}

/// Pick the receipt "New balance" after a verified khata save.
///
/// [arithmeticBalance] is the snapshot arithmetic (pre-save balance
/// +/- the amount) — always correct when the pre-save balance was
/// true. [serverBalance] is the balance recomputed from a fresh
/// server ledger read after the save, [serverContainsEntry] whether
/// that read holds the entry just written. A server read that does
/// NOT hold the entry is stale (its snapshot predates the save) and
/// must never override the arithmetic — that is exactly how the MQ
/// receipt said Rs. 6,903 (stale stream `.first`) instead of the true
/// Rs. 6,843. A server read that DOES hold the entry is authoritative
/// and wins (it also folds in concurrent entries from other devices).
double resolveReceiptBalance({
  required double arithmeticBalance,
  required double? serverBalance,
  required bool serverContainsEntry,
}) {
  if (serverContainsEntry && serverBalance != null) return serverBalance;
  return arithmeticBalance;
}

/// Tombstone-aware ledger balance for one customer: the same
/// [khataBalanceFromEntries] the detail stream uses, with the
/// customer's deleted-entry keys applied. The list's in-memory cache
/// used to call it WITHOUT tombstones, so a resurrected deleted entry
/// counted there and not in the detail — Jamshed Mamu's card read
/// Rs. 26,770 (tombstoned Rs. 250 PAYMENT counted) while his detail
/// read Rs. 27,020 (excluded, correct).
double tombstoneAwareKhataBalance(
  dynamic entries, {
  required Set<String> deletedKeys,
}) =>
    khataBalanceFromEntries(entries, deletedKeys: deletedKeys);
