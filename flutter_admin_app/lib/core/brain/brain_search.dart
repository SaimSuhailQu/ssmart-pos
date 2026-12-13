/// The brain's search by words (v2.7.137, step 12 of the deep-AI
/// program, eighth item of the extended program): find any record
/// from words — "find the Lays bill from last week", "find
/// Jamshad's payments", "find the 5000 sale on Tuesday", "where is
/// the Falak order?"
///
/// Design — stated plainly:
///
/// 1. Records searched: sales, khata entries (loans and wasool),
///    vendor orders and vendor payments, expenses, cash movements
///    (owner draws and transfers), and drawer corrections — the
///    records the owner actually looks for. Every list is one the
///    dashboard already holds (sales from the dashboard sales
///    stream, the rest from the dashboard inputs); the search never
///    fetches, so it never disagrees with the screen. One known
///    limit, stated here: the dashboard sales stream covers the
///    full history until the sales-`ts` backfill lands, and the
///    last 7 days after it — a sale older than the stream cannot
///    be found, and the answer never claims it was searched.
/// 2. The question is parsed, never guessed: a search verb
///    (find / search / where is / show me / look for), an amount
///    word (a number — "5000"), a date word (last week, this
///    month, last month, yesterday, today, or a weekday — the
///    most recent day with that name), a record-type word (sale,
///    bill, wasool, udhaar, khata, payment, order, vendor,
///    expense, payout, correction, transfer), a method word
///    (cash / online), and the name words that are left. A
///    question with no search verb is not a search — the caller
///    falls through to the other intents — and a search verb with
///    nothing left to search for is not a search either.
/// 3. A record matches only when EVERY filter the question named
///    passes: the amount is exact, the day is in the named
///    window, the method matches when one was named, and a name
///    word scores at or above the bar (0.55, the same bar the
///    reports use) against the record's names — the same scorer
///    the sale branch matches customers with
///    ([CommandParser.scoreNameMatch]), so one matcher never
///    drifts from another. A number longer than 7 digits is an
///    id, not an amount — a PO id or a sale id — and matches by
///    substring, because the shared scorer strips digits and
///    could never match an id. A record whose day cannot be read
///    is never matched when a date was named. A search naming a
///    person never returns another person's records: the name
///    filter is a hard gate, not a ranking.
/// 4. Results are most recent first, at most 5. Each carries the
///    kind, the title, the date and the amount, and where it
///    opens: a sale opens the Transactions screen filtered to
///    that sale's id, a khata entry opens the customer's ledger
///    filtered to their name, a vendor order or payment opens
///    the Vendors screen filtered to that order's id, and an
///    expense, movement or correction opens Daily Cash on that
///    day. The filter is the record itself, never a guess — a
///    tap lands on the record, never a dead list.
/// 5. No match says so plainly — never an invented record, never
///    a zero quoted as a fact. It never moves money, writes an
///    entry or deletes anything — it only finds.
library;

import 'package:ssmart_pos_admin/core/brain/brain_reports.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/utils/cost_guard.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

String _rs(double v) => AppDateUtils.formatCurrency(v);

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _fmtDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// A name word matches a record's name at this score or above —
/// the same bar the reports use for a vendor name.
const double brainSearchMatchBar = 0.55;

/// Most results in one answer — most recent first.
const int brainSearchMaxResults = 5;

/// A number longer than this many digits is an id (a PO id, a sale
/// id), not an amount — a shop amount never runs that long.
const int _maxAmountDigits = 7;

/// The kinds of record a search can return. A khata loan and a
/// wasool are different kinds — "find Jamshad's payments" must
/// never return his loans — and a vendor payment is its own row,
/// separate from its order.
enum BrainSearchKind {
  sale,
  khataLoan,
  khataPayment,
  vendorOrder,
  vendorPayment,
  expense,
  movementPayout,
  movementTransfer,
  correction,
}

/// Where a result opens: the record's own screen, filtered to the
/// record itself.
enum BrainSearchTargetKind {
  /// The Transactions screen, filtered to the sale's id.
  sale,

  /// The khata screen, filtered to the customer's name — the
  /// ledger is one tap away, the existing pre-filter precedent.
  khata,

  /// The Vendors screen, filtered to the order's id.
  vendorOrder,

  /// Daily Cash on the record's day.
  dailyCash,
}

/// Where a search result opens.
class BrainSearchTarget {
  final BrainSearchTargetKind kind;

  /// The search text the target screen opens filtered to — a sale
  /// id, a customer name, an order id. Empty for a Daily Cash
  /// target, which opens on [day] instead.
  final String searchText;

  /// The day Daily Cash opens on, for a dailyCash target.
  final DateTime? day;

  const BrainSearchTarget({
    required this.kind,
    this.searchText = '',
    this.day,
  });
}

/// One found record: the kind, the title, the date and the amount,
/// and where it opens. The title names the record — the item, the
/// person, the vendor — and the detail carries the date, the
/// amount and the method, so the shopkeeper can tell it from its
/// neighbours before tapping.
class BrainSearchResult {
  final BrainSearchKind kind;
  final String title;
  final String detail;
  final BrainSearchTarget target;

  const BrainSearchResult({
    required this.kind,
    required this.title,
    required this.detail,
    required this.target,
  });

  /// The kind in plain words, for the row's chip.
  String get kindLabel {
    switch (kind) {
      case BrainSearchKind.sale:
        return 'Sale';
      case BrainSearchKind.khataLoan:
        return 'Udhaar';
      case BrainSearchKind.khataPayment:
        return 'Wasool';
      case BrainSearchKind.vendorOrder:
        return 'Vendor bill';
      case BrainSearchKind.vendorPayment:
        return 'Vendor payment';
      case BrainSearchKind.expense:
        return 'Expense';
      case BrainSearchKind.movementPayout:
        return 'Payout';
      case BrainSearchKind.movementTransfer:
        return 'Transfer';
      case BrainSearchKind.correction:
        return 'Correction';
    }
  }
}

/// Everything the search needs: today, and the record lists the
/// dashboard already holds. The caller passes what it has — a
/// search over an empty list finds nothing in it, which is what
/// the data it has says.
class BrainSearchInput {
  final DateTime day;
  final List<Sale> sales;
  final List<KhataCashEntry> khata;
  final Map<String, String> customerNames;
  final List<PurchaseOrderModel> orders;
  final List<ExpenseModel> expenses;
  final List<CashMovement> movements;
  final List<DailyCashAdjustment> adjustments;

  const BrainSearchInput({
    required this.day,
    this.sales = const [],
    this.khata = const [],
    this.customerNames = const {},
    this.orders = const [],
    this.expenses = const [],
    this.movements = const [],
    this.adjustments = const [],
  });
}

/// A parsed search question: the name words, the amount, the date
/// window, the method, and which kinds of record to look in.
/// Null from [brainSearchParse] means "not a search question" —
/// the caller falls through to the other intents.
class BrainSearchQuery {
  /// The name words, as the shopkeeper said them.
  final List<String> nameTerms;

  /// The amount word, when the question named one.
  final double? amount;

  /// The date window, when the question named one.
  final DateTime? start;
  final DateTime? end;

  /// What the date word said, in plain words — "last week",
  /// "Tuesday" — for the answer.
  final String? windowLabel;

  /// 'cash' or 'online', when the question named a method.
  final String? method;

  /// Which kinds of record to look in. Empty means all kinds.
  final Set<BrainSearchKind> kinds;

  const BrainSearchQuery({
    this.nameTerms = const [],
    this.amount,
    this.start,
    this.end,
    this.windowLabel,
    this.method,
    this.kinds = const {},
  });

  bool get hasDate => start != null && end != null;

  /// What the question asked for, in plain words, for the
  /// no-match answer — never an invented record.
  String get description {
    final parts = <String>[];
    if (nameTerms.isNotEmpty) parts.add(nameTerms.join(' '));
    if (amount != null) parts.add(_rs(amount!));
    if (windowLabel != null) parts.add(windowLabel!);
    if (parts.isEmpty) {
      if (kinds.length == 1) {
        switch (kinds.first) {
          case BrainSearchKind.sale:
            return 'any sale';
          case BrainSearchKind.khataLoan:
            return 'any udhaar';
          case BrainSearchKind.khataPayment:
            return 'any wasool';
          case BrainSearchKind.vendorOrder:
            return 'any vendor bill';
          case BrainSearchKind.vendorPayment:
            return 'any vendor payment';
          case BrainSearchKind.expense:
            return 'any expense';
          case BrainSearchKind.movementPayout:
            return 'any payout';
          case BrainSearchKind.movementTransfer:
            return 'any transfer';
          case BrainSearchKind.correction:
            return 'any correction';
        }
      }
      return 'anything';
    }
    return parts.join(' ');
  }
}

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool _isDigits(String s) => RegExp(r'^\d+$').hasMatch(s);

/// The search verbs. A question is a search when it carries one —
/// and only then; "how much did I sell last week?" has none, so
/// it stays a report.
const _searchVerbs = [
  'find',
  'search',
  'where is',
  "where's",
  'show me',
  'look for',
  'dhoondo',
  'dhoondho',
];

/// Words that carry no search meaning — stripped before the terms
/// are read. 'rs' is a filler too: the amount is read off the
/// number itself.
const _fillerWords = {
  'find',
  'search',
  'where',
  'is',
  'show',
  'me',
  'look',
  'for',
  'from',
  'of',
  'on',
  'in',
  'at',
  'with',
  'by',
  'to',
  'and',
  'the',
  'a',
  'an',
  'my',
  'please',
  'dhoondo',
  'dhoondho',
  'karo',
  'kar',
  'do',
  'zara',
  'mujhe',
  'batao',
  'bata',
  'dikhao',
  'rs',
  'rs.',
  'record',
  'records',
  'entry',
  'entries',
};

/// Words that name money, not a record — "where is the cash?" is
/// a balance question, not a search, so a question left with only
/// these is not a search.
const _moneyWords = {
  'cash',
  'money',
  'online',
  'pile',
  'drawer',
  'amount',
  'total',
  'balance',
};

/// True when the question is a search question — it carries a
/// search verb and something left to search for. The dashboard
/// uses this to skip the entry attempt for a search ("find the
/// 5000 sale" has a digit and the word 'sale', so without this
/// the parser would offer to WRITE a sale).
bool brainIsSearchQuestion(String question) =>
    brainSearchParse(question, DateTime.now()) != null;

/// Parse a search question. Null when it is not a search: no
/// search verb, or a verb with nothing left to search for.
BrainSearchQuery? brainSearchParse(String question, DateTime day) {
  final today = DateTime(day.year, day.month, day.day);
  var q = question.toLowerCase().replaceAll("'", '');
  if (!_searchVerbs.any((v) => q.contains(v))) return null;

  // The amount first, off the raw text: a number with commas
  // ("5,000") splits into two tokens once normalised, so it is
  // read before the commas are stripped — from whole tokens only,
  // so "2nd" never reads as an amount of 2. A number longer than
  // 7 digits is an id, not an amount — it stays in the terms.
  double? amount;
  for (final token in q.split(RegExp(r'\s+'))) {
    if (token.isEmpty) continue;
    final cleaned =
        token.replaceAll(RegExp(r'^[^0-9]+|[^0-9]+$'), '');
    if (!RegExp(r'^\d[\d,]*(\.\d+)?$').hasMatch(cleaned)) continue;
    final raw = cleaned.replaceAll(',', '');
    final digits = raw.replaceAll('.', '');
    if (digits.length > _maxAmountDigits) continue;
    amount = double.tryParse(raw);
    if (amount != null) {
      q = q.replaceFirst(cleaned, ' ');
      break;
    }
  }

  // The date: a weekday is the most specific, then a window word.
  DateTime? start;
  DateTime? end;
  String? windowLabel;
  const weekdays = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];
  final normed = _norm(q);
  final tokens = normed.split(' ').where((t) => t.isNotEmpty).toList();
  for (var i = 0; i < weekdays.length; i++) {
    if (tokens.contains(weekdays[i])) {
      // The most recent day with that name — today counts, so a
      // Tuesday asked on a Tuesday is today.
      final back = (today.weekday - (i + 1) + 7) % 7;
      final d = today.subtract(Duration(days: back));
      start = d;
      end = d;
      windowLabel = 'on ${weekdays[i][0].toUpperCase()}${weekdays[i].substring(1)}';
      break;
    }
  }
  BrainReportWindow? window;
  if (windowLabel == null) {
    if (normed.contains('last week') ||
        normed.contains('this week') ||
        normed.contains('past week')) {
      window = BrainReportWindow.last7;
    } else if (normed.contains('this month')) {
      window = BrainReportWindow.thisMonth;
    } else if (normed.contains('last month')) {
      window = BrainReportWindow.lastMonth;
    } else if (normed.contains('yesterday') || tokens.contains('kal')) {
      window = BrainReportWindow.yesterday;
    } else if (normed.contains('today') || tokens.contains('aaj')) {
      window = BrainReportWindow.today;
    }
    if (window != null) {
      final range = brainReportWindowRange(window, today);
      start = range.start;
      end = range.end;
      windowLabel = window == BrainReportWindow.last7
          ? 'from the last 7 days'
          : 'from ${brainReportWindowLabel(window)}';
    }
  }

  // The method, when the words named one.
  String? method;
  if (tokens.contains('cash')) method = 'cash';
  if (tokens.contains('online') ||
      tokens.contains('jazzcash') ||
      tokens.contains('easypaisa') ||
      tokens.contains('bank')) {
    method = 'online';
  }

  // The record types, from the type words. Several may be named
  // — they union. None named means every kind.
  final kinds = <BrainSearchKind>{};
  bool hasTypeWord = false;
  void addType(Set<BrainSearchKind> ks) {
    hasTypeWord = true;
    kinds.addAll(ks);
  }

  const saleKinds = {BrainSearchKind.sale};
  const billKinds = {BrainSearchKind.sale, BrainSearchKind.vendorOrder};
  const wasoolKinds = {BrainSearchKind.khataPayment};
  const udhaarKinds = {BrainSearchKind.khataLoan};
  const khataKinds = {BrainSearchKind.khataLoan, BrainSearchKind.khataPayment};
  const paymentKinds = {
    BrainSearchKind.khataPayment,
    BrainSearchKind.vendorPayment,
  };
  const orderKinds = {BrainSearchKind.vendorOrder};
  const vendorKinds = {
    BrainSearchKind.vendorOrder,
    BrainSearchKind.vendorPayment,
  };
  const expenseKinds = {BrainSearchKind.expense};
  const payoutKinds = {
    BrainSearchKind.expense,
    BrainSearchKind.movementPayout,
  };
  const transferKinds = {BrainSearchKind.movementTransfer};
  const correctionKinds = {BrainSearchKind.correction};

  final typeWords = <String, Set<BrainSearchKind>>{
    'sale': saleKinds,
    'sales': saleKinds,
    'bill': billKinds,
    'bills': billKinds,
    'wasool': wasoolKinds,
    'wasooli': wasoolKinds,
    'udhaar': udhaarKinds,
    'udhar': udhaarKinds,
    'loan': udhaarKinds,
    'khata': khataKinds,
    'payment': paymentKinds,
    'payments': paymentKinds,
    'paid': paymentKinds,
    'order': orderKinds,
    'orders': orderKinds,
    'po': orderKinds,
    'vendor': vendorKinds,
    'vendors': vendorKinds,
    'supplier': vendorKinds,
    'expense': expenseKinds,
    'expenses': expenseKinds,
    'kharcha': expenseKinds,
    'payout': payoutKinds,
    'payouts': payoutKinds,
    'transfer': transferKinds,
    'deposit': transferKinds,
    'withdrawal': transferKinds,
    'correction': correctionKinds,
    'corrections': correctionKinds,
  };
  for (final entry in typeWords.entries) {
    if (tokens.contains(entry.key)) addType(entry.value);
  }

  // The name terms: what is left after the verb, the fillers, the
  // date words, the type words and the method words are stripped.
  // A weekday or window phrase is stripped whole — "last week"
  // leaves no 'last' or 'week' behind to match against.
  var rest = normed;
  for (final phrase in [
    'last week',
    'this week',
    'past week',
    'this month',
    'last month',
    'yesterday',
    'today',
    ...weekdays,
  ]) {
    rest = rest.replaceAll(phrase, ' ');
  }
  final terms = rest
      .split(' ')
      .where((t) => t.isNotEmpty)
      .where((t) => !_fillerWords.contains(t))
      .where((t) => !typeWords.containsKey(t))
      .where((t) => t != 'kal' && t != 'aaj')
      .where((t) => t != 'cash' && t != 'online')
      .where((t) => t != 'jazzcash' && t != 'easypaisa' && t != 'bank')
      .toList();

  // Generic money words are not a search: "where is the cash?"
  // stays a balance question. Any other term keeps the search.
  final realTerms =
      terms.where((t) => !_moneyWords.contains(t)).toList();

  if (realTerms.isEmpty &&
      amount == null &&
      !hasTypeWord &&
      start == null) {
    return null;
  }
  return BrainSearchQuery(
    nameTerms: realTerms,
    amount: amount,
    start: start,
    end: end,
    windowLabel: windowLabel,
    method: method,
    kinds: kinds,
  );
}

/// One match score for the name terms against a record's name
/// fields: the joined terms, then each term on its own — the best
/// wins. A term ending in 's' is also tried without it, so
/// "Jamshads payments" still finds Jamshad Mamu. A digit term is
/// an id and matches by substring — the shared scorer strips
/// digits, so it could never match an id on its own.
double _nameScore(List<String> terms, List<String> fields) {
  if (terms.isEmpty) return 1.0;
  var best = 0.0;
  final joined = terms.join(' ');
  for (final field in fields) {
    if (field.trim().isEmpty) continue;
    best = _max(best, CommandParser.scoreNameMatch(joined, field));
    for (final term in terms) {
      best = _max(best, CommandParser.scoreNameMatch(term, field));
      if (term.length > 3 && term.endsWith('s')) {
        best = _max(
          best,
          CommandParser.scoreNameMatch(
            term.substring(0, term.length - 1),
            field,
          ),
        );
      }
      if (_isDigits(term) &&
          field.toLowerCase().contains(term.toLowerCase())) {
        best = 1.0;
      }
    }
  }
  return best;
}

double _max(double a, double b) => a > b ? a : b;

/// A record's day, or null when its timestamp cannot be read —
/// never guessed, and never matched when a date was named.
DateTime? _recordDay(String timestamp) => cashFlowDay(timestamp);

bool _amountMatches(double? amount, double recordAmount) =>
    amount == null || (recordAmount - amount).abs() < 0.01;

bool _dayMatches(BrainSearchQuery query, DateTime? day) {
  if (!query.hasDate) return true;
  if (day == null) return false;
  return !day.isBefore(query.start!) && !day.isAfter(query.end!);
}

bool _methodMatches(String? method, String? recordMethod) {
  if (method == null) return true;
  if (recordMethod == null || recordMethod.isEmpty) return false;
  if (method == 'cash') return isCashMethod(recordMethod);
  return isOnlineMethod(recordMethod);
}

bool _kindWanted(BrainSearchQuery query, BrainSearchKind kind) =>
    query.kinds.isEmpty || query.kinds.contains(kind);

/// The display name for a khata entry's customer: the customers
/// cache first, the entry's quick name next — never invented.
String _khataName(KhataCashEntry e, Map<String, String> names) {
  final cached = names[e.customerId];
  if (cached != null && cached.trim().isNotEmpty) return cached.trim();
  if (e.quickName.trim().isNotEmpty) return e.quickName.trim();
  return 'Customer ${e.customerId}';
}

/// Find the records the question asked for, most recent first, at
/// most [brainSearchMaxResults]. Pure: no streams, no Firebase.
/// Never moves money, writes an entry or deletes anything — it
/// only returns the records; the caller shows them and opens the
/// one the shopkeeper taps.
List<BrainSearchResult> brainSearch(
  BrainSearchInput input,
  BrainSearchQuery query,
) {
  final found = <(_Date, BrainSearchResult)>[];

  void add(DateTime? day, BrainSearchResult result) {
    found.add((_Date(day), result));
  }

  // Sales — the item names, the customer, the method, the id.
  if (_kindWanted(query, BrainSearchKind.sale)) {
    for (final sale in input.sales) {
      final day = _recordDay(sale.timestamp);
      if (!_dayMatches(query, day)) continue;
      if (!_amountMatches(query.amount, sale.total)) continue;
      if (!_methodMatches(query.method, sale.paymentMethod)) continue;
      final itemNames = (sale.items ?? [])
          .map((i) => i.productName)
          .where((n) => n.trim().isNotEmpty)
          .toList();
      final fields = [
        ...itemNames,
        if ((sale.customerName ?? '').trim().isNotEmpty)
          sale.customerName!,
        sale.id,
      ];
      if (_nameScore(query.nameTerms, fields) < brainSearchMatchBar) {
        continue;
      }
      final itemsSummary = itemNames.isEmpty
          ? 'Sale'
          : itemNames.length == 1
              ? itemNames.first
              : '${itemNames.first} +${itemNames.length - 1} more';
      final detail = StringBuffer();
      if (day != null) detail.write('${_fmtDate(day)} · ');
      detail.write('${_rs(sale.total)} · ${sale.paymentMethod}');
      if ((sale.customerName ?? '').trim().isNotEmpty) {
        detail.write(' · ${sale.customerName}');
      }
      add(
        day,
        BrainSearchResult(
          kind: BrainSearchKind.sale,
          title: itemsSummary,
          detail: detail.toString(),
          target: BrainSearchTarget(
            kind: BrainSearchTargetKind.sale,
            searchText: sale.id,
          ),
        ),
      );
    }
  }

  // Khata entries — the customer's name is the gate: a search
  // naming a person never returns another person's entries.
  for (final entry in input.khata) {
    final kind = entry.isPayment
        ? BrainSearchKind.khataPayment
        : BrainSearchKind.khataLoan;
    if (!_kindWanted(query, kind)) continue;
    final day = _recordDay(entry.timestamp);
    if (!_dayMatches(query, day)) continue;
    if (!_amountMatches(query.amount, entry.amount)) continue;
    if (!_methodMatches(query.method, entry.paymentMethod)) continue;
    final name = _khataName(entry, input.customerNames);
    if (_nameScore(query.nameTerms, [name, entry.quickName, entry.key]) <
        brainSearchMatchBar) {
      continue;
    }
    final detail = StringBuffer();
    if (day != null) detail.write('${_fmtDate(day)} · ');
    detail.write('${_rs(entry.amount)} · ${entry.paymentMethod}');
    add(
      day,
      BrainSearchResult(
        kind: kind,
        title: entry.isPayment
            ? '$name paid back'
            : '$name took on udhaar',
        detail: detail.toString(),
        target: BrainSearchTarget(
          kind: BrainSearchTargetKind.khata,
          searchText: name,
        ),
      ),
    );
  }

  // Vendor orders and their payments — a payment is its own row,
  // with the vendor's name and the payment's own day.
  for (final po in input.orders) {
    final vendor = po.vendorName.trim();
    final poDay = _recordDay(po.timestamp);
    if (_kindWanted(query, BrainSearchKind.vendorOrder)) {
      if (_dayMatches(query, poDay) &&
          _amountMatches(query.amount, po.totalCost)) {
        final itemNames = po.items
            .map((i) => poItemName(i))
            .where((n) => n.trim().isNotEmpty)
            .toList();
        if (_nameScore(
              query.nameTerms,
              [vendor, ...itemNames, po.id.toString(), po.key],
            ) >=
            brainSearchMatchBar) {
          final detail = StringBuffer();
          if (poDay != null) detail.write('${_fmtDate(poDay)} · ');
          detail.write('Bill ${_rs(po.totalCost)}');
          if (po.balanceDue > 0) {
            detail.write(' · due ${_rs(po.balanceDue)}');
          } else if (po.totalCost > 0) {
            detail.write(' · paid in full');
          }
          add(
            poDay,
            BrainSearchResult(
              kind: BrainSearchKind.vendorOrder,
              title: vendor.isEmpty ? 'Vendor bill' : vendor,
              detail: detail.toString(),
              target: BrainSearchTarget(
                kind: BrainSearchTargetKind.vendorOrder,
                searchText: po.id.toString(),
              ),
            ),
          );
        }
      }
    }
    if (_kindWanted(query, BrainSearchKind.vendorPayment)) {
      for (final raw in po.payments) {
        if (raw is! Map) continue;
        final pay = Map<String, dynamic>.from(raw);
        final amount = pay['amount'];
        final payAmount = amount is num
            ? amount.toDouble()
            : (double.tryParse(amount?.toString() ?? '') ?? 0.0);
        final payDay = cashFlowDay(pay['timestamp']);
        if (!_dayMatches(query, payDay)) continue;
        if (!_amountMatches(query.amount, payAmount)) continue;
        if (!_methodMatches(
          query.method,
          pay['payment_method']?.toString() ??
              pay['method']?.toString(),
        )) {
          continue;
        }
        if (_nameScore(
              query.nameTerms,
              [vendor, po.id.toString(), po.key],
            ) <
            brainSearchMatchBar) {
          continue;
        }
        final detail = StringBuffer();
        if (payDay != null) detail.write('${_fmtDate(payDay)} · ');
        detail.write('Paid ${_rs(payAmount)}');
        final method = pay['payment_method']?.toString() ??
            pay['method']?.toString();
        if (method != null && method.trim().isNotEmpty) {
          detail.write(' · $method');
        }
        add(
          payDay,
          BrainSearchResult(
            kind: BrainSearchKind.vendorPayment,
            title: vendor.isEmpty ? 'Vendor payment' : vendor,
            detail: detail.toString(),
            target: BrainSearchTarget(
              kind: BrainSearchTargetKind.vendorOrder,
              searchText: po.id.toString(),
            ),
          ),
        );
      }
    }
  }

  // Expenses — the description and the category.
  if (_kindWanted(query, BrainSearchKind.expense)) {
    for (final expense in input.expenses) {
      final day = _recordDay(expense.timestamp);
      if (!_dayMatches(query, day)) continue;
      if (!_amountMatches(query.amount, expense.amount)) continue;
      if (!_methodMatches(query.method, expense.paymentMethod)) continue;
      if (_nameScore(
            query.nameTerms,
            [expense.description, expense.category, expense.id.toString(), expense.key],
          ) <
          brainSearchMatchBar) {
        continue;
      }
      final detail = StringBuffer();
      if (day != null) detail.write('${_fmtDate(day)} · ');
      detail.write('${_rs(expense.amount)} · ${expense.paymentMethod}');
      if (expense.category.trim().isNotEmpty) {
        detail.write(' · ${expense.category}');
      }
      add(
        day,
        BrainSearchResult(
          kind: BrainSearchKind.expense,
          title: expense.description.trim().isEmpty
              ? 'Expense'
              : expense.description.trim(),
          detail: detail.toString(),
          target: BrainSearchTarget(
            kind: BrainSearchTargetKind.dailyCash,
            day: day,
          ),
        ),
      );
    }
  }

  // Cash movements — owner draws are payouts, deposits and
  // withdrawals are transfers. The note names them.
  for (final movement in input.movements) {
    final kind = movement.kind == CashMovementKind.ownerDraw
        ? BrainSearchKind.movementPayout
        : BrainSearchKind.movementTransfer;
    if (!_kindWanted(query, kind)) continue;
    final day = _recordDay(movement.timestamp);
    if (!_dayMatches(query, day)) continue;
    if (!_amountMatches(query.amount, movement.amount)) continue;
    if (_nameScore(query.nameTerms, [movement.note, movement.id]) <
        brainSearchMatchBar) {
      continue;
    }
    final kindLabel = switch (movement.kind) {
      CashMovementKind.ownerDraw => 'Owner draw',
      CashMovementKind.deposit => 'Cash to online',
      CashMovementKind.withdrawal => 'Online to cash',
    };
    final detail = StringBuffer();
    if (day != null) detail.write('${_fmtDate(day)} · ');
    detail.write('${_rs(movement.amount)} · $kindLabel');
    add(
      day,
      BrainSearchResult(
        kind: kind,
        title: movement.note.trim().isEmpty
            ? kindLabel
            : movement.note.trim(),
        detail: detail.toString(),
        target: BrainSearchTarget(
          kind: BrainSearchTargetKind.dailyCash,
          day: day,
        ),
      ),
    );
  }

  // Corrections — the reason names them; an empty reason falls back
  // to the bucket (v2.7.200), never the drawer by default.
  if (_kindWanted(query, BrainSearchKind.correction)) {
    for (final adjustment in input.adjustments) {
      final day = _recordDay(adjustment.timestamp);
      if (!_dayMatches(query, day)) continue;
      if (!_amountMatches(query.amount, adjustment.amount)) continue;
      if (_nameScore(
            query.nameTerms,
            [adjustment.reason, adjustment.id],
          ) <
          brainSearchMatchBar) {
        continue;
      }
      final detail = StringBuffer();
      if (day != null) detail.write('${_fmtDate(day)} · ');
      detail.write(_rs(adjustment.amount));
      add(
        day,
        BrainSearchResult(
          kind: BrainSearchKind.correction,
          title: adjustment.reason.trim().isEmpty
              ? (adjustment.bucket == CorrectionBucket.saved
                  ? 'Saved cash correction'
                  : 'Drawer correction')
              : adjustment.reason.trim(),
          detail: detail.toString(),
          target: BrainSearchTarget(
            kind: BrainSearchTargetKind.dailyCash,
            day: day,
          ),
        ),
      );
    }
  }

  // Most recent first — a day that cannot be read sorts last, so
  // an undated record never jumps ahead of a dated one. At most 5.
  found.sort((a, b) {
    final da = a.$1.day;
    final db = b.$1.day;
    if (da == null && db == null) return 0;
    if (da == null) return 1;
    if (db == null) return -1;
    return db.compareTo(da);
  });
  return found
      .take(brainSearchMaxResults)
      .map((e) => e.$2)
      .toList();
}

/// A record's day, for sorting — null when the day cannot be read.
class _Date {
  final DateTime? day;
  const _Date(this.day);
}

/// The answer in plain words. With results, one line — the rows
/// below it carry the detail, and a tap opens the record. With
/// none, what was asked for, plainly — never an invented record.
String brainSearchAnswerText(
  List<BrainSearchResult> results,
  BrainSearchQuery query,
) {
  if (results.isEmpty) {
    return "I couldn't find ${query.description} in the records I "
        'have — check the words and ask again.';
  }
  final buf = StringBuffer(
    'Found ${results.length} record${results.length == 1 ? '' : 's'}',
  );
  if (query.windowLabel != null) buf.write(' ${query.windowLabel}');
  buf.write(' — tap one to open it.');
  return buf.toString();
}
