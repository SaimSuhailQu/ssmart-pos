/// Bill photo (v2.7.133, step 10 of the deep-AI program): the
/// shopkeeper photographs a vendor bill and the brain enters it as a
/// purchase order — through the understood-entry card, nothing
/// written until Confirm.
///
/// Design, stated plainly:
/// 1. Pipeline — photo -> vision model -> structured JSON -> this
///    module's pure parse -> vendor match -> [ParsedCommand]
///    (action vendorOrder) -> the understood-entry card -> Confirm
///    -> the EXISTING vendorOrder write path in the shared executor
///    ([executeParsedCommand] -> [FirebaseService.saveVendorPurchaseOrder]).
///    No second write path. A photographed bill accumulates into
///    the vendor's open purchase order when one exists, exactly as
///    a typed "order 5000 to Falak" does — that is the service's
///    unified-PO behaviour, not new here.
/// 2. Vision — Gemini gemini-3.6-flash first (inline image data),
///    NVIDIA NIM fallback (OpenAI-style image_url). Both ask for
///    STRICT JSON with a "certain"/"unsure" confidence on every
///    field, and both are told never to guess a figure. The NVIDIA
///    vision call is implemented but NOT verified on the device yet
///    — the key lives in the user's Settings, so it can only be
///    proven by photographing a bill on his phone; a failure there
///    shows the real error, never a silent zero.
/// 3. Fields read — vendor name, bill date, lines (item, quantity,
///    line total), and the bill's own total. A line whose amount
///    cannot be read keeps a null amount and is named on the card
///    as not added — never guessed, never silently dropped. A field
///    the model did not mark "certain" is uncertain.
/// 4. Total reconciliation — the lines are added up and shown next
///    to the bill's own total. A difference over Rs. 1 is flagged
///    on the card, never silently adjusted; the total written is
///    the bill's READ total. When the bill shows no total, the
///    total is the lines added up and the card says so.
/// 5. Vendor match — the same scorer as the typed paths
///    ([CommandParser.scoreNameMatch], bar 0.55). Clear when the
///    best is at least 0.75 and no rival is within 0.10; ambiguous
///    otherwise, and the card shows the picks. No match at all
///    leaves the read name for the shopkeeper to confirm as a new
///    vendor — never guessed into the wrong vendor.
/// 6. Offline — the photo is kept in the Ask sheet while it is
///    open, and the read can be retried from the kept bytes when
///    the connection is back. No key saved refuses plainly.
/// 7. It never moves money, writes an entry, places an order or
///    messages a vendor before Confirm — it only reads a photo and
///    proposes the entry.
library;

import 'dart:convert';

import 'package:ssmart_pos_admin/core/commands/command_parser.dart';

/// Money to the paisa (v2.7.122): the same rounding the sale path
/// uses, so the card, the purchase order and the stock lines agree.
double _round2(double v) => double.parse(v.toStringAsFixed(2));

/// What the vision read returned, after the pure parse. [total] is
/// the bill's own total when it was read; when it was not read,
/// [total] is the lines added up and [totalFromLines] is true.
/// [totalMismatch] is true when the lines add to something else
/// than the bill's total by more than a rupee — shown on the card,
/// never silently adjusted. [uncertain] is true when any field was
/// read unsure.
class BillPhotoRead {
  final String vendorName;
  final bool vendorUncertain;
  final DateTime? billDate;
  final List<BillPhotoLine> lines;
  final double? total;
  final bool totalUncertain;
  final bool totalFromLines;

  const BillPhotoRead({
    required this.vendorName,
    required this.vendorUncertain,
    this.billDate,
    required this.lines,
    this.total,
    required this.totalUncertain,
    required this.totalFromLines,
  });

  /// The lines added up (lines whose amount could not be read
  /// count as nothing — they are named separately, never guessed).
  double get linesTotal => lines.fold<double>(
      0, (sum, line) => sum + (line.amount ?? 0));

  /// True when the bill's own total and the lines disagree by more
  /// than a rupee. False when the total came from the lines — it
  /// agrees by construction.
  bool get totalMismatch {
    if (total == null || totalFromLines) return false;
    return (total! - linesTotal).abs() > 1;
  }

  /// True when any field was read unsure.
  bool get uncertain =>
      vendorUncertain ||
      totalUncertain ||
      lines.any((line) => line.uncertain);

  /// Lines whose amount could not be read — named on the card as
  /// not added, so the shopkeeper adds them by hand.
  List<BillPhotoLine> get unreadLines =>
      lines.where((line) => line.amount == null).toList();
}

/// Parse a vision reply's text into a [BillPhotoRead]. The model
/// may wrap the JSON in ```json fences; the object is extracted
/// between the first '{' and the last '}'. Null when the reply
/// carries no JSON object at all — the caller treats that as a bad
/// reply from the provider, never as an empty bill.
BillPhotoRead? parseBillPhotoText(String raw) {
  final start = raw.indexOf('{');
  final end = raw.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final decoded = jsonDecode(raw.substring(start, end + 1));
    if (decoded is! Map<String, dynamic>) return null;
    return parseBillPhotoJson(decoded);
  } catch (_) {
    return null;
  }
}

/// Parse the vision JSON object into a [BillPhotoRead]. Tolerant
/// of numbers as strings; strict about guessing — a field the
/// model did not mark "certain" is uncertain, a number that does
/// not parse is null, and a missing total falls back to the lines
/// added up with [BillPhotoRead.totalFromLines] set.
BillPhotoRead parseBillPhotoJson(Map<String, dynamic> json) {
  bool certain(Object? confidence) =>
      (confidence as String?)?.toLowerCase().trim() == 'certain';

  double? asDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.replaceAll(',', '').trim());
    return null;
  }

  int asQuantity(Object? value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 1;
    return 1;
  }

  DateTime? asDate(Object? value) {
    final s = (value as String?)?.trim();
    if (s == null || s.isEmpty) return null;
    // yyyy-MM-dd first, then dd-MM-yyyy / dd/MM/yyyy.
    final ymd = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})$').firstMatch(s);
    if (ymd != null) {
      final d = DateTime.tryParse(s);
      return d == null ? null : DateTime(d.year, d.month, d.day);
    }
    final dmy = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$').firstMatch(s);
    if (dmy != null) {
      final day = int.parse(dmy.group(1)!);
      final month = int.parse(dmy.group(2)!);
      final year = int.parse(dmy.group(3)!);
      final d = DateTime.tryParse(
          '$year-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}');
      return d == null ? null : DateTime(d.year, d.month, d.day);
    }
    return null;
  }

  final vendorName = (json['vendor'] as String?)?.trim() ?? '';
  final rawLines = json['lines'] as List? ?? const [];
  final lines = <BillPhotoLine>[];
  for (final raw in rawLines) {
    if (raw is! Map) continue;
    final name = (raw['name'] as String?)?.trim() ?? '';
    if (name.isEmpty) continue;
    final amount = asDouble(raw['amount']);
    final lineCertain = certain(raw['confidence']);
    lines.add(BillPhotoLine(
      name: name,
      quantity: asQuantity(raw['quantity']),
      amount: amount,
      // A line with no readable amount is unsure by definition —
      // the card must name it, not silently write a zero.
      uncertain: !lineCertain || amount == null,
    ));
  }

  final readTotal = asDouble(json['total']);
  final totalCertain = certain(json['totalConfidence']);
  final linesTotal =
      lines.fold<double>(0, (sum, line) => sum + (line.amount ?? 0));
  final totalFromLines = readTotal == null;
  // No total read and no line amount read means nothing was read
  // at all — the total stays null, never a silent zero, so the
  // card blocks Confirm instead of writing a Rs. 0 order.
  final hasLineAmount = lines.any((line) => line.amount != null);
  return BillPhotoRead(
    vendorName: vendorName,
    vendorUncertain: vendorName.isEmpty || !certain(json['vendorConfidence']),
    billDate: asDate(json['date']),
    lines: lines,
    total: readTotal ?? (hasLineAmount ? linesTotal : null),
    totalUncertain: totalFromLines || !totalCertain,
    totalFromLines: totalFromLines,
  );
}

/// How a read vendor name matched the vendor list.
class BillVendorMatch {
  /// The clear match, or null when the name is ambiguous or
  /// matches nothing — the card then asks, never guesses.
  final NameEntry? vendor;

  /// Close matches to pick from, when ambiguous. Empty when the
  /// vendor matched clearly or not at all.
  final List<NameEntry> candidates;

  const BillVendorMatch({this.vendor, this.candidates = const []});

  bool get ambiguous => vendor == null && candidates.isNotEmpty;
  bool get noMatch => vendor == null && candidates.isEmpty;
}

/// Match a read vendor name against the vendor list, with the same
/// scorer and the same ambiguity rule as the word-based sale
/// (v2.7.122): clear when the best is at least 0.75 and no rival
/// is within 0.10; ambiguous when a rival is within 0.10 or the
/// best is below 0.75; no match when nothing scores 0.55.
BillVendorMatch matchBillVendor(String vendorName, List<NameEntry> vendors) {
  if (vendorName.trim().isEmpty || vendors.isEmpty) {
    return const BillVendorMatch();
  }
  final scored = <(NameEntry, double)>[];
  for (final vendor in vendors) {
    final score = CommandParser.scoreNameMatch(vendorName, vendor.name);
    if (score >= 0.55) scored.add((vendor, score));
  }
  if (scored.isEmpty) return const BillVendorMatch();
  scored.sort((a, b) => b.$2.compareTo(a.$2));
  final best = scored.first;
  final rivals = scored
      .skip(1)
      .where((entry) => (best.$2 - entry.$2) <= 0.10)
      .map((entry) => entry.$1)
      .toList();
  if (best.$2 < 0.75 || rivals.isNotEmpty) {
    return BillVendorMatch(candidates: [best.$1, ...rivals]);
  }
  return BillVendorMatch(vendor: best.$1);
}

/// Turn a read bill into the understood entry the card confirms.
/// [photoDataUrl] is the base64 data URL of the photo, stored on
/// the purchase order as its bill photo. [confident] is true when
/// the bill has a total — the vendor question is enforced by the
/// card and by the executor's guard, not by confidence, so an
/// ambiguous vendor still reaches the card for picking.
ParsedCommand billPhotoToParsedCommand(
  BillPhotoRead read,
  List<NameEntry> vendors, {
  required String photoDataUrl,
}) {
  final match = matchBillVendor(read.vendorName, vendors);
  final total = read.total;
  final totalRs = total == null
      ? 'Rs. ?'
      : 'Rs. ${total.toStringAsFixed(total == total.truncateToDouble() ? 0 : 2)}';
  final vendorLabel = match.vendor?.name ??
      (read.vendorName.isEmpty ? 'the vendor' : read.vendorName);
  return ParsedCommand(
    action: CommandAction.vendorOrder,
    entityName: read.vendorName.isEmpty ? null : read.vendorName,
    entityId: match.vendor?.id,
    amount: total,
    preview:
        'Add a bill of $totalRs from $vendorLabel — ${read.lines.length} lines from the photo.',
    confident: total != null,
    entryDate: read.billDate,
    // Minted once per photo read (v2.7.159): the card carries this
    // id across Confirm taps, so a retried Confirm reuses it and
    // the merge path can tell it from a new bill.
    billEntryId: DateTime.now().millisecondsSinceEpoch,
    billLines: read.lines,
    billVendorCandidates: match.candidates,
    billUncertain: read.uncertain,
    billTotalFromLines: read.totalFromLines,
    billPhotoDataUrl: photoDataUrl,
  );
}

/// The Confirm gate for a photographed bill (v2.7.133): the reason
/// Confirm is blocked, or null when the entry may be written.
/// The card shows this reason; the executor's guard is the last
/// line of defence behind it. A total mismatch is a warning, not
/// a block — the bill's read total is written, and the card names
/// the disagreement.
String? billPhotoNeedsReview(ParsedCommand entry, {required bool checked}) {
  if (entry.billLines.isEmpty) return null;
  if (entry.amount == null) {
    return 'The bill total could not be read — retake the photo or type the bill instead.';
  }
  if (entry.entityName == null || entry.entityName!.isEmpty) {
    return 'The vendor could not be read from the photo — retake it or type the bill instead.';
  }
  if (entry.entityId == null && !entry.billVendorIsNew) {
    return 'Pick which vendor this bill is from first.';
  }
  if (entry.billUncertain && !checked) {
    return 'Check the ? figures on the bill first, then tap "Checked".';
  }
  return null;
}

/// Map the read lines to the purchase-order items the service
/// stores (the same keys the vendor details sheet renders:
/// product_name, qty, cost_price). Lines whose amount could not
/// be read are skipped here — the card names them as not added,
/// so nothing is silently written as a zero.
List<Map<String, dynamic>> billLinesToPoItems(List<BillPhotoLine> lines) {
  final items = <Map<String, dynamic>>[];
  for (final line in lines) {
    if (line.amount == null) continue;
    items.add({
      'product_name': line.name,
      'qty': line.quantity,
      'cost_price': _round2(line.amount! / line.quantity),
    });
  }
  return items;
}
