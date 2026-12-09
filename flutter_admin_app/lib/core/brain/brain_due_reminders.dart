/// The brain's due reminders (v2.7.128, step 6 of the deep-AI
/// program): the brain watches what is owed and reminds before it
/// is late.
///
/// Design — what triggers a reminder (all deterministic code over
/// the live ledgers, never LLM guessing; every reminder names the
/// person, the amount and the age in plain words; it NEVER moves
/// money, writes an entry or sends a message to anyone — it only
/// reminds the owner, and the owner decides what to do):
///
/// 1. Khata: a customer balance still unpaid. Age is the age of the
///    OLDEST unpaid credit: payments are applied to the oldest
///    loans first (FIFO), so a part-payment never hides how long
///    the remaining money has been owed. Same customer grouping
///    as the debtor ranking (id + quick name), so a name-only
///    quick ledger never merges into another customer's.
/// 2. Vendor: a purchase order with a balance still due. Age is the
///    age of the bill (days since the order date) while the
///    balance stands.
/// 3. Bands: past 7 days amber ("due for a week"), past 30 days
///    red ("overdue a month"). A balance 7 days old or less is
///    normal shop credit and stays silent.
/// 4. Floor: only balances above Rs. 100 are reminded — a Rs. 40
///    balance is not worth nagging about.
/// 5. Frequency: computed on dashboard load, inside the memoized
///    bundle (once per snapshot, same as the self-check and the
///    anomaly alerts). One flag per debtor or order, at most 5
///    flags per run, worst first (red first, then oldest, then
///    biggest) — a passive reminder on the banner, never a push,
///    never spam. An entry whose date cannot be read is never
///    reminded: a flag the brain cannot prove the age of is never
///    raised.
///
/// Thresholds, stated plainly (no black box):
/// [dueReminderAmberDays] = 7, [dueReminderRedDays] = 30,
/// [dueReminderMinBalanceRs] = 100, [dueReminderMaxFlags] = 5.
library;

import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

String _rs(double v) => AppDateUtils.formatCurrency(v);

/// A balance older than this many days is worth reminding about.
const int dueReminderAmberDays = 7;

/// A balance older than this many days is long overdue.
const int dueReminderRedDays = 30;

/// A balance at or below this many rupees is not worth nagging
/// about.
const double dueReminderMinBalanceRs = 100.0;

/// Most reminder flags in one run — worst first.
const int dueReminderMaxFlags = 5;

/// Whose due it is: a customer's khata, or a vendor's order.
enum BrainDueReminderKind { khata, vendor }

/// Amber is "due for a while"; red is "long overdue".
enum BrainDueReminderSeverity { amber, red }

/// One due the brain is reminding about. The title names the
/// person, the amount and the age in plain words.
class BrainDueReminder {
  final BrainDueReminderKind kind;
  final BrainDueReminderSeverity severity;

  /// The customer or vendor name, never invented — the caller
  /// resolves it from the customers node, the ledger's quick name,
  /// or 'Customer <id>'.
  final String name;

  /// What is still owed.
  final double balance;

  /// Whole days since the oldest unpaid credit (khata) or the bill
  /// date (vendor).
  final int ageDays;

  final String title;
  final String question;
  final String detail;

  const BrainDueReminder({
    required this.kind,
    required this.severity,
    required this.name,
    required this.balance,
    required this.ageDays,
    required this.title,
    required this.question,
    required this.detail,
  });
}

/// Everything the due-reminder check needs: the full khata ledger
/// and the open purchase orders, as the dashboard already holds
/// them. The caller resolves customer names the same way the
/// debtor ranking does.
class BrainDueRemindersInput {
  final DateTime day;
  final List<KhataCashEntry> khata;
  final Map<String, String> customerNames;
  final List<PurchaseOrderModel> orders;

  const BrainDueRemindersInput({
    required this.day,
    this.khata = const [],
    this.customerNames = const {},
    this.orders = const [],
  });
}

String _ageWords(int days) =>
    days == 1 ? '1 day old' : '$days days old';

/// One unpaid loan, still open after FIFO payments.
class _OpenLoan {
  final double amount;
  final DateTime day;
  _OpenLoan(this.amount, this.day);
}

/// The oldest unpaid credit per customer: FIFO-apply every PAYMENT
/// to the oldest LOANs, so a part-payment never hides how long the
/// remaining money has been owed. Returns customer key →
/// (balance, oldest unpaid day). Entries whose date cannot be read
/// are skipped entirely — their age cannot be proved.
Map<String, ({double balance, DateTime oldestDay})> _oldestUnpaidByCustomer(
  List<KhataCashEntry> khata,
) {
  final byKey = <String, List<KhataCashEntry>>{};
  for (final e in khata) {
    final key = '${e.customerId}::${e.quickName.trim().toLowerCase()}';
    (byKey[key] ??= []).add(e);
  }
  final out = <String, ({double balance, DateTime oldestDay})>{};
  for (final kv in byKey.entries) {
    final entries = kv.value
        .map((e) => (entry: e, day: cashFlowDay(e.timestamp)))
        .where((r) => r.day != null)
        .toList();
    if (entries.isEmpty) continue;
    // Sort by day; same-day order is unknowable from the date
    // alone, so a payment on the same day as a loan must not eat a
    // loan from an older day — loans sort before payments within a
    // day.
    entries.sort((a, b) {
      final cmp = a.day!.compareTo(b.day!);
      if (cmp != 0) return cmp;
      if (a.entry.isPayment == b.entry.isPayment) return 0;
      return a.entry.isPayment ? 1 : -1;
    });
    final open = <_OpenLoan>[];
    for (final r in entries) {
      if (!r.entry.isPayment) {
        open.add(_OpenLoan(r.entry.amount, r.day!));
      } else {
        var left = r.entry.amount;
        while (left > 0.005 && open.isNotEmpty) {
          final first = open.first;
          if (first.amount <= left + 0.005) {
            left -= first.amount;
            open.removeAt(0);
          } else {
            open[0] = _OpenLoan(first.amount - left, first.day);
            left = 0;
          }
        }
      }
    }
    var balance = 0.0;
    for (final loan in open) {
      balance += loan.amount;
    }
    if (balance > 0.005 && open.isNotEmpty) {
      out[kv.key] = (balance: balance, oldestDay: open.first.day);
    }
  }
  return out;
}

DateTime _poDay(PurchaseOrderModel po) {
  final parsed = cashFlowDay(po.timestamp);
  if (parsed != null) return parsed;
  return DateTime.fromMillisecondsSinceEpoch(0);
}

/// Remind about what is owed and getting old. Pure: no streams, no
/// Firebase. Never moves money or writes an entry — it only returns
/// the reminders; the caller turns them into BrainFlags.
List<BrainDueReminder> brainDueReminders(BrainDueRemindersInput input) {
  final dayKey = DateTime(input.day.year, input.day.month, input.day.day);
  final reminders = <BrainDueReminder>[];

  // 1. Khata: the oldest unpaid credit per customer.
  final unpaid = _oldestUnpaidByCustomer(input.khata);
  final quickNames = <String, String>{};
  for (final e in input.khata) {
    if (e.quickName.trim().isNotEmpty) {
      quickNames['${e.customerId}::${e.quickName.trim().toLowerCase()}'] =
          e.quickName.trim();
    }
  }
  for (final kv in unpaid.entries) {
    final balance = kv.value.balance;
    if (balance <= dueReminderMinBalanceRs) continue;
    final ageDays = dayKey.difference(kv.value.oldestDay).inDays;
    if (ageDays <= dueReminderAmberDays) continue;
    final id = kv.key.split('::').first;
    final name = input.customerNames[id] ??
        quickNames[kv.key] ??
        'Customer $id';
    final red = ageDays > dueReminderRedDays;
    reminders.add(BrainDueReminder(
      kind: BrainDueReminderKind.khata,
      severity: red
          ? BrainDueReminderSeverity.red
          : BrainDueReminderSeverity.amber,
      name: name,
      balance: balance,
      ageDays: ageDays,
      title: '$name still owes ${_rs(balance)} — ${_ageWords(ageDays)}',
      question: 'Who owes me?',
      detail: '${_rs(balance)} of credit from ${_ageWords(ageDays)} is '
          'still unpaid. ${red ? 'That is over a month — ask before it gets older.' : 'Ask him before it gets older.'}',
    ));
  }

  // 2. Vendor: an order with a balance still due.
  for (final po in input.orders) {
    final due = po.balanceDue;
    if (due <= dueReminderMinBalanceRs) continue;
    final poDay = _poDay(po);
    if (poDay.millisecondsSinceEpoch == 0) continue;
    final ageDays = dayKey.difference(poDay).inDays;
    if (ageDays <= dueReminderAmberDays) continue;
    final red = ageDays > dueReminderRedDays;
    reminders.add(BrainDueReminder(
      kind: BrainDueReminderKind.vendor,
      severity: red
          ? BrainDueReminderSeverity.red
          : BrainDueReminderSeverity.amber,
      name: po.vendorName,
      balance: due,
      ageDays: ageDays,
      title: 'You still owe ${po.vendorName} ${_rs(due)} — ${_ageWords(ageDays)}',
      question: 'What do we owe vendors?',
      detail: '${po.vendorName} (PO #${po.id}) is still owed '
          '${_rs(due)} on a bill from ${_ageWords(ageDays)}. '
          '${red ? 'That is over a month — pay before it gets older.' : 'Pay before it gets older.'}',
    ));
  }

  // Worst first: long overdue, then oldest, then biggest. One flag
  // per debtor or order, at most 5 — a passive reminder, never spam.
  reminders.sort((a, b) {
    if (a.severity != b.severity) {
      return a.severity == BrainDueReminderSeverity.red ? -1 : 1;
    }
    final age = b.ageDays.compareTo(a.ageDays);
    if (age != 0) return age;
    return b.balance.compareTo(a.balance);
  });
  return reminders.take(dueReminderMaxFlags).toList();
}
