import 'dart:math';

/// Checkout-attempt ids: one UUID per checkout attempt, shared by the
/// phone (`processMobileSale`) and desktop (`saveSale`) so a double tap
/// or a flaky reconnect can never double-bill or double-deduct stock.
///
/// Rules:
/// - A new checkout (new modal open, new cart) gets a NEW id from
///   [newClientTxId].
/// - A RETRIED submit (same modal, same attempt: validation failed, the
///   save threw, the cashier tapped twice) carries the SAME id.
/// - The writer claims the id before writing: a retried submit with an
///   already-claimed id returns the sale the first attempt wrote.
///   The claim is the idempotency key; the sale id itself is not (it
///   is timestamp-based and two taps 1ms apart genuinely differ).
///
/// No Flutter imports: pure Dart, unit-tested without Firebase.

/// A fresh UUID v4 for a new checkout attempt.
String newClientTxId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant (10xx)
  const hex = '0123456789abcdef';
  String pair(int b) => hex[(b >> 4) & 0xf] + hex[b & 0xf];
  final parts = bytes.map(pair).join();
  return '${parts.substring(0, 8)}-${parts.substring(8, 12)}-'
      '${parts.substring(12, 16)}-${parts.substring(16, 20)}-'
      '${parts.substring(20, 32)}';
}

/// Whether [value] is usable as a checkout-attempt id: non-empty, at
/// most 128 chars, and path-safe (it becomes a Realtime Database node
/// key on the phone and a SQLite key on desktop). Anything else is
/// treated as "no id" — the sale still saves, just without the
/// retry protection.
bool isClientTxId(String? value) {
  if (value == null) return false;
  final v = value.trim();
  if (v.isEmpty || v.length > 128) return false;
  return RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]*$').hasMatch(v);
}

/// The claim store one checkout writer uses: [claim] records that
/// [clientTxId] produced [saleId] and returns the sale id a PREVIOUS
/// claim recorded for the same attempt, or null when this call made
/// the claim. The store must be atomic for concurrent claims of the
/// same id (an RTDB transaction on the phone, one SQLite transaction
/// on desktop); sequential retries — the real case — only need the
/// read-your-own-claim behaviour.
///
/// Implementations must never throw for a malformed id: callers check
/// [isClientTxId] first and never call [claim] with an invalid id.
abstract class CheckoutTxStore {
  Future<String?> claim(String clientTxId, String saleId);
}
