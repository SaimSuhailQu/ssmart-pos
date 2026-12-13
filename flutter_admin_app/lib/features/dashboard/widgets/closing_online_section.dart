import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// Whole rupees for the dense breakdown rows: drawer counts are whole
/// rupees in practice, and "11,200" reads cleaner than "11,200.00" at
/// this size. Paisa is kept when present. Same rule as the dashboard
/// card's own `_wholeRs`.
String _wholeRs(double value) {
  final formatted = AppDateUtils.formatAmount(value);
  return formatted.endsWith('.00')
      ? formatted.substring(0, formatted.length - 3)
      : formatted;
}

/// The one divider between the Daily Closing card's logical groups
/// (v2.7.32 readability pass): a faint hairline with even breathing
/// room above and below, shared by the dashboard card, the online
/// section, and the Online/Offline detail view so the groups can
/// never drift apart. Presentation only — it carries no data.
class ClosingDivider extends StatelessWidget {
  const ClosingDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Divider(
        height: 1,
        thickness: 1,
        color: GraphiteTheme.platinum.withValues(alpha: 0.10),
      ),
    );
  }
}

/// One headed in/out column of the Daily Closing card: a label, rows,
/// a divider, and a bold total row. Moved verbatim out of the
/// dashboard screen (where it was `_cashColumn`) so the cash and
/// online sections share one layout and can never drift apart.
class ClosingColumn extends StatelessWidget {
  final String head;
  final List<(String, double)> rows;
  final String totalLabel;
  final double total;

  const ClosingColumn({
    super.key,
    required this.head,
    required this.rows,
    required this.totalLabel,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(head, style: GraphiteTheme.metricLabel),
        for (final row in rows) ...[
          const SizedBox(height: 7),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  row.$1,
                  // Labels wrap: no label may ever truncate
                  // ("Unbilled online (cl…"). The amount stays
                  // top-aligned with the first line.
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: GraphiteTheme.platinum.withValues(alpha: 0.72),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _wholeRs(row.$2),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: GraphiteTheme.ink,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 9),
        Container(
          height: 1,
          color: GraphiteTheme.platinum.withValues(alpha: 0.08),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                totalLabel,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: GraphiteTheme.ink,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              'Rs. ${_wholeRs(total)}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: GraphiteTheme.ink,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// The till-check pill on a count line: the gap between the counted /
/// typed take and the recorded inflow, in words. A surplus is
/// unbilled sales (green, never an alarm); a match reads Balanced;
/// only a real shortage is red. Null count renders nothing — the
/// caller shows the no-count line instead.
class TillGapPill extends StatelessWidget {
  final double? counted;
  final double expected;

  const TillGapPill({
    super.key,
    required this.counted,
    required this.expected,
  });

  @override
  Widget build(BuildContext context) {
    final value = counted;
    if (value == null) return const SizedBox.shrink();
    final gap = value - expected;
    final Color color;
    final String text;
    if (gap > 0) {
      color = GraphiteTheme.success;
      text = '+Rs. ${_wholeRs(gap)} unbilled';
    } else if (gap < 0) {
      color = GraphiteTheme.danger;
      text = '-Rs. ${_wholeRs(gap.abs())} short';
    } else {
      color = GraphiteTheme.success;
      text = 'Balanced';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

/// One distinct CASH / ONLINE container inside the Daily Closing
/// card: a raised panel with a prominent channel header, the flow
/// grid, the count line, and the balance roll-forward. The formula
/// paragraphs live behind the (i) button, not in the body.
Widget _sectionContainer({
  required String head,
  required Widget trailing,
  required List<Widget> children,
}) {
  return Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: GraphiteTheme.graphiteCard,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: GraphiteTheme.cardBorderHi),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                head,
                style: GraphiteTheme.metricLabel.copyWith(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  letterSpacing: 1.6,
                ),
              ),
            ),
            trailing,
          ],
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    ),
  );
}

/// One roll-forward row: a wrapping label and a signed amount.
/// Negative amounts read red; the closing row is bold.
Widget _rollRow(String label, double value, {bool bold = false}) {
  return Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
            color: GraphiteTheme.platinum.withValues(alpha: 0.72),
          ),
        ),
      ),
      const SizedBox(width: 8),
      Text(
        AppDateUtils.formatCurrency(value),
        style: TextStyle(
          fontSize: 13,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
          color: value < 0 ? GraphiteTheme.danger : GraphiteTheme.ink,
        ),
      ),
    ],
  );
}

/// The Daily Closing card's CASH container (v2.7.61 redesign): the
/// flow grid (bills / unbilled / wasool in, vendors / expenses /
/// udhaar out — today's drawer only), the drawer-count line with
/// the unbilled pill, and the balance roll-forward. Saved-cash
/// payouts are NOT in Total out: they come from the pool, so they
/// appear once, as their own roll-forward line. Corrections,
/// transfers and refunds appear only when nonzero, so the
/// roll-forward always reconciles exactly on screen. Every figure
/// is an existing [DailyCashSummary] field — no new math.
class ClosingCashSection extends StatelessWidget {
  final DailyCashSummary summary;

  const ClosingCashSection({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final drawerCash = s.effectiveCashIn - s.todayCashOut;
    // Net of BOTH buckets (v2.7.200): the roll-forward must reconcile
    // exactly with the closing balance, and the balance carries the
    // saved half too. The CASH IN column above stays drawer-only —
    // a saved correction is previous cash, never today's cash in.
    final correctionNet = (s.adjustmentsIn - s.adjustmentsOut) +
        (s.savedAdjustmentsIn - s.savedAdjustmentsOut);
    return _sectionContainer(
      head: 'CASH',
      trailing: IconButton(
        tooltip: 'How these figures work',
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(),
        icon: const Icon(Icons.info_outline, size: 18),
        color: GraphiteTheme.slate,
        onPressed: () => showClosingFormulasDialog(context),
      ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClosingColumn(
                head: 'CASH IN',
                rows: [
                  ('Bills', s.cashSales),
                  ('Unbilled cash', s.extraCashSales),
                  ('Wasool', s.khataReceived),
                  if (s.adjustmentsIn > 0)
                    ('Corrections', s.adjustmentsIn),
                ],
                totalLabel: 'Total in',
                total: s.effectiveCashIn + s.adjustmentsIn,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ClosingColumn(
                head: 'CASH OUT',
                rows: [
                  ('Vendors', s.todayVendorPayments),
                  ('Expenses', s.todayExpenses),
                  ('Udhaar out', s.todayKhataLoans),
                ],
                totalLabel: 'Total out',
                total: s.todayCashOut,
              ),
            ),
          ],
        ),
        const ClosingDivider(),
        if (s.countedClosing == null) ...[
          const Text(
            'No count recorded for this day yet.',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: GraphiteTheme.slate,
            ),
          ),
        ] else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  'Drawer Count  ${AppDateUtils.formatCurrency(s.countedClosing!)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: GraphiteTheme.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TillGapPill(
                counted: s.countedClosing,
                expected: s.expectedTillCash,
              ),
            ],
          ),
        ],
        const ClosingDivider(),
        _rollRow('Opening cash', s.openingCash),
        const SizedBox(height: 8),
        _rollRow("Today's drawer cash", drawerCash),
        // Older Wasool is previous cash (v2.7.113): it came in today
        // but counts in the pile, not today's drawer — so it rides
        // the roll-forward as its own line, exactly like a pool
        // transfer, and the roll-forward still reconciles exactly.
        if (s.khataReceivedOlder > 0) ...[
          const SizedBox(height: 8),
          _rollRow('Wasool to previous cash', s.khataReceivedOlder),
        ],
        if (s.savedCashOut > 0) ...[
          const SizedBox(height: 8),
          _rollRow('Saved-cash payouts', -s.savedCashOut),
        ],
        if (correctionNet != 0) ...[
          const SizedBox(height: 8),
          _rollRow('Corrections', correctionNet),
        ],
        if (s.movementCashNet != 0) ...[
          const SizedBox(height: 8),
          _rollRow('Pool transfers', s.movementCashNet),
        ],
        if (s.refundCashOut > 0) ...[
          const SizedBox(height: 8),
          _rollRow('Refunds', -s.refundCashOut),
        ],
        const SizedBox(height: 8),
        _rollRow('Closing cash balance', s.closingCashBalance, bold: true),
        if (s.closingCashBalance < 0) ...[
          const SizedBox(height: 5),
          ClosingCaption(
            negativeBalanceCaption(
              online: false,
              balance: s.closingCashBalance,
            ),
            color: GraphiteTheme.danger,
          ),
        ],
      ],
    );
  }
}

/// The Daily Closing card's ONLINE container (v2.7.25, redesigned
/// v2.7.61): the online mirror of the cash container. The till check
/// compares the typed online take against the GROSS recorded inflow
/// (online bills + Wasool) — online payouts are never subtracted,
/// because the typed take is gross money received before payouts.
/// The carried-forward balance (opening + net) is shown separately:
/// it is what tomorrow opens with. There is no physical count for
/// online money: the closing record's saved onlineAmount IS the
/// typed take. Always rendered, even all zeros: Rs. 0 in an empty
/// bucket is information, same as the cash block.
class ClosingOnlineSection extends StatelessWidget {
  final DailyCashSummary summary;

  const ClosingOnlineSection({super.key, required this.summary});

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final todayNet = s.effectiveOnlineIn - s.onlineTotalOut;
    final typed = s.hasClosingRecord ? s.closingOnlineTake : null;
    return _sectionContainer(
      head: 'ONLINE',
      trailing: const SizedBox.shrink(),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClosingColumn(
                head: 'ONLINE IN',
                rows: [
                  ('Bills', s.onlineSales),
                  ('Unbilled online', s.extraOnlineSales),
                  ('Wasool', s.onlineKhataReceived),
                ],
                totalLabel: 'Total in',
                total: s.effectiveOnlineIn,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ClosingColumn(
                head: 'ONLINE OUT',
                rows: [
                  ('Vendors', s.onlineVendorPayments),
                  ('Expenses', s.onlineExpenses),
                  ('Udhaar out', s.onlineKhataLoans),
                ],
                totalLabel: 'Total out',
                total: s.onlineTotalOut,
              ),
            ),
          ],
        ),
        const ClosingDivider(),
        if (typed == null) ...[
          const Text(
            'No online closing typed for this day yet.',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: GraphiteTheme.slate,
            ),
          ),
        ] else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  'Received Online  ${AppDateUtils.formatCurrency(typed)}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: GraphiteTheme.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TillGapPill(
                counted: typed,
                expected: s.expectedTillOnline,
              ),
            ],
          ),
        ],
        const ClosingDivider(),
        _rollRow('Opening online', s.openingOnline),
        const SizedBox(height: 8),
        _rollRow('Today net', todayNet),
        // Older online Wasool is previous cash (v2.7.113): the mirror
        // of the cash line above — it rides the roll-forward as its
        // own line so the roll-forward still reconciles exactly.
        if (s.onlineKhataReceivedOlder > 0) ...[
          const SizedBox(height: 8),
          _rollRow('Wasool to previous cash', s.onlineKhataReceivedOlder),
        ],
        if (s.movementOnlineNet != 0) ...[
          const SizedBox(height: 8),
          _rollRow('Pool transfers', s.movementOnlineNet),
        ],
        if (s.refundOnlineOut > 0) ...[
          const SizedBox(height: 8),
          _rollRow('Refunds', -s.refundOnlineOut),
        ],
        const SizedBox(height: 8),
        _rollRow(
          'Closing online balance',
          s.closingOnlineBalance,
          bold: true,
        ),
        if (s.closingOnlineBalance < 0) ...[
          const SizedBox(height: 5),
          ClosingCaption(
            negativeBalanceCaption(
              online: true,
              balance: s.closingOnlineBalance,
            ),
            color: GraphiteTheme.danger,
          ),
        ],
      ],
    );
  }
}
