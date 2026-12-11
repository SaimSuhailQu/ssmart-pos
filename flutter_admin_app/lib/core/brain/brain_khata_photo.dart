/// Khata photo (v2.7.155): the shopkeeper photographs a person's
/// paper khata page and the brain reads the udhaar written on it —
/// through a confirm card, nothing written until Confirm.
///
/// v2.7.161 adds multi-person pages + AI name matching: a page can
/// carry several people's khata (one heading per person), so the
/// vision returns groups — one per person — and the card groups the
/// entries under each person, each group to its own ledger. Names as
/// written ("mamu", "Shoaib", "chachu") are matched app-side,
/// deterministically: alias memory first (seeded + learned), then
/// the same fuzzy scorer as the bill photo and the word-based sale.
/// The vision model returns names VERBATIM; matching never guesses
/// a person — an unknown name asks the shopkeeper to pick, and that
/// pick is recorded as the alias for next time.
///
/// Design, stated plainly:
/// 1. Pipeline — photo -> vision model -> structured JSON -> this
///    module's pure parse -> confirm card (the review sheet's group
///    state) -> Confirm -> the EXISTING Money-mode khata write path
///    ([FirebaseService.recordKhataTransaction], one call per line).
///    No second write path. The photo is taken from the customer
///    detail sheet (person known) or from the khata list (no person
///    known — every group is matched or picked on the card).
/// 2. Vision — Gemini gemini-3.6-flash first (inline image data),
///    NVIDIA NIM fallback (OpenAI-style image_url). Both ask for
///    STRICT JSON with a "certain"/"unsure" confidence on every
///    field, and both are told never to guess a figure, a date, or
///    a person. Handwriting is harder than print, so the card marks
///    every unsure figure with "?" and Confirm stays blocked until
///    the shopkeeper taps "Checked" on each one.
/// 3. Fields read — per person: the name as written on the page,
///    then entries: date, amount, type (loan = udhaar given,
///    payment = wasool received — a paper page carries both, read
///    both), note/item words when legible. A line whose amount
///    cannot be read is named on the card as not added — never
///    guessed, never silently dropped. A line whose date cannot be
///    read books today and is marked unsure, never silently
///    backdated. A line whose type cannot be read is not added at
///    all — its direction is unknown.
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
/// 6. Duplicates — each writable line is checked against ITS OWN
///    person's ledger with [findKhataDuplicate] on its own book date
///    (same day + same amount + same direction + same customer). A
///    hit is a WARNING on the line, never a rejection: photographing
///    the same page twice warns on every line, and Confirm still
///    writes — a genuine repeat must always be saveable.
/// 7. It never moves money, writes an entry or messages anyone
///    before Confirm — it only reads a photo and proposes entries.
///    A photo udhaar lands in the ledger (the balance), not in the
///    day's Total Sale — the same as a typed Money-mode LOAN today.
library;

import 'dart:convert';

import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/models/customer.dart';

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

/// One person as written on a paper khata page, with that person's
/// entries. [personName] is VERBATIM as written — a nickname, a
/// first name, a relationship word ("mamu", "chachu") — and is
/// matched to a customer by [resolveKhataPhotoPerson], never by the
/// vision model. Empty when the page gave no readable name: the
/// group then belongs to the ledger the photo was taken from (the
/// detail sheet), or asks on the card (the list screen).
class KhataPhotoPersonGroup {
  final String personName;
  final bool personUncertain;
  final List<KhataPhotoLine> lines;

  const KhataPhotoPersonGroup({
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

  /// True when any writable line was read unsure, or the name was.
  bool get uncertain =>
      writableLines.any((line) => line.uncertain) || personUncertain;

  double get loanTotal => writableLines
      .where((line) => line.type == 'LOAN')
      .fold<double>(0, (sum, line) => sum + (line.amount ?? 0));

  double get paymentTotal => writableLines
      .where((line) => line.type == 'PAYMENT')
      .fold<double>(0, (sum, line) => sum + (line.amount ?? 0));
}

/// What the vision read returned, after the pure parse: one group
/// per person on the page. A one-person page has exactly one group,
/// and behaves exactly as the v2.7.155 single-person read did — the
/// compatibility getters below are that read.
class KhataPhotoRead {
  final List<KhataPhotoPersonGroup> groups;

  const KhataPhotoRead({required this.groups});

  /// A single-person read, for the old JSON shape and for tests.
  factory KhataPhotoRead.single({
    required String personName,
    required bool personUncertain,
    required List<KhataPhotoLine> lines,
  }) =>
      KhataPhotoRead(groups: [
        KhataPhotoPersonGroup(
          personName: personName,
          personUncertain: personUncertain,
          lines: lines,
        ),
      ]);

  /// The page's person, for the one-person case: the first group's
  /// name, or '' when the page gave no name at all.
  String get personName => groups.isEmpty ? '' : groups.first.personName;

  bool get personUncertain =>
      groups.isEmpty ? true : groups.first.personUncertain;

  /// Every line on the page, all groups flattened, in page order.
  List<KhataPhotoLine> get lines =>
      [for (final group in groups) ...group.lines];

  /// Lines that may be written (readable amount, known direction).
  List<KhataPhotoLine> get writableLines =>
      [for (final group in groups) ...group.writableLines];

  /// Lines named on the card as not added (no readable amount, or
  /// no known direction).
  List<KhataPhotoLine> get unreadLines =>
      [for (final group in groups) ...group.unreadLines];

  /// True when any writable line was read unsure, or any name was.
  bool get uncertain => groups.any((group) => group.uncertain);

  double get loanTotal =>
      groups.fold<double>(0, (sum, group) => sum + group.loanTotal);

  double get paymentTotal =>
      groups.fold<double>(0, (sum, group) => sum + group.paymentTotal);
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

/// Parse the vision JSON object into a [KhataPhotoRead]. Two shapes
/// are accepted, because a page can carry one person or several:
/// - Multi-person: {"people":[{"person":"...","personConfidence":
///   "certain|unsure","entries":[...]}, ...]} — one group per
///   person, in page order. A group with no lines at all is skipped
///   (nothing to add, nothing to show).
/// - Single-person (the v2.7.155 shape): {"person":"...",
///   "personConfidence":"...","entries":[...]} — one group.
/// Tolerant of numbers as strings; strict about guessing — a field
/// the model did not mark "certain" is uncertain, a number that does
/// not parse is null, a type that does not parse is null (the line
/// is then not added), and a missing date books today as unsure.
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

  List<KhataPhotoLine> parseLines(Object? rawEntries) {
    final entries = rawEntries as List? ?? const [];
    final lines = <KhataPhotoLine>[];
    for (final raw in entries) {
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
    return lines;
  }

  final people = json['people'] as List?;
  if (people != null && people.isNotEmpty) {
    final groups = <KhataPhotoPersonGroup>[];
    for (final raw in people) {
      if (raw is! Map<String, dynamic>) continue;
      final lines = parseLines(raw['entries']);
      if (lines.isEmpty) continue;
      groups.add(KhataPhotoPersonGroup(
        personName: (raw['person'] as String?)?.trim() ?? '',
        personUncertain:
            ((raw['person'] as String?)?.trim() ?? '').isEmpty ||
                !certain(raw['personConfidence']),
        lines: lines,
      ));
    }
    if (groups.isNotEmpty) return KhataPhotoRead(groups: groups);
    // "people" was present but carried nothing at all — fall
    // through to the single empty group below, so the card says
    // plainly that nothing was readable.
  }

  // Single-person shape (v2.7.155), or an empty page.
  final personName = (json['person'] as String?)?.trim() ?? '';
  return KhataPhotoRead.single(
    personName: personName,
    personUncertain:
        personName.isEmpty || !certain(json['personConfidence']),
    lines: parseLines(json['entries']),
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

/// What the name matcher found for one written name: the customer
/// it resolved to, or the best picks when it could not resolve.
/// [customer] is null exactly when the name is unresolved — the card
/// then asks the shopkeeper to pick, and never guesses.
class KhataPhotoPersonMatch {
  final CustomerModel? customer;

  /// Best fuzzy candidates (score >= 0.55, best first, at most 3)
  /// when the name could not be resolved clearly — the card shows
  /// them as one-tap picks. Empty when nothing scored at all.
  final List<CustomerModel> candidates;

  const KhataPhotoPersonMatch({
    this.customer,
    this.candidates = const [],
  });

  bool get resolved => customer != null;

  /// True when candidates exist but no clear winner — the card shows
  /// the picks instead of guessing.
  bool get ambiguous => customer == null && candidates.isNotEmpty;
}

class _ScoredCustomer {
  final CustomerModel customer;
  final double score;
  const _ScoredCustomer(this.customer, this.score);
}

/// Customers ranked by the fuzzy scorer for [normalizedName],
/// best first, keeping only scores >= 0.55 (the bar the bill photo
/// and the word-based sale use).
List<_ScoredCustomer> _rankedCustomers(
  String normalizedName,
  List<CustomerModel> customers,
) {
  final scored = <_ScoredCustomer>[
    for (final c in customers)
      _ScoredCustomer(
        c,
        CommandParser.scoreNameMatch(normalizedName, c.name),
      ),
  ].where((s) => s.score >= 0.55).toList();
  scored.sort((a, b) => b.score.compareTo(a.score));
  return scored;
}

/// Resolve a name as written on a paper khata page to a khata
/// customer — app-side, deterministic, never a guess. The order:
/// 1. Alias memory first: [aliases] maps a normalised written name
///    to the canonical name the shopkeeper picked before — seeded
///    ("mamu" -> "Jamshad Mamu") and learned (a pick on the card
///    is recorded, so next time it resolves automatically). The
///    canonical name is then fuzzy-matched, so a renamed customer
///    still resolves; a canonical name that matches nothing falls
///    through to step 2 instead of failing.
/// 2. The fuzzy scorer on the written name (exact 1.0, substring
///    0.85, blend; bar 0.55, clear at 0.75+ with no rival within
///    0.10 — the same bar as the bill photo). "Shoaib" resolves to
///    Shoaib Ries by substring; two close rivals stay ambiguous.
/// 3. Unknown: no alias, nothing at bar — unresolved, candidates
///    empty. "Chachu" has no record anywhere, so it lands here
///    until the shopkeeper picks the person once; that pick is then
///    the alias for next time. Never guess a person.
KhataPhotoPersonMatch resolveKhataPhotoPerson({
  required String writtenName,
  required Map<String, String> aliases,
  required List<CustomerModel> customers,
}) {
  final written = CommandParser.normalizeName(writtenName);
  if (written.isEmpty) return const KhataPhotoPersonMatch();

  // Alias keys are normalised on the fly: the store keys them by its
  // own normal form, the matcher by the scorer's — single-word
  // aliases agree, multi-word ones must not depend on that.
  final byKey = <String, String>{
    for (final e in aliases.entries)
      CommandParser.normalizeName(e.key): e.value,
  };
  final aliased = byKey[written];
  if (aliased != null && aliased.trim().isNotEmpty) {
    final ranked = _rankedCustomers(
      CommandParser.normalizeName(aliased),
      customers,
    );
    if (ranked.isNotEmpty && ranked.first.score >= 0.75) {
      return KhataPhotoPersonMatch(customer: ranked.first.customer);
    }
    // The canonical name matches nobody now (customer renamed or
    // deleted) — fall through to the written name instead of
    // failing outright.
  }

  final ranked = _rankedCustomers(written, customers);
  if (ranked.isEmpty) return const KhataPhotoPersonMatch();
  final best = ranked.first;
  final rival = ranked.length > 1 ? ranked[1] : null;
  if (best.score >= 0.75 &&
      (rival == null || best.score - rival.score >= 0.10)) {
    return KhataPhotoPersonMatch(customer: best.customer);
  }
  return KhataPhotoPersonMatch(
    candidates: [for (final s in ranked.take(3)) s.customer],
  );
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

  /// Duplicate warning against the ledger, if any (computed when the
  /// card opens). A warning never blocks Confirm.
  DuplicateHit? duplicate;

  KhataPhotoLineReview(this.line, {this.checked = false});
}

/// One group's review state on the confirm card: the person the
/// group resolves to (or the picks when it does not), the line
/// reviews, and the ledger the group's lines are checked and
/// written against — loaded once the person is known.
class KhataPhotoGroupReview {
  final KhataPhotoPersonGroup group;

  /// The customer this group's entries go to. Null while unresolved
  /// — Confirm stays blocked for the group until the shopkeeper
  /// picks. Set by the matcher at open time, or by hand on the card.
  CustomerModel? customer;

  /// One-tap picks when the name could not be resolved clearly.
  List<CustomerModel> candidates;

  /// True when the shopkeeper picked this person by hand (a pick
  /// from the candidates, or the person picker) — on Confirm the
  /// written name is recorded as an alias for that person, so next
  /// time it resolves automatically. An auto-match never records.
  bool personChangedByHand;

  final List<KhataPhotoLineReview> lineReviews;

  /// The person's ledger maps, for the duplicate check; loaded once
  /// the person is known. Empty until loaded.
  List<Map<String, dynamic>> ledgerEntries;

  /// The person's balance, computed from [ledgerEntries] (the single
  /// source of truth) — the running balance the writes chain from.
  double balance;

  /// True once this group's ledger has loaded (or the group has no
  /// writable lines and needs none).
  bool ledgerLoaded;

  KhataPhotoGroupReview({
    required this.group,
    this.customer,
    this.candidates = const [],
    this.personChangedByHand = false,
  })  : lineReviews = [
          for (final line in group.lines) KhataPhotoLineReview(line),
        ],
        ledgerEntries = const [],
        balance = 0,
        ledgerLoaded = group.writableLines.isEmpty;

  /// Writable line reviews in this group.
  List<KhataPhotoLineReview> get writableReviews =>
      lineReviews.where((r) => r.line.writable).toList();

  /// New balance after this group's writable lines land.
  double get newBalance =>
      balance + group.loanTotal - group.paymentTotal;
}

/// The line-level checks shared by the single-person gate and the
/// group gate: unsure figures checked, wasool channel and age
/// picked. A duplicate warning is never a block.
String? _lineReviewsNeedReview(List<KhataPhotoLineReview> reviews) {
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
  return _lineReviewsNeedReview(reviews);
}

/// The Confirm gate for a multi-person photographed page: the
/// reason Confirm is blocked, or null when the entries may be
/// written. Only groups with writable lines gate: a group with
/// nothing writable needs no person and no ledger. [ledgersReady]
/// is false while names are still being matched and ledgers loaded
/// — Confirm waits for that, it never writes against a ledger it
/// has not seen.
String? khataPhotoGroupsNeedReview({
  required List<KhataPhotoGroupReview> groups,
  required bool ledgersReady,
}) {
  if (!ledgersReady) {
    return 'Matching names and loading ledgers…';
  }
  var anyWritable = false;
  for (final group in groups) {
    final writable = group.writableReviews;
    if (writable.isEmpty) continue;
    anyWritable = true;
    if (group.customer == null) {
      final written = group.group.personName.trim();
      return written.isEmpty
          ? 'Pick the person for each group first.'
          : 'Pick who "$written" is first.';
    }
    if (!group.ledgerLoaded) {
      return 'Loading ${group.customer!.name}\u2019s ledger…';
    }
    final linesBlocked = _lineReviewsNeedReview(group.lineReviews);
    if (linesBlocked != null) return linesBlocked;
  }
  if (!anyWritable) {
    return 'Nothing readable on this page to add — retake the photo or type the entries instead.';
  }
  return null;
}
