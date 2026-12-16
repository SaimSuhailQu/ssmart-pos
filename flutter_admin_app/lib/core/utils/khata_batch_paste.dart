/// Batch khata paste (v2.7.204): paste comma-separated lines to add
/// many khata entries at once — the khata twin of the vendor
/// bulk-import paste box, with the khata photo flow's confirm
/// discipline. Pure Dart (no Flutter, no storage, no Firebase) so
/// the parser, the review state and the Confirm gate are
/// unit-tested without any of those.
///
/// One pasted line is one khata entry:
///
///   `Name, Amount`            — udhaar given (LOAN), dated today
///   `Name, -Amount`           — wasool received (PAYMENT), today
///   `Name, Amount, Date`      — dated entry (DD-MM-YYYY or
///                               YYYY-MM-DD, never in the future)
///   `Name, Amount, Date, Note`
///   `Name, Amount, Note`      — third field that is not a date is
///                               the note, dated today
///
/// Amounts are digits with an optional decimal point and an
/// optional leading minus; thousand separators are rejected by
/// line (a comma inside an amount would split the columns and
/// silently write the wrong figure). Blank lines are ignored, CRLF
/// is tolerated, and every bad line carries its line number and a
/// plain-words error — never silently dropped, never guessed.
///
/// Nothing here writes anything: the sheet previews, resolves each
/// name (alias memory + fuzzy scorer, full customers AND quick
/// ledgers), flags possible duplicates, and only on Confirm writes
/// through the existing Money-mode path
/// (FirebaseService.recordKhataTransaction, one call per line).
library;

import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/models/customer.dart';

/// One parsed pasted line. [lineNumber] is 1-based over the whole
/// pasted text (blank lines included), so an error points at the
/// line the shopkeeper sees in the text field. [amount] is signed:
/// positive = udhaar given, negative = wasool received; null when
/// the amount failed validation. [date] is the entry's book date,
/// null when omitted (the entry books today).
class KhataBatchRow {
  final int lineNumber;
  final String rawLine;

  /// The name as typed, trimmed. '' only on an error row.
  final String name;

  /// Signed amount, null when validation failed.
  final double? amount;

  /// Book date as typed (day precision), null = today.
  final DateTime? date;

  /// Trimmed note column, '' when absent.
  final String note;

  /// Plain-words validation error, null when the row is valid.
  final String? error;

  const KhataBatchRow({
    required this.lineNumber,
    required this.rawLine,
    required this.name,
    required this.amount,
    required this.date,
    required this.note,
    required this.error,
  });

  bool get isValid => error == null;

  /// Negative amount = wasool received.
  bool get isWasool => (amount ?? 0) < 0;

  /// Ledger direction for the write path.
  String get type => isWasool ? 'PAYMENT' : 'LOAN';

  double get absAmount => (amount ?? 0).abs();

  /// The day this entry belongs to: the typed date, or [today].
  DateTime bookDate(DateTime today) =>
      date ?? DateTime(today.year, today.month, today.day);

  /// True when the typed date is before [today] — the card marks
  /// these rows so a backdated batch is never a surprise.
  bool isBackdated(DateTime today) {
    final d = date;
    if (d == null) return false;
    return d.isBefore(DateTime(today.year, today.month, today.day));
  }
}

class KhataBatchParseResult {
  /// Parsed non-empty lines, in pasted order.
  final List<KhataBatchRow> rows;

  const KhataBatchParseResult(this.rows);

  bool get hasErrors => rows.any((row) => !row.isValid);

  /// Lines that failed validation, in pasted order — named on the
  /// card and in the result message, never silently dropped.
  List<KhataBatchRow> get errorRows =>
      rows.where((row) => !row.isValid).toList();
}

/// Parse pasted batch-khata text into rows. [now] is the "today"
/// the future-date cap is judged against; it defaults to the
/// current time and exists so tests can pin the date.
KhataBatchParseResult parseKhataBatchText(String input, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final todayDay = DateTime(today.year, today.month, today.day);
  final rows = <KhataBatchRow>[];
  final lines = input.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final rawLine = lines[i].replaceAll('\r', '');
    if (rawLine.trim().isEmpty) continue;
    rows.add(_parseLine(rawLine, i + 1, todayDay));
  }
  return KhataBatchParseResult(rows);
}

KhataBatchRow _parseLine(String rawLine, int lineNumber, DateTime todayDay) {
  var name = '';
  double? amount;
  DateTime? date;
  var note = '';

  KhataBatchRow invalid(String message) => KhataBatchRow(
        lineNumber: lineNumber,
        rawLine: rawLine,
        name: name,
        amount: amount,
        date: date,
        note: note,
        error: message,
      );

  final columns = rawLine.split(',').map((c) => c.trim()).toList();
  if (columns.length < 2) {
    return invalid(
      'Expected: Name, Amount — or Name, Amount, Date, Note.',
    );
  }
  if (columns.length > 4) {
    return invalid(
      'Too many commas — use Name, Amount, Date, Note. Amounts '
      'cannot use thousand separators (write 1000, not 1,000) and '
      'notes cannot contain commas.',
    );
  }
  name = columns[0];
  final amountText = columns[1];
  final third = columns.length >= 3 ? columns[2] : '';
  final fourth = columns.length == 4 ? columns[3] : '';

  if (name.isEmpty) {
    return invalid('Name is missing — start the line with the '
        'person\'s name.');
  }

  // A comma inside the amount ("Shoaib, 1,000") splits into an
  // amount column of "1" and a third column of "000" — writing
  // that as Rs. 1 with a note would be a silent wrong figure, so
  // the thousand-group shape is rejected by line instead.
  if (RegExp(r'^-?\d+$').hasMatch(amountText) &&
      RegExp(r'^\d{3}$').hasMatch(third)) {
    final joined = amountText.startsWith('-')
        ? '-${amountText.substring(1)}$third'
        : '$amountText$third';
    return invalid(
      'This looks like an amount with a comma in it '
      '($amountText,$third). Write it without the comma: $joined.',
    );
  }

  amount = _parseBatchAmount(amountText);
  if (amount == null) {
    return invalid(
      'Amount must be a number: 500 for udhaar given, -500 for '
      'wasool received. No Rs, no commas, not zero.',
    );
  }

  if (third.isNotEmpty) {
    if (_looksLikeDate(third)) {
      date = _parseBatchDate(third);
      if (date == null) {
        return invalid(
          'Date must be DD-MM-YYYY or YYYY-MM-DD, a real date.',
        );
      }
      if (date.isAfter(todayDay)) {
        return invalid('Date cannot be in the future.');
      }
      note = fourth;
    } else if (fourth.isNotEmpty) {
      // A note in the third column with more text after it: the
      // date column was skipped or the note contains a comma.
      // Either way, guessing would misfile the entry.
      return invalid(
        'Expected: Name, Amount, Date, Note — when a note follows, '
        'the third column must be the date (DD-MM-YYYY). Notes '
        'cannot contain commas.',
      );
    } else {
      // Third field is not a date: it is the note, dated today.
      note = third;
    }
  } else {
    // Empty third column ("Name, 500, , atta"): no date, note in
    // the fourth column.
    note = fourth;
  }

  return KhataBatchRow(
    lineNumber: lineNumber,
    rawLine: rawLine,
    name: name,
    amount: amount,
    date: date,
    note: note,
    error: null,
  );
}

/// Signed amount: optional minus, digits, optional single decimal
/// point, never zero. Rejects spaces inside, thousand separators
/// and currency text.
double? _parseBatchAmount(String text) {
  if (!RegExp(r'^-?\d+(\.\d+)?$').hasMatch(text)) return null;
  final value = double.tryParse(text);
  if (value == null || value == 0) return null;
  return value;
}

/// True when [text] is shaped like a date attempt (digits and
/// dashes/slashes in three groups). A date-shaped third column
/// that does not parse is a bad date named by line — it is never
/// quietly treated as a note.
bool _looksLikeDate(String text) =>
    RegExp(r'^\d{1,4}[-/]\d{1,2}[-/]\d{1,4}$').hasMatch(text);

/// `DD-MM-YYYY` or `YYYY-MM-DD` (single-digit day/month allowed —
/// unambiguous, and typed on a phone). `DateTime` normalises
/// overflow (Feb 30 becomes Mar 2), so the round-trip check is
/// what rejects impossible dates.
DateTime? _parseBatchDate(String text) {
  final ymd = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(text);
  if (ymd != null) {
    return _realDate(
      int.parse(ymd.group(1)!),
      int.parse(ymd.group(2)!),
      int.parse(ymd.group(3)!),
    );
  }
  final dmy = RegExp(r'^(\d{1,2})-(\d{1,2})-(\d{4})$').firstMatch(text);
  if (dmy != null) {
    return _realDate(
      int.parse(dmy.group(3)!),
      int.parse(dmy.group(2)!),
      int.parse(dmy.group(1)!),
    );
  }
  return null;
}

DateTime? _realDate(int year, int month, int day) {
  final parsed = DateTime(year, month, day);
  if (parsed.year == year && parsed.month == month && parsed.day == day) {
    return parsed;
  }
  return null;
}

/// Where one batch row stands after a Confirm attempt. A retry
/// re-attempts only rows that are not [landed], with the same
/// entry key, so an added line can never be written twice.
enum KhataBatchRowOutcome { notAttempted, landed, pending, failed }

/// One row's review state on the confirm card: who the typed name
/// resolves to (or the picks when it does not), whether the row is
/// included, and its duplicate warning. Mirrors the khata photo
/// flow's group review, one row at a time.
class KhataBatchRowReview {
  final KhataBatchRow row;

  /// The customer (full record or quick ledger) this row writes
  /// to. Null while unresolved — Confirm stays blocked for an
  /// included row until the shopkeeper picks a person or starts a
  /// quick khata. Never guessed.
  CustomerModel? customer;

  /// One-tap picks when the name could not be resolved clearly.
  List<CustomerModel> candidates;

  /// True when the shopkeeper picked this person by hand — on
  /// Confirm the typed name is recorded as an alias for that
  /// person, so next time it resolves automatically. An auto-match
  /// never records.
  bool personChangedByHand;

  /// True when the shopkeeper chose "new quick khata" for the
  /// typed name: [customer] is then the synthetic quick-ledger row
  /// and the write stamps `quick_name`, creating no customer
  /// record.
  bool createQuick;

  /// Whether the row writes on Confirm. Error rows start excluded
  /// (shown, named, never written); a possible-duplicate row
  /// starts INCLUDED — the shopkeeper removes it by hand if it is
  /// the same entry twice, it is never auto-skipped.
  bool included;

  /// Duplicate warning against the person's ledger (same customer,
  /// same entry date, same amount and direction), or against an
  /// earlier line of this same paste. A warning never blocks
  /// Confirm.
  DuplicateHit? duplicate;

  /// True when [duplicate] is an earlier line of this paste rather
  /// than an entry already in the ledger.
  bool duplicateInBatch;

  /// Idempotency key, minted once on the first Confirm and reused
  /// by every retry.
  String? entryKey;

  KhataBatchRowOutcome outcome;
  String? failureReason;

  KhataBatchRowReview(this.row)
      : candidates = const [],
        personChangedByHand = false,
        createQuick = false,
        included = row.isValid,
        duplicateInBatch = false,
        outcome = KhataBatchRowOutcome.notAttempted;

  bool get resolved => customer != null;

  /// Ledger key the row writes to. For a new quick khata this is
  /// the deterministic quick key for the typed name.
  String get ledgerKey =>
      customer?.dbKey ?? QuickKhata.keyForName(row.name);

  /// Display name of the ledger the row writes to.
  String get ledgerName =>
      customer?.name ?? QuickKhata.normalizeName(row.name);

  /// Signed balance effect of the row: udhaar adds to what the
  /// person owes, wasool subtracts.
  double get balanceDelta => row.amount ?? 0;
}

/// The Confirm gate for a batch paste: the reason Confirm is
/// blocked, or null when the included rows may be written. A
/// duplicate warning is never a block — the card shows it and the
/// shopkeeper keeps or removes the row. Error rows never block
/// either: they are shown and named, and simply do not write (the
/// vendor bulk-import discipline). Wasool rows demand the
/// Cash/Online and today's/older picks before Confirm — never a
/// silent Cash, never a silent 'older'; an all-udhaar batch needs
/// no selector.
String? khataBatchNeedsReview({
  required List<KhataBatchRowReview> reviews,
  required bool peopleReady,
  required String? wasoolChannel,
  required String? wasoolOnlineMethod,
  required String? wasoolFor,
}) {
  if (!peopleReady) {
    return 'Matching names and loading ledgers…';
  }
  final included = reviews
      .where((r) => r.included && r.row.isValid)
      .toList();
  if (included.isEmpty) {
    return reviews.isEmpty
        ? 'Paste at least one line first, then tap Preview.'
        : 'Nothing to add — every line is removed or has an error. '
            'Fix the lines and tap Preview again.';
  }
  for (final review in included) {
    if (!review.resolved) {
      return 'Pick who "${review.row.name}" is first — or start a '
          'quick khata for them.';
    }
  }
  final hasWasool = included.any((r) => r.row.isWasool);
  if (hasWasool) {
    if (wasoolChannel == null) {
      return 'Pick Cash or Online for the wasool lines first.';
    }
    if (wasoolChannel == 'online' &&
        (wasoolOnlineMethod == null || wasoolOnlineMethod.isEmpty)) {
      return 'Pick the online method for the wasool lines first.';
    }
    if (wasoolFor == null) {
      return 'Pick today\'s or older credit for the wasool lines '
          'first.';
    }
  }
  return null;
}

/// Batch totals over the included valid rows, for the confirm
/// card: total udhaar out, total wasool in, entry count and how
/// many distinct people the batch touches.
({double udhaarTotal, double wasoolTotal, int entryCount, int peopleCount})
    khataBatchTotals(List<KhataBatchRowReview> reviews) {
  var udhaar = 0.0;
  var wasool = 0.0;
  var entries = 0;
  final people = <String>{};
  for (final review in reviews) {
    if (!review.included || !review.row.isValid) continue;
    entries++;
    people.add(review.ledgerKey);
    if (review.row.isWasool) {
      wasool += review.row.absAmount;
    } else {
      udhaar += review.row.absAmount;
    }
  }
  return (
    udhaarTotal: udhaar,
    wasoolTotal: wasool,
    entryCount: entries,
    peopleCount: people.length,
  );
}

/// True when [review] repeats an earlier included row of the same
/// paste: same ledger, same entry date, same amount and direction.
/// The later line is flagged "Possible duplicate" for the
/// shopkeeper's call — pasting the same line twice warns, it is
/// never auto-skipped, and a genuine repeat stays saveable.
/// [today] anchors rows with no typed date.
bool khataBatchRepeatsEarlierLine({
  required List<KhataBatchRowReview> reviews,
  required int index,
  required DateTime today,
}) {
  final review = reviews[index];
  if (!review.included || !review.row.isValid || !review.resolved) {
    return false;
  }
  final bookDate = review.row.bookDate(today);
  for (var i = 0; i < index; i++) {
    final earlier = reviews[i];
    if (!earlier.included || !earlier.row.isValid || !earlier.resolved) {
      continue;
    }
    if (earlier.ledgerKey != review.ledgerKey) continue;
    if (earlier.row.type != review.row.type) continue;
    if ((earlier.row.absAmount - review.row.absAmount).abs() >= 0.005) {
      continue;
    }
    final earlierDate = earlier.row.bookDate(today);
    if (earlierDate.year == bookDate.year &&
        earlierDate.month == bookDate.month &&
        earlierDate.day == bookDate.day) {
      return true;
    }
  }
  return false;
}
