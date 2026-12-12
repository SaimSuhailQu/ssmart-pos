/// Pure khata-ledger math, shared by every site that derives a customer
/// balance from entries. There used to be three copies of this loop (the
/// balance cache, the post-write recompute, and ad-hoc callers); they drifted
/// once already, so this is now the single implementation.

import 'dart:math';

import 'package:ssmart_pos_admin/models/sale.dart';

/// Fresh Money-mode entry key: `khata_<epochMs>_<random>`. The recording
/// moment rides in the key (see [khataEntryRecordedAt]), and the key is
/// the idempotency token for a retried save: a retry reuses the same key,
/// so a first attempt that landed but never confirmed cannot double-write.
String newKhataEntryKey() =>
    'khata_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}';
///
/// Whether any stored customer balance disagrees with its ledger
/// balance by at least [epsilon] (v2.7.166: the startup repair gate).
/// [stored] maps customer key → stored `balance` field; [ledger]
/// maps customer key → ledger-computed balance, where a missing key
/// reads as 0 — a stored balance with no ledger is drift. Pure, so
/// the gate decision is unit-testable without Firebase.
///
/// Deliberate asymmetry, documented: the gate compares against the
/// DISPLAY-clamped ledger cache, while the repair itself compares
/// against the raw ledger sum — so a stored negative balance against
/// a zero-or-negative ledger can read as drift (false positive: the
/// repair runs, as before, and finds nothing) or, when stored is
/// exactly 0 against a negative ledger, as clean (false negative —
/// display-neutral, since both show 0, and the next save recomputes
/// from the ledger). The gate can only ever skip a repair run that
/// would have found nothing, or delay one by a launch when a pending
/// local write makes the SDK view agree while the server disagrees;
/// it can never authorise a wrong write — the repair itself is
/// unchanged and still decides from server truth.
bool khataStoredBalancesDrifted({
  required Map<String, double> stored,
  required Map<String, double> ledger,
  double epsilon = 0.01,
}) {
  for (final entry in stored.entries) {
    final ledgerBalance = ledger[entry.key] ?? 0.0;
    if ((entry.value - ledgerBalance).abs() >= epsilon) return true;
  }
  return false;
}

/// Ledger semantics: a literal LOAN entry adds to what the customer owes;
/// any other type value (PAYMENT or anything else present) subtracts.
/// A MISSING type reads as LOAN. Amounts may be nums or numeric strings.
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

/// Sale id behind a sale-linked khata entry: the `khata_sale_` key
/// embeds it (`khata_sale_<saleId>_<epochMs>`), falling back to the
/// 'Khata Bill #<saleId>' method marker. Null for Money entries.
String? saleIdFromKhataSaleKey(String entryKey, String? method) {
  const prefix = 'khata_sale_';
  if (entryKey.toLowerCase().startsWith(prefix)) {
    final rest = entryKey.substring(prefix.length);
    final sep = rest.lastIndexOf('_');
    if (sep > 0) return rest.substring(0, sep);
  }
  final m = method ?? '';
  const marker = 'Khata Bill #';
  final at = m.indexOf(marker);
  if (at >= 0) {
    final id = m.substring(at + marker.length).trim();
    if (id.isNotEmpty) return id;
  }
  return null;
}

/// Refusal message when [amount] cannot be linked to [sale], or null
/// when the link may proceed. Pure, so the guard is unit-testable
/// without Firebase.
///
/// The amount is validated against the sale as corroborated by its own
/// data ([Sale.corroboratedTotal]): the stored total, the items sum and
/// the payments sum. A link is refused only when the amount exceeds
/// EVERY corroborating figure — the stored total alone must never
/// refuse a link, because an SDK re-read can return a zero/stale total
/// for a sale the server holds in full (2026-12-12: Bablo's Rs. 2,310
/// bill, sale 1797090829616, was refused as "a bill of Rs. 0" while
/// its items and payments both summed to 2,310). A non-positive amount
/// is always refused; a missing sale is the caller's refusal, not
/// this helper's — pass only a sale that was found.
String? linkAmountRefusal(Sale sale, double amount) {
  if (amount <= 0) {
    return 'Nothing to link: the bill amount must be more than Rs. 0.';
  }
  final billTotal = sale.corroboratedTotal;
  if (amount > billTotal + 0.005) {
    return 'Cannot link Rs. ${amount.toStringAsFixed(0)} to a bill of '
        'Rs. ${billTotal.toStringAsFixed(0)}.';
  }
  return null;
}

/// True when a customer's ledger snapshot already holds a sale-linked
/// entry for [saleId]: an entry key starting with
/// `khata_sale_<saleId>_` or the 'Khata Bill #<saleId>' method
/// marker. A second entry for one sale would double the debt, so
/// guards fail closed on any match. Pure, so the guard is
/// unit-testable without Firebase. (Moved here from FirebaseService
/// in v2.7.197: the service, the link repair and the tests all read
/// the same matcher — one implementation, not three copies.)
bool hasSaleLinkedEntry(dynamic entries, String saleId) {
  if (entries is! Map) return false;
  final keyPrefix = 'khata_sale_${saleId}_'.toLowerCase();
  final marker = 'khata bill #$saleId';
  for (final entry in entries.entries) {
    final key = entry.key?.toString().toLowerCase() ?? '';
    if (key.startsWith(keyPrefix)) return true;
    final value = entry.value;
    if (value is Map) {
      final method = value['payment_method']?.toString().toLowerCase() ?? '';
      if (method == marker) return true;
    }
  }
  return false;
}

/// The key of the sale-linked entry for [saleId] in a ledger
/// snapshot, if any — the same match as [hasSaleLinkedEntry]. The
/// retry guard needs the key, not just a boolean: the server check
/// verifies that exact node, and a re-write re-issues set() on it
/// (idempotent) instead of minting a fresh key, which would risk a
/// second row for the same sale when the queued first write later
/// flushes.
String? linkedSaleEntryKey(dynamic entries, String saleId) {
  if (entries is! Map) return null;
  final keyPrefix = 'khata_sale_${saleId}_'.toLowerCase();
  final marker = 'khata bill #$saleId';
  for (final entry in entries.entries) {
    final key = entry.key?.toString() ?? '';
    if (key.toLowerCase().startsWith(keyPrefix)) return key;
    final value = entry.value;
    if (value is Map) {
      final method = value['payment_method']?.toString().toLowerCase() ?? '';
      if (method == marker) return key;
    }
  }
  return null;
}

/// True when a ledger snapshot holds the entry named by [key] — by raw
/// node key, or by the `sync_id`/`id` field inside an entry row.
bool ledgerContainsEntry(dynamic entries, String key) {
  if (entries is! Map) return false;
  for (final entry in entries.entries) {
    if (entry.key?.toString() == key) return true;
    final value = entry.value;
    if (value is Map) {
      if (value['sync_id']?.toString() == key) return true;
      if (value['id']?.toString() == key) return true;
    }
  }
  return false;
}

/// Balance from a ledger snapshot that may be missing the entry just
/// written ([mustContainKey]). When the entry is absent, its known
/// contribution ([knownEntryDelta], +amount for a LOAN, −amount for a
/// PAYMENT) is added instead of persisting a balance that pretends the
/// entry does not exist; the result never drops below [floor] (the
/// optimistic balance) — except when the entry IS present.
///
/// The floor guards the stale-read case: when the entry just written is
/// missing from the read, the balance must not drop below the optimistic
/// figure. But when the read CONTAINS the entry, the ledger figure is
/// authoritative: the floor comes from the caller's balance, which may
/// itself be drifted (2026-12-11: a stored 31,770 against a true ledger
/// 27,020 would have clamped the true figure upward), so it must not
/// apply. With no entry named at all the legacy floor still applies
/// (v2.7.141 test pins it); no production caller passes a floor without
/// naming the entry — every floor in the app rides with mustContainKey.
double guardedKhataBalance(
  dynamic entries, {
  Set<String>? deletedKeys,
  String? mustContainKey,
  double? knownEntryDelta,
  double? floor,
}) {
  var calc = khataBalanceFromEntries(entries, deletedKeys: deletedKeys);
  final entryMissing = mustContainKey != null &&
      knownEntryDelta != null &&
      !ledgerContainsEntry(entries, mustContainKey);
  if (entryMissing) {
    calc += knownEntryDelta!;
  }
  if (floor != null &&
      (mustContainKey == null || entryMissing) &&
      calc < floor) {
    return floor;
  }
  return calc;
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

/// Khata aging (Phase 5): days since a customer's last PAYMENT
/// (wasool) entry, shown as bands on non-zero balances only.
///
/// RULE (reported, not guessed): the clock runs from the latest
/// PAYMENT entry on the ledger. A balance with NO payment entry at
/// all shows NO badge — never a wrong one computed from a loan date
/// or from "today". Backdated/future payment dates clamp to today
/// (0 days), never negative.
///
/// Bands: under 7 days is fresh (no badge); 7–14 days is '7d+';
/// 15–29 days is '15d+'; 30+ days is '30d+' and OVERDUE. The overdue
/// filter shows overdue rows only, longest-waiting first.
enum KhataAgingBand { none, sevenDays, fifteenDays, thirtyDays }

/// Badge label for a band, or null when no badge shows.
String? khataAgingBadgeLabel(KhataAgingBand band) => switch (band) {
      KhataAgingBand.sevenDays => '7d+',
      KhataAgingBand.fifteenDays => '15d+',
      KhataAgingBand.thirtyDays => '30d+',
      KhataAgingBand.none => null,
    };

/// Whole days from [lastPaymentDate] to [now], date-only (local).
/// Null when there is no payment date; negative spans clamp to 0.
int? daysSinceLastKhataPayment({
  required DateTime? lastPaymentDate,
  required DateTime now,
}) {
  if (lastPaymentDate == null) return null;
  final from = DateTime(
    lastPaymentDate.year,
    lastPaymentDate.month,
    lastPaymentDate.day,
  );
  final to = DateTime(now.year, now.month, now.day);
  final days = to.difference(from).inDays;
  return days < 0 ? 0 : days;
}

/// Aging band for one customer. Zero/credit balances never age —
/// there is nothing overdue to chase.
KhataAgingBand khataAgingBand({
  required double balance,
  required DateTime? lastPaymentDate,
  required DateTime now,
}) {
  if (balance <= 0) return KhataAgingBand.none;
  final days = daysSinceLastKhataPayment(
    lastPaymentDate: lastPaymentDate,
    now: now,
  );
  if (days == null) return KhataAgingBand.none;
  if (days >= 30) return KhataAgingBand.thirtyDays;
  if (days >= 15) return KhataAgingBand.fifteenDays;
  if (days >= 7) return KhataAgingBand.sevenDays;
  return KhataAgingBand.none;
}

/// Overdue = non-zero balance whose last payment is 30+ days ago
/// (or which has no payment date at all? NO — no payment date means
/// no badge and not overdue: the rule above says no badge rather
/// than a wrong one, and overdue follows the same rule).
bool isKhataOverdue({
  required double balance,
  required DateTime? lastPaymentDate,
  required DateTime now,
}) =>
    khataAgingBand(
      balance: balance,
      lastPaymentDate: lastPaymentDate,
      now: now,
    ) ==
    KhataAgingBand.thirtyDays;

/// Latest PAYMENT timestamp across ledger [entries] (maps with
/// 'type' and 'timestamp', the stored khata shapes). LOAN entries
/// never move the clock. Unparseable timestamps are skipped; null
/// when no usable PAYMENT timestamp exists.
DateTime? lastKhataPaymentDate(Iterable<Map<String, dynamic>> entries) {
  DateTime? latest;
  for (final e in entries) {
    final type = (e['type']?.toString() ?? '').toUpperCase();
    if (type != 'PAYMENT') continue;
    final raw = e['timestamp']?.toString().trim() ?? '';
    if (raw.isEmpty) continue;
    final parsed = DateTime.tryParse(raw.replaceAll(' ', 'T'));
    if (parsed == null) continue;
    final local = parsed.isUtc ? parsed.toLocal() : parsed;
    if (latest == null || local.isAfter(latest)) latest = local;
  }
  return latest;
}

/// Ledger totals for the WhatsApp balance breakdown: total Udhaar
/// (LOAN) and total Wasool (PAYMENT) over [entries], the same two
/// figures the statement PDF prints. Amounts may be nums or numeric
/// strings; a missing type reads as LOAN (see khataBalanceFromEntries).
({double totalUdhaar, double totalWasool}) khataLedgerTotals(
  Iterable<Map<String, dynamic>> entries,
) {
  var udhaar = 0.0;
  var wasool = 0.0;
  for (final e in entries) {
    final type = (e['type']?.toString() ?? 'LOAN').toUpperCase();
    final amt = (e['amount'] is num)
        ? (e['amount'] as num).toDouble()
        : (double.tryParse(e['amount']?.toString() ?? '0') ?? 0.0);
    if (type == 'LOAN') {
      udhaar += amt;
    } else {
      wasool += amt;
    }
  }
  return (totalUdhaar: udhaar, totalWasool: wasool);
}

/// Overdue-only view of [rows]: keeps rows whose band is 30d+,
/// longest-waiting first (most days since last payment), ties broken
/// by larger balance, then name. [lastPaymentByKey] maps each row's
/// key to its last PAYMENT date (null = no payment date = not
/// overdue). Rows are [T] with [balanceOf]/[keyOf]/[nameOf] accessors
/// so the helper stays UI-free; callers pass their own row type.
List<T> overdueKhataRowsFirst<T>({
  required List<T> rows,
  required Map<String, DateTime?> lastPaymentByKey,
  required String Function(T) keyOf,
  required double Function(T) balanceOf,
  required String Function(T) nameOf,
  required DateTime now,
}) {
  final scored = <(T, int, double)>[];
  for (final row in rows) {
    final band = khataAgingBand(
      balance: balanceOf(row),
      lastPaymentDate: lastPaymentByKey[keyOf(row)],
      now: now,
    );
    if (band != KhataAgingBand.thirtyDays) continue;
    final days = daysSinceLastKhataPayment(
          lastPaymentDate: lastPaymentByKey[keyOf(row)],
          now: now,
        ) ??
        0;
    scored.add((row, days, balanceOf(row)));
  }
  scored.sort((a, b) {
    final byDays = b.$2.compareTo(a.$2);
    if (byDays != 0) return byDays;
    final byBalance = b.$3.compareTo(a.$3);
    if (byBalance != 0) return byBalance;
    return nameOf(a.$1).compareTo(nameOf(b.$1));
  });
  return scored.map((e) => e.$1).toList();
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
