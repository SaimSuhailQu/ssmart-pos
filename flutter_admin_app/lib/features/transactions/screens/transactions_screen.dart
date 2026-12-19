import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/utils/debouncer.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/core/utils/receipt_printer_helper.dart';
import 'package:ssmart_pos_admin/core/utils/whatsapp_helper.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_closings_screen.dart';
import 'package:ssmart_pos_admin/widgets/error_widget.dart';
import 'package:ssmart_pos_admin/widgets/manual_closing_dialog.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_empty_state.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_page_route.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/pressable.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/core/widgets/themed_sheet_surface.dart';

/// Screen displaying all transactions with filtering and search
class TransactionsScreen extends StatefulWidget {
  /// When set (e.g. from the brain's search by words), the list
  /// opens pre-filtered to this search text so the found sale is
  /// the top row. The user can clear it like any typed search.
  final String? initialSearch;

  const TransactionsScreen({super.key, this.initialSearch});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  final _searchController = TextEditingController();
  String _searchQuery = '';
  // Keystroke filter updates wait for a typing pause (v2.7.81):
  // re-filtering the full sales list on every keystroke stuttered.
  final Debouncer _searchDebouncer = Debouncer();
  String _selectedFilter = 'All';

  /// Client-side paging for the 'All' list (mirrors the desktop 50/page):
  /// the full stream still arrives, but only the first [_pageSize] rows
  /// are built; "Show more" reveals the next page. Reset whenever the
  /// filter or search changes, so a new query never starts mid-list.
  static const int _pageSize = 50;
  int _visibleCount = _pageSize;

  @override
  void initState() {
    super.initState();
    final preset = widget.initialSearch?.trim() ?? '';
    if (preset.isNotEmpty) {
      _searchController.text = preset;
      _searchQuery = preset;
    }
  }

  /// Cached scoped stream for the current date filter (see
  /// _salesStreamForFilter). Cached per (filter, day): creating a new
  /// query stream in build() would make StreamBuilder resubscribe — and
  /// re-download — on every rebuild.
  Stream<List<Sale>>? _scopedStream;
  String? _scopedStreamKey;

  /// Cached full-history stream for the 'All' filter, same rule as
  /// the scoped one: a fresh instance per build would resubscribe —
  /// and re-download — on every rebuild (e.g. each search keystroke).
  Stream<List<Sale>>? _fullStream;

  /// The stream the list listens to. When the ts backfill gate is on and
  /// a date filter is selected, the list listens to the server-side ts
  /// query for that filter's window instead of the full-history stream
  /// (windows are midnight-bounded; see sales_ts_range.dart for the
  /// "This Week" rolling-to-calendar change). 'All' always uses the
  /// full stream: an unfiltered list must show everything.
  ///
  /// The returned [scoped] flag tells _filterSales whether the date
  /// filter is already applied server-side (then it must NOT be applied
  /// again client-side: re-filtering by string timestamp would drop
  /// sales where `ts` and the string disagree, e.g. the desktop
  /// UTC-vs-local 5h landmine).
  ({Stream<List<Sale>> stream, bool scoped}) _salesStreamForFilter() {
    final service = context.read<FirebaseService>();
    if (!SalesTsConfig.backfillComplete || _selectedFilter == 'All') {
      _fullStream ??= service.getSalesStream();
      return (stream: _fullStream!, scoped: false);
    }
    final now = DateTime.now();
    final dayKey = '${now.year}-${now.month}-${now.day}';
    final key = '$_selectedFilter|$dayKey';
    if (_scopedStream == null || _scopedStreamKey != key) {
      _scopedStreamKey = key;
      switch (_selectedFilter) {
        case 'Today':
          _scopedStream = service.getTodaysSalesStream();
        case 'This Week':
          _scopedStream = service.getSalesInRangeStream(
            DateTime(now.year, now.month, now.day - 7),
            DateTime(now.year, now.month, now.day + 1),
          );
        case 'This Month':
          _scopedStream = service.getSalesInRangeStream(
            DateTime(now.year, now.month, 1),
            now.month == 12
                ? DateTime(now.year + 1, 1, 1)
                : DateTime(now.year, now.month + 1, 1),
          );
        default:
          return (stream: service.getSalesStream(), scoped: false);
      }
    }
    return (stream: _scopedStream!, scoped: true);
  }

  final List<String> _filterOptions = [
    'All',
    'Today',
    'This Week',
    'This Month',
  ];

  /// Pull-to-refresh: swap the cached stream for a fresh instance so
  /// the list re-attaches and replays the latest snapshot. No probe:
  /// .first on the live single-subscription stream would double-listen
  /// (the dashboard bug class).
  Future<void> _refreshSales() async {
    if (!SalesTsConfig.backfillComplete || _selectedFilter == 'All') {
      _fullStream = context.read<FirebaseService>().getSalesStream();
    } else {
      _scopedStream = null;
      _scopedStreamKey = null;
    }
    setState(() {});
  }

  @override
  void dispose() {
    _searchDebouncer.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// [skipDateFilter] is true when the list already listens to a scoped
  /// ts stream (see _salesStreamForFilter): the date window is applied
  /// server-side, and re-applying it client-side by string timestamp
  /// would drop sales where `ts` and the string disagree (desktop
  /// UTC-vs-local 5h landmine). Search still applies in both cases.
  List<Sale> _filterSales(List<Sale> sales, {bool skipDateFilter = false}) {
    var filtered = sales;

    // Apply date filter
    if (!skipDateFilter && _selectedFilter != 'All') {
      final now = DateTime.now();

      filtered = filtered.where((sale) {
        if (_selectedFilter == 'Today') {
          return AppDateUtils.isToday(sale.timestamp);
        }

        final saleDate = AppDateUtils.parseDateTime(sale.timestamp);
        if (saleDate == null) return false;
        final localDate = saleDate.isUtc ? saleDate.toLocal() : saleDate;

        if (_selectedFilter == 'This Week') {
          final weekAgo = now.subtract(const Duration(days: 7));
          return localDate.isAfter(weekAgo);
        } else if (_selectedFilter == 'This Month') {
          final startOfMonth = DateTime(now.year, now.month, 1);
          return localDate.isAfter(startOfMonth) ||
                 (localDate.year == now.year && localDate.month == now.month);
        }
        return true;
      }).toList();
    }

    // Apply search query with multi-token deep search across all transaction fields & items
    final q = _searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      final tokens = q.split(RegExp(r'\s+'));
      filtered = filtered.where((sale) {
        final itemsSearchable = sale.items?.map((i) => '${i.productName} ${i.productBarcode ?? ''} ${i.productCategory ?? ''}').join(' ') ?? '';
        final searchable = '${sale.id} ${sale.total.toStringAsFixed(2)} ${sale.total.toStringAsFixed(0)} ${sale.paymentMethod} ${sale.userName ?? ''} ${sale.customerName ?? ''} ${sale.customerPhone ?? ''} ${sale.storeBranch ?? ''} $itemsSearchable'.toLowerCase();
        return tokens.every((token) => searchable.contains(token));
      }).toList();
    }

    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    final firebaseService = context.read<FirebaseService>();
    // Computed once per build; the stream instance itself is cached
    // inside _salesStreamForFilter, so StreamBuilder does not resubscribe.
    final salesStream = _salesStreamForFilter();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('All Transactions'),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.calendar),
            tooltip: 'View Daily Closings',
            onPressed: () {
              graphitePush(context, const DailyClosingsScreen());
            },
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.calendar_badge_plus),
            tooltip: 'Add Daily Closing Sale',
            onPressed: () => ManualClosingDialog.show(context),
          ),
        ],
      ),
      body: Column(
        children: [
          // Search and filter bar
          Container(
            color: Colors.transparent,
            padding: const EdgeInsets.all(AppTheme.spacingM),
            child: Column(
              children: [
                // Search field
                TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search by ID, item, customer, cashier...',
                    prefixIcon: const Icon(CupertinoIcons.search),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(CupertinoIcons.xmark_circle_fill),
                            onPressed: () {
                              _searchDebouncer.cancel();
                              _searchController.clear();
                              setState(() {
                                _searchQuery = '';
                              });
                            },
                          )
                        : null,
                  ),
                  onChanged: (value) {
                    _searchDebouncer(() {
                      if (!mounted) return;
                      setState(() {
                        _searchQuery = value;
                        _visibleCount = _pageSize;
                      });
                    });
                  },
                ),
                const SizedBox(height: AppTheme.spacingM),

                // Filter chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _filterOptions.map((filter) {
                      final isSelected = _selectedFilter == filter;
                      return Padding(
                        padding: const EdgeInsets.only(right: AppTheme.spacingS),
                        child: FilterChip(
                          label: Text(filter),
                          selected: isSelected,
                          onSelected: (selected) {
                            Haptics.select();
                            setState(() {
                              _selectedFilter = filter;
                              _visibleCount = _pageSize;
                            });
                          },
                          backgroundColor: GraphiteTheme.cardSurface,
                          selectedColor: GraphiteTheme.platinum,
                          labelStyle: GraphiteTheme.pillText(filled: isSelected).copyWith(
                            color: isSelected ? GraphiteTheme.graphiteDeep : GraphiteTheme.slate,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(
                              color: isSelected ? GraphiteTheme.platinum : GraphiteTheme.cardBorder,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),

          // Transactions list
          Expanded(
            child: StreamBuilder<List<Sale>>(
              // Scoped streams must not start from the full-history cache:
              // it would flash rows outside the selected window for one frame.
              initialData:
                  salesStream.scoped ? null : firebaseService.cachedSales,
              stream: salesStream.stream,
              builder: (context, snapshot) {
                // Loading state - only display if no cached data is available yet
                if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
                  return const ShimmerList(itemCount: 6, itemHeight: 96);
                }

                // Error state - only display if no data is present
                if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
                  return AppErrorWidget(
                    message: 'Failed to load transactions',
                    error: snapshot.error.toString(),
                    onRetry: () {
                      setState(() {});
                    },
                  );
                }

                // Empty state
                if (!snapshot.hasData || snapshot.data!.isEmpty) {
                  return _buildEmptyState();
                }

                final filteredSales = _filterSales(
                  snapshot.data!,
                  skipDateFilter: salesStream.scoped,
                );

                if (filteredSales.isEmpty) {
                  return _buildNoResultsState();
                }

                return _buildTransactionsList(filteredSales);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransactionsList(List<Sale> sales) {
    final resultsTotal = sales.fold<double>(0, (sum, s) => sum + s.total);
    final visible = sales.take(_visibleCount).toList();
    final hasMore = sales.length > _visibleCount;
    return Column(
      children: [
        // Live results summary for the active search/filter
        Container(
          margin: const EdgeInsets.fromLTRB(
            AppTheme.spacingM,
            AppTheme.spacingM,
            AppTheme.spacingM,
            0,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: AppTheme.cardBackground,
            borderRadius: BorderRadius.circular(AppTheme.radiusS),
            border: Border.all(color: AppTheme.borderColor),
          ),
          child: Row(
            children: [
              Flexible(
                child: Text(
                  hasMore
                      ? 'Showing ${visible.length} of ${sales.length} results'
                      : '${sales.length} result${sales.length == 1 ? '' : 's'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.labelMedium.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryCyan,
                  ),
                ),
              ),
              const Spacer(),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Total: ${AppDateUtils.formatCurrency(resultsTotal)}',
                    maxLines: 1,
                    style: AppTheme.labelMedium.copyWith(
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refreshSales,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: AppTheme.spacingM),
            itemCount: visible.length + (hasMore ? 1 : 0),
            separatorBuilder: (context, index) => const SizedBox(
              height: AppTheme.spacingS,
            ),
            itemBuilder: (context, index) {
              if (index >= visible.length) {
                // Paging footer: reveal the next page of the same list.
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
                  child: OutlinedButton(
                    onPressed: () => setState(() {
                      _visibleCount += _pageSize;
                    }),
                    child: Text('Show more (${sales.length - _visibleCount} remaining)'),
                  ),
                );
              }
              final sale = visible[index];
              return StaggeredEntrance(
                delay: Duration(milliseconds: (index % 12) * 35),
                child: _TransactionCard(sale: sale),
              );
            },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return const GraphiteEmptyState(
      icon: CupertinoIcons.doc_text,
      title: 'No Transactions Yet',
      message: 'Transactions completed from your POS terminal will appear here in real time.',
      iconColor: GraphiteTheme.platinum,
    );
  }

  Widget _buildNoResultsState() {
    return GraphiteEmptyState(
      icon: CupertinoIcons.search,
      title: 'No Results Found',
      message: 'No sales match your current search query or date range filter.',
      iconColor: GraphiteTheme.slate,
      actionLabel: 'Clear Filters',
      actionIcon: CupertinoIcons.arrow_counterclockwise,
      onAction: () {
        setState(() {
          _searchController.clear();
          _searchQuery = '';
          _selectedFilter = 'All';
          _visibleCount = _pageSize;
        });
      },
    );
  }
}

/// Individual transaction card
class _TransactionCard extends StatelessWidget {
  final Sale sale;

  const _TransactionCard({required this.sale});

  @override
  Widget build(BuildContext context) {
    final totalUnits = sale.items?.fold<int>(0, (sum, item) => sum + item.quantity) ?? 0;

    return Card(
      child: Pressable(
        onTap: () => showDetails(context, sale),
        onLongPress: () => showDetails(context, sale),
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header row: Total Amount + Payment Chip
              Row(
                children: [
                  Expanded(
                    child: Text(
                      AppDateUtils.formatCurrency(sale.total),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.titleLarge.copyWith(
                        color: AppTheme.successGreen,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Flexible(child: _buildPaymentMethodChip()),
                ],
              ),
              const SizedBox(height: AppTheme.spacingS),

              // Date, Time, ID, Cashier Grid
              Wrap(
                spacing: AppTheme.spacingM,
                runSpacing: AppTheme.spacingXS,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(CupertinoIcons.time, size: 13, color: AppTheme.textSecondary),
                      const SizedBox(width: 4),
                      Text(AppDateUtils.formatDateTime(sale.timestamp), style: AppTheme.bodySmall),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(CupertinoIcons.number, size: 13, color: AppTheme.textSecondary),
                      const SizedBox(width: 4),
                      Text('Sale #${sale.id}', style: AppTheme.bodySmall.copyWith(color: AppTheme.textSecondary)),
                    ],
                  ),
                  if (sale.userName != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(CupertinoIcons.person, size: 13, color: AppTheme.textSecondary),
                        const SizedBox(width: 4),
                        Text(sale.userName!, style: AppTheme.bodySmall.copyWith(color: AppTheme.textSecondary)),
                      ],
                    ),
                ],
              ),

              // Items Summary Header
              if (sale.items != null && sale.items!.isNotEmpty) ...[
                const SizedBox(height: AppTheme.spacingM),
                const Divider(height: 1, color: AppTheme.borderColor),
                const SizedBox(height: AppTheme.spacingS),

                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Icon(CupertinoIcons.cart_fill, size: 14, color: AppTheme.primaryCyan),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Items ($totalUnits total units, ${sale.items!.length} unique)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.labelMedium.copyWith(color: AppTheme.textPrimary, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(CupertinoIcons.chevron_right, size: 14, color: AppTheme.textSecondary),
                  ],
                ),
                const SizedBox(height: AppTheme.spacingS),

                // Inline preview of items (up to 3)
                ...sale.items!.take(3).map(
                      (item) => Padding(
                        padding: const EdgeInsets.only(bottom: 4.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                '• ${item.productName}',
                                style: AppTheme.bodySmall.copyWith(color: AppTheme.textPrimary),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Text(
                              '${item.quantity}x @ ${AppDateUtils.formatCurrency(item.price)}',
                              style: AppTheme.bodySmall.copyWith(color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ),

                if (sale.items!.length > 3)
                  Padding(
                    padding: const EdgeInsets.only(top: 2.0),
                    child: Text(
                      '+ ${sale.items!.length - 3} more items...',
                      style: AppTheme.labelSmall.copyWith(color: AppTheme.textSecondary, fontStyle: FontStyle.italic),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPaymentMethodChip() {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 4,
      ),
      decoration: GraphiteTheme.pillDecoration(filled: false),
      child: Text(
        sale.paymentMethod,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: GraphiteTheme.pillText(filled: false).copyWith(fontSize: 10),
      ),
    );
  }

  /// Opens the transaction details sheet (receipt, WhatsApp, delete).
  static void showDetails(BuildContext context, Sale sale) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _TransactionDetailsSheet(sale: sale),
    );
  }
}

/// Bottom sheet showing detailed transaction information
class _TransactionDetailsSheet extends StatelessWidget {
  final Sale sale;

  const _TransactionDetailsSheet({required this.sale});

  @override
  Widget build(BuildContext context) {
    return ThemedSheetSurface(
      topRadius: 16,
      child: Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppTheme.radiusL),
        ),
      ),
      child: Column(
        children: [
          // Handle
          Container(
            margin: const EdgeInsets.symmetric(vertical: AppTheme.spacingS),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppTheme.borderColor,
              borderRadius: BorderRadius.circular(2),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.all(AppTheme.spacingM),
            child: Row(
              children: [
                // Expanded, no Spacer (v2.7.203): Flexible + Spacer
                // split the leftover width, crushing the title to
                // "Trans…" beside the header buttons.
                Expanded(
                  child: Text(
                    'Transaction Details',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.titleLarge,
                  ),
                ),
                IconButton(
                  icon: const Icon(CupertinoIcons.printer_fill, color: AppTheme.primaryCyan, size: 20),
                  tooltip: 'View & Print Thermal Receipt',
                  onPressed: () => ReceiptPrinterHelper.showReceiptDialog(context, sale: sale),
                ),
                TextButton.icon(
                  icon: const Icon(CupertinoIcons.chat_bubble_2_fill, color: Color(0xFF25D366), size: 18),
                  label: const Text('WhatsApp', style: TextStyle(color: Color(0xFF25D366), fontWeight: FontWeight.bold)),
                  onPressed: () => _promptWhatsAppReceipt(context),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(CupertinoIcons.xmark),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // Content
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppTheme.spacingM),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Amount
                  Center(
                    child: Text(
                      AppDateUtils.formatCurrency(sale.total),
                      style: AppTheme.displayLarge.copyWith(
                        color: AppTheme.successGreen,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppTheme.spacingL),

                  // Details
                  _DetailSection(
                    title: 'Transaction Information',
                    children: [
                      _DetailRow('Transaction ID', sale.id),
                      _DetailRow(
                        'Date & Time',
                        AppDateUtils.formatDateTime(sale.timestamp),
                      ),
                      _DetailRow('Payment Method', sale.paymentMethod),
                      if (sale.userName != null)
                        _DetailRow('Cashier', sale.userName!),
                      if (sale.storeBranch != null)
                        _DetailRow('Branch', sale.storeBranch!),
                    ],
                  ),

                  const SizedBox(height: AppTheme.spacingL),

                  // Amounts breakdown
                  _DetailSection(
                    title: 'Amount Breakdown',
                    children: [
                      _DetailRow(
                        'Subtotal',
                        AppDateUtils.formatCurrency(sale.subtotal),
                      ),
                      if (sale.tax > 0)
                        _DetailRow(
                          'Tax',
                          AppDateUtils.formatCurrency(sale.tax),
                        ),
                      if (sale.discount > 0)
                        _DetailRow(
                          'Discount',
                          AppDateUtils.formatCurrency(sale.discount),
                          isNegative: true,
                        ),
                      const Divider(),
                      _DetailRow(
                        'Total',
                        AppDateUtils.formatCurrency(sale.total),
                        isBold: true,
                      ),
                    ],
                  ),

                  // Items
                  if (sale.items != null && sale.items!.isNotEmpty) ...[
                    const SizedBox(height: AppTheme.spacingL),
                    _DetailSection(
                      title: 'Items (${sale.items!.length})',
                      children: sale.items!
                          .map((item) => _ItemRow(item: item))
                          .toList(),
                    ),
                  ],

                  const SizedBox(height: AppTheme.spacingXL),

                  // Move to Khata: only cash sales can be re-bucketed.
                  // A sale already on Khata has its ledger entry; the
                  // button never appears for it.
                  if (isCashMethod(sale.paymentMethod)) ...[
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () => _moveToKhata(context),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.primaryCyan,
                          side: const BorderSide(color: AppTheme.primaryCyan),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppTheme.radiusM),
                          ),
                        ),
                        icon: const Icon(CupertinoIcons.book, size: 16, color: AppTheme.primaryCyan),
                        label: const Text(
                          'Move to Khata',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.primaryCyan),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  // Delete Transaction Button
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _confirmDeleteTransaction(context),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.errorRed,
                        side: const BorderSide(color: AppTheme.errorRed),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppTheme.radiusM),
                        ),
                      ),
                      icon: const Icon(CupertinoIcons.trash, size: 16, color: AppTheme.errorRed),
                      label: const Text(
                        'Delete This Transaction',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.errorRed),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ));
  }

  /// Shows the delete confirmation and deletes the sale.
  /// Returns true if the sale was deleted. Does not pop any sheet —
  /// callers that have one open must pop it themselves.
  static Future<bool> confirmAndDelete(BuildContext context, Sale sale) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Transaction?'),
        content: Text(
          'Are you sure you want to delete Sale #${sale.id} (${AppDateUtils.formatCurrency(sale.total)})? This will remove the transaction from the records.',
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
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      try {
        final firebaseService = context.read<FirebaseService>();
        await firebaseService.deleteSale(sale.id);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('🗑️ Transaction deleted successfully.'),
              backgroundColor: AppTheme.warningOrange,
            ),
          );
        }
        return true;
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to delete transaction: $e'), backgroundColor: AppTheme.errorRed),
          );
        }
        return false;
      }
    }
    return false;
  }

  Future<void> _confirmDeleteTransaction(BuildContext context) async {
    final deleted = await confirmAndDelete(context, sale);
    if (deleted && context.mounted) {
      Navigator.pop(context); // Close bottom sheet
    }
  }

  /// Move this cash sale onto Khata: pick the customer (defaulting
  /// to the sale's own, if any), confirm the exact effect, then
  /// re-bucket the sale and create the linked ledger entry. The
  /// sheet closes on success; the list stream picks up the change.
  Future<void> _moveToKhata(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final picked = await showModalBottomSheet<CustomerModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _KhataCustomerPickerSheet(sale: sale),
    );
    if (picked == null || !context.mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        var busy = false;
        String? error;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: AppTheme.surfaceDark,
            title: const Text('Move this sale to Khata?'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${AppDateUtils.formatCurrency(sale.total)} · ${AppDateUtils.formatDateTime(sale.timestamp)}',
                  style: const TextStyle(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'From: ${sale.paymentMethod} → To: Khata (Udhaar) for ${picked.name}.',
                  style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 8),
                const Text(
                  '• A ledger entry of the sale total is created for this customer.\n'
                  '• The day’s totals move the amount from cash to udhaar; the day total does not change.\n'
                  '• Stock is untouched.\n'
                  '• The sale record stays; only its payment method changes.',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Text(error!, style: const TextStyle(color: AppTheme.errorRed, fontSize: 13)),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: busy ? null : () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: busy
                    ? null
                    : () async {
                        setDialogState(() {
                          busy = true;
                          error = null;
                        });
                        try {
                          await ctx.read<FirebaseService>().moveSaleToKhata(
                                saleId: sale.id,
                                customerId: picked.dbKey,
                                customerName: picked.name,
                                customerPhone: picked.phone,
                              );
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          if (ctx.mounted) {
                            setDialogState(() {
                              busy = false;
                              error = e.toString();
                            });
                          }
                        }
                      },
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Move to Khata'),
              ),
            ],
          ),
        );
      },
    );
    if (confirmed == true && context.mounted) {
      navigator.pop(); // Close the details sheet.
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${AppDateUtils.formatCurrency(sale.total)} moved to Khata for ${picked.name}.',
          ),
          backgroundColor: AppTheme.successGreen,
        ),
      );
    }
  }

  void _promptWhatsAppReceipt(BuildContext context) {
    final phoneCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Send WhatsApp Receipt'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Enter customer WhatsApp phone number to send itemized receipt:', style: TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
            const SizedBox(height: 12),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              style: const TextStyle(color: AppTheme.textPrimary),
              decoration: const InputDecoration(
                hintText: '03001234567',
                labelText: 'Phone Number',
                prefixIcon: Icon(CupertinoIcons.phone),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF25D366), foregroundColor: Colors.black),
            icon: const Icon(CupertinoIcons.chat_bubble_2_fill, size: 16),
            label: const Text('Open WhatsApp', style: TextStyle(fontWeight: FontWeight.bold)),
            onPressed: () async {
              final phone = phoneCtrl.text.trim();
              if (phone.isEmpty) return;
              // v2.7.141: the dialog snaps shut first; WhatsApp opens
              // only after the dismiss finishes.
              await dismissSheetPromptly(ctx);
              final success = await WhatsAppHelper.sendSaleReceipt(sale: sale, phone: phone);
              if (!context.mounted) return;
              if (!success) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Could not open WhatsApp app')),
                );
              }
            },
          ),
        ],
      ),
    );
  }
}

/// Customer picker for "Move to Khata": search the customer list,
/// preselect the sale's own customer when it matches a record, and
/// allow a typed quick-khata name (no customer record needed).
/// Returns the picked customer, or null when dismissed.
class _KhataCustomerPickerSheet extends StatefulWidget {
  final Sale sale;

  const _KhataCustomerPickerSheet({required this.sale});

  @override
  State<_KhataCustomerPickerSheet> createState() =>
      _KhataCustomerPickerSheetState();
}

class _KhataCustomerPickerSheetState
    extends State<_KhataCustomerPickerSheet> {
  String _query = '';
  String _quickName = '';
  CustomerModel? _explicit;

  CustomerModel? _matchFor(List<CustomerModel> all) {
    final id = widget.sale.customerId;
    if (id == null || id.isEmpty) return null;
    for (final c in all) {
      if (c.key == id || c.id == id) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final service = context.read<FirebaseService>();
    return Container(
      height: MediaQuery.of(context).size.height * 0.7,
      padding: const EdgeInsets.all(16),
      child: StreamBuilder<List<CustomerModel>>(
        initialData: service.cachedCustomers,
        stream: service.getCustomersStream(),
        builder: (context, snap) {
          final all = snap.data ?? const <CustomerModel>[];
          final q = _query.trim().toLowerCase();
          final shown = q.isEmpty
              ? all
              : all
                  .where((c) =>
                      c.name.toLowerCase().contains(q) ||
                      c.phone.toLowerCase().contains(q))
                  .toList();
          final selected = _explicit ?? _matchFor(all);
          final quickReady =
              QuickKhata.normalizeName(_quickName).isNotEmpty;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Pick customer for Khata',
                    style: TextStyle(
                      color: AppTheme.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              if (widget.sale.customerName != null &&
                  widget.sale.customerName!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Sale recorded for: ${widget.sale.customerName}',
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ),
              const Divider(),
              TextField(
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: InputDecoration(
                  hintText: 'Search by name or phone…',
                  prefixIcon: const Icon(
                    CupertinoIcons.search,
                    color: AppTheme.textSecondary,
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            CupertinoIcons.xmark_circle_fill,
                            color: AppTheme.textSecondary,
                          ),
                          onPressed: () => setState(() => _query = ''),
                        )
                      : null,
                ),
                onChanged: (val) => setState(() => _query = val),
              ),
              const SizedBox(height: 8),
              TextField(
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Quick khata name (no customer needed)…',
                  prefixIcon: Icon(
                    CupertinoIcons.bolt,
                    color: AppTheme.textSecondary,
                  ),
                ),
                onChanged: (val) => setState(() => _quickName = val),
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: quickReady
                      ? () {
                          final displayName =
                              QuickKhata.normalizeName(_quickName);
                          setState(() {
                            _explicit = QuickKhata.asCustomer(
                              key: QuickKhata.keyForName(displayName),
                              displayName: displayName,
                            );
                          });
                        }
                      : null,
                  child: Text(
                    _quickName.trim().isEmpty
                        ? 'Type a name for quick khata'
                        : 'Use "$_quickName" for Quick Khata',
                    style: const TextStyle(
                      color: AppTheme.primaryCyan,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              const Divider(),
              Expanded(
                child: shown.isEmpty
                    ? const Center(
                        child: Text(
                          'No customers found.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (context, index) {
                          final c = shown[index];
                          final isSelected = selected != null &&
                              (selected.key == c.key ||
                                  selected.id == c.id);
                          return ListTile(
                            leading: const Icon(
                              CupertinoIcons.person,
                              color: AppTheme.textSecondary,
                            ),
                            title: Text(
                              c.name,
                              style: const TextStyle(
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            subtitle: c.phone.isNotEmpty
                                ? Text(
                                    c.phone,
                                    style: const TextStyle(
                                      color: AppTheme.textSecondary,
                                    ),
                                  )
                                : null,
                            trailing: isSelected
                                ? const Icon(
                                    CupertinoIcons.checkmark_circle_fill,
                                    color: AppTheme.primaryCyan,
                                  )
                                : null,
                            onTap: () => setState(() => _explicit = c),
                          );
                        },
                      ),
              ),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: selected == null
                      ? null
                      : () => Navigator.pop(context, selected),
                  child: Text(
                    selected == null
                        ? 'Pick a customer first'
                        : 'Use ${selected.name}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DetailSection extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _DetailSection({
    required this.title,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: AppTheme.titleMedium,
        ),
        const SizedBox(height: AppTheme.spacingM),
        ...children,
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isBold;
  final bool isNegative;

  const _DetailRow(
    this.label,
    this.value, {
    this.isBold = false,
    this.isNegative = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTheme.spacingS),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: (isBold ? AppTheme.titleMedium : AppTheme.bodyMedium)
                .copyWith(color: AppTheme.textSecondary),
          ),
          Text(
            isNegative ? '-$value' : value,
            style: (isBold ? AppTheme.titleMedium : AppTheme.bodyMedium)
                .copyWith(
              color: isNegative ? AppTheme.errorRed : AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final SaleItem item;

  const _ItemRow({required this.item});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppTheme.spacingS),
      padding: const EdgeInsets.all(AppTheme.spacingM),
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        border: Border.all(color: AppTheme.borderColor),
        borderRadius: BorderRadius.circular(AppTheme.radiusS),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // Flexible + ellipsis (v2.7.203): a long category
                    // squeezed the product name to a few characters.
                    if (item.productCategory != null && item.productCategory!.isNotEmpty)
                      Flexible(
                        child: Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.backgroundLight,
                          border: Border.all(color: AppTheme.borderColor),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          item.productCategory!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.labelSmall.copyWith(fontSize: 10, color: AppTheme.textSecondary),
                        ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        item.productName,
                        style: AppTheme.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                // Wrap (v2.7.203): barcode + qty/price overflowed
                // this row on ordinary data; wrapping keeps both
                // values fully visible.
                Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  children: [
                    if (item.productBarcode != null)
                      Text(
                        'Barcode: ${item.productBarcode}',
                        style: AppTheme.bodySmall.copyWith(fontSize: 11, color: AppTheme.textTertiary),
                      ),
                    Text(
                      'Qty: ${item.quantity} × ${AppDateUtils.formatCurrency(item.price)}',
                      style: AppTheme.bodySmall.copyWith(color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            AppDateUtils.formatCurrency(item.total),
            style: AppTheme.titleMedium.copyWith(fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
          ),
        ],
      ),
    );
  }
}
