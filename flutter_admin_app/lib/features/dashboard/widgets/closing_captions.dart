import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// Plain-language captions for the Daily Closing card and the
/// Online/Offline tap detail views (v2.7.32): every block explains
/// itself in the shopkeeper's own vocabulary, so the card needs no
/// translation. Presentation/wording only — no figure is computed
/// here; the caption builders read the same already-computed
/// [DailyCashSummary] fields the rows render, and the drawer caption
/// uses [drawerCashExtra]/[drawerCashUnrecorded], the same helpers
/// the drawer total itself uses. Nothing here asserts a cause: the
/// counted-vs-expected gap is stated as a gap, never as unrecorded
/// cash — that judgement is the shopkeeper's, not the app's.

/// Whole rupees for captions, same rule as the card's own `_wholeRs`:
/// drawer counts are whole rupees in practice, and "11,200" reads
/// cleaner than "11,200.00" at caption size. Paisa is kept when
/// present. The sign of a negative value is kept.
String _captionRs(double value) {
  final formatted = AppDateUtils.formatAmount(value);
  return formatted.endsWith('.00')
      ? formatted.substring(0, formatted.length - 3)
      : formatted;
}

/// One short caption line under a Daily Closing block. Call sites own
/// the spacing above it, like the rest of the card.
class ClosingCaption extends StatelessWidget {
  final String text;
  final Color? color;

  const ClosingCaption(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: color ?? GraphiteTheme.slate,
      ),
    );
  }
}

const String netSalesCaption =
    "Today's recorded sales, all payment methods.";

const String openingCashCaption = 'Cash carried in from before today.';

const String openingOnlineCaption =
    'Online money carried in from earlier days this month: '
    'online taken in, minus online paid out.';

const String cashColumnsCaption =
    'Cash in: sales and wasool. Cash out: vendors, expenses, udhaar given.';

const String onlineColumnsCaption =
    'Online in: sales and wasool. '
    'Online out: vendors, expenses, udhaar given.';

String expectedArithmeticCaption({required bool online}) => online
    ? 'Expected online = opening online + online in - online out.'
    : 'Expected = opening cash + cash in - cash out.';

String negativeExpectedCaption({required bool online}) => online
    ? 'Online spent more than came in.'
    : 'Cash spent more than came in.';

/// The counted-vs-expected gap in words, cause never asserted.
/// [counted] is the counted closing; [expected] the computed closing.
String countedGapCaption(double counted, double expected) {
  final gap = counted - expected;
  if (gap == 0) return 'Counted matches expected.';
  final amount = 'Rs. ${_captionRs(gap.abs())}';
  return gap > 0
      ? 'Counted is $amount more than expected.'
      : 'Counted is $amount less than expected.';
}

/// The drawer row's arithmetic, visible: counted minus recorded cash
/// bills and wasool, plus cash paid out. When the counted pile falls
/// below the recorded cash, the line says so and nothing is added.
String drawerExtraCaption(DailyCashSummary s) {
  final counted = s.countedClosing ?? 0;
  final paidOut = s.vendorPayments + s.expenses + s.khataLoans;
  final raw = drawerCashUnrecorded(s);
  final result = raw < 0
      ? 'Rs. ${_captionRs(raw)} - below the recorded cash, '
          'so Rs. 0 added.'
      : 'Rs. ${_captionRs(drawerCashExtra(s) ?? 0)} extra sale.';
  return 'Counted Rs. ${_captionRs(counted)} - cash bills '
      'Rs. ${_captionRs(s.cashSales)} - wasool '
      'Rs. ${_captionRs(s.khataReceived)} + paid out '
      'Rs. ${_captionRs(paidOut)} = $result';
}
