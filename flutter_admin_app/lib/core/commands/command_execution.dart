/// The shared write path for parsed shop commands (v2.7.110, the
/// alive brain). Quick Entry's `_execute` lived only in its screen,
/// so the Ask bar could not write an entry the brain understood.
/// This file is that switch, moved verbatim — the same Firebase
/// writes, the same vendor-PO selection, the same saved-cash pile
/// guard — so an entry written from the Ask bar is identical to one
/// written from Quick Entry. Quick Entry now calls this; its
/// fingerprint check, duplicate warning and success overlay stay in
/// the screen, where they belong.
///
/// SAFETY: this function writes money. Every caller must show the
/// parsed entry and get an explicit Confirm first — the executor
/// never asks, it only writes. It returns false when the pile guard
/// refused (nothing written) or the action is unknown, true when the
/// write landed. Failures throw, so the caller can show them.
library;

import 'package:ssmart_pos_admin/core/brain/brain_bill_photo.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

/// Money to the paisa (v2.7.122): a spoken total split across
/// pieces (500 / 3) rounds the unit price, and the sale total is
/// the sum of the rounded lines — so the card, the sale record and
/// the stock lines all carry the same figure.
double _round2(double v) => double.parse(v.toStringAsFixed(2));

/// The PO a typed vendor payment/bill attaches to: the most recent PO
/// with a balance due, else the most recent PO. Null when the vendor
/// has no PO at all — the caller must refuse to write then.
PurchaseOrderModel? selectTargetPo(List<PurchaseOrderModel> pos) {
  if (pos.isEmpty) return null;
  DateTime stampOf(PurchaseOrderModel po) {
    try {
      return DateTime.parse(po.timestamp.replaceAll(' ', 'T'));
    } catch (_) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  final sorted = List<PurchaseOrderModel>.from(pos)
    ..sort((a, b) {
      final c = stampOf(b).compareTo(stampOf(a));
      return c != 0 ? c : b.id.compareTo(a.id);
    });
  for (final po in sorted) {
    if (po.balanceDue > 0) return po;
  }
  return sorted.first;
}

/// One-shot read of a vendor's purchase orders, matched by record id
/// or name. No cache here — Quick Entry keeps its own per-vendor
/// cache for its duplicate check; the executor always reads fresh.
/// Bounded (v2.7.160): a stream that never emits (offline, no
/// cache) hung the entry instead of failing it plainly.
Future<List<PurchaseOrderModel>> vendorPOsFor(
  FirebaseService svc,
  String entityId,
  String entityName,
) async {
  final all =
      await svc.getPurchaseOrdersStream().first.timeout(const Duration(seconds: 5));
  final name = entityName.trim().toLowerCase();
  return all
      .where((po) =>
          po.vendorId.toString() == entityId ||
          po.vendorName.trim().toLowerCase() == name)
      .toList();
}

/// Write a confident parsed command. [cashSource] is the today's/
/// saved-cash source for money-out entries (v2.7.96); [paymentMethod],
/// [vendorMethod] and [expenseMethod] are the method selectors the
/// caller owns. [entryDate] is the book date (today stays null, so
/// the write stamps now, as the dialogs do). [confirmPile] is the
/// caller's saved-cash pile guard — it must ask the shopkeeper and
/// return false to refuse a payout bigger than the pile.
Future<bool> executeParsedCommand({
  required FirebaseService svc,
  required ParsedCommand parsed,
  required CashSource cashSource,
  required String paymentMethod,
  required String vendorMethod,
  required String expenseMethod,
  required DateTime entryDate,
  required String rawText,
  String notesPrefix = 'Quick entry',
  required Future<bool> Function({
    required double amount,
    required double pile,
  }) confirmPile,
}) async {
  final p = parsed;
  if (!p.confident || p.amount == null) return false;
  final today = DateTime.now();
  final todayDay = DateTime(today.year, today.month, today.day);

  // The effective method for a cash money-out entry carries the
  // source the preview asked (today's cash, or 'Cash (Previous
  // Day)' for yesterday's). Wasool never asks.
  String effectiveMethod(String method) =>
      method == 'Cash' ? cashMethodForSource(cashSource) : method;
  // Pile guard: a yesterday's-cash payment larger than the saved
  // pile warns instead of silently driving the pile negative.
  final guardMethod = switch (p.action) {
    CommandAction.khataLoan => effectiveMethod(paymentMethod),
    CommandAction.vendorPayment => effectiveMethod(vendorMethod),
    CommandAction.expense => effectiveMethod(expenseMethod),
    _ => null,
  };
  if (guardMethod != null && isPreviousDayCashMethod(guardMethod)) {
    final pileDay = p.action == CommandAction.vendorPayment
        ? entryDate
        : DateTime.now();
    final pile = await loadAvailableSavedCashPile(svc, pileDay);
    if (pile != null &&
        !await confirmPile(amount: p.amount!, pile: pile)) {
      return false;
    }
  }

  // Book date for the service call: today stays null (now-stamp, as
  // the dialogs do); a picked past date goes through (noon-local
  // stamp in the service).
  final DateTime? bookDate =
      entryDate == todayDay ? null : entryDate;
  final notes = '$notesPrefix: ${rawText.trim()}';

  switch (p.action) {
    case CommandAction.khataLoan:
    case CommandAction.khataWasool:
      // Look up current balance for the authoritative write.
      // Bounded (v2.7.160): same as vendorPOsFor above — a stream
      // that never emits must fail the entry plainly, not hang it.
      final customers = await svc
          .getCustomersStream()
          .first
          .timeout(const Duration(seconds: 5));
      final cust = customers.firstWhere(
        (c) => (c.key.isNotEmpty ? c.key : c.id) == p.entityId,
        orElse: () => customers.firstWhere((c) => c.name == p.entityName),
      );
      await svc.recordKhataTransaction(
        customerId: cust.key.isNotEmpty ? cust.key : cust.id,
        customerName: cust.name,
        currentBalance: cust.balance,
        amount: p.amount!,
        type: p.action == CommandAction.khataLoan ? 'LOAN' : 'PAYMENT',
        paymentMethod: p.action == CommandAction.khataLoan
            ? effectiveMethod(paymentMethod)
            : paymentMethod,
        notes: notes,
      );
      break;
    case CommandAction.vendorOrder:
      // v2.7.133, step 10: a photographed bill. The last line of
      // defence behind the card's Confirm gate: a bill whose vendor
      // was never resolved (neither matched nor confirmed as new)
      // is refused here even if the card let it through. The write
      // itself is the existing [saveVendorPurchaseOrder] — the
      // lines ride as the PO items, the photo as its bill photo,
      // and the bill date as the book date — so the totals,
      // transaction protection and unified-PO behaviour are
      // identical to a typed order. Lines whose amount the photo
      // would not give up are skipped (the card names them); the
      // total written is the bill's read total.
      if (p.billLines.isNotEmpty &&
          (p.entityName == null ||
              (p.entityId == null && !p.billVendorIsNew))) {
        throw Exception(
            'Pick which vendor this bill is from first — it is not saved until it is clear.');
      }
      await svc.saveVendorPurchaseOrder(
        vendorId:
            p.billLines.isEmpty ? null : int.tryParse(p.entityId ?? ''),
        vendorName: p.entityName!,
        totalAmount: p.amount!,
        paidAmount: 0,
        paymentStatus: 'unpaid',
        status: 'pending',
        notes: notes,
        items: p.billLines.isEmpty
            ? null
            : billLinesToPoItems(p.billLines),
        billUrl: p.billPhotoDataUrl,
        entryDate: bookDate,
        // v2.7.159: the card's bill entry id, minted once when the
        // entry was born (photo read or typed parse) and carried
        // across Confirm taps — the merge path skips the append
        // when an entry with this id is already recorded, so a
        // double-Confirm can never add the bill twice. Null for
        // legacy callers: the service mints per call, as before.
        entryId: p.billEntryId,
      );
      break;
    case CommandAction.vendorPayment:
    case CommandAction.vendorBill:
      // Same service methods the vendor Pay / Add Bill dialogs use,
      // so transaction protection, recomputed totals and backdate
      // rules are identical. The entry attaches to the vendor's most
      // recent PO with a balance due (else their latest PO); with no
      // PO at all there is nowhere to attach it.
      final pos = await vendorPOsFor(svc, p.entityId!, p.entityName!);
      final po = selectTargetPo(pos);
      if (po == null) {
        throw Exception(
            'No purchase order found for ${p.entityName} — create an order first.');
      }
      final poId = po.key.isNotEmpty ? po.key : po.id.toString();
      if (p.action == CommandAction.vendorPayment) {
        await svc.recordVendorPayment(
          poId: poId,
          vendorId: po.vendorId,
          amount: p.amount!,
          paymentMethod: effectiveMethod(vendorMethod),
          notes: notes,
          entryDate: bookDate,
        );
      } else {
        await svc.addVendorOrderEntry(
          poId: poId,
          amount: p.amount!,
          notes: notes,
          entryDate: bookDate,
        );
      }
      break;
    case CommandAction.sale:
      // Word-based sale (v2.7.122, step 4). The checks below are
      // the last line of defence before money moves: an ambiguous
      // item the card never resolved, a method the words never
      // named and the card never asked, or a credit sale with no
      // customer are refused here even if the card let them
      // through. The write itself goes through the existing
      // [processMobileSale] path — idempotency claim, sale record,
      // stock transaction per item, khata ledger entry for khata
      // methods — exactly as a manual checkout writes. The sale is
      // recorded even when the ledger write fails; [khataError]
      // says so plainly, so the caller tells the shopkeeper to add
      // the entry by hand instead of assuming the debt is on the
      // books.
      if (p.saleItems.isEmpty) {
        throw Exception(
            'Nothing to sell — say which item, e.g. "sold 2 atta for 500".');
      }
      if (p.saleItems.any((item) => item.ambiguous)) {
        throw Exception(
            'Pick which item you mean first — the sale is not saved until it is clear.');
      }
      if (p.method == null) {
        throw Exception(
            'Pick Cash or Online first — the sale is not saved without a payment method.');
      }
      final isKhataSale = isKhataPaymentMethod(p.method!);
      final customerId = isKhataSale ? p.saleCustomerId : null;
      if (isKhataSale && customerId == null) {
        throw Exception(
            'A credit sale needs a customer — say who it is for, e.g. "sold 2 atta udhaar to Jamshad".');
      }
      final lines = p.saleItems
          .map((item) => SaleItem(
                productId: item.productId,
                productName: item.productName,
                quantity: item.quantity,
                price: _round2(item.unitPrice),
              ))
          .toList();
      final saleTotal = _round2(
          lines.fold(0.0, (sum, line) => sum + line.price * line.quantity));
      final result = await svc.processMobileSale(
        items: lines,
        subtotal: saleTotal,
        discount: 0,
        tax: 0,
        total: saleTotal,
        paymentMethod: p.method!,
        amountTendered: isKhataSale ? 0 : saleTotal,
        changeGiven: 0,
        cashierName: 'Mobile Admin',
        customerId: customerId,
        customerName: p.saleCustomerName,
        khataNotes: notes,
        entryDate: bookDate,
        clientTxId: p.clientTxId,
      );
      if (result.khataError != null) {
        throw Exception(
            'Sale recorded, but the Khata entry failed: ${result.khataError} Add it from the customer\'s Khata screen.');
      }
      if (result.khataPending) {
        // Sale landed, ledger leg queued: the debt is NOT on the
        // books yet. Say so plainly instead of the success the card
        // would otherwise show — the outbox sends it when back
        // online.
        throw Exception(
            'Sale recorded, but the Khata entry is pending — it will send when you are back online.');
      }
      break;

    case CommandAction.expense:
      await svc.addExpense(
        amount: p.amount!,
        description: p.entityName ?? rawText.trim(),
        category: 'Quick entry',
        paymentMethod: effectiveMethod(expenseMethod),
        // v2.7.154: the parsed command's clientTxId is minted once per
        // entry (v2.7.122), so a Confirm retried after a flaky save
        // reuses the same expense id and can never record it twice.
        expenseId: p.clientTxId,
      );
      break;
    case CommandAction.unknown:
      return false;
  }
  return true;
}
