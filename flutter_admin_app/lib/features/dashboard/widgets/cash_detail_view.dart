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

/// The Online/Offline tap detail (v2.7.32, reworked v2.7.44): one
/// side of a day's Daily Cash summary, in the same card theme and
/// vocabulary as the Daily Closing card — in rows, out rows, the
/// today-scoped till check, and the carried-forward balance. Pure: it
/// takes the already-computed [DailyCashSummary] (the same shared
/// computation as the Daily Closing card) and renders it, computing
/// nothing itself. Balances are shown exactly as computed, including
/// when negative (red, with the minus sign): a negative balance is
/// information, never hidden.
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
    final inTotal = _isOnline
        ? summary.effectiveOnlineIn
        : summary.effectiveCashIn + summary.adjustmentsIn;
    final outTotal =
        _isOnline ? summary.onlineTotalOut : summary.totalOut;
    final todayNet = inTotal - outTotal;
    final balance = _isOnline
        ? summary.closingOnlineBalance
        : summary.closingCashBalance;
    final balanceColor = balance < 0
        ? GraphiteTheme.danger
        : balance > 0
            ? GraphiteTheme.success
            : GraphiteTheme.ink;
    final counted = _isOnline
        ? (summary.hasClosingRecord ? summary.closingOnlineTake : null)
        : summary.countedClosing;
    final expectedTill =
        _isOnline ? summary.expectedTillOnline : summary.expectedTillCash;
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
        if (_isOnline) ...[
          ClosingColumn(
            head: 'ONLINE IN',
            rows: [
              ('Online POS Bills', summary.onlineSales),
              (
                'Unbilled Online Sales (from Daily Closing)',
                summary.extraOnlineSales,
              ),
              ('Online Khata Wasool', summary.onlineKhataReceived),
            ],
            totalLabel: 'Total Online In',
            total: inTotal,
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
            total: outTotal,
          ),
        ] else ...[
          ClosingColumn(
            head: 'CASH IN',
            rows: [
              ('Cash POS Bills', summary.cashSales),
              (
                'Unbilled Cash Sales (from Daily Closing)',
                summary.extraCashSales,
              ),
              ('Cash Khata Wasool', summary.khataReceived),
              if (summary.adjustmentsIn > 0)
                ('Corrections', summary.adjustmentsIn),
            ],
            totalLabel: 'Total Offline In',
            total: inTotal,
          ),
          const ClosingDivider(),
          ClosingColumn(
            head: 'CASH OUT',
            rows: [
              ('Vendor payments', summary.todayVendorPayments),
              ('Expenses', summary.todayExpenses),
              ('Udhaar out', summary.todayKhataLoans),
              if (summary.savedCashOut > 0)
                ('Saved cash out', summary.savedCashOut),
              if (summary.adjustmentsOut > 0)
                ('Corrections', summary.adjustmentsOut),
            ],
            totalLabel: 'Total out',
            total: outTotal,
          ),
        ],
        const SizedBox(height: 5),
        ClosingCaption(
          _isOnline ? onlineColumnsCaption : cashColumnsCaption,
        ),
        const ClosingDivider(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: _tillFigure('EXPECTED (TODAY)', expectedTill),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _tillFigure(
                _isOnline ? 'TYPED ONLINE CLOSING' : 'COUNTED CLOSING CASH',
                counted,
              ),
            ),
          ],
        ),
        if (counted == null) ...[
          const SizedBox(height: 6),
          Text(
            _isOnline
                ? 'No online closing typed for this day yet.'
                : 'No count recorded for this day yet.',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: GraphiteTheme.slate,
            ),
          ),
        ] else ...[
          const SizedBox(height: 6),
          ClosingCaption(
            countedGapCaption(
              counted,
              expectedTill,
              subject: _isOnline ? 'Typed' : 'Counted',
            ),
          ),
        ],
        const SizedBox(height: 5),
        ClosingCaption(
          expectedArithmeticCaption(online: _isOnline),
        ),
        const ClosingDivider(),
        _figureRow(
          _isOnline ? 'Opening online' : 'Opening cash',
          _isOnline ? summary.openingOnline : summary.openingCash,
        ),
        const SizedBox(height: 8),
        _figureRow(
          _isOnline ? "Today's net online" : "Today's net cash",
          todayNet,
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                _isOnline
                    ? 'Closing online balance'
                    : 'Closing cash balance',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: GraphiteTheme.platinum.withValues(alpha: 0.72),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              AppDateUtils.formatCurrency(balance),
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: balanceColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClosingCaption(
          balanceArithmeticCaption(online: _isOnline),
        ),
        if (balance < 0) ...[
          const SizedBox(height: 2),
          ClosingCaption(
            negativeExpectedCaption(online: _isOnline),
            color: GraphiteTheme.danger,
          ),
        ],
      ],
    );
  }

  Widget _tillFigure(String label, double? value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GraphiteTheme.metricLabel,
        ),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value == null
                ? '—'
                : AppDateUtils.formatCurrency(value),
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: GraphiteTheme.ink,
            ),
          ),
        ),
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
