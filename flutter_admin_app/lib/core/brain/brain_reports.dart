/// The brain's natural-language reports (v2.7.130, step 8 of the
/// deep-AI program, fourth item of the extended program): any
/// question about the shop's numbers, answered from the figures —
/// "how much did I sell last week?", "who is my biggest debtor?",
/// "how much did I pay to Falak?", "what was my best day this
/// month?", "how much cash did I take yesterday?", "how much did I
/// spend on vendors this week?"
///
/// Design — stated plainly:
///
/// 1. On-device intents first, deterministic code over the figures,
///    never LLM arithmetic. Every answer states the figure, the
///    date range it covers, and how it was counted. A question the
///    module cannot answer from the data it has says so plainly —
///    never a zero quoted as a fact, never an invented figure.
/// 2. Two sources, each the one the dashboard already shows:
///    - Sale, cash taken and best day read the Total Sale history
///      rows ([BrainReportDay], mapped from [TotalSaleHistoryRow]
///      by the caller) — the same unified day model as the hero,
///      so a report can never disagree with the history card.
///      A day with no row had no sale and no closing, so its sale
///      is genuinely zero and the window sum is complete.
///    - Vendor spend and vendor-paid read the purchase orders
///      directly (payments with their timestamps) — a vendor
///      payment on a day with no sale and no closing has no
///      history row, so reading the rows would silently drop it.
/// 3. Windows: last 7 days (today + the previous 6, the same 7
///    days the LAST 7 DAYS chart shows), this month (the 1st to
///    today), last month (the whole previous calendar month),
///    today, yesterday. "Last week" and "this week" both mean the
///    last 7 days — the range is stated in the answer, so the
///    shopkeeper sees exactly which days counted.
/// 4. Partial coverage: the history only goes back 30 days, so a
///    last-month question can ask for days the history does not
///    have. The report carries the range it actually covered and
///    says so ("from 10 Nov, as far back as I have") instead of
///    quoting a short total as the whole month.
/// 5. Vendor names are matched the same way the sale branch
///    matches customers (v2.7.122): every contiguous run of the
///    name words is scored against the vendor names (exact 1.0,
///    substring 0.85, token-overlap + edit-distance blend, bar
///    0.55, best run wins on score, then longest, then latest),
///    and a rival within 0.10 is ambiguous — the answer names
///    both and asks which one, never guesses. An empty query
///    never matches (v2.7.124: every string contains "").
/// 6. Cash taken is a flow, not a balance: what came into the
///    drawer (cash bills + unbilled cash + same-day cash wasool),
///    never the closing balance. Today and yesterday read the
///    day totals directly; a multi-day window sums the history
///    rows. One known limit, stated here: a day with only wasool
///    and no bills or closing has no history row, so its cash-in
///    is not in a multi-day sum — the answer states the days it
///    covered.
/// 7. Not duplicated: the biggest debtor is the existing debtor
///    ranking ([brainTopDebtors]) — step 8 only teaches the
///    question new words ("biggest debtor"); the morning brief
///    and the due reminders are reused where a question overlaps
///    them, never rebuilt. It never moves money, writes an entry
///    or messages anyone — it only reads the figures.
library;

import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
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

/// A date range in plain words: "9 Dec", or "3 Dec – 9 Dec".
String brainReportRangeLabel(DateTime start, DateTime end) =>
    start == end ? _fmtDate(start) : '${_fmtDate(start)} – ${_fmtDate(end)}';

/// One day's figures for a report, as plain values. The caller maps
/// them from the Total Sale history row — the same unified day model
/// the hero reads — so a report can never disagree with the history
/// card. A day with no row had no sale and no closing.
class BrainReportDay {
  final DateTime day;

  /// The hero number for the day: bills + unbilled cash + unbilled
  /// online.
  final double totalSale;

  /// Cash money in: cash bills + unbilled cash + same-day cash
  /// wasool.
  final double cashIn;

  /// Online money in.
  final double onlineIn;

  /// All cash paid out.
  final double cashOut;

  /// All vendor payments that day, every payment method.
  final double vendorPayments;

  /// All expenses that day, every payment method.
  final double expenses;

  const BrainReportDay({
    required this.day,
    required this.totalSale,
    required this.cashIn,
    required this.onlineIn,
    required this.cashOut,
    required this.vendorPayments,
    required this.expenses,
  });

  factory BrainReportDay.fromRow(TotalSaleHistoryRow row) {
    final a = row.totals.accounting;
    return BrainReportDay(
      day: row.day,
      totalSale: row.totals.totalSale,
      cashIn: a.effectiveCashIn,
      onlineIn: a.effectiveOnlineIn,
      cashOut: a.cashOut,
      vendorPayments: row.totals.vendorPaymentsTotal,
      expenses: row.totals.expensesTotal,
    );
  }
}

/// The window a reports question asks about.
enum BrainReportWindow {
  /// Today + the previous 6 days — the LAST 7 DAYS chart's window.
  last7,

  /// The 1st of this month to today.
  thisMonth,

  /// The whole previous calendar month.
  lastMonth,

  /// Today only.
  today,

  /// Yesterday only.
  yesterday,
}

/// The calendar days a window covers, from [day].
({DateTime start, DateTime end}) brainReportWindowRange(
  BrainReportWindow window,
  DateTime day,
) {
  final today = DateTime(day.year, day.month, day.day);
  switch (window) {
    case BrainReportWindow.last7:
      return (start: today.subtract(const Duration(days: 6)), end: today);
    case BrainReportWindow.thisMonth:
      return (start: DateTime(today.year, today.month, 1), end: today);
    case BrainReportWindow.lastMonth:
      final firstOfThisMonth = DateTime(today.year, today.month, 1);
      final firstOfLastMonth =
          DateTime(today.year, today.month - 1, 1);
      return (
        start: firstOfLastMonth,
        end: firstOfThisMonth.subtract(const Duration(days: 1)),
      );
    case BrainReportWindow.today:
      return (start: today, end: today);
    case BrainReportWindow.yesterday:
      final y = today.subtract(const Duration(days: 1));
      return (start: y, end: y);
  }
}

String brainReportWindowLabel(BrainReportWindow window) {
  switch (window) {
    case BrainReportWindow.last7:
      return 'the last 7 days';
    case BrainReportWindow.thisMonth:
      return 'this month';
    case BrainReportWindow.lastMonth:
      return 'last month';
    case BrainReportWindow.today:
      return 'today';
    case BrainReportWindow.yesterday:
      return 'yesterday';
  }
}

/// Everything the reports need: today and yesterday from the day
/// totals the dashboard already computed, the recent days from the
/// Total Sale history rows, and the purchase orders for the vendor
/// figures. The caller passes what it has — a report with no data
/// says so instead of quoting a zero.
class BrainReportsInput {
  final DateTime day;

  /// Today's day totals, as the hero shows them.
  final DashboardDayTotals? todayTotals;

  /// Yesterday's day totals, when the dashboard computed them.
  final DashboardDayTotals? yesterdayTotals;

  /// The recent days' figures, most recent first, from the history
  /// rows. Empty when the history has not been read yet.
  final List<BrainReportDay> recentDays;

  /// The earliest day the history covers (today − 29 days for the
  /// dashboard's 30-day history). Null when the caller does not
  /// know it — coverage is then judged from the earliest row.
  final DateTime? historyStart;

  /// All purchase orders, for the vendor figures.
  final List<PurchaseOrderModel> orders;

  const BrainReportsInput({
    required this.day,
    this.todayTotals,
    this.yesterdayTotals,
    this.recentDays = const [],
    this.historyStart,
    this.orders = const [],
  });
}

/// One window report: the total, the range it covers, and whether
/// the window ran past the history — the answer states the covered
/// range when it did, so a short total is never quoted as a whole
/// month.
class BrainWindowReport {
  final BrainReportWindow window;
  final double total;

  /// The calendar range the question asked for.
  final DateTime askedStart;
  final DateTime askedEnd;

  /// The range the figures actually cover. Equal to the asked range
  /// unless the window ran past the history — then it starts at the
  /// earliest day the history has.
  final DateTime coveredStart;
  final DateTime coveredEnd;

  /// True when the asked range ran past the history.
  final bool isPartial;

  /// How many days with a history row fell in the covered range.
  final int daysCovered;

  const BrainWindowReport({
    required this.window,
    required this.total,
    required this.askedStart,
    required this.askedEnd,
    required this.coveredStart,
    required this.coveredEnd,
    required this.isPartial,
    required this.daysCovered,
  });

  /// The answer in plain words: the figure, the range it covers,
  /// and — when the window ran past the history — that the total
  /// is only as far back as the figures go.
  String get text {
    final buf = StringBuffer(
        'In ${brainReportWindowLabel(window)} (${brainReportRangeLabel(coveredStart, coveredEnd)}) you sold ${_rs(total)}.');
    if (isPartial) {
      buf.write(' That is only as far back as I have — ${_fmtDate(coveredStart)} is the earliest day in the figures.');
    }
    return buf.toString();
  }
}

List<BrainReportDay> _rowsInWindow(
  BrainReportsInput input,
  DateTime start,
  DateTime end,
) {
  return input.recentDays
      .where((r) => !r.day.isBefore(start) && !r.day.isAfter(end))
      .toList();
}

/// The sale total over [window]. Null when there are no recent days
/// at all — the history has not been read yet, and the caller says
/// so instead of quoting Rs. 0. A window with rows but no sales is
/// a real zero, not missing data.
BrainWindowReport? reportSaleWindow(
  BrainReportsInput input,
  BrainReportWindow window,
) {
  if (input.recentDays.isEmpty) return null;
  final range = brainReportWindowRange(window, input.day);
  final earliest = input.historyStart ??
      input.recentDays
          .map((r) => r.day)
          .reduce((a, b) => a.isBefore(b) ? a : b);
  final coveredStart =
      range.start.isBefore(earliest) ? earliest : range.start;
  final rows = _rowsInWindow(input, coveredStart, range.end);
  var total = 0.0;
  for (final r in rows) {
    total += r.totalSale;
  }
  return BrainWindowReport(
    window: window,
    total: total,
    askedStart: range.start,
    askedEnd: range.end,
    coveredStart: coveredStart,
    coveredEnd: range.end,
    isPartial: range.start.isBefore(earliest),
    daysCovered: rows.length,
  );
}

/// The best day in a window: the day with the biggest sale, in
/// plain words.
class BrainBestDayReport {
  final DateTime day;
  final double sale;
  final BrainReportWindow window;

  const BrainBestDayReport({
    required this.day,
    required this.sale,
    required this.window,
  });

  String get text {
    final when = window == BrainReportWindow.thisMonth
        ? 'this month'
        : 'in ${brainReportWindowLabel(window)}';
    return 'Your best day $when was ${_fmtDate(day)} — ${_rs(sale)} in sales.';
  }
}

/// The best day in [window]: the day with the biggest sale. Null
/// when there are no recent days, or no day in the window sold
/// anything — a quiet window says so, never a zero as the best day.
BrainBestDayReport? reportBestDay(
  BrainReportsInput input,
  BrainReportWindow window,
) {
  if (input.recentDays.isEmpty) return null;
  final range = brainReportWindowRange(window, input.day);
  final rows = _rowsInWindow(input, range.start, range.end)
      .where((r) => r.totalSale > 0)
      .toList();
  if (rows.isEmpty) return null;
  rows.sort((a, b) => b.totalSale.compareTo(a.totalSale));
  return BrainBestDayReport(
    day: rows.first.day,
    sale: rows.first.totalSale,
    window: window,
  );
}

/// What was spent on vendors over [window], from the orders
/// directly — a vendor payment on a day with no sale and no closing
/// has no history row, so the rows would silently drop it. The
/// answer states the range; a window with no payments is a real
/// zero, not missing data — the orders are the full list.
double reportVendorSpend(
  BrainReportsInput input,
  BrainReportWindow window,
) {
  final range = brainReportWindowRange(window, input.day);
  var total = 0.0;
  for (final po in input.orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      final day = cashFlowDay(pay['timestamp']);
      if (day == null) continue;
      if (day.isBefore(range.start) || day.isAfter(range.end)) {
        continue;
      }
      final amount = pay['amount'];
      total += amount is num
          ? amount.toDouble()
          : (double.tryParse(amount?.toString() ?? '') ?? 0.0);
    }
  }
  return total;
}

/// One match score, 0..1, for a normalised query against a
/// normalised name: exact 1.0, substring 0.85, else a token-overlap
/// + edit-distance blend. The same scorer the sale branch matches
/// customers with (command_parser.dart) — an empty query never
/// matches: every string contains "" (v2.7.124).
double _scoreMatch(String q, String n) {
  if (q.isEmpty || n.isEmpty) return 0;
  if (n == q) return 1.0;
  if (n.contains(q) || q.contains(n)) return 0.85;
  return _similarity(q, n);
}

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z ]'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Jaro-Winkler-ish: token overlap + edit distance blend, 0..1.
double _similarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final at = a.split(' ').toSet(), bt = b.split(' ').toSet();
  final overlap = at.intersection(bt).length / at.union(bt).length;
  final dist = _lev(a, b);
  final edit = 1.0 - dist / (a.length > b.length ? a.length : b.length);
  return overlap * 0.6 + edit * 0.4;
}

int _lev(String a, String b) {
  final m = a.length, n = b.length;
  var prev = List.generate(n + 1, (j) => j);
  for (var i = 1; i <= m; i++) {
    var curr = [i, ...List.filled(n, 0)];
    for (var j = 1; j <= n; j++) {
      curr[j] = a[i - 1] == b[j - 1]
          ? prev[j - 1]
          : 1 +
              [prev[j], curr[j - 1], prev[j - 1]]
                  .reduce((x, y) => x < y ? x : y);
    }
    prev = curr;
  }
  return prev[n];
}

/// A vendor name is a match at this score or above; a rival within
/// this gap of the best is ambiguous.
const double reportVendorMatchBar = 0.55;
const double reportVendorAmbiguityGap = 0.10;

/// What "how much did I pay to <vendor>?" found: the vendor and
/// what was paid to them over [window], or that the name matched
/// nobody — or two vendors at once, and the answer names both.
/// Payments are read from that vendor's orders directly, so a
/// payment on a day with no sale and no closing is still counted.
class BrainVendorPaidReport {
  /// The vendor the name matched, or null when it matched nobody
  /// (or two vendors at once — see [ambiguousNames]).
  final String? vendorName;

  /// What was paid to them over the window (0 when unknown).
  final double total;

  final BrainReportWindow window;

  /// The range the window covers.
  final DateTime start;
  final DateTime end;

  /// The rival names when the question matched two vendors at once.
  final List<String> ambiguousNames;

  const BrainVendorPaidReport({
    this.vendorName,
    required this.total,
    required this.window,
    required this.start,
    required this.end,
    this.ambiguousNames = const [],
  });

  bool get isAmbiguous => ambiguousNames.isNotEmpty;
  bool get isUnknown => vendorName == null && ambiguousNames.isEmpty;

  String get text {
    if (isAmbiguous) {
      return 'That could be ${ambiguousNames.join(' or ')} — which one did you mean?';
    }
    if (isUnknown) {
      return 'I don\'t have a vendor by that name on the books.';
    }
    return 'You paid $vendorName ${_rs(total)} in '
        '${brainReportWindowLabel(window)} '
        '(${brainReportRangeLabel(start, end)}).';
  }
}

/// "How much did I pay to <vendor>?" over [window]. [nameWords]
/// are the words left after the question words were stripped — the
/// vendor's name, as the shopkeeper said it. Every contiguous run
/// of those words is scored against the vendor names; the best run
/// wins on score, then longest, then latest (the sale branch's
/// customer matching, v2.7.122).
BrainVendorPaidReport reportVendorPaid(
  BrainReportsInput input,
  List<String> nameWords,
  BrainReportWindow window,
) {
  final range = brainReportWindowRange(window, input.day);
  // No name words at all is not a vendor question — the caller
  // answers with the vendor spend instead.
  if (nameWords.isEmpty) {
    return BrainVendorPaidReport(
      total: 0,
      window: window,
      start: range.start,
      end: range.end,
    );
  }
  final names = <String>{};
  for (final po in input.orders) {
    if (po.vendorName.trim().isNotEmpty) {
      names.add(po.vendorName.trim());
    }
  }
  // Best run over every vendor: score, then longest run, then
  // latest position — so "falak naz" beats "falak" when both match,
  // and a later name in the words beats an earlier one.
  var bestName = '';
  var bestScore = 0.0;
  var bestLen = 0;
  var bestPos = -1;
  final scored = <String, double>{};
  for (final name in names) {
    var nameBest = 0.0;
    for (var i = 0; i < nameWords.length; i++) {
      for (var j = i + 1; j <= nameWords.length; j++) {
        final run = nameWords.sublist(i, j).join(' ');
        final s = _scoreMatch(_norm(run), _norm(name));
        if (s > nameBest) nameBest = s;
        if (s > bestScore ||
            (s == bestScore && j - i > bestLen) ||
            (s == bestScore && j - i == bestLen && i > bestPos)) {
          bestScore = s;
          bestLen = j - i;
          bestPos = i;
          bestName = name;
        }
      }
    }
    scored[name] = nameBest;
  }
  if (bestScore < reportVendorMatchBar) {
    return BrainVendorPaidReport(
      total: 0,
      window: window,
      start: range.start,
      end: range.end,
    );
  }
  // A rival within 0.10 of the best is ambiguous — name both, never
  // guess.
  final rivals = scored.entries
      .where((e) =>
          e.key != bestName &&
          e.value >= reportVendorMatchBar &&
          bestScore - e.value <= reportVendorAmbiguityGap)
      .map((e) => e.key)
      .toList();
  if (rivals.isNotEmpty) {
    return BrainVendorPaidReport(
      total: 0,
      window: window,
      start: range.start,
      end: range.end,
      ambiguousNames: [bestName, ...rivals],
    );
  }
  var total = 0.0;
  for (final po in input.orders) {
    if (po.vendorName.trim() != bestName) continue;
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      final day = cashFlowDay(pay['timestamp']);
      if (day == null) continue;
      if (day.isBefore(range.start) || day.isAfter(range.end)) {
        continue;
      }
      final amount = pay['amount'];
      total += amount is num
          ? amount.toDouble()
          : (double.tryParse(amount?.toString() ?? '') ?? 0.0);
    }
  }
  return BrainVendorPaidReport(
    vendorName: bestName,
    total: total,
    window: window,
    start: range.start,
    end: range.end,
  );
}

/// How much cash came into the drawer over [window] — cash bills +
/// unbilled cash + same-day cash wasool, a flow, never the closing
/// balance. Today and yesterday read the day totals directly; a
/// multi-day window sums the history rows. Null when the figures
/// for the window are not loaded: today with no totals, yesterday
/// with no yesterday totals, a multi-day window with no recent
/// days. A window with rows but no cash-in is a real zero.
double? reportCashTaken(
  BrainReportsInput input,
  BrainReportWindow window,
) {
  switch (window) {
    case BrainReportWindow.today:
      return input.todayTotals?.accounting.effectiveCashIn;
    case BrainReportWindow.yesterday:
      return input.yesterdayTotals?.accounting.effectiveCashIn;
    case BrainReportWindow.last7:
    case BrainReportWindow.thisMonth:
    case BrainReportWindow.lastMonth:
      if (input.recentDays.isEmpty) return null;
      final range = brainReportWindowRange(window, input.day);
      var total = 0.0;
      for (final r in _rowsInWindow(input, range.start, range.end)) {
        total += r.cashIn;
      }
      return total;
  }
}
