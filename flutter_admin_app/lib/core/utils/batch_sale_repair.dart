/// Batch-paste udhaar counting in the day's sale (v2.7.208).
///
/// Until .207 a batch-paste udhaar line wrote only a khata ledger
/// entry ('Khata (Udhaar)', notes 'Batch khata paste…'), so the
/// goods never entered the sale figure — the shopkeeper's
/// 2026-12-17 screenshot showed Today Rs. 910 while his pasted
/// 17 Dec batch udhaar of Rs. 3,130 was absent. From .208 the
/// paste sheet's "Count in sale" toggle (default on) also creates
/// a khata bill per udhaar line, and a one-time repair creates
/// those bills for batch entries already pasted, so he does not
/// have to enter them again.
///
/// Pure Dart: candidate detection and the deterministic ids are
/// unit-tested without Firebase. The write itself lives in
/// FirebaseService.recordBatchKhataUdhaarBill.
library;

import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';

/// Notes marker every batch-paste ledger entry carries (v2.7.204):
/// 'Batch khata paste' or 'Batch khata paste: <note>'.
const String kBatchKhataPasteNotesMarker = 'Batch khata paste';

/// Deterministic checkout-attempt id for the khata bill belonging
/// to one batch line / one already-pasted batch entry, keyed by
/// the ledger entry key. The sale_tx claim on this id is what
/// makes creating the bill idempotent: a retry, a re-run of the
/// repair, or a flush after an offline queue all resolve to the
/// one sale the first attempt claimed — never a second bill for
/// the same entry, never a double count in the sale.
String batchSaleClientTxId(String entryKey) => 'batch-sale:$entryKey';

/// True when [entry] is a batch-paste udhaar entry that has no
/// sale bill yet: a LOAN written by the paste sheet (notes
/// marker, 'Khata (Udhaar)' goods-on-credit method) that is not
/// sale-linked (no `khata_sale_` key, no sale id, no
/// 'Khata Bill #…' marker). Wasool lines, cash loans, photo-flow
/// entries and checkout legs never match — the repair must never
/// guess at entries it cannot prove came from the paste.
bool isUnbilledBatchPasteUdhaar(KhataCashEntry entry) {
  if (entry.isPayment) return false;
  if (entry.amount <= 0.005) return false;
  if (entry.paymentMethod.trim() != 'Khata (Udhaar)') return false;
  final notes = entry.notes.trim();
  if (notes != kBatchKhataPasteNotesMarker &&
      !notes.startsWith('$kBatchKhataPasteNotesMarker:')) {
    return false;
  }
  if (entry.key.trim().toLowerCase().startsWith('khata_sale_')) {
    return false;
  }
  final saleId = entry.saleId;
  if (saleId != null &&
      saleId.toString().isNotEmpty &&
      saleId.toString() != '0') {
    return false;
  }
  return true;
}

/// One already-pasted batch udhaar entry still missing its khata
/// bill, with the display name resolved for the confirm list.
class BatchSaleRepairCandidate {
  final KhataCashEntry entry;
  final String customerName;

  const BatchSaleRepairCandidate({
    required this.entry,
    required this.customerName,
  });

  double get amount => entry.amount;
  String get entryKey => entry.key;
  String get customerId => entry.customerId;
}

/// The repair work list: every unbilled batch-paste udhaar entry
/// whose deterministic bill does not exist yet. An entry whose
/// bill already landed (a sale carrying its
/// [batchSaleClientTxId]) is done and never listed again, so
/// re-running the repair is a no-op. Sorted oldest first, so the
/// confirm list reads in book order. [namesByCustomerId] resolves
/// display names; a quick ledger's own `quick_name` wins, and an
/// unknown ledger is labelled plainly, never guessed.
List<BatchSaleRepairCandidate> findBatchSaleRepairCandidates({
  required List<KhataCashEntry> entries,
  required List<Sale> sales,
  Map<String, String> namesByCustomerId = const {},
}) {
  final billedTxIds = <String>{
    for (final sale in sales)
      if (sale.clientTxId != null && sale.clientTxId!.isNotEmpty)
        sale.clientTxId!,
  };
  final candidates = <BatchSaleRepairCandidate>[];
  for (final entry in entries) {
    if (!isUnbilledBatchPasteUdhaar(entry)) continue;
    if (billedTxIds.contains(batchSaleClientTxId(entry.key))) continue;
    final name = entry.quickName.trim().isNotEmpty
        ? entry.quickName.trim()
        : (namesByCustomerId[entry.customerId]?.trim() ?? '');
    candidates.add(BatchSaleRepairCandidate(
      entry: entry,
      customerName: name.isEmpty ? 'Unnamed' : name,
    ));
  }
  candidates.sort((a, b) {
    final byTime = a.entry.timestamp.compareTo(b.entry.timestamp);
    return byTime != 0 ? byTime : a.entryKey.compareTo(b.entryKey);
  });
  return candidates;
}

/// Total sale the repair would add, grouped by book day
/// ('yyyy-MM-dd' → amount), for the confirm card's plain-words
/// summary ("17 Dec +Rs. 3,130"). Days come from the entry
/// timestamps — the bill carries the entry's own timestamp, so
/// each amount lands on its entry date, backdated days included.
Map<String, double> batchSaleRepairTotalsByDay(
  List<BatchSaleRepairCandidate> candidates,
) {
  final totals = <String, double>{};
  for (final candidate in candidates) {
    final parsed = DateTime.tryParse(candidate.entry.timestamp);
    if (parsed == null) continue;
    final local = parsed.isUtc ? parsed.toLocal() : parsed;
    final day = '${local.year.toString().padLeft(4, '0')}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
    totals[day] = (totals[day] ?? 0) + candidate.amount;
  }
  return totals;
}
