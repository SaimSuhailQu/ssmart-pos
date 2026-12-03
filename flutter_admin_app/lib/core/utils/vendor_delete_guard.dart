import 'dart:async';

/// How long a vendor Undo delete may run before the sheet stops waiting
/// and reports instead of hanging silently. Generous on purpose: a
/// delete is a pre-read plus a possible whole-collection scan plus a
/// transaction — several server round-trips that are slow on shop
/// connections — but it must stay bounded, because an unsettled delete
/// otherwise leaves the row on screen with no message at all.
const Duration kVendorDeleteTimeout = Duration(seconds: 30);

/// Message surfaced when a vendor delete does not settle in time. Kept
/// plain and actionable: the write itself is neither cancelled nor
/// retried, only the wait ends, so the user can check the connection
/// and try again.
const String kVendorDeleteTimeoutMessage =
    "Couldn't reach the server — check connection and retry";

/// Awaits a vendor delete, stopping after [timeout] with a
/// [TimeoutException] carrying [kVendorDeleteTimeoutMessage] instead of
/// waiting forever. The underlying write is not cancelled or retried —
/// only this wait ends — so a delete that lands late still lands, and
/// the caller reports the stall through its normal error path.
Future<void> awaitVendorDelete(
  Future<void> delete, {
  Duration timeout = kVendorDeleteTimeout,
}) async {
  try {
    await delete.timeout(timeout);
  } on TimeoutException {
    throw TimeoutException(kVendorDeleteTimeoutMessage);
  }
}
