import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/pending_write_dialog.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/error_widget.dart';
import 'package:ssmart_pos_admin/widgets/loading_indicator.dart';
import 'package:ssmart_pos_admin/widgets/manual_closing_dialog.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

/// Dedicated screen displaying only Daily Closing records for any date
class DailyClosingsScreen extends StatefulWidget {
  const DailyClosingsScreen({super.key});

  @override
  State<DailyClosingsScreen> createState() => _DailyClosingsScreenState();
}

/// The selected-day summary card's header (v2.7.54): the date owns
/// its own full-width line and the actions own theirs, so the date
/// can never clip to "Closing Sale: 202..." — the v2.7.53 layout
/// squeezed the title between the icon and the trash + Edit buttons.
/// The title names a closing record for a date, never a money
/// figure: "Closing — 4 Dec 2026". A standalone widget so the
/// no-ellipsis guarantee is widget-testable without Firebase.
class SelectedClosingHeader extends StatelessWidget {
  final DateTime date;
  final int entryCount;
  final bool hasClosing;
  final VoidCallback? onDelete;
  final VoidCallback onEdit;

  const SelectedClosingHeader({
    super.key,
    required this.date,
    required this.entryCount,
    required this.hasClosing,
    required this.onDelete,
    required this.onEdit,
  });

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// "Closing — 4 Dec 2026": a record for a date, never a figure.
  String get dateLabel =>
      'Closing — ${date.day} ${_months[date.month - 1]} ${date.year}';

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppTheme.successGreen.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                CupertinoIcons.sparkles,
                color: AppTheme.successGreen,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    dateLabel,
                    // No ellipsis, ever: the line wraps instead of
                    // clipping the date mid-number.
                    maxLines: 2,
                    style: const TextStyle(
                      color: AppTheme.successGreen,
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    hasClosing
                        ? entryCount == 1
                            ? '1 Closing Entry Recorded'
                            : '$entryCount Closing Entries Recorded'
                        : 'No Closing Logged Yet',
                    style: const TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (onDelete != null) ...[
              IconButton(
                icon: const Icon(
                  CupertinoIcons.trash,
                  color: AppTheme.errorRed,
                  size: 18,
                ),
                tooltip: 'Delete Closing Record',
                onPressed: onDelete,
              ),
              const SizedBox(width: 4),
            ],
            OutlinedButton.icon(
              onPressed: onEdit,
              icon: Icon(
                hasClosing ? CupertinoIcons.pencil : CupertinoIcons.plus,
                size: 13,
                color: AppTheme.successGreen,
              ),
              label: Text(
                hasClosing ? 'Edit' : 'Add Closing',
                style: const TextStyle(
                  color: AppTheme.successGreen,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppTheme.successGreen),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// One till-check line for the closing card: the counted take against
/// today's expected till, from the ONE day model. Cash compares
/// against bills + wasool − today's drawer payouts; online compares
/// against the GROSS expected inflow (bills + wasool, no outflow
/// subtraction — the take is gross money received).
String tillCheckLine({
  required String channel,
  required double? counted,
  required double expected,
  required double shortage,
}) {
  final c = AppDateUtils.formatCurrency(counted ?? 0);
  final e = AppDateUtils.formatCurrency(expected);
  if (shortage > 0.005) {
    return 'Till check $channel: short '
        '${AppDateUtils.formatCurrency(shortage)} '
        '(counted $c, expected $e)';
  }
  return 'Till check $channel: balanced (counted $c = expected $e)';
}

/// The reconciled Daily Closing summary text (v2.7.54): the unified
/// Total Sale + breakdown from the ONE day model, then the counted
/// closing and the till check, in the same shape as the dashboard
/// Copy Note — the two can never disagree. Pure, so the Dec 4
/// figures are unit-testable without pumping the screen.
String closingSummaryText({
  required DateTime date,
  required DashboardDayTotals totals,
  required double countedCash,
  required double countedOnline,
  String notes = '',
}) {
  final a = totals.accounting;
  final fmt = AppDateUtils.formatCurrency;
  final dateStr = '${date.day}/${date.month}/${date.year}';
  final text = StringBuffer()
    ..writeln('🏪 *SS MART*')
    ..writeln('📅 *DAILY CLOSING SALES NOTE*')
    ..writeln('──────────────────────')
    ..writeln('🗓️ *Date:* $dateStr')
    ..writeln('──────────────────────')
    ..writeln('✨ *TOTAL SALE:* ${fmt(totals.totalSale)}')
    ..writeln(
      '• Recorded POS bills: ${fmt(a.recordedBills)} '
      '(cash ${fmt(a.cashBills)} + online ${fmt(a.onlineBills)} + '
      'udhaar ${fmt(a.udhaarBills)})',
    )
    ..writeln('• Unbilled cash sales (from closing): ${fmt(a.extraCashSales)}')
    ..writeln(
      '• Unbilled online sales (from closing): ${fmt(a.extraOnlineSales)}',
    )
    ..writeln(
      '• of which Udhaar (already included in bills above): '
      '${fmt(totals.saleLinkedUdhaar)}',
    )
    ..writeln('──────────────────────')
    ..writeln('💵 *CASH IN:* ${fmt(totals.totalOffline)} (bills + unbilled)')
    ..writeln('💳 *ONLINE IN:* ${fmt(totals.totalOnline)} (bills + unbilled)')
    ..writeln(
      '💸 *CASH OUT:* ${fmt(a.cashOut)} '
      "(today's drawer ${fmt(a.todayCashOut)} + saved cash ${fmt(a.savedCashOut)})",
    )
    ..writeln('🌐 *ONLINE OUT:* ${fmt(a.onlineOut)}')
    ..writeln('• Total Expenses: ${fmt(totals.expensesTotal)}')
    ..writeln('• Vendor payments: ${fmt(totals.vendorPaymentsTotal)}')
    ..writeln('• Total Udhaar: ${fmt(totals.saleLinkedUdhaar)}')
    ..writeln('──────────────────────')
    ..writeln(
      '🧮 *COUNTED CLOSING:* Cash in Drawer ${fmt(countedCash)} • '
      'Online / Bank ${fmt(countedOnline)} '
      '(total ${fmt(countedCash + countedOnline)})',
    );
  if (totals.usedClosingRecord) {
    text
      ..writeln(
        '• ${tillCheckLine(
          channel: 'cash',
          counted: a.closingCash,
          expected: a.expectedTillCash,
          shortage: a.cashShortage,
        )}',
      )
      ..writeln(
        '• ${tillCheckLine(
          channel: 'online',
          counted: a.closingOnline,
          expected: a.onlineBills + a.khataWasoolOnline,
          shortage: a.onlineShortage,
        )}',
      );
  }
  if (notes.isNotEmpty) text.writeln('📝 *Notes:* $notes');
  text
    ..writeln('──────────────────────')
    ..write('✅ *Generated via SS MART Admin Mobile*');
  return text.toString();
}

class _DailyClosingsScreenState extends State<DailyClosingsScreen> {
  DateTime _selectedDate = DateTime.now();
  String _viewFilter = 'Daily'; // 'Daily', 'This Month', 'All History'
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  /// Created once in initState and reused by the StreamBuilder:
  /// creating it in build() would resubscribe — and replay every
  /// closing record — on every rebuild. Pull-to-refresh swaps in a
  /// fresh instance via setState; never .first-probe the live one.
  late Stream<List<DailyClosingModel>> _closingsStream;

  /// Sales + dashboard inputs for the selected day's unified totals
  /// (the headline reads the ONE day model, never the counted
  /// closing sum alone): one instance each, created once, same
  /// single-subscription reason as the closings stream. The full
  /// sales stream — not the dashboard's windowed one — because the
  /// selected day can be any date in the log.
  late Stream<List<Sale>> _salesStream;
  late Stream<DashboardInputs> _inputsStream;

  @override
  void initState() {
    super.initState();
    _closingsStream =
        context.read<FirebaseService>().getDailyClosingsStream();
    _salesStream = context.read<FirebaseService>().getSalesStream();
    _inputsStream =
        context.read<FirebaseService>().getDashboardInputsStream();
  }

  Future<void> _refreshClosings() async {
    setState(() {
      _closingsStream =
          context.read<FirebaseService>().getDailyClosingsStream();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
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
    if (picked != null) {
      setState(() {
        _selectedDate = picked;
        _viewFilter = 'Daily';
      });
    }
  }

  /// Groups closings by date string (YYYY-MM-DD)
  Map<String, List<DailyClosingModel>> _groupClosingsByDate(List<DailyClosingModel> closings) {
    final Map<String, List<DailyClosingModel>> groups = {};
    for (final c in closings) {
      groups.putIfAbsent(c.date, () => []).add(c);
    }
    return groups;
  }

  Future<void> _confirmDeleteClosing(BuildContext context, FirebaseService firebaseService, DailyClosingModel closing) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Daily Closing?'),
        content: Text(
          'Are you sure you want to delete the daily closing for ${closing.date} (${AppDateUtils.formatCurrency(closing.total)})? This will remove it permanently.',
          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.errorRed,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      try {
        await firebaseService.deleteDailyClosing(closing.id);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('🗑️ Daily closing deleted successfully.'),
              backgroundColor: AppTheme.warningOrange,
            ),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to delete closing: $e'), backgroundColor: AppTheme.errorRed),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Pattern-in-cards toggle rebuilds this screen live.
    PatternInCardsScope.of(context);
    final firebaseService = context.watch<FirebaseService>();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        shape: const Border(
          bottom: BorderSide(color: GraphiteTheme.cardBorder),
        ),
        title: const Text(
          'Daily Closing Sales',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: GraphiteTheme.ink,
          ),
        ),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back, color: GraphiteTheme.platinumLight),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.calendar, color: GraphiteTheme.platinumLight),
            tooltip: 'Pick Date',
            onPressed: _pickDate,
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.add_circled, color: GraphiteTheme.platinumLight),
            tooltip: 'Add Closing for Date',
            onPressed: () => ManualClosingDialog.show(
              context,
              initialDate: _selectedDate,
            ),
          ),
        ],
      ),
      body: StreamBuilder<List<DailyClosingModel>>(
        stream: _closingsStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
            return const AppLoadingIndicator(message: 'Loading closing records...');
          }

          if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
            return AppErrorWidget(
              message: 'Failed to load daily closing records',
              error: snapshot.error.toString(),
            );
          }

          final allClosings = snapshot.data ?? [];

          // Find closings for currently selected date
          final selectedDateKey = '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';

          // Pending outbox (v2.7.183): rebuild when a closing or a
          // counted pile is queued or flushed. Pending closings count
          // in the shown day totals at once, marked Pending — never
          // reported as saved. Server-deduped by closing id, so a
          // closing that landed while its removal was in flight is
          // never counted twice.
          return ValueListenableBuilder<int>(
            valueListenable: firebaseService.outboxVersion,
            builder: (context, _, __) {
              final pendingClosings = <DailyClosingModel>[];
              final pendingClosingItems = <PendingWrite>[];
              final pendingPileItems = <PendingWrite>[];
              for (final p in firebaseService.pendingOutbox) {
                if (p.kind != PendingWriteKind.dailyClosing &&
                    p.kind != PendingWriteKind.countedPile) {
                  continue;
                }
                // No skip for an empty closing id, a missing
                // display row, or an id the server already holds
                // (v2.7.205): a counted pending closing must stay
                // reachable from the banner decision dialog. A
                // landed copy clears on the next flush.
                final closingId = p.payload['closingId']?.toString() ?? '';
                if (p.kind == PendingWriteKind.dailyClosing) {
                  pendingClosings.add(DailyClosingModel.fromJson(
                      closingId.isEmpty ? p.key : closingId,
                      p.displayRowOrFallback()));
                  pendingClosingItems.add(p);
                } else {
                  pendingPileItems.add(p);
                }
              }
              // Pending-inclusive closings for the day totals: the
              // summary card and the history day totals count a
              // pending closing at once, marked Pending.
              final allClosingsShown = [...allClosings, ...pendingClosings];
              final groupedShown = _groupClosingsByDate(allClosingsShown);
              final selectedDayClosings =
                  groupedShown[selectedDateKey] ?? [];
              final pendingClosingsByDate =
                  <String, List<PendingWrite>>{};
              for (final p in pendingClosingItems) {
                final d = p.payload['dateKey']?.toString() ?? '';
                (pendingClosingsByDate[d] ??= []).add(p);
              }
              final pendingPilesByDate = <String, List<PendingWrite>>{};
              for (final p in pendingPileItems) {
                final d = p.payload['dateKey']?.toString() ?? '';
                (pendingPilesByDate[d] ??= []).add(p);
              }
              final selectedPendingClosings =
                  pendingClosingsByDate[selectedDateKey] ?? [];
              final selectedPendingPiles =
                  pendingPilesByDate[selectedDateKey] ?? [];
              return RefreshIndicator(
            onRefresh: _refreshClosings,
            color: GraphiteTheme.platinum,
            backgroundColor: GraphiteTheme.graphiteDeep,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
              // Top Date Control & Selector Strip
              SliverToBoxAdapter(
                child: _buildDateControlHeader(),
              ),

              // Summary Card for Selected Date. The unified day
              // totals arrive on their own streams, nested around
              // ONLY this card: the closing log below stays
              // closings-only and never waits on the sales read.
              // While the totals load, the card shows the counted
              // closing with a loading headline slot — never a
              // counted sum labelled as the day's Total Sale.
              SliverToBoxAdapter(
                child: StreamBuilder<List<Sale>>(
                  stream: _salesStream,
                  builder: (context, salesSnapshot) {
                    if (salesSnapshot.hasError &&
                        !salesSnapshot.hasData) {
                      return _buildSelectedDateSummaryCard(
                        context,
                        firebaseService,
                        selectedDayClosings,
                        null,
                        true,
                        pendingClosingItems: selectedPendingClosings,
                        pendingPileItems: selectedPendingPiles,
                      );
                    }
                    if (!salesSnapshot.hasData) {
                      return _buildSelectedDateSummaryCard(
                        context,
                        firebaseService,
                        selectedDayClosings,
                        null,
                        false,
                        pendingClosingItems: selectedPendingClosings,
                        pendingPileItems: selectedPendingPiles,
                      );
                    }
                    return StreamBuilder<DashboardInputs>(
                      stream: _inputsStream,
                      builder: (context, inputsSnapshot) {
                        if (inputsSnapshot.hasError &&
                            !inputsSnapshot.hasData) {
                          return _buildSelectedDateSummaryCard(
                            context,
                            firebaseService,
                            selectedDayClosings,
                            null,
                            true,
                            pendingClosingItems: selectedPendingClosings,
                            pendingPileItems: selectedPendingPiles,
                          );
                        }
                        if (!inputsSnapshot.hasData) {
                          return _buildSelectedDateSummaryCard(
                            context,
                            firebaseService,
                            selectedDayClosings,
                            null,
                            false,
                            pendingClosingItems: selectedPendingClosings,
                            pendingPileItems: selectedPendingPiles,
                          );
                        }
                        final inputs = inputsSnapshot.data!;
                        final totals = dashboardDayTotals(
                          day: _selectedDate,
                          sales: salesSnapshot.data!,
                          expenses: inputs.expenses,
                          orders: inputs.orders,
                          khata: inputs.khata,
                          closings: allClosingsShown,
                          movements: inputs.movements,
                          adjustments: inputs.adjustments,
                        );
                        // The true closing balance for the drawer/pile
                        // split (v2.7.97): the Daily Cash summary's
                        // balance — opening chain, corrections and
                        // movements folded in. Event labels fall back
                        // to 'Customer <id>' (no customer list here);
                        // the figures never depend on names.
                        final closingCashBalance = summarizeDailyCash(
                          _selectedDate,
                          buildCashFlowEvents(
                            sales: salesSnapshot.data!,
                            expenses: inputs.expenses,
                            orders: inputs.orders,
                            khata: inputs.khata,
                            customerNames: const {},
                            adjustments: inputs.adjustments,
                          ),
                          countedClosingsByDay:
                              countedClosingsByDay(allClosingsShown),
                          onlineEvents: buildOnlineFlowEvents(
                            sales: salesSnapshot.data!,
                            expenses: inputs.expenses,
                            orders: inputs.orders,
                            khata: inputs.khata,
                            customerNames: const {},
                          ),
                          onlineClosingAmountsByDay:
                              onlineClosingAmountsByDay(allClosingsShown),
                          closingRecordsByDay:
                              latestClosingsByDay(allClosingsShown),
                          movements: inputs.movements,
                        ).closingCashBalance;
                        return _buildSelectedDateSummaryCard(
                          context,
                          firebaseService,
                          selectedDayClosings,
                          totals,
                          false,
                          closingCashBalance: closingCashBalance,
                          pendingClosingItems: selectedPendingClosings,
                          pendingPileItems: selectedPendingPiles,
                        );
                      },
                    );
                  },
                ),
              ),

              // Filter Tabs & Search
              SliverToBoxAdapter(
                child: _buildFilterBar(),
              ),

              // Historical Closing Days List
              ..._buildHistorySection(
                firebaseService,
                groupedShown,
                pendingClosingsByDate,
                pendingPilesByDate,
                [...pendingClosingItems, ...pendingPileItems],
              ),

              const SliverToBoxAdapter(
                child: SizedBox(height: AppTheme.spacingL),
              ),
              ],
            ),
          );
            },
          );
        },
      ),
    );
  }

  Widget _buildDateControlHeader() {
    final isToday = _isSameDay(_selectedDate, DateTime.now());
    final isYesterday = _isSameDay(_selectedDate, DateTime.now().subtract(const Duration(days: 1)));
    final formattedTitle = isToday
        ? 'Today (${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year})'
        : isYesterday
            ? 'Yesterday (${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year})'
            : '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM, vertical: AppTheme.spacingS),
      decoration: const BoxDecoration(
        color: GraphiteTheme.graphiteDeep,
        border: Border(
          bottom: BorderSide(color: GraphiteTheme.cardBorder),
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                icon: const Icon(CupertinoIcons.chevron_left_circle, color: GraphiteTheme.platinumLight, size: 28),
                onPressed: () {
                  setState(() {
                    _selectedDate = _selectedDate.subtract(const Duration(days: 1));
                    _viewFilter = 'Daily';
                  });
                },
              ),
              Expanded(
                child: InkWell(
                  onTap: _pickDate,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: GraphiteTheme.cardSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: GraphiteTheme.cardBorder),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(CupertinoIcons.calendar_today, size: 16, color: GraphiteTheme.platinumLight),
                        const SizedBox(width: 8),
                        Text(
                          formattedTitle,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: GraphiteTheme.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(CupertinoIcons.chevron_right_circle, color: GraphiteTheme.platinumLight, size: 28),
                onPressed: () {
                  setState(() {
                    _selectedDate = _selectedDate.add(const Duration(days: 1));
                    _viewFilter = 'Daily';
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          // Quick day jump pills
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildQuickDatePill('Today', DateTime.now()),
              const SizedBox(width: 8),
              _buildQuickDatePill('Yesterday', DateTime.now().subtract(const Duration(days: 1))),
              const SizedBox(width: 8),
              _buildQuickDatePill('Day Before', DateTime.now().subtract(const Duration(days: 2))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickDatePill(String label, DateTime targetDate) {
    final isSelected = _isSameDay(_selectedDate, targetDate);
    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedDate = targetDate;
          _viewFilter = 'Daily';
        });
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: GraphiteTheme.pillDecoration(filled: isSelected),
        child: Text(
          label,
          style: GraphiteTheme.pillText(filled: isSelected),
        ),
      ),
    );
  }

  Widget _buildSelectedDateSummaryCard(
    BuildContext context,
    FirebaseService firebaseService,
    List<DailyClosingModel> closings,
    DashboardDayTotals? totals,
    bool totalsUnavailable, {
    // The TRUE carried-forward cash balance for the day (v2.7.97):
    // the Daily Cash summary's balance, corrections and movements
    // folded in — the balances line needs it, never the model
    // balance (opening 0 here). Null while the totals load.
    double? closingCashBalance,
    // Pending closings / counted piles for the selected day
    // (v2.7.183): they already count in the figures below, marked
    // Pending — the banner under the header says so, with tap to
    // retry or discard.
    List<PendingWrite> pendingClosingItems = const [],
    List<PendingWrite> pendingPileItems = const [],
  }) {
    double totalRevenue = 0.0;
    double cashAmount = 0.0;
    double onlineAmount = 0.0;
    DailyClosingModel? primaryClosing;

    if (closings.isNotEmpty) {
      primaryClosing = closings.first;
      for (final c in closings) {
        totalRevenue += c.total;
        cashAmount += c.cashAmount;
        onlineAmount += c.onlineAmount;
      }
    }

    // A pending closing has no server record yet: Delete must not
    // run against it (the flush would resurrect it). Discard lives
    // in the pending banner's dialog instead.
    final primaryIsPending = primaryClosing != null &&
        pendingClosingItems.any((p) =>
            p.payload['closingId']?.toString() == primaryClosing!.id);

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacingM,
        AppTheme.spacingM,
        AppTheme.spacingM,
        AppTheme.spacingS,
      ),
      child: Container(
        decoration: GraphiteTheme.cardDecoration,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
              SelectedClosingHeader(
                date: _selectedDate,
                entryCount: closings.length,
                hasClosing: primaryClosing != null,
                onDelete: primaryClosing == null || primaryIsPending
                    ? null
                    : () => _confirmDeleteClosing(
                          context,
                          firebaseService,
                          primaryClosing!,
                        ),
                onEdit: () {
                  ManualClosingDialog.show(
                    context,
                    closingId: primaryClosing?.id,
                    initialDate: _selectedDate,
                    initialTotal: primaryClosing?.total,
                    initialCash: primaryClosing != null && primaryClosing.cashAmount > 0 ? primaryClosing.cashAmount : null,
                    initialOnline: primaryClosing != null && primaryClosing.onlineAmount > 0 ? primaryClosing.onlineAmount : null,
                    initialNotes: primaryClosing?.notes,
                  );
                },
              ),
              // Pending closings / piles for this day (v2.7.183):
              // they already count in the figures below, marked
              // Pending — tap to retry or discard one.
              if (pendingClosingItems.isNotEmpty ||
                  pendingPileItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                InkWell(
                  onTap: () => showPendingBannerAction(context,
                      [...pendingClosingItems, ...pendingPileItems]),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color:
                          AppTheme.warningOrange.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: AppTheme.warningOrange
                              .withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        const Icon(CupertinoIcons.clock,
                            size: 16, color: AppTheme.warningOrange),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            [
                              if (pendingClosingItems.isNotEmpty)
                                pendingBannerText(
                                  count: pendingClosingItems.length,
                                  heldCount:
                                      pendingHeldCount(pendingClosingItems),
                                  singularNoun: 'closing',
                                  pluralNoun: 'closings',
                                ),
                              if (pendingPileItems.isNotEmpty)
                                'Counted pile ${AppDateUtils.formatCurrency(pendingPileItems.first.amount)} pending — tap to retry or discard.',
                            ].join('\n'),
                            style: const TextStyle(
                                color: AppTheme.warningOrange,
                                fontSize: 12,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),

              // Headline: the unified Total Sale for the selected day
              // — the SAME figure as the dashboard hero and the Total
              // Sale History row. The counted closing sum is NOT the
              // sale: it is the breakdown below. While the day totals
              // load, the headline slot shows a loading line, never a
              // counted sum mislabelled as the sale; if the totals
              // streams fail, the counted sum appears under its own
              // honest label instead.
              if (totals != null) ...[
                const Text(
                  'TOTAL SALE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                    color: GraphiteTheme.slate,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  AppDateUtils.formatCurrency(totals.totalSale),
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: GraphiteTheme.ink,
                    letterSpacing: 0.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  totals.breakdownLine(AppDateUtils.formatAmount),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GraphiteTheme.slate,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  totals.ofWhichUdhaarLine(AppDateUtils.formatAmount),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GraphiteTheme.slate,
                  ),
                ),
                // Pending-inclusive headline (v2.7.183): the Total
                // Sale above already counts a pending closing.
                if (pendingClosingItems.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Includes a pending closing — not yet on the server',
                      style: TextStyle(
                          color: AppTheme.warningOrange,
                          fontSize: 12,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
              ] else if (totalsUnavailable) ...[
                const Text(
                  'COUNTED CLOSING',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                    color: GraphiteTheme.slate,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  AppDateUtils.formatCurrency(totalRevenue),
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w900,
                    color: GraphiteTheme.ink,
                    letterSpacing: 0.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Day totals could not load — showing the counted closing only.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GraphiteTheme.slate,
                  ),
                ),
              ] else ...[
                const Text(
                  'TOTAL SALE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.1,
                    color: GraphiteTheme.slate,
                  ),
                ),
                const SizedBox(height: 8),
                const Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Loading day totals…',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: GraphiteTheme.slate,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),

              // The counted closing: what was physically counted, kept
              // visibly separate from the Total Sale headline above.
              const Text(
                'COUNTED CLOSING',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.1,
                  color: GraphiteTheme.slate,
                ),
              ),
              const SizedBox(height: 8),

              // Breakdown Chips
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.black38,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: GraphiteTheme.cardBorder),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildBreakdownCol(
                        'Cash in Drawer',
                        AppDateUtils.formatCurrency(cashAmount),
                        CupertinoIcons.money_dollar_circle_fill,
                        Colors.greenAccent,
                      ),
                    ),
                    Container(height: 30, width: 1, color: Colors.white12),
                    Expanded(
                      child: _buildBreakdownCol(
                        'Online / Bank',
                        AppDateUtils.formatCurrency(onlineAmount),
                        CupertinoIcons.creditcard_fill,
                        GraphiteTheme.platinum,
                      ),
                    ),
                  ],
                ),
              ),

              // Till check, separated from the carried-forward
              // balances: today-scoped only, never against the
              // opening pile.
              if (totals != null && primaryClosing != null) ...[
                const SizedBox(height: 12),
                // v2.7.97: the drawer/pile split of the closing cash
                // balance — the drawer (today's cash) and the pile
                // (saved/previous cash) are always two separate
                // numbers, never merged into one unexplained total.
                // Shown only when the true balance is known; the
                // model balance (opening 0) would show a wrong pile.
                if (closingCashBalance != null &&
                    totals
                        .balancesLine(
                          AppDateUtils.formatCurrency,
                          closingCashBalance,
                        )
                        .isNotEmpty)
                  Text(
                    totals.balancesLine(
                      AppDateUtils.formatCurrency,
                      closingCashBalance,
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: GraphiteTheme.slate,
                    ),
                  ),
                const SizedBox(height: 2),
                Text(
                  tillCheckLine(
                    channel: 'cash',
                    counted: totals.accounting.closingCash,
                    expected: totals.accounting.expectedTillCash,
                    shortage: totals.accounting.cashShortage,
                  ),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GraphiteTheme.slate,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  tillCheckLine(
                    channel: 'online',
                    counted: totals.accounting.closingOnline,
                    expected: totals.accounting.expectedTillOnline,
                    shortage: totals.accounting.onlineShortage,
                  ),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: GraphiteTheme.slate,
                  ),
                ),
              ],

              if (primaryClosing != null && primaryClosing.notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: GraphiteTheme.platinumFaint,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: GraphiteTheme.platinum.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(CupertinoIcons.info_circle, size: 14, color: GraphiteTheme.platinum),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          primaryClosing.notes,
                          style: const TextStyle(fontSize: 11, color: GraphiteTheme.platinum),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 12),

              // Copy Closing Report Button: the reconciled summary —
              // unified Total Sale + counted closing + till check, in
              // the same shape as the dashboard Copy Note. Needs the
              // day totals; hidden while they load.
              if (closings.isNotEmpty && totals != null)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      final text = closingSummaryText(
                        date: _selectedDate,
                        totals: totals!,
                        countedCash: cashAmount,
                        countedOnline: onlineAmount,
                        notes: primaryClosing?.notes ?? '',
                      );

                      Clipboard.setData(ClipboardData(text: text));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('✅ Closing report copied to clipboard!'),
                          backgroundColor: AppTheme.successGreen,
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    icon: const Icon(CupertinoIcons.doc_on_clipboard_fill, size: 15, color: Colors.black),
                    label: const Text(
                      'Copy Daily Closing Summary',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.black),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.successGreen,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

  Widget _buildBreakdownCol(String label, String value, IconData icon, Color color) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(fontSize: 10, color: GraphiteTheme.slate),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }

  Widget _buildFilterBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppTheme.spacingM,
        AppTheme.spacingS,
        AppTheme.spacingM,
        AppTheme.spacingM,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GraphiteTheme.sectionHeader('Historical Closing Log'),
          const SizedBox(height: 12),
          // Horizontally scrollable so every chip stays fully visible and
          // tappable at 360pt — the old fixed Row clipped "All History".
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildViewFilterChip('Daily'),
                const SizedBox(width: 6),
                _buildViewFilterChip('This Month'),
                const SizedBox(width: 6),
                _buildViewFilterChip('All History'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchController,
            style: GraphiteTheme.body,
            decoration: InputDecoration(
              hintText: 'Search date (e.g. 2026-09, 2026-09-12)...',
              hintStyle: const TextStyle(color: GraphiteTheme.slate, fontSize: 13),
              prefixIcon: const Icon(CupertinoIcons.search, size: 18, color: GraphiteTheme.slate),
              suffixIcon: _searchQuery.isNotEmpty
                  ? IconButton(
                      icon: const Icon(CupertinoIcons.xmark_circle_fill, size: 16, color: GraphiteTheme.slate),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: GraphiteTheme.cardSurface,
              contentPadding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: GraphiteTheme.cardBorder),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: GraphiteTheme.cardBorderHi),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: GraphiteTheme.cardBorder),
              ),
            ),
            onChanged: (val) => setState(() => _searchQuery = val.trim().toLowerCase()),
          ),
        ],
      ),
    );
  }

  Widget _buildViewFilterChip(String label) {
    final isSelected = _viewFilter == label;
    return GestureDetector(
      onTap: () => setState(() => _viewFilter = label),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: GraphiteTheme.pillDecoration(filled: isSelected),
        child: Text(
          label,
          style: GraphiteTheme.pillText(filled: isSelected),
        ),
      ),
    );
  }

  List<Widget> _buildHistorySection(
    FirebaseService firebaseService,
    Map<String, List<DailyClosingModel>> grouped,
    Map<String, List<PendingWrite>> pendingClosingsByDate,
    Map<String, List<PendingWrite>> pendingPilesByDate,
    List<PendingWrite> pendingItems,
  ) {
    final totalPendingCount = pendingItems.length;
    // Filter keys
    List<String> keys = grouped.keys.toList();
    keys.sort((a, b) => b.compareTo(a)); // Newest date first

    final now = DateTime.now();

    if (_viewFilter == 'Daily') {
      final selectedDateKey = '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';
      keys = keys.where((k) => k == selectedDateKey).toList();
    } else if (_viewFilter == 'This Month') {
      final monthPrefix = '${now.year}-${now.month.toString().padLeft(2, '0')}';
      keys = keys.where((k) => k.startsWith(monthPrefix)).toList();
    }

    if (_searchQuery.isNotEmpty) {
      keys = keys.where((k) => k.toLowerCase().contains(_searchQuery)).toList();
    }

    if (keys.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Center(
              child: Column(
                children: [
                  const Icon(CupertinoIcons.calendar_badge_minus, size: 48, color: GraphiteTheme.slate),
                  const SizedBox(height: 12),
                  const Text(
                    'No Daily Closing Logged',
                    style: TextStyle(color: GraphiteTheme.ink, fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Tap the button below to add a closing sale record for this date.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: GraphiteTheme.slate, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () => ManualClosingDialog.show(context, initialDate: _selectedDate),
                    icon: const Icon(CupertinoIcons.plus, size: 14),
                    label: const Text('Add Daily Closing Sale'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: GraphiteTheme.platinumLight,
                      foregroundColor: GraphiteTheme.graphiteDeep,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ];
    }

    return [
      // Pending outbox banner (v2.7.183): any queued closing or
      // counted pile — tap to retry them all now.
      if (totalPendingCount > 0)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(AppTheme.spacingM, 0,
                AppTheme.spacingM, AppTheme.spacingS),
            child: InkWell(
              onTap: () =>
                  showPendingBannerAction(context, pendingItems),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.warningOrange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color:
                          AppTheme.warningOrange.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(CupertinoIcons.clock,
                        size: 16, color: AppTheme.warningOrange),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        pendingBannerText(
                          count: totalPendingCount,
                          heldCount: pendingHeldCount(pendingItems),
                          singularNoun: 'closing or pile',
                          pluralNoun: 'closings or piles',
                        ),
                        style: const TextStyle(
                            color: AppTheme.warningOrange,
                            fontSize: 12,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final dateStr = keys[index];
            final dayClosings = grouped[dateStr] ?? [];
            final total = dayClosings.fold<double>(0.0, (sum, c) => sum + c.total);
            final firstClosing = dayClosings.isNotEmpty ? dayClosings.first : null;
            // Pending-inclusive day total (v2.7.183): dayClosings
            // already includes pending closings for the date — the
            // tag below says so, and a pending counted pile is named
            // in the second row.
            final hasPendingClosing =
                (pendingClosingsByDate[dateStr] ?? []).isNotEmpty;
            final pendingPile =
                (pendingPilesByDate[dateStr] ?? []).firstOrNull;
            final pileSuffix = pendingPile == null
                ? ''
                : ' · Pile ${AppDateUtils.formatCurrency(pendingPile.amount)} pending';

            // Parse date for title
            DateTime? parsedDt;
            try {
              final parts = dateStr.split('-');
              parsedDt = DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
            } catch (_) {}

            final isCurrentSelected = parsedDt != null && _isSameDay(parsedDt, _selectedDate);

            // Custom two-row card (not ListTile): the old ListTile squeezed
            // the title column between a fixed leading and trailing, so the
            // unbounded date + "Daily Closing" badge Row overflowed onto the
            // amount, and the one-line Cash subtitle ellipsized mid-number.
            // Date and amount own row 1; the breakdown owns row 2. The
            // redundant per-row badge is dropped — the screen itself is the
            // Daily Closing log, and the badge was the overlapping element.
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: isCurrentSelected
                  ? GraphiteTheme.cardDecoration.copyWith(
                      color: const Color(0x14FFFFFF),
                      border: Border.all(
                        color: GraphiteTheme.cardBorderHi,
                        width: 1.5,
                      ),
                    )
                  : GraphiteTheme.cardDecoration,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () {
                    if (parsedDt != null) {
                      setState(() {
                        _selectedDate = parsedDt!;
                        _viewFilter = 'Daily';
                      });
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppTheme.successGreen.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                CupertinoIcons.calendar_badge_plus,
                                color: AppTheme.successGreen,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                dateStr,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                  color: isCurrentSelected ? GraphiteTheme.platinum : GraphiteTheme.ink,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    AppDateUtils.formatCurrency(total),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                      color: GraphiteTheme.ink,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isCurrentSelected ? 'Selected' : 'View / Edit',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: isCurrentSelected ? GraphiteTheme.platinum : GraphiteTheme.slate,
                                    fontWeight: isCurrentSelected ? FontWeight.bold : FontWeight.normal,
                                  ),
                                ),
                                if (hasPendingClosing)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 2),
                                    child: Text(
                                      'Pending',
                                      style: TextStyle(
                                        color: AppTheme.warningOrange,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(width: 52),
                            Expanded(
                              child: Text(
                                firstClosing?.notes.isNotEmpty == true
                                    ? '${firstClosing!.notes}$pileSuffix'
                                    : 'Counted closing · Cash: ${firstClosing == null ? 'Rs. 0' : AppDateUtils.formatCurrency(firstClosing.cashAmount)} • Online: ${firstClosing == null ? 'Rs. 0' : AppDateUtils.formatCurrency(firstClosing.onlineAmount)}$pileSuffix',
                                style: const TextStyle(color: GraphiteTheme.slate, fontSize: 12),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (firstClosing != null) ...[
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 40,
                                height: 40,
                                child: IconButton(
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(width: 40, height: 40),
                                  icon: const Icon(CupertinoIcons.trash, size: 17, color: AppTheme.errorRed),
                                  tooltip: 'Delete Closing',
                                  onPressed: () => _confirmDeleteClosing(context, firebaseService, firstClosing),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );

          },
          childCount: keys.length,
        ),
      ),
      ),
    ];
  }
}
