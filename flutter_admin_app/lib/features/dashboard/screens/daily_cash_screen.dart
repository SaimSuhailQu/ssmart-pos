import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/drive_backup.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/loading_indicator.dart';

/// Daily Cash (drawer) page.
///
/// Everything is computed live from the records the shop already writes:
/// cash sales, khata Wasool (in) and Udhaar (out), vendor cash payments
/// and expenses. Card / online / Khata-credit sales never touch the drawer.
/// Opening cash is yesterday's closing cash, so a vendor payment made
/// today automatically reduces tomorrow's cash.
class DailyCashScreen extends StatefulWidget {
  const DailyCashScreen({super.key});

  @override
  State<DailyCashScreen> createState() => _DailyCashScreenState();
}

class _DailyCashScreenState extends State<DailyCashScreen> {
  DateTime _selectedDate = DateTime.now();
  late Stream<DailyCashSummary> _stream;

  /// The fresh-start marker, if one exists. Tracked separately from the
  /// summary stream so the Start fresh / Remove buttons stay correct
  /// whatever day is selected.
  DailyCashReset? _reset;
  StreamSubscription<DailyCashReset?>? _resetSub;

  @override
  void initState() {
    super.initState();
    _stream = _cashStream();
    _resetSub = context.read<FirebaseService>().getDailyCashResetStream().listen(
      (r) {
        if (mounted) setState(() => _reset = r);
      },
      onError: (_) {
        if (mounted) setState(() => _reset = null);
      },
    );
  }

  @override
  void dispose() {
    _resetSub?.cancel();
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
          if (snap.connectionState == ConnectionState.waiting &&
              !snap.hasData) {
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

    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppTheme.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildDateRow(),
          const SizedBox(height: AppTheme.spacingM),
          // Fresh-start banner: the running total was restarted from
          // 1 Dec 2026. History is kept — only the chain restarts.
          if (_reset != null && s.resetApplied) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppTheme.spacingM,
                vertical: 12,
              ),
              decoration: BoxDecoration(
                color: AppTheme.successGreen.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: AppTheme.successGreen.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    CupertinoIcons.arrow_counterclockwise,
                    color: AppTheme.successGreen,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Fresh start from ${DateFormat('d MMM yyyy').format(dailyCashResetDay)} — earlier history is kept, the running total restarted at Rs. 0. Balance zeroed at reset time: ${_money(_reset!.previousBalance)}.',
                      style: const TextStyle(
                        color: GraphiteTheme.platinumLight,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.spacingM),
          ],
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
                  '${s.net >= 0 ? '+' : '−'}${_money(s.net.abs())}',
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
              subtitle: s.resetApplied
                  ? 'Fresh start — total restarted ${DateFormat('d MMM yyyy').format(dailyCashResetDay)}'
                  : s.hasHistory
                      ? "Yesterday's closing cash"
                      : 'Start of recorded history',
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
                _flowRow('Total in', s.totalIn, bold: true),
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
                  s.khataLoans,
                  count: s.khataLoanCount,
                  countLabel: 'entries',
                  out: true,
                ),
                _flowRow(
                  'Vendor payments (cash)',
                  s.vendorPayments,
                  count: s.vendorPaymentCount,
                  countLabel: 'payments',
                  out: true,
                ),
                _flowRow(
                  'Expenses (Kharcha)',
                  s.expenses,
                  count: s.expenseCount,
                  countLabel: 'entries',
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
                const Divider(color: GraphiteTheme.cardBorder),
                _flowRow('Total out', s.totalOut, bold: true, out: true),
              ],
            ),
          ),
          if (s.countedClosing != null) ...[
            const SizedBox(height: AppTheme.spacingM),
            _buildCountedCard(s),
          ],
          const SizedBox(height: AppTheme.spacingM),
          _buildDetailList(s),
          const SizedBox(height: AppTheme.spacingM),
          _buildResetButton(),
          const SizedBox(height: AppTheme.spacingM),
          const Text(
            'Picked up automatically: cash sales, khata Wasool and Udhaar, '
            'vendor cash payments and expenses. Card, JazzCash, EasyPaisa, '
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

  Widget _buildCountedCard(DailyCashSummary s) {
    final counted = s.countedClosing!;
    final diff = s.countedDifference!;
    final matches = diff.abs() < 0.5;
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'COUNTED CLOSING (DAILY CLOSING RECORD)',
            style: GraphiteTheme.metricLabel,
          ),
          const SizedBox(height: 8),
          _flowRow('Counted cash', counted, neutral: true),
          _flowRow(
            'Difference',
            diff,
            subtitle: matches
                ? 'Drawer matches the count'
                : 'Computed closing differs from the count',
            signed: true,
            goodWhenZero: true,
          ),
        ],
      ),
    );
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
                          '${_kindLabel(e.kind)}${e.detail != null && e.detail!.isNotEmpty ? ' · ${e.detail}' : ''}',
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
    }
  }

  /// Fresh-start entry: creates the reset marker while none exists,
  /// offers to remove it while one does. Nothing here deletes data.
  Widget _buildResetButton() {
    if (_reset == null) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: OutlinedButton.icon(
          icon: const Icon(CupertinoIcons.arrow_counterclockwise, size: 18),
          label: Text(
            'Start fresh from ${DateFormat('d MMM yyyy').format(dailyCashResetDay)}',
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: GraphiteTheme.platinumLight,
            side: BorderSide(
              color: GraphiteTheme.platinum.withValues(alpha: 0.5),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: _showFreshStartSheet,
        ),
      );
    }
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: OutlinedButton.icon(
        icon: const Icon(CupertinoIcons.trash, size: 18),
        label: const Text('Remove fresh start — restore old balance'),
        style: OutlinedButton.styleFrom(
          foregroundColor: GraphiteTheme.redAccent,
          side: BorderSide(
            color: GraphiteTheme.redAccent.withValues(alpha: 0.5),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        onPressed: _showRemoveResetSheet,
      ),
    );
  }

  String _resetWriteError(Object e) {
    final msg = e.toString();
    if (msg.toLowerCase().contains('permission')) {
      return '$msg Deploy database.rules.json (with the daily_cash_reset line) and try again.';
    }
    return msg;
  }

  /// Fresh-start confirm sheet: shows the live balance being zeroed,
  /// the last Drive backup with a one-tap backup action, and a
  /// two-tap confirm. The marker write is the only write; all
  /// history stays in the database.
  Future<void> _showFreshStartSheet() async {
    final firebaseService = context.read<FirebaseService>();
    final uid = context.read<AuthService>().currentUser?.uid;
    // One stable stream: while no reset exists, the 1 Dec opening IS
    // the accumulated running balance.
    final balanceStream =
        firebaseService.getDailyCashStream(dailyCashResetDay);
    var armed = false;
    var saving = false;
    var backingUp = false;
    var backupDone = false;
    String? error;
    String? backupError;
    var backupFuture = DriveBackupStatus.load();
    double? balance;

    final done = await showModalBottomSheet<bool>(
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
                    Text(
                      'Start fresh from ${DateFormat('d MMM yyyy').format(dailyCashResetDay)}',
                      style: GraphiteTheme.bodyStrong.copyWith(fontSize: 16),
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
                  'The running total restarts at Rs. 0 from 1 Dec 2026. '
                  'Earlier days keep their original numbers and every '
                  'record stays in the database — only the chain '
                  'restarts. Removing the fresh start later restores '
                  'the old total exactly.',
                  style: TextStyle(color: GraphiteTheme.slate, fontSize: 12.5),
                ),
                const SizedBox(height: 16),
                StreamBuilder<DailyCashSummary>(
                  stream: balanceStream,
                  builder: (ctx, snap) {
                    if (snap.hasError) {
                      balance = null;
                      return const Text(
                        'Could not count the running balance. Check the connection and try again.',
                        style: TextStyle(
                          color: GraphiteTheme.errorRed,
                          fontSize: 14,
                        ),
                      );
                    }
                    if (!snap.hasData) {
                      balance = null;
                      return const Text(
                        'Counting the running balance…',
                        style: TextStyle(
                          color: GraphiteTheme.slate,
                          fontSize: 14,
                        ),
                      );
                    }
                    balance = snap.data!.openingCash;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'RUNNING BALANCE TO BE ZEROED',
                          style: GraphiteTheme.metricLabel,
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            _money(balance!),
                            style: GraphiteTheme.metricValue.copyWith(
                              fontSize: 30,
                              color: balance! < 0
                                  ? GraphiteTheme.redAccent
                                  : GraphiteTheme.platinumLight,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),
                FutureBuilder<DriveBackupStatus>(
                  future: backupFuture,
                  builder: (ctx, snap) {
                    final status = snap.data;
                    final last = status?.lastSuccess;
                    final label = last == null
                        ? 'No Drive backup recorded yet'
                        : 'Last Drive backup: ${DateFormat('EEE, d MMM · HH:mm').format(last)}';
                    return Row(
                      children: [
                        Expanded(
                          child: Text(
                            backupDone
                                ? 'Backup done just now.'
                                : label,
                            style: const TextStyle(
                              color: GraphiteTheme.slate,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: backingUp
                              ? null
                              : () async {
                                  setSheetState(() {
                                    backingUp = true;
                                    backupError = null;
                                  });
                                  try {
                                    await DriveBackupService.backupNow(
                                      firebaseService,
                                    );
                                    if (!ctx.mounted) return;
                                    setSheetState(() {
                                      backingUp = false;
                                      backupDone = true;
                                      backupFuture =
                                          DriveBackupStatus.load();
                                    });
                                  } catch (e) {
                                    if (!ctx.mounted) return;
                                    setSheetState(() {
                                      backingUp = false;
                                      backupError = e.toString();
                                    });
                                  }
                                },
                          child: Text(
                            backingUp ? 'Backing up…' : 'Back up now',
                          ),
                        ),
                      ],
                    );
                  },
                ),
                if (backupError != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    backupError!,
                    style: const TextStyle(
                      color: GraphiteTheme.errorRed,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    error!,
                    style: const TextStyle(
                      color: GraphiteTheme.errorRed,
                      fontSize: 12.5,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: armed
                          ? GraphiteTheme.errorRed
                          : AppTheme.primaryCyan,
                      foregroundColor:
                          armed ? Colors.white : Colors.black,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: (saving || balance == null)
                        ? null
                        : () async {
                            if (!armed) {
                              setSheetState(() => armed = true);
                              return;
                            }
                            setSheetState(() {
                              saving = true;
                              error = null;
                            });
                            try {
                              await firebaseService.setDailyCashReset(
                                effectiveDate: dailyCashResetDay,
                                previousBalance: balance!,
                                createdBy: uid,
                              );
                              if (ctx.mounted) Navigator.pop(ctx, true);
                            } catch (e) {
                              if (!ctx.mounted) return;
                              setSheetState(() {
                                saving = false;
                                armed = false;
                                error = _resetWriteError(e);
                              });
                            }
                          },
                    child: Text(
                      saving
                          ? 'Saving…'
                          : armed
                              ? 'Tap again to confirm — zero the running total'
                              : 'Start fresh',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (done == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Fresh start set from ${DateFormat('d MMM yyyy').format(dailyCashResetDay)}. The running total restarts at Rs. 0.',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
  }

  /// Remove-reset confirm sheet: restores the old computation. The
  /// marker is deleted; no record is touched.
  Future<void> _showRemoveResetSheet() async {
    final reset = _reset;
    if (reset == null) return;
    final firebaseService = context.read<FirebaseService>();
    var armed = false;
    var saving = false;
    String? error;

    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Remove fresh start',
                    style: GraphiteTheme.bodyStrong.copyWith(fontSize: 16),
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
                'The running total returns to its pre-December value '
                '(balance zeroed at reset time: ${_money(reset.previousBalance)}, '
                'plus any late November entries). Nothing is deleted — '
                'removing the marker restores the old computation.',
                style: const TextStyle(
                  color: GraphiteTheme.slate,
                  fontSize: 12.5,
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error!,
                  style: const TextStyle(
                    color: GraphiteTheme.errorRed,
                    fontSize: 12.5,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: GraphiteTheme.errorRed,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: saving
                      ? null
                      : () async {
                          if (!armed) {
                            setSheetState(() => armed = true);
                            return;
                          }
                          setSheetState(() {
                            saving = true;
                            error = null;
                          });
                          try {
                            await firebaseService.removeDailyCashReset();
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (e) {
                            if (!ctx.mounted) return;
                            setSheetState(() {
                              saving = false;
                              armed = false;
                              error = _resetWriteError(e);
                            });
                          }
                        },
                  child: Text(
                    saving
                        ? 'Removing…'
                        : armed
                            ? 'Tap again to confirm removal'
                            : 'Remove fresh start',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (done == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Fresh start removed. The old running total is back.',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
  }

  /// Manual drawer correction: trues the computed cash up when the
  /// drawer held float before records began, or cash was taken home
  /// unrecorded. The correction lands on the selected day and flows
  /// through the opening chain like any other movement.
  Future<void> _showAdjustDialog() async {
    final amountCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    var added = true;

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
                    Text(
                      'Adjust drawer cash · ${_dateLabel(_selectedDate)}',
                      style: GraphiteTheme.bodyStrong.copyWith(fontSize: 16),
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
                  'Use this when the counted drawer does not match the computed cash — e.g. float from before records began, or cash taken home. The correction applies to this day and carries forward into every later day.',
                  style: TextStyle(color: GraphiteTheme.slate, fontSize: 12.5),
                ),
                const SizedBox(height: 16),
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
                      final reason = reasonCtrl.text.trim().isEmpty
                          ? 'Drawer correction'
                          : reasonCtrl.text.trim();
                      try {
                        await context
                            .read<FirebaseService>()
                            .addDailyCashAdjustment(
                              day: _selectedDate,
                              amount: added ? amount : -amount,
                              reason: reason,
                            );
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
        const SnackBar(
          content: Text('Drawer correction saved.'),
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
            child: FittedBox(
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
          ),
        ],
      ),
    );
  }
}
