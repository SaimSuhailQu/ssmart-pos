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

const String totalSaleHeadlineCaption =
    'Bills plus unbilled sales from the closing count. '
    'Wasool for today\'s credit counts in the sale; older '
    'wasool is inflow only.';

const String openingCashCaption = 'Cash carried in from before today.';

const String openingOnlineCaption =
    'Online money carried in from earlier days this month: '
    'online taken in, minus online paid out.';

const String cashColumnsCaption =
    'Cash in: cash bills and unbilled cash from the closing count. '
    'Wasool for today\'s credit is already in the unbilled cash '
    'once the drawer is counted; older wasool goes to previous '
    'cash, not today\'s total. Cash out: vendors, expenses, udhaar '
    'given — today\'s drawer plus saved-cash payouts.';

const String onlineColumnsCaption =
    'Online in: online bills and unbilled online from the closing '
    'count. Wasool for today\'s credit is already in the unbilled '
    'online once the take is typed; older wasool goes to previous '
    'online, not today\'s total. Online out: vendors, expenses, '
    'udhaar given.';

/// The today's-till-check formula: the counted/typed take is compared
/// against TODAY's recorded flows only — never against opening +
/// todayIn (that comparison made the fake −10,540). Opening money
/// is carried forward, not counted again in the till.
String expectedArithmeticCaption({required bool online}) => online
    ? 'Till check: typed online received against today\'s online '
        'bills + wasool. Online payouts are never subtracted — the '
        'typed take is gross, before payouts.'
    : 'Till check: counted cash against today\'s cash bills + '
        'wasool − today\'s cash out. Opening cash is not in the till.';

/// The carried-forward balance formula: opening + effective in −
/// out. This balance — not the till check — is what tomorrow opens
/// with.
String balanceArithmeticCaption({required bool online}) => online
    ? 'Closing online balance = opening online + online in − online out. '
        'Carried forward to tomorrow.'
    : 'Closing cash balance = opening cash + cash in − cash out. '
        'Carried forward to tomorrow.';

/// The counted/typed-vs-expected gap in words, cause never asserted.
/// [counted] is the counted closing (cash) or the typed online take;
/// [expected] the today-scoped expected figure. [subject] names the
/// figure ('Counted' for the drawer, 'Typed' for online).
String countedGapCaption(double counted, double expected,
    {String subject = 'Counted'}) {
  final gap = counted - expected;
  if (gap == 0) return '$subject matches expected.';
  final amount = 'Rs. ${_captionRs(gap.abs())}';
  return gap > 0
      ? '$subject is $amount more than expected.'
      : '$subject is $amount less than expected.';
}

/// The counted/typed-vs-expected gap in words, stating what the gap
/// IS from the day model itself — never as an anomaly, never as a
/// guessed cause. The identities are exact on every real summary:
/// cash gap == unbilled cash sales when positive (the counted pile
/// plus today's payouts, minus bills and wasool) and == the drawer
/// shortage when negative; online gap == unbilled online sales when
/// positive and == the online shortfall when negative, because the
/// expected figure is now the GROSS recorded inflow (bills +
/// Wasool) and the typed take is gross too — outflows enter neither
/// side, so no payout leg can appear in the wording.
String tillGapCaption({
  required double counted,
  required double expected,
  required bool online,
  String subject = 'Counted',
}) {
  final gap = counted - expected;
  if (gap == 0) return '$subject matches expected.';
  final amount = 'Rs. ${_captionRs(gap.abs())}';
  if (!online) {
    return gap > 0
        ? '$subject is $amount more than expected — that extra is '
            'unbilled cash sales from the closing count.'
        : '$subject is $amount less than expected — the drawer is '
            'short by that much.';
  }
  return gap > 0
      ? '$subject is $amount more than expected — that extra is '
          'unbilled online sales from the closing count.'
      : '$subject is $amount less than expected — today\'s online '
          'receipts are short by that much.';
}

/// What a negative carried-forward balance means for the shop, in
/// one plain line. The chain is month-scoped (it starts at the 1st),
/// so a negative balance means exactly this: across this month so
/// far, that much more money has gone out than has come in.
String negativeBalanceCaption({
  required bool online,
  required double balance,
}) {
  final amount = AppDateUtils.formatCurrency(balance.abs());
  final pool = online ? 'online money' : 'cash';
  return '${online ? 'Online' : 'Cash'} balance is '
      '${AppDateUtils.formatCurrency(balance)}: across this month so '
      'far, $amount more $pool has gone out than has come in.';
}

/// The detail sheet's balance identity, true including the workings
/// rows. The two sides differ by one term: cash refunds sit INSIDE
/// the cash out column's Total out, so the cash identity needs no
/// refund term; online refunds sit OUTSIDE the online out column,
/// so the online identity subtracts them here.
String sheetBalanceCaption({required bool online}) => online
    ? 'Closing online balance = opening online + today\'s net online '
        '+ pool transfers − refunds.'
    : 'Closing cash balance = opening cash + today\'s net cash '
        '+ pool transfers.';

/// The Daily Closing card's six formula paragraphs, shown on demand
/// behind the (i) button in the card header instead of in the card
/// body: the 3-second scan shows figures only, and the arithmetic
/// lives one tap away, whole. Presentation only — the strings are
/// the same caption constants the card body used to render inline.
class ClosingFormulasDialog extends StatelessWidget {
  const ClosingFormulasDialog({super.key});

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 10);
    return AlertDialog(
      title: const Text('How these figures work'),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'CASH',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(cashColumnsCaption),
            gap,
            Text(expectedArithmeticCaption(online: false)),
            gap,
            Text(balanceArithmeticCaption(online: false)),
            const SizedBox(height: 16),
            const Text(
              'ONLINE',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(onlineColumnsCaption),
            gap,
            Text(expectedArithmeticCaption(online: true)),
            gap,
            Text(balanceArithmeticCaption(online: true)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Got it'),
        ),
      ],
    );
  }
}

/// Opens [ClosingFormulasDialog].
Future<void> showClosingFormulasDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const ClosingFormulasDialog(),
  );
}

/// Under a breakdown section: its rows detail figures already
/// counted in the columns above — they are never added again.
const String breakdownSubsetCaption =
    'These rows break down figures already counted above — '
    'they are not added again.';

/// The drawer row's arithmetic, visible: counted minus recorded cash
/// bills and OLDER wasool, plus TODAY's cash paid out (saved-cash
/// payouts come from the pool, not today's drawer, so they never
/// enter it). Same-day Wasool is NOT subtracted: it is inside the
/// unbilled sale (v2.7.97). From 2026-12-08 older Wasool is not
/// subtracted either: it goes straight to the pile and was never in
/// the counted drawer (v2.7.115), so the caption shows no older
/// wasool term for those days. When the counted pile falls below
/// the recorded cash, the line says so and nothing is added.
String drawerExtraCaption(DailyCashSummary s) {
  final counted = s.countedClosing ?? 0;
  final paidOut = s.todayCashOut;
  final raw = drawerCashUnrecorded(s);
  final result = raw < 0
      ? 'Rs. ${_captionRs(-raw)} short, so Rs. 0 added.'
      : 'Rs. ${_captionRs(drawerCashExtra(s) ?? 0)} unbilled cash sale.';
  if (!countedDrawerHoldsOlderWasool(s.day)) {
    return 'Counted Rs. ${_captionRs(counted)} - cash bills '
        'Rs. ${_captionRs(s.cashSales)} + today\'s cash out '
        'Rs. ${_captionRs(paidOut)} = $result';
  }
  return 'Counted Rs. ${_captionRs(counted)} - cash bills '
      'Rs. ${_captionRs(s.cashSales)} - older wasool '
      'Rs. ${_captionRs(s.khataReceivedOlder)} + today\'s cash out '
      'Rs. ${_captionRs(paidOut)} = $result';
}
