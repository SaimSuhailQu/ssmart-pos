/// Pure-Dart parser for the vendor bulk-import paste box. No Flutter, no
/// storage, no Firebase — unit-tested without any of those.
///
/// One pasted line is one ledger row, comma-separated, five columns:
///
///   `date, kind, amount, method, note`
///
/// * date: `YYYY-MM-DD` or `DD-MM-YYYY` only, a real calendar date, never
///   in the future (same cap as the Add Bill / Pay dialogs: today at most).
/// * kind: `bill` or `payment`, case-insensitive, nothing else.
/// * amount: digits with an optional single decimal point, no thousand
///   separators, no currency text, strictly greater than zero.
/// * method: required for payment rows, one of the six Pay-dialog values
///   (matched case-insensitively, stored canonically). Ignored for bills.
/// * note: optional, and it must not contain a comma — a sixth column is
///   a row error, because the comma is the separator.
///
/// Empty lines are ignored and CRLF line endings are tolerated. Each row
/// carries at most one error (the first validation that fails), so the
/// preview can show exactly what to fix. Nothing here writes anything:
/// the dialog previews, the user confirms, and the writes go through the
/// same FirebaseService methods as the Add Bill / Pay dialogs.
enum BulkImportKind { bill, payment }

/// One parsed pasted line. [lineNumber] is 1-based over the whole pasted
/// text (blank lines included), so an error message points at the line
/// the user sees in the text field.
class BulkImportRow {
  final int lineNumber;
  final String rawLine;

  /// The row's book date (day precision), null when the date failed to
  /// parse. A future date is an error, so [error] is set instead.
  final DateTime? date;

  final BulkImportKind? kind;

  /// Parsed amount, null when the amount failed validation.
  final double? amount;

  /// Canonical Pay-dialog method for payment rows, null for bills and
  /// for payment rows whose method failed validation.
  final String? method;

  /// Trimmed note column, '' when absent or empty.
  final String note;

  /// Human-readable validation error, null when the row is valid.
  final String? error;

  const BulkImportRow({
    required this.lineNumber,
    required this.rawLine,
    required this.date,
    required this.kind,
    required this.amount,
    required this.method,
    required this.note,
    required this.error,
  });

  bool get isValid => error == null;
  bool get isBill => kind == BulkImportKind.bill;
  bool get isPayment => kind == BulkImportKind.payment;
}

/// The six payment methods the Pay dialog offers. Matching is
/// case-insensitive; the stored value is always the canonical spelling.
/// The legacy spelling 'Cash (Tomorrow)' is still accepted and
/// canonicalised to 'Cash (Previous Day)' (v2.7.28 rename).
const List<String> bulkImportPaymentMethods = [
  'Cash',
  'Cash (Previous Day)',
  'Bank Transfer',
  'JazzCash',
  'EasyPaisa',
  'Cheque',
];

class BulkImportParseResult {
  /// Parsed non-empty lines, in pasted order.
  final List<BulkImportRow> rows;

  const BulkImportParseResult(this.rows);

  bool get hasErrors => rows.any((row) => !row.isValid);
}

/// Parse pasted bulk-import text into rows. [now] is the "today" the
/// future-date cap is judged against; it defaults to the current time
/// and exists so tests can pin the date.
BulkImportParseResult parseBulkImportText(String input, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final todayDay = DateTime(today.year, today.month, today.day);
  final rows = <BulkImportRow>[];
  final lines = input.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final rawLine = lines[i].replaceAll('\r', '');
    if (rawLine.trim().isEmpty) continue;
    rows.add(_parseLine(rawLine, i + 1, todayDay));
  }
  return BulkImportParseResult(rows);
}

BulkImportRow _parseLine(String rawLine, int lineNumber, DateTime todayDay) {
  String? error;
  DateTime? date;
  BulkImportKind? kind;
  double? amount;
  String? method;
  var note = '';

  BulkImportRow invalid(String message) => BulkImportRow(
        lineNumber: lineNumber,
        rawLine: rawLine,
        date: date,
        kind: kind,
        amount: amount,
        method: method,
        note: note,
        error: message,
      );

  final columns = rawLine.split(',').map((c) => c.trim()).toList();
  if (columns.length < 4) {
    return invalid(
      'Expected: date, kind, amount, method, note '
      '(method may be empty for a bill).',
    );
  }
  if (columns.length > 5) {
    return invalid(
      'Too many commas — use 5 columns (date, kind, amount, method, '
      'note). Notes cannot contain commas, and amounts cannot use '
      'thousand separators.',
    );
  }
  final dateText = columns[0];
  final kindText = columns[1].toLowerCase();
  final amountText = columns[2];
  final methodText = columns[3];
  note = columns.length == 5 ? columns[4] : '';

  date = _parseImportDate(dateText);
  if (date == null) {
    return invalid('Date must be YYYY-MM-DD or DD-MM-YYYY, a real date.');
  }
  if (date.isAfter(todayDay)) {
    return invalid('Date cannot be in the future.');
  }

  switch (kindText) {
    case 'bill':
      kind = BulkImportKind.bill;
    case 'payment':
      kind = BulkImportKind.payment;
    default:
      return invalid("Kind must be 'bill' or 'payment'.");
  }

  amount = _parseImportAmount(amountText);
  if (amount == null) {
    return invalid(
      'Amount must be digits with an optional decimal point '
      '(no Rs, no commas), greater than 0.',
    );
  }

  if (kind == BulkImportKind.payment) {
    if (methodText.isEmpty) {
      return invalid('Payment method is required.');
    }
    final match = bulkImportPaymentMethods.firstWhere(
      (m) => m.toLowerCase() == methodText.toLowerCase(),
      // Legacy spelling accepted, canonicalised to the new label.
      orElse: () => methodText.toLowerCase() == 'cash (tomorrow)'
          ? 'Cash (Previous Day)'
          : '',
    );
    if (match.isEmpty) {
      return invalid(
        'Method must be one of: ${bulkImportPaymentMethods.join(', ')}.',
      );
    }
    method = match;
  }
  // Bill rows ignore the method column entirely.

  return BulkImportRow(
    lineNumber: lineNumber,
    rawLine: rawLine,
    date: date,
    kind: kind,
    amount: amount,
    method: method,
    note: note,
    error: null,
  );
}

/// Strict `YYYY-MM-DD` / `DD-MM-YYYY` parsing. `DateTime` normalises
/// overflow (Feb 30 becomes Mar 2), so the round-trip check is what
/// rejects impossible dates.
DateTime? _parseImportDate(String text) {
  final iso = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
  if (iso != null) {
    final year = int.parse(iso.group(1)!);
    final month = int.parse(iso.group(2)!);
    final day = int.parse(iso.group(3)!);
    final parsed = DateTime(year, month, day);
    if (parsed.year == year && parsed.month == month && parsed.day == day) {
      return parsed;
    }
    return null;
  }
  final dmy = RegExp(r'^(\d{2})-(\d{2})-(\d{4})$').firstMatch(text);
  if (dmy != null) {
    final day = int.parse(dmy.group(1)!);
    final month = int.parse(dmy.group(2)!);
    final year = int.parse(dmy.group(3)!);
    final parsed = DateTime(year, month, day);
    if (parsed.year == year && parsed.month == month && parsed.day == day) {
      return parsed;
    }
    return null;
  }
  return null;
}

/// Strict amount: digits with an optional single decimal point. Rejects
/// signs, spaces, thousand separators, currency text, and bare points.
double? _parseImportAmount(String text) {
  if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(text)) return null;
  final value = double.tryParse(text);
  if (value == null || value <= 0) return null;
  return value;
}

/// Projected totals for the preview, from the PO's live totals and the
/// included rows only. [dueAfter] is clamped at zero exactly like
/// [PurchaseOrderModel.balanceDue] — it is never typed in, and the
/// write path recomputes the PO totals from the tables anyway.
({double billsTotal, double paymentsTotal, double dueAfter})
    bulkImportProjection({
  required double totalCost,
  required double paidAmount,
  required Iterable<BulkImportRow> includedRows,
}) {
  var billsTotal = 0.0;
  var paymentsTotal = 0.0;
  for (final row in includedRows) {
    if (!row.isValid || row.amount == null) continue;
    if (row.isBill) {
      billsTotal += row.amount!;
    } else {
      paymentsTotal += row.amount!;
    }
  }
  final dueAfter =
      (totalCost + billsTotal - paidAmount - paymentsTotal).clamp(0.0, double.infinity);
  return (
    billsTotal: billsTotal,
    paymentsTotal: paymentsTotal,
    dueAfter: dueAfter,
  );
}

/// "Possible duplicate" flag for the preview: true when [row] exactly
/// matches an existing entry (bill) or payment of the PO — same
/// calendar day, same amount, and for payments the same method
/// (case-insensitive). Bill rows ignore method. Unparseable stored
/// timestamps never match; an invalid row never matches.
bool bulkRowMatchesExisting({
  required BulkImportRow row,
  required List<dynamic> existingEntries,
  required List<dynamic> existingPayments,
}) {
  if (!row.isValid || row.date == null || row.amount == null) return false;
  final candidates = row.isBill ? existingEntries : existingPayments;
  for (final existing in candidates) {
    if (existing is! Map) continue;
    final stamp = _storedDay(existing['timestamp']);
    if (stamp == null) continue;
    if (stamp.year != row.date!.year ||
        stamp.month != row.date!.month ||
        stamp.day != row.date!.day) {
      continue;
    }
    final existingAmount = existing['amount'];
    final amount = existingAmount is num
        ? existingAmount.toDouble()
        : double.tryParse(existingAmount?.toString() ?? '');
    if (amount != row.amount) continue;
    if (row.isPayment) {
      final existingMethod =
          existing['payment_method']?.toString().trim().toLowerCase() ?? '';
      if (existingMethod != row.method!.toLowerCase()) continue;
    }
    return true;
  }
  return false;
}

/// Calendar day of a stored ISO-ish timestamp. The sheet parses the
/// same way (space to 'T'), so the preview agrees with what the PO
/// shows.
DateTime? _storedDay(dynamic timestamp) {
  if (timestamp == null) return null;
  final parsed =
      DateTime.tryParse(timestamp.toString().replaceAll(' ', 'T'));
  if (parsed == null) return null;
  return DateTime(parsed.year, parsed.month, parsed.day);
}
