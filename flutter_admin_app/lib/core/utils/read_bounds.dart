/// Bounded reads (v2.7.158, production-readiness batch 4): the pure
/// helpers behind bounding the remaining reads on user-facing paths.
///
/// The audit behind it: the council's greps found 58 `.get()` calls in
/// the app. Most were already bounded (the `.timeout(...)` sits on the
/// next line, so a plain grep overcounts); the genuinely unbounded ones
/// were the launch/licensing reads, the per-item stock transactions
/// with no TOTAL deadline, the legacy mirror scan that downloaded all
/// of `customers` on every khata save, the dead `getTransactionCount`
/// that downloaded all of `sales` just to count, and a handful of
/// single-node reads/writes on user-initiated paths (items-to-bring,
/// promote/delete quick ledger, move-sale-to-Khata, clear-all, remote
/// print poll, export). Each now carries its own timeout inside the
/// 25s UI bound; nothing here changes what is read or written, only
/// how long a stalled read may hold the screen.

/// Total budget for the stock-decrement loop in `processMobileSale`.
/// Each item's transaction already had its own 10s timeout, but a
/// 20-line cart could stall the checkout for 200s — the loop now
/// shares one budget, and items whose slice is exhausted are skipped
/// (and named in the warning) instead of holding the sale. The sale
/// itself is already written and verified by then, and a skipped
/// decrement is the same best-effort outcome as a failed transaction
/// today (caught, printed, sale still completes).
const Duration stockLoopBudget = Duration(seconds: 15);

/// Per-item transaction slice of the stock-loop budget: the remaining
/// budget, capped at the 10s single-transaction timeout; zero when
/// the budget is exhausted, so the caller skips the item.
Duration stockTxSlice(Duration remaining) {
  if (remaining <= Duration.zero) return Duration.zero;
  const cap = Duration(seconds: 10);
  return remaining < cap ? remaining : cap;
}

/// Query values for the legacy numeric-id mirror lookup: the mirror
/// is the `customers` row whose `id` field equals [customerId], and
/// RTDB `equalTo` is type-sensitive, so the string form is tried
/// first and the int form second when the id parses (the
/// `poIdQueryValues` shape from v2.7.157). No `.indexOn` rule exists
/// for `id` yet, so the server scans — but the client only receives
/// the matching node, never the whole collection.
List<Object> legacyMirrorIdQueryValues(String customerId) {
  final values = <Object>[customerId];
  final asInt = int.tryParse(customerId);
  if (asInt != null) values.add(asInt);
  return values;
}
