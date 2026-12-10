/// Khata photo (v2.7.155): the shopkeeper photographs a person's
/// paper khata page and the brain reads the udhaar written on it —
/// through a confirm card, nothing written until Confirm.
///
/// Design, stated plainly:
/// 1. Pipeline — photo -> vision model -> structured JSON -> this
///    module's pure parse -> confirm card (this sheet's review
///    state) -> Confirm -> the EXISTING Money-mode khata write path
///    ([FirebaseService.recordKhataTransaction], one call per line).
///    No second write path. The photo is taken from the customer
///    detail sheet, so the person is already known — no person
///    matching, only a mismatch warning when the name read from the
///    page clearly differs from the ledger's person.
/// 2. Vision — Gemini gemini-3.6-flash first (inline image data),
///    NVIDIA NIM fallback (OpenAI-style image_url). Both ask for
///    STRICT JSON with a "certain"/"unsure" confidence on every
///    field, and both are told never to guess a figure, a date, or
///    a person. Handwriting is harder than print, so the card marks
///    every unsure figure with "?" and Confirm stays blocked until
///    the shopkeeper taps "Checked" on each one.
/// 3. Fields read — the person's name from the page, then entries:
///    date, amount, type (loan = udhaar given, payment = wasool
///    received — a paper page carries both, read both), note/item
///    words when legible. A line whose amount cannot be read is
///    named on the card as not added — never guessed, never silently
///    dropped. A line whose date cannot be read books today and is
///    marked unsure, never silently backdated. A line whose type
///    cannot be read is not added at all — its direction is unknown.
/// 4. Wasool rules — a PAYMENT line asks Cash/Online AND today's/
///    older on the card, exactly as the typed wasool dialog does
///    (v2.7.115/v2.7.97): both start unpicked, Confirm stays blocked
///    until both are picked, never a silent Cash and never a silent
///    'older'. A LOAN line writes with the 'Khata (Udhaar)' method —
///    goods on credit, no drawer cash moves — the paper's meaning;
///    the card says so plainly.
/// 5. Idempotency — one entry key per line, minted once on the first
///    Confirm and reused by a retry, so a retried Confirm can never
///    double-write a line (the service's retry guard skips an entry
///    whose key already exists).
/// 6. Duplicates — each writable line is checked against the
///    ledger with [findKhataDuplicate] on its own book date (same
///    day + same amount + same direction + same customer). A hit is
///    a WARNING on the line, never a rejection: photographing the
///    same page twice warns on every line, and Confirm still writes
///    — a genuine repeat must always be saveable.
/// 7. It never moves money, writes an entry or messages anyone
///    before Confirm — it only reads a photo and proposes entries.
///    A photo udhaar lands in the ledger (the balance), not in the
///    day's Total Sale — the same as a typed Money-mode LOAN today.
library;

import 'dart:convert';

import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';

/// One entry read from a paper khata page. [date] is the book date
/// as written on the page; null when the date could not be read —
/// the line then books today and is unsure by definition. [amount]
/// is null when the figure could not be read — the line is then not
/// added, never written as a zero. [type] is 'LOAN' (udhaar given)
/// or 'PAYMENT' (wasool received); any other value from the model
/// parses to null, and the line is not added — its direction is
/// unknown.
class KhataPhotoLine {
  final DateTime? date;
  final double? amount;
  final String? type;
  final String note;
  final bool uncertain;

  const KhataPhotoLine({
    this.date,
    this.amount,
    this.type,
    this.note = '',
    this.uncertain = false,
  });

  /// True when the line may be written: a readable amount and a
  /// known direction. A line with no amount or no direction is named
  /// on the card as not added.
  bool get writable => amount != null && type != null;

  /// Book date for the write: the page's date, or today when the
  /// page gave no readable date.
  DateTime get bookDate {
    final d = date;
    if (d == null) {
      final now = DateTime.now();
      return DateTime(now.year, now.month, now.day);
    }
    return DateTime(d.year, d.month, d.day);
  }
}

/// What the vision read returned, after the pure parse.
class KhataPhotoRead {
  final String personName;
  final bool personUncertain;
  final List<KhataPhotoLine> lines;

  const KhataPhotoRead({
    required this.personName,
    required this.personUncertain,
    required this.lines,
  });

  /// Lines that may be written (readable amount, known direction).
  List<KhataPhotoLine> get writableLines =>
      lines.where((line) => line.writable).toList();

  /// Lines named on the card as not added (no readable amount, or
  /// no known direction).
  List<KhataPhotoLine> get unreadLines =>
      lines.where((line) => !line.writable).toList();

  /// True when any writable line was read unsure.
  bool get uncertain =>
      writableLines.any((line) => line.uncertain) || personUncertain;

  double get loanTotal => writableLines
      .where((line) => line.type == 'LOAN')
      .fold<double>(0, (sum, line) => sum + (line.amount ?? 0));

  double get paymentTotal => writableLines
      .where((line) => line.type == 'PAYMENT')
      .fold<double>(0, (sum, line) => sum + (line.amount ?? 0));
}

/// Parse a vision reply's text into a [KhataPhotoRead]. The model
/// may wrap the JSON in ```json fences; the object is extracted
/// between the first '{' and the last '}'. Null when the reply
/// carries no JSON object at all — the caller treats that as a bad
/// reply from the provider, never as an empty page.
KhataPhotoRead? parseKhataPhotoText(String raw) {
  final start = raw.indexOf('{');
  final end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final decoded = jsonDecode(raw.substring(start, end + 1));
    if (decoded is! Map<String, dynamic>) return null;
    return parseKhataPhotoJson(decoded);
  } catch (_) {
    return null;
  }
}

/// Parse the vision JSON object into a [KhataPhotoRead]. Tolerant
/// of numbers as strings; strict about guessing — a field the model
/// did not mark "certain" is uncertain, a number that does not
/// parse is null, a type that does not parse is null (the line is
/// then not added), and a missing date books today as unsure.
KhataPhotoRead parseKhataPhotoJson(Map<String, dynamic> json) {
  bool certain(Object? confidence) =>
      (confidence as String?)?.toLowerCase().trim() == 'certain';

  double? asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) {
      return double.tryParse(value.replaceAll(',', '').trim());
    }
    return null;
  }

  DateTime? asDate(Object? value) {
    final s = (value as String?)?.trim();
    if (s == null || s.isEmpty) return null;
    // yyyy-MM-dd first, then dd-MM-yyyy / dd/MM/yyyy, then the
    // two-digit-year forms a paper page favours (10-12-26 = 2026).
    final ymd = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(s);
    if (ymd != null) {
      final d = DateTime.tryParse(s);
      return d == null ? null : DateTime(d.year, d.month, d.day);
    }
    final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{2,4})$')
        .firstMatch(s);
    if (dmy != null) {
      final day = int.parse(dmy.group(1)!);
      final month = int.parse(dmy.group(2)!);
      var year = int.parse(dmy.group(3)!);
      if (year < 100) year += 2000;
      final d = DateTime.tryParse(
          '$year-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}');
      return d == null ? null : DateTime(d.year, d.month, d.day);
    }
    return null;
  }

  String? asType(Object? value) {
    final t = (value as String?)?.toLowerCase().trim() ?? '';
    if (t.isEmpty) return null;
    if (t == 'loan' || t == 'udhaar' || t == 'udhar' || t == 'debit' ||
        t == 'given' || t == 'due') {
      return 'LOAN';
    }
    if (t == 'payment' || t == 'wasool' || t == 'wasooli' ||
        t == 'received' || t == 'credit' || t == 'paid' ||
        t == 'jama') {
      return 'PAYMENT';
    }
    return null;
  }

  final personName = (json['person'] as String?)?.trim() ?? '';
  final rawEntries = json['entries'] as List? ?? const [];
  final lines = <KhataPhotoLine>[];
  for (final raw in rawEntries) {
    if (raw is! Map) continue;
    final amount = asDouble(raw['amount']);
    final type = asType(raw['type']);
    final date = asDate(raw['date']);
    final lineCertain = certain(raw['confidence']);
    final note = (raw['note'] as String?)?.trim() ?? '';
    // A line with no note and no amount carries nothing at all —
    // skip it silently; it is not an entry, only noise from the
    // read. Every other line is kept, writable or not, so the card
    // can name what it could not add.
    if (note.isEmpty && amount == null) continue;
    lines.add(KhataPhotoLine(
      date: date,
      amount: amount,
      type: type,
      note: note,
      // Unsure when the model said so, when the date could not be
      // read (it books today — the shopkeeper must verify), or when
      // the amount could not be read (the line is not added anyway).
      uncertain: !lineCertain || date == null || amount == null,
    ));
  }

  return KhataPhotoRead(
    personName: personName,
    personUncertain: personName.isEmpty || !certain(json['personConfidence']),
    lines: lines,
  );
}

/// True when the name read from the page is consistent with the
/// ledger's person — the same scorer as the bill photo and the
/// word-based sale (exact 1.0, substring 0.85, clear at 0.75).
/// An empty read name is NOT a mismatch: the page gave no name, and
/// the ledger's person is already known from the detail sheet.
bool khataPhotoPersonConsistent(String readName, String customerName) {
  if (readName.trim().isEmpty) return true;
  return CommandParser.scoreNameMatch(readName, customerName) >= 0.75;
}

/// One line's review state on the confirm card: the "Checked" tap
/// for an unsure line, and — for a PAYMENT line only — the channel
/// (Cash/Online + the online method) and the age (today's/older)
/// the wasool rules demand. Both start unpicked: a wasool is never
/// silently Cash, and never silently 'older'.
class KhataPhotoLineReview {
  final KhataPhotoLine line;

  /// Tapped "Checked" on an unsure line.
  bool checked;

  /// 'cash' or 'online', PAYMENT lines only. Null until picked.
  String? channel;

  /// Online method when channel is 'online': 'Bank Transfer',
  /// 'JazzCash', 'EasyPaisa' or 'Card'. Null until picked.
  String? onlineMethod;

  /// 'today' or 'older', PAYMENT lines only. Null until picked.
  String? wasoolFor;

  /// Duplicate warning against the ledger, if any (computed when
  /// the card opens). A warning never blocks Confirm.
  DuplicateHit? duplicate;

  KhataPhotoLineReview(this.line, {this.checked = false});
}

/// The Confirm gate for a photographed khata page: the reason
/// Confirm is blocked, or null when the entries may be written.
/// A duplicate warning is never a block — the card shows it and
/// Confirm still writes.
String? khataPhotoNeedsReview({
  required KhataPhotoRead read,
  required List<KhataPhotoLineReview> reviews,
  required bool nameMismatchAcknowledged,
}) {
  final writable = read.writableLines;
  if (writable.isEmpty) {
    return 'Nothing readable on this page to add — retake the photo or type the entries instead.';
  }
  if (!nameMismatchAcknowledged) {
    // The caller passes true when there is no mismatch (the read
    // name is consistent or unread); false only when the read name
    // clearly differs from the ledger's person and the shopkeeper
    // has not yet said the page is still this person's.
    return 'The name on this page does not match this ledger — check it is the right page first.';
  }
  for (final review in reviews) {
    final line = review.line;
    if (!line.writable) continue;
    if (line.uncertain && !review.checked) {
      return 'Check the ? figures on the page first, then tap "Checked".';
    }
    if (line.type == 'PAYMENT') {
      if (review.channel == null) {
        return 'Pick Cash or Online for every wasool line first.';
      }
      if (review.channel == 'online' &&
          (review.onlineMethod == null ||
              review.onlineMethod!.isEmpty)) {
        return 'Pick the online method for every online wasool first.';
      }
      if (review.wasoolFor == null) {
        return 'Pick today\'s or older credit for every wasool line first.';
      }
    }
  }
  return null;
}
