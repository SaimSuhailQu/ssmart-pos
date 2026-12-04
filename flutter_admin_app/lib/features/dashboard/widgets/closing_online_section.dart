import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';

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
            children: [
              Expanded(
                child: Text(
                  row.$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
          children: [
            Expanded(
              child: Text(
                totalLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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

/// The Daily Closing card's ONLINE section (v2.7.25, reworked
/// v2.7.44): the online mirror of the CASH IN / CASH OUT / TILL
/// CHECK block. Online in is online bills plus the unbilled online
/// sales recovered from the closing count plus khata money received
/// online; online out is vendor payments, expenses, and khata money
/// given online. The till check compares the typed online take
/// against TODAY's flows only — never against the opening. The
/// carried-forward balance (opening + in − out) is shown separately:
/// it is what tomorrow opens with. There is no physical count for
/// online money: the closing record's saved onlineAmount IS the
/// typed take. Always rendered, even all zeros: Rs. 0 in an empty
/// bucket is information, same as the cash block.
class ClosingOnlineSection extends StatelessWidget {
  final double onlineSales;
  final double extraOnlineSales;
  final double onlineKhataReceived;
  final double onlineVendorPayments;
  final double onlineExpenses;
  final double onlineKhataLoans;
  final double onlineTotalIn;
  final double onlineTotalOut;

  /// The typed online take from the closing record, or null when no
  /// closing was recorded for the day.
  final double? typedOnlineClosing;

  /// What today's recorded online flows say the online take should
  /// be: online bills + Wasool − online out.
  final double expectedTillOnline;

  /// The opening online balance carried into the day.
  final double openingOnline;

  /// The carried-forward closing online balance.
  final double closingOnlineBalance;

  const ClosingOnlineSection({
    super.key,
    required this.onlineSales,
    this.extraOnlineSales = 0.0,
    required this.onlineKhataReceived,
    required this.onlineVendorPayments,
    required this.onlineExpenses,
    required this.onlineKhataLoans,
    required this.onlineTotalIn,
    required this.onlineTotalOut,
    this.typedOnlineClosing,
    this.expectedTillOnline = 0.0,
    this.openingOnline = 0.0,
    this.closingOnlineBalance = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    final todayNet = onlineTotalIn - onlineTotalOut;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ClosingDivider(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClosingColumn(
                head: 'ONLINE IN',
                rows: [
                  ('Online bills', onlineSales),
                  ('Unbilled online (closing)', extraOnlineSales),
                  ('Khata Wasool', onlineKhataReceived),
                ],
                totalLabel: 'Total in',
                total: onlineTotalIn,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ClosingColumn(
                head: 'ONLINE OUT',
                rows: [
                  ('Vendor payments', onlineVendorPayments),
                  ('Expenses', onlineExpenses),
                  ('Udhaar out', onlineKhataLoans),
                ],
                totalLabel: 'Total out',
                total: onlineTotalOut,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        const ClosingCaption(onlineColumnsCaption),
        const ClosingDivider(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: _tillFigure(
                'TYPED ONLINE',
                typedOnlineClosing,
                typedOnlineClosing != null && typedOnlineClosing! < 0,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _tillFigure(
                'EXPECTED (TODAY)',
                expectedTillOnline,
                expectedTillOnline < 0,
              ),
            ),
          ],
        ),
        if (typedOnlineClosing == null) ...[
          const SizedBox(height: 6),
          const Text(
            'No online closing typed for this day yet.',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: GraphiteTheme.slate,
            ),
          ),
        ] else ...[
          const SizedBox(height: 6),
          ClosingCaption(
            countedGapCaption(
              typedOnlineClosing!,
              expectedTillOnline,
              subject: 'Typed',
            ),
          ),
        ],
        const SizedBox(height: 5),
        ClosingCaption(
          expectedArithmeticCaption(online: true),
        ),
        const ClosingDivider(),
        _balanceRow('Opening online', openingOnline),
        const SizedBox(height: 8),
        _balanceRow('Today net', todayNet),
        const SizedBox(height: 8),
        _balanceRow('Closing online balance', closingOnlineBalance),
        const SizedBox(height: 5),
        ClosingCaption(balanceArithmeticCaption(online: true)),
        if (closingOnlineBalance < 0) ...[
          const SizedBox(height: 2),
          ClosingCaption(
            negativeExpectedCaption(online: true),
            color: GraphiteTheme.danger,
          ),
        ],
      ],
    );
  }

  Widget _tillFigure(String label, double? value, bool negative) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: GraphiteTheme.metricLabel),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            // The full formatter, not 'Rs. ' + number half: a
            // negative figure must read "-Rs. …", never "Rs. -…".
            value == null
                ? '—'
                : AppDateUtils.formatCurrency(value),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: negative ? GraphiteTheme.danger : GraphiteTheme.ink,
            ),
          ),
        ),
      ],
    );
  }

  Widget _balanceRow(String label, double value) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: GraphiteTheme.platinum.withValues(alpha: 0.72),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          // The full formatter, not 'Rs. ' + number half: a negative
          // balance must read "-Rs. …", never "Rs. -…".
          AppDateUtils.formatCurrency(value),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: value < 0 ? GraphiteTheme.danger : GraphiteTheme.ink,
          ),
        ),
      ],
    );
  }
}
