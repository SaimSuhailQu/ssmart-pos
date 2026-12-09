/// The brain's self-check (v2.7.117): the brain re-adds the day's
/// figures from the raw entries and warns when its own adding
/// disagrees with the screen.
///
/// The check is a second, independent adding of the same day. It
/// reads the raw nodes the dashboard already holds — sales, expenses,
/// vendor payments, khata entries, movements, adjustments, closing
/// records — and recomputes the six figures the screen shows (sale,
/// cash in, cash out, closing cash, drawer, pile) with its own
/// accumulation loops and its own application of the day-model rules
/// (the same rules [DayAccounting.fromParts] applies, including the
/// 2026-12-08 gate: from that day the counted drawer never holds
/// older Wasool). It never calls [computeDayAccounting],
/// [DayAccounting.fromParts] or [summarizeDailyCash], so a formula
/// or assembly bug in the day model shows up here as a mismatch
/// instead of being repeated.
///
/// It shares the low-level classification primitives — the method
/// buckets ([isCashMethod], [isOnlineMethod],
/// [isPreviousDayCashMethod]), the per-sale legs ([cashFromSale],
/// [onlineFromSale]), the sale-linked udhaar total
/// ([saleLinkedUdhaarForDay]) and the Wasool same-day match
/// ([sameDayWasoolByKey]) — because those ARE the definitions of
/// what counts where. A bug in a primitive is a definition bug, not
/// an arithmetic bug, and the check's job is to catch arithmetic
/// and assembly drift: a screen built from stale inputs, a formula
/// changed in one place and not the other, or a balance that does
/// not follow from the entries.
///
/// It also checks the opening itself: today's opening (the pool
/// chain's number) against yesterday's closing balance minus
/// yesterday's cash shortage. A shortage is money missing, so the
/// next day opens lower by exactly that much; anything else is a
/// gap in the chain. The check is skipped on the 1st of a month
/// (each month opens at Rs. 0) and when yesterday has no closing to
/// compare against.
///
/// The check NEVER moves a figure — it only returns mismatches.
/// The caller ([brainFlags]) turns a mismatch into a red flag with
/// the question 'Is the cash right?'; the watch banner and the
/// statement flags footer read the same flags, and the cash-check
/// intent answers from them. Agreement is silence: no flag, no
/// sentence, nothing on the screen.
///
/// Known gaps, stated plainly: closed-day refunds are not in the
/// dashboard inputs, so the check (like the history row it checks
/// against) omits them — the Daily Cash screen stays authoritative
/// when a refund posted. And the check cannot know about money
/// never entered: a missing payout is invisible to every adding,
/// including this one.
library;

import 'dart:math' as math;

import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

/// One figure where the screen and the brain's own adding disagree.
class BrainSelfCheckMismatch {
  /// 'sale', 'cash in', 'cash out', 'closing', 'drawer', 'pile' or
  /// 'opening'.
  final String figure;

  /// What the screen shows.
  final double displayed;

  /// What adding the raw entries again gives.
  final double recomputed;

  const BrainSelfCheckMismatch({
    required this.figure,
    required this.displayed,
    required this.recomputed,
  });
}

/// The result of one self-check run. Empty [mismatches] means the
/// screen agrees with the raw entries — the check stays silent.
class BrainSelfCheckResult {
  final List<BrainSelfCheckMismatch> mismatches;

  const BrainSelfCheckResult(this.mismatches);

  bool get agrees => mismatches.isEmpty;

  BrainSelfCheckMismatch? get first =>
      mismatches.isEmpty ? null : mismatches.first;

  /// The mismatch in plain words, naming both figures — the exact
  /// sentence the flag carries. Never claims which side is right:
  /// the entries and the screen disagree, and the shopkeeper checks
  /// before closing the day.
  String detail(String Function(double) rs) {
    if (mismatches.isEmpty) return '';
    final first = mismatches.first;
    final buf = StringBuffer(
      'The screen says ${first.figure} ${rs(first.displayed)}, but '
      'adding the day\'s entries again gives '
      '${rs(first.recomputed)}.',
    );
    final rest = mismatches.length - 1;
    if (rest > 0) {
      buf.write(' $rest more figure${rest == 1 ? '' : 's'} disagree'
          '${rest == 1 ? 's' : ''} too.');
    }
    buf.write(' The entries are the same ones the screen was built '
        'from — check them before you close the day.');
    return buf.toString();
  }
}

/// Everything the self-check needs: the raw nodes for the day plus
/// the figures the screen shows for it. The displayed figures come
/// from the dashboard's own model ([DayAccounting] for sale, cash
/// in and cash out; the history row's Daily Cash summary balance
/// for the closing, drawer and pile) — the check re-derives them
/// from the nodes and compares.
class BrainSelfCheckInput {
  final DateTime day;
  final List<Sale> sales;
  final List<ExpenseModel> expenses;
  final List<PurchaseOrderModel> orders;
  final List<KhataCashEntry> khata;
  final List<CashMovement> movements;
  final List<DailyCashAdjustment> adjustments;
  final List<DailyClosingModel> closings;

  /// The day's opening cash, from the Daily Cash summary's pool
  /// chain — the number the closing is carried forward from.
  final double openingCash;

  /// What the screen shows for the day.
  final double displayedSale;
  final double displayedCashIn;
  final double displayedCashOut;
  final double displayedClosingCash;

  /// The counted drawer take, or null when no closing was counted
  /// yet — the drawer comparison is skipped then.
  final double? displayedDrawer;

  /// The pile (closing minus drawer), or null when unknown.
  final double? displayedPile;

  /// Yesterday's carried-forward closing cash balance (the history
  /// row's figure), or null when yesterday has no row to compare
  /// against — the opening check is skipped then.
  final double? yesterdayClosingCash;

  /// Yesterday's cash shortage (the history row's model figure), or
  /// null when unknown — the opening check is skipped then.
  final double? yesterdayCashShortage;

  const BrainSelfCheckInput({
    required this.day,
    required this.sales,
    this.expenses = const [],
    this.orders = const [],
    this.khata = const [],
    this.movements = const [],
    this.adjustments = const [],
    this.closings = const [],
    required this.openingCash,
    required this.displayedSale,
    required this.displayedCashIn,
    required this.displayedCashOut,
    required this.displayedClosingCash,
    this.displayedDrawer,
    this.displayedPile,
    this.yesterdayClosingCash,
    this.yesterdayCashShortage,
  });
}

/// Two figures agree when they are within half a paisa — the same
/// tolerance the day model uses for its till identities.
const double _selfCheckTolerance = 0.005;

bool _differs(double a, double b) => (a - b).abs() > _selfCheckTolerance;

/// Re-add the day's figures from the raw nodes and compare each
/// against what the screen shows. Pure: no streams, no Firebase.
/// Never moves a figure — it only returns the disagreements.
BrainSelfCheckResult brainSelfCheck(BrainSelfCheckInput input) {
  final dayKey = DateTime(input.day.year, input.day.month, input.day.day);
  final mismatches = <BrainSelfCheckMismatch>[];

  void check(String figure, double displayed, double recomputed) {
    if (_differs(displayed, recomputed)) {
      mismatches.add(BrainSelfCheckMismatch(
        figure: figure,
        displayed: displayed,
        recomputed: recomputed,
      ));
    }
  }

  // 1. Recorded bills, from the day's sales alone.
  var cashBills = 0.0;
  var onlineBills = 0.0;
  for (final s in input.sales) {
    if (cashFlowDay(s.timestamp) != dayKey) continue;
    cashBills += cashFromSale(s);
    onlineBills += onlineFromSale(s);
  }

  // 2. Goods sold on credit (the shared sale-link total).
  final udhaarBills = saleLinkedUdhaarForDay(
    day: dayKey,
    sales: input.sales,
    khata: input.khata,
  );

  // 3. Wasool legs and khata outflows, from the day's entries.
  final wasoolTodayByKey = sameDayWasoolByKey(input.khata, dayKey);
  var wasoolSameDayCash = 0.0;
  var wasoolOlderCash = 0.0;
  var wasoolSameDayOnline = 0.0;
  var wasoolOlderOnline = 0.0;
  var todayOut = 0.0;
  var savedOut = 0.0;
  var onlineOut = 0.0;
  for (final k in input.khata) {
    if (cashFlowDay(k.timestamp) != dayKey) continue;
    if (k.isPayment) {
      final isToday = wasoolTodayByKey[k.key] ?? false;
      if (khataEntryMovesCash(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        if (isToday) {
          wasoolSameDayCash += k.amount;
        } else {
          wasoolOlderCash += k.amount;
        }
      }
      if (khataEntryMovesOnline(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        if (isToday) {
          wasoolSameDayOnline += k.amount;
        } else {
          wasoolOlderOnline += k.amount;
        }
      }
    } else {
      if (khataEntryMovesSavedCash(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        savedOut += k.amount;
      } else if (khataEntryMovesCash(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        todayOut += k.amount;
      } else if (khataEntryMovesOnline(
        type: k.type,
        paymentMethod: k.paymentMethod,
        saleId: k.saleId,
      )) {
        onlineOut += k.amount;
      }
    }
  }

  // 4. Expenses, by their own method.
  for (final e in input.expenses) {
    if (cashFlowDay(e.timestamp) != dayKey) continue;
    if (isOnlineMethod(e.paymentMethod)) {
      onlineOut += e.amount;
    } else if (isPreviousDayCashMethod(e.paymentMethod)) {
      savedOut += e.amount;
    } else {
      todayOut += e.amount;
    }
  }

  // 5. Vendor payments, by their own method. A method matching
  // neither bucket moves no money in either — the known method
  // hole, preserved deliberately so the check never invents a
  // movement.
  for (final po in input.orders) {
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      if (cashFlowDay(pay['timestamp']) != dayKey) continue;
      final rawAmount = pay['amount'];
      final amount = rawAmount is num
          ? rawAmount.toDouble()
          : (double.tryParse(rawAmount?.toString() ?? '') ?? 0.0);
      if (amount <= 0) continue;
      final method = pay['payment_method']?.toString();
      if (isOnlineMethod(method)) {
        onlineOut += amount;
      } else if (isPreviousDayCashMethod(method)) {
        savedOut += amount;
      } else if (isCashMethod(method)) {
        todayOut += amount;
      }
    }
  }

  // 6. Today's-cash deposits are operating out (they leave the
  // drawer), net of the correction-paired portion.
  final todaysMovements =
      input.movements.where((m) => cashFlowDay(m.timestamp) == dayKey).toList();
  final depositOut = operatingDepositOut(
    todaysMovements,
    positiveCorrectionsOnDay(input.adjustments, dayKey),
  );
  todayOut += depositOut;

  // 7. The closing count, when one exists.
  final take = closingTake(latestClosingForDay(input.closings, dayKey));
  final hasClosing = take != null;
  final takeCash = take?.cash ?? 0.0;
  final takeOnline = take?.online ?? 0.0;

  // 8. Drawer corrections and pool movements for the day.
  var adjIn = 0.0;
  var adjOut = 0.0;
  for (final a in input.adjustments) {
    if (cashFlowDay(a.timestamp) != dayKey) continue;
    if (a.amount >= 0) {
      adjIn += a.amount;
    } else {
      adjOut += -a.amount;
    }
  }
  var movementCashNet = 0.0;
  for (final m in todaysMovements) {
    movementCashNet += movementCashDelta(m);
  }

  // 9. The day-model rules, applied here by hand. Same-day Wasool
  // stays inside the unbilled inference; only the older Wasool is
  // subtracted — on days before 2026-12-08, when the counted take
  // held it. From that day on the take never holds it, so nothing
  // is subtracted: the older leg is absent from the inference, not
  // removed from it. The balance keeps the FULL older amount
  // either way — the money is still in the shop, in the pile.
  final olderCashInTake =
      countedDrawerHoldsOlderWasool(dayKey) ? wasoolOlderCash : 0.0;
  final extraCashSales = hasClosing
      ? math.max(
          0.0,
          (takeCash + todayOut) - (cashBills + olderCashInTake),
        )
      : 0.0;
  final effectiveCashSales = cashBills + extraCashSales;
  final effectiveCashIn =
      hasClosing ? effectiveCashSales : cashBills + wasoolSameDayCash;
  final extraOnlineSales = hasClosing
      ? math.max(
          0.0,
          takeOnline - (onlineBills + wasoolOlderOnline),
        )
      : 0.0;
  final effectiveOnlineSales = onlineBills + extraOnlineSales;
  final effectiveOnlineIn = hasClosing
      ? effectiveOnlineSales
      : onlineBills + wasoolSameDayOnline;
  final sale = effectiveCashSales + effectiveOnlineSales + udhaarBills;
  final cashOut = todayOut + savedOut;
  final closing = input.openingCash +
      effectiveCashIn -
      (todayOut + savedOut) +
      wasoolOlderCash +
      (hasClosing ? 0.0 : depositOut) +
      adjIn -
      adjOut +
      movementCashNet;
  final drawer = hasClosing
      ? takeCash
      : (effectiveCashIn - todayOut);
  final pile = closing - drawer;

  // 10. Compare each recomputed figure against the screen.
  check('sale', input.displayedSale, sale);
  check('cash in', input.displayedCashIn, effectiveCashIn);
  check('cash out', input.displayedCashOut, cashOut);
  check('closing', input.displayedClosingCash, closing);
  if (input.displayedDrawer != null) {
    check('drawer', input.displayedDrawer!, drawer);
  }
  if (input.displayedPile != null) {
    check('pile', input.displayedPile!, pile);
  }

  // 11. The opening itself: today must open where yesterday
  // closed, less yesterday's cash shortage (money missing stays
  // missing). Skipped on the 1st — each month opens at Rs. 0 —
  // and when yesterday has no closing to compare against.
  if (dayKey.day != 1 &&
      input.yesterdayClosingCash != null &&
      input.yesterdayCashShortage != null) {
    final expectedOpening =
        input.yesterdayClosingCash! - input.yesterdayCashShortage!;
    check('opening', input.openingCash, expectedOpening);
  }

  return BrainSelfCheckResult(mismatches);
}
