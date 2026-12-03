import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';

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

/// The Daily Closing card's ONLINE section (v2.7.25): the online
/// mirror of the CASH IN / CASH OUT / EXPECTED block. Online in is
/// online sales plus khata money received online; online out is
/// vendor payments, expenses, and khata money given online. Expected
/// online = opening online + in − out (passed in as [expectedOnline];
/// the opening row lives in the cash block above). There is no
/// COUNTED column: online balances are not physically counted — the
/// closing record's saved onlineAmount anchors the chain instead.
/// Always rendered, even all zeros: Rs. 0 in an empty bucket is
/// information, same as the cash block.
class ClosingOnlineSection extends StatelessWidget {
  final double onlineSales;
  final double onlineKhataReceived;
  final double onlineVendorPayments;
  final double onlineExpenses;
  final double onlineKhataLoans;
  final double onlineTotalIn;
  final double onlineTotalOut;
  final double expectedOnline;

  const ClosingOnlineSection({
    super.key,
    required this.onlineSales,
    required this.onlineKhataReceived,
    required this.onlineVendorPayments,
    required this.onlineExpenses,
    required this.onlineKhataLoans,
    required this.onlineTotalIn,
    required this.onlineTotalOut,
    required this.expectedOnline,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        Container(
          height: 1,
          color: GraphiteTheme.platinum.withValues(alpha: 0.08),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClosingColumn(
                head: 'ONLINE IN',
                rows: [
                  ('Online sales', onlineSales),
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
        const SizedBox(height: 12),
        Container(
          height: 1,
          color: GraphiteTheme.platinum.withValues(alpha: 0.08),
        ),
        const SizedBox(height: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('EXPECTED ONLINE', style: GraphiteTheme.metricLabel),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                'Rs. ${_wholeRs(expectedOnline)}',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: GraphiteTheme.ink,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
