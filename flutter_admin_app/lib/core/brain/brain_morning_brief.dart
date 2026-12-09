/// The brain's morning brief (v2.7.129, step 7 of the deep-AI
/// program, third item of the extended program): each morning the
/// brain gives a short plain-words brief — yesterday's close, who
/// owes, what's low, what's due, and any live flags.
///
/// Design — stated plainly:
///
/// 1. A summary, not a new calculation. Every figure is one the
///    dashboard already computed: yesterday's close from the
///    history row (the same two balances the yesterday intent
///    quotes, split drawer + pile the same way), who owes and
///    what's due from the due reminders, what's low from the shop
///    context, the flags from [brainFlags]. No new math, no LLM
///    guessing — the brief can never disagree with the screen it
///    came from.
/// 2. When it appears: on the first dashboard load of the day,
///    once per day, dismissible, never a push. The date it was
///    last shown is stored in secure storage
///    ([MorningBriefPrefs]); the date is recorded when it first
///    appears, so a restart the same morning never shows it
///    twice. A morning with no yesterday figures to report still
///    shows the brief — its close line says the figures aren't
///    loaded yet, never a zero as a fact.
/// 3. Order: (1) yesterday's close, (2) who owes — past-due
///    khata, worst first, (3) what's low on stock, (4) what's
///    due — vendor dues, (5) flags. A section with nothing to say
///    says so plainly ("Nothing is past due", "Nothing is low",
///    "Nothing owed to vendors", "The figures all check out") —
///    silence is never mistaken for a clear ledger.
/// 4. No duplication: the flags line names only the flags the
///    owes/due sections did not already name (self-check, anomaly
///    alerts, shortage, pile) — a due reminder appears once, in
///    its own section, never twice in one brief. The flags list
///    uses the reminder titles verbatim, so the match is exact.
/// 5. It never moves money, writes an entry or messages anyone —
///    it only tells the owner, and the owner decides what to do.
///
/// The module is pure (no streams, no Firebase) and takes its own
/// input, like the due reminders and the anomaly alerts: the
/// caller ([brainMorningBriefForDay] in ai_brain.dart) maps a
/// [BrainDayData] onto it, so this file never imports the brain
/// itself and the Ask answer and the dashboard card read the same
/// brief from the same code.
library;

import 'package:ssmart_pos_admin/core/brain/brain_due_reminders.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';

String _rs(double v) => AppDateUtils.formatCurrency(v);
String _n(double v) => AppDateUtils.formatAmount(v);

/// One section of the brief, in the order it is read: yesterday's
/// close, who owes, what's low, what's due, flags.
class BrainMorningBriefSection {
  final String label;
  final String text;

  const BrainMorningBriefSection({
    required this.label,
    required this.text,
  });
}

/// The brief itself: the day it is for, whether yesterday has
/// figures to report, and its five sections in reading order.
class BrainMorningBrief {
  final DateTime day;
  final DateTime yesterday;

  /// True when yesterday's totals were loaded — false only when
  /// the caller had no yesterday at all, and the close line then
  /// says the figures aren't loaded yet.
  final bool hasYesterday;

  final List<BrainMorningBriefSection> sections;

  const BrainMorningBrief({
    required this.day,
    required this.yesterday,
    required this.hasYesterday,
    required this.sections,
  });

  /// The whole brief as plain text — the same lines the dashboard
  /// card renders, so the Ask answer and the card can never differ.
  String get text =>
      sections.map((s) => '${s.label}: ${s.text}').join('\n');
}

/// Everything the brief needs, as plain values. The caller maps
/// them from the live day data — yesterday's figures from the
/// history row, the reminders, the shop context, the flags.
class BrainMorningBriefInput {
  final DateTime day;

  /// Yesterday's sale, or null when yesterday's totals were never
  /// loaded.
  final double? yesterdaySale;

  /// Yesterday's closing cash balance (the history row's), or null
  /// when it was never counted.
  final double? yesterdayClosingCash;

  /// Yesterday's counted drawer take, or null when the day has no
  /// closing record — the drawer/pile split is stated only then.
  final double? yesterdayDrawer;

  /// The pile the shopkeeper counted by hand for yesterday, or
  /// null when they did not count it — stated apart, never added.
  final double? yesterdayCountedPile;

  /// Yesterday's closing online balance (the history row's), or
  /// null when it was never counted.
  final double? yesterdayClosingOnline;

  /// Every live due reminder (khata and vendor), worst first.
  /// The brief lists the khata ones under "who owes"; the vendor
  /// ones are covered by the vendor-dues section.
  final List<BrainDueReminder> dueReminders;

  /// Items low on the shelf, lowest stock first.
  final List<({String name, int stock})> lowStock;

  /// How many items are out of stock entirely.
  final int outOfStockCount;

  /// True when the catalog was read. False means the stock section
  /// is unknown, not empty — the brief says so instead of
  /// claiming nothing is low.
  final bool stockLoaded;

  /// What the shop owes each vendor, biggest first.
  final List<({String name, double due})> vendorDues;

  /// Everything vendors are still owed, in total.
  final double totalVendorDue;

  /// Every live flag's title, in the order [brainFlags] raises
  /// them. The brief drops the ones the owes/due sections already
  /// named (a due reminder's title), so no flag is repeated.
  final List<String> allFlagTitles;

  const BrainMorningBriefInput({
    required this.day,
    this.yesterdaySale,
    this.yesterdayClosingCash,
    this.yesterdayDrawer,
    this.yesterdayCountedPile,
    this.yesterdayClosingOnline,
    this.dueReminders = const [],
    this.lowStock = const [],
    this.outOfStockCount = 0,
    this.stockLoaded = false,
    this.vendorDues = const [],
    this.totalVendorDue = 0,
    this.allFlagTitles = const [],
  });
}

String _ageWords(int days) => days == 1 ? '1 day old' : '$days days old';

/// The morning brief for [input]. Pure: no streams, no Firebase.
/// Every figure is quoted from the input, never computed — the
/// only arithmetic is the drawer + pile split, which restates the
/// closing balance the history row already holds.
BrainMorningBrief brainMorningBrief(BrainMorningBriefInput input) {
  final day = DateTime(input.day.year, input.day.month, input.day.day);
  final yesterday = day.subtract(const Duration(days: 1));
  final sections = <BrainMorningBriefSection>[];

  // 1. Yesterday's close — the same words the yesterday intent
  // uses, so the two can never disagree. The counted pile is
  // stated apart when it differs from the app's pile; it is never
  // added to the closing.
  final sale = input.yesterdaySale;
  final closingCash = input.yesterdayClosingCash;
  final String closeText;
  if (sale == null) {
    closeText = "Yesterday's figures aren't loaded yet.";
  } else if (closingCash == null) {
    closeText = 'Sale ${_rs(sale)}. The closing wasn\'t counted yet.';
  } else {
    final buf = StringBuffer(
        'Sale ${_rs(sale)}. Closed with ${_rs(closingCash)} cash');
    final closingOnline = input.yesterdayClosingOnline;
    if (closingOnline != null) {
      buf.write(' and ${_rs(closingOnline)} online');
    }
    buf.write('.');
    final drawer = input.yesterdayDrawer;
    if (drawer != null) {
      final pile = closingCash - drawer;
      buf.write(' That cash is drawer ${_rs(drawer)} + pile '
          '${_rs(pile)}.');
      final counted = input.yesterdayCountedPile;
      if (counted != null && (counted - pile).abs() > 0.005) {
        final diff = counted - pile;
        buf.write(' You counted ${_rs(counted)} for the pile, the '
            'app says ${_rs(pile)} — ${_rs(diff.abs())} '
            '${diff > 0 ? 'more' : 'less'} in hand.');
      }
    }
    closeText = buf.toString();
  }
  sections.add(BrainMorningBriefSection(
    label: "Yesterday's close",
    text: closeText,
  ));

  // 2. Who owes — past-due khata only, worst first (the reminders
  // arrive in that order), top 3. A settled ledger says so
  // plainly; the full debtor list is the "who owes me?" answer,
  // not this section.
  final pastDueKhata = input.dueReminders
      .where((r) => r.kind == BrainDueReminderKind.khata)
      .take(3)
      .toList();
  sections.add(BrainMorningBriefSection(
    label: 'Who owes',
    text: pastDueKhata.isEmpty
        ? 'Nothing is past due.'
        : pastDueKhata
                .map((r) =>
                    '${r.name} ${_rs(r.balance)}, ${_ageWords(r.ageDays)}')
                .join('; ') +
            '.',
  ));

  // 3. What's low — the catalog's own rule, via the shop context.
  // An unloaded stock list says so; it never claims nothing is low.
  final String lowText;
  if (!input.stockLoaded) {
    lowText = 'Stock list not loaded yet.';
  } else if (input.lowStock.isEmpty && input.outOfStockCount == 0) {
    lowText = 'Nothing is low right now.';
  } else {
    final parts = <String>[];
    if (input.lowStock.isNotEmpty) {
      parts.add('Low: ${input.lowStock.map((e) => '${e.name} (${e.stock})').join(', ')}');
    }
    if (input.outOfStockCount > 0) {
      parts.add(input.outOfStockCount == 1
          ? '1 item is out of stock'
          : '${input.outOfStockCount} items are out of stock');
    }
    lowText = parts.join('. ') + '.';
  }
  sections.add(BrainMorningBriefSection(
    label: "What's low",
    text: lowText,
  ));

  // 4. What's due — what the shop owes its vendors, total and
  // biggest first, the same words the vendor-due intent uses.
  final dues = input.vendorDues.take(3).toList();
  sections.add(BrainMorningBriefSection(
    label: "What's due",
    text: dues.isEmpty
        ? 'Nothing owed to vendors.'
        : 'You owe vendors ${_rs(input.totalVendorDue)} in total — '
            'most of it ${dues.map((v) => '${v.name} ${_rs(v.due)}').join(', ')}.',
  ));

  // 5. Flags — every live flag the owes/due sections did not
  // already name. A due reminder's title is dropped by exact
  // match (the flags list uses the reminder titles verbatim), so
  // a reminder appears once, in its own section, never twice.
  final reminderTitles = {
    for (final r in input.dueReminders) r.title,
  };
  final flagTitles = input.allFlagTitles
      .where((t) => !reminderTitles.contains(t))
      .toList();
  sections.add(BrainMorningBriefSection(
    label: 'Flags',
    text: flagTitles.isEmpty
        ? 'The figures all check out.'
        : flagTitles.join('; ') + '.',
  ));

  return BrainMorningBrief(
    day: day,
    yesterday: yesterday,
    hasYesterday: sale != null,
    sections: sections,
  );
}

/// The storage key for the date the brief was last shown, as
/// yyyy-MM-dd. Pure, so the once-a-day rule is testable without
/// storage.
String morningBriefDateKey(DateTime day) =>
    '${day.year}-${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// True when the brief may show today: it has never been shown, or
/// it was last shown on another day. The dashboard records the date
/// when the brief first appears, so a restart the same morning
/// never shows it twice.
bool morningBriefShouldShow(DateTime today, String? lastShownDate) {
  if (lastShownDate == null) return true;
  return lastShownDate != morningBriefDateKey(today);
}
