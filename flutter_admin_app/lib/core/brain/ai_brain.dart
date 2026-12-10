/// The AI brain: plain-words thinking over the live day model.
///
/// The brain READS the single-source-of-truth day model ([DayAccounting]
/// via [DashboardDayTotals]) and turns it into words a shopkeeper can
/// check at a glance. It never changes the accounting model. The one
/// exception is the self-check (v2.7.117, [brainSelfCheck]): it
/// re-adds the day's figures from the raw entries in its own module
/// and only flags a disagreement — it never moves a figure, and the
/// figures it checks against still come from the model, never from
/// its own adding. It still never writes or moves money
/// on its own: the Ask bar answers questions, and an understood entry
/// ([BrainAnswerKind.entry]) is only a sentence with its reasoning —
/// the caller writes it through the shared executor, and only after
/// the shopkeeper taps Confirm (v2.7.110). No figure in this file is
/// hardcoded — Dec 7 reads 28,330 here only because the live model
/// says so, and the same code reads any other day from its own data.
///
/// The three brain elements (dashboard Variant B, v2.7.100):
/// 1. The plain-words summary ([brainSummaryText]) — the whole day in
///    one paragraph, computed from the model, never mock text.
/// 2. Proactive flags ([brainFlags]) — the existing checks, in words:
///    the cash/online shortage (recorded more than counted), a negative
///    pile (saved payouts outran the pile), and the counted-pile gap —
///    the app's pile against the pile the shopkeeper counted by hand
///    ([BrainDayData.countedPile], entered from the dashboard and
///    stored on the day's closing record). A flag the model cannot
///    prove is never invented: with no counted pile there is no pile
///    gap flag, only the prompt to count it.
/// 3. Why on every figure ([brainGlanceFigures], [brainSplitFigures])
///    — the workings behind each number, in the same words the day
///    model uses. The cash-check strip ([brainCashCheckText]) is the
///    drawer + pile = closing identity, in one line.
///
/// Questions ([brainAnswerQuestion]) are answered on-device first, by
/// keyword intent (English + Roman Urdu). Anything the intents do not
/// cover falls through to Gemini through [AiCommandInterpreter] — the
/// caller decides that; this file only names the intents and the
/// snapshot ([brainDaySnapshot]) Gemini may read.
library;

import 'package:ssmart_pos_admin/core/brain/brain_anomaly_alerts.dart';
import 'package:ssmart_pos_admin/core/brain/brain_due_reminders.dart';
import 'package:ssmart_pos_admin/core/brain/brain_morning_brief.dart';
import 'package:ssmart_pos_admin/core/brain/brain_price_watch.dart';
import 'package:ssmart_pos_admin/core/brain/brain_reports.dart';
import 'package:ssmart_pos_admin/core/brain/brain_search.dart';
import 'package:ssmart_pos_admin/core/brain/brain_self_check.dart';
import 'package:ssmart_pos_admin/core/brain/brain_smart_order.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// What the brain needs for one day. [closingCashBalance] is the TRUE
/// carried-forward balance — the Daily Cash summary's balance (the
/// Total Sale history row's figure), corrections and movements folded
/// in — NOT the model balance ([DayAccounting.closingCashBalance]),
/// which carries opening 0 here and omits corrections/movements:
/// passing it would show a wrong (even negative) pile. Null when the
/// day has no balance to split yet (an empty morning).
class BrainDayData {
  final DateTime day;
  final DashboardDayTotals totals;

  /// True carried-forward closing cash balance, or null when unknown.
  final double? closingCashBalance;

  /// Every khata entry (the dashboard inputs' full list, tombstones
  /// already filtered) — the debtor ranking reads this, never a
  /// second fetch.
  final List<KhataCashEntry> khata;

  /// Customer id (and node key) -> display name, when the caller has
  /// loaded them. Missing names fall back to the entry's quick name,
  /// then to "Customer <id>" — the ranking never invents a name.
  final Map<String, String> customerNames;

  /// The saved pile the shopkeeper counted by hand for this day, or
  /// null when they have not counted it. Stored on the day's closing
  /// record ([DailyClosingModel.countedPile]); null is not zero — it
  /// means "not counted", and no pile-gap flag is raised from it.
  final double? countedPile;

  /// Everything the brain remembers beyond today — yesterday, vendor
  /// dues, pending deliveries, stock ([BrainShopContext], v2.7.110).
  /// Null on the old call sites that only carry today; the intents
  /// then answer from today only and say so plainly.
  final BrainShopContext? shop;

  /// The self-check's verdict for this day ([brainSelfCheck],
  /// v2.7.117): the brain re-added the day's figures from the raw
  /// entries. Null when the check did not run (no history row for
  /// the day yet — an empty morning); an agreeing result raises no
  /// flag, a disagreeing one is the first flag in [brainFlags].
  final BrainSelfCheckResult? selfCheck;

  /// The anomaly alerts for this day ([brainAnomalyAlerts],
  /// v2.7.126): anything off-pattern — a big drawer or pile gap, a
  /// sale or payout far off the recent usual, a vendor overpaid.
  /// Empty when nothing is off-pattern; each entry is a flag in
  /// [brainFlags], after the self-check flag.
  final List<BrainAnomaly> anomalies;

  /// The due reminders for this day ([brainDueReminders],
  /// v2.7.128): what is owed and getting old — a khata balance
  /// past 7 days, a vendor order past 7 days. Empty when nothing
  /// is past due; each entry is a flag in [brainFlags], after the
  /// pile flags — money owed is less urgent than money missing.
  final List<BrainDueReminder> dueReminders;

  /// The recent days' figures for the natural-language reports
  /// (v2.7.130): one [BrainReportDay] per history row, most recent
  /// first, mapped by the dashboard from the Total Sale history
  /// rows. Empty on the old call sites that only carry today; the
  /// reports then say the past days are not loaded yet, instead of
  /// quoting a zero.
  final List<BrainReportDay> recentDays;

  /// The earliest day the history covers (today − 29 days for the
  /// dashboard's 30-day history). Null when the caller does not
  /// know it — the reports then judge coverage from the earliest
  /// row. Needed so a last-month question can say when its window
  /// ran past the history.
  final DateTime? historyStart;

  /// All purchase orders, for the vendor reports ([brainReports]:
  /// what was paid to a named vendor, what was spent on vendors).
  /// Empty on the old call sites; the reports then find no
  /// payments, which is what the data they have says.
  final List<PurchaseOrderModel> orders;

  /// The smart-ordering result for this day ([brainSmartOrder],
  /// v2.7.132): what to order, from whom, when items run out — from
  /// sales speed. Null on the old call sites that only carry today;
  /// the ordering intent then says the stock list is not loaded
  /// yet. Each entry is a flag in [brainFlags], after the due
  /// reminders — money owed outranks ordering.
  final BrainSmartOrderResult? smartOrder;

  /// The vendor price watch for this day ([brainPriceWatch],
  /// v2.7.135): which vendors raised which prices on their latest
  /// bills. Null on the old call sites that only carry today; the
  /// price-watch intent then says no vendor raised a price, which
  /// is what the data it has says. Each entry is a flag in
  /// [brainFlags], after the smart ordering — a price rise is the
  /// least urgent thing the brain flags.
  final BrainPriceWatchResult? priceWatch;

  /// The sales, for the search by words (v2.7.137): the dashboard
  /// sales stream — the full history until the sales-`ts` backfill
  /// lands, the last 7 days after it. Empty on the old call sites;
  /// a search then finds no sales, which is what the data it has
  /// says.
  final List<Sale> sales;

  /// The expenses, for the search by words (v2.7.137): the
  /// dashboard inputs' full list. Empty on the old call sites.
  final List<ExpenseModel> expenses;

  /// The pool transfers / owner draws, for the search by words
  /// (v2.7.137): the dashboard inputs' full list. Empty on the
  /// old call sites.
  final List<CashMovement> movements;

  /// The drawer corrections, for the search by words (v2.7.137):
  /// the dashboard inputs' full list. Empty on the old call
  /// sites.
  final List<DailyCashAdjustment> adjustments;

  const BrainDayData({
    required this.day,
    required this.totals,
    required this.closingCashBalance,
    required this.khata,
    this.customerNames = const {},
    this.countedPile,
    this.shop,
    this.selfCheck,
    this.anomalies = const [],
    this.dueReminders = const [],
    this.recentDays = const [],
    this.historyStart,
    this.orders = const [],
    this.smartOrder,
    this.priceWatch,
    this.sales = const [],
    this.expenses = const [],
    this.movements = const [],
    this.adjustments = const [],
  });

  BrainDayData copyWith({
    Map<String, String>? customerNames,
    BrainShopContext? shop,
  }) {
    return BrainDayData(
      day: day,
      totals: totals,
      closingCashBalance: closingCashBalance,
      khata: khata,
      customerNames: customerNames ?? this.customerNames,
      countedPile: countedPile,
      shop: shop ?? this.shop,
      selfCheck: selfCheck,
      anomalies: anomalies,
      dueReminders: dueReminders,
      recentDays: recentDays,
      historyStart: historyStart,
      orders: orders,
      smartOrder: smartOrder,
      priceWatch: priceWatch,
      sales: sales,
      expenses: expenses,
      movements: movements,
      adjustments: adjustments,
    );
  }
}

/// The catalog's own low-stock rule (catalog_screen.dart): below 15 is
/// low, at 0 it is out. The brain reuses it so the two can never disagree.
const int brainLowStockThreshold = 15;

/// What the shop owes one vendor, across their open purchase orders.
class BrainVendorDue {
  /// Vendor name as on the orders.
  final String name;

  /// The vendor's node key, when any of their orders carries one.
  final String key;

  /// What is still owed across their open orders.
  final double due;

  /// How many of their orders still carry a balance.
  final int openOrders;

  const BrainVendorDue({
    required this.name,
    required this.key,
    required this.due,
    required this.openOrders,
  });
}

/// One delivery still to arrive: a purchase order not received yet.
class BrainPendingDelivery {
  final String vendorName;
  final String label;

  const BrainPendingDelivery({
    required this.vendorName,
    required this.label,
  });
}

/// One item low on the shelf.
class BrainLowStock {
  final String name;
  final int stock;

  const BrainLowStock({required this.name, required this.stock});
}

/// Everything the brain remembers beyond today. All fields are optional
/// in the sense that an unloaded section is empty/absent — the snapshot
/// omits it and the intents say so plainly, rather than inventing.
class BrainShopContext {
  /// Yesterday's day totals, when the dashboard computed them.
  final DashboardDayTotals? yesterdayTotals;

  /// Yesterday's closing cash from the history row, when one exists.
  final double? yesterdayClosingCash;

  /// Yesterday's closing online from the history row, when one
  /// exists (v2.7.112): the Daily Cash summary's carried-forward
  /// online balance — the same summary the cash balance comes
  /// from. NEVER the closing record's onlineAmount: that is the
  /// day's online take (a flow — Dec 7's 2,130), not the closing
  /// balance (Dec 7's 11,880), and quoting it as the closing
  /// online was the v2.7.111 wrong answer.
  final double? yesterdayClosingOnline;

  /// The pile the shopkeeper counted by hand for yesterday, or
  /// null when they have not counted it (v2.7.112): the counted
  /// pile on yesterday's closing record. It is stated separately
  /// in words when it differs from the app's pile — it is NEVER
  /// added to a closing balance, because the closing already
  /// includes the pile. Adding it double-counts (Dec 7: closing
  /// 16,810 + counted 6,000 = the wrong 22,810).
  final double? yesterdayCountedPile;

  /// What the shop owes vendors, biggest first (top 5).
  final List<BrainVendorDue> vendorDues;

  /// Deliveries still to arrive, oldest first (top 5).
  final List<BrainPendingDelivery> pendingDeliveries;

  /// Items low on the shelf, lowest stock first (top 5).
  final List<BrainLowStock> lowStock;

  /// How many items are out of stock entirely.
  final int outOfStockCount;

  /// True when the catalog was read. False means the stock section is
  /// unknown, not empty — the brain says so instead of claiming
  /// nothing is low.
  final bool stockLoaded;

  /// Name (lowercased) -> stock on hand, for "how much stock of X?"
  /// lookups. Never sent to the cloud — the snapshot carries only the
  /// low-stock list.
  final Map<String, int> stockByName;

  const BrainShopContext({
    this.yesterdayTotals,
    this.yesterdayClosingCash,
    this.yesterdayClosingOnline,
    this.yesterdayCountedPile,
    this.vendorDues = const [],
    this.pendingDeliveries = const [],
    this.lowStock = const [],
    this.outOfStockCount = 0,
    this.stockLoaded = false,
    this.stockByName = const {},
  });

  static const BrainShopContext empty = BrainShopContext();

  /// Everything vendors are still owed, in total.
  double get totalVendorDue =>
      vendorDues.fold<double>(0.0, (sum, d) => sum + d.due);
}

/// One figure on the dashboard, with its workings attached.
class BrainFigure {
  /// Stable id: sale, cashIn, onlineIn, cashOut, drawer, closing,
  /// todayOut, savedOut, wasoolToday, wasoolOlder.
  final String id;
  final String label;

  /// The amount, or null when it is not known yet (the drawer before
  /// the closing count, the closing before any balance exists).
  /// Renders as an em dash, never as 0.
  final double? value;

  /// The small line under the label, or null when the label stands
  /// alone (the split card's legs and count-notes live here).
  final String? sublabel;

  /// True for the closing figure: it renders larger and green.
  final bool highlight;

  /// True when the figure is a problem (a negative pile): it renders
  /// red so it cannot be mistaken for a healthy number.
  final bool bad;

  /// Small chip beside the amount ("TODAY'S CASH", "SAVED CASH") —
  /// the statement's cash-out legs. Null when the row needs none.
  final String? badge;

  /// True for the saved-cash chip (grey); false renders the green
  /// today's-cash chip.
  final bool badgeMuted;

  /// The "Why?" title and body, in plain words with the exact
  /// arithmetic. Never a bare number.
  final String whyTitle;
  final String whyBody;

  const BrainFigure({
    required this.id,
    required this.label,
    required this.value,
    this.sublabel,
    this.highlight = false,
    this.bad = false,
    this.badge,
    this.badgeMuted = false,
    required this.whyTitle,
    required this.whyBody,
  });
}

/// One thing to check. Amber is "look at this"; red is "money is
/// missing or the pile cannot fund the payouts".
enum BrainFlagSeverity { amber, red }

class BrainFlag {
  final BrainFlagSeverity severity;
  final String title;
  final String detail;

  /// The question the Ask bar should open with when the shopkeeper
  /// taps "Check it" on this flag, or null when there is none
  /// (v2.7.110 watch banner).
  final String? question;

  const BrainFlag({
    required this.severity,
    required this.title,
    required this.detail,
    this.question,
  });
}

enum BrainAnswerKind {
  summary,
  debtors,

  /// "What is due?" — what is owed and getting old (v2.7.128):
  /// a khata balance or vendor order past 7 days, with the person,
  /// the amount and the age. Answered from the due reminders, the
  /// same data the watch banner reminds from.
  due,

  /// "Morning brief" / "how was yesterday?" — the morning brief
  /// (v2.7.129): yesterday's close, who owes, what's low, what's
  /// due, and any live flags, from the same brief the dashboard
  /// card shows.
  brief,

  /// A natural-language report (v2.7.130): any question about the
  /// shop's numbers over a window — last week's sale, the best day
  /// this month, what was paid to a vendor, what was spent on
  /// vendors, how much cash came in — answered from the figures by
  /// [brainReports], never by the language model.
  report,

  /// "What should I order?" — smart ordering (v2.7.132): what to
  /// order, from whom, when items run out, from sales speed —
  /// answered from [brainSmartOrder], the same list the watch
  /// banner flags from.
  order,

  /// "Did any vendor raise prices?" — vendor price watch
  /// (v2.7.135): which vendors raised which prices on their latest
  /// bills — answered from [brainPriceWatch], the same list the
  /// watch banner flags from.
  priceWatch,

  /// "Find the Lays bill from last week" — search by words
  /// (v2.7.137): the records the words asked for — sales, khata
  /// entries, vendor orders and payments, expenses, movements,
  /// corrections — answered from [brainSearch], most recent first,
  /// at most 5. Each result opens its own screen.
  search,
  cashCheck,

  /// "How much cash should I have right now" — cash on hand,
  /// drawer + pile (v2.7.119). The question the shopkeeper actually
  /// asks; it matched no intent before, fell through to Gemini, and
  /// Gemini answered with prompt-echo instead of a figure.
  cashOnHand,
  wasool,
  sale,
  out,
  pile,
  closing,

  /// An understood entry, waiting for the shopkeeper's Confirm.
  /// The brain never writes it — the caller executes it only after
  /// Confirm, through the shared executor (v2.7.110).
  entry,
  gemini,
  nvidia,
  unknown,
}

class BrainAnswer {
  final String text;
  final BrainAnswerKind kind;

  /// True when the answer came from Gemini, not the on-device intents.
  final bool viaGemini;

  /// True when the answer came from the NVIDIA NIM fallback.
  final bool viaNvidia;

  /// The parsed entry, when [kind] is [BrainAnswerKind.entry].
  final ParsedCommand? entry;

  /// How the brain worked the entry out, in plain words — the
  /// arithmetic behind the new due, when one applies.
  final String? entryReasoning;

  /// What was owed before this entry, when the brain could read it.
  /// Null means "not known" — the sentence then claims no due.
  final double? entryDueBefore;

  /// What will be owed after this entry, when [entryDueBefore] is known.
  final double? entryDueAfter;

  /// The found records, when [kind] is [BrainAnswerKind.search] —
  /// most recent first, at most 5, each opening its own screen.
  final List<BrainSearchResult> searchResults;

  /// The existing record that looks like the parsed entry, when
  /// [kind] is [BrainAnswerKind.entry] — the duplicate guard
  /// (v2.7.139, step 13). Null when nothing matches. A warning,
  /// never a rejection: the card shows it and Confirm still writes.
  final DuplicateHit? entryDuplicate;

  const BrainAnswer({
    required this.text,
    required this.kind,
    this.viaGemini = false,
    this.viaNvidia = false,
    this.entry,
    this.entryReasoning,
    this.entryDueBefore,
    this.entryDueAfter,
    this.searchResults = const [],
    this.entryDuplicate,
  });
}

/// One customer who still owes the shop, biggest first.
class BrainDebtor {
  final String name;
  final double balance;

  const BrainDebtor({required this.name, required this.balance});
}

/// The questions the on-device brain can answer. The Ask sheet shows
/// these when it does not know a question.
const String brainCapabilitiesText =
    'I can answer these for now: how was today, how was yesterday, '
    'morning brief, who owes me the most, what is due, what do we owe vendors, what is low on stock, '
    'what is still to arrive, is the cash right, how much cash should '
    'I have right now, how much wasool came back, what did we pay, and '
    'how big is the pile. I can also report on the numbers: how much '
    'did I sell last week or this month, what was my best day this '
    'month, how much did I pay to a vendor, how much did I spend on '
    'vendors this week, and how much cash did I take yesterday. I can '
    'also tell you what to order — "what should I order?" — from sales '
    'speed, and whether any vendor raised a price — "did any vendor '
    'raise prices?". You can also find any record by words — "find the '
    'Lays bill from last week", "find Jamshad\'s payments" — and tap a '
    'result to open it. You can also tell me what happened — "Falak '
    'got 5000" — and I will write the entry for you to confirm.';

String _rs(double v) => AppDateUtils.formatCurrency(v);
String _n(double v) => AppDateUtils.formatAmount(v);

/// The drawer (today's cash): the counted take on a closed day, null
/// before the closing count. Never the expected take — an uncounted
/// drawer is unknown, not zero.
double? brainDrawer(BrainDayData d) {
  final a = d.totals.accounting;
  return a.hasClosing ? a.closingCash : null;
}

/// The pile (saved/previous cash): the true balance minus the drawer.
/// On an unclosed day the drawer is the expected take (in minus
/// today's out), so the pile still splits the balance. Null when the
/// balance itself is unknown.
double? brainPile(BrainDayData d) {
  final balance = d.closingCashBalance;
  if (balance == null) return null;
  final a = d.totals.accounting;
  final drawer = a.hasClosing
      ? (a.closingCash ?? 0.0)
      : a.effectiveCashIn - a.todayCashOut;
  return balance - drawer;
}

/// The whole day in one paragraph, computed from the model. The
/// wasool sentence appears only when wasool came back; the same-day
/// clause only when same-day wasool exists; the closing clause only
/// when the day is closed and the balance is known.
String brainSummaryText(BrainDayData d) {
  final a = d.totals.accounting;
  final sale = a.totalSale;
  final wasool = a.khataWasoolCash + a.khataWasoolOnline;
  final sameDay = a.khataWasoolSameDayCash + a.khataWasoolSameDayOnline;
  final out = a.cashOut;
  final closing = d.closingCashBalance;
  final hasActivity = sale != 0 ||
      out != 0 ||
      wasool != 0 ||
      a.hasClosing ||
      a.recordedBills != 0;
  if (!hasActivity) {
    return 'Nothing yet today — no sales, no payments, and no closing '
        'counted. The day starts when the first bill is rung.';
  }
  final buf = StringBuffer();
  buf.write(a.hasClosing
      ? 'Today you sold ${_rs(sale)}.'
      : 'Today so far you sold ${_rs(sale)}.');
  if (wasool > 0) {
    buf.write(' ${_rs(wasool)} of old credit came back');
    if (sameDay > 0) {
      buf.write(' — ${_rs(sameDay)} of it was the loan you gave today '
          'and got back the same day');
    }
    buf.write('.');
  }
  buf.write(' You paid out ${_rs(out)}');
  if (a.hasClosing && closing != null) {
    buf.write(' and closed with ${_rs(closing)} in cash.');
  } else {
    buf.write(' so far. No closing counted yet — count the drawer at '
        'the end of the day and I will check the cash.');
  }
  return buf.toString();
}

/// The nonzero legs of today's-cash out, in the order the day model
/// lists them. Empty when nothing left the drawer today.
String _todayOutLegs(DayAccounting a) {
  final legs = <String>[];
  if (a.todayVendorPayments > 0) {
    legs.add('Vendors ${_n(a.todayVendorPayments)}');
  }
  if (a.todayKhataLoans > 0) {
    legs.add('Loan ${_n(a.todayKhataLoans)}');
  }
  if (a.todayExpenses > 0) {
    legs.add('Expenses ${_n(a.todayExpenses)}');
  }
  if (a.todayDepositOut > 0) {
    legs.add('Deposit ${_n(a.todayDepositOut)}');
  }
  return legs.join(' + ');
}

/// The unbilled-cash workings for one day: counted take plus
/// today's payouts minus billed cash — and, on days before
/// 2026-12-08 only, minus older wasool (the take held it then).
/// From 2026-12-08 the older wasool goes straight to the pile and
/// was never in the drawer (v2.7.115), so it is not subtracted.
/// The pre-cutoff text is pinned by the Dec 7 brain tests.
String _unbilledCashWhy(DayAccounting a) {
  if (!a.hasClosing) {
    return 'No closing counted yet, so there is no unbilled figure.';
  }
  if (countedDrawerHoldsOlderWasool(a.day)) {
    return 'Counted ${_n(a.closingCash ?? 0)} + payouts '
        '${_n(a.todayCashOut)} − billed cash ${_n(a.cashBills)} − '
        'older wasool ${_n(a.khataWasoolOlderCash)} = '
        '${_n(a.extraCashSales)}.';
  }
  return 'Counted ${_n(a.closingCash ?? 0)} + payouts '
      '${_n(a.todayCashOut)} − billed cash ${_n(a.cashBills)} = '
      '${_n(a.extraCashSales)}. Older wasool '
      '${_n(a.khataWasoolOlderCash)} went straight to the pile, '
      'never in the drawer, so it is not subtracted.';
}

/// Why older wasool does not count in the sale: on days before
/// 2026-12-08 it was taken out of the unbilled figure (the take
/// held it); from that day on it goes straight to the pile and was
/// never in the counted drawer (v2.7.115), so it never enters the
/// figure at all.
String _olderWasoolWhy(DayAccounting a) {
  if (countedDrawerHoldsOlderWasool(a.day)) {
    return 'Wasool for older credit is old debt coming back, not '
        'a new sale: it is taken out of the unbilled figure. ';
  }
  return 'Wasool for older credit is old debt coming back, not '
      'a new sale: it goes straight to the pile and was never in '
      'the counted drawer, so it never enters the unbilled figure. ';
}

/// "Today at a glance": the sale, the money in and out, the counted
/// drawer, the closing — each with its workings. An "Online came in"
/// row sits beside "Cash came in" so the glance is complete: the
/// mockup's cash-only rows hid the online side behind another screen.
List<BrainFigure> brainGlanceFigures(BrainDayData d) {
  final a = d.totals.accounting;
  final drawer = brainDrawer(d);
  final pile = brainPile(d);
  final closing = d.closingCashBalance;
  final expectedDrawer =
      a.effectiveCashIn - a.todayCashOut;
  return [
    BrainFigure(
      id: 'sale',
      label: 'Sale today',
      value: a.totalSale,
      whyTitle: 'Why is the sale ${_n(a.totalSale)}?',
      whyBody: a.hasClosing
          ? 'Bills ${_n(a.recordedBills)} (cash ${_n(a.cashBills)} + '
              'online ${_n(a.onlineBills)} + udhaar '
              '${_n(a.udhaarBills)}) + unbilled cash '
              '${_n(a.extraCashSales)} + unbilled online '
              '${_n(a.extraOnlineSales)} = ${_n(a.totalSale)}.'
          : 'No closing counted yet, so the sale is the recorded '
              'bills only: ${_n(a.recordedBills)}.',
    ),
    BrainFigure(
      id: 'cashIn',
      label: 'Cash came in',
      value: a.effectiveCashIn,
      whyTitle: 'Why did ${_n(a.effectiveCashIn)} come in?',
      whyBody: a.hasClosing
          ? 'Bills ${_n(a.cashBills)} + unbilled '
              '${_n(a.extraCashSales)} = ${_n(a.effectiveCashIn)}.'
              '${a.khataWasoolSameDayCash > 0 ? ' The same-day wasool '
                  '${_n(a.khataWasoolSameDayCash)} is already inside '
                  'the unbilled figure, so it is not listed again.' : ''}'
              '${a.khataWasoolOlderCash > 0 ? ' The older wasool '
                  '${_n(a.khataWasoolOlderCash)} went to previous cash '
                  '(the pile), not today\'s cash in.' : ''}'
          : 'Bills ${_n(a.cashBills)} + wasool today '
              '${_n(a.khataWasoolSameDayCash)} = ${_n(a.effectiveCashIn)}. '
              'No closing yet, so there is no unbilled figure.'
              '${a.khataWasoolOlderCash > 0 ? ' The older wasool '
                  '${_n(a.khataWasoolOlderCash)} went to previous cash '
                  '(the pile), not today\'s cash in.' : ''}',
    ),
    BrainFigure(
      id: 'onlineIn',
      label: 'Online came in',
      value: a.effectiveOnlineIn,
      whyTitle: 'Why did ${_n(a.effectiveOnlineIn)} come in online?',
      whyBody: a.hasClosing
          ? 'Bills ${_n(a.onlineBills)} + unbilled '
              '${_n(a.extraOnlineSales)} = ${_n(a.effectiveOnlineIn)}.'
              '${a.khataWasoolSameDayOnline > 0 ? ' The same-day '
                  'wasool ${_n(a.khataWasoolSameDayOnline)} is already '
                  'inside the unbilled figure, so it is not listed '
                  'again.' : ''}'
              '${a.khataWasoolOlderOnline > 0 ? ' The older wasool '
                  '${_n(a.khataWasoolOlderOnline)} went to previous '
                  'cash (the online pool), not today\'s online in.' : ''}'
          : 'Bills ${_n(a.onlineBills)} + wasool today '
              '${_n(a.khataWasoolSameDayOnline)} = '
              '${_n(a.effectiveOnlineIn)}. No closing yet, so there '
              'is no unbilled figure.'
              '${a.khataWasoolOlderOnline > 0 ? ' The older wasool '
                  '${_n(a.khataWasoolOlderOnline)} went to previous '
                  'cash (the online pool), not today\'s online in.' : ''}',
    ),
    BrainFigure(
      id: 'cashOut',
      label: 'Cash went out',
      value: a.cashOut,
      whyTitle: 'Why did ${_n(a.cashOut)} go out?',
      whyBody: 'Today\'s cash ${_n(a.todayCashOut)} + saved cash '
          '${_n(a.savedCashOut)} = ${_n(a.cashOut)}.',
    ),
    BrainFigure(
      id: 'drawer',
      label: 'Cash counted in drawer',
      value: drawer,
      whyTitle: 'Where is the drawer figure from?',
      whyBody: drawer != null
          ? 'You counted ${_rs(drawer)} in the drawer at closing.'
          : 'Not counted yet. Count the drawer at the end of the day '
              'and the closing appears here.',
    ),
    BrainFigure(
      id: 'closing',
      label: 'Closing cash',
      value: closing,
      highlight: true,
      bad: closing != null && closing < 0,
      whyTitle: 'Why is the closing '
          '${closing == null ? 'not known yet' : _n(closing)}?',
      whyBody: closing == null
          ? 'No closing counted yet, so there is no closing balance '
              'to show.'
          : drawer != null && pile != null
              ? 'Drawer ${_n(drawer)} + pile ${_n(pile)} = '
                  '${_n(closing)}.'
              : 'Drawer (expected) ${_n(expectedDrawer)} + pile '
                  '${_n(pile ?? 0)} = ${_n(closing)}. The closing is '
                  'final once you count the drawer.',
    ),
  ];
}

/// "Today's cash vs saved cash": the split the shopkeeper asked for
/// everywhere, with the wasool split beside it. Wasool combines both
/// channels (cash + online) — on a cash-only day that is exactly the
/// cash figure; when online wasool exists the why breaks it out.
List<BrainFigure> brainSplitFigures(BrainDayData d) {
  final a = d.totals.accounting;
  final wasoolToday =
      a.khataWasoolSameDayCash + a.khataWasoolSameDayOnline;
  final wasoolOlder =
      a.khataWasoolOlderCash + a.khataWasoolOlderOnline;
  final todayLegs = _todayOutLegs(a);
  return [
    BrainFigure(
      id: 'todayOut',
      label: 'Paid from today\'s cash',
      value: a.todayCashOut,
      sublabel: todayLegs.isEmpty
          ? 'Nothing paid from today\'s cash yet.'
          : todayLegs,
      whyTitle: 'Why does today\'s cash count in the sale?',
      whyBody: todayLegs.isEmpty
          ? 'Nothing left today\'s drawer yet.'
          : '$todayLegs = ${_n(a.todayCashOut)}. This money left '
              'today\'s drawer, so the sale counts it back in — the '
              'counted cash had to come from sales. Deposits from '
              'today\'s cash count here too, because the money left '
              'the drawer today, just like a vendor payment.',
    ),
    BrainFigure(
      id: 'savedOut',
      label: 'Paid from saved cash',
      value: a.savedCashOut,
      sublabel: 'From the saved pile — never in today\'s sale',
      whyTitle: 'Why doesn\'t saved cash change the sale?',
      whyBody: 'Saved-cash payouts come from the pile, not today\'s '
          'drawer, so they never enter the unbilled figure. '
          '${_n(a.savedCashOut)} went out of the pile today.',
    ),
    BrainFigure(
      id: 'wasoolToday',
      label: 'Wasool — today',
      value: wasoolToday,
      sublabel: 'Loan repaid today — counts in the sale',
      whyTitle: 'Why does today\'s wasool count in the sale?',
      whyBody: 'Wasool for credit given today stays inside the sale: '
          'the counted cash holds it, and only the older wasool is '
          '${countedDrawerHoldsOlderWasool(a.day) ? 'taken out' : 'never in it — it goes straight to the pile'}. '
          '${_n(wasoolToday)} today'
          '${a.khataWasoolSameDayOnline > 0 ? ' (cash '
              '${_n(a.khataWasoolSameDayCash)} + online '
              '${_n(a.khataWasoolSameDayOnline)})' : ''}.',
    ),
    BrainFigure(
      id: 'wasoolOlder',
      label: 'Wasool — older',
      value: wasoolOlder,
      sublabel: 'Old credit — not in today\'s sale',
      whyTitle: 'Why doesn\'t older wasool count in the sale?',
      whyBody: _olderWasoolWhy(a) +
          '${_n(wasoolOlder)} older'
          '${a.khataWasoolOlderOnline > 0 ? ' (cash '
              '${_n(a.khataWasoolOlderCash)} + online '
              '${_n(a.khataWasoolOlderOnline)})' : ''}.',
    ),
  ];
}

/// The Daily Statement (Variant A, v2.7.102): the same figures as the
/// glance and split cards, re-laid as four numbered sections that add
/// up line by line — billed + unbilled = sale, in − out = closing.
/// Every row carries its workings; the section totals are the
/// highlight rows. Nothing here computes a new figure: every value
/// is one of the day model's own fields, so the statement can never
/// disagree with the hero or the glance.
List<BrainFigure> brainStatementSaleFigures(BrainDayData d) {
  final a = d.totals.accounting;
  final legs = <String>[];
  if (a.cashBills > 0) legs.add('Cash bills ${_n(a.cashBills)}');
  if (a.onlineBills > 0) legs.add('Online bills ${_n(a.onlineBills)}');
  if (a.udhaarBills > 0) {
    legs.add('Credit (udhaar) ${_n(a.udhaarBills)}');
  }
  return [
    BrainFigure(
      id: 'billedSales',
      label: 'Billed sales',
      value: a.recordedBills,
      sublabel:
          legs.isEmpty ? 'No bills recorded yet' : legs.join(' + '),
      whyTitle: 'Why are the billed sales ${_n(a.recordedBills)}?',
      whyBody: 'Cash ${_n(a.cashBills)} + online ${_n(a.onlineBills)} + '
          'udhaar ${_n(a.udhaarBills)} = ${_n(a.recordedBills)}.',
    ),
    BrainFigure(
      id: 'unbilledCash',
      label: 'Unbilled cash — sales with no bill',
      value: a.extraCashSales,
      whyTitle: 'Why is the unbilled cash ${_n(a.extraCashSales)}?',
      whyBody: _unbilledCashWhy(a),
    ),
    BrainFigure(
      id: 'unbilledOnline',
      label: 'Unbilled online — sales with no bill',
      value: a.extraOnlineSales,
      whyTitle: 'Why is the unbilled online ${_n(a.extraOnlineSales)}?',
      whyBody: a.hasClosing
          ? 'Counted online ${_n(a.closingOnline ?? 0)} − online '
              'bills ${_n(a.onlineBills)} − older wasool online '
              '${_n(a.khataWasoolOlderOnline)} = '
              '${_n(a.extraOnlineSales)}.'
          : 'No closing counted yet, so there is no unbilled figure.',
    ),
    BrainFigure(
      id: 'totalSale',
      label: 'Total sale',
      value: a.totalSale,
      highlight: true,
      whyTitle: 'Why is the sale ${_n(a.totalSale)}?',
      whyBody: a.hasClosing
          ? 'Bills ${_n(a.recordedBills)} (cash ${_n(a.cashBills)} + '
              'online ${_n(a.onlineBills)} + udhaar '
              '${_n(a.udhaarBills)}) + unbilled cash '
              '${_n(a.extraCashSales)} + unbilled online '
              '${_n(a.extraOnlineSales)} = ${_n(a.totalSale)}.'
          : 'No closing counted yet, so the sale is the recorded '
              'bills only: ${_n(a.recordedBills)}.',
    ),
  ];
}

/// Statement section 2: money into the drawer. The total is the
/// effective cash in — billed cash + unbilled cash. Same-day wasool
/// is already inside the unbilled figure, so it is named in the
/// sublabel, never added again. Older wasool is previous cash (the
/// pile), not today's cash in, so it is named in the total's
/// workings, never added again.
List<BrainFigure> brainStatementCashInFigures(BrainDayData d) {
  final a = d.totals.accounting;
  return [
    BrainFigure(
      id: 'billedCash',
      label: 'Billed cash',
      value: a.cashBills,
      whyTitle: 'Why is the billed cash ${_n(a.cashBills)}?',
      whyBody: 'The bills paid in cash today: ${_n(a.cashBills)}.',
    ),
    BrainFigure(
      id: 'unbilledCash',
      label: 'Unbilled cash — sales with no bill',
      value: a.extraCashSales,
      whyTitle: 'Why is the unbilled cash ${_n(a.extraCashSales)}?',
      whyBody: _unbilledCashWhy(a),
    ),
    BrainFigure(
      id: 'wasoolOlder',
      label: 'Wasool older — old credit back',
      value: a.khataWasoolOlderCash,
      sublabel: a.khataWasoolSameDayCash > 0
          ? 'Same-day wasool ${_n(a.khataWasoolSameDayCash)} is inside '
              'the unbilled figure'
          : 'Old credit coming back — not in today\'s sale',
      whyTitle: 'Why doesn\'t older wasool count in the sale?',
      whyBody: _olderWasoolWhy(a) +
          '${_n(a.khataWasoolOlderCash)} older.',
    ),
    BrainFigure(
      id: 'totalCashIn',
      label: 'Total cash in',
      value: a.effectiveCashIn,
      highlight: true,
      whyTitle: 'Why did ${_n(a.effectiveCashIn)} come in?',
      whyBody: a.hasClosing
          ? 'Bills ${_n(a.cashBills)} + unbilled '
              '${_n(a.extraCashSales)} = ${_n(a.effectiveCashIn)}.'
              '${a.khataWasoolSameDayCash > 0 ? ' The same-day wasool '
                  '${_n(a.khataWasoolSameDayCash)} is already inside '
                  'the unbilled figure, so it is not listed again.' : ''}'
              '${a.khataWasoolOlderCash > 0 ? ' The older wasool '
                  '${_n(a.khataWasoolOlderCash)} went to previous cash '
                  '(the pile), not today\'s cash in.' : ''}'
          : 'Bills ${_n(a.cashBills)} + wasool today '
              '${_n(a.khataWasoolSameDayCash)} = ${_n(a.effectiveCashIn)}. '
              'No closing yet, so there is no unbilled figure.'
              '${a.khataWasoolOlderCash > 0 ? ' The older wasool '
                  '${_n(a.khataWasoolOlderCash)} went to previous cash '
                  '(the pile), not today\'s cash in.' : ''}',
    ),
  ];
}

/// Statement section 3: money out of the drawer, leg by leg, each
/// badged with its source. Only nonzero legs are listed, so the legs
/// always sum to the "From today's cash" row; the saved-cash row and
/// the total always show.
List<BrainFigure> brainStatementCashOutFigures(BrainDayData d) {
  final a = d.totals.accounting;
  final todayLegs = _todayOutLegs(a);
  final figures = <BrainFigure>[];
  if (a.todayVendorPayments > 0) {
    figures.add(BrainFigure(
      id: 'vendorPayments',
      label: 'Vendor payments',
      value: a.todayVendorPayments,
      badge: 'TODAY\'S CASH',
      whyTitle: 'Why do vendor payments count in the sale?',
      whyBody: 'Vendor payments from today\'s drawer: '
          '${_n(a.todayVendorPayments)}. This money left today\'s '
          'drawer, so the sale counts it back in.',
    ));
  }
  if (a.todayKhataLoans > 0) {
    figures.add(BrainFigure(
      id: 'loanGiven',
      label: 'Loan given (khata)',
      value: a.todayKhataLoans,
      badge: 'TODAY\'S CASH',
      whyTitle: 'Why does the loan count in the sale?',
      whyBody: 'Cash loans given from today\'s drawer: '
          '${_n(a.todayKhataLoans)}. This money left today\'s drawer, '
          'so the sale counts it back in.',
    ));
  }
  if (a.todayDepositOut > 0) {
    figures.add(BrainFigure(
      id: 'depositOut',
      label: 'Deposit to online',
      value: a.todayDepositOut,
      badge: 'TODAY\'S CASH',
      whyTitle: 'Why does the deposit count in the sale?',
      whyBody: 'Deposits from today\'s cash count here too, because '
          'the money left the drawer today, just like a vendor '
          'payment: ${_n(a.todayDepositOut)}.',
    ));
  }
  if (a.todayExpenses > 0) {
    figures.add(BrainFigure(
      id: 'expenses',
      label: 'Expenses',
      value: a.todayExpenses,
      badge: 'TODAY\'S CASH',
      whyTitle: 'Why do expenses count in the sale?',
      whyBody: 'Expenses paid from today\'s drawer: '
          '${_n(a.todayExpenses)}. This money left today\'s drawer, '
          'so the sale counts it back in.',
    ));
  }
  figures.add(BrainFigure(
    id: 'fromTodaysCash',
    label: 'From today\'s cash',
    value: a.todayCashOut,
    whyTitle: 'Why does today\'s cash count in the sale?',
    whyBody: todayLegs.isEmpty
        ? 'Nothing left today\'s drawer yet.'
        : '$todayLegs = ${_n(a.todayCashOut)}. This money left '
            'today\'s drawer, so the sale counts it back in — the '
            'counted cash had to come from sales.',
  ));
  figures.add(BrainFigure(
    id: 'savedCashOut',
    label: 'Saved cash out',
    value: a.savedCashOut,
    badge: 'SAVED CASH',
    badgeMuted: true,
    whyTitle: 'Why doesn\'t saved cash change the sale?',
    whyBody: 'Saved-cash payouts come from the pile, not today\'s '
        'drawer, so they never enter the unbilled figure. '
        '${_n(a.savedCashOut)} went out of the pile today.',
  ));
  figures.add(BrainFigure(
    id: 'totalCashOut',
    label: 'Total cash out',
    value: a.cashOut,
    highlight: true,
    whyTitle: 'Why did ${_n(a.cashOut)} go out?',
    whyBody: 'Today\'s cash ${_n(a.todayCashOut)} + saved cash '
        '${_n(a.savedCashOut)} = ${_n(a.cashOut)}.',
  ));
  return figures;
}

/// Statement section 4: what is left. The drawer is the counted
/// take, the pile is the balance minus the drawer, and the closing is
/// their sum — the same drawer + pile = closing the cash-check strip
/// used to show.
List<BrainFigure> brainStatementClosingFigures(BrainDayData d) {
  final a = d.totals.accounting;
  final drawer = brainDrawer(d);
  final pile = brainPile(d);
  final closing = d.closingCashBalance;
  return [
    BrainFigure(
      id: 'drawerCounted',
      label: 'Drawer counted',
      value: drawer,
      whyTitle: 'Where is the drawer figure from?',
      whyBody: drawer != null
          ? 'You counted ${_rs(drawer)} in the drawer at closing.'
          : 'Not counted yet. Count the drawer at the end of the day '
              'and the closing appears here.',
    ),
    BrainFigure(
      id: 'savedPile',
      label: 'Saved pile (app)',
      value: pile,
      bad: pile != null && pile < 0,
      whyTitle: 'Where is the pile figure from?',
      whyBody: pile == null
          ? 'No closing balance yet, so the pile is not known.'
          : 'Closing ${_n(closing ?? 0)} − drawer ${_n(drawer ?? 0)} = '
              '${_n(pile)}. The pile is the saved cash carried from '
              'earlier days.',
    ),
    BrainFigure(
      id: 'closingCash',
      label: 'Closing cash',
      value: closing,
      highlight: true,
      bad: closing != null && closing < 0,
      whyTitle: 'Why is the closing '
          '${closing == null ? 'not known yet' : _n(closing)}?',
      whyBody: closing == null
          ? 'No closing counted yet, so there is no closing balance '
              'to show.'
          : drawer != null && pile != null
              ? 'Drawer ${_n(drawer)} + pile ${_n(pile)} = '
                  '${_n(closing)}.'
              : 'Drawer (expected) '
                  '${_n(a.effectiveCashIn - a.todayCashOut)} + pile '
                  '${_n(pile ?? 0)} = ${_n(closing)}. The closing is '
                  'final once you count the drawer.',
    ),
  ];
}

/// The Daily Statement summary (Variant S1, v2.7.104): the four
/// section totals as one compact card — sale, cash in, cash out,
/// closing. Same figures as the four section totals, no new
/// computation: each line copies its section's total figure, with
/// the short summary label the mockup shows. The detail cards
/// below the summary render the same lists, so the summary can
/// never disagree with the detail it opens.
List<BrainFigure> brainStatementSummaryFigures(BrainDayData d) {
  // Highlight follows the mockup: only the sale and the closing
  // render green and large. The cash in/out section totals carry
  // highlight: true in their own cards, so it is set here
  // explicitly instead of copied.
  BrainFigure asSummary(BrainFigure total, String label, bool highlight) =>
      BrainFigure(
        id: total.id,
        label: label,
        value: total.value,
        highlight: highlight,
        bad: total.bad,
        whyTitle: total.whyTitle,
        whyBody: total.whyBody,
      );
  return [
    asSummary(brainStatementSaleFigures(d).last, 'Total sale', true),
    asSummary(brainStatementCashInFigures(d).last, 'Cash in', false),
    asSummary(brainStatementCashOutFigures(d).last, 'Cash out', false),
    asSummary(brainStatementClosingFigures(d).last, 'Closing cash', true),
  ];
}

/// The Daily Closing SALE detail (v2.7.109): the same legs as the
/// statement's sale section, laid out as the closing card's rows —
/// Recorded POS bills, Unbilled cash, Unbilled online, of which
/// Udhaar — with the card's own headline as the total. The headline
/// is the closing stream's total (or the recorded bills when the
/// stream could not build a model), so the detail can never
/// disagree with the summary line that opens it.
List<BrainFigure> brainClosingSaleFigures(
  DayAccounting a,
  double headlineSale,
) {
  return [
    BrainFigure(
      id: 'recordedBills',
      label: 'Recorded POS bills',
      value: a.recordedBills,
      whyTitle: 'Why are the recorded bills ${_n(a.recordedBills)}?',
      whyBody: 'Cash ${_n(a.cashBills)} + online ${_n(a.onlineBills)} + '
          'udhaar ${_n(a.udhaarBills)} = ${_n(a.recordedBills)}.',
    ),
    BrainFigure(
      id: 'unbilledCash',
      label: 'Unbilled cash',
      value: a.extraCashSales,
      whyTitle: 'Why is the unbilled cash ${_n(a.extraCashSales)}?',
      whyBody: _unbilledCashWhy(a),
    ),
    BrainFigure(
      id: 'unbilledOnline',
      label: 'Unbilled online',
      value: a.extraOnlineSales,
      whyTitle: 'Why is the unbilled online ${_n(a.extraOnlineSales)}?',
      whyBody: a.hasClosing
          ? 'Counted online ${_n(a.closingOnline ?? 0)} − online '
              'bills ${_n(a.onlineBills)} − older wasool online '
              '${_n(a.khataWasoolOlderOnline)} = '
              '${_n(a.extraOnlineSales)}.'
          : 'No closing counted yet, so there is no unbilled figure.',
    ),
    BrainFigure(
      id: 'udhaarBills',
      label: 'of which Udhaar',
      value: a.udhaarBills,
      whyTitle: 'Why is ${_n(a.udhaarBills)} of the bills udhaar?',
      whyBody: 'Goods sold on credit today — part of the recorded '
          'bills, never added again.',
    ),
    BrainFigure(
      id: 'totalSale',
      label: 'Total sale',
      value: headlineSale,
      highlight: true,
      whyTitle: 'Why is the sale ${_n(headlineSale)}?',
      whyBody: a.hasClosing
          ? 'Bills ${_n(a.recordedBills)} (cash ${_n(a.cashBills)} + '
              'online ${_n(a.onlineBills)} + udhaar '
              '${_n(a.udhaarBills)}) + unbilled cash '
              '${_n(a.extraCashSales)} + unbilled online '
              '${_n(a.extraOnlineSales)} = ${_n(headlineSale)}.'
          : 'No closing counted yet, so the sale is the recorded '
              'bills only: ${_n(a.recordedBills)}.',
    ),
  ];
}

/// The Daily Closing summary (v2.7.109): five lines in the statement
/// summary's style — Total sale, Cash in, Cash out, Closing cash,
/// Closing online. The first four ARE the statement's summary lines
/// (same figures, never a second computation), so the two cards can
/// never disagree; the sale line's value is the closing card's own
/// headline, which the day model guarantees equals the statement's
/// sale — and when it does not (the stream could not build a model),
/// the why says so plainly instead of printing a false sum. The
/// online line is the closing record's carried-forward online
/// balance, or null (an em dash) when no closing is counted.
List<BrainFigure> brainClosingSummaryFigures(
  BrainDayData d, {
  required double headlineSale,
  required DailyCashSummary? closingSummary,
}) {
  final a = d.totals.accounting;
  final statement = brainStatementSummaryFigures(d);
  final s = closingSummary;
  final onlineNet =
      s == null ? null : s.effectiveOnlineIn - s.onlineTotalOut;
  var onlineWhy = 'No closing counted yet, so there is no online '
      'balance to show.';
  if (s != null && onlineNet != null) {
    onlineWhy = 'Opening online ${_n(s.openingOnline)} + today net '
        '${_n(onlineNet)}';
    if (s.movementOnlineNet != 0) {
      onlineWhy += ' + pool transfers ${_n(s.movementOnlineNet)}';
    }
    if (s.refundOnlineOut > 0) {
      onlineWhy += ' − refunds ${_n(s.refundOnlineOut)}';
    }
    onlineWhy += ' = ${_n(s.closingOnlineBalance)}.';
  }
  return [
    BrainFigure(
      id: 'totalSale',
      label: 'Total sale',
      value: headlineSale,
      highlight: true,
      whyTitle: 'Why is the sale ${_n(headlineSale)}?',
      whyBody: !a.hasClosing
          ? 'No closing counted yet, so the sale is the recorded '
              'bills only: ${_n(a.recordedBills)}.'
          : headlineSale == a.totalSale
              ? 'Bills ${_n(a.recordedBills)} (cash ${_n(a.cashBills)} + '
                  'online ${_n(a.onlineBills)} + udhaar '
                  '${_n(a.udhaarBills)}) + unbilled cash '
                  '${_n(a.extraCashSales)} + unbilled online '
                  '${_n(a.extraOnlineSales)} = ${_n(headlineSale)}.'
              : 'The closing model could not be built, so the sale is '
                  'the recorded bills only: ${_n(a.recordedBills)}.',
    ),
    statement[1],
    statement[2],
    statement[3],
    BrainFigure(
      id: 'closingOnline',
      label: 'Closing online',
      value: s?.closingOnlineBalance,
      highlight: true,
      whyTitle: s == null
          ? 'Why is the closing online not known yet?'
          : 'Why is the closing online ${_n(s.closingOnlineBalance)}?',
      whyBody: onlineWhy,
    ),
  ];
}

/// The proactive flags, worst first. Every flag cites its exact
/// figures; a flag the model cannot prove is never raised — in
/// particular the pile-gap flag needs a counted pile, and the
/// shortage flags need a closing count.
List<BrainFlag> brainFlags(BrainDayData d) {
  final a = d.totals.accounting;
  final flags = <BrainFlag>[];
  // The self-check (v2.7.117): the brain re-added the day's figures
  // from the raw entries and disagrees with the screen. It comes
  // first — a screen that disagrees with its own entries outranks
  // every other warning. The detail names both figures and never
  // claims which side is right.
  final selfCheck = d.selfCheck;
  if (selfCheck != null && !selfCheck.agrees) {
    flags.add(BrainFlag(
      severity: BrainFlagSeverity.red,
      title: 'My own adding disagrees with the screen',
      question: 'Is the cash right?',
      detail: selfCheck.detail(_rs),
    ));
  }
  // The anomaly alerts (v2.7.126): anything off-pattern the brain
  // noticed — a big drawer or pile gap, a sale or payout far off
  // the recent usual, a vendor overpaid. They come right after the
  // self-check flag: the screen disagreeing with its own entries
  // still outranks them, and they outrank the small-gap flags
  // below. Each names both figures and the reason in plain words.
  for (final anomaly in d.anomalies) {
    flags.add(BrainFlag(
      severity: anomaly.severity == BrainAnomalySeverity.red
          ? BrainFlagSeverity.red
          : BrainFlagSeverity.amber,
      title: anomaly.title,
      question: anomaly.question,
      detail: anomaly.detail,
    ));
  }
  if (a.hasClosing && a.cashShortage > 0) {
    flags.add(BrainFlag(
      severity: BrainFlagSeverity.red,
      title: 'Cash is short by ${_rs(a.cashShortage)}',
      question: 'Is the cash right?',
      detail: 'After today\'s payouts, the recorded bills and older '
          'wasool leave ${_rs(a.expectedTillCash)} that should be in '
          'the drawer, but you counted ${_rs(a.closingCash ?? 0)}. '
          '${_rs(a.cashShortage)} is missing — check the drawer '
          'before you close the day.',
    ));
  }
  if (a.hasClosing && a.onlineShortage > 0) {
    flags.add(BrainFlag(
      severity: BrainFlagSeverity.red,
      title: 'Online is short by ${_rs(a.onlineShortage)}',
      question: 'Is the cash right?',
      detail: 'The online bills and older wasool leave '
          '${_rs(a.expectedTillOnline)} that should have come in, but '
          'the counted online is ${_rs(a.closingOnline ?? 0)}. '
          '${_rs(a.onlineShortage)} is missing.',
    ));
  }
  final pile = brainPile(d);
  if (pile != null && pile < 0) {
    flags.add(BrainFlag(
      severity: BrainFlagSeverity.red,
      title: 'The saved pile is short by ${_rs(-pile)}',
      question: 'How big is the pile?',
      detail: 'Saved-cash payouts of ${_rs(a.savedCashOut)} went out, '
          'but the pile cannot fund that much — it is ${_rs(-pile)} '
          'short. Check the saved-cash payouts.',
    ));
  }
  if (d.countedPile != null &&
      pile != null &&
      (d.countedPile! - pile).abs() > 0.005) {
    final diff = d.countedPile! - pile;
    flags.add(BrainFlag(
      severity: BrainFlagSeverity.amber,
      title: 'The saved pile does not match your count',
      question: 'How big is the pile?',
      detail: 'The app says ${_rs(pile)}, but you counted '
          '${_rs(d.countedPile!)}. That is ${_rs(diff.abs())} '
          '${diff > 0 ? 'extra' : 'less'} in hand. It is not in the '
          'sale.',
    ));
  }
  // The due reminders (v2.7.128): what is owed and getting old —
  // a khata balance past 7 days, a vendor order past 7 days.
  // They come last: money owed is less urgent than money missing,
  // so the banner shows a shortage or a disagreement first. Each
  // names the person, the amount and the age in plain words.
  for (final reminder in d.dueReminders) {
    flags.add(BrainFlag(
      severity: reminder.severity == BrainDueReminderSeverity.red
          ? BrainFlagSeverity.red
          : BrainFlagSeverity.amber,
      title: reminder.title,
      question: reminder.question,
      detail: reminder.detail,
    ));
  }
  // Smart ordering (v2.7.132): what to order, from whom, when
  // items run out — from sales speed. Last of all: an item running
  // out is less urgent than money missing or money owed. Red when
  // out of stock, amber otherwise; each names the item, the time
  // left and the vendor in plain words.
  final smartOrder = d.smartOrder;
  if (smartOrder != null) {
    for (final item in smartOrder.order) {
      flags.add(BrainFlag(
        severity: item.outOfStock
            ? BrainFlagSeverity.red
            : BrainFlagSeverity.amber,
        title: item.title,
        question: item.question,
        detail: item.detail,
      ));
    }
  }
  // Vendor price watch (v2.7.135): which vendors raised which
  // prices on their latest bills. After the smart ordering — a
  // price rise is the least urgent thing the brain flags. Red for
  // a steep hike (25% or more), amber otherwise; each names the
  // vendor, the item, the old price and the new price.
  final priceWatch = d.priceWatch;
  if (priceWatch != null) {
    for (final raise in priceWatch.raises) {
      flags.add(BrainFlag(
        severity: raise.steep
            ? BrainFlagSeverity.red
            : BrainFlagSeverity.amber,
        title: raise.title,
        question: raise.question,
        detail: raise.detail,
      ));
    }
  }
  return flags;
}

/// The cash-check strip: drawer + pile = closing, in one line. Null
/// when the day has no closing to check.
String? brainCashCheckText(BrainDayData d) {
  if (!d.totals.accounting.hasClosing) return null;
  final drawer = brainDrawer(d);
  final pile = brainPile(d);
  final closing = d.closingCashBalance;
  if (drawer == null || pile == null || closing == null) return null;
  return 'Cash check: drawer ${_n(drawer)} + pile ${_n(pile)} = '
      'closing ${_n(closing)}.';
}

/// True when the cash check passes: a closing exists and nothing is
/// short. The strip stays green only then.
bool brainCashCheckOk(BrainDayData d) {
  final a = d.totals.accounting;
  return a.hasClosing && a.cashShortage <= 0 && a.onlineShortage <= 0;
}

/// The pile-match confirmation, when the shopkeeper counted the pile
/// and it agrees with the app. Null when there is no counted pile
/// (the dashboard shows the "count the pile" prompt instead) or when
/// it disagrees (the mismatch is a flag, not a confirmation).
String? brainPileMatchText(BrainDayData d) {
  final pile = brainPile(d);
  if (d.countedPile == null || pile == null) return null;
  if ((d.countedPile! - pile).abs() > 0.005) return null;
  return 'Pile check: you counted ${_rs(d.countedPile!)}, the app '
      'says ${_rs(pile)} — they match.';
}

/// The customers who owe the most, biggest first. Groups the ledger
/// by customer (id + quick name, so a name-only quick ledger never
/// merges into another customer's), LOAN adds, PAYMENT subtracts —
/// the same ledger semantics as [khataBalanceFromEntries]. Only
/// positive balances rank: a customer who overpaid is not a debtor.
List<BrainDebtor> brainTopDebtors(BrainDayData d, {int count = 3}) {
  final byKey = <String, double>{};
  final quickNames = <String, String>{};
  for (final e in d.khata) {
    final key = '${e.customerId}::${e.quickName.trim().toLowerCase()}';
    byKey[key] =
        (byKey[key] ?? 0) + (e.isPayment ? -e.amount : e.amount);
    if (e.quickName.trim().isNotEmpty) {
      quickNames[key] = e.quickName.trim();
    }
  }
  final out = <BrainDebtor>[];
  for (final entry in byKey.entries) {
    if (entry.value <= 0) continue;
    final id = entry.key.split('::').first;
    final name = d.customerNames[id] ??
        quickNames[entry.key] ??
        'Customer $id';
    out.add(BrainDebtor(name: name, balance: entry.value));
  }
  out.sort((x, y) => y.balance.compareTo(x.balance));
  return out.take(count).toList();
}

/// Everything customers still owe, across all debtors.
double brainTotalUdhaar(BrainDayData d) {
  final byKey = <String, double>{};
  for (final e in d.khata) {
    final key = '${e.customerId}::${e.quickName.trim().toLowerCase()}';
    byKey[key] =
        (byKey[key] ?? 0) + (e.isPayment ? -e.amount : e.amount);
  }
  var total = 0.0;
  for (final v in byKey.values) {
    if (v > 0) total += v;
  }
  return total;
}

/// The compact day snapshot Gemini may read when the on-device
/// intents do not cover a question. Figures only — no raw ledger,
/// no customer list beyond the top debtors.
String brainDaySnapshot(BrainDayData d) {
  final a = d.totals.accounting;
  final top = brainTopDebtors(d, count: 5);
  final buf = StringBuffer()
    ..writeln('Today\'s figures (Rs.):')
    ..writeln('Total sale ${_n(a.totalSale)} (bills ${_n(a.recordedBills)}, '
        'unbilled cash ${_n(a.extraCashSales)}, unbilled online '
        '${_n(a.extraOnlineSales)})')
    ..writeln('Cash in ${_n(a.effectiveCashIn)}, online in '
        '${_n(a.effectiveOnlineIn)}, cash out ${_n(a.cashOut)} '
        '(today\'s cash ${_n(a.todayCashOut)}, saved cash '
        '${_n(a.savedCashOut)})')
    ..writeln('Wasool cash ${_n(a.khataWasoolCash)} (today '
        '${_n(a.khataWasoolSameDayCash)}, older '
        '${_n(a.khataWasoolOlderCash)}), wasool online '
        '${_n(a.khataWasoolOnline)}')
    ..writeln('Drawer counted '
        '${brainDrawer(d) == null ? 'not counted yet' : _n(brainDrawer(d)!)}'
        ', pile ${brainPile(d) == null ? 'unknown' : _n(brainPile(d)!)}'
        ', closing '
        '${d.closingCashBalance == null ? 'unknown' : _n(d.closingCashBalance!)}')
    ..writeln('Cash shortage ${_n(a.cashShortage)}, online shortage '
        '${_n(a.onlineShortage)}')
    ..writeln('Closing recorded: ${a.hasClosing}')
    ..writeln('Customers owe in total ${_n(brainTotalUdhaar(d))}. '
        'Biggest debtors: ${top.isEmpty ? 'none' : top.map((e) => '${e.name} ${_n(e.balance)}').join(', ')}.');
  return buf.toString();
}

// --- Ask: on-device intents ------------------------------------------

const _cashCheckWords = {
  'cash right',
  'cash theek',
  'cash sahi',
  'cash check',
  'is the cash',
  'tally',
  'hisab',
};

/// "How much cash should I have right now" — cash on hand (v2.7.119).
/// Dispatched after the wasool check: "kitna cash wasool hua?" is a
/// wasool question, not a balance question. "Is the cash right" is a
/// check, "how much cash should I have" is a balance.
const _cashOnHandWords = {
  'cash should i have',
  'cash should have',
  'how much cash should',
  'cash in hand',
  'kitna cash',
  'cash do i have',
  'cash do we have',
  'how much cash have',
};

const _debtorsWords = {
  'who owes',
  'owes me',
  'owes',
  'sab se zyada',
  'zyada udhaar',
  'kitna udhaar',
  'kis ka udhaar',
  'udhaar',
  // v2.7.130, natural-language reports: "who is my biggest
  // debtor?" is the same ranking as "who owes me the most" — the
  // answer already names the biggest first.
  'biggest debtor',
  'biggest udhaar',
  'top debtor',
  'largest debtor',
  'sab se bara udhaar',
};

/// "What is due?" — what is owed and getting old (v2.7.128).
/// Answered from the due reminders, the same data the watch banner
/// reminds from — never a fresh guess.
const _dueWords = {
  'what is due',
  'whats due',
  'what is overdue',
  'overdue',
  'kya due',
  'kitna due',
  'due hai',
  'payment due',
  'is anything due',
  'anything due',
};

/// "Morning brief" / "how was yesterday?" — the morning brief
/// (v2.7.129): yesterday's close, who owes, what's low, what's
/// due, and any live flags, from the same brief the dashboard card
/// shows. Checked before the yesterday intent on purpose: "how was
/// yesterday?" is the brief, not just the close — other yesterday
/// questions ("yesterday's sale?", "yesterday cash?") keep the
/// existing answer.
const _morningBriefWords = {
  'morning brief',
  'morning briefing',
  'how was yesterday',
  'good morning',
  'subah',
};

const _wasoolWords = {
  'wasool',
  'wasooli',
  'jama',
  'recovered',
  'wapas aaya',
  'collection',
};

const _pileWords = {
  'pile',
  'saved cash',
  'bacha hua',
  'bacha',
};

const _saleWords = {
  'sale',
  'bikri',
  'kitni sale',
  'how much did we sell',
  'sold',
};

/// Natural-language reports (v2.7.130): windowed questions about
/// the shop's numbers. Sale words for the windowed report — "how
/// much did I sell last week?" has no "sale" in it, so "sell" must
/// match too. Checked with a window only; a bare sale question
/// keeps the existing today's-sale answer below. "Last week" and
/// "this week" both mean the last 7 days, and the answer always
/// states the range, so the shopkeeper sees exactly which days
/// counted.
const _reportSaleWords = {
  'sale',
  'sell',
  'sold',
  'bikri',
  'bika',
};

/// Cash taken is a flow, not a balance: what came into the drawer.
/// Checked before the yesterday intent and before cash-on-hand on
/// purpose — "how much cash did I take yesterday?" is a flow
/// question, not the yesterday summary and not the balance.
const _cashTakenWords = {
  'take',
  'took',
  'taken',
  'came in',
  'aaya',
  'aai',
  'liya',
  'mila',
};

BrainReportWindow? _reportWindow(String q) {
  if (q.contains('last week') ||
      q.contains('this week') ||
      q.contains('past week') ||
      q.contains('pichla hafta')) {
    return BrainReportWindow.last7;
  }
  if (q.contains('this month') || q.contains('is mahine')) {
    return BrainReportWindow.thisMonth;
  }
  if (q.contains('last month') || q.contains('pichla mahina')) {
    return BrainReportWindow.lastMonth;
  }
  if (q.contains('yesterday') || q.contains('kal')) {
    return BrainReportWindow.yesterday;
  }
  if (q.contains('today') || q.contains('aaj')) {
    return BrainReportWindow.today;
  }
  return null;
}

const BrainAnswer _reportsNotLoaded = BrainAnswer(
  text: 'I haven\'t loaded the past days yet — open the dashboard '
      'and ask again.',
  kind: BrainAnswerKind.report,
);

/// The vendor's name, as the shopkeeper said it, from a "how much
/// did I pay to <vendor>?" question: the question words and the
/// window words are stripped, and what is left is the name. The
/// reports module scores every contiguous run of those words
/// against the vendor names, so "falak naz" still matches when the
/// question said "falak".
List<String> _reportVendorNameWords(String q) {
  var rest = q;
  for (final phrase in [
    'how much did i pay to',
    'how much did we pay to',
    'how much did i pay',
    'how much did we pay',
    'how much paid to',
    'last week',
    'this week',
    'past week',
    'this month',
    'last month',
    'pichla hafta',
    'pichla mahina',
    'kitna diya',
  ]) {
    rest = rest.replaceAll(phrase, ' ');
  }
  const fillers = {
    'how',
    'much',
    'did',
    'i',
    'we',
    'pay',
    'paid',
    'to',
    'ko',
    'kitna',
    'diya',
    'for',
    'the',
    'is',
    'ka',
    'ki',
    'in',
    'on',
    'vendor',
    'vendors',
    'this',
    'last',
    'week',
    'month',
    'today',
    'yesterday',
    'aaj',
    'kal',
    'amount',
    'total',
    'paisa',
    'paise',
    'rs',
  };
  return rest
      .split(' ')
      .where((w) => w.isNotEmpty && !fillers.contains(w))
      .toList();
}

/// Search by words (v2.7.137): "find the Lays bill from last
/// week", "find Jamshad's payments", "find the 5000 sale on
/// Tuesday". Null when the question is not a search — the caller
/// falls through to the other intents. The results ride on the
/// answer, most recent first, at most 5, each opening its own
/// screen; a question with no match says so plainly, never an
/// invented record.
BrainAnswer? _searchAnswer(BrainDayData d, String q) {
  final parsed = brainSearchParse(q, d.day);
  if (parsed == null) return null;
  final results = brainSearch(
    BrainSearchInput(
      day: d.day,
      sales: d.sales,
      khata: d.khata,
      customerNames: d.customerNames,
      orders: d.orders,
      expenses: d.expenses,
      movements: d.movements,
      adjustments: d.adjustments,
    ),
    parsed,
  );
  return BrainAnswer(
    text: brainSearchAnswerText(results, parsed),
    kind: BrainAnswerKind.search,
    searchResults: results,
  );
}

/// A natural-language report (v2.7.130), or null when the question
/// is not a reports question — the caller then tries the existing
/// intents. Order inside: best day, sale over a window, vendor
/// spend, paid to a named vendor, cash taken. Every answer states
/// the figure and the range it covers; a report with no data says
/// the figures are not loaded yet, never a zero as a fact.
BrainAnswer? _reportsAnswer(BrainDayData d, String q) {
  final input = BrainReportsInput(
    day: d.day,
    todayTotals: d.totals,
    yesterdayTotals: d.shop?.yesterdayTotals,
    recentDays: d.recentDays,
    historyStart: d.historyStart,
    orders: d.orders,
  );
  // 1. Best day — "what was my best day this month?"
  if (q.contains('best day')) {
    final window = _reportWindow(q) ?? BrainReportWindow.thisMonth;
    if (d.recentDays.isEmpty) return _reportsNotLoaded;
    final best = reportBestDay(input, window);
    if (best == null) {
      return BrainAnswer(
        text: 'No sales in ${brainReportWindowLabel(window)} yet.',
        kind: BrainAnswerKind.report,
      );
    }
    return BrainAnswer(text: best.text, kind: BrainAnswerKind.report);
  }
  // 2. Sale over a window — "how much did I sell last week?"
  // Only the multi-day windows: "yesterday" and "today" keep the
  // existing yesterday/today answers below.
  if (_hasAny(q, _reportSaleWords)) {
    final window = _reportWindow(q);
    if (window != null &&
        (window == BrainReportWindow.last7 ||
            window == BrainReportWindow.thisMonth ||
            window == BrainReportWindow.lastMonth)) {
      final report = reportSaleWindow(input, window);
      if (report == null) return _reportsNotLoaded;
      return BrainAnswer(
        text: report.text,
        kind: BrainAnswerKind.report,
      );
    }
  }
  // 3. Vendor spend over a window — "how much did I spend on
  // vendors this week?" Before the vendor-due check on purpose:
  // this asks what was PAID, not what is OWED.
  if ((q.contains('vendor') && _hasAny(q, {'spend', 'spent'})) ||
      q.contains('vendor payments') ||
      q.contains('pay vendors') ||
      q.contains('paid vendors') ||
      q.contains('pay to vendors') ||
      q.contains('paid to vendors')) {
    final window = _reportWindow(q) ?? BrainReportWindow.thisMonth;
    final range = brainReportWindowRange(window, d.day);
    final total = reportVendorSpend(input, window);
    if (total <= 0.005) {
      return BrainAnswer(
        text: 'No vendor payments in '
            '${brainReportWindowLabel(window)} '
            '(${brainReportRangeLabel(range.start, range.end)}).',
        kind: BrainAnswerKind.report,
      );
    }
    return BrainAnswer(
      text: 'In ${brainReportWindowLabel(window)} '
          '(${brainReportRangeLabel(range.start, range.end)}) you paid '
          'vendors ${_rs(total)}.',
      kind: BrainAnswerKind.report,
    );
  }
  // 4. Paid to a named vendor — "how much did I pay to Falak?"
  // A question with no name words is not a vendor question: it
  // falls through to the existing payout answer below.
  if (_hasAny(q, {'pay', 'paid', 'diya'}) &&
      (q.contains(' to ') || q.contains(' ko '))) {
    final nameWords = _reportVendorNameWords(q);
    if (nameWords.isNotEmpty) {
      final window = _reportWindow(q) ?? BrainReportWindow.thisMonth;
      final report = reportVendorPaid(input, nameWords, window);
      return BrainAnswer(
        text: report.text,
        kind: BrainAnswerKind.report,
      );
    }
  }
  // 5. Cash taken — "how much cash did I take yesterday?" A flow,
  // not a balance: what came into the drawer. Today and yesterday
  // read the day totals directly, with the legs stated; a
  // multi-day window sums the history rows.
  if (q.contains('cash') && _hasAny(q, _cashTakenWords)) {
    final window = _reportWindow(q) ?? BrainReportWindow.today;
    final taken = reportCashTaken(input, window);
    if (taken == null) {
      return const BrainAnswer(
        text: 'I haven\'t loaded those figures yet — open the '
            'dashboard and ask again.',
        kind: BrainAnswerKind.report,
      );
    }
    if (window == BrainReportWindow.today ||
        window == BrainReportWindow.yesterday) {
      final a = window == BrainReportWindow.today
          ? d.totals.accounting
          : d.shop!.yesterdayTotals!.accounting;
      final legs = <String>[];
      if (a.cashBills > 0.005) {
        legs.add('bills ${_rs(a.cashBills)}');
      }
      if (a.extraCashSales > 0.005) {
        legs.add('unbilled ${_rs(a.extraCashSales)}');
      }
      if (a.khataWasoolSameDayCash > 0.005) {
        legs.add('same-day wasool ${_rs(a.khataWasoolSameDayCash)}');
      }
      final when =
          window == BrainReportWindow.today ? 'Today' : 'Yesterday';
      final buf = StringBuffer('$when ${_rs(taken)} cash came in');
      if (legs.isNotEmpty) buf.write(' — ${legs.join(' + ')}');
      buf.write('.');
      return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.report);
    }
    final range = brainReportWindowRange(window, d.day);
    return BrainAnswer(
      text: 'In ${brainReportWindowLabel(window)} '
          '(${brainReportRangeLabel(range.start, range.end)}) '
          '${_rs(taken)} cash came in.',
      kind: BrainAnswerKind.report,
    );
  }
  return null;
}

const _outWords = {
  'paid out',
  'kharcha',
  'kitna kharcha',
  'payments',
  'kitna diya',
  'did we pay',
};

/// Yesterday's figures — checked before today's sale/out intents so
/// "yesterday's sale?" never answers with today.
const _yesterdayWords = {
  'yesterday',
  'kal ka',
  'kal ki',
  'kal',
};

/// "What should I order?" — smart ordering (v2.7.132): what to
/// order, from whom, when items run out, from sales speed.
/// Checked before the stock intent on purpose: "what is running
/// out?" is an ordering question, not just a low-stock list — the
/// answer names the vendor and the days left, and the low-stock
/// list still answers "what is low on stock?".
const _orderWords = {
  'what should i order',
  'what should we order',
  'what to order',
  'what do i need to order',
  'what do we need to order',
  'need to order',
  'anything to order',
  'what should i buy',
  'kya order karna',
  'running out',
  'khatam ho raha',
};

/// Stock on the shelf — a named item, or what is running low.
const _stockWords = {
  'stock',
  'khatam',
  'kam hai',
  'out of stock',
  'what is low',
  'whats low',
  'low stock',
};

/// What the shop owes its vendors.
const _vendorDueWords = {
  'vendor',
  'supplier',
  'dues',
  'kitna dena',
  'dena hai',
  'who do we owe',
  'we owe',
  'payable',
};

/// "Did any vendor raise prices?" — vendor price watch (v2.7.135):
/// which vendors raised which prices on their latest bills.
/// Checked before the vendor-due intent on purpose: "did any
/// vendor raise prices?" is a price question, not a dues question
/// — "what do we owe vendors" still answers with the vendor totals.
const _priceWatchWords = {
  'raise prices',
  'raised prices',
  'price increase',
  'price hike',
  'price raised',
  'price up',
  'price change',
  'mehnga',
  'mehanga',
  'rate barh',
  'rate increase',
};

/// Orders still to arrive.
const _pendingWords = {
  'pending',
  'delivery',
  'deliveries',
  'aane wala',
  'order pending',
  'not received',
  'kab aayega',
  'arrive',
  'still to come',
};

const _summaryWords = {
  'how was today',
  'aaj',
  'today',
  'kaisa',
  'summary',
  'din kaisa',
  'how was',
  'kya haal',
};

String _normQuestion(String q) => q
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool _hasAny(String q, Set<String> words) =>
    words.any((w) => q.contains(w));

/// True when the question is about who owes the shop — the caller
/// loads customer names before answering, so the debtor names resolve.
bool brainLooksLikeDebtorsQuestion(String question) =>
    _hasAny(_normQuestion(question), _debtorsWords);

BrainAnswer _cashCheckAnswer(BrainDayData d) {
  final a = d.totals.accounting;
  if (!a.hasClosing) {
    return const BrainAnswer(
      text: 'No closing counted yet, so I can\'t check the cash — count '
          'the drawer at the end of the day and I will check it then.',
      kind: BrainAnswerKind.cashCheck,
    );
  }
  final flags = brainFlags(d);
  if (flags.isNotEmpty) {
    final first = flags.first;
    return BrainAnswer(
      text: 'No — ${first.title}. ${first.detail}',
      kind: BrainAnswerKind.cashCheck,
    );
  }
  final drawer = brainDrawer(d);
  final pile = brainPile(d);
  final closing = d.closingCashBalance;
  if (drawer == null || pile == null || closing == null) {
    return const BrainAnswer(
      text: 'The closing counted online only, so I can\'t check the '
          'cash drawer — count the drawer and I will check it.',
      kind: BrainAnswerKind.cashCheck,
    );
  }
  return BrainAnswer(
    text: 'Yes — the cash adds up. You counted ${_rs(drawer)} in the '
        'drawer, and drawer ${_n(drawer)} + pile ${_n(pile)} = '
        'closing ${_n(closing)}.',
    kind: BrainAnswerKind.cashCheck,
  );
}

/// Cash on hand right now (v2.7.119): the carried-forward balance,
/// split drawer + pile. When the day has a history row the balance is
/// the row's true balance (the Daily Cash summary's, corrections and
/// movements folded in); on a closed day the drawer is the counted
/// take, on an open day it is the expected take (in minus today's
/// out), so the pile still splits the balance — the same split as
/// [brainPile]. On an empty morning (no row yet) the balance is
/// opening + today's flows, mirroring the day model's own balance
/// identity (opening + cash in + older wasool − cash out, plus the
/// today's-cash deposits with no closing); movements and corrections
/// are not in the model, so a deposit on a row-less morning is the
/// one gap — once the day has any sale or closing, the row's balance
/// covers it. Never invents: with no opening and no activity it says
/// so instead of quoting zero as cash in hand.
BrainAnswer _cashOnHandAnswer(BrainDayData d) {
  final a = d.totals.accounting;
  final balance = d.closingCashBalance;
  if (balance != null) {
    final drawer = brainDrawer(d);
    final pile = brainPile(d);
    if (drawer != null && pile != null) {
      return BrainAnswer(
        text: 'You should have ${_rs(balance)} cash right now — '
            'drawer ${_rs(drawer)} + pile ${_rs(pile)}.',
        kind: BrainAnswerKind.cashOnHand,
      );
    }
    // Open day: the drawer is the expected take, so the pile still
    // splits the balance. "About" because the drawer is expected,
    // not counted yet.
    final expectedDrawer = a.effectiveCashIn - a.todayCashOut;
    return BrainAnswer(
      text: 'You should have ${_rs(balance)} cash right now — about '
          '${_rs(expectedDrawer)} in the drawer and '
          '${_rs(balance - expectedDrawer)} saved in the pile.',
      kind: BrainAnswerKind.cashOnHand,
    );
  }
  final onHand = a.openingCash +
      a.effectiveCashIn +
      a.khataWasoolOlderCash -
      a.cashOut +
      (a.hasClosing ? 0.0 : a.todayDepositOut);
  if (onHand.abs() < 0.005 &&
      a.openingCash.abs() < 0.005 &&
      a.effectiveCashIn.abs() < 0.005) {
    return const BrainAnswer(
      text: 'Nothing recorded yet today, and the day opened at Rs. 0 — '
          'no cash to count yet.',
      kind: BrainAnswerKind.cashOnHand,
    );
  }
  return BrainAnswer(
    text: 'You should have ${_rs(onHand)} cash right now — the day '
        'opened at ${_rs(a.openingCash)}, ${_rs(a.effectiveCashIn)} '
        'came in and ${_rs(a.cashOut)} went out.',
    kind: BrainAnswerKind.cashOnHand,
  );
}

BrainAnswer _debtorsAnswer(BrainDayData d) {
  final top = brainTopDebtors(d, count: 3);
  if (top.isEmpty) {
    return const BrainAnswer(
      text: 'Nobody owes anything right now — every khata is clear.',
      kind: BrainAnswerKind.debtors,
    );
  }
  final buf = StringBuffer(
      'The most is ${top.first.name} — ${_rs(top.first.balance)} still '
      'to pay.');
  if (top.length > 1) {
    buf.write(' Then ${top.sublist(1).map((e) => '${e.name} '
        '${_rs(e.balance)}').join(', ')}.');
  }
  buf.write(' In total, customers owe ${_rs(brainTotalUdhaar(d))}.');
  return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.debtors);
}

/// "What is due?" (v2.7.128): what is owed and getting old, from
/// the due reminders — the person, the amount and the age, oldest
/// first. When nothing is past due it says so, and still states
/// what is owed in total, so silence is never mistaken for a
/// clear ledger.
BrainAnswer _dueAnswer(BrainDayData d) {
  final reminders = d.dueReminders;
  if (reminders.isEmpty) {
    final owed = brainTotalUdhaar(d);
    final vendorDue = d.shop?.totalVendorDue ?? 0;
    final buf = StringBuffer('Nothing is past due right now.');
    if (owed > 0 || vendorDue > 0) {
      buf.write(' Customers still owe ${_rs(owed)}');
      if (vendorDue > 0) {
        buf.write(' and you owe vendors ${_rs(vendorDue)}');
      }
      buf.write(', but none of it is old enough to chase yet.');
    }
    return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.due);
  }
  final buf = StringBuffer('Past due: ');
  buf.write(reminders
      .take(3)
      .map((r) =>
          '${r.name} ${_rs(r.balance)}, ${r.ageDays} days old')
      .join('; '));
  buf.write('.');
  if (reminders.length > 3) {
    buf.write(' And ${reminders.length - 3} more.');
  }
  return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.due);
}

/// The morning brief for this day (v2.7.129): the same brief the
/// dashboard card shows, built from this day data — yesterday's
/// figures from the shop context, the due reminders, the stock
/// list, the vendor dues, and the live flags. The flags are the
/// [brainFlags] titles; the brief module drops the ones the
/// owes/due sections already named, so no flag is repeated.
BrainMorningBrief brainMorningBriefForDay(BrainDayData d) {
  final shop = d.shop;
  final ya = shop?.yesterdayTotals?.accounting;
  return brainMorningBrief(BrainMorningBriefInput(
    day: d.day,
    yesterdaySale: ya?.totalSale,
    yesterdayClosingCash: shop?.yesterdayClosingCash,
    yesterdayDrawer: ya?.closingCash,
    yesterdayCountedPile: shop?.yesterdayCountedPile,
    yesterdayClosingOnline: shop?.yesterdayClosingOnline,
    dueReminders: d.dueReminders,
    lowStock: (shop?.lowStock ?? const [])
        .map((s) => (name: s.name, stock: s.stock))
        .toList(),
    outOfStockCount: shop?.outOfStockCount ?? 0,
    stockLoaded: shop?.stockLoaded ?? false,
    vendorDues: (shop?.vendorDues ?? const [])
        .map((v) => (name: v.name, due: v.due))
        .toList(),
    totalVendorDue: shop?.totalVendorDue ?? 0,
    allFlagTitles: brainFlags(d).map((f) => f.title).toList(),
  ));
}

/// Answer [question] from the live day data, on-device. Returns
/// [BrainAnswerKind.unknown] when no intent covers it — the caller
/// then tries Gemini (when a key is saved) and otherwise shows
/// [brainCapabilitiesText]. Never writes, never moves money.
/// The understood-entry sentence for the Confirm card (v2.7.110),
/// with the reasoning in plain words. [dueBefore] is what was owed
/// before this entry, when the caller could read it — the vendor due
/// for a vendor payment, the khata balance for wasool/loan. When it
/// is null the sentence claims no due and shows no arithmetic.
/// [dueAfter] is what will be owed after the entry, when known.
({String sentence, String? reasoning, double? dueAfter})
    brainEntrySentence(ParsedCommand p, {double? dueBefore}) {
  final amt = p.amount ?? 0;
  final amtRs = _rs(amt);
  switch (p.action) {
    case CommandAction.vendorPayment:
      if (dueBefore == null) {
        return (
          sentence: 'Pay ${p.entityName} $amtRs (${p.method ?? 'Cash'}).',
          reasoning: null,
          dueAfter: null,
        );
      }
      final after = dueBefore - amt;
      if (after < 0) {
        return (
          sentence:
              'Pay ${p.entityName} $amtRs (${p.method ?? 'Cash'}) — that is more than you owe them.',
          reasoning:
              'You owe them ${_rs(dueBefore)}, so this is ${_rs(-after)} over the due. Check before confirming.',
          dueAfter: after,
        );
      }
      return (
        sentence: 'Pay ${p.entityName} $amtRs (${p.method ?? 'Cash'}).',
        reasoning:
            'You owe them ${_rs(dueBefore)}. A payment drops what you owe — ${_n(dueBefore)} − ${_n(amt)} = ${_n(after)}.',
        dueAfter: after,
      );
    case CommandAction.khataWasool:
      // v2.7.120: the method is shown only when the words named
      // it. No channel named means the card asks Cash or Online —
      // the sentence must not silently claim Cash.
      final methodSuffix = p.method == null ? '' : ' (${p.method})';
      if (dueBefore == null) {
        return (
          sentence: '${p.entityName} paid back $amtRs$methodSuffix.',
          reasoning: null,
          dueAfter: null,
        );
      }
      final after = dueBefore - amt;
      if (after < 0) {
        return (
          sentence:
              '${p.entityName} paid back $amtRs$methodSuffix — that is more than they owe.',
          reasoning:
              'They owe ${_rs(dueBefore)}, so this is ${_rs(-after)} over what they owe. Check before confirming.',
          dueAfter: after,
        );
      }
      return (
        sentence: '${p.entityName} paid back $amtRs$methodSuffix.',
        reasoning:
            'They owe ${_rs(dueBefore)}. A wasool drops what they owe — ${_n(dueBefore)} − ${_n(amt)} = ${_n(after)}.',
        dueAfter: after,
      );
    case CommandAction.khataLoan:
      if (dueBefore == null) {
        return (
          sentence: 'Give ${p.entityName} $amtRs on udhaar (${p.method ?? 'Cash'}).',
          reasoning: null,
          dueAfter: null,
        );
      }
      final after = dueBefore + amt;
      return (
        sentence: 'Give ${p.entityName} $amtRs on udhaar (${p.method ?? 'Cash'}).',
        reasoning:
            'They owe ${_rs(dueBefore)}. Giving on credit adds to it — ${_n(dueBefore)} + ${_n(amt)} = ${_n(after)}.',
        dueAfter: after,
      );
    case CommandAction.vendorOrder:
      if (p.billLines.isEmpty) {
        return (
          sentence: 'Order $amtRs of goods from ${p.entityName}.',
          reasoning: null,
          dueAfter: null,
        );
      }
      // v2.7.133, step 10: a photographed bill. The sentence names
      // the lines; the reasoning carries the checks — the lines
      // against the bill's total, the lines the photo would not
      // give up, and a total that came from the lines. A mismatch
      // is a warning, never a silent adjustment: the total written
      // is the bill's read total.
      final linesTotal = p.billLines.fold<double>(
          0, (sum, line) => sum + (line.amount ?? 0));
      final mismatch =
          p.amount != null && (p.amount! - linesTotal).abs() > 1;
      final unread =
          p.billLines.where((line) => line.amount == null).toList();
      final vendor = p.entityName ?? 'the vendor';
      final parts = <String>[];
      if (mismatch) {
        parts.add(
            'The lines add to ${_rs(linesTotal)} but the bill says $amtRs — check before confirming.');
      }
      if (p.billTotalFromLines) {
        parts.add(
            'The bill total could not be read, so the total is the lines added up.');
      }
      if (unread.isNotEmpty) {
        parts.add(
            'Could not read: ${unread.map((line) => line.name).join(', ')} — those lines are not added; add them by hand.');
      }
      return (
        sentence:
            'Add a bill of $amtRs from $vendor — ${p.billLines.length} lines from the photo.',
        reasoning: parts.isEmpty ? null : parts.join(' '),
        dueAfter: null,
      );
    case CommandAction.vendorBill:
      return (
        sentence: 'Add a bill of $amtRs to ${p.entityName}\'s order.',
        reasoning: null,
        dueAfter: null,
      );
    case CommandAction.expense:
      return (
        sentence: 'Record $amtRs spent on ${p.entityName} (${p.method ?? 'Cash'}).',
        reasoning: null,
        dueAfter: null,
      );
    case CommandAction.sale:
      // v2.7.122, step 4: the sentence states the price source, so
      // the shopkeeper can check it before Confirming — "at Rs 250
      // each, as you said" when the words named the total, "at the
      // catalog price" when they did not. A method the words never
      // named is not claimed; the card asks Cash or Online. A stock
      // warning rides in the reasoning, never as a refusal — the
      // shopkeeper may still sell what is left on the shelf.
      final item = p.saleItems.isNotEmpty ? p.saleItems.first : null;
      final qty = item?.quantity ?? 1;
      final name = item?.productName ?? p.entityName ?? 'item';
      final unit = item == null
          ? ''
          : ' at ${_rs(item.unitPrice)} each${item.priceFromWords ? ', as you said' : ', the catalog price'}';
      final isKhata = p.method != null && isKhataPaymentMethod(p.method!);
      final methodSuffix = p.method == null
          ? ''
          : isKhata
              ? ' on udhaar to ${p.saleCustomerName ?? 'the customer'}'
              : ' (${p.method})';
      final stockNote = item != null && item.stock < item.quantity
          ? 'Only ${item.stock} in stock — selling $qty takes it below zero. Check the shelf before confirming.'
          : null;
      final sentence = 'Sell $qty × $name for $amtRs$unit$methodSuffix.';
      if (isKhata && dueBefore != null) {
        final after = dueBefore + amt;
        final dueReasoning =
            'They owe ${_rs(dueBefore)}. This sale adds to it — ${_n(dueBefore)} + ${_n(amt)} = ${_n(after)}.';
        return (
          sentence: sentence,
          reasoning: stockNote == null ? dueReasoning : '$stockNote $dueReasoning',
          dueAfter: after,
        );
      }
      return (
        sentence: sentence,
        reasoning: stockNote,
        dueAfter: null,
      );
    case CommandAction.unknown:
      return (sentence: p.preview, reasoning: null, dueAfter: null);
  }
}

/// Which item a "how much stock of X?" question names, from the
/// lowercased stock map. Exact name first, then a name containing the
/// asked words. Null when the question names nothing on the shelf —
/// the caller then answers with the low-stock list instead.
String? brainStockNameFromQuestion(
    String question, Map<String, int> stockByName) {
  var rest = _normQuestion(question);
  for (final w in [
    'how much stock of',
    'how much stock',
    'kitna stock',
    'stock',
    'kitna',
    'hai',
    'ka',
    'ki',
    'ko',
    'of',
    'the',
  ]) {
    rest = rest.replaceAll(w, ' ');
  }
  rest = rest.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (rest.isEmpty) return null;
  if (stockByName.containsKey(rest)) return rest;
  for (final name in stockByName.keys) {
    if (name.contains(rest)) return name;
  }
  return null;
}

BrainAnswer brainAnswerQuestion(String question, BrainDayData d) {
  final a = d.totals.accounting;
  final q = _normQuestion(question);
  if (q.isEmpty) {
    return const BrainAnswer(
      text: brainCapabilitiesText,
      kind: BrainAnswerKind.unknown,
    );
  }
  // The morning brief first (v2.7.129): "morning brief" and "how
  // was yesterday?" are the brief, not just the close — the same
  // brief the dashboard card shows. Other yesterday questions
  // keep the existing answer below.
  if (_hasAny(q, _morningBriefWords)) {
    final brief = brainMorningBriefForDay(d);
    if (!brief.hasYesterday) {
      return const BrainAnswer(
        text: 'I have not loaded yesterday\'s figures yet — open the '
            'dashboard and ask again.',
        kind: BrainAnswerKind.brief,
      );
    }
    return BrainAnswer(text: brief.text, kind: BrainAnswerKind.brief);
  }
  // Search by words (v2.7.137): "find the Lays bill from last
  // week", "find Jamshad's payments", "find the 5000 sale on
  // Tuesday". Before the reports on purpose: a "find" verb means
  // find the record, not a total — and before the sale/out intents,
  // whose word sets would catch 'sale' and 'payments' and answer
  // with today's figures instead of the record. The raw question
  // goes in, not the normalised one: normalising strips commas,
  // so "5,000" would read as an amount of 5 — the parser owns its
  // own normalising.
  final search = _searchAnswer(d, question);
  if (search != null) return search;
  // Natural-language reports (v2.7.130): windowed questions about
  // the shop's numbers — last week's sale, the best day, vendor
  // payments, cash taken. Before the yesterday check on purpose:
  // "how much cash did I take yesterday?" is a cash-taken report,
  // not the yesterday summary — and before the vendor-due check,
  // so "how much did I spend on vendors?" answers with what was
  // paid, not what is owed.
  final report = _reportsAnswer(d, q);
  if (report != null) return report;
  // Yesterday first: "yesterday's sale?" must never answer with today.
  if (_hasAny(q, _yesterdayWords)) {
    final shop = d.shop;
    final y = shop?.yesterdayTotals;
    if (y == null) {
      return const BrainAnswer(
        text: 'I have not loaded yesterday\'s figures yet — open the '
            'dashboard and ask again.',
        kind: BrainAnswerKind.summary,
      );
    }
    final ya = y.accounting;
    final buf = StringBuffer(
        'Yesterday\'s sale was ${_rs(ya.totalSale)}.');
    if (shop?.yesterdayClosingCash != null) {
      // Both closings are the history row's carried-forward
      // balances (v2.7.112): the cash you still have is the closing
      // cash balance, and the online is the closing online balance.
      // The counted pile is never added — the closing already
      // includes the pile.
      final closingCash = shop!.yesterdayClosingCash!;
      buf.write(' The day closed with ${_rs(closingCash)} cash');
      if (shop.yesterdayClosingOnline != null) {
        buf.write(' and ${_rs(shop.yesterdayClosingOnline!)} online');
      }
      buf.write('.');
      // The cash carried over, split so the shopkeeper can see it:
      // drawer (yesterday's counted take) + pile (balance minus
      // drawer). Only when the take is known — never invented.
      final drawer = ya.closingCash;
      if (drawer != null) {
        final appPile = closingCash - drawer;
        buf.write(' That cash is drawer ${_rs(drawer)} + pile '
            '${_rs(appPile)}.');
        // A counted pile that disagrees with the app's pile is
        // stated in words, on its own — it never moves a figure.
        final counted = shop.yesterdayCountedPile;
        if (counted != null && (counted - appPile).abs() > 0.005) {
          final diff = counted - appPile;
          buf.write(' You counted ${_rs(counted)} for the pile, the '
              'app says ${_rs(appPile)} — ${_rs(diff.abs())} '
              '${diff > 0 ? 'more' : 'less'} in hand.');
        }
      }
    }
    return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.summary);
  }
  // Smart ordering (v2.7.132): "what should I order?" — what to
  // order, from whom, when items run out, from sales speed. Before
  // the stock intent: "what is running out?" is an ordering
  // question, and the answer names the vendor and the days left.
  if (_hasAny(q, _orderWords)) {
    return BrainAnswer(
      text: brainSmartOrderAnswerText(d.smartOrder),
      kind: BrainAnswerKind.order,
    );
  }
  // Stock: a named item, else what is running low.
  if (_hasAny(q, _stockWords)) {
    final shop = d.shop;
    if (shop == null || !shop.stockLoaded) {
      return const BrainAnswer(
        text: 'I have not read the stock list yet — open the dashboard '
            'and ask again.',
        kind: BrainAnswerKind.summary,
      );
    }
    final named = brainStockNameFromQuestion(q, shop.stockByName);
    if (named != null) {
      final qty = shop.stockByName[named]!;
      final display = named
          .split(' ')
          .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
          .join(' ');
      return BrainAnswer(
        text: '$display: $qty in stock.',
        kind: BrainAnswerKind.summary,
      );
    }
    if (shop.lowStock.isEmpty && shop.outOfStockCount == 0) {
      return const BrainAnswer(
        text: 'Nothing is low right now — everything is above 15.',
        kind: BrainAnswerKind.summary,
      );
    }
    final low = shop.lowStock
        .take(5)
        .map((s) => '${s.name} (${s.stock})')
        .join(', ');
    final buf = StringBuffer('Running low: $low.');
    if (shop.outOfStockCount > 0) {
      buf.write(' ${shop.outOfStockCount} item'
          '${shop.outOfStockCount == 1 ? ' is' : 's are'} out of stock.');
    }
    return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.summary);
  }
  // Vendor price watch (v2.7.135): "did any vendor raise prices?"
  // — which vendors raised which prices on their latest bills.
  // Before the vendor-due intent: a price question is not a dues
  // question, and "what do we owe vendors" must still answer with
  // the vendor totals.
  if (_hasAny(q, _priceWatchWords)) {
    return BrainAnswer(
      text: brainPriceWatchAnswerText(d.priceWatch),
      kind: BrainAnswerKind.priceWatch,
    );
  }
  // What the shop owes its vendors.
  if (_hasAny(q, _vendorDueWords)) {
    final shop = d.shop;
    if (shop == null) {
      return const BrainAnswer(
        text: 'I have not loaded the vendor dues yet — open the '
            'dashboard and ask again.',
        kind: BrainAnswerKind.summary,
      );
    }
    if (shop.vendorDues.isEmpty) {
      return const BrainAnswer(
        text: 'No vendor dues are open right now — nothing to pay.',
        kind: BrainAnswerKind.summary,
      );
    }
    final top = shop.vendorDues
        .take(3)
        .map((v) => '${v.name} ${_rs(v.due)}')
        .join(', ');
    return BrainAnswer(
      text: 'You owe vendors ${_rs(shop.totalVendorDue)} in total — '
          'most of it $top.',
      kind: BrainAnswerKind.summary,
    );
  }
  // What is due (v2.7.128): what is owed and getting old, from the
  // due reminders — after the vendor-due check on purpose, so "what
  // do we owe vendors" still answers with the vendor totals.
  if (_hasAny(q, _dueWords)) {
    return _dueAnswer(d);
  }
  // Deliveries still to arrive.
  if (_hasAny(q, _pendingWords)) {
    final shop = d.shop;
    if (shop == null) {
      return const BrainAnswer(
        text: 'I have not loaded the pending orders yet — open the '
            'dashboard and ask again.',
        kind: BrainAnswerKind.summary,
      );
    }
    if (shop.pendingDeliveries.isEmpty) {
      return const BrainAnswer(
        text: 'Nothing is waiting to arrive — every order is received.',
        kind: BrainAnswerKind.summary,
      );
    }
    final top = shop.pendingDeliveries
        .take(3)
        .map((p) => p.label)
        .join('; ');
    final extra = shop.pendingDeliveries.length - 3;
    final buf = StringBuffer('Still to arrive: $top.');
    if (extra > 0) buf.write(' And $extra more.');
    return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.summary);
  }
  if (_hasAny(q, _cashCheckWords) || q == 'cash') {
    return _cashCheckAnswer(d);
  }
  if (_hasAny(q, _debtorsWords)) return _debtorsAnswer(d);
  if (_hasAny(q, _wasoolWords)) {
    final total = a.khataWasoolCash + a.khataWasoolOnline;
    final sameDay = a.khataWasoolSameDayCash + a.khataWasoolSameDayOnline;
    final older = a.khataWasoolOlderCash + a.khataWasoolOlderOnline;
    return BrainAnswer(
      text: '${_rs(total)} of old credit came back today — ${_rs(sameDay)} '
          'for credit given today, which counts in the sale, and '
          '${_rs(older)} for older credit, which does not.',
      kind: BrainAnswerKind.wasool,
    );
  }
  // Cash on hand (v2.7.119): "much cash should i have right now?"
  // is a balance, not a check — answer it from the figures, never
  // from Gemini. After the wasool check on purpose: "kitna cash
  // wasool hua?" is a wasool question, not a balance question.
  if (_hasAny(q, _cashOnHandWords)) {
    return _cashOnHandAnswer(d);
  }
  if (_hasAny(q, _pileWords)) {
    final pile = brainPile(d);
    if (pile == null) {
      return const BrainAnswer(
        text: 'No closing counted yet, so there is no pile to show.',
        kind: BrainAnswerKind.pile,
      );
    }
    final buf = StringBuffer('The saved pile is ${_rs(pile)} — closing '
        '${_rs(d.closingCashBalance!)} minus the drawer '
        '${_rs(brainDrawer(d) ?? a.effectiveCashIn - a.todayCashOut)}.');
    if (d.countedPile != null) {
      buf.write(' You counted ${_rs(d.countedPile!)}.');
    }
    return BrainAnswer(text: buf.toString(), kind: BrainAnswerKind.pile);
  }
  if (_hasAny(q, _saleWords)) {
    return BrainAnswer(
      text: 'Today\'s sale is ${_rs(a.totalSale)}: bills '
          '${_rs(a.recordedBills)} + unbilled cash '
          '${_rs(a.extraCashSales)} + unbilled online '
          '${_rs(a.extraOnlineSales)}.',
      kind: BrainAnswerKind.sale,
    );
  }
  if (_hasAny(q, _outWords)) {
    return BrainAnswer(
      text: 'You paid out ${_rs(a.cashOut)} in cash today — '
          '${_rs(a.todayCashOut)} from today\'s cash and '
          '${_rs(a.savedCashOut)} from saved cash.',
      kind: BrainAnswerKind.out,
    );
  }
  if (q.contains('closing')) {
    final closing = d.closingCashBalance;
    if (closing == null) {
      return const BrainAnswer(
        text: 'No closing counted yet.',
        kind: BrainAnswerKind.closing,
      );
    }
    return BrainAnswer(
      text: 'Closing cash is ${_rs(closing)}: drawer '
          '${_rs(brainDrawer(d) ?? a.effectiveCashIn - a.todayCashOut)} '
          '+ pile ${_rs(brainPile(d) ?? 0)}.',
      kind: BrainAnswerKind.closing,
    );
  }
  if (_hasAny(q, _summaryWords)) {
    return BrainAnswer(
      text: brainSummaryText(d),
      kind: BrainAnswerKind.summary,
    );
  }
  return const BrainAnswer(
    text: brainCapabilitiesText,
    kind: BrainAnswerKind.unknown,
  );
}
