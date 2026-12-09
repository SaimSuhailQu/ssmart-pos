/// The brain's anomaly alerts (v2.7.126, step 5 of the deep-AI
/// program): the brain watches the shop's figures and flags anything
/// off-pattern as soon as it appears.
///
/// Design — what counts as an anomaly (all deterministic code over
/// the figures, never LLM guessing; every flag names both figures
/// and the reason in plain words; it NEVER moves a figure or writes
/// an entry — the caller turns an anomaly into a BrainFlag and the
/// shopkeeper decides what to do):
///
/// 1. Big drawer gap (red): the day is counted and the counted
///    drawer is more than Rs. 500 below what the recorded flows say
///    should be in it. Above Rs. 500 it is money unaccounted for,
///    not a counting slip — the Dec 5 gap was Rs. 5,960 short.
///    The overage direction is deliberately NOT flagged: a counted
///    drawer above the books is the unbilled cash sale the day
///    model infers (Dec 8's 19,980 is exactly that) — flagging it
///    would fire on every normal day with unbilled sales.
/// 2. Big pile gap (red): the pile was counted by hand and differs
///    from the app's pile by more than Rs. 500, either direction —
///    the Dec 7 gap was Rs. 1,510 (counted 6,000, app 4,490).
/// 3. Sale off-pattern (amber): on a closed day, today's sale is
///    more than 2x or less than half the median of the previous 7
///    days' sales. Needs at least 3 prior days with a sale — with
///    less history the brain has no pattern to compare against and
///    stays silent.
/// 4. Payout off-pattern (amber): on a closed day, today's cash out
///    is more than 2x the median of the previous 7 days' cash out
///    AND at least Rs. 5,000 above that median. Both conditions, so
///    a merely lumpy vendor payment does not flag.
/// 5. Vendor overpayment (red): a purchase order whose payments
///    exceed its total cost, with a payment in the last 7 days
///    (including today) — the overpayment as soon as it appears.
///    One flag per order, worst first, max 3. An overpayment with
///    no payment in the window is old news and is not flagged.
///
/// What this module deliberately does NOT duplicate, and why:
/// - Reconciliation (opening + in - out = closing) is the
///   self-check's job (it re-adds the day); this module does not
///   re-add anything.
/// - Small drawer shortages and small pile gaps are already flags
///   (the cash-shortage red flag, the counted-pile amber flag);
///   this layer adds only the big-gap signal above Rs. 500.
/// - Duplicate detection is the later duplicate-guard step
///   (pre-save, interactive); this module does not build it now.
///
/// Pattern rules (3 and 4) run only on closed days: mid-day the
/// sale and the payouts are still growing, so comparing them
/// against finished days would flag every normal morning. The gap
/// and overpayment rules run whenever their inputs exist.
///
/// Thresholds, stated plainly (no black box):
/// [anomalyBigGapRs] = 500, [anomalySaleRatio] = 2, [anomalyPayoutRatio]
/// = 2 with [anomalyPayoutExcessRs] = 5000, [anomalyMinHistoryDays] =
/// 3, [anomalyOverpaymentWindowDays] = 7, [anomalyMaxOverpaymentFlags]
/// = 3.
library;

import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';

String _rs(double v) => AppDateUtils.formatCurrency(v);

/// A gap above this many rupees is money unaccounted for, not a
/// counting slip.
const double anomalyBigGapRs = 500.0;

/// A sale more than this many times (or less than 1/this of) the
/// recent median is off-pattern.
const double anomalySaleRatio = 2.0;

/// A payout more than this many times the recent median — and at
/// least [anomalyPayoutExcessRs] above it — is off-pattern.
const double anomalyPayoutRatio = 2.0;
const double anomalyPayoutExcessRs = 5000.0;

/// Prior days with a figure needed before a pattern exists.
const int anomalyMinHistoryDays = 3;

/// An overpayment is flagged while a payment on its order is this
/// recent (days, including today).
const int anomalyOverpaymentWindowDays = 7;

/// Most overpayment flags in one run — worst first.
const int anomalyMaxOverpaymentFlags = 3;

/// Red is "money is missing or overpaid"; amber is "look at this".
enum BrainAnomalySeverity { amber, red }

/// One thing the brain noticed that is off-pattern. The flag names
/// both figures and the reason in plain words.
class BrainAnomaly {
  final BrainAnomalySeverity severity;
  final String title;
  final String question;
  final String detail;

  const BrainAnomaly({
    required this.severity,
    required this.title,
    required this.question,
    required this.detail,
  });
}

/// Everything the anomaly check needs: today's displayed figures,
/// the counted figures when they exist, the previous days' figures
/// for the pattern, and the purchase orders for the overpayment
/// rule. The caller extracts the recent-day lists from the history
/// rows (previous 7 days, figures above zero only, most recent
/// first); this module only applies the thresholds.
class BrainAnomalyAlertsInput {
  final DateTime day;

  /// True when the day has a closing count — the pattern rules
  /// only run then.
  final bool hasClosing;

  /// Today's sale and cash out, as the screen shows them.
  final double displayedSale;
  final double displayedCashOut;

  /// What the recorded flows say should be in the drawer, and what
  /// was actually counted — both null when the day has not been
  /// counted yet.
  final double? expectedTillCash;
  final double? countedDrawer;

  /// The app's pile (closing minus drawer), or null when unknown.
  final double? appPile;

  /// The pile the shopkeeper counted by hand, or null when not
  /// counted.
  final double? countedPile;

  /// The previous days' total sales (sale > 0 only), most recent
  /// first.
  final List<double> recentSales;

  /// The previous days' cash out (out > 0 only), most recent first.
  final List<double> recentCashOuts;

  final List<PurchaseOrderModel> orders;

  const BrainAnomalyAlertsInput({
    required this.day,
    required this.hasClosing,
    required this.displayedSale,
    required this.displayedCashOut,
    this.expectedTillCash,
    this.countedDrawer,
    this.appPile,
    this.countedPile,
    this.recentSales = const [],
    this.recentCashOuts = const [],
    this.orders = const [],
  });
}

double _median(List<double> values) {
  final sorted = List<double>.from(values)..sort();
  final mid = sorted.length ~/ 2;
  if (sorted.length.isOdd) return sorted[mid];
  return (sorted[mid - 1] + sorted[mid]) / 2;
}

/// Flag anything off-pattern in [input]. Pure: no streams, no
/// Firebase. Never moves a figure — it only returns the anomalies.
List<BrainAnomaly> brainAnomalyAlerts(BrainAnomalyAlertsInput input) {
  final dayKey = DateTime(input.day.year, input.day.month, input.day.day);
  final anomalies = <BrainAnomaly>[];

  // 1. Big drawer gap — counted more than Rs. 500 below the books.
  // The overage direction is the unbilled sale and is never flagged.
  final expected = input.expectedTillCash;
  final counted = input.countedDrawer;
  if (expected != null && counted != null) {
    final short = expected - counted;
    if (short > anomalyBigGapRs) {
      anomalies.add(BrainAnomaly(
        severity: BrainAnomalySeverity.red,
        title: 'The drawer is ${_rs(short)} short of the books',
        question: 'Is the cash right?',
        detail: 'The recorded bills and payouts say ${_rs(expected)} '
            'should be in the drawer, but you counted ${_rs(counted)}. '
            'That is ${_rs(short)} missing — more than a counting '
            'slip. Check the drawer before you close the day.',
      ));
    }
  }

  // 2. Big pile gap — counted pile more than Rs. 500 from the app's
  // pile, either direction.
  final appPile = input.appPile;
  final countedPile = input.countedPile;
  if (appPile != null && countedPile != null) {
    final diff = countedPile - appPile;
    if (diff.abs() > anomalyBigGapRs) {
      anomalies.add(BrainAnomaly(
        severity: BrainAnomalySeverity.red,
        title: 'The pile is ${_rs(diff.abs())} off your count',
        question: 'How big is the pile?',
        detail: 'The app says the pile is ${_rs(appPile)}, but you '
            'counted ${_rs(countedPile)}. That is ${_rs(diff.abs())} '
            '${diff > 0 ? 'extra' : 'less'} in hand — more than a '
            'counting slip. It is not in the sale.',
      ));
    }
  }

  // 3 + 4. Pattern rules — closed days only, with enough history.
  if (input.hasClosing) {
    if (input.recentSales.length >= anomalyMinHistoryDays) {
      final median = _median(input.recentSales);
      if (median > 0) {
        if (input.displayedSale > anomalySaleRatio * median) {
          anomalies.add(BrainAnomaly(
            severity: BrainAnomalySeverity.amber,
            title: 'Today\'s sale is far above the usual',
            question: 'How was today?',
            detail: 'Today\'s sale is ${_rs(input.displayedSale)}, '
                'more than double the recent usual of ${_rs(median)}. '
                'Check it is all real — a big unbilled sale or a '
                'wrong entry would both read like this.',
          ));
        } else if (input.displayedSale < median / anomalySaleRatio) {
          anomalies.add(BrainAnomaly(
            severity: BrainAnomalySeverity.amber,
            title: 'Today\'s sale is far below the usual',
            question: 'How was today?',
            detail: 'Today\'s sale is ${_rs(input.displayedSale)}, '
                'less than half the recent usual of ${_rs(median)}. '
                'A quiet day reads like this — so does a day whose '
                'sales were never entered.',
          ));
        }
      }
    }
    if (input.recentCashOuts.length >= anomalyMinHistoryDays) {
      final median = _median(input.recentCashOuts);
      if (input.displayedCashOut > anomalyPayoutRatio * median &&
          input.displayedCashOut - median > anomalyPayoutExcessRs) {
        anomalies.add(BrainAnomaly(
          severity: BrainAnomalySeverity.amber,
          title: 'Today\'s payouts are far above the usual',
          question: 'What did we pay?',
          detail: 'Today\'s payouts are ${_rs(input.displayedCashOut)}, '
              'against a recent usual of ${_rs(median)}. That is '
              '${_rs(input.displayedCashOut - median)} above the usual '
              '— check the payouts before you close the day.',
        ));
      }
    }
  }

  // 5. Vendor overpayment — paid more than the order cost, with a
  // payment in the last 7 days. Worst first, max 3.
  final windowStart = dayKey
      .subtract(const Duration(days: anomalyOverpaymentWindowDays - 1));
  final overpaid = <({PurchaseOrderModel po, double over})>[];
  for (final po in input.orders) {
    if (po.totalCost <= 0) continue;
    final over = po.paidAmount - po.totalCost;
    if (over <= 0.005) continue;
    var recent = false;
    for (final raw in po.payments) {
      if (raw is! Map) continue;
      final pay = Map<String, dynamic>.from(raw);
      final ts = cashFlowDay(pay['timestamp']);
      if (ts == null) continue;
      if (!ts.isBefore(windowStart) && !ts.isAfter(dayKey)) {
        recent = true;
        break;
      }
    }
    if (!recent) continue;
    overpaid.add((po: po, over: over));
  }
  overpaid.sort((a, b) => b.over.compareTo(a.over));
  for (final o in overpaid.take(anomalyMaxOverpaymentFlags)) {
    anomalies.add(BrainAnomaly(
      severity: BrainAnomalySeverity.red,
      title: '${o.po.vendorName} was overpaid by ${_rs(o.over)}',
      question: 'What do we owe vendors?',
      detail: '${o.po.vendorName} (PO #${o.po.id}) was paid '
          '${_rs(o.po.paidAmount)} against a bill of '
          '${_rs(o.po.totalCost)} — ${_rs(o.over)} too much. The '
          'extra is not in the due.',
    ));
  }

  return anomalies;
}
