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
