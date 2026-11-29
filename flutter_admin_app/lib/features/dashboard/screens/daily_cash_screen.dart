import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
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

  @override
  void initState() {
    super.initState();
    _stream = _cashStream();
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
          // Closing hero.
          _card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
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
              subtitle: s.hasHistory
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
                const Text(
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
                const Text(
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
          const Text(
            'Picked up automatically: cash sales, khata Wasool and Udhaar, '
            'vendor cash payments and expenses. Card, JazzCash, EasyPaisa, '
            'bank-transfer and Khata-credit sales never touch the drawer.',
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
          const Text(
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
          const Text(
            "TODAY'S ENTRIES",
            style: GraphiteTheme.metricLabel,
          ),
          const SizedBox(height: 4),
          ...s.todaysEvents.map((e) {
            final isIn = e.kind.isIn;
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
                    '${isIn ? '+' : '−'}${_money(e.amount)}',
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
                  style: TextStyle(
                    color: GraphiteTheme.platinumLight,
                    fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 12,
                    ),
                  )
                else if (count != null)
                  Text(
                    '$count $countLabel',
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            '$prefix${_money(amount.abs())}',
            style: TextStyle(
              color: amountColor,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
              fontSize: 14.5,
            ),
          ),
        ],
      ),
    );
  }
}
