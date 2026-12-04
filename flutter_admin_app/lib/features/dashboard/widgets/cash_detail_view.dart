import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';

/// Which side of the drawer the detail view explains: the cash
/// (offline) side or the online side. The user asked for both to
/// behave the same: opening, in, out, expected — with a negative
/// expected shown as-is, never clamped to zero.
enum CashDetailSide { cash, online }

/// The Online/Offline tap detail (v2.7.32): one side of a day's Daily
/// Cash summary, in the same card theme and vocabulary as the Daily
/// Closing card — Opening, in rows, out rows, Expected. Pure: it takes
/// the already-computed [DailyCashSummary] (the same shared
/// computation as the Daily Closing card) and renders it, computing
/// nothing itself. The expected total is shown exactly as computed,
/// including when it is negative (red, with its minus sign): a
/// negative online balance is information, never hidden.
///
/// The sheet that loads the summary lives in cash_detail_sheet.dart;
/// this widget is deliberately Firebase-free so it can be unit-tested
/// with a constructed summary.
class CashDetailView extends StatelessWidget {
  final DailyCashSummary summary;
  final CashDetailSide side;

  const CashDetailView({
    super.key,
    required this.summary,
    required this.side,
  });

  bool get _isOnline => side == CashDetailSide.online;

  String get _title => _isOnline ? 'Online Cash' : 'Offline Cash';

  @override
  Widget build(BuildContext context) {
    final day = summary.day;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final dateLabel =
        '${weekdays[day.weekday - 1]} ${day.day} ${months[day.month - 1]} ${day.year}';
    final expected = _isOnline ? summary.onlineClosing : summary.closingCash;
    final expectedColor = expected < 0
        ? GraphiteTheme.danger
        : expected > 0
            ? GraphiteTheme.success
            : GraphiteTheme.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _title,
          style: GraphiteTheme.bodyStrong.copyWith(
            fontWeight: FontWeight.w800,
            fontSize: 17,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          dateLabel,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: GraphiteTheme.slate,
          ),
        ),
        const ClosingDivider(),
        _figureRow(
          _isOnline ? 'Opening online' : 'Opening cash',
          _isOnline ? summary.openingOnline : summary.openingCash,
        ),
        const SizedBox(height: 5),
        ClosingCaption(
          _isOnline ? openingOnlineCaption : openingCashCaption,
        ),
        const ClosingDivider(),
        if (_isOnline) ...[
          ClosingColumn(
            head: 'ONLINE IN',
            rows: [
              ('Online sales', summary.onlineSales),
              ('Khata Wasool', summary.onlineKhataReceived),
            ],
            totalLabel: 'Total in',
            total: summary.onlineTotalIn,
          ),
          const ClosingDivider(),
          ClosingColumn(
            head: 'ONLINE OUT',
            rows: [
              ('Vendor payments', summary.onlineVendorPayments),
              ('Expenses', summary.onlineExpenses),
              ('Udhaar out', summary.onlineKhataLoans),
            ],
            totalLabel: 'Total out',
            total: summary.onlineTotalOut,
          ),
        ] else ...[
          ClosingColumn(
            head: 'CASH IN',
            rows: [
              ('Cash sales', summary.cashSales),
              ('Khata Wasool', summary.khataReceived),
              if (summary.adjustmentsIn > 0)
                ('Corrections', summary.adjustmentsIn),
            ],
            totalLabel: 'Total in',
            total: summary.totalIn,
          ),
          const ClosingDivider(),
          ClosingColumn(
            head: 'CASH OUT',
            rows: [
              ('Vendor payments', summary.vendorPayments),
              ('Expenses', summary.expenses),
              ('Udhaar out', summary.khataLoans),
              if (summary.adjustmentsOut > 0)
                ('Corrections', summary.adjustmentsOut),
            ],
            totalLabel: 'Total out',
            total: summary.totalOut,
          ),
        ],
        const SizedBox(height: 5),
        ClosingCaption(
          _isOnline ? onlineColumnsCaption : cashColumnsCaption,
        ),
        const ClosingDivider(),
        Text(
          _isOnline ? 'EXPECTED ONLINE' : 'EXPECTED',
          style: GraphiteTheme.metricLabel,
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            AppDateUtils.formatCurrency(expected),
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: expectedColor,
            ),
          ),
        ),
        const SizedBox(height: 5),
        ClosingCaption(
          expectedArithmeticCaption(online: _isOnline),
        ),
        if (expected < 0) ...[
          const SizedBox(height: 2),
          ClosingCaption(
            negativeExpectedCaption(online: _isOnline),
            color: GraphiteTheme.danger,
          ),
        ],
      ],
    );
  }

  Widget _figureRow(String label, double value) {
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
          AppDateUtils.formatCurrency(value),
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: GraphiteTheme.ink,
          ),
        ),
      ],
    );
  }
}
