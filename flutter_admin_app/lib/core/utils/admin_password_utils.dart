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
///
/// Prefer [isVendorRecordPastGraceWindow] for bill/payment rows: their
/// `timestamp` is the business/book date and may be backdated, while the
/// grace window must run from when the row was entered.
bool isPastVendorGraceWindow(String? timestamp, {DateTime? now}) {
  if (timestamp == null || timestamp.isEmpty) return false;
  final parsed = DateTime.tryParse(timestamp.replaceAll(' ', 'T'));
  if (parsed == null) return false;
  return (now ?? DateTime.now()).difference(parsed).inMinutes >
      kVendorGraceWindowMinutes;
}

DateTime? _parseVendorCreatedAtValue(Object? value, DateTime now) {
  if (value == null) return null;
  DateTime? parsed;
  if (value is num) {
    final raw = value.toInt();
    // Accept epoch milliseconds, and epoch seconds from older/manual
    // writers. The plausibility check below rejects small row ids.
    final ms = raw >= 100000000000 ? raw : raw * 1000;
    parsed = DateTime.fromMillisecondsSinceEpoch(ms);
  } else {
    final text = value.toString().trim();
    if (text.isEmpty) return null;
    final numeric = int.tryParse(text);
    if (numeric != null && RegExp(r'^\d+$').hasMatch(text)) {
      final ms = numeric >= 100000000000 ? numeric : numeric * 1000;
      parsed = DateTime.fromMillisecondsSinceEpoch(ms);
    } else {
      parsed = DateTime.tryParse(text.replaceAll(' ', 'T'));
    }
  }
  if (parsed == null) return null;
  final local = parsed.isUtc ? parsed.toLocal() : parsed;
  // A creation stamp must be plausible. This prevents a small legacy
  // id, a malformed future value, or a business-date-like placeholder
  // from unlocking an old record or locking a just-entered one.
  if (local.isBefore(DateTime(2020)) ||
      local.isAfter(now.add(const Duration(days: 1)))) {
    return null;
  }
  return local;
}

/// When a vendor bill/payment row was entered, as opposed to the book
/// date in `timestamp`.
///
/// Sources, in order:
/// 1. `created_at` (also accepting `createdAt` / `created_at_ms`),
///    stamped by every new write path from v2.7.206.
/// 2. A plausible millisecond-epoch `id`. Existing phone-written rows
///    mint their id at entry time even when the business date is
///    backdated to noon on an earlier day; this is what rescues the
///    already-recorded Laal Traders payment without touching live data.
/// 3. `timestamp`, preserving the old behaviour for legacy/desktop
///    rows whose id carries no creation time.
DateTime? vendorRecordCreatedAt(Map? record, {DateTime? now}) {
  if (record == null) return null;
  final current = now ?? DateTime.now();
  for (final key in const ['created_at', 'createdAt', 'created_at_ms']) {
    final created = _parseVendorCreatedAtValue(record[key], current);
    if (created != null) return created;
  }

  final id = record['id'];
  final idText = id?.toString().trim() ?? '';
  if (RegExp(r'^\d{12,14}$').hasMatch(idText)) {
    final fromId = _parseVendorCreatedAtValue(idText, current);
    if (fromId != null) return fromId;
  }

  final timestamp = record['timestamp']?.toString().trim() ?? '';
  if (timestamp.isEmpty) return null;
  final parsed = DateTime.tryParse(timestamp.replaceAll(' ', 'T'));
  if (parsed == null) return null;
  return parsed.isUtc ? parsed.toLocal() : parsed;
}

/// True when a vendor bill/payment was entered more than
/// [kVendorGraceWindowMinutes] ago. A backdated row typed minutes ago
/// is young even though its book date is old; a genuinely old entry
/// remains admin-password gated exactly as before. Rows with no
/// parseable time stay young so malformed data cannot lock the owner
/// out of the normal correction flow.
bool isVendorRecordPastGraceWindow(Map? record, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final created = vendorRecordCreatedAt(record, now: current);
  if (created == null) return false;
  return current.difference(created).inMinutes >
      kVendorGraceWindowMinutes;
}

/// Whole minutes shown on Undo/Edit countdown labels, judged from the
/// same entry time as [isVendorRecordPastGraceWindow].
int vendorRecordGraceRemainingMinutes(Map? record, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final created = vendorRecordCreatedAt(record, now: current);
  if (created == null) return kVendorGraceWindowMinutes;
  final elapsed = current.difference(created).inMinutes;
  return (kVendorGraceWindowMinutes - elapsed)
      .clamp(0, kVendorGraceWindowMinutes)
      .toInt();
}

/// Plain-words failure for a vendor bill/payment edit or delete. The
/// UI must name the cause instead of showing a raw exception or
/// silently leaving the row in place.
String vendorRecordActionFailureMessage({
  required String action,
  required Object error,
}) {
  final raw = error.toString().trim();
  final lower = raw.toLowerCase();
  // Diagnostic counts ride along in parentheses (looked-for id, rows
  // seen, rows with IDs) so a screenshot of the dialog identifies
  // the mechanism. Plain words first, counts after.
  final counts = RegExp(r'\(looked for [^)]*\)').firstMatch(raw)?.group(0);
  final countsSuffix = counts == null ? '' : ' $counts';
  if (lower.contains('server held the entry')) {
    // REST proved the record is on the server; the write itself was
    // refused. Never word this as absence (the 2026-12-17 Laal
    // screenshot said "no longer on this purchase order" about a
    // payment the server held).
    return "Couldn't $action — the server still holds that entry, "
        'but the change was refused while saving. Nothing was '
        'changed; refresh and try again.$countsSuffix';
  }
  if (lower.contains('presence unknown')) {
    return "Couldn't $action — the server couldn't be read to "
        'confirm the entry, so nothing was changed. Check the '
        'connection and try again.';
  }
  if (lower.contains('timeout') ||
      lower.contains("couldn't reach") ||
      lower.contains('could not reach') ||
      lower.contains('network') ||
      lower.contains('socket') ||
      lower.contains('unavailable') ||
      lower.contains('connection')) {
    return "Couldn't $action — the server didn't answer in time. "
        'Check the connection, refresh, and retry only if the entry '
        'is still there.';
  }
  if (lower.contains('more than 30 minutes') ||
      lower.contains('permanent') ||
      lower.contains('grace window')) {
    return "Couldn't $action — it was entered more than 30 minutes "
        'ago, so the admin password is needed.';
  }
  if (lower.contains('not found')) {
    return "Couldn't $action — that entry is no longer on this "
        'purchase order. Refresh and check the current rows.'
        '$countsSuffix';
  }
  if (lower.contains('permission') ||
      lower.contains('denied') ||
      lower.contains('refused')) {
    return "Couldn't $action — the server refused the change. "
        'Nothing was changed; check the account access and retry.';
  }
  if (lower.contains('changed during') ||
      lower.contains('could not be updated')) {
    return "Couldn't $action — the purchase order changed while "
        'saving. Refresh and try again.';
  }
  var detail = raw
      .replaceFirst(RegExp(r'^Exception:\s*'), '')
      .replaceFirst(RegExp(r'^StateError:\s*'), '')
      .trim();
  if (detail.isEmpty || detail.length > 180) {
    detail = 'the server did not confirm the change';
  }
  return "Couldn't $action — $detail";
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
