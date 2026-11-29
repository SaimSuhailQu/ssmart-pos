/// Daily cash (drawer) computation — pure Dart, no Flutter imports.
///
/// The Daily Cash page is a COMPUTED view over the nodes the shop already
/// writes (sales, customer_khata, purchase_orders, expenses), plus one
/// small node for manual drawer corrections (`daily_cash_adjustments`).
/// The corrections node needs a line in `database.rules.json` (whitelist,
/// default deny) and a rules deploy before a correction can be SAVED;
/// reading the page works without it (no corrections, never a hang).
///
/// Cash-flow rules (the shop's drawer logic):
/// - Cash sales ADD cash. Card / JazzCash / EasyPaisa / Bank Transfer sales
///   never touch the drawer. A 'Khata (Udhaar)' sale is credit: no cash
///   moves. Split payments count only their cash part.
/// - Khata PAYMENT (Wasool) with a cash payment method ADDS cash.
///   Khata LOAN (Udhaar) given in cash REMOVES cash.
/// - Vendor payments with a cash payment method REMOVE cash; bank/online
///   payments do not touch the drawer.
/// - Expenses are cash OUT of the drawer.
/// - Opening cash for a day = the net cash of every earlier recorded day
///   (the chain starts at 0 at the beginning of recorded history).
///   Closing cash = opening + today's net.
///   Tomorrow's opening cash = today's closing cash — so a vendor payment
///   made today automatically reduces tomorrow's cash.
/// - A missing/legacy payment method counts as cash, matching the
///   historical default ('Cash') used by the sale, khata and vendor writers.

import 'package:ssmart_pos_admin/models/sale.dart';

/// One drawer movement, already bucketed to its local calendar day by the
/// caller (see FirebaseService.getDailyCashStream, which uses
/// AppDateUtils.parseDateTime with the same UTC-to-local rule as the
/// sales date views).
class CashFlowEvent {
  final CashFlowKind kind;
  final DateTime day;
  final double amount;
  final String label;
  final String? detail;
  final DateTime? timestamp;

  const CashFlowEvent({
    required this.kind,
    required this.day,
    required this.amount,
    required this.label,
    this.detail,
    this.timestamp,
  });
}

enum CashFlowKind {
  cashSale,
  khataReceived,
  khataLoan,
  vendorPayment,
  expense,

  /// A manual drawer correction, saved by the shopkeeper. The amount is
  /// SIGNED: positive adds cash to the drawer, negative removes it.
  /// Never treat it as a pure in/out kind — see summarizeDailyCash.
  adjustment,
}

extension CashFlowKindX on CashFlowKind {
  /// True for money coming INTO the drawer. Adjustments are signed and
  /// are deliberately neither: callers must look at the amount's sign.
  bool get isIn => this == CashFlowKind.cashSale || this == CashFlowKind.khataReceived;
}

/// One manual drawer correction, as stored under
/// `daily_cash_adjustments`. [amount] is signed: + adds cash, − removes.
class DailyCashAdjustment {
  final String id;
  final double amount;
  final String reason;
  final String timestamp;

  const DailyCashAdjustment({
    required this.id,
    required this.amount,
    required this.reason,
    required this.timestamp,
  });

  factory DailyCashAdjustment.fromMap(String id, Map<dynamic, dynamic> json) {
    final raw = json['amount'];
    return DailyCashAdjustment(
      id: id,
      amount: raw is num
          ? raw.toDouble()
          : (double.tryParse(raw?.toString() ?? '') ?? 0.0),
      reason: json['reason']?.toString() ?? '',
      timestamp: json['timestamp']?.toString() ?? '',
    );
  }
}

/// A single khata ledger entry, as read from `customer_khata/<customerId>`.
/// [saleId] is set only for entries written by a sale (desktop rows carry
/// the sale id; phone sale entries carry none but are marked by their
/// 'Khata Bill #…' payment method instead — see [khataEntryMovesCash]).
class KhataCashEntry {
  final String customerId;
  final String key;
  final String type; // 'LOAN' (Udhaar) or 'PAYMENT' (Wasool)
  final double amount;
  final String paymentMethod;
  final String timestamp;
  final dynamic saleId;

  const KhataCashEntry({
    required this.customerId,
    required this.key,
    required this.type,
    required this.amount,
    required this.paymentMethod,
    required this.timestamp,
    this.saleId,
  });

  bool get isPayment => type.toUpperCase() == 'PAYMENT';
}

/// The computed drawer state for one day.
class DailyCashSummary {
  final DateTime day;
  final double openingCash;
  final double cashSales;
  final int cashSaleCount;
  final double khataReceived;
  final int khataReceivedCount;
  final double khataLoans;
  final int khataLoanCount;
  final double vendorPayments;
  final int vendorPaymentCount;
  final double expenses;
  final int expenseCount;
  final double adjustmentsIn;
  final int adjustmentInCount;
  final double adjustmentsOut;
  final int adjustmentOutCount;

  /// The shopkeeper's counted figure from a Daily Closing record, when one
  /// exists for this day. Shown for comparison only — never part of the math.
  final double? countedClosing;

  /// Today's movements, newest first, for the detail list.
  final List<CashFlowEvent> todaysEvents;

  /// True when at least one earlier recorded day exists, i.e. the opening
  /// figure comes from the chain rather than from the start of records.
  final bool hasHistory;

  const DailyCashSummary({
    required this.day,
    required this.openingCash,
    required this.cashSales,
    required this.cashSaleCount,
    required this.khataReceived,
    required this.khataReceivedCount,
    required this.khataLoans,
    required this.khataLoanCount,
    required this.vendorPayments,
    required this.vendorPaymentCount,
    required this.expenses,
    required this.expenseCount,
    required this.adjustmentsIn,
    required this.adjustmentInCount,
    required this.adjustmentsOut,
    required this.adjustmentOutCount,
    required this.countedClosing,
    required this.todaysEvents,
    required this.hasHistory,
  });

  double get totalIn => cashSales + khataReceived + adjustmentsIn;
  double get totalOut => khataLoans + vendorPayments + expenses + adjustmentsOut;
  double get net => totalIn - totalOut;
  double get closingCash => openingCash + net;

  /// Tomorrow's opening cash is today's closing cash.
  DateTime get tomorrow => DateTime(day.year, day.month, day.day + 1);
  double get tomorrowOpeningCash => closingCash;

  /// Difference between the computed closing and the counted closing, when
  /// a counted figure exists. 0 means the drawer matches the count.
  double? get countedDifference =>
      countedClosing == null ? null : closingCash - countedClosing!;
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool _isBeforeDay(DateTime a, DateTime b) {
  if (a.year != b.year) return a.year < b.year;
  if (a.month != b.month) return a.month < b.month;
  return a.day < b.day;
}

/// Whether a payment-method string means drawer cash. Empty / missing
/// counts as cash: every writer defaults to 'Cash' and pre-method records
/// were all cash. 'Cash (Tomorrow)' is drawer cash too — it just counts
/// against tomorrow's sale cash (see [isTomorrowCashMethod]).
bool isCashMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m.isEmpty || m == 'cash' || m == 'cash (tomorrow)';
}

/// Whether the cash counts against tomorrow's sale cash instead of
/// today's: a vendor paid from tomorrow's takings.
bool isTomorrowCashMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m == 'cash (tomorrow)';
}

/// Whether a payment method is explicitly NOT drawer cash (bank, wallet,
/// card, cheque) — as opposed to a credit/loan marker, which says nothing
/// about cash movement on its own.
bool _isExplicitNonCashMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m.contains('bank') ||
      m.contains('jazzcash') ||
      m.contains('easypaisa') ||
      m.contains('card') ||
      m.contains('cheque');
}

/// Whether a khata ledger entry moves drawer cash, and therefore belongs
/// in Daily Cash for its day.
///
/// - Wasool (PAYMENT): only when the money came in as cash.
/// - Udhaar (LOAN): cash handed to the customer moves cash OUT — but
///   only for a manual cash loan. A loan created BY A SALE (goods on
///   credit) moves no cash: the sale itself is the record, and its
///   payment was credit, so it already contributes zero cash. Sale
///   loans are recognised by a linked sale id (desktop) or by the
///   'Khata Bill #…' method marker (phone). A manual loan stored with
///   the 'Credit / Loan' marker and no linked sale is a cash loan
///   taken by the customer, so it deducts from today's drawer.
bool khataEntryMovesCash({
  required String type,
  required String? paymentMethod,
  required dynamic saleId,
  String? notes,
}) {
  if (_isExplicitNonCashMethod(paymentMethod)) return false;
  final m = (paymentMethod ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  final isPayment = type.toUpperCase() == 'PAYMENT';
  if (isPayment) return isCashMethod(paymentMethod);
  final hasSale =
      saleId != null && saleId.toString().isNotEmpty && saleId.toString() != '0';
  if (hasSale) return false;
  if (m.isEmpty || m == 'cash' || m == 'credit / loan') return true;
  if ((notes ?? '').contains('Store POS Order #')) return false;
  return false;
}

/// The drawer-cash part of a sale: split payments contribute only their
/// cash part; otherwise the whole total when the method is cash.
double cashFromSale(Sale sale) {
  final payments = sale.payments;
  if (payments != null && payments.isNotEmpty) {
    var cash = 0.0;
    for (final p in payments) {
      if (isCashMethod(p.method)) cash += p.amount;
    }
    return cash;
  }
  return isCashMethod(sale.paymentMethod) ? sale.total : 0.0;
}

/// Summarizes one day from the full event history. Events from earlier days
/// build the opening chain; events from later days are ignored.
DailyCashSummary summarizeDailyCash(
  DateTime day,
  List<CashFlowEvent> allEvents, {
  double? countedClosing,
}) {
  final dayStart = DateTime(day.year, day.month, day.day);
  var opening = 0.0;
  var hasHistory = false;

  var cashSales = 0.0;
  var cashSaleCount = 0;
  var khataReceived = 0.0;
  var khataReceivedCount = 0;
  var khataLoans = 0.0;
  var khataLoanCount = 0;
  var vendorPayments = 0.0;
  var vendorPaymentCount = 0;
  var expenses = 0.0;
  var expenseCount = 0;
  var adjustmentsIn = 0.0;
  var adjustmentInCount = 0;
  var adjustmentsOut = 0.0;
  var adjustmentOutCount = 0;
  final todays = <CashFlowEvent>[];

  double signed(CashFlowEvent e) =>
      e.kind == CashFlowKind.adjustment
          ? e.amount // signed as stored
          : (e.kind.isIn ? e.amount : -e.amount);

  for (final e in allEvents) {
    if (_isBeforeDay(e.day, dayStart)) {
      hasHistory = true;
      opening += signed(e);
    } else if (_isSameDay(e.day, dayStart)) {
      todays.add(e);
      if (e.kind == CashFlowKind.cashSale) {
        cashSales += e.amount;
        cashSaleCount++;
      } else if (e.kind == CashFlowKind.khataReceived) {
        khataReceived += e.amount;
        khataReceivedCount++;
      } else if (e.kind == CashFlowKind.khataLoan) {
        khataLoans += e.amount;
        khataLoanCount++;
      } else if (e.kind == CashFlowKind.vendorPayment) {
        vendorPayments += e.amount;
        vendorPaymentCount++;
      } else if (e.kind == CashFlowKind.adjustment) {
        if (e.amount >= 0) {
          adjustmentsIn += e.amount;
          adjustmentInCount++;
        } else {
          adjustmentsOut += -e.amount;
          adjustmentOutCount++;
        }
      } else {
        expenses += e.amount;
        expenseCount++;
      }
    }
  }

  todays.sort((a, b) {
    final ta = a.timestamp;
    final tb = b.timestamp;
    if (ta == null && tb == null) return 0;
    if (ta == null) return 1;
    if (tb == null) return -1;
    return tb.compareTo(ta);
  });

  return DailyCashSummary(
    day: dayStart,
    openingCash: opening,
    cashSales: cashSales,
    cashSaleCount: cashSaleCount,
    khataReceived: khataReceived,
    khataReceivedCount: khataReceivedCount,
    khataLoans: khataLoans,
    khataLoanCount: khataLoanCount,
    vendorPayments: vendorPayments,
    vendorPaymentCount: vendorPaymentCount,
    expenses: expenses,
    expenseCount: expenseCount,
    adjustmentsIn: adjustmentsIn,
    adjustmentInCount: adjustmentInCount,
    adjustmentsOut: adjustmentsOut,
    adjustmentOutCount: adjustmentOutCount,
    countedClosing: countedClosing,
    todaysEvents: todays,
    hasHistory: hasHistory,
  );
}
