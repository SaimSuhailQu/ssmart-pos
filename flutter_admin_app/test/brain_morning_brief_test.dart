import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/brain/brain_due_reminders.dart';
import 'package:ssmart_pos_admin/core/brain/brain_morning_brief.dart';

// Seeded morning: today is Dec 9, yesterday is Dec 8 — the locked
// figures (sale 27,770, closing 22,320 cash = drawer 19,980 + pile
// 2,340, online 17,400).
final _dec9 = DateTime(2026, 12, 9);

BrainDueReminder _reminder({
  required BrainDueReminderKind kind,
  required String name,
  required double balance,
  required int ageDays,
}) {
  final red = ageDays > 30;
  return BrainDueReminder(
    kind: kind,
    severity: red
        ? BrainDueReminderSeverity.red
        : BrainDueReminderSeverity.amber,
    name: name,
    balance: balance,
    ageDays: ageDays,
    title: kind == BrainDueReminderKind.khata
        ? '$name still owes Rs. ${balance.toStringAsFixed(0)} — $ageDays days old'
        : 'You still owe $name Rs. ${balance.toStringAsFixed(0)} — $ageDays days old',
    question: 'Who owes me?',
    detail: 'detail',
  );
}

BrainMorningBriefInput _seeded({
  List<BrainDueReminder> dueReminders = const [],
  List<({String name, int stock})> lowStock = const [],
  int outOfStockCount = 0,
  bool stockLoaded = true,
  List<({String name, double due})> vendorDues = const [],
  double totalVendorDue = 0,
  List<String> allFlagTitles = const [],
  double? yesterdaySale = 27770,
  double? yesterdayClosingCash = 22320,
  double? yesterdayDrawer = 19980,
  double? yesterdayCountedPile,
  double? yesterdayClosingOnline = 17400,
}) {
  return BrainMorningBriefInput(
    day: _dec9,
    yesterdaySale: yesterdaySale,
    yesterdayClosingCash: yesterdayClosingCash,
    yesterdayDrawer: yesterdayDrawer,
    yesterdayCountedPile: yesterdayCountedPile,
    yesterdayClosingOnline: yesterdayClosingOnline,
    dueReminders: dueReminders,
    lowStock: lowStock,
    outOfStockCount: outOfStockCount,
    stockLoaded: stockLoaded,
    vendorDues: vendorDues,
    totalVendorDue: totalVendorDue,
    allFlagTitles: allFlagTitles,
  );
}

void main() {
  group('morning brief — v2.7.129', () {
    test('a seeded morning names all four with the right figures', () {
      final brief = brainMorningBrief(_seeded(
        dueReminders: [
          _reminder(
            kind: BrainDueReminderKind.khata,
            name: 'Shoaib Ries',
            balance: 5000,
            ageDays: 8,
          ),
        ],
        lowStock: [(name: 'Sugar', stock: 3)],
        outOfStockCount: 1,
        vendorDues: [(name: 'Falak Naz', due: 8800)],
        totalVendorDue: 8800,
        allFlagTitles: [
          'The saved pile is short by Rs. 1,000',
          'Shoaib Ries still owes Rs. 5000 — 8 days old',
        ],
      ));
      expect(brief.hasYesterday, isTrue);
      expect(brief.day, DateTime(2026, 12, 9));
      expect(brief.yesterday, DateTime(2026, 12, 8));
      expect(brief.sections.length, 5);
      // Yesterday's close: the Dec 8 locked figures, drawer + pile.
      expect(
        brief.sections[0].label,
        "Yesterday's close",
      );
      expect(
        brief.sections[0].text,
        'Sale Rs. 27,770. Closed with Rs. 22,320 cash and Rs. 17,400 '
        'online. That cash is drawer Rs. 19,980 + pile Rs. 2,340.',
      );
      // Who owes: the past-due khata, worst first, with the age.
      expect(brief.sections[1].label, 'Who owes');
      expect(
        brief.sections[1].text,
        'Shoaib Ries Rs. 5,000, 8 days old.',
      );
      // What's low: the low item and the out-of-stock count.
      expect(brief.sections[2].label, "What's low");
      expect(
        brief.sections[2].text,
        'Low: Sugar (3). 1 item is out of stock.',
      );
      // What's due: the vendor total and the biggest due.
      expect(brief.sections[3].label, "What's due");
      expect(
        brief.sections[3].text,
        'You owe vendors Rs. 8,800 in total — most of it Falak Naz '
        'Rs. 8,800.',
      );
      // Flags: the pile flag is named; the due reminder is NOT
      // repeated — it already has its own section above.
      expect(brief.sections[4].label, 'Flags');
      expect(
        brief.sections[4].text,
        'The saved pile is short by Rs. 1,000.',
      );
      expect(brief.text, isNot(contains('Shoaib Ries still owes')));
      // The brief's figures are the input figures, exactly.
      expect(brief.text, contains('Rs. 27,770'));
      expect(brief.text, contains('Rs. 22,320'));
      expect(brief.text, contains('Rs. 17,400'));
    });

    test('a quiet morning says so plainly, section by section', () {
      final brief = brainMorningBrief(_seeded());
      expect(brief.sections[1].text, 'Nothing is past due.');
      expect(brief.sections[2].text, 'Nothing is low right now.');
      expect(brief.sections[3].text, 'Nothing owed to vendors.');
      expect(brief.sections[4].text, 'The figures all check out.');
    });

    test('a vendor past-due is not listed under who owes', () {
      final brief = brainMorningBrief(_seeded(
        dueReminders: [
          _reminder(
            kind: BrainDueReminderKind.vendor,
            name: 'Falak Naz',
            balance: 8800,
            ageDays: 9,
          ),
        ],
        allFlagTitles: [
          'You still owe Falak Naz Rs. 8800 — 9 days old',
        ],
      ));
      expect(brief.sections[1].text, 'Nothing is past due.');
      // And its flag is dropped too — the vendor section names it.
      expect(brief.sections[4].text, 'The figures all check out.');
    });

    test('no yesterday figures: the close line says so, never zero', () {
      final brief = brainMorningBrief(_seeded(
        yesterdaySale: null,
        yesterdayClosingCash: null,
        yesterdayDrawer: null,
        yesterdayClosingOnline: null,
      ));
      expect(brief.hasYesterday, isFalse);
      expect(
        brief.sections[0].text,
        "Yesterday's figures aren't loaded yet.",
      );
      expect(brief.text, isNot(contains('Rs. 0')));
    });

    test('a sale with no closing counted says so, never a zero close',
        () {
      final brief = brainMorningBrief(_seeded(
        yesterdayClosingCash: null,
        yesterdayDrawer: null,
        yesterdayClosingOnline: null,
      ));
      expect(
        brief.sections[0].text,
        "Sale Rs. 27,770. The closing wasn't counted yet.",
      );
    });

    test('a counted pile that disagrees is stated apart, never added',
        () {
      // The Dec 7 numbers: closing 16,810, drawer 12,320, app pile
      // 4,490, counted 6,000 — the 1,510 gap. Never 22,810.
      final brief = brainMorningBrief(_seeded(
        yesterdaySale: 28330,
        yesterdayClosingCash: 16810,
        yesterdayDrawer: 12320,
        yesterdayCountedPile: 6000,
        yesterdayClosingOnline: 14400,
      ));
      expect(
        brief.sections[0].text,
        'Sale Rs. 28,330. Closed with Rs. 16,810 cash and Rs. 14,400 '
        'online. That cash is drawer Rs. 12,320 + pile Rs. 4,490. '
        'You counted Rs. 6,000 for the pile, the app says Rs. 4,490 '
        '— Rs. 1,510 more in hand.',
      );
      expect(brief.text, isNot(contains('22,810')));
    });

    test('an unloaded stock list says so, never claims nothing is low',
        () {
      final brief = brainMorningBrief(_seeded(stockLoaded: false));
      expect(brief.sections[2].text, 'Stock list not loaded yet.');
    });

    test('the brief never moves a figure: same input, same text', () {
      final input = _seeded();
      final first = brainMorningBrief(input);
      final second = brainMorningBrief(input);
      expect(first.text, second.text);
      expect(first.sections[0].text, contains('Rs. 27,770'));
    });

    test('the flags line keeps the self-check flag first', () {
      final brief = brainMorningBrief(_seeded(
        allFlagTitles: [
          'My own adding disagrees with the screen',
          'Cash is short by Rs. 500',
        ],
      ));
      expect(
        brief.sections[4].text,
        'My own adding disagrees with the screen; '
        'Cash is short by Rs. 500.',
      );
    });
  });

  group('morning brief once-a-day rule — v2.7.129', () {
    test('never shown: it may show', () {
      expect(morningBriefShouldShow(DateTime(2026, 12, 10), null), isTrue);
    });

    test('shown today: it must not show again', () {
      expect(
        morningBriefShouldShow(
            DateTime(2026, 12, 10), '2026-12-10'),
        isFalse,
      );
    });

    test('shown yesterday: it may show again today', () {
      expect(
        morningBriefShouldShow(
            DateTime(2026, 12, 10), '2026-12-09'),
        isTrue,
      );
    });

    test('the date key is yyyy-MM-dd', () {
      expect(morningBriefDateKey(DateTime(2026, 12, 10)), '2026-12-10');
      expect(morningBriefDateKey(DateTime(2026, 1, 5)), '2026-01-05');
    });
  });
}
