import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/pending_write_dialog.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/loading_indicator.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

/// Daily Cash (drawer) page.
///
/// Everything is computed live from the records the shop already writes:
/// cash sales, khata Wasool (in) and Udhaar (out), vendor cash payments
/// and expenses. Card / online / Khata-credit sales never touch the drawer.
/// Opening cash is yesterday's closing cash, so a vendor payment made
/// today automatically reduces tomorrow's cash. The running balance
/// restarts at Rs. 0 on the 1st of every month: the opening for any day
/// counts only events from the 1st of that month onward.
class DailyCashScreen extends StatefulWidget {
  /// When set (e.g. from the brain's search by words), Daily Cash
  /// opens on this day instead of today.
  final DateTime? initialDate;

  const DailyCashScreen({super.key, this.initialDate});

  @override
  State<DailyCashScreen> createState() => _DailyCashScreenState();
}

class _DailyCashScreenState extends State<DailyCashScreen> {
  DateTime _selectedDate = DateTime.now();
  late Stream<DailyCashSummary> _stream;

  /// Fires when the combined stream has produced nothing for a while:
  /// a source that never emits (and never errors) used to leave the
  /// page on "Counting the drawer…" forever. The service now degrades
  /// failed sources to empty, but a stalled listener still needs this
  /// escape hatch with a retry.
  Timer? _loadTimer;
  bool _loadTimedOut = false;

  /// Correction push-ids with an undo write in flight (v2.7.68): their
  /// Undo button stays disabled until the opposite correction lands, so
  /// a double tap cannot post the undo twice.
  final Set<String> _undoingAdjustmentIds = {};

  void _startLoadTimer() {
    _loadTimer?.cancel();
    _loadTimedOut = false;
    _loadTimer = Timer(const Duration(seconds: 20), () {
      if (mounted) setState(() => _loadTimedOut = true);
    });
  }

  void _retryLoad() {
    setState(() {
      _stream = _cashStream();
    });
    _startLoadTimer();
  }

  /// Previous-month totals for the summary card. Built once: the
  /// previous month only changes at a month rollover.
  late Stream<MonthCashSummary?> _prevMonthStream;

  /// Pending outbox (v2.7.183): the pool-transfer nets count pending
  /// movements at once (marked Pending), so the screen rebuilds
  /// whenever the outbox changes — a queue, a flush, or a discard
  /// moves the nets. The cash stream is created once and is not
  /// resubscribed by the rebuild.
  late final ValueNotifier<int> _outboxVersion;
  VoidCallback? _outboxListener;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialDate;
    if (initial != null) {
      _selectedDate = DateTime(initial.year, initial.month, initial.day);
    }
    _stream = _cashStream();
    _startLoadTimer();
    _prevMonthStream = context
        .read<FirebaseService>()
        .getMonthCashStream(previousMonthOf(DateTime.now()));
    _outboxVersion = context.read<FirebaseService>().outboxVersion;
    _outboxListener = () {
      if (mounted) setState(() {});
    };
    _outboxVersion.addListener(_outboxListener!);
  }

  @override
  void dispose() {
    if (_outboxListener != null) {
      _outboxVersion.removeListener(_outboxListener!);
    }
    _loadTimer?.cancel();
    super.dispose();
  }

  Stream<DailyCashSummary> _cashStream() =>
      context.read<FirebaseService>().getDailyCashStream(_selectedDate);

  bool get _isToday {
    final now = DateTime.now();
    return _selectedDate.year == now.year &&
        _selectedDate.month == now.month &&
        _selectedDate.day == now.day;
  }

  void _setDate(DateTime date) {
    setState(() {
      _selectedDate = DateTime(date.year, date.month, date.day);
      _stream = _cashStream();
    });
    _startLoadTimer();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppTheme.primaryCyan,
              surface: AppTheme.surfaceDark,
              onSurface: AppTheme.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) _setDate(picked);
  }

  String _money(double amount) =>
      AppDateUtils.formatCurrency(amount, symbol: 'Rs.');

  String _dateLabel(DateTime day) => DateFormat('EEEE, d MMM yyyy').format(day);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: GraphiteTheme.screenBase,
      appBar: AppBar(
        title: const Text('Daily Cash'),
        backgroundColor: GraphiteTheme.screenBase,
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.repeat),
            tooltip: 'Pool transfer / owner draw',
            onPressed: _showMovementDialog,
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.plus_circle),
            tooltip: 'Adjust drawer cash',
            onPressed: _showAdjustDialog,
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.calendar),
            tooltip: 'Pick a date',
            onPressed: _pickDate,
          ),
        ],
      ),
      body: StreamBuilder<DailyCashSummary>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasData || snap.hasError) {
            _loadTimer?.cancel();
            _loadTimer = null;
          }
          if (snap.connectionState == ConnectionState.waiting &&
              !snap.hasData) {
            if (_loadTimedOut) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppTheme.spacingL),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        CupertinoIcons.exclamationmark_triangle,
                        color: GraphiteTheme.errorRed,
                        size: 36,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Daily Cash is taking too long to load. One of the record sources may be unavailable — check your connection and try again.',
                        style: TextStyle(color: GraphiteTheme.slate),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primaryCyan,
                          foregroundColor: Colors.black,
                        ),
                        onPressed: _retryLoad,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              );
            }
            return const AppLoadingIndicator(message: 'Counting the drawer…');
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(AppTheme.spacingL),
                child: Text(
                  'Could not load daily cash: ${snap.error}',
                  style: const TextStyle(color: GraphiteTheme.errorRed),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final summary = snap.data;
          if (summary == null) {
            return const AppLoadingIndicator(message: 'Counting the drawer…');
          }
          return _buildBody(summary);
        },
      ),
    );
  }

  Widget _buildBody(DailyCashSummary s) {
    final tomorrowLabel =
        DateFormat('EEE, d MMM').format(s.tomorrow);
    final closingNegative = s.closingCash < 0;
    // The day's effective net: what the carried-forward balance moved
    // by — recorded in plus unbilled sales from the count, minus
    // today's and saved outflows and corrections.
    final netToday = s.closingCash - s.openingCash;

    // Pending cash movements for this day (v2.7.183): they show in
    // the movements card below and count in its pool nets, marked
    // Pending. The screen rebuilds on outbox changes (listener in
    // initState), so this stays live.
    final pendingMovements = _pendingMovementsForDay(s);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTheme.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDateRow(),
          const SizedBox(height: AppTheme.spacingM),
          _buildPreviousMonthCard(),
          // Closing hero.
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CASH IN DRAWER · CLOSING',
                  style: GraphiteTheme.metricLabel,
                ),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _money(s.closingCash),
                    style: GraphiteTheme.metricValue.copyWith(
                      fontSize: 34,
                      color: closingNegative
                          ? GraphiteTheme.redAccent
                          : GraphiteTheme.platinumLight,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Opening ${_money(s.openingCash)}  ·  Net today '
                  '${netToday >= 0 ? '+' : '−'}${_money(netToday.abs())}',
                  style: const TextStyle(
                    color: GraphiteTheme.slate,
                    fontSize: 13,
                  ),
                ),
                // v2.7.97: the drawer/pile split — the drawer (today's
                // cash, the counted take) and the pile (saved/previous
                // cash) are always two separate numbers, never merged
                // into one unexplained total. Pile = balance − drawer.
                Text(
                  'Drawer ${_money(s.closingCashTake)}  ·  Pile '
                  '${_money(s.closingCash - s.closingCashTake)}',
                  style: const TextStyle(
                    color: GraphiteTheme.slate,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacingS),
          // Tomorrow's opening — the figure the user asked to see.
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppTheme.spacingM,
              vertical: 12,
            ),
            decoration: BoxDecoration(
              color: AppTheme.successGreen.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppTheme.successGreen.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  CupertinoIcons.arrow_right_circle_fill,
                  color: AppTheme.successGreen,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    "Tomorrow's opening cash · $tomorrowLabel",
                    style: const TextStyle(
                      color: GraphiteTheme.platinumLight,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                ),
                Text(
                  _money(s.tomorrowOpeningCash),
                  style: const TextStyle(
                    color: AppTheme.successGreen,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),
          _card(
            child: _flowRow(
              'Opening cash',
              s.openingCash,
              subtitle: s.hasHistory
                  ? "Yesterday's closing cash"
                  : 'Start of this month',
              neutral: true,
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CASH IN',
                  style: GraphiteTheme.metricLabel,
                ),
                const SizedBox(height: 8),
                _flowRow(
                  'Cash sales',
                  s.cashSales,
                  count: s.cashSaleCount,
                  countLabel: 'bills',
                ),
                _flowRow(
                  'Unbilled cash (closing)',
                  s.extraCashSales,
                ),
                _flowRow(
                  'Khata received (Wasool)',
                  s.khataReceived,
                  count: s.khataReceivedCount,
                  countLabel: 'entries',
                ),
                if (s.adjustmentInCount > 0)
                  _flowRow(
                    'Drawer corrections',
                    s.adjustmentsIn,
                    count: s.adjustmentInCount,
                    countLabel: 'entries',
                  ),
                const Divider(color: GraphiteTheme.cardBorder),
                _flowRow(
                  'Total in',
                  s.effectiveCashIn + s.adjustmentsIn,
                  bold: true,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'CASH OUT',
                  style: GraphiteTheme.metricLabel,
                ),
                const SizedBox(height: 8),
                _flowRow(
                  'Udhaar given (Loans)',
                  s.todayKhataLoans,
                  count: s.todayKhataLoanCount,
                  countLabel: 'entries',
                  out: true,
                ),
                _flowRow(
                  'Vendor payments (cash)',
                  s.todayVendorPayments,
                  count: s.todayVendorPaymentCount,
                  countLabel: 'payments',
                  out: true,
                ),
                _flowRow(
                  'Expenses (Kharcha)',
                  s.todayExpenses,
                  count: s.todayExpenseCount,
                  countLabel: 'entries',
                  out: true,
                ),
                if (s.savedCashOut > 0)
                  _flowRow(
                    'Saved cash out (prev. day)',
                    s.savedCashOut,
                    subtitle:
                        'Paid from previous days\' cash — pool, not today\'s drawer',
                    out: true,
                  ),
                if (s.adjustmentOutCount > 0)
                  _flowRow(
                    'Drawer corrections',
                    s.adjustmentsOut,
                    count: s.adjustmentOutCount,
                    countLabel: 'entries',
                    out: true,
                  ),
                if (s.refundCashCount > 0)
                  _flowRow(
                    'Refunds (closed-day bills)',
                    s.refundCashOut,
                    count: s.refundCashCount,
                    countLabel: 'refunds',
                    subtitle: 'Handed back today — yesterday\'s closing untouched',
                    out: true,
                  ),
                const Divider(color: GraphiteTheme.cardBorder),
                _flowRow('Total out', s.totalOut, bold: true, out: true),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ONLINE IN',
                  style: GraphiteTheme.metricLabel,
                ),
                const SizedBox(height: 8),
                _flowRow(
                  'Online sales',
                  s.onlineSales,
                  count: s.onlineSaleCount,
                  countLabel: 'bills',
                ),
                _flowRow(
                  'Unbilled online (closing)',
                  s.extraOnlineSales,
                ),
                _flowRow(
                  'Khata received (Wasool)',
                  s.onlineKhataReceived,
                  count: s.onlineKhataReceivedCount,
                  countLabel: 'entries',
                ),
                const Divider(color: GraphiteTheme.cardBorder),
                _flowRow(
                  'Total in',
                  s.effectiveOnlineIn,
                  bold: true,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ONLINE OUT',
                  style: GraphiteTheme.metricLabel,
                ),
                const SizedBox(height: 8),
                _flowRow(
                  'Udhaar given (Loans)',
                  s.onlineKhataLoans,
                  count: s.onlineKhataLoanCount,
                  countLabel: 'entries',
                  out: true,
                ),
                _flowRow(
                  'Vendor payments (online)',
                  s.onlineVendorPayments,
                  count: s.onlineVendorPaymentCount,
                  countLabel: 'payments',
                  out: true,
                ),
                _flowRow(
                  'Expenses (Kharcha)',
                  s.onlineExpenses,
                  count: s.onlineExpenseCount,
                  countLabel: 'entries',
                  out: true,
                ),
                if (s.refundOnlineCount > 0)
                  _flowRow(
                    'Refunds (closed-day bills)',
                    s.refundOnlineOut,
                    count: s.refundOnlineCount,
                    countLabel: 'refunds',
                    subtitle:
                        'Handed back today — yesterday\'s closing untouched',
                    out: true,
                  ),
                const Divider(color: GraphiteTheme.cardBorder),
                _flowRow(
                  'Total out',
                  s.onlineTotalOut,
                  bold: true,
                  out: true,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ONLINE BALANCE · CARRIED FORWARD',
                  style: GraphiteTheme.metricLabel,
                ),
                const SizedBox(height: 8),
                _flowRow('Opening online', s.openingOnline, neutral: true),
                _flowRow(
                  "Today's net online",
                  s.effectiveOnlineIn - s.onlineTotalOut,
                  signed: true,
                ),
                const Divider(color: GraphiteTheme.cardBorder),
                _flowRow(
                  'Closing online balance',
                  s.closingOnlineBalance,
                  bold: true,
                  signed: true,
                ),
              ],
            ),
          ),
          if (s.movementCount > 0 ||
              s.refundsToday.isNotEmpty ||
              pendingMovements.isNotEmpty) ...[
            const SizedBox(height: AppTheme.spacingM),
            _buildMovementsCard(s, pendingMovements),
          ],
          if (s.countedClosing != null) ...[
            const SizedBox(height: AppTheme.spacingM),
            _buildCountedCard(s),
          ],
          // Corrections, listed individually and read-only: each
          // correction's reason, time, bucket and signed amount. No edit or
          // delete here — a wrong correction is fixed by adding a
          // counter-correction, so the audit trail stays intact.
          if (s.todaysEvents
              .any((e) => e.kind == CashFlowKind.adjustment)) ...[
            const SizedBox(height: AppTheme.spacingM),
            _buildAdjustmentsCard(s),
          ],
          const SizedBox(height: AppTheme.spacingM),
          _buildDetailList(s),
          const SizedBox(height: AppTheme.spacingM),
          const Text(
            'Picked up automatically: cash sales, khata Wasool and Udhaar, '
            'vendor payments and expenses, in cash and online. Payouts '
            'marked Cash (Saved / Prev. Day) deduct from previous days\' '
            'cash, not today\'s drawer. Card, JazzCash, EasyPaisa, '
            'bank-transfer and Khata-credit sales never touch the drawer. '
            'Use the + button above to correct the drawer when the counted '
            'cash does not match.',
            style: TextStyle(color: GraphiteTheme.slate, fontSize: 12),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppTheme.spacingL),
        ],
      ),
    );
  }

  Widget _buildDateRow() {
    return Row(
      children: [
        IconButton(
          icon: const Icon(CupertinoIcons.chevron_left),
          tooltip: 'Previous day',
          onPressed: () => _setDate(
            _selectedDate.subtract(const Duration(days: 1)),
          ),
        ),
        Expanded(
          child: GestureDetector(
            onTap: _pickDate,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: GraphiteTheme.platinumFaint,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: GraphiteTheme.platinum.withValues(alpha: 0.3),
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                _isToday ? 'Today · ${_dateLabel(_selectedDate)}' : _dateLabel(_selectedDate),
                style: const TextStyle(
                  color: GraphiteTheme.platinumLight,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(CupertinoIcons.chevron_right),
          tooltip: 'Next day',
          onPressed: () => _setDate(
            _selectedDate.add(const Duration(days: 1)),
          ),
        ),
        if (!_isToday) ...[
          const SizedBox(width: 4),
          GestureDetector(
            onTap: () => _setDate(DateTime.now()),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppTheme.primaryCyan.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'Today',
                style: TextStyle(
                  color: AppTheme.primaryCyan,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Pool transfers / owner draws for this day, plus any closed-day
  /// refunds posted onto it. Movements move money between the pools
  /// (or out to the owner) and never change the day's Total Sale;
  /// refunds hand money back for bills sold on already-closed days
  /// without rewriting those days' counted closings.
  /// Pending cash movements booked onto the selected day (v2.7.183):
  /// server-deduped, so a movement that landed while its removal was
  /// in flight is not counted twice. The screen rebuilds on outbox
  /// changes (listener in initState), so this stays live.
  List<({CashMovement model, PendingWrite item})> _pendingMovementsForDay(
    DailyCashSummary _,
  ) {
    final svc = context.read<FirebaseService>();
    final pending = svc.pendingForKind(PendingWriteKind.cashMovement);
    final rows = <({CashMovement model, PendingWrite item})>[];
    for (final p in pending) {
      // This card is one day: only movements booked onto the
      // selected day show here. No skip for an empty movement id,
      // a missing display row, or an id the server already holds
      // (v2.7.205): a counted pending movement must render its
      // tappable row; a landed copy clears on the next flush.
      final movementId = p.payload['movementId']?.toString() ?? '';
      final dayIso = p.payload['dayIso']?.toString();
      final day = dayIso == null
          ? DateTime.tryParse(p.timestampIso)
          : DateTime.tryParse(dayIso);
      if (day == null ||
          day.year != _selectedDate.year ||
          day.month != _selectedDate.month ||
          day.day != _selectedDate.day) {
        continue;
      }
      final model = CashMovement.tryFromMap(
          movementId.isEmpty ? p.key : movementId,
          p.displayRowOrFallback());
      if (model == null) continue;
      rows.add((model: model, item: p));
    }
    return rows;
  }

  Widget _buildMovementsCard(
    DailyCashSummary s,
    List<({CashMovement model, PendingWrite item})> pendingRows,
  ) {
    String signed(double v) =>
        '${v >= 0 ? '+' : '−'}${_money(v.abs())}';
    // Pending-inclusive nets (v2.7.183): a pending transfer counts
    // in the pool nets at once, marked Pending — never reported as
    // saved. The day's closing cash / expected till do NOT include
    // pending transfers: the cash is still physically in the drawer
    // until the transfer lands, so the count would read wrong.
    final deltas = pendingCashDelta(pendingRows.map((r) => r.item));
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s.movementCount > 0 || pendingRows.isNotEmpty) ...[
            Text(
              'POOL TRANSFERS · THIS DAY',
              style: GraphiteTheme.metricLabel,
            ),
            const SizedBox(height: 8),
            ...s.movementsToday.map((m) {
              final cashDelta = movementCashDelta(m);
              final onlineDelta = movementOnlineDelta(m);
              final note = m.note;
              final time = cashFlowTimeLabel(m.timestamp);
              final detail = [
                if (time.isNotEmpty) time,
                if (note.isNotEmpty) note,
              ].join(' · ');
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.repeat,
                      color: AppTheme.primaryCyan,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${cashMovementDescription(m)}${m.cashSourceSuffix}',
                            style: const TextStyle(
                              color: GraphiteTheme.platinumLight,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (detail.isNotEmpty)
                            Text(
                              detail,
                              style: const TextStyle(
                                color: GraphiteTheme.slate,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (cashDelta != 0)
                          Text(
                            'Cash ${signed(cashDelta)}',
                            style: TextStyle(
                              color: cashDelta >= 0
                                  ? AppTheme.successGreen
                                  : GraphiteTheme.redAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                        if (onlineDelta != 0)
                          Text(
                            'Online ${signed(onlineDelta)}',
                            style: TextStyle(
                              color: onlineDelta >= 0
                                  ? AppTheme.successGreen
                                  : GraphiteTheme.redAccent,
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            }),
            const Divider(color: GraphiteTheme.cardBorder),
            _flowRow(
              'Cash pool net',
              s.movementCashNet + deltas.cash,
              signed: true,
              pending: deltas.cash != 0,
            ),
            _flowRow(
              'Online pool net',
              s.movementOnlineNet + deltas.online,
              signed: true,
              pending: deltas.online != 0,
            ),
          ],
          // Pending outbox rows (v2.7.183): cash movements saved
          // offline merge in below, with their Pending chip.
          if (pendingRows.isNotEmpty) ...[
            if (s.movementCount > 0) const SizedBox(height: 12),
            Text(
              'PENDING · WILL SEND WHEN BACK ONLINE',
              style: GraphiteTheme.metricLabel,
            ),
            const SizedBox(height: 8),
            ...pendingRows.map(
                (r) => _pendingMovementRow(context, r.model, r.item)),
          ],
          if (s.refundsToday.isNotEmpty) ...[
            if (s.movementCount > 0) const SizedBox(height: 12),
            Text(
              'CLOSED-DAY REFUNDS · POSTED TODAY',
              style: GraphiteTheme.metricLabel,
            ),
            const SizedBox(height: 8),
            ...s.refundsToday.map((r) {
              final time = cashFlowTimeLabel(r.timestamp);
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    const Icon(
                      CupertinoIcons.arrow_uturn_left,
                      color: GraphiteTheme.redAccent,
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Refund · Sale #${r.saleId}',
                            style: const TextStyle(
                              color: GraphiteTheme.platinumLight,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            '${displayPaymentMethod(r.paymentMethod)}'
                            '${time.isNotEmpty ? ' · $time' : ''}'
                            '${r.note.isNotEmpty ? ' · ${r.note}' : ''}',
                            style: const TextStyle(
                              color: GraphiteTheme.slate,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '−${_money(r.amount)}',
                      style: const TextStyle(
                        color: GraphiteTheme.redAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  /// Pending outbox row (v2.7.183): same layout as a server movement
  /// row, amber-bordered with a Pending chip — tap opens Retry /
  /// Discard. Never counted in the pool nets above.
  Widget _pendingMovementRow(
    BuildContext context,
    CashMovement m,
    PendingWrite item,
  ) {
    String signed(double v) =>
        '${v >= 0 ? '+' : '−'}${_money(v.abs())}';
    final cashDelta = movementCashDelta(m);
    final onlineDelta = movementOnlineDelta(m);
    final note = m.note;
    final time = cashFlowTimeLabel(m.timestamp);
    final detail = [
      if (time.isNotEmpty) time,
      if (note.isNotEmpty) note,
    ].join(' · ');
    return GestureDetector(
      onTap: () => showPendingWriteDialog(context, item),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppTheme.cardBackground,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: AppTheme.warningOrange.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          children: [
            const Icon(
              CupertinoIcons.repeat,
              color: AppTheme.primaryCyan,
              size: 16,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${cashMovementDescription(m)}${m.cashSourceSuffix}',
                          style: const TextStyle(
                            color: GraphiteTheme.platinumLight,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      pendingChip(
                        duplicateSuspected: item.duplicateSuspected,
                      ),
                    ],
                  ),
                  if (detail.isNotEmpty)
                    Text(
                      detail,
                      style: const TextStyle(
                        color: GraphiteTheme.slate,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (cashDelta != 0)
                  Text(
                    'Cash ${signed(cashDelta)}',
                    style: TextStyle(
                      color: cashDelta >= 0
                          ? AppTheme.successGreen
                          : GraphiteTheme.redAccent,
                      fontWeight: FontWeight.bold,
                      fontSize: 12.5,
                    ),
                  ),
                if (onlineDelta != 0)
                  Text(
                    'Online ${signed(onlineDelta)}',
                    style: TextStyle(
                      color: onlineDelta >= 0
                          ? AppTheme.successGreen
                          : GraphiteTheme.redAccent,
                      fontWeight: FontWeight.bold,
                      fontSize: 12.5,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCountedCard(DailyCashSummary s) {
    // Read once into locals: a missing count shows no card (the call
    // site guards on countedClosing), never a null-check crash. The
    // gap is today-scoped: counted vs today's recorded flows only —
    // opening cash is not in the till.
    final counted = s.countedClosing;
    final diff = s.countedDifference;
    if (counted == null || diff == null) return const SizedBox.shrink();
    final matches = diff.abs() < 0.5;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'TODAY\'S TILL CHECK (DAILY CLOSING RECORD)',
            style: GraphiteTheme.metricLabel,
          ),
          const SizedBox(height: 8),
          _flowRow('Expected (today)', s.expectedTillCash, neutral: true),
          _flowRow('Counted cash', counted, neutral: true),
          _flowRow(
            'Difference',
            diff,
            subtitle: matches
                ? 'Drawer matches today\'s till'
                : 'Counted vs today\'s bills + wasool − today\'s cash out',
            signed: true,
            goodWhenZero: true,
          ),
        ],
      ),
    );
  }

  Widget _buildAdjustmentsCard(DailyCashSummary s) {
    final adjustments = s.todaysEvents
        .where((e) => e.kind == CashFlowKind.adjustment)
        .toList();
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'CORRECTIONS · THIS DAY',
            style: GraphiteTheme.metricLabel,
          ),
          const SizedBox(height: 8),
          ...adjustments.map((e) {
            final added = e.amount >= 0;
            final detail = e.detail;
            // The bucket rides on the detail line (v2.7.200): every
            // correction shows which cash it belongs to, so a
            // saved-cash correction can never be read as a drawer one.
            final bucketDetail = [
              if (detail != null && detail.isNotEmpty) detail,
              correctionBucketLabel(e.adjustmentBucket),
            ].join(' · ');
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(
                    added
                        ? CupertinoIcons.plus_circle_fill
                        : CupertinoIcons.minus_circle_fill,
                    color: added
                        ? AppTheme.successGreen
                        : GraphiteTheme.redAccent,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.label,
                          style: const TextStyle(
                            color: GraphiteTheme.platinumLight,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (bucketDetail.isNotEmpty)
                          Text(
                            bucketDetail,
                            style: const TextStyle(
                              color: GraphiteTheme.slate,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    '${added ? '+' : '−'}${_money(e.amount.abs())}',
                    style: TextStyle(
                      color: added
                          ? AppTheme.successGreen
                          : GraphiteTheme.redAccent,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  if (e.adjustmentId != null) ...[
                    const SizedBox(width: 4),
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: GraphiteTheme.slate,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: _undoingAdjustmentIds.contains(e.adjustmentId)
                          ? null
                          : () => _undoCorrection(s, e),
                      child: const Text('Undo', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  /// Posts the equal-and-opposite correction that undoes one saved drawer
  /// correction (v2.7.68). The original record is never edited or deleted:
  /// the undo is a new record for the same day, and both stay in history.
  /// Undoing an undo is allowed — it posts another opposite correction,
  /// restoring the original amount.
  Future<void> _undoCorrection(DailyCashSummary s, CashFlowEvent e) async {
    final id = e.adjustmentId;
    if (id == null) return;
    final undo = undoCorrectionFor(
      day: e.day,
      originalAmount: e.amount,
      originalReason: e.label,
      originalBucket: e.adjustmentBucket,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => UndoCorrectionConfirmDialog(
        undo: undo,
        currentClosingBalance: s.closingCashBalance,
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _undoingAdjustmentIds.add(id));
    try {
      // The undo keeps the original's bucket (v2.7.200) and writes
      // under a key derived from the original, so a retry after an
      // unconfirmed write — or a second tap — posts the same node
      // and can never undo the correction twice.
      await context.read<FirebaseService>().addDailyCashAdjustment(
            day: undo.day,
            amount: undo.amount,
            reason: undo.reason,
            bucket: undo.bucket,
            adjustmentId: 'undo_$id',
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Correction undone: ${undo.amount >= 0 ? 'Cash added' : 'Cash removed'} '
            '${_money(undo.amount.abs())} '
            '${undo.amount >= 0 ? 'to' : 'from'} '
            '${correctionBucketSentence(undo.bucket)} '
            'on ${_dateLabel(undo.day)}. '
            'The original stays in history.',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not undo the correction: $err. If the database rules have not been deployed yet, deploy database.rules.json first.',
          ),
          backgroundColor: AppTheme.errorRed,
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _undoingAdjustmentIds.remove(id));
    }
  }

  Widget _buildDetailList(DailyCashSummary s) {
    if (s.todaysEvents.isEmpty) {
      return _card(
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'No cash movement recorded for this day.',
            style: TextStyle(color: GraphiteTheme.slate, fontSize: 13),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "TODAY'S ENTRIES",
            style: GraphiteTheme.metricLabel,
          ),
          const SizedBox(height: 4),
          ...s.todaysEvents.map((e) {
            // Adjustments carry a signed amount: direction comes from
            // the sign, and the row shows the absolute value.
            final isIn = e.kind == CashFlowKind.adjustment
                ? e.amount >= 0
                : e.kind.isIn;
            final shownAmount = e.kind == CashFlowKind.adjustment
                ? e.amount.abs()
                : e.amount;
            final detail = e.detail;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(
                children: [
                  Icon(
                    isIn
                        ? CupertinoIcons.arrow_down_left
                        : CupertinoIcons.arrow_up_right,
                    size: 16,
                    color: isIn
                        ? AppTheme.successGreen
                        : GraphiteTheme.redAccent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          e.label,
                          style: const TextStyle(
                            color: GraphiteTheme.platinumLight,
                            fontWeight: FontWeight.w600,
                            fontSize: 13.5,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${_kindLabel(e.kind)}${detail != null && detail.isNotEmpty ? ' · $detail' : ''}',
                          style: const TextStyle(
                            color: GraphiteTheme.slate,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${isIn ? '+' : '−'}${_money(shownAmount)}',
                    style: TextStyle(
                      color: isIn
                          ? AppTheme.successGreen
                          : GraphiteTheme.redAccent,
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  String _kindLabel(CashFlowKind kind) {
    switch (kind) {
      case CashFlowKind.cashSale:
        return 'Cash sale';
      case CashFlowKind.khataReceived:
        return 'Wasool';
      case CashFlowKind.khataLoan:
        return 'Udhaar';
      case CashFlowKind.vendorPayment:
        return 'Vendor payment';
      case CashFlowKind.expense:
        return 'Expense';
      case CashFlowKind.adjustment:
        return 'Correction';
      // Online kinds never reach this drawer list (it renders cash
      // events only), but the switch must stay exhaustive.
      case CashFlowKind.onlineSale:
        return 'Online sale';
      case CashFlowKind.onlineKhataReceived:
        return 'Wasool (online)';
      case CashFlowKind.onlineKhataLoan:
        return 'Udhaar (online)';
      case CashFlowKind.onlineVendorPayment:
        return 'Vendor payment (online)';
      case CashFlowKind.onlineExpense:
        return 'Expense (online)';
    }
  }

  /// Previous-month summary card, shown above the current month's
  /// view while the selected day is in the current month. Tapping it
  /// jumps to the previous month's last day, so the day arrows walk
  /// back through that month's daily breakdown. Hidden when the
  /// previous month has no drawer activity.
  Widget _buildPreviousMonthCard() {
    final now = DateTime.now();
    final inCurrentMonth =
        _selectedDate.year == now.year && _selectedDate.month == now.month;
    if (!inCurrentMonth) return const SizedBox.shrink();
    return StreamBuilder<MonthCashSummary?>(
      stream: _prevMonthStream,
      builder: (context, snap) {
        final m = snap.data;
        if (snap.hasError || !snap.hasData || m == null) {
          return const SizedBox.shrink();
        }
        final label = DateFormat('MMMM yyyy').format(m.month);
        final counted = m.countedClosing;
        final difference = m.countedDifference;
        return Column(
          children: [
            GestureDetector(
              onTap: () => _setDate(DateTime(now.year, now.month, 0)),
              child: _card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'PREVIOUS MONTH · ${label.toUpperCase()}',
                            style: GraphiteTheme.metricLabel,
                          ),
                        ),
                        const Icon(
                          CupertinoIcons.chevron_right,
                          size: 14,
                          color: GraphiteTheme.slate,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _flowRow('Cash in', m.cashIn),
                    _flowRow('Cash out', m.cashOut, out: true),
                    _flowRow('Net', m.net, bold: true, signed: true),
                    const Divider(color: GraphiteTheme.cardBorder),
                    _flowRow(
                      'Final expected closing',
                      m.expectedClosing,
                      bold: true,
                      neutral: true,
                    ),
                    if (counted != null && difference != null) ...[
                      _flowRow(
                        'Last counted closing',
                        counted,
                        neutral: true,
                      ),
                      _flowRow(
                        'Difference',
                        difference,
                        subtitle: difference.abs() < 0.5
                            ? 'Drawer matches the count'
                            : 'Final closing differs from the count',
                        signed: true,
                        goodWhenZero: true,
                      ),
                    ],
                    const SizedBox(height: 4),
                    const Text(
                      'Tap to view its days.',
                      style: TextStyle(
                        color: GraphiteTheme.slate,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppTheme.spacingM),
          ],
        );
      },
    );
  }


  /// Pool transfer / owner draw: moves money between the Cash and
  /// Online pools, or out of one pool to the owner. The movement
  /// lands on the selected day, carries forward into every later
  /// day's pool balances, and NEVER changes the day's Total Sale.
  Future<void> _showMovementDialog() async {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    var kind = CashMovementKind.deposit;
    var sourcePool = 'cash';
    // v2.7.96: the cash source for movements that take cash out of
    // the drawer — deposits and cash owner draws. A withdrawal brings
    // cash IN and an online draw touches no cash, so neither asks.
    var cashSource = CashSource.today;
    // v2.7.154: the movement id, minted once per sheet on the first
    // save tap and reused by every later tap. This method's frame lives
    // until the sheet closes, so the id survives any rebuild (keyboard
    // open/close, cash-source picks) — a retry after a stalled write
    // reuses it and can never record the movement twice.
    String? movementId;
    bool asksCashSource() =>
        kind == CashMovementKind.deposit ||
        (kind == CashMovementKind.ownerDraw && sourcePool == 'cash');

    String effectText(double amount) {
      final money = _money(amount);
      switch (kind) {
        case CashMovementKind.deposit:
          return 'Move $money from the Cash Pool to the Online Pool.';
        case CashMovementKind.withdrawal:
          return 'Move $money from the Online Pool to the Cash Pool.';
        case CashMovementKind.ownerDraw:
          return sourcePool == 'online'
              ? 'Take $money out of the Online Pool (owner draw).'
              : 'Take $money out of the Cash Pool (owner draw).';
      }
    }

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            top: 20,
            left: 20,
            right: 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Expanded (v2.7.203): a long weekday name made
                    // this title overflow the sheet beside the
                    // close button.
                    Expanded(
                      child: Text(
                        'Pool transfer · ${_dateLabel(_selectedDate)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GraphiteTheme.bodyStrong.copyWith(fontSize: 16),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(CupertinoIcons.xmark_circle,
                          color: GraphiteTheme.slate),
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text(
                  'Move money between the cash drawer and online accounts, or take an owner draw. The movement applies to this day, carries forward into later days\' pool balances, and never changes the day\'s Total Sale.',
                  style: TextStyle(color: GraphiteTheme.slate, fontSize: 12.5),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Cash → Online deposit'),
                      selected: kind == CashMovementKind.deposit,
                      selectedColor:
                          AppTheme.primaryCyan.withValues(alpha: 0.3),
                      onSelected: (_) =>
                          setSheetState(() => kind = CashMovementKind.deposit),
                    ),
                    ChoiceChip(
                      label: const Text('Online → Cash withdrawal'),
                      selected: kind == CashMovementKind.withdrawal,
                      selectedColor:
                          AppTheme.primaryCyan.withValues(alpha: 0.3),
                      onSelected: (_) => setSheetState(
                          () => kind = CashMovementKind.withdrawal),
                    ),
                    ChoiceChip(
                      label: const Text('Owner draw'),
                      selected: kind == CashMovementKind.ownerDraw,
                      selectedColor:
                          GraphiteTheme.errorRed.withValues(alpha: 0.3),
                      onSelected: (_) => setSheetState(
                          () => kind = CashMovementKind.ownerDraw),
                    ),
                  ],
                ),
                if (kind == CashMovementKind.ownerDraw) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      ChoiceChip(
                        label: const Text('From cash'),
                        selected: sourcePool == 'cash',
                        selectedColor:
                            AppTheme.successGreen.withValues(alpha: 0.3),
                        onSelected: (_) =>
                            setSheetState(() => sourcePool = 'cash'),
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('From online'),
                        selected: sourcePool == 'online',
                        selectedColor:
                            AppTheme.successGreen.withValues(alpha: 0.3),
                        onSelected: (_) =>
                            setSheetState(() => sourcePool = 'online'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Amount (Rs.)',
                    prefixIcon: Icon(CupertinoIcons.money_dollar),
                  ),
                ),
                // v2.7.96: deposits and cash owner draws ask which cash
                // they came out of — today's cash or yesterday's (saved)
                // cash. Recorded with the movement; the pool booking is
                // unchanged either way.
                if (asksCashSource())
                  CashSourceSelector(
                    value: cashSource,
                    onChanged: (source) =>
                        setSheetState(() => cashSource = source),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: noteCtrl,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Note (e.g. bank deposit, owner draw)',
                    prefixIcon: Icon(CupertinoIcons.pencil),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryCyan,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () async {
                      final amount =
                          double.tryParse(amountCtrl.text.trim()) ?? 0;
                      if (amount <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Enter an amount greater than zero.'),
                            backgroundColor: AppTheme.errorRed,
                          ),
                        );
                        return;
                      }
                      final note = noteCtrl.text.trim();
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dialogCtx) => AlertDialog(
                          backgroundColor: AppTheme.surfaceDark,
                          title: const Text('Save this movement?'),
                          content: Text(
                            '${effectText(amount)}\n\n'
                            '${asksCashSource() ? 'Cash source: ${cashSource == CashSource.saved ? "Yesterday\'s (saved) cash" : "Today\'s cash"}\n\n' : ''}'
                            'Date: ${_dateLabel(_selectedDate)}'
                            '${note.isNotEmpty ? '\nNote: $note' : ''}\n\n'
                            'Total Sale is not changed by a transfer or an owner draw.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogCtx, false),
                              child: const Text('Go back'),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryCyan,
                                foregroundColor: Colors.black,
                              ),
                              onPressed: () =>
                                  Navigator.pop(dialogCtx, true),
                              child: const Text('Save movement'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true) return;
                      movementId ??= DateTime.now()
                          .millisecondsSinceEpoch
                          .toString();
                      // One attempt closure so the snackbar Retry
                      // re-runs the same save with the same movement
                      // id — a retry can never record it twice.
                      Future<void> attempt() => context
                          .read<FirebaseService>()
                          .addCashMovement(
                            day: _selectedDate,
                            kind: kind,
                            sourcePool: sourcePool,
                            amount: amount,
                            note: note,
                            // v2.7.96: recorded, display only — the
                            // pool booking is unchanged either way.
                            cashSource: asksCashSource()
                                ? cashSource.name
                                : null,
                            movementId: movementId,
                          );
                      try {
                        await attempt();
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } on CashMovementWritePendingException catch (e) {
                        // Pending, not failure (v2.7.183): the movement
                        // is durably queued and sends itself when back
                        // online. Amber, never red.
                        if (ctx.mounted) Navigator.pop(ctx, true);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(e.message),
                            backgroundColor: AppTheme.warningOrange,
                            duration: const Duration(seconds: 10),
                            action: SnackBarAction(
                              label: 'Retry',
                              textColor: Colors.white,
                              onPressed: () {
                                unawaited(attempt());
                              },
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Could not save the movement: $e. If the database rules have not been deployed yet, deploy database.rules.json first.',
                            ),
                            backgroundColor: AppTheme.errorRed,
                            duration: const Duration(seconds: 6),
                          ),
                        );
                      }
                    },
                    child: const Text(
                      'Save movement',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pool movement saved.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
  }

  /// Manual correction: trues the computed cash up when the
  /// counted cash does not match the computed cash — e.g. float from
  /// before records began, or cash taken home. The correction lands
  /// on the selected day and flows through the opening chain like any
  /// other movement. The target picker (v2.7.200) chooses which cash
  /// the correction belongs to: today's drawer (the old behaviour)
  /// or yesterday's saved cash (the pile) — the money the user asked
  /// about on 2026-12-13, when a Rs. 1,200 correction "using
  /// previous money" could only land in the drawer.
  Future<void> _showAdjustDialog() async {
    final amountCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    var added = true;
    var targetSaved = false;
    // Minted once per sheet, reused on every retry: a retry after an
    // unconfirmed write writes the same node and can never
    // double-add the correction.
    String? adjustmentId;
    // The bucket of the correction that was saved, for the snackbar.
    CorrectionBucket? savedBucket;

    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            top: 20,
            left: 20,
            right: 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Expanded (v2.7.203): "Adjust yesterday's
                    // saved cash · Wednesday, …" overflowed the
                    // sheet beside the close button.
                    Expanded(
                      child: Text(
                        'Adjust ${targetSaved ? "yesterday's saved cash" : 'drawer cash'} · ${_dateLabel(_selectedDate)}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: GraphiteTheme.bodyStrong.copyWith(fontSize: 16),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(CupertinoIcons.xmark_circle,
                          color: GraphiteTheme.slate),
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  targetSaved
                      ? 'Use this when the counted previous saved cash does not match the books — e.g. float from before records began. It moves the pile, never today\'s drawer, and never today\'s sale. The correction applies to this day and carries forward into every later day.'
                      : 'Use this when the counted drawer does not match the computed cash — e.g. float from before records began, or cash taken home. The correction applies to this day and carries forward into every later day.',
                  style:
                      const TextStyle(color: GraphiteTheme.slate, fontSize: 12.5),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Where does the cash belong?',
                  style: TextStyle(color: GraphiteTheme.slate, fontSize: 12.5),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Drawer'),
                      selected: !targetSaved,
                      selectedColor:
                          AppTheme.primaryCyan.withValues(alpha: 0.3),
                      onSelected: (_) =>
                          setSheetState(() => targetSaved = false),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text("Yesterday's saved cash"),
                      selected: targetSaved,
                      selectedColor:
                          AppTheme.primaryCyan.withValues(alpha: 0.3),
                      onSelected: (_) =>
                          setSheetState(() => targetSaved = true),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Cash added'),
                      selected: added,
                      selectedColor:
                          AppTheme.successGreen.withValues(alpha: 0.3),
                      onSelected: (_) => setSheetState(() => added = true),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Cash removed'),
                      selected: !added,
                      selectedColor:
                          GraphiteTheme.errorRed.withValues(alpha: 0.3),
                      onSelected: (_) => setSheetState(() => added = false),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amountCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Amount (Rs.)',
                    prefixIcon: Icon(CupertinoIcons.money_dollar),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Reason (e.g. opening float, cash taken home)',
                    prefixIcon: Icon(CupertinoIcons.pencil),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryCyan,
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () async {
                      final amount =
                          double.tryParse(amountCtrl.text.trim()) ?? 0;
                      if (amount <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Enter an amount greater than zero.'),
                            backgroundColor: AppTheme.errorRed,
                          ),
                        );
                        return;
                      }
                      final bucket = targetSaved
                          ? CorrectionBucket.saved
                          : CorrectionBucket.drawer;
                      final reason = reasonCtrl.text.trim().isEmpty
                          ? (targetSaved
                              ? 'Saved cash correction'
                              : 'Drawer correction')
                          : reasonCtrl.text.trim();
                      // Corrections carry forward into every later day,
                      // so confirm before writing one. The confirm
                      // names the target bucket (v2.7.200).
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dialogCtx) => AlertDialog(
                          backgroundColor: AppTheme.surfaceDark,
                          title: const Text('Save this correction?'),
                          content: Text(
                            correctionConfirmText(
                              added: added,
                              amountText: _money(amount),
                              bucket: bucket,
                              dayLabel: _dateLabel(_selectedDate),
                              reason: reason,
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () =>
                                  Navigator.pop(dialogCtx, false),
                              child: const Text('Go back'),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryCyan,
                                foregroundColor: Colors.black,
                              ),
                              onPressed: () =>
                                  Navigator.pop(dialogCtx, true),
                              child: const Text('Save correction'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed != true) return;
                      adjustmentId ??= context
                          .read<FirebaseService>()
                          .mintDailyCashAdjustmentId();
                      try {
                        await context
                            .read<FirebaseService>()
                            .addDailyCashAdjustment(
                              day: _selectedDate,
                              amount: added ? amount : -amount,
                              reason: reason,
                              bucket: bucket,
                              adjustmentId: adjustmentId,
                            );
                        savedBucket = bucket;
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Could not save the correction: $e. If the database rules have not been deployed yet, deploy database.rules.json first.',
                            ),
                            backgroundColor: AppTheme.errorRed,
                            duration: const Duration(seconds: 6),
                          ),
                        );
                      }
                    },
                    child: const Text(
                      'Save correction',
                      style:
                          TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(savedBucket == CorrectionBucket.saved
              ? "Yesterday's saved cash correction saved."
              : 'Drawer correction saved.'),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
  }

  Widget _card({required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(AppTheme.spacingM),
      decoration: BoxDecoration(
        color: AppTheme.surfaceDark,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: GraphiteTheme.cardBorder),
      ),
      child: child,
    );
  }

  Widget _flowRow(
    String label,
    double amount, {
    int? count,
    String? countLabel,
    String? subtitle,
    bool out = false,
    bool bold = false,
    bool neutral = false,
    bool signed = false,
    bool goodWhenZero = false,
    // Pending-inclusive figure (v2.7.183): the amount already counts
    // pending entries — the amber tag says so until they land.
    bool pending = false,
  }) {
    final Color amountColor;
    if (neutral) {
      amountColor = GraphiteTheme.platinumLight;
    } else if (goodWhenZero) {
      amountColor = amount.abs() < 0.5
          ? AppTheme.successGreen
          : GraphiteTheme.redAccent;
    } else {
      amountColor = out ? GraphiteTheme.redAccent : AppTheme.successGreen;
    }
    final prefix = amount == 0
        ? ''
        : signed
            ? (amount > 0
                ? '+'
                : '−')
            : out
                ? '−'
                : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: GraphiteTheme.platinumLight,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 12,
                    ),
                  )
                else if (count != null)
                  Text(
                    '$count $countLabel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    '$prefix${_money(amount.abs())}',
                    maxLines: 1,
                    style: TextStyle(
                      color: amountColor,
                      fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
                      fontSize: 14.5,
                    ),
                  ),
                ),
                if (pending)
                  const Text(
                    'Pending',
                    style: TextStyle(
                      color: AppTheme.warningOrange,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Confirm screen for undoing one drawer correction (v2.7.68). States the
/// exact opposite effect before anything is written: the direction and
/// amount of the new correction, its reason, that the original stays in
/// history, and the closing balance for the day before and after the undo.
/// Kept as a standalone widget so tests can pump it without the screen's
/// Firebase stream.
class UndoCorrectionConfirmDialog extends StatelessWidget {
  final UndoDrawerCorrection undo;
  final double currentClosingBalance;

  const UndoCorrectionConfirmDialog({
    super.key,
    required this.undo,
    required this.currentClosingBalance,
  });

  @override
  Widget build(BuildContext context) {
    final adds = undo.amount >= 0;
    final money = (double v) =>
        AppDateUtils.formatCurrency(v, symbol: 'Rs.');
    final after = currentClosingBalance + undo.amount;
    return AlertDialog(
      backgroundColor: AppTheme.surfaceDark,
      title: const Text('Undo this correction?'),
      content: Text(
        'This posts the opposite correction: '
        '${adds ? 'Cash added' : 'Cash removed'} '
        '${money(undo.amount.abs())} ${adds ? 'to' : 'from'} '
        '${correctionBucketSentence(undo.bucket)} on '
        '${DateFormat('EEEE, d MMM yyyy').format(undo.day)}.\n\n'
        'Reason: ${undo.reason}\n\n'
        'The original stays in history.\n\n'
        'Closing balance for this day: '
        '${money(currentClosingBalance)} → ${money(after)}.\n\n'
        'The undo applies to this day and carries forward into every '
        'later day, like the original.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Go back'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppTheme.primaryCyan,
            foregroundColor: Colors.black,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Post undo'),
        ),
      ],
    );
  }
}
