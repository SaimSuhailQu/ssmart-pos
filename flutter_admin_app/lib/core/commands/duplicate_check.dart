/// Duplicate detection for typed commands (Quick Entry + vendor sheet).
///
/// Pure Dart — no Flutter dependency, so it is unit-testable. Every finder
/// compares plain record maps (the shapes Firebase stores) against the
/// entry the user just typed: same calendar day + same amount (+ method
/// for payments, direction for khata, normalised label for expenses).
///
/// A hit is a WARNING, never a rejection: the UI shows it and asks for an
/// explicit "add anyway". Records whose date cannot be parsed never match
/// (fail-open — a warning must never fire on garbage data).
library;

/// One existing record that looks like the same entry typed twice.
class DuplicateHit {
  /// 'payment' | 'bill' | 'khata' | 'expense'
  final String kind;
  final double amount;
  final DateTime date; // calendar date of the existing record
  final String? method; // payment method (payments only)
  final String? poLabel; // e.g. 'PO #18' (vendor records only)
  final String? label; // khata direction ('LOAN'/'PAYMENT') or expense label

  const DuplicateHit({
    required this.kind,
    required this.amount,
    required this.date,
    this.method,
    this.poLabel,
    this.label,
  });

  /// One-line human sentence for the confirm screen. The UI prefixes
  /// "Possible duplicate: ".
  String describe() {
    final amt = _fmt(amount);
    final when = _fmtDate(date);
    switch (kind) {
      case 'payment':
        return 'Rs $amt via ${method ?? 'Cash'} already recorded'
            '${poLabel == null ? '' : ' on $poLabel'} ($when).';
      case 'bill':
        return 'Rs $amt bill already recorded'
            '${poLabel == null ? '' : ' on $poLabel'} ($when).';
      case 'khata':
        final dir = label == 'LOAN' ? 'loan (udhaar)' : 'wasool';
        return 'Rs $amt $dir already on this khata ($when).';
      case 'expense':
        return 'Rs $amt "${label ?? 'expense'}" expense already logged ($when).';
      default:
        return 'Rs $amt entry already recorded ($when).';
    }
  }

  String _fmt(double v) =>
      v.toStringAsFixed(v.truncateToDouble() == v ? 0 : 2);

  String _fmtDate(DateTime d) =>
      '${d.day} ${_months[d.month - 1]} ${d.year}';

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
}

/// Display/canonical method for comparison: the legacy stored value
/// 'Cash (Tomorrow)' and the renamed 'Cash (Previous Day)' are the same
/// method (v2.7.28 rename), so a re-typed entry still warns as a
/// possible duplicate. Mirrors displayPaymentMethod in daily_cash.dart
/// (kept local: this file must stay dependency-free).
String _displayMethod(String method) {
  if (method.trim().toLowerCase() == 'cash (tomorrow)') {
    return 'Cash (Previous Day)';
  }
  return method;
}

/// Same-day + same-amount + same-method payment on this PO, if any.
/// [payments] are the PO's stored payment maps ('amount',
/// 'payment_method', 'timestamp').
DuplicateHit? findVendorPaymentDuplicate({
  required List<dynamic> payments,
  required double amount,
  required DateTime date,
  required String method,
  String? poLabel,
}) {
  for (final raw in payments) {
    if (raw is! Map) continue;
    final p = Map<String, dynamic>.from(raw);
    final recDate = _recordDate(p['timestamp']);
    if (recDate == null || !_sameDay(recDate, date)) continue;
    if (!_sameAmount(_asDouble(p['amount']), amount)) continue;
    final recMethod = (p['payment_method']?.toString() ?? 'Cash').trim();
    if (_displayMethod(recMethod).toLowerCase() !=
        _displayMethod(method).toLowerCase()) {
      continue;
    }
    return DuplicateHit(
      kind: 'payment',
      amount: _asDouble(p['amount']) ?? amount,
      date: recDate,
      method: _displayMethod(recMethod),
      poLabel: poLabel,
    );
  }
  return null;
}

/// Same-day + same-amount bill/delivery on this PO, if any.
/// [entries] are the PO's stored order-entry maps ('amount', 'timestamp').
DuplicateHit? findVendorBillDuplicate({
  required List<dynamic> entries,
  required double amount,
  required DateTime date,
  String? poLabel,
}) {
  for (final raw in entries) {
    if (raw is! Map) continue;
    final e = Map<String, dynamic>.from(raw);
    final recDate = _recordDate(e['timestamp']);
    if (recDate == null || !_sameDay(recDate, date)) continue;
    if (!_sameAmount(_asDouble(e['amount']), amount)) continue;
    return DuplicateHit(
      kind: 'bill',
      amount: _asDouble(e['amount']) ?? amount,
      date: recDate,
      poLabel: poLabel,
    );
  }
  return null;
}

/// Same-day + same-amount + same-direction khata entry, if any.
/// [entries] are the customer's stored khata maps ('type' LOAN/PAYMENT,
/// 'amount', 'timestamp').
DuplicateHit? findKhataDuplicate({
  required List<Map<String, dynamic>> entries,
  required double amount,
  required DateTime date,
  required String type,
}) {
  for (final e in entries) {
    final recDate = _recordDate(e['timestamp']);
    if (recDate == null || !_sameDay(recDate, date)) continue;
    if (!_sameAmount(_asDouble(e['amount']), amount)) continue;
    final recType = (e['type']?.toString() ?? '').toUpperCase();
    if (recType != type.toUpperCase()) continue;
    return DuplicateHit(
      kind: 'khata',
      amount: _asDouble(e['amount']) ?? amount,
      date: recDate,
      label: recType,
    );
  }
  return null;
}

/// Same-day + same-amount + same-label expense, if any. Labels compare
/// normalised (case, spacing and punctuation ignored) so "Electricity
/// Bill" and "electricity bill" count as the same label.
/// [expenses] are maps with 'amount', 'description', 'timestamp'.
DuplicateHit? findExpenseDuplicate({
  required List<Map<String, dynamic>> expenses,
  required double amount,
  required DateTime date,
  required String label,
}) {
  final want = _normLabel(label);
  for (final e in expenses) {
    final recDate = _recordDate(e['timestamp']);
    if (recDate == null || !_sameDay(recDate, date)) continue;
    if (!_sameAmount(_asDouble(e['amount']), amount)) continue;
    final recLabel = _normLabel(e['description']?.toString() ?? '');
    if (recLabel != want) continue;
    return DuplicateHit(
      kind: 'expense',
      amount: _asDouble(e['amount']) ?? amount,
      date: recDate,
      label: e['description']?.toString() ?? label,
    );
  }
  return null;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool _sameAmount(double? a, double b) =>
    a != null && (a - b).abs() < 0.005;

double? _asDouble(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

/// Parses a stored ISO timestamp (with 'T' or ' ' separator). Null when
/// the value is missing or unparseable — callers treat that as no match.
DateTime? _recordDate(dynamic raw) {
  if (raw == null) return null;
  final s = raw.toString().trim();
  if (s.isEmpty) return null;
  final dt = DateTime.tryParse(s.replaceAll(' ', 'T'));
  if (dt == null) return null;
  return DateTime(dt.year, dt.month, dt.day);
}

String _normLabel(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
