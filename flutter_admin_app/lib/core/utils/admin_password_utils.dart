import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Pure helpers for the admin password that gates edits/deletes of vendor
/// records older than the 30-minute window. No Flutter, no storage, no
/// Firebase — unit-tested without any of those.
///
/// The password itself is NEVER stored: only a salted SHA-256 hash lives
/// in secure storage (see [AdminPasswordService]). The salt is random
/// per install, so identical passwords hash differently on each phone.

/// Minimum admin password length.
const int kMinAdminPasswordLength = 4;

/// Permanence window (minutes) after which vendor records need the admin
/// password to edit or delete. Records younger than this work exactly as
/// before, with no prompt.
const int kVendorGraceWindowMinutes = 30;

/// Random per-install salt, base64-encoded (16 bytes).
String generateAdminPasswordSalt({Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  return base64Encode(bytes);
}

/// SHA-256(salt bytes + UTF-8 password), hex-encoded.
String hashAdminPassword(String password, String saltBase64) {
  final salt = base64Decode(saltBase64);
  final digest = sha256.convert(<int>[...salt, ...utf8.encode(password)]);
  return digest.toString();
}

/// True when [password] hashes to [expectedHash] under [saltBase64].
bool verifyAdminPassword(
  String password,
  String saltBase64,
  String expectedHash,
) {
  try {
    return hashAdminPassword(password, saltBase64) == expectedHash;
  } catch (_) {
    return false;
  }
}

/// True when [timestamp] is older than the vendor grace window, i.e. the
/// record needs the admin password to edit or delete. Unparseable or
/// missing timestamps are treated as young (no gate) so a malformed
/// record can never lock the owner out of the normal flow.
bool isPastVendorGraceWindow(String? timestamp, {DateTime? now}) {
  if (timestamp == null || timestamp.isEmpty) return false;
  final parsed = DateTime.tryParse(timestamp.replaceAll(' ', 'T'));
  if (parsed == null) return false;
  return (now ?? DateTime.now()).difference(parsed).inMinutes >
      kVendorGraceWindowMinutes;
}

String _pad2(int v) => v.toString().padLeft(2, '0');

String _groupThousands(String digits) {
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

String _formatRupees(double amount) {
  final negative = amount < 0;
  final whole = amount.abs().toStringAsFixed(0);
  return '${negative ? '-' : ''}Rs ${_groupThousands(whole)}';
}

String _correctionStamp(DateTime? now) {
  final t = now ?? DateTime.now();
  return '${t.year}-${_pad2(t.month)}-${_pad2(t.day)} ${_pad2(t.hour)}:${_pad2(t.minute)}';
}

/// Audit suffix appended to a vendor payment/order-entry note whenever a
/// password-gated edit changes its amount. Always present on gated edits;
/// the user cannot save a silent correction.
String correctionAuditSuffix({
  required double oldAmount,
  required double newAmount,
  DateTime? now,
}) {
  return ' [CORRECTED ${_correctionStamp(now)}: '
      '${_formatRupees(oldAmount)} → ${_formatRupees(newAmount)}]';
}

/// Audit suffix appended to a purchase order's notes whenever a
/// password-gated PO edit changes its billed/paid totals.
String poCorrectionAuditSuffix({
  required double oldBilled,
  required double oldPaid,
  required double newBilled,
  required double newPaid,
  DateTime? now,
}) {
  return ' [CORRECTED ${_correctionStamp(now)}: PO billed '
      '${_formatRupees(oldBilled)} / paid ${_formatRupees(oldPaid)} → '
      'billed ${_formatRupees(newBilled)} / paid ${_formatRupees(newPaid)}]';
}
