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

  /// Today's saved-cash outflows, itemised: the vendor/expense/loan
  /// events flagged saved-cash, newest first (the order
  /// [summarizeDailyCash] sorts them in). A subset of the 'Saved
  /// cash out' aggregate row — never added again.
  List<CashFlowEvent> get _savedCashOutflows => summary.todaysEvents
      .where((e) =>
          e.isSavedCash &&
          (e.kind == CashFlowKind.vendorPayment ||
              e.kind == CashFlowKind.expense ||
              e.kind == CashFlowKind.khataLoan))
      .toList();

  /// Today's drawer corrections, itemised, signed as stored.
  List<CashFlowEvent> get _adjustmentEvents => summary.todaysEvents
      .where((e) => e.kind == CashFlowKind.adjustment)
      .toList();

  /// Today's pool movements that touch the cash pool, in stream
  /// order (newest first).
  List<CashMovement> get _cashMovements => summary.movementsToday
      .where((m) => movementCashDelta(m).abs() > 0.005)
      .toList();

  /// Today's pool movements that touch the online pool.
  List<CashMovement> get _onlineMovements => summary.movementsToday
      .where((m) => movementOnlineDelta(m).abs() > 0.005)
      .toList();

  /// Today's closed-day refunds that move drawer cash / online
  /// money respectively.
  List<SaleRefundOutflow> get _cashRefunds => summary.refundsToday
      .where((r) => refundMovesCash(r.paymentMethod))
      .toList();

  List<SaleRefundOutflow> get _onlineRefunds => summary.refundsToday
      .where((r) => refundMovesOnline(r.paymentMethod))
      .toList();

  /// Wasool rows for the cash-in column, split by the credit it
  /// repaid so the column reads as workings that reconcile with
  /// Total Offline In (v2.7.202). Same-day wasool is not a separate
  /// addition once the day is counted: the cash was in the drawer
  /// for the count, so it is already inside unbilled cash. Before a
  /// count exists it is a plain recorded inflow and does sit in the
  /// total, so the label says only which credit it repaid. Older
  /// wasool is previous cash (the pile) and never enters today's
  /// total. A leg shows only when it is non-zero; when neither leg
  /// exists the plain zero row stays, as before.
  List<(String, double)> get _cashWasoolRows {
    final sameDay = summary.khataReceivedSameDay > 0
        ? summary.khataReceivedSameDay
        : summary.khataReceived;
    final older = summary.khataReceivedOlder;
    if (sameDay <= 0 && older <= 0) {
      return [('Cash Khata Wasool', summary.khataReceived)];
    }
    return [
      if (sameDay > 0)
        (
          summary.hasClosingRecord
              ? "Cash wasool (today's credit — already counted in "
                  'unbilled cash)'
              : "Cash wasool (today's credit)",
          sameDay,
        ),
      if (older > 0)
        (
          'Cash wasool (older credit — to previous cash, '
              'not in total)',
          older,
        ),
    ];
  }

  /// The online mirror of [_cashWasoolRows]: same-day online wasool
  /// is already inside unbilled online once the take is typed;
  /// older online wasool is previous online money, never today's
  /// total.
  List<(String, double)> get _onlineWasoolRows {
    final sameDay = summary.onlineKhataReceivedSameDay > 0
        ? summary.onlineKhataReceivedSameDay
        : summary.onlineKhataReceived;
    final older = summary.onlineKhataReceivedOlder;
    if (sameDay <= 0 && older <= 0) {
      return [('Online Khata Wasool', summary.onlineKhataReceived)];
    }
    return [
      if (sameDay > 0)
        (
          summary.hasClosingRecord
              ? "Online wasool (today's credit — already counted in "
                  'unbilled online)'
              : "Online wasool (today's credit)",
          sameDay,
        ),
      if (older > 0)
        (
          'Online wasool (older credit — to previous online, '
              'not in total)',
          older,
        ),
    ];
  }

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
                'Unbilled online',
                summary.extraOnlineSales,
              ),
              ..._onlineWasoolRows,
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
                'Unbilled cash',
                summary.extraCashSales,
              ),
              ..._cashWasoolRows,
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
              if (summary.refundCashOut > 0)
                ('Refunds', summary.refundCashOut),
            ],
            totalLabel: 'Total out',
            total: outTotal,
          ),
          // Workings: every saved-cash payout and every drawer
          // correction, itemised. Both break down figures already
          // counted in the columns above.
          if (_savedCashOutflows.isNotEmpty) ...[
            const ClosingDivider(),
            _workingsColumn(
              head: 'SAVED-CASH PAYOUTS',
              rows: [
                for (final e in _savedCashOutflows)
                  (
                    '${e.label}${e.detail != null && e.detail!.isNotEmpty ? ' · ${e.detail}' : ''}',
                    e.amount,
                  ),
              ],
              totalLabel: 'Total saved-cash out',
              total: summary.savedCashOut,
            ),
          ],
          if (_adjustmentEvents.isNotEmpty) ...[
            const ClosingDivider(),
            _workingsColumn(
              head: 'CORRECTIONS',
              rows: [
                for (final e in _adjustmentEvents)
                  (
                    // The bucket rides on every row (v2.7.200): a
                    // saved-cash correction is never read as a drawer
                    // one. The net below is both buckets together.
                    '${e.label} · ${correctionBucketLabel(e.adjustmentBucket)}${e.detail != null && e.detail!.isNotEmpty ? ' · ${e.detail}' : ''}',
                    e.amount,
                  ),
              ],
              totalLabel: 'Net corrections',
              total: (summary.adjustmentsIn - summary.adjustmentsOut) +
                  (summary.savedAdjustmentsIn - summary.savedAdjustmentsOut),
            ),
          ],
          // Refund itemisation: a breakdown of the 'Refunds' row in
          // CASH OUT above (refunds sit inside Total out), so the
          // rows here carry positive amounts.
          if (_cashRefunds.isNotEmpty) ...[
            const ClosingDivider(),
            _workingsColumn(
              head: 'CLOSED-DAY REFUNDS',
              rows: [
                for (final r in _cashRefunds)
                  (
                    'Refund — sale #${r.saleId}${r.note.isNotEmpty ? ' — ${r.note}' : ''} · ${cashFlowTimeLabel(r.timestamp)}',
                    r.amount,
                  ),
              ],
              totalLabel: 'Refunds',
              total: summary.refundCashOut,
            ),
          ],
          if (_savedCashOutflows.isNotEmpty ||
              _adjustmentEvents.isNotEmpty ||
              _cashRefunds.isNotEmpty) ...[
            const SizedBox(height: 5),
            const ClosingCaption(breakdownSubsetCaption),
          ],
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
              child: _tillFigure('RECORDED / EXPECTED', expectedTill),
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
            tillGapCaption(
              counted: counted,
              expected: expectedTill,
              online: _isOnline,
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
        // Pool movements and closed-day refunds move the balance
        // but sit outside the in/out columns: they are shown here,
        // itemised, so opening + net + transfers − refunds ==
        // closing holds exactly on screen.
        if ((_isOnline ? _onlineMovements : _cashMovements).isNotEmpty) ...[
          const SizedBox(height: 8),
          _workingsColumn(
            head: 'POOL TRANSFERS',
            rows: [
              for (final m in _isOnline ? _onlineMovements : _cashMovements)
                (
                  '${cashMovementDescription(m)}${m.cashSourceSuffix}${m.note.isNotEmpty ? ' — ${m.note}' : ''} · ${cashFlowTimeLabel(m.timestamp)}',
                  _isOnline
                      ? movementOnlineDelta(m)
                      : movementCashDelta(m),
                ),
            ],
            totalLabel: 'Net pool transfers',
            total: _isOnline
                ? summary.movementOnlineNet
                : summary.movementCashNet,
          ),
        ],
        // Online refunds sit OUTSIDE the online out column (which
        // excludes them), so they are shown here, signed, completing
        // the identity. Cash refunds sit INSIDE Total out above and
        // are itemised there instead — showing them here too would
        // subtract them twice.
        if (_isOnline && _onlineRefunds.isNotEmpty) ...[
          const SizedBox(height: 8),
          _workingsColumn(
            head: 'CLOSED-DAY REFUNDS',
            rows: [
              for (final r in _onlineRefunds)
                (
                  'Refund — sale #${r.saleId}${r.note.isNotEmpty ? ' — ${r.note}' : ''} · ${cashFlowTimeLabel(r.timestamp)}',
                  -r.amount,
                ),
            ],
            totalLabel: 'Refunds',
            total: -summary.refundOnlineOut,
          ),
        ],
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                _isOnline
                    ? 'Closing online balance'
                    : 'Closing cash balance',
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
          sheetBalanceCaption(online: _isOnline),
        ),
        if (balance < 0) ...[
          const SizedBox(height: 2),
          ClosingCaption(
            negativeBalanceCaption(online: _isOnline, balance: balance),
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
        // The label wraps: no header may ever truncate.
        Text(
          label,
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
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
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

  /// A workings/breakdown column: the [ClosingColumn] layout (head,
  /// rows, divider, bold total) with labels that always wrap and a
  /// total formatted with the full currency formatter, so a negative
  /// total reads "-Rs. …", never "Rs. -…".
  Widget _workingsColumn({
    required String head,
    required List<(String, double)> rows,
    required String totalLabel,
    required double total,
  }) {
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
              AppDateUtils.formatCurrency(total),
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

/// Whole rupees for the workings rows, same rule as the closing
/// columns: "11,200" reads cleaner than "11,200.00"; paisa is kept
/// when present; the sign of a negative value is kept.
String _wholeRs(double value) {
  final formatted = AppDateUtils.formatAmount(value);
  return formatted.endsWith('.00')
      ? formatted.substring(0, formatted.length - 3)
      : formatted;
}
