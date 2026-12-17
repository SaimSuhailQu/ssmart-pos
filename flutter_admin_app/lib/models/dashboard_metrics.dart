import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// Payment-method revenue buckets shared by the Copy Note
/// (_copyDailySummary) and the Daily Closing card rows: one predicate
/// set, one source of truth, so the two can never disagree about a
/// day's split. Keys are matched case-insensitively by substring, and
/// each bucket sums its own matches independently — exactly as the
/// Copy Note always has. Note 'JazzCash' matches BOTH the cash bucket
/// (it contains 'cash') and the online bucket: that double count is
/// the long-standing Copy Note behavior, preserved here deliberately
/// so the rows and the note agree.
double cashBucketRevenue(Map<String, double> revenueByPaymentMethod) {
  return revenueByPaymentMethod.entries
      .where((e) => e.key.toLowerCase().contains('cash'))
      .fold<double>(0.0, (sum, e) => sum + e.value);
}

double onlineBucketRevenue(Map<String, double> revenueByPaymentMethod) {
  return revenueByPaymentMethod.entries
      .where(
        (e) =>
            e.key.toLowerCase().contains('online') ||
            e.key.toLowerCase().contains('bank') ||
            e.key.toLowerCase().contains('card') ||
            e.key.toLowerCase().contains('jazz') ||
            e.key.toLowerCase().contains('easy'),
      )
      .fold<double>(0.0, (sum, e) => sum + e.value);
}

double khataBucketRevenue(Map<String, double> revenueByPaymentMethod) {
  return revenueByPaymentMethod.entries
      .where(
        (e) =>
            e.key.toLowerCase().contains('khata') ||
            e.key.toLowerCase().contains('credit'),
      )
      .fold<double>(0.0, (sum, e) => sum + e.value);
}

/// The day's non-sales inputs the dashboard totals need, combined from
/// their own streams (see FirebaseService.getDashboardInputsStream).
class DashboardInputs {
  final List<ExpenseModel> expenses;
  final List<PurchaseOrderModel> orders;
  final List<KhataCashEntry> khata;
  final List<DailyClosingModel> closings;

  /// The day's pool transfers / owner draws (v2.7.96): only the Total
  /// Sale History card reads them, so no money movement is missing
  /// from view. Display only — movements never enter the day model.
  final List<CashMovement> movements;

  /// The day's drawer corrections (v2.7.97): the cap behind the
  /// correction-paired deposit exclusion — see [operatingDepositOut].
  final List<DailyCashAdjustment> adjustments;

  const DashboardInputs({
    this.expenses = const [],
    this.orders = const [],
    this.khata = const [],
    this.closings = const [],
    this.movements = const [],
    this.adjustments = const [],
  });
}

/// The five plain numbers on the dashboard (v2.7.30, Option A): the
/// hero Total Sale and the four Performance-grid cards, for ONE day.
/// Computed from the same single-source-of-truth day model Daily Cash
/// uses ([DayAccounting] — see daily_cash.dart), so the dashboard can
/// never disagree with Daily Cash about a day.
///
/// Total Sale = effective cash sales + effective online sales +
/// udhaar bills (v2.7.44 — the shopkeeper's locked spec, replacing
/// the v2.7.35 closing + expenses + vendor formula, which he called
/// fake vendor inflation). Effective sales are the recorded bills
/// plus the unbilled sales recovered from the closing count; khata
/// Wasool for TODAY's credit counts in the sale (it is inside the
/// unbilled inference), Wasool for OLDER credit feeds inflow only
/// (v2.7.97); udhaar is the credit part of the recorded bills,
/// shown as "of which", never added twice.
/// When the day has no closing record, the extras are zero and the
/// total is the recorded bills only — expenses and vendor payments
/// are never added on top of bills.
class DashboardDayTotals {
  /// The unified day model: every figure below derives from it.
  final DayAccounting accounting;

  /// All of the day's expenses, every payment method.
  final double expensesTotal;

  /// All of the day's vendor payments, every payment method,
  /// bucketed to their entry date (no day-shift since v2.7.44).
  final double vendorPaymentsTotal;

  /// True when the day has a usable Daily Closing record.
  final bool usedClosingRecord;

  /// The day's pool transfers / owner draws (v2.7.96): the movements
  /// behind [transfersLine]. Display only — they never enter the day
  /// model, so totalSale is untouched by them.
  final List<CashMovement> transfersToday;

  const DashboardDayTotals({
    required this.accounting,
    required this.expensesTotal,
    required this.vendorPaymentsTotal,
    required this.usedClosingRecord,
    this.transfersToday = const [],
  });

  /// The day's closing record split (cash + online take) when one
  /// exists, else the recorded bills total — the old "closing term"
  /// meaning, kept for the Copy Note's fallback wording.
  double get closingSale => accounting.hasClosing
      ? (accounting.closingCash ?? 0.0) + (accounting.closingOnline ?? 0.0)
      : accounting.recordedBills;

  /// Goods sold on credit from the day's sales: LOAN khata entries
  /// linked to a sale (v2.7.43 smart matching). Manual cash loans
  /// are excluded. This is the credit part of the recorded bills —
  /// shown as "of which", never added to [totalSale].
  double get saleLinkedUdhaar => accounting.udhaarBills;

  /// Online money in: effective online sales + online Wasool.
  double get totalOnline => accounting.effectiveOnlineIn;

  /// Cash money in: effective cash sales + cash Wasool.
  double get totalOffline => accounting.effectiveCashIn;

  /// The hero number: one big total of everything today. Each rupee
  /// counts once: sale-linked udhaar is part of the recorded bills,
  /// never an addend of its own.
  double get totalSale => accounting.totalSale;

  /// The hero subtext: the three addends, always shown so the total can
  /// be checked at a glance. Amounts are plain numbers (no "Rs.").
  String breakdownLine(String Function(double) formatAmount) {
    return 'Bills ${formatAmount(accounting.recordedBills)} + '
        'Unbilled cash ${formatAmount(accounting.extraCashSales)} + '
        'Unbilled online ${formatAmount(accounting.extraOnlineSales)}';
  }

  /// The second subtext line, directly under [breakdownLine]: the
  /// credit part of the recorded bills, always shown (even 0) so the
  /// relationship stays visible and nothing looks hidden.
  String ofWhichUdhaarLine(String Function(double) formatAmount) {
    return 'of which Udhaar ${formatAmount(saleLinkedUdhaar)} on credit';
  }

  /// The wasool reconciliation line (v2.7.54, split v2.7.97): the
  /// drawer/online totals at a glance — each channel's effective in
  /// split into the legs that make it up, from this SAME day model,
  /// display only, never a second computation. Only nonzero legs are
  /// listed, so a day with no wasool reads cleanly ("Cash in 5,100
  /// (unbilled 5,100)"); a day with no closing record reconciles
  /// from the recorded figures (bills + wasool today); a zero channel
  /// shows its bare total with no parenthetical. Only TODAY's cash
  /// in is listed (v2.7.113): on a closed day bills + unbilled —
  /// the same-day Wasool is inside the unbilled figure, so listing
  /// it too would double-count the parenthetical, and the older
  /// Wasool is previous cash (the pile), not today's cash in. With
  /// no closing the legs are bills + wasool today.
  String inflowReconciliationLine(String Function(double) formatAmount) {
    final hasClosing = accounting.hasClosing;
    return '${_reconciliationSide('Cash in', accounting.effectiveCashIn, [
          MapEntry('bills', accounting.cashBills),
          MapEntry('unbilled', accounting.extraCashSales),
          if (!hasClosing)
            MapEntry('wasool today', accounting.khataWasoolSameDayCash),
        ], formatAmount)} • ${_reconciliationSide('Online in', accounting.effectiveOnlineIn, [
          MapEntry('bills', accounting.onlineBills),
          MapEntry('unbilled', accounting.extraOnlineSales),
          if (!hasClosing)
            MapEntry('wasool today', accounting.khataWasoolSameDayOnline),
        ], formatAmount)}';
  }

  /// The drawer/pile split of the closing cash balance (v2.7.97,
  /// scope addition): the drawer (today's cash) and the pile
  /// (saved/previous cash) are ALWAYS two separate numbers, never
  /// merged into one unexplained total. Drawer = the counted take
  /// on a closed day, else the expected take (effective in −
  /// today's out). Pile = the ACTUAL balance minus the drawer.
  /// [closingCashBalance] is REQUIRED and must be the true
  /// carried-forward balance — the Daily Cash summary's balance,
  /// corrections and movements folded in — NOT the model balance
  /// ([accounting.closingCashBalance]), which carries opening 0
  /// here and omits corrections/movements: passing it would show a
  /// wrong (even negative) pile. Empty when the balance is zero
  /// and nothing was counted — nothing to split.
  String balancesLine(
    String Function(double) formatAmount,
    double closingCashBalance,
  ) {
    final a = accounting;
    final drawer = usedClosingRecord
        ? (a.closingCash ?? 0.0)
        : a.effectiveCashIn - a.todayCashOut;
    final pile = closingCashBalance - drawer;
    if (closingCashBalance == 0 && drawer == 0 && pile == 0) return '';
    return 'Drawer ${formatAmount(drawer)} + Pile ${formatAmount(pile)}'
        ' = ${formatAmount(closingCashBalance)}';
  }

  /// The outflow reconciliation line (v2.7.59): the payouts that
  /// feed the unbilled computation — each channel's total, ALWAYS
  /// shown (a 0 reads as 0, proving nothing was counted), with the
  /// nonzero components behind it, from this SAME day model,
  /// display only, never a second computation. Cash shows the
  /// today's-drawer legs (vendors / expenses / udhaar out /
  /// deposits — today's-cash deposits leave the drawer like a
  /// vendor payment, v2.7.97) plus the saved-cash leg where
  /// nonzero; online shows its three legs.
  /// Zero legs are omitted, matching the inflow line's convention.
  /// Saved-cash outflows never enter the unbilled figures, so a
  /// saved-cash payout leaves the sale total unchanged — the line
  /// shows it so the user can see exactly that.
  String outflowReconciliationLine(String Function(double) formatAmount) {
    return '${_reconciliationSide('Cash out', accounting.cashOut, [
          MapEntry('vendors', accounting.todayVendorPayments),
          MapEntry('expenses', accounting.todayExpenses),
          MapEntry('udhaar out', accounting.todayKhataLoans),
          MapEntry('deposits', accounting.todayDepositOut),
          MapEntry('saved-cash', accounting.savedCashOut),
        ], formatAmount)} • ${_reconciliationSide('Online out', accounting.onlineOut, [
          MapEntry('vendors', accounting.onlineVendorPayments),
          MapEntry('expenses', accounting.onlineExpenses),
          MapEntry('udhaar out', accounting.onlineKhataLoans),
        ], formatAmount)}';
  }

  /// The pool-transfers line (v2.7.96): the day's Cash → Online
  /// deposits, Online → Cash withdrawals and owner draws, in the same
  /// plain style as the in/out lines. Empty when the day has no
  /// movements, so days without transfers read exactly as before.
  /// Display only: transfers move money between the pools and never
  /// change totalSale, cash in/out, net or closing.
  String transfersLine(String Function(double) formatAmount) {
    if (transfersToday.isEmpty) return '';
    var deposits = 0.0;
    var withdrawals = 0.0;
    var draws = 0.0;
    for (final m in transfersToday) {
      switch (m.kind) {
        case CashMovementKind.deposit:
          deposits += m.amount;
        case CashMovementKind.withdrawal:
          withdrawals += m.amount;
        case CashMovementKind.ownerDraw:
          draws += m.amount;
      }
    }
    return _reconciliationSide(
      'Transfers',
      deposits + withdrawals + draws,
      [
        MapEntry('deposit', deposits),
        MapEntry('withdrawal', withdrawals),
        MapEntry('owner draw', draws),
      ],
      formatAmount,
    );
  }

  String _reconciliationSide(
    String label,
    double total,
    List<MapEntry<String, double>> legs,
    String Function(double) formatAmount,
  ) {
    final shown = legs
        .where((leg) => leg.value.abs() > 0.005)
        .map((leg) => '${leg.key} ${formatAmount(leg.value)}')
        .toList();
    if (shown.isEmpty) return '$label ${formatAmount(total)}';
    return '$label ${formatAmount(total)} (${shown.join(' + ')})';
  }
}

/// The dashboard closing card's data: the computed drawer summary for
/// the latest day with any drawer activity, plus that day's total sales
/// revenue (all payment methods) for the NET SALES figure. Lives here
/// (not in daily_cash.dart) because [totals] is a [DashboardDayTotals]
/// and daily_cash.dart cannot import this file (circular).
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
  /// 0/0 when no closing was recorded for [day].
  final double closingCashAmount;
  final double closingOnlineAmount;

  /// The closing day's unified day model ([DashboardDayTotals]): the
  /// card headline (TOTAL SALE) and its breakdown read this, so the
  /// headline and the hero can never disagree — the hero reads the
  /// same model for its own day. Null only when the stream could not
  /// build it; the card then falls back to [netSales].
  final DashboardDayTotals? totals;

  const LatestClosingSnapshot({
    required this.day,
    required this.summary,
    required this.netSales,
    required this.revenueByPaymentMethod,
    this.closingCashAmount = 0.0,
    this.closingOnlineAmount = 0.0,
    this.totals,
  });
}

/// The effective Daily Cash day of a vendor payment record: its
/// timestamp day, always. The v2.7.28 day-shift for 'Cash (Previous
/// Day)' payments is GONE for outflows (v2.7.44): saved-cash
/// payments deduct from the Cash Pool on their entry date and never
/// shift into day−1's todayCashOut. Khata ledger entries keep their
/// timestamp-day placement separately.
DateTime? vendorPaymentDay(Map<String, dynamic> payment) {
  return cashFlowDay(payment['timestamp']);
}

double _paymentAmount(Map<String, dynamic> payment) {
  final rawAmount = payment['amount'];
  return rawAmount is num
      ? rawAmount.toDouble()
      : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
}

/// The dashboard's five numbers for [day] (a local calendar day).
/// Pure: no streams, no Firebase, fully unit-testable. Delegates to
/// the single-source-of-truth day model ([computeDayAccounting]);
/// the v2.7.43 sale-link matching lives in [saleLinkedUdhaarForDay]
/// and is shared verbatim with the desktop mirror.
DashboardDayTotals dashboardDayTotals({
  required DateTime day,
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required List<DailyClosingModel> closings,
  // v2.7.96: the day's pool transfers, for the Total Sale History
  // card's transfers line. Display only — never enters the day model.
  List<CashMovement> movements = const [],
  // v2.7.97: the day's drawer corrections, for the correction-paired
  // deposit cap (see [operatingDepositOut]): a correction and its
  // paired deposit net to zero in the sale. Display only otherwise.
  List<DailyCashAdjustment> adjustments = const [],
  // v2.7.119: the day's true opening — the Daily Cash summary's
  // pool-chain opening (yesterday's closing balance carried
  // forward). The dashboard passes it; other callers keep the 0.0
  // default and their figures never move: no getter here reads the
  // opening, and the sale/in/out figures are computed from today's
  // flows alone. Without it the Daily Statement header read
  // "Opening Rs. 0" on every day, including Dec 9, which opens at
  // Dec 8's closing 22,320.
  double openingCash = 0.0,
  double openingOnline = 0.0,
}) {
  final dayKey = DateTime(day.year, day.month, day.day);
  final accounting = computeDayAccounting(
    day: dayKey,
    sales: sales,
    expenses: expenses,
    orders: orders,
    khata: khata,
    closing: latestClosingForDay(closings, dayKey),
    movements: movements,
    adjustments: adjustments,
    openingCash: openingCash,
    openingOnline: openingOnline,
  );
  var expensesTotal = 0.0;
  for (final e in expenses) {
    if (cashFlowDay(e.timestamp) != dayKey) continue;
    expensesTotal += e.amount;
  }
  var vendorPaymentsTotal = 0.0;
  for (final po in orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (vendorPaymentDay(pay) != dayKey) continue;
      final amount = _paymentAmount(pay);
      if (amount <= 0) continue;
      vendorPaymentsTotal += amount;
    }
  }
  final todaysMovements =
      movements.where((m) => m.day == dayKey).toList(growable: false);
  return DashboardDayTotals(
    accounting: accounting,
    expensesTotal: expensesTotal,
    vendorPaymentsTotal: vendorPaymentsTotal,
    usedClosingRecord: accounting.hasClosing,
    transfersToday: todaysMovements,
  );
}

/// Day-bucketed, memoised [dashboardDayTotals] for one snapshot of
/// the inputs (v2.7.209, performance refinement).
///
/// Why: one dashboard recompute used to call [dashboardDayTotals]
/// about 53 times (7 chart days + 14 week-summary days + 30 history
/// days + today/yesterday), and every call scanned the FULL sales,
/// expenses, orders and khata lists — all-history lists, since the
/// dashboard sales stream is unbounded until the ts backfill lands.
/// Any stream emission anywhere therefore re-scanned everything
/// dozens of times on the UI thread: the hanging/slowness.
///
/// The day engine is day-scoped by construction — every loop in
/// [computeDayAccounting], [sameDayWasoolByKey] and
/// [dayUdhaarBreakdown] filters to the target day before touching a
/// record — so bucketing the inputs by day ONCE and computing each
/// day from its own slice yields byte-identical figures. Relative
/// order inside a day is preserved (stable filter), which the
/// sale-link matching depends on. Orders bucket by the days they
/// hold a payment on; the engine still filters payments by day
/// inside the PO, so sums are unchanged. Movements, adjustments
/// and closings are small and pass through whole, exactly as
/// before.
///
/// The cache lives for ONE snapshot: construct it from the current
/// lists, read every day from it, discard it. A new emission means
/// a new cache, so no figure can ever be served stale — the memo
/// key is (day, openingCash, openingOnline) within the snapshot
/// only.
class DashboardDayTotalsCache {
  DashboardDayTotalsCache({
    required List<Sale> sales,
    required List<ExpenseModel> expenses,
    required List<PurchaseOrderModel> orders,
    required List<KhataCashEntry> khata,
    required List<DailyClosingModel> closings,
    List<CashMovement> movements = const [],
    List<DailyCashAdjustment> adjustments = const [],
  })  : _closings = closings,
        _movements = movements,
        _adjustments = adjustments {
    for (final s in sales) {
      final day = cashFlowDay(s.timestamp);
      if (day != null) (_salesByDay[day] ??= []).add(s);
    }
    for (final e in expenses) {
      final day = cashFlowDay(e.timestamp);
      if (day != null) (_expensesByDay[day] ??= []).add(e);
    }
    for (final k in khata) {
      final day = cashFlowDay(k.timestamp);
      if (day != null) (_khataByDay[day] ??= []).add(k);
    }
    for (final po in orders) {
      final days = <DateTime>{};
      for (final raw in po.payments) {
        if (raw is! Map) continue;
        final day = cashFlowDay(raw['timestamp']);
        if (day != null) days.add(day);
      }
      for (final day in days) {
        (_ordersByDay[day] ??= []).add(po);
      }
    }
  }

  final List<DailyClosingModel> _closings;
  final List<CashMovement> _movements;
  final List<DailyCashAdjustment> _adjustments;
  final _salesByDay = <DateTime, List<Sale>>{};
  final _expensesByDay = <DateTime, List<ExpenseModel>>{};
  final _ordersByDay = <DateTime, List<PurchaseOrderModel>>{};
  final _khataByDay = <DateTime, List<KhataCashEntry>>{};
  final _memo = <String, DashboardDayTotals>{};

  /// The day's sales slice (original order preserved).
  List<Sale> salesOn(DateTime day) =>
      _salesByDay[DateTime(day.year, day.month, day.day)] ?? const [];

  /// The day's khata slice (original order preserved).
  List<KhataCashEntry> khataOn(DateTime day) =>
      _khataByDay[DateTime(day.year, day.month, day.day)] ?? const [];

  /// [dashboardDayTotals] for [day], computed from the day's slices
  /// and memoised within this snapshot.
  DashboardDayTotals totalsFor(
    DateTime day, {
    double openingCash = 0.0,
    double openingOnline = 0.0,
  }) {
    final dayKey = DateTime(day.year, day.month, day.day);
    final key =
        '${dayKey.millisecondsSinceEpoch}|$openingCash|$openingOnline';
    return _memo.putIfAbsent(
      key,
      () => dashboardDayTotals(
        day: dayKey,
        sales: _salesByDay[dayKey] ?? const [],
        expenses: _expensesByDay[dayKey] ?? const [],
        orders: _ordersByDay[dayKey] ?? const [],
        khata: _khataByDay[dayKey] ?? const [],
        closings: _closings,
        movements: _movements,
        adjustments: _adjustments,
        openingCash: openingCash,
        openingOnline: openingOnline,
      ),
    );
  }
}

/// True when the day has no trading activity yet: no sale value, no
/// bills, and no closing record. On such a morning the vs-yesterday
/// comparison is meaningless — 0 against yesterday's take reads as
/// a 100% collapse — so the dashboard renders it neutrally (no red,
/// no down triangle) until the first activity lands. The delta math
/// itself is untouched; only the display is gated.
bool dayHasNoActivityYet({
  required DashboardDayTotals totals,
  required int billCount,
}) =>
    totals.totalSale.abs() < 0.005 &&
    billCount == 0 &&
    !totals.usedClosingRecord;

/// One row of the Total Sale history (v2.7.32): a day and its five
/// plain numbers, exactly as the hero shows them for that day, plus
/// the itemised udhaar breakdown behind the of-which line (v2.7.54),
/// computed here from the same inputs so the verification list can
/// never disagree with the row's figures.
class TotalSaleHistoryRow {
  final DateTime day;
  final DashboardDayTotals totals;
  final DayUdhaarBreakdown udhaarBreakdown;

  /// The TRUE carried-forward cash balance for the day (v2.7.97):
  /// the Daily Cash summary's balance — opening chain, drawer
  /// corrections and pool movements folded in — so the row's
  /// drawer/pile split agrees with the Daily Cash screen exactly.
  /// (Closed-day refunds are not in the dashboard inputs, so they
  /// are the one known gap; the Daily Cash screen is authoritative
  /// for the balance when a refund posted onto the day.)
  final double closingCashBalance;

  /// The cash the day opens with (v2.7.117): the pool chain's
  /// opening from the SAME Daily Cash summary call as
  /// [closingCashBalance] — so the brain's self-check can compare
  /// it against yesterday's closing without a second summary call.
  final double openingCashBalance;

  /// The TRUE carried-forward online balance for the day (v2.7.112):
  /// the same Daily Cash summary's online balance — opening online,
  /// online in/out and pool movements folded in — read from the SAME
  /// summary call as [closingCashBalance], so the two can never
  /// disagree. This is the figure the brain must quote as
  /// "yesterday's closing online": the day's online TAKE (the
  /// closing record's onlineAmount, e.g. Dec 7's 2,130) is a flow,
  /// never a balance, and feeding it to the brain made the
  /// yesterday answer quote 2,130 as the closing online balance
  /// when the true balance was 11,880.
  final double closingOnlineBalance;

  const TotalSaleHistoryRow({
    required this.day,
    required this.totals,
    required this.udhaarBreakdown,
    required this.closingCashBalance,
    required this.closingOnlineBalance,
    this.openingCashBalance = 0.0,
  });
}

/// The Total Sale history: [dashboardDayTotals] for each of the last
/// [daysBack] days, recent first, keeping only days with something to
/// show (a nonzero Total Sale, or a closing record). Pure: no streams,
/// no Firebase. Computed lazily when the history is opened, never on
/// every dashboard build.
List<TotalSaleHistoryRow> totalSaleHistory({
  required DateTime now,
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required List<DailyClosingModel> closings,
  // v2.7.96: the pool transfers behind each row's transfers line.
  List<CashMovement> movements = const [],
  // v2.7.97: the drawer corrections behind the deposit cap — see
  // [dashboardDayTotals]. The hero and the history read the same
  // inputs, so the two can never disagree.
  List<DailyCashAdjustment> adjustments = const [],
  int daysBack = 30,
  // v2.7.209: shared per-snapshot computation. When the caller
  // passes [totalsForDay] (a [DashboardDayTotalsCache] over the
  // same inputs) the history reuses the chart/hero days instead of
  // recomputing them from the full lists; [summaryForDay] likewise
  // reuses the caller's memoised Daily Cash summaries and skips
  // rebuilding the flow events here. Figures identical either way.
  DashboardDayTotals Function(DateTime day)? totalsForDay,
  DailyCashSummary Function(DateTime day)? summaryForDay,
  DayUdhaarBreakdown Function(DateTime day)? breakdownForDay,
}) {
  final today = DateTime(now.year, now.month, now.day);
  // The true closing balance per day (v2.7.97): the events are
  // built once and each day's Daily Cash summary is read for its
  // carried-forward balance — the opening chain, corrections and
  // movements folded in — so the row's drawer/pile split agrees
  // with the Daily Cash screen. Event labels fall back to
  // 'Customer <id>' (no customer list here); the figures never
  // depend on names. Refunds are not in the dashboard inputs (see
  // [TotalSaleHistoryRow.closingCashBalance]).
  final cashEvents = summaryForDay == null
      ? buildCashFlowEvents(
          sales: sales,
          expenses: expenses,
          orders: orders,
          khata: khata,
          customerNames: const {},
          adjustments: adjustments,
        )
      : const <CashFlowEvent>[];
  final onlineEvents = summaryForDay == null
      ? buildOnlineFlowEvents(
          sales: sales,
          expenses: expenses,
          orders: orders,
          khata: khata,
          customerNames: const {},
        )
      : const <CashFlowEvent>[];
  final countedByDay = countedClosingsByDay(closings);
  final onlineAmountsByDay = onlineClosingAmountsByDay(closings);
  final recordsByDay = latestClosingsByDay(closings);
  final rows = <TotalSaleHistoryRow>[];
  for (var i = 0; i < daysBack; i++) {
    final day = today.subtract(Duration(days: i));
    final totals = totalsForDay != null
        ? totalsForDay(day)
        : dashboardDayTotals(
            day: day,
            sales: sales,
            expenses: expenses,
            orders: orders,
            khata: khata,
            closings: closings,
            movements: movements,
            adjustments: adjustments,
          );
    if (totals.totalSale != 0 || totals.usedClosingRecord) {
      // One summary call, both carried-forward balances (v2.7.112):
      // the cash and online closings come from the SAME Daily Cash
      // summary, so they can never be built from different data.
      final summary = summaryForDay != null
          ? summaryForDay(day)
          : summarizeDailyCash(
              day,
              cashEvents,
              countedClosingsByDay: countedByDay,
              onlineEvents: onlineEvents,
              onlineClosingAmountsByDay: onlineAmountsByDay,
              closingRecordsByDay: recordsByDay,
              movements: movements,
            );
      rows.add(
        TotalSaleHistoryRow(
          day: day,
          totals: totals,
          udhaarBreakdown: breakdownForDay != null
              ? breakdownForDay(day)
              : dayUdhaarBreakdown(
                  day: day,
                  sales: sales,
                  khata: khata,
                ),
          closingCashBalance: summary.closingCashBalance,
          closingOnlineBalance: summary.closingOnlineBalance,
          openingCashBalance: summary.openingCash,
        ),
      );
    }
  }
  return rows;
}

/// The LAST 7 DAYS chart rows (oldest first, today last), built from
/// the EXACT same unified day engine as the hero card:
/// [dashboardDayTotals] → [DayAccounting.totalSale] for each of the
/// last [days] calendar days. The chart's header total is the sum of
/// these rows, so it can never disagree with the hero engine — in
/// particular, a day whose only sales are the unbilled sales
/// recovered from its Daily Closing count still bars at its full
/// unified total, where the old sales-only summation
/// ([DashboardMetrics._calculateDailyRevenue], summing [Sale.total])
/// barred it at the recorded bills only. Pure: no streams, no
/// Firebase. Days with nothing to show still get a zero row, so the
/// chart keeps one bar per day.
List<DailyRevenue> weeklyChartRevenue({
  required DateTime now,
  required List<Sale> sales,
  required List<ExpenseModel> expenses,
  required List<PurchaseOrderModel> orders,
  required List<KhataCashEntry> khata,
  required List<DailyClosingModel> closings,
  // v2.7.97: the pool transfers and drawer corrections behind the
  // deposit cap — see [dashboardDayTotals]. The chart, the hero and
  // the history read the same inputs, so they can never disagree.
  List<CashMovement> movements = const [],
  List<DailyCashAdjustment> adjustments = const [],
  int days = 7,
  // v2.7.209: shared per-snapshot totals (see [totalSaleHistory]).
  DashboardDayTotals Function(DateTime day)? totalsForDay,
}) {
  final today = DateTime(now.year, now.month, now.day);
  final rows = <DailyRevenue>[];
  for (var i = days - 1; i >= 0; i--) {
    final day = today.subtract(Duration(days: i));
    final totals = totalsForDay != null
        ? totalsForDay(day)
        : dashboardDayTotals(
            day: day,
            sales: sales,
            expenses: expenses,
            orders: orders,
            khata: khata,
            closings: closings,
            movements: movements,
            adjustments: adjustments,
          );
    rows.add(DailyRevenue(date: day, revenue: totals.totalSale));
  }
  return rows;
}

/// One plain-English line under the weekly chart, computed from the
/// SAME unified day engine as the hero and the chart rows above —
/// never hardcoded, never a separate sales-only summation. Compares
/// the last 7 days with the 7 days before them when that older
/// window has any sales on record (with the 8-day dashboard window
/// it usually does not, and the line then simply states the 7-day
/// total). The non-sales inputs default to empty for callers that
/// only have sales; the dashboard passes the full inputs so the
/// stated total matches the chart header total exactly, unbilled
/// closings included.
String weekSummaryLine(
  List<Sale> sales,
  DateTime now, {
  List<ExpenseModel> expenses = const [],
  List<PurchaseOrderModel> orders = const [],
  List<KhataCashEntry> khata = const [],
  List<DailyClosingModel> closings = const [],
  // v2.7.97: the pool transfers and drawer corrections behind the
  // deposit cap — see [dashboardDayTotals].
  List<CashMovement> movements = const [],
  List<DailyCashAdjustment> adjustments = const [],
  // v2.7.209: shared per-snapshot totals (see [totalSaleHistory]).
  DashboardDayTotals Function(DateTime day)? totalsForDay,
}) {
  final today = DateTime(now.year, now.month, now.day);
  double windowTotal(int startAgo, int endAgoExclusive) {
    var sum = 0.0;
    for (var ago = startAgo; ago < endAgoExclusive; ago++) {
      final day = today.subtract(Duration(days: ago));
      sum += (totalsForDay != null
              ? totalsForDay(day)
              : dashboardDayTotals(
                  day: day,
                  sales: sales,
                  expenses: expenses,
                  orders: orders,
                  khata: khata,
                  closings: closings,
                  movements: movements,
                  adjustments: adjustments,
                ))
          .totalSale;
    }
    return sum;
  }

  final thisWeek = windowTotal(0, 7);
  final prevWeek = windowTotal(7, 14);
  final week = AppDateUtils.formatCurrency(thisWeek);
  if (prevWeek <= 0) {
    if (thisWeek <= 0) return 'No sales in the last 7 days.';
    return 'In the last 7 days you sold $week.';
  }
  final diff = thisWeek - prevWeek;
  if (diff > 0) {
    return 'In the last 7 days you sold $week, '
        '${AppDateUtils.formatCurrency(diff)} more than the 7 days before.';
  }
  if (diff < 0) {
    return 'In the last 7 days you sold $week, '
        '${AppDateUtils.formatCurrency(-diff)} less than the 7 days before.';
  }
  return 'In the last 7 days you sold $week, the same as the 7 days before.';
}
/// Aggregated metrics for the dashboard
class DashboardMetrics {
  final double totalRevenue;
  final int transactionCount;
  final double averageTransactionValue;
  final Map<String, double> revenueByPaymentMethod;
  final List<DailyRevenue> dailyRevenue;
  final DateTime calculatedAt;

  DashboardMetrics({
    required this.totalRevenue,
    required this.transactionCount,
    required this.averageTransactionValue,
    required this.revenueByPaymentMethod,
    required this.dailyRevenue,
    DateTime? calculatedAt,
  }) : calculatedAt = calculatedAt ?? DateTime.now();

  /// Calculate metrics from a list of sales. NOTE: [dailyRevenue]
  /// here is a sales-only summation (recorded [Sale.total] per day)
  /// and must NOT feed the dashboard chart or the LAST 7 DAYS total:
  /// those read [weeklyChartRevenue], the unified-engine rows, so
  /// unbilled closing sales are included. This factory stays for
  /// bill counts, averages and payment-method splits only.
  factory DashboardMetrics.fromSales(List<Sale> sales, {int daysHistory = 7}) {
    if (sales.isEmpty) {
      return DashboardMetrics(
        totalRevenue: 0.0,
        transactionCount: 0,
        averageTransactionValue: 0.0,
        revenueByPaymentMethod: {},
        dailyRevenue: [],
      );
    }

    // Calculate total revenue
    final totalRevenue = sales.fold<double>(
      0.0,
      (sum, sale) => sum + sale.total,
    );

    // Calculate transaction count
    final transactionCount = sales.length;

    // Calculate average transaction value
    final averageTransactionValue = transactionCount > 0 ? totalRevenue / transactionCount : 0.0;

    // Revenue by payment method: split payments contribute each leg
    // to its own method (mirroring cashFromSale in daily_cash.dart,
    // which counts only the cash leg). Only sales with no payment
    // lines fall back to attributing the whole total to
    // sale.paymentMethod.
    final revenueByPaymentMethod = <String, double>{};
    for (final sale in sales) {
      final payments = sale.payments;
      if (payments != null && payments.isNotEmpty) {
        for (final payment in payments) {
          final method =
              payment.method.isNotEmpty ? payment.method : 'Cash';
          revenueByPaymentMethod[method] =
              (revenueByPaymentMethod[method] ?? 0.0) + payment.amount;
        }
      } else {
        final method =
            sale.paymentMethod.isNotEmpty ? sale.paymentMethod : 'Cash';
        revenueByPaymentMethod[method] =
            (revenueByPaymentMethod[method] ?? 0.0) + sale.total;
      }
    }

    // Calculate daily revenue for last N days
    final dailyRevenue = _calculateDailyRevenue(sales, daysHistory);

    return DashboardMetrics(
      totalRevenue: totalRevenue,
      transactionCount: transactionCount,
      averageTransactionValue: averageTransactionValue,
      revenueByPaymentMethod: revenueByPaymentMethod,
      dailyRevenue: dailyRevenue,
    );
  }

  /// Calculate today's metrics from a list of sales using resilient timezone comparison
  factory DashboardMetrics.todayFromSales(List<Sale> sales) {
    final todaySales = sales.where((sale) {
      return AppDateUtils.isToday(sale.timestamp);
    }).toList();

    return DashboardMetrics.fromSales(todaySales, daysHistory: 1);
  }

  /// Calculate daily revenue breakdown
  static List<DailyRevenue> _calculateDailyRevenue(List<Sale> sales, int days) {
    final dailyMap = <String, double>{};
    final now = DateTime.now();

    // Initialize all days with 0
    for (int i = days - 1; i >= 0; i--) {
      final date = now.subtract(Duration(days: i));
      final dateKey = _dateKey(date);
      dailyMap[dateKey] = 0.0;
    }

    // Aggregate sales by day
    for (final sale in sales) {
      try {
        final saleDate = AppDateUtils.parseDateTime(sale.timestamp);
        if (saleDate == null) continue;
        final localDate = saleDate.isUtc ? saleDate.toLocal() : saleDate;
        final dateKey = _dateKey(localDate);

        // Only include if within the date range
        final daysAgo = now.difference(localDate).inDays;
        if (daysAgo < days && dailyMap.containsKey(dateKey)) {
          dailyMap[dateKey] = (dailyMap[dateKey] ?? 0.0) + sale.total;
        }
      } catch (e) {
        print('Error aggregating sale daily revenue: $e');
      }
    }

    // Convert to list and sort by date
    final result = dailyMap.entries
        .map(
          (entry) => DailyRevenue(
            date: _parseDate(entry.key),
            revenue: entry.value,
          ),
        )
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    return result;
  }

  /// Create a date key for grouping (YYYY-MM-DD)
  static String _dateKey(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  /// Parse date from key
  static DateTime _parseDate(String key) {
    final parts = key.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  /// Get the most popular payment method
  String get mostPopularPaymentMethod {
    if (revenueByPaymentMethod.isEmpty) return 'N/A';

    return revenueByPaymentMethod.entries
        .reduce((a, b) => a.value > b.value ? a : b)
        .key;
  }

  /// Get today's growth percentage compared to yesterday
  double? getTodayGrowth(DashboardMetrics yesterdayMetrics) {
    if (yesterdayMetrics.totalRevenue == 0) return null;

    final growth = ((totalRevenue - yesterdayMetrics.totalRevenue) /
                   yesterdayMetrics.totalRevenue) * 100;
    return growth;
  }
}

/// Daily revenue data point for charts
class DailyRevenue {
  final DateTime date;
  final double revenue;

  DailyRevenue({
    required this.date,
    required this.revenue,
  });

  /// Format date for display (e.g., "Mon", "Tue")
  String get dayLabel {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return days[date.weekday - 1];
  }

  /// Format date for display (e.g., "12/15")
  String get dateLabel {
    return '${date.month}/${date.day}';
  }
}
