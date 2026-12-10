/// The brain's duplicate guard (v2.7.139, step 13 of the deep-AI
/// program, the last item of the extended program): the brain spots
/// a sale or payment that looks like a duplicate BEFORE it saves.
/// When the owner confirms an entry, the guard checks the live
/// records and, when an identical or near-identical record already
/// exists, warns on the understood-entry card — "This looks like
/// the one you already entered" — showing the existing record (who,
/// what, amount, when) and letting the owner choose Save anyway or
/// Cancel.
///
/// Design — stated plainly:
///
/// 1. What counts as a duplicate. A sale: the same calendar day +
///    the same items (catalog product id, else the normalized name,
///    same quantity on every line) + the same total + the same
///    khata customer when the sale is on credit + the same method
///    when the entry names one. A khata loan or wasool: the same
///    day + the same amount + the same direction + the same
///    customer. A vendor payment: the same day + the same amount +
///    the same method, on the same vendor's purchase orders. A
///    vendor bill: the same day + the same amount on the same
///    vendor's orders. An expense: the same day + the same amount
///    + the same normalized label. A vendor order (typed or
///    photographed) is NOT guarded — an order is a new commitment,
///    not a payment, and a repeat order of the same amount is a
///    genuine second order; Quick Entry already leaves it
///    unguarded, and this step keeps that.
/// 2. The day compared is the day the write will stamp. Khata and
///    expense writes stamp now, so their check always compares
///    today — the same rule Quick Entry's check uses. Vendor
///    payments, vendor bills and sales honour the entry's book
///    date, so their check compares that date (today when the
///    entry names none). The guard never compares a date the write
///    cannot honour.
/// 3. The lists are the dashboard's live lists — the same ones the
///    search by words reads (sales from the dashboard sales
///    stream, the rest from the dashboard inputs) — so the guard
///    never fetches and never disagrees with the screen. A record
///    whose day cannot be read never matches. An ambiguous sale
///    item (a product not yet picked) never matches — there is
///    nothing to compare it against, and the card blocks Confirm
///    until it is picked anyway.
/// 4. A hit is a WARNING, never a rejection: the card shows it and
///    Confirm still writes — a genuine repeat must always be
///    saveable, and saving it writes exactly one more record (the
///    sale's clientTxId idempotency is per Confirm, not per
///    entry, so a repeat Confirm is a second sale, never a merged
///    one). The warning is computed once, when the card appears,
///    and names the existing record's full details — amount,
///    method, when — so the owner can tell whether it still
///    applies after an edit on the card. The Quick Entry path
///    re-checks on every reparse, so its warning stays fresh.
/// 5. No payout action exists in the parser — payouts (owner
///    draws) are entered from the dashboard, not the brain — so
///    there is nothing to guard there. The guard covers every
///    entry type the brain can write, except a vendor order (see
///    1). It never moves money, writes an entry or deletes
///    anything — it only warns, and the owner decides.
library;

import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/commands/duplicate_check.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// Everything the guard needs: today, and the record lists the
/// dashboard already holds. The caller passes what it has — a
/// guard over an empty list finds nothing in it, which is what
/// the data it has says.
class BrainDuplicateGuardInput {
  final DateTime day;
  final List<Sale> sales;
  final List<KhataCashEntry> khata;
  final Map<String, String> customerNames;
  final List<PurchaseOrderModel> orders;
  final List<ExpenseModel> expenses;

  const BrainDuplicateGuardInput({
    required this.day,
    this.sales = const [],
    this.khata = const [],
    this.customerNames = const {},
    this.orders = const [],
    this.expenses = const [],
  });
}

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// The total tolerance for a sale: a spoken total split across
/// pieces rounds the unit price to the paisa, so the recorded
/// total can sit a paisa or two from the spoken one (500 / 3 =
/// 166.67 x 3 = 500.01). Amounts are whole rupees in practice, so
/// 5 paisa still never merges two different sales.
const double _saleTotalTolerance = 0.05;

/// The display name for a khata entry's customer: the customers
/// cache first, the entry's quick name next — never invented.
/// The same fallback the search uses, so the two can never drift.
String _khataName(KhataCashEntry e, Map<String, String> names) {
  final cached = names[e.customerId];
  if (cached != null && cached.trim().isNotEmpty) return cached.trim();
  if (e.quickName.trim().isNotEmpty) return e.quickName.trim();
  return 'Customer ${e.customerId}';
}

/// True when the record belongs to the parsed customer: the same
/// record id/key the parser matched, or the same display name —
/// so a name-only quick ledger matches its own entries and never
/// a different customer's.
bool _isSameCustomer(
  KhataCashEntry e,
  String? entityId,
  String? entityName,
  Map<String, String> names,
) {
  if (entityId != null &&
      entityId.isNotEmpty &&
      e.customerId == entityId) {
    return true;
  }
  if (entityName != null && entityName.trim().isNotEmpty) {
    final want = _norm(entityName);
    final have = _norm(_khataName(e, names));
    if (have.isNotEmpty && have == want) return true;
  }
  return false;
}

/// The vendor predicate, the same as [vendorPOsFor] in
/// command_execution.dart: the record id, or the normalized name.
/// Keep the two in step.
bool _isSameVendor(PurchaseOrderModel po, String? id, String? name) {
  if (id != null && id.isNotEmpty && po.vendorId.toString() == id) {
    return true;
  }
  if (name != null &&
      name.trim().isNotEmpty &&
      po.vendorName.trim().toLowerCase() == name.trim().toLowerCase()) {
    return true;
  }
  return false;
}

/// A sale that looks like the entry just typed: the same day, the
/// same total, the same items in the same quantities, the same
/// khata customer when the sale is on credit, and the same method
/// when the entry names one. Null when nothing matches — a first
/// sale of its kind is never a duplicate. Pure: no streams, no
/// Firebase.
DuplicateHit? findSaleDuplicate({
  required List<Sale> sales,
  required List<ParsedSaleItem> items,
  required double total,
  required DateTime date,
  String? method,
  String? customerId,
  String? customerName,
}) {
  if (items.isEmpty) return null;
  // An ambiguous item is a product not yet picked — there is
  // nothing to compare it against, and the card blocks Confirm
  // until it is picked anyway.
  if (items.any((item) => item.ambiguous)) return null;
  final day = DateTime(date.year, date.month, date.day);
  final wantMethod =
      method == null ? null : method.trim().toLowerCase();
  for (final sale in sales) {
    final saleDay = cashFlowDay(sale.timestamp);
    if (saleDay == null || !_sameDay(saleDay, day)) continue;
    if ((sale.total - total).abs() >= _saleTotalTolerance) continue;
    // A credit sale must be owed to the same customer — a cash
    // sale of the same items to someone else is a different sale.
    if (customerId != null && customerId.isNotEmpty) {
      if (sale.customerId != customerId) continue;
    } else if (customerName != null && customerName.trim().isNotEmpty) {
      final have = sale.customerName ?? '';
      if (_norm(have) != _norm(customerName)) continue;
    }
    if (wantMethod != null) {
      if (sale.paymentMethod.trim().toLowerCase() != wantMethod) {
        continue;
      }
    }
    final lines = sale.items ?? [];
    if (lines.length != items.length) continue;
    var allMatch = true;
    for (final want in items) {
      final hit = lines.any((line) {
        if (line.quantity != want.quantity) return false;
        if (want.productId > 0 && line.productId > 0) {
          return line.productId == want.productId;
        }
        return _norm(line.productName) == _norm(want.productName);
      });
      if (!hit) {
        allMatch = false;
        break;
      }
    }
    if (!allMatch) continue;
    final summary = items
        .map((i) => '${i.quantity} × ${i.productName}')
        .join(', ');
    return DuplicateHit(
      kind: 'sale',
      amount: sale.total,
      date: saleDay,
      method: sale.paymentMethod,
      itemSummary: summary,
      party: (customerName != null && customerName.trim().isNotEmpty)
          ? customerName.trim()
          : null,
    );
  }
  return null;
}

/// The existing record that looks like the entry the shopkeeper
/// just typed, or null when nothing matches. Pure: no streams, no
/// Firebase. A hit is a warning, never a rejection — the caller
/// shows it and still lets Confirm write.
DuplicateHit? brainDuplicateGuard(
  BrainDuplicateGuardInput input,
  ParsedCommand entry,
) {
  if (!entry.confident || entry.amount == null) return null;
  final today = DateTime(input.day.year, input.day.month, input.day.day);
  // The day the write will stamp: the book date for vendor and
  // sale entries (they honour it), today for khata and expense
  // (they stamp now).
  final bookDay = entry.entryDate == null
      ? today
      : DateTime(
          entry.entryDate!.year,
          entry.entryDate!.month,
          entry.entryDate!.day,
        );

  switch (entry.action) {
    case CommandAction.sale:
      return findSaleDuplicate(
        sales: input.sales,
        items: entry.saleItems,
        total: entry.amount!,
        date: bookDay,
        method: entry.method,
        customerId: entry.saleCustomerId,
        customerName: entry.saleCustomerName,
      );
    case CommandAction.khataLoan:
    case CommandAction.khataWasool:
      final mine = input.khata
          .where((e) => _isSameCustomer(
                e,
                entry.entityId,
                entry.entityName,
                input.customerNames,
              ))
          .toList();
      return findKhataDuplicate(
        entries: [
          for (final e in mine)
            {
              'type': e.type,
              'amount': e.amount,
              'timestamp': e.timestamp,
            },
        ],
        amount: entry.amount!,
        date: today,
        type: entry.action == CommandAction.khataLoan ? 'LOAN' : 'PAYMENT',
      );
    case CommandAction.vendorPayment:
    case CommandAction.vendorBill:
      final pos = input.orders
          .where((po) => _isSameVendor(po, entry.entityId, entry.entityName))
          .toList();
      for (final po in pos) {
        final hit = entry.action == CommandAction.vendorPayment
            ? findVendorPaymentDuplicate(
                payments: po.payments,
                amount: entry.amount!,
                date: bookDay,
                method: entry.method ?? 'Cash',
                poLabel: 'PO #${po.id}',
              )
            : findVendorBillDuplicate(
                entries: po.orderEntries,
                amount: entry.amount!,
                date: bookDay,
                poLabel: 'PO #${po.id}',
              );
        if (hit != null) return hit;
      }
      return null;
    case CommandAction.expense:
      return findExpenseDuplicate(
        expenses: [
          for (final e in input.expenses)
            {
              'amount': e.amount,
              'description': e.description,
              'timestamp': e.timestamp,
            },
        ],
        amount: entry.amount!,
        date: today,
        label: entry.entityName ?? '',
      );
    case CommandAction.vendorOrder:
    case CommandAction.unknown:
      // An order is a new commitment, not a payment — a repeat
      // order of the same amount is a genuine second order.
      return null;
  }
}
