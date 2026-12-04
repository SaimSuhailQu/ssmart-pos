/// Pure khata-ledger math, shared by every site that derives a customer
/// balance from entries. There used to be three copies of this loop (the
/// balance cache, the post-write recompute, and ad-hoc callers); they drifted
/// once already, so this is now the single implementation.
///
/// Ledger semantics: a LOAN entry adds to what the customer owes; any other
/// type (PAYMENT) subtracts. Unknown/missing types default to LOAN, matching
/// the historical behavior. Amounts may be nums or numeric strings.
///
/// This returns the RAW sum (negative = customer overpaid / shop owes them).
/// Display clamping (negative shown as 0 for the shop-wide udhaar total) is
/// a presentation rule applied by callers, not part of the math.
///
/// [deletedKeys] are the `deleted_khata_entries` tombstone keys for this
/// customer (raw node keys, `sync_id`s and `id`s). Entries matching any of
/// them are skipped here, so a tombstoned entry resurrected by a stale
/// device push never re-enters a recomputed balance. Callers that read
/// the ledger through [FirebaseService.getCustomerKhataStream] already
/// get tombstone-filtered entries and pass nothing.
double khataBalanceFromEntries(dynamic entries, {Set<String>? deletedKeys}) {
  double balance = 0.0;

  bool isDeleted(String? rawKey, Map e) {
    if (deletedKeys == null || deletedKeys.isEmpty) return false;
    if (rawKey != null && deletedKeys.contains(rawKey)) return true;
    for (final field in const ['sync_id', 'id', 'key', 'raw_key']) {
      final v = e[field]?.toString();
      if (v != null && v.isNotEmpty && deletedKeys.contains(v)) return true;
    }
    return false;
  }

  void processEntry(Map e, {String? rawKey}) {
    if (isDeleted(rawKey, e)) return;
    final eType = e['type']?.toString().toUpperCase() ?? 'LOAN';
    final double eAmt = (e['amount'] is num)
        ? (e['amount'] as num).toDouble()
        : (double.tryParse(e['amount']?.toString() ?? '0') ?? 0.0);
    balance += (eType == 'LOAN' ? eAmt : -eAmt);
  }

  if (entries is Map) {
    entries.forEach((k, e) {
      if (e is Map) processEntry(e, rawKey: k.toString());
    });
  } else if (entries is List) {
    for (final e in entries) {
      if (e is Map) processEntry(Map<dynamic, dynamic>.from(e));
    }
  }
  return balance;
}

/// True when [phone] looks like a real dialable number, not a placeholder.
/// Mirrors the desktop guard in `src/core/customerSync.ts`
/// (`isRealCustomerPhone`) exactly, so both platforms agree on what
/// counts as a placeholder: strip non-digits, strip leading zeros, then
/// require at least 7 significant digits of which at least 3 are non-zero.
/// Placeholders are a short code ("0", "0300") or a trunk prefix followed
/// by zeros ("0300000000"). Use this for WARNINGS and send-gates only —
/// never to block creating a customer.
bool isRealCustomerPhone(String? phone) {
  if (phone == null || phone.isEmpty) return false;
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  final significant = digits.replaceFirst(RegExp(r'^0+'), '');
  if (significant.length < 7) return false;
  final nonZero = significant.replaceAll('0', '').length;
  return nonZero >= 3;
}

/// True when [method] is a khata-credit method: the sale must land in a
/// customer's ledger, so it needs a picked customer. Shared by the
/// checkout gate and the ledger write in FirebaseService — one
/// predicate, so the two can never disagree about what counts as Khata.
bool isKhataPaymentMethod(String method) {
  final m = method.toLowerCase();
  return m.contains('khata') || m.contains('udhaar') || m.contains('loan');
}

/// When a khata entry was RECORDED (the 30-minute edit lock runs from
/// here), as opposed to the day it belongs to. Backdated entries
/// (v2.7.34) carry the picked entry date in `timestamp` — the day the
/// entry counts on — so the lock must not read `timestamp` or a
/// backdated entry is instantly uneditable.
///
/// Sources, in order:
/// 1. `created_at`: written by the phone on every new entry since
///    v2.7.34 (recording moment, ISO string).
/// 2. The creation epoch embedded in the entry key: phone-written keys
///    are `khata_<epochMs>_<random>` (Money entries) or
///    `khata_sale_<saleId>_<epochMs>` (sale-linked entries). This
///    survives a desktop round-trip: the desktop push reconstructs
///    entries from SQLite columns and drops `created_at`, but it
///    preserves `sync_id` verbatim, so the key still carries the
///    recording moment.
/// 3. `timestamp` (legacy entries and desktop-created rows, whose
///    keys carry no epoch).
///
/// Returns null when nothing parses. Callers fall back to the entry
/// date, which is the pre-v2.7.34 behavior.
DateTime? khataEntryRecordedAt(Map entry, {String? entryKey}) {
  DateTime? parseStamp(dynamic raw) {
    if (raw == null) return null;
    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return null;
    return parsed.isUtc ? parsed.toLocal() : parsed;
  }

  final created = parseStamp(entry['created_at']);
  if (created != null) return created;

  // Key-embedded creation epoch. Plausibility guard: 12–14 digits
  // landing between 2020-01-01 and tomorrow, so small desktop ids
  // (`khata_12`) and random suffixes can never pass as a time.
  final key = entry['sync_id']?.toString() ??
      entry['id']?.toString() ??
      entry['key']?.toString() ??
      entryKey ??
      '';
  final segments = key.split('_');
  String? epochText;
  if (segments.length >= 3 &&
      segments[0] == 'khata' &&
      segments[1] == 'sale') {
    epochText = segments.last;
  } else if (segments.length >= 3 && segments[0] == 'khata') {
    epochText = segments[1];
  }
  if (epochText != null && RegExp(r'^\d{12,14}$').hasMatch(epochText)) {
    final ms = int.tryParse(epochText);
    if (ms != null) {
      final fromKey = DateTime.fromMillisecondsSinceEpoch(ms);
      final lower = DateTime(2020);
      final upper = DateTime.now().add(const Duration(days: 1));
      if (fromKey.isAfter(lower) && fromKey.isBefore(upper)) {
        return fromKey;
      }
    }
  }

  return parseStamp(entry['timestamp']);
}

/// Validation for a GENERAL (non-catalog) line in the Khata Entry
/// dialog's Items mode (v2.7.34): a free-form name + quantity + rate
/// with no catalog product behind it. Returns the user-facing error,
/// or null when the line is valid. Catalog lines keep their own
/// stock-cap rules; this validator never touches stock.
String? validateGeneralKhataLine({
  required String name,
  required int quantity,
  required double rate,
}) {
  if (name.trim().isEmpty) return 'Enter an item name';
  if (quantity <= 0) return 'Quantity must be more than 0';
  if (rate < 0) return 'Rate cannot be negative';
  return null;
}
