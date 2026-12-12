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
  /// 'payment' | 'bill' | 'khata' | 'expense' | 'sale'
  final String kind;
  final double amount;
  final DateTime date; // calendar date of the existing record
  final String? method; // payment method (payments and sales only)
  final String? poLabel; // e.g. 'PO #18' (vendor records only)
  final String? label; // khata direction ('LOAN'/'PAYMENT') or expense label

  /// Sale only (v2.7.139, step 13): what was sold, e.g. '2 × Atta'.
  final String? itemSummary;

  /// Sale only: the khata customer a credit sale was owed to, when
  /// the sale was on credit — the warning names who it was for.
  final String? party;

  const DuplicateHit({
    required this.kind,
    required this.amount,
    required this.date,
    this.method,
    this.poLabel,
    this.label,
    this.itemSummary,
    this.party,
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
      case 'sale':
        return 'Rs $amt sale of ${itemSummary ?? 'items'}'
            '${method == null ? '' : ' via $method'} already recorded'
            '${party == null ? '' : ' for $party'} ($when).';
      case 'cash':
        return 'Rs $amt cash ${label ?? 'movement'} already recorded ($when).';
      case 'closing':
        return 'A closing for $when is already on the server.';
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

/// Same-day + same-amount + same-kind + same-pool cash movement, if
/// any (v2.7.183, flush-time duplicate check for the offline outbox).
/// [movements] are maps with 'amount', 'kind', 'source_pool',
/// 'timestamp'. A deposit to Cash and a withdrawal from Cash of the
/// same amount are different movements — kind and pool both compare.
DuplicateHit? findCashMovementDuplicate({
  required List<Map<String, dynamic>> movements,
  required double amount,
  required DateTime date,
  required String kind,
  required String sourcePool,
}) {
  for (final m in movements) {
    final recDate = _recordDate(m['timestamp']);
    if (recDate == null || !_sameDay(recDate, date)) continue;
    if (!_sameAmount(_asDouble(m['amount']), amount)) continue;
    final recKind = (m['kind']?.toString() ?? '').trim().toLowerCase();
    if (recKind != kind.trim().toLowerCase()) continue;
    final recPool =
        (m['source_pool']?.toString() ?? m['pool']?.toString() ?? 'cash')
            .trim()
            .toLowerCase();
    if (recPool != sourcePool.trim().toLowerCase()) continue;
    return DuplicateHit(
      kind: 'cash',
      amount: _asDouble(m['amount']) ?? amount,
      date: recDate,
      label: '$kind · $sourcePool',
    );
  }
  return null;
}

/// A closing for the same calendar date already on the server, if
/// any (v2.7.183, flush-time duplicate check for the offline outbox).
/// [closings] are maps with 'date' ('yyyy-MM-dd') and optionally
/// 'timestamp'; [excludeKey] is the node key of the closing being
/// flushed, so a re-flush never flags its own row.
DuplicateHit? findClosingDuplicate({
  required List<Map<String, dynamic>> closings,
  required String dateKey,
  String? excludeKey,
}) {
  for (final c in closings) {
    final key = c['_nodeKey']?.toString() ??
        c['id']?.toString() ??
        c['key']?.toString() ??
        '';
    if (excludeKey != null && excludeKey.isNotEmpty && key == excludeKey) {
      continue;
    }
    final recDate = (c['date']?.toString() ?? '').trim();
    if (recDate.isEmpty) continue;
    if (recDate != dateKey) continue;
    final parsed = DateTime.tryParse('${recDate}T12:00:00');
    return DuplicateHit(
      kind: 'closing',
      amount: _asDouble(c['total']) ?? 0,
      date: parsed ?? DateTime.now(),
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

// ---------------------------------------------------------------------------
// Rolling 2-minute fingerprint check (Phase 5).
//
// LAYERING — read before touching this code:
//
// 1. v2.7.20 same-day warning (the find*Duplicate functions above):
//    DURABLE, compares the typed entry against STORED records from
//    today and gates Confirm behind an explicit "Add anyway" tick.
// 2. THIS fingerprint check: IN-MEMORY ONLY, compares against entries
//    this screen successfully wrote in the last 2 minutes. It exists
//    for the case layer 1 cannot see: the first write just landed and
//    the stored-record read has not refreshed yet, so a double-tap /
//    flaky-cellular retry of the SAME command would sail through
//    layer 1 twice. A hit is a PROMPT ("Add anyway?"), never a
//    silent drop, and never a rejection.
// 3. v2.7.36 checkout idempotency (clientTxId / sale_tx): a SEPARATE
//    path for SALE checkout only. This fingerprint is never consulted
//    on checkout and never re-gates it. Khata/expense writes have no
//    idempotency key, which is exactly why this layer exists for
//    them — and only for them.
//
// The registry lives in the entry screen's state (one instance per
// screen). An app restart empties it; layer 1 still guards the
// same-day case. Failed writes are never recorded, so a failed save
// can be retried without a spurious prompt.
// ---------------------------------------------------------------------------

/// Normalised party name for fingerprinting: case, spacing and
/// punctuation ignored, so "Jamshad  Mamu", "jamshad mamu" and
/// "Jamshad-Mamu" are the same party.
String normalizeFingerprintParty(String s) => _normLabel(s);

/// One entry-creation fingerprint: normalised party + entry type +
/// amount. For khata entries [type] must include the direction
/// ('khata:LOAN' / 'khata:PAYMENT') — a loan and a wasool of the same
/// amount to the same person are different entries. For expenses
/// [type] is 'expense' and the party is the expense label.
class EntryFingerprint {
  final String party;
  final String type;
  final double amount;

  EntryFingerprint({
    required String party,
    required this.type,
    required this.amount,
  }) : party = normalizeFingerprintParty(party);

  /// Stable key: amount to whole paisa so float dust never splits
  /// (or merges) two fingerprints of the same amount.
  String get key =>
      '$type|$party|${(amount * 100).round()}';

  @override
  bool operator ==(Object other) =>
      other is EntryFingerprint && key == other.key;

  @override
  int get hashCode => key.hashCode;
}

/// In-memory registry of recently written entry fingerprints.
/// [now] is injectable so tests can advance time deterministically.
class RecentEntryFingerprints {
  static const window = Duration(minutes: 2);

  final DateTime Function() _now;
  final Map<String, DateTime> _seen = {};

  RecentEntryFingerprints({DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// True when the same fingerprint was recorded within the window.
  /// Expired entries are pruned on every call, so the map never grows
  /// unboundedly across a long session.
  bool seenRecently(EntryFingerprint fingerprint) {
    _prune();
    final at = _seen[fingerprint.key];
    if (at == null) return false;
    return _now().difference(at) < window;
  }

  /// Record a successfully written entry. Recording the same
  /// fingerprint again refreshes its timestamp (the window runs from
  /// the latest write).
  void record(EntryFingerprint fingerprint) {
    _prune();
    _seen[fingerprint.key] = _now();
  }

  void _prune() {
    final now = _now();
    _seen.removeWhere((_, at) => now.difference(at) >= window);
  }
}
