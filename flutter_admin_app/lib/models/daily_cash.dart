/// Daily cash (drawer) computation — pure Dart, no Flutter imports.
///
/// The Daily Cash page is a COMPUTED view over the nodes the shop already
/// writes (sales, customer_khata, purchase_orders, expenses), plus one
/// small node for manual drawer corrections (`daily_cash_adjustments`).
/// The corrections node needs a line in `database.rules.json` (whitelist,
/// default deny) and a rules deploy before a correction can be SAVED;
/// reading the page works without it (no corrections, never a hang).
///
/// MONTHLY RESET: the running balance restarts at Rs. 0 on the 1st
/// of every month, automatically — pure computation, nothing is
/// written and nothing is deleted. The opening for any day counts
/// ONLY events and recorded closings dated from the 1st of that
/// calendar month through the previous day; the chain never crosses
/// a month boundary.
/// Per-day cash in/out figures are unchanged. History views apply
/// the same rule retroactively (a November day's opening counts
/// from Nov 1, not from all history).
///
/// Cash-flow rules (the shop's drawer logic):
/// - Cash sales ADD cash. Card / JazzCash / EasyPaisa / Bank Transfer sales
///   never touch the drawer. A 'Khata (Udhaar)' sale is credit: no cash
///   moves. Split payments count only their cash part.
/// - Khata PAYMENT (Wasool) with a cash payment method ADDS cash.
///   Khata LOAN (Udhaar) given in cash REMOVES cash.
/// - Vendor payments with a cash payment method REMOVE cash; bank/online
///   payments do not touch the drawer.
/// - 'Cash (Previous Day)' (old label 'Cash (Tomorrow)') is cash
///   belonging to the PREVIOUS day: a payment entered on the 3rd counts
///   on the 2nd (v2.7.28, the shopkeeper's final rule; v2.7.26/v2.7.27
///   read it as "counts on the day paid" and are superseded).
/// - Expenses are cash OUT of the drawer.
/// - Opening cash for a day = the RECORDED (counted) closing cash of the
///   latest earlier day IN THE SAME CALENDAR MONTH that has one, plus
///   the net cash of the days after it; when no earlier day in the
///   month has a counted closing, the opening is the net cash of every
///   earlier day in the month. The chain restarts at 0 on the 1st: a
///   counted closing from the prior month never opens the new month.
///   Closing cash = opening + today's net (the computed closing).
///   Tomorrow's opening cash = today's RECORDED closing cash when one
///   exists, else today's computed closing cash — so a vendor payment
///   made today automatically reduces tomorrow's cash unless today's
///   count, taken after the payment, supersedes it.
/// - A missing/legacy payment method counts as cash, matching the
///   historical default ('Cash') used by the sale, khata and vendor writers.
///
/// Online-flow rules (v2.7.31, superseding the v2.7.29 events-only
/// sum and the v2.7.25 anchor design): the same sources, bucketed
/// the other way. Online sales, khata Wasool received online, and
/// the online leg of split bills ADD to the online balance; vendor
/// payments, expenses, and khata Udhaar given online REMOVE from it.
/// Expected online = opening online + online in − online out. A
/// Daily Closing record holds ONLY that day's amounts (its
/// onlineAmount is that day's online take, a flow, never a
/// balance). The opening online for a day is the SUM over ALL
/// earlier days in the same month of [that day's take − that day's
/// online outflows]: the take is the LARGER of the day's typed
/// closing onlineAmount and its computed online in (the typed split
/// is the shopkeeper's own statement of the day's take and wins
/// when the events undercount it; the computed figure wins when it
/// exceeds the typed one). The app sums the days and subtracts the
/// outflows. Dec 1 opens at 0. Online events bucket to their
/// timestamp day. The only day-shift
/// in either builder is the previous-day cash method (v2.7.28): a
/// vendor payment with that method counts on the day before its
/// timestamp day in the cash builder. A khata entry, vendor payment,
/// or expense is in exactly one bucket: cash and online predicates are
/// disjoint, and a missing/legacy method is cash. Drawer corrections
/// (adjustments) have no method and stay cash-only.

import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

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

  /// Online-bucket counterparts of the cash kinds above: money that
  /// moves the ONLINE balance, never the drawer. They live in the
  /// separate online event list built by [buildOnlineFlowEvents] —
  /// never in the cash list [buildCashFlowEvents] emits — so the
  /// Daily Cash drawer view and the month totals (which read cash
  /// events only) are untouched. [isIn] covers the online in-kinds
  /// too, for the online net walk in [summarizeDailyCash].
  onlineSale,
  onlineKhataReceived,
  onlineKhataLoan,
  onlineVendorPayment,
  onlineExpense,

  /// A manual drawer correction, saved by the shopkeeper. The amount is
  /// SIGNED: positive adds cash to the drawer, negative removes it.
  /// Never treat it as a pure in/out kind — see summarizeDailyCash.
  adjustment,
}

extension CashFlowKindX on CashFlowKind {
  /// True for money coming INTO its bucket (drawer or online).
  /// Adjustments are signed and are deliberately neither: callers must
  /// look at the amount's sign.
  bool get isIn =>
      this == CashFlowKind.cashSale ||
      this == CashFlowKind.khataReceived ||
      this == CashFlowKind.onlineSale ||
      this == CashFlowKind.onlineKhataReceived;

  /// True for the online-bucket kinds: money moving the online
  /// balance, never the drawer.
  bool get isOnline =>
      this == CashFlowKind.onlineSale ||
      this == CashFlowKind.onlineKhataReceived ||
      this == CashFlowKind.onlineKhataLoan ||
      this == CashFlowKind.onlineVendorPayment ||
      this == CashFlowKind.onlineExpense;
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

  /// Display name for a name-only quick-khata ledger (`quick_name` on
  /// the entry); empty for normal customer ledgers, whose names come
  /// from the customers node instead.
  final String quickName;

  const KhataCashEntry({
    required this.customerId,
    required this.key,
    required this.type,
    required this.amount,
    required this.paymentMethod,
    required this.timestamp,
    this.saleId,
    this.quickName = '',
  });

  bool get isPayment => type.toUpperCase() == 'PAYMENT';
}

/// The computed drawer state for one day.
class DailyCashSummary {
  final DateTime day;
  final double openingCash;

  /// The online money the day opens with: the SUM over all earlier
  /// days in the same month, from the 1st, of [that day's take − that
  /// day's online outflows] (v2.7.31). The take is the larger of the
  /// day's typed closing onlineAmount and its computed online in —
  /// the typed split is the shopkeeper's own statement of the day's
  /// take and wins when the events undercount it. Zero on the 1st.
  /// It is NEVER added into [closingCash]/Expected: online money
  /// lives outside the drawer. [onlineClosing] (Expected online) is
  /// the online counterpart of [closingCash].
  final double openingOnline;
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

  /// Today's ONLINE movements (v2.7.25), from the separate online
  /// event list — see [buildOnlineFlowEvents]. Zero when the caller
  /// did not pass online events (the Daily Cash drawer view, which
  /// reads cash only). The card's ONLINE section reads these.
  final double onlineSales;
  final int onlineSaleCount;
  final double onlineKhataReceived;
  final int onlineKhataReceivedCount;
  final double onlineKhataLoans;
  final int onlineKhataLoanCount;
  final double onlineVendorPayments;
  final int onlineVendorPaymentCount;
  final double onlineExpenses;
  final int onlineExpenseCount;

  /// The shopkeeper's counted figure from a Daily Closing record, when one
  /// exists for this day. For THIS day it is comparison-only (see
  /// [countedDifference]); for LATER days it anchors the opening chain
  /// (see [summarizeDailyCash]): the cash counted at closing IS the
  /// closing cash tomorrow opens with.
  final double? countedClosing;

  /// Today's movements, newest first, for the detail list.
  final List<CashFlowEvent> todaysEvents;

  /// True when at least one earlier recorded day exists, i.e. the opening
  /// figure comes from the chain rather than from the start of records.
  final bool hasHistory;

  const DailyCashSummary({
    required this.day,
    required this.openingCash,
    this.openingOnline = 0.0,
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
    this.onlineSales = 0.0,
    this.onlineSaleCount = 0,
    this.onlineKhataReceived = 0.0,
    this.onlineKhataReceivedCount = 0,
    this.onlineKhataLoans = 0.0,
    this.onlineKhataLoanCount = 0,
    this.onlineVendorPayments = 0.0,
    this.onlineVendorPaymentCount = 0,
    this.onlineExpenses = 0.0,
    this.onlineExpenseCount = 0,
    required this.countedClosing,
    required this.todaysEvents,
    required this.hasHistory,
  });

  double get totalIn => cashSales + khataReceived + adjustmentsIn;
  double get totalOut => khataLoans + vendorPayments + expenses + adjustmentsOut;
  double get net => totalIn - totalOut;
  double get closingCash => openingCash + net;

  /// Online counterparts of [totalIn]/[totalOut]/[net]/[closingCash]:
  /// Expected online = opening online + online in − online out. There
  /// is no counted online figure: online balances are not physically
  /// counted; the opening is the sum over earlier days of each day's
  /// take minus its online outflows (see [openingOnline]).
  double get onlineTotalIn => onlineSales + onlineKhataReceived;
  double get onlineTotalOut =>
      onlineKhataLoans + onlineVendorPayments + onlineExpenses;
  double get onlineNet => onlineTotalIn - onlineTotalOut;
  double get onlineClosing => openingOnline + onlineNet;

  /// Tomorrow's opening cash is today's closing cash: the recorded
  /// (counted) figure when the mart was counted closed, else the
  /// computed closing.
  DateTime get tomorrow => DateTime(day.year, day.month, day.day + 1);
  double get tomorrowOpeningCash => countedClosing ?? closingCash;

  /// Difference between the computed closing and the counted closing, when
  /// a counted figure exists. 0 means the drawer matches the count.
  double? get countedDifference =>
      countedClosing == null ? null : closingCash - countedClosing!;
}

/// The unrecorded hard-cash part of the counted drawer pile, before
/// clamping: counted minus recorded cash bills and Wasool, plus cash
/// paid out (see [totalSaleInclDrawerCash]). May be negative — cash
/// left the drawer unrecorded. Zero when no counted closing exists.
double drawerCashUnrecorded(DailyCashSummary s) {
  final counted = s.countedClosing;
  if (counted == null) return 0;
  final cashPaidOut = s.vendorPayments + s.expenses + s.khataLoans;
  return counted - s.cashSales - s.khataReceived + cashPaidOut;
}

/// The drawer extra that counts as sale: [drawerCashUnrecorded]
/// clamped at zero. Null when no counted closing exists — the card
/// hides the drawer row then. The Daily Closing card's caption shows
/// this same arithmetic, so the two can never disagree.
double? drawerCashExtra(DailyCashSummary s) {
  if (s.countedClosing == null) return null;
  final unrecorded = drawerCashUnrecorded(s);
  return unrecorded < 0 ? 0 : unrecorded;
}

/// Total sale including unrecorded hard-cash sales inferred from the
/// counted drawer pile. Dashboard-card display ONLY — never feeds back
/// into Daily Cash math, khata balances, or sales writes.
///
/// The counted pile is today's cash only (yesterday's cash is kept in
/// a separate drawer), and it already holds the cash from recorded
/// cash bills plus Wasool, so those are deducted first to avoid
/// double-counting; payouts left the pile but were part of today's
/// cash in, so they are added back. Wasool is old-debt cash, not a
/// sale, hence subtracted. The unrecorded part is clamped at zero: a
/// negative value means cash left the drawer unrecorded, not negative
/// sales. Null when no counted closing exists — the card hides the
/// row then. Drawer corrections are deliberately not part of the
/// formula: they are count adjustments, not sales or payouts.
double? totalSaleInclDrawerCash(DailyCashSummary s, double netDailySales) {
  final extra = drawerCashExtra(s);
  if (extra == null) return null;
  return netDailySales + extra;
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
/// were all cash. 'Cash (Previous Day)' is drawer cash too — cash
/// belonging to the previous day (see [isPreviousDayCashMethod]).
bool isCashMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m.isEmpty || m == 'cash' || isPreviousDayCashMethod(method);
}

/// Whether a payment-method string is the previous-day cash method:
/// cash belonging to the PREVIOUS day ("kal", the day that went away).
/// Matches BOTH the old stored string 'Cash (Tomorrow)' and the new
/// label 'Cash (Previous Day)' (case-insensitive, trimmed), so existing
/// records re-bucket without any data migration. A payment with this
/// method counts on the day BEFORE its timestamp day: entered on the
/// 3rd, it counts on the 2nd (v2.7.28 — the shopkeeper's final rule;
/// v2.7.26/v2.7.27 implemented "counts on the day paid" and are
/// superseded).
bool isPreviousDayCashMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m == 'cash (tomorrow)' || m == 'cash (previous day)';
}

/// Display form of a payment-method string: the legacy stored value
/// 'Cash (Tomorrow)' renders as 'Cash (Previous Day)' (v2.7.28). The
/// stored value is never rewritten — only recognition and display
/// change, so no data migration is needed.
String displayPaymentMethod(String method) {
  if (method.trim().toLowerCase() == 'cash (tomorrow)') {
    return 'Cash (Previous Day)';
  }
  return method;
}

/// Whether a payment method is explicitly NOT drawer cash (bank, wallet,
/// card, cheque) — as opposed to a credit/loan marker, which says nothing
/// about cash movement on its own.
bool _isExplicitNonCashMethod(String? method) => isOnlineMethod(method);

/// Whether a payment method means online money: bank, wallet, card,
/// cheque, or an explicit 'online' label. Disjoint from [isCashMethod]:
/// no method string is both, and an empty/missing method is cash, never
/// online (the historical default). 'JazzCash' is online-only here —
/// the Copy Note's dual cash+online bucket for it is a separate,
/// deliberately preserved display behavior and is NOT reused.
/// 'Cash (Previous Day)' (old label 'Cash (Tomorrow)') is cash, not
/// online: it counts on the previous day and never enters the online
/// bucket.
bool isOnlineMethod(String? method) {
  final m = (method ?? '').trim().toLowerCase();
  return m.contains('bank') ||
      m.contains('jazzcash') ||
      m.contains('easypaisa') ||
      m.contains('card') ||
      m.contains('cheque') ||
      m.contains('online');
}

/// Whether a khata ledger entry is credit FROM A SALE (goods sold on
/// credit) — the entry is the ledger side of a sale, not a standalone
/// cash loan. Recognised by ANY of:
/// - a linked sale id (`sale_id`, desktop rows),
/// - the 'Khata Bill #…' payment-method marker (phone sale entries),
/// - an entry key starting with 'khata_sale_' (the key embeds the sale
///   id; phone sale entries carry no `sale_id` field, so the key is
///   the only link they carry).
/// PAYMENT entries (wasool) are never sale-linked udhaar, linked or
/// not. Manual cash loans (no linked sale, no marker, no sale key)
/// are not sale-linked: they move drawer cash and are counted as
/// [CashFlowKind.khataLoan] by [buildCashFlowEvents] instead.
///
/// This predicate feeds ONLY the "of which Udhaar" classification
/// (dashboard). It never changes what moves cash or online: the event
/// builders keep deciding that with [khataEntryMovesCash]/
/// [khataEntryMovesOnline], which already return false for
/// sale-linked entries. Recognition is read-time only; no stored
/// record is rewritten, so entries written by older writers become
/// visible without any migration (v2.7.43 — general-items khata
/// entries whose only link is implicit must never be skipped).
bool isSaleLinkedKhataEntry(KhataCashEntry entry) {
  if (entry.isPayment) return false;
  final hasSale = entry.saleId != null &&
      entry.saleId.toString().isNotEmpty &&
      entry.saleId.toString() != '0';
  if (hasSale) return true;
  if (entry.paymentMethod.trim().toLowerCase().startsWith('khata bill')) {
    return true;
  }
  return entry.key.trim().toLowerCase().startsWith('khata_sale_');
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

/// Whether a khata ledger entry moves the ONLINE balance, and therefore
/// belongs in the online flow for its day. The exact mirror of
/// [khataEntryMovesCash] with the method test flipped:
/// - Wasool (PAYMENT): only when the money came in online.
/// - Udhaar (LOAN): only a manual loan handed over online (no linked
///   sale, no 'Khata Bill #…' marker, no 'Store POS Order #' note).
///   A loan stored with the 'Credit / Loan' marker says nothing about
///   the medium, so — as with cash — it is NOT online: it stays in the
///   cash bucket by the historical default. Sale-linked loans move no
///   money in either bucket.
bool khataEntryMovesOnline({
  required String type,
  required String? paymentMethod,
  required dynamic saleId,
  String? notes,
}) {
  final m = (paymentMethod ?? '').trim().toLowerCase();
  if (m.startsWith('khata bill')) return false;
  final hasSale =
      saleId != null && saleId.toString().isNotEmpty && saleId.toString() != '0';
  if (hasSale) return false;
  if ((notes ?? '').contains('Store POS Order #')) return false;
  return isOnlineMethod(paymentMethod);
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

/// The online part of a sale: split payments contribute only their
/// online legs; otherwise the whole total when the method is online.
/// Credit ('Khata (Udhaar)') sales contribute nothing to either bucket.
/// 'Cash (Previous Day)' legs (old label 'Cash (Tomorrow)') are cash, never online.
double onlineFromSale(Sale sale) {
  final payments = sale.payments;
  if (payments != null && payments.isNotEmpty) {
    var online = 0.0;
    for (final p in payments) {
      if (isOnlineMethod(p.method)) online += p.amount;
    }
    return online;
  }
  return isOnlineMethod(sale.paymentMethod) ? sale.total : 0.0;
}

/// Summarizes one day from the full event history. Events from earlier days
/// in the SAME calendar month build the opening chain; events from
/// later days are ignored, and events from earlier MONTHS never count:
/// the running balance restarts at 0 on the 1st of every month.
///
/// [allEvents] must be the CASH event list from [buildCashFlowEvents]
/// only: the kind dispatch below counts anything unrecognized as an
/// expense, so online events must never be mixed in — pass them
/// separately as [onlineEvents].
///
/// The opening chain is anchored by RECORDED closings: when
/// [countedClosingsByDay] holds a counted closing for an earlier day in
/// the month, the latest such day replaces the computed chain up to and
/// including itself — the cash counted at closing IS that day's closing
/// cash, so the opening is the counted figure plus the nets of the days
/// after it. With no counted day, the opening is the computed chain:
/// the net cash of every earlier day in the month. [countedClosing]
/// (the target day's own display figure) is taken from the map when
/// not passed explicitly.
///
/// The online opening is the sum-and-subtract chain (v2.7.31,
/// superseding the v2.7.29 events-only sum): the SUM over every
/// earlier day in the same month of [that day's take − that day's
/// online outflows]. A day's take is the LARGER of its typed closing
/// onlineAmount (from [onlineClosingAmountsByDay], when a closing
/// record exists for the day) and its computed online in (online
/// sales + online Wasool from [onlineEvents]): the typed split is
/// the shopkeeper's own statement of the day's online take and wins
/// when the events undercount it (for example sales recorded under a
/// method the predicates do not count as online); the computed
/// figure wins when it exceeds the typed one, so Wasool and sales
/// the split missed are never dropped. A day with no closing record
/// uses its computed online in. With no earlier days (the 1st) the
/// figure is 0. Callers that do not pass [onlineEvents] get zero
/// online figures: the typed-take walk runs only when the event list
/// is provided, so the drawer view (cash only) is untouched.
DailyCashSummary summarizeDailyCash(
  DateTime day,
  List<CashFlowEvent> allEvents, {
  double? countedClosing,
  Map<DateTime, double>? countedClosingsByDay,
  // The online event list from [buildOnlineFlowEvents], or null when
  // the caller does not need the online section (the Daily Cash
  // drawer view). Online nets feed the [DailyCashSummary.openingOnline]
  // walk and the day's online totals.
  List<CashFlowEvent>? onlineEvents,
  // The typed online take per day from the latest Daily Closing
  // record for that day ([onlineClosingAmountsByDay]). Consulted
  // only when [onlineEvents] is provided; see the opening-online
  // computation below.
  Map<DateTime, double>? onlineClosingAmountsByDay,
}) {
  final dayStart = DateTime(day.year, day.month, day.day);
  final monthStart = DateTime(day.year, day.month, 1);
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
  var onlineSales = 0.0;
  var onlineSaleCount = 0;
  var onlineKhataReceived = 0.0;
  var onlineKhataReceivedCount = 0;
  var onlineKhataLoans = 0.0;
  var onlineKhataLoanCount = 0;
  var onlineVendorPayments = 0.0;
  var onlineVendorPaymentCount = 0;
  var onlineExpenses = 0.0;
  var onlineExpenseCount = 0;
  final todays = <CashFlowEvent>[];

  double signed(CashFlowEvent e) =>
      e.kind == CashFlowKind.adjustment
          ? e.amount // signed as stored
          : (e.kind.isIn ? e.amount : -e.amount);

  // Net cash per earlier day in this month, for the opening chain.
  final netsByDay = <DateTime, double>{};
  for (final e in allEvents) {
    if (_isBeforeDay(e.day, dayStart)) {
      // The chain never crosses a month boundary: an event from an
      // earlier month never enters this month's opening — not even
      // one recorded late, after the new month began.
      if (_isBeforeDay(e.day, monthStart)) continue;
      hasHistory = true;
      final d = DateTime(e.day.year, e.day.month, e.day.day);
      netsByDay[d] = (netsByDay[d] ?? 0.0) + signed(e);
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

  // Online in/out per earlier day in this month, and today's online
  // totals: the same walk over the separate online event list. Only
  // online kinds are counted; anything else in the list is ignored,
  // so a mixed list can never leak cash figures into the online
  // section (and vice versa — the cash walk above never sees these).
  // Earlier days keep in and out separate: the opening computation
  // below needs each day's take and outflows apart.
  final onlineInByDay = <DateTime, double>{};
  final onlineOutByDay = <DateTime, double>{};
  for (final e in onlineEvents ?? const <CashFlowEvent>[]) {
    if (!e.kind.isOnline) continue;
    if (_isBeforeDay(e.day, dayStart)) {
      if (_isBeforeDay(e.day, monthStart)) continue;
      final d = DateTime(e.day.year, e.day.month, e.day.day);
      if (e.kind.isIn) {
        onlineInByDay[d] = (onlineInByDay[d] ?? 0.0) + e.amount;
      } else {
        onlineOutByDay[d] = (onlineOutByDay[d] ?? 0.0) + e.amount;
      }
    } else if (_isSameDay(e.day, dayStart)) {
      if (e.kind == CashFlowKind.onlineSale) {
        onlineSales += e.amount;
        onlineSaleCount++;
      } else if (e.kind == CashFlowKind.onlineKhataReceived) {
        onlineKhataReceived += e.amount;
        onlineKhataReceivedCount++;
      } else if (e.kind == CashFlowKind.onlineKhataLoan) {
        onlineKhataLoans += e.amount;
        onlineKhataLoanCount++;
      } else if (e.kind == CashFlowKind.onlineVendorPayment) {
        onlineVendorPayments += e.amount;
        onlineVendorPaymentCount++;
      } else if (e.kind == CashFlowKind.onlineExpense) {
        onlineExpenses += e.amount;
        onlineExpenseCount++;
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

  // The recorded closing anchors the chain: the latest earlier day in
  // this month with a counted closing replaces the computed chain up
  // to and including itself — the cash counted at closing IS the
  // closing cash. Only the nets of the days after it still count
  // toward this opening. With no counted day, the opening is the
  // computed chain: every earlier net in the month, as before.
  final anchors = <DateTime, double>{};
  if (countedClosingsByDay != null) {
    for (final entry in countedClosingsByDay.entries) {
      final d = DateTime(entry.key.year, entry.key.month, entry.key.day);
      anchors[d] = entry.value;
    }
  }
  var opening = 0.0;
  DateTime? anchor;
  for (final d in anchors.keys) {
    if (_isBeforeDay(d, dayStart) && !_isBeforeDay(d, monthStart)) {
      if (anchor == null || d.isAfter(anchor)) anchor = d;
    }
  }
  if (anchor != null) {
    opening = anchors[anchor]!;
    hasHistory = true;
    for (final entry in netsByDay.entries) {
      if (entry.key.isAfter(anchor)) opening += entry.value;
    }
  } else {
    for (final net in netsByDay.values) {
      opening += net;
    }
  }

  // Opening online is the sum-and-subtract chain (v2.7.31): the SUM
  // over every earlier day in this month of [take(d) − out(d)].
  // Closing records hold only their own day's amounts, so no record
  // anchors or supersedes any earlier day — but a record's typed
  // onlineAmount IS that day's take as the shopkeeper stated it, so
  // it competes with the computed in for the day: the larger wins.
  // Days with no closing record use their computed in. The 1st has
  // no earlier days, so it opens at 0. The walk runs only when the
  // caller provided the online event list; without it the online
  // figures stay zero (the drawer view's contract).
  var openingOnline = 0.0;
  if (onlineEvents != null) {
    final typedTakes = <DateTime, double>{};
    if (onlineClosingAmountsByDay != null) {
      for (final entry in onlineClosingAmountsByDay.entries) {
        final d = DateTime(entry.key.year, entry.key.month, entry.key.day);
        if (_isBeforeDay(d, dayStart) && !_isBeforeDay(d, monthStart)) {
          typedTakes[d] = entry.value;
        }
      }
    }
    final days = <DateTime>{
      ...onlineInByDay.keys,
      ...onlineOutByDay.keys,
      ...typedTakes.keys,
    };
    for (final d in days) {
      final computedIn = onlineInByDay[d] ?? 0.0;
      final typed = typedTakes[d];
      final take = typed != null && typed > computedIn ? typed : computedIn;
      openingOnline += take - (onlineOutByDay[d] ?? 0.0);
    }
  }

  return DailyCashSummary(
    day: dayStart,
    openingCash: opening,
    openingOnline: openingOnline,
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
    onlineSales: onlineSales,
    onlineSaleCount: onlineSaleCount,
    onlineKhataReceived: onlineKhataReceived,
    onlineKhataReceivedCount: onlineKhataReceivedCount,
    onlineKhataLoans: onlineKhataLoans,
    onlineKhataLoanCount: onlineKhataLoanCount,
    onlineVendorPayments: onlineVendorPayments,
    onlineVendorPaymentCount: onlineVendorPaymentCount,
    onlineExpenses: onlineExpenses,
    onlineExpenseCount: onlineExpenseCount,
    countedClosing: countedClosing ?? anchors[dayStart],
    todaysEvents: todays,
    hasHistory: hasHistory,
  );
}

/// The recorded (counted) closing for every day that has one, keyed by
/// local calendar day. Latest Daily Closing record per day wins; the
/// figure is the record's cash amount when positive, else its total —
/// only when positive. This is the chain-anchor map for
/// [summarizeDailyCash]: a day's counted closing is the closing cash
/// the next day opens with.
/// The latest Daily Closing record per local calendar day: latest
/// timestamp wins, malformed date keys skipped. The ONE latest-record
/// rule — [countedClosingsByDay] and [latestClosingForDay] both read
/// it, so the card's Counted figure and its Cash/Online rows can
/// never be built from different records.
Map<DateTime, DailyClosingModel> latestClosingsByDay(
  List<DailyClosingModel> closings,
) {
  final latestByDay = <DateTime, DailyClosingModel>{};
  for (final c in closings) {
    final d = closingDateKeyDay(c.date);
    if (d == null) continue;
    final prev = latestByDay[d];
    if (prev == null || c.timestamp.compareTo(prev.timestamp) > 0) {
      latestByDay[d] = c;
    }
  }
  return latestByDay;
}

Map<DateTime, double> countedClosingsByDay(
  List<DailyClosingModel> closings,
) {
  final map = <DateTime, double>{};
  for (final entry in latestClosingsByDay(closings).entries) {
    final v =
        entry.value.cashAmount > 0 ? entry.value.cashAmount : entry.value.total;
    if (v > 0) map[entry.key] = v;
  }
  return map;
}

/// The typed online take per local calendar day from the latest Daily
/// Closing record for that day: latest timestamp wins, malformed date
/// keys skipped — the same latest-record rule as
/// [countedClosingsByDay]. A day is listed even when its onlineAmount
/// is 0: a typed 0 take still means "a record exists", and
/// max(0, computed in) is the computed in either way.
Map<DateTime, double> onlineClosingAmountsByDay(
  List<DailyClosingModel> closings,
) {
  final map = <DateTime, double>{};
  for (final entry in latestClosingsByDay(closings).entries) {
    map[entry.key] = entry.value.onlineAmount;
  }
  return map;
}

/// The latest Daily Closing record for [day], or null when none was
/// recorded that day. Same latest-record rule as
/// [countedClosingsByDay]: the Cash/Online rows read the SAME record
/// the Counted figure is built from.
DailyClosingModel? latestClosingForDay(
  List<DailyClosingModel> closings,
  DateTime day,
) {
  return latestClosingsByDay(closings)[DateTime(day.year, day.month, day.day)];
}

/// The local calendar day of a stored timestamp, or null when it cannot
/// be parsed. Same UTC-to-local rule as the sales date views.
DateTime? cashFlowDay(dynamic timestamp) {
  final parsed = AppDateUtils.parseDateTime(timestamp);
  if (parsed == null) return null;
  final local = parsed.isUtc ? parsed.toLocal() : parsed;
  return DateTime(local.year, local.month, local.day);
}

/// 'HH:mm' label for a stored timestamp, '' when it cannot be parsed.
String cashFlowTimeLabel(dynamic timestamp) {
  final parsed = AppDateUtils.parseDateTime(timestamp);
  if (parsed == null) return '';
  final local = parsed.isUtc ? parsed.toLocal() : parsed;
  return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
}

/// Builds the full drawer-movement history from the nodes the shop
/// already writes. This is the ONE place the cash event mapping lives:
/// the Daily Cash page stream and the dashboard's latest-closing
/// stream both call it, so the two views can never drift apart.
/// Online movements live in the parallel [buildOnlineFlowEvents];
/// the two lists partition the sources exactly (see its doc).
///
/// [customerNames] maps both a customer's numeric id and its database
/// key to the display name (the caller owns the customer list).
List<CashFlowEvent> buildCashFlowEvents({
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required Map<String, String> customerNames,
  required List<DailyCashAdjustment> adjustments,
}) {
  final events = <CashFlowEvent>[];
  for (final s in sales) {
    final d = cashFlowDay(s.timestamp);
    if (d == null) continue;
    final cash = cashFromSale(s);
    if (cash <= 0) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.cashSale,
      day: d,
      amount: cash,
      label: 'Sale ${s.id}',
      detail: cashFlowTimeLabel(s.timestamp),
      timestamp: AppDateUtils.parseDateTime(s.timestamp),
    ));
  }
  for (final e in expenses) {
    final d = cashFlowDay(e.timestamp);
    if (d == null) continue;
    // Online-method expenses move the online balance, not the
    // drawer: they belong to [buildOnlineFlowEvents]. Legacy rows
    // carry no method and read as 'Cash', so they stay here exactly
    // as before.
    if (isOnlineMethod(e.paymentMethod)) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.expense,
      day: d,
      amount: e.amount,
      label: e.description.isEmpty ? 'Expense' : e.description,
      detail: '${cashFlowTimeLabel(e.timestamp)} · ${e.category}',
      timestamp: AppDateUtils.parseDateTime(e.timestamp),
    ));
  }
  for (final po in orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (!isCashMethod(pay['payment_method']?.toString() ?? 'Cash')) {
        continue;
      }
      // 'Cash (Previous Day)' (old label 'Cash (Tomorrow)') counts on
      // the day BEFORE its timestamp day: entered on the 3rd, it counts
      // on the 2nd (v2.7.28 — the shopkeeper's final rule: "tomorrow"
      // means the day that went away). The month-boundary chain rule is
      // unchanged: an event shifted into the previous month never enters
      // the new month's opening, exactly like any event from that month.
      final stampDay = cashFlowDay(pay['timestamp']);
      if (stampDay == null) continue;
      final d = isPreviousDayCashMethod(pay['payment_method']?.toString())
          ? stampDay.subtract(const Duration(days: 1))
          : stampDay;
      final rawAmount = pay['amount'];
      final amount = rawAmount is num
          ? rawAmount.toDouble()
          : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
      if (amount <= 0) continue;
      events.add(CashFlowEvent(
        kind: CashFlowKind.vendorPayment,
        day: d,
        amount: amount,
        label: po.vendorName.isEmpty ? 'Vendor payment' : po.vendorName,
        detail: '${cashFlowTimeLabel(pay['timestamp'])} · PO #${po.id}',
        timestamp: AppDateUtils.parseDateTime(pay['timestamp']),
      ));
    }
  }
  for (final k in khata) {
    // Manual cash loans (cash taken by the customer) deduct from
    // today's drawer the moment they are added; sale-linked credit
    // loans move no cash and are skipped — see khataEntryMovesCash.
    if (!khataEntryMovesCash(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    )) {
      continue;
    }
    final d = cashFlowDay(k.timestamp);
    if (d == null) continue;
    events.add(CashFlowEvent(
      kind: k.isPayment ? CashFlowKind.khataReceived : CashFlowKind.khataLoan,
      day: d,
      amount: k.amount,
      label: customerNames[k.customerId] ?? 'Customer ${k.customerId}',
      detail: cashFlowTimeLabel(k.timestamp),
      timestamp: AppDateUtils.parseDateTime(k.timestamp),
    ));
  }
  for (final a in adjustments) {
    final d = cashFlowDay(a.timestamp);
    if (d == null) continue;
    if (a.amount == 0) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.adjustment,
      day: d,
      amount: a.amount,
      label: a.reason.isEmpty ? 'Drawer correction' : a.reason,
      detail: cashFlowTimeLabel(a.timestamp),
      timestamp: AppDateUtils.parseDateTime(a.timestamp),
    ));
  }
  return events;
}

/// Builds the full ONLINE-movement history from the same nodes
/// [buildCashFlowEvents] reads: the online-bucket counterpart of the
/// drawer list. Every event here moves the online balance, never the
/// drawer; every cash-moving record is excluded, so the two lists
/// partition the sources exactly — no record is counted twice and
/// none is dropped. Drawer corrections (adjustments) have no payment
/// method and never appear here. Online events bucket to their
/// timestamp day (the previous-day shift applies only to cash-bucket
/// vendor payments in [buildCashFlowEvents]).
///
/// Only the dashboard's latest-closing stream calls this today (the
/// Daily Cash drawer view reads cash events only).
List<CashFlowEvent> buildOnlineFlowEvents({
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required Map<String, String> customerNames,
}) {
  final events = <CashFlowEvent>[];
  for (final s in sales) {
    final d = cashFlowDay(s.timestamp);
    if (d == null) continue;
    final online = onlineFromSale(s);
    if (online <= 0) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.onlineSale,
      day: d,
      amount: online,
      label: 'Sale ${s.id}',
      detail: cashFlowTimeLabel(s.timestamp),
      timestamp: AppDateUtils.parseDateTime(s.timestamp),
    ));
  }
  for (final e in expenses) {
    final d = cashFlowDay(e.timestamp);
    if (d == null) continue;
    if (!isOnlineMethod(e.paymentMethod)) continue;
    events.add(CashFlowEvent(
      kind: CashFlowKind.onlineExpense,
      day: d,
      amount: e.amount,
      label: e.description.isEmpty ? 'Expense' : e.description,
      detail: '${cashFlowTimeLabel(e.timestamp)} · ${e.category}',
      timestamp: AppDateUtils.parseDateTime(e.timestamp),
    ));
  }
  for (final po in orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (!isOnlineMethod(pay['payment_method']?.toString())) {
        continue;
      }
      final d = cashFlowDay(pay['timestamp']);
      if (d == null) continue;
      final rawAmount = pay['amount'];
      final amount = rawAmount is num
          ? rawAmount.toDouble()
          : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
      if (amount <= 0) continue;
      events.add(CashFlowEvent(
        kind: CashFlowKind.onlineVendorPayment,
        day: d,
        amount: amount,
        label: po.vendorName.isEmpty ? 'Vendor payment' : po.vendorName,
        detail: '${cashFlowTimeLabel(pay['timestamp'])} · PO #${po.id}',
        timestamp: AppDateUtils.parseDateTime(pay['timestamp']),
      ));
    }
  }
  for (final k in khata) {
    // Mirror of the cash loop: online Wasool adds to the online
    // balance the moment it is recorded; a manual loan handed over
    // online deducts from it. Sale-linked credit loans move no money
    // in either bucket — see khataEntryMovesOnline.
    if (!khataEntryMovesOnline(
      type: k.type,
      paymentMethod: k.paymentMethod,
      saleId: k.saleId,
    )) {
      continue;
    }
    final d = cashFlowDay(k.timestamp);
    if (d == null) continue;
    events.add(CashFlowEvent(
      kind: k.isPayment
          ? CashFlowKind.onlineKhataReceived
          : CashFlowKind.onlineKhataLoan,
      day: d,
      amount: k.amount,
      label: customerNames[k.customerId] ?? 'Customer ${k.customerId}',
      detail: cashFlowTimeLabel(k.timestamp),
      timestamp: AppDateUtils.parseDateTime(k.timestamp),
    ));
  }
  return events;
}

/// The counted figure from the latest Daily Closing record for [day],
/// or null when no closing was recorded that day. Closing records carry
/// a 'YYYY-MM-DD' date key; [day] is a local calendar day. Delegates to
/// [countedClosingsByDay] so the latest-record rule lives in one place.
double? countedClosingForDay(
  List<DailyClosingModel> closings,
  DateTime day,
) {
  return countedClosingsByDay(closings)[
      DateTime(day.year, day.month, day.day)];
}

/// Parses a Daily Closing 'YYYY-MM-DD' date key into a local calendar
/// day, or null when malformed. Built by hand: DateTime.parse treats
/// date-only strings as UTC, which would shift the day.
DateTime? closingDateKeyDay(String dateKey) {
  final parts = dateKey.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  return DateTime(y, m, d);
}

/// The latest day with any drawer activity: the newest cash-flow event
/// day or Daily Closing date, whichever is later. Null when there is
/// nothing at all (fresh shop, no records yet).
DateTime? latestCashDay(
  List<CashFlowEvent> events,
  List<DailyClosingModel> closings,
) {
  DateTime? latest;
  for (final e in events) {
    if (latest == null || e.day.isAfter(latest)) latest = e.day;
  }
  for (final c in closings) {
    final d = closingDateKeyDay(c.date);
    if (d == null) continue;
    if (latest == null || d.isAfter(latest)) latest = d;
  }
  return latest;
}

/// The day the dashboard closing card summarizes: the latest day with
/// drawer activity — except in a new month with no activity yet, the
/// card shows the month-start baseline day (opening 0, zeros) instead
/// of the previous month's closing as "today". With no records at
/// all, null (the card keeps its "no closing recorded yet" state).
DateTime? dashboardClosingDay(
  List<CashFlowEvent> events,
  List<DailyClosingModel> closings,
  DateTime today,
) {
  final latest = latestCashDay(events, closings);
  if (latest == null) return null;
  final monthStart = DateTime(today.year, today.month, 1);
  if (latest.isBefore(monthStart)) return monthStart;
  return latest;
}

/// The first day of the calendar month before [day]'s month.
DateTime previousMonthOf(DateTime day) => day.month == 1
    ? DateTime(day.year - 1, 12, 1)
    : DateTime(day.year, day.month - 1, 1);

/// The totals for one calendar month, for the "Previous month" card.
/// [month] is any day in the month. The month opens at 0 (monthly
/// reset), so the final expected closing is the month's net.
class MonthCashSummary {
  /// First day of the month.
  final DateTime month;
  final double cashIn;
  final double cashOut;
  final double net;
  final double expectedClosing;

  /// The last counted figure from a Daily Closing record in the
  /// month, when one exists. Comparison-only, never part of the math.
  final double? countedClosing;

  /// True when the month has any drawer movement or closing record.
  final bool hasActivity;

  const MonthCashSummary({
    required this.month,
    required this.cashIn,
    required this.cashOut,
    required this.net,
    required this.expectedClosing,
    required this.countedClosing,
    required this.hasActivity,
  });

  /// Final expected closing minus the last counted closing, when a
  /// count exists. Positive means the count is short of the computed
  /// closing; negative means the count exceeds it.
  double? get countedDifference =>
      countedClosing == null ? null : expectedClosing - countedClosing!;
}

/// Aggregates one calendar month from the full event history. Events
/// from other months never count — including late entries dated in
/// another month. The counted figure is the latest Daily Closing
/// record in the month (its cash amount when positive, else its
/// total, only when positive), mirroring [countedClosingForDay].
MonthCashSummary summarizeMonthCash(
  DateTime month,
  List<CashFlowEvent> allEvents,
  List<DailyClosingModel> closings,
) {
  final monthStart = DateTime(month.year, month.month, 1);
  final nextMonth = month.month == 12
      ? DateTime(month.year + 1, 1, 1)
      : DateTime(month.year, month.month + 1, 1);
  var cashIn = 0.0;
  var cashOut = 0.0;
  var hasActivity = false;

  double signed(CashFlowEvent e) =>
      e.kind == CashFlowKind.adjustment
          ? e.amount // signed as stored
          : (e.kind.isIn ? e.amount : -e.amount);

  for (final e in allEvents) {
    if (_isBeforeDay(e.day, monthStart) || !_isBeforeDay(e.day, nextMonth)) {
      continue;
    }
    hasActivity = true;
    final s = signed(e);
    if (s >= 0) {
      cashIn += s;
    } else {
      cashOut += -s;
    }
  }

  DailyClosingModel? latest;
  for (final c in closings) {
    final d = closingDateKeyDay(c.date);
    if (d == null) continue;
    if (_isBeforeDay(d, monthStart) || !_isBeforeDay(d, nextMonth)) continue;
    hasActivity = true;
    if (latest == null || c.timestamp.compareTo(latest.timestamp) > 0) {
      latest = c;
    }
  }
  double? counted;
  if (latest != null) {
    final v = latest.cashAmount > 0 ? latest.cashAmount : latest.total;
    if (v > 0) counted = v;
  }

  final net = cashIn - cashOut;
  return MonthCashSummary(
    month: monthStart,
    cashIn: cashIn,
    cashOut: cashOut,
    net: net,
    expectedClosing: net,
    countedClosing: counted,
    hasActivity: hasActivity,
  );
}

/// The dashboard closing card's data: the computed drawer summary for
/// the latest day with any drawer activity, plus that day's total sales
/// revenue (all payment methods) for the NET SALES figure.
class LatestClosingSnapshot {
  final DateTime day;
  final DailyCashSummary summary;
  final double netSales;

  /// Revenue by payment method for [day], split-payment legs attributed
  /// per leg exactly as in [DashboardMetrics.fromSales] — the FALLBACK
  /// for the Daily Closing card's Cash/Online rows. Built from the same
  /// day's sales as [netSales], so the rows and the hero can never
  /// disagree when no closing split exists.
  final Map<String, double> revenueByPaymentMethod;

  /// The day's Daily Closing record split: cash in drawer and online.
  /// 0/0 when no closing was recorded for [day]. The card's Cash/Online
  /// rows show this split when its parts sum > 0 (see closingCardSplit
  /// in dashboard_metrics.dart); otherwise they fall back to
  /// [revenueByPaymentMethod].
  final double closingCashAmount;
  final double closingOnlineAmount;

  const LatestClosingSnapshot({
    required this.day,
    required this.summary,
    required this.netSales,
    required this.revenueByPaymentMethod,
    this.closingCashAmount = 0.0,
    this.closingOnlineAmount = 0.0,
  });
}
