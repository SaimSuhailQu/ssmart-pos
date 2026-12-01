import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/error_widget.dart';
import 'package:ssmart_pos_admin/widgets/loading_indicator.dart';
import 'package:ssmart_pos_admin/widgets/manual_closing_dialog.dart';

/// Dedicated screen displaying only Daily Closing records for any date
class DailyClosingsScreen extends StatefulWidget {
  const DailyClosingsScreen({super.key});

  @override
  State<DailyClosingsScreen> createState() => _DailyClosingsScreenState();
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

  @override
  void initState() {
    super.initState();
    _closingsStream =
        context.read<FirebaseService>().getDailyClosingsStream();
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
    final firebaseService = context.watch<FirebaseService>();

    return Scaffold(
      backgroundColor: GraphiteTheme.screenBase,
      appBar: AppBar(
        backgroundColor: GraphiteTheme.screenBase,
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
          final grouped = _groupClosingsByDate(allClosings);

          // Find closings for currently selected date
          final selectedDateKey = '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';
          final selectedDayClosings = grouped[selectedDateKey] ?? [];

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

              // Summary Card for Selected Date
              SliverToBoxAdapter(
                child: _buildSelectedDateSummaryCard(context, firebaseService, selectedDayClosings, selectedDateKey),
              ),

              // Filter Tabs & Search
              SliverToBoxAdapter(
                child: _buildFilterBar(),
              ),

              // Historical Closing Days List
              _buildHistorySection(firebaseService, grouped),

              const SliverToBoxAdapter(
                child: SizedBox(height: AppTheme.spacingL),
              ),
              ],
            ),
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
    String dateKey,
  ) {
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppTheme.successGreen.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(CupertinoIcons.sparkles, color: AppTheme.successGreen, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Closing Sale: $dateKey',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.successGreen,
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                closings.isEmpty
                                    ? 'No Closing Logged Yet'
                                    : '${closings.length} Closing Entry Recorded',
                                style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Row(
                    children: [
                      if (primaryClosing != null) ...[
                        IconButton(
                          icon: const Icon(CupertinoIcons.trash, color: AppTheme.errorRed, size: 18),
                          tooltip: 'Delete Closing Record',
                          onPressed: () => _confirmDeleteClosing(context, firebaseService, primaryClosing!),
                        ),
                        const SizedBox(width: 4),
                      ],
                      OutlinedButton.icon(
                        onPressed: () {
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
                        icon: Icon(primaryClosing != null ? CupertinoIcons.pencil : CupertinoIcons.plus, size: 13, color: AppTheme.successGreen),
                        label: Text(
                          primaryClosing != null ? 'Edit' : 'Add Closing',
                          style: const TextStyle(color: AppTheme.successGreen, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: AppTheme.successGreen),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Total Net Sale Display
              const Text(
                'NET DAILY CLOSING SALE',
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
              const SizedBox(height: 16),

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
                        Colors.cyanAccent,
                      ),
                    ),
                  ],
                ),
              ),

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

              // Copy Closing Report Button
              if (closings.isNotEmpty)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      final dateStr = '${_selectedDate.day}/${_selectedDate.month}/${_selectedDate.year}';
                      final text = '🏪 *SS MART*\n'
                          '📅 *DAILY CLOSING SUMMARY*\n'
                          '──────────────────────\n'
                          '🗓️ *Date:* $dateStr\n'
                          '✨ *TOTAL CLOSING SALE:* ${AppDateUtils.formatCurrency(totalRevenue)}\n'
                          '──────────────────────\n'
                          '💵 *Cash in Drawer:* ${AppDateUtils.formatCurrency(cashAmount)}\n'
                          '💳 *Online / Bank:* ${AppDateUtils.formatCurrency(onlineAmount)}\n'
                          '${primaryClosing?.notes.isNotEmpty == true ? '📝 *Notes:* ${primaryClosing!.notes}\n' : ''}'
                          '──────────────────────\n'
                          '✅ *Recorded via SS MART Admin*';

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

  Widget _buildHistorySection(FirebaseService firebaseService, Map<String, List<DailyClosingModel>> grouped) {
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
      return SliverToBoxAdapter(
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
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final dateStr = keys[index];
            final dayClosings = grouped[dateStr] ?? [];
            final total = dayClosings.fold<double>(0.0, (sum, c) => sum + c.total);
            final firstClosing = dayClosings.isNotEmpty ? dayClosings.first : null;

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
                                    ? firstClosing!.notes
                                    : 'Cash: ${firstClosing == null ? 'Rs. 0.00' : AppDateUtils.formatCurrency(firstClosing.cashAmount)} • Online: ${firstClosing == null ? 'Rs. 0.00' : AppDateUtils.formatCurrency(firstClosing.onlineAmount)}',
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
    );
  }
}
