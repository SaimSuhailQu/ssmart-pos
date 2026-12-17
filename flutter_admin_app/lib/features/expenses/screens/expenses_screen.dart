import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/pending_write_dialog.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/widgets/app_error_widget.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_empty_state.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/liquid_scaffold.dart';
import 'package:ssmart_pos_admin/core/widgets/shakable.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/success_overlay.dart';
import 'package:ssmart_pos_admin/core/widgets/swipe_to_delete.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/expense.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});

  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedCategory = 'ALL';

  /// Created once in initState and reused by the StreamBuilder:
  /// creating it in build() would resubscribe — and replay every
  /// expense — on every rebuild. Pull-to-refresh swaps in a fresh
  /// instance via setState; never .first-probe the live one.
  late Stream<List<ExpenseModel>> _expensesStream;

  @override
  void initState() {
    super.initState();
    _expensesStream = context.read<FirebaseService>().getExpensesStream();
  }

  Future<void> _refreshExpenses() async {
    setState(() {
      _expensesStream = context.read<FirebaseService>().getExpensesStream();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final firebaseService = context.read<FirebaseService>();

    return LiquidScaffold(
      graphiteAmbience: true,
      appBar: AppBar(
        title: const Text('Expense Counter'),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.add_circled, color: GraphiteTheme.platinum),
            tooltip: 'Log Expense',
            onPressed: () => _showAddExpenseDialog(context),
          ),
        ],
      ),
      floatingActionButton: Container(
        decoration: GraphiteTheme.primaryButtonDecoration,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _showAddExpenseDialog(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.plus, color: GraphiteTheme.graphiteDeep, size: 20),
                  const SizedBox(width: 8),
                  Text('Log Expense', style: GraphiteTheme.primaryButtonText.copyWith(fontSize: 14)),
                ],
              ),
            ),
          ),
        ),
      ),
      body: ValueListenableBuilder<int>(
        // Pending outbox (v2.7.183): rebuild when a write is queued
        // or flushed, so pending rows appear and vanish with the
        // outbox. The StreamBuilder inside keeps its stream.
        valueListenable: context.read<FirebaseService>().outboxVersion,
        builder: (context, _, __) => StreamBuilder<List<ExpenseModel>>(
        initialData: firebaseService.cachedExpenses,
        stream: _expensesStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
            return const ShimmerList(itemCount: 6, itemHeight: 96);
          }

          if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
            return AppErrorWidget(
              message: 'Failed to load expenses: ${snapshot.error}',
              onRetry: () => setState(() {}),
            );
          }

          final allExpenses = snapshot.data ?? [];
          final categories = {'ALL', ...allExpenses.map((e) => e.category.trim()).where((c) => c.isNotEmpty)}.toList();

          final q = _searchQuery.trim().toLowerCase();
          final tokens = q.split(RegExp(r'\s+'));

          final filteredExpenses = allExpenses.where((e) {
            if (q.isNotEmpty) {
              final searchable = '${e.description} ${e.category} ${e.loggedBy} ${e.amount.toStringAsFixed(0)}'.toLowerCase();
              final matchesQuery = tokens.every((t) => searchable.contains(t));
              if (!matchesQuery) return false;
            }

            if (_selectedCategory != 'ALL' && e.category.trim().toLowerCase() != _selectedCategory.toLowerCase()) {
              return false;
            }

            return true;
          }).toList();

          // Pending outbox rows (v2.7.183): expenses saved offline
          // merge into the displayed list AND into the totals below —
          // a pending expense counts in the shown total at once,
          // marked Pending, never reported as saved. A pending row
          // whose expense already landed on the server shows once, as
          // the server row (and its amount is never counted twice).
          final pendingById = <String, PendingWrite>{};
          final pendingModels = <ExpenseModel>[];
          final allPendingModels = <ExpenseModel>[];
          // Every pending expense, for the banner decision dialog
          // (v2.7.205) — including any the list filter hides.
          final pendingExpenseItems = context
              .read<FirebaseService>()
              .pendingForKind(PendingWriteKind.expense);
          {
            // No skip for an empty expense id, a missing display
            // row, or an id the server already holds (v2.7.205):
            // an item counted in the totals must render a tappable
            // row. A landed copy clears on the next flush.
            for (final p in pendingExpenseItems) {
              final expenseId = p.payload['expenseId']?.toString() ?? '';
              final row = p.displayRowOrFallback();
              final model = ExpenseModel.fromJson(
                  expenseId.isEmpty ? p.key : expenseId, row);
              allPendingModels.add(model);
              if (q.isNotEmpty) {
                final searchable =
                    '${model.description} ${model.category} ${model.loggedBy} ${model.amount.toStringAsFixed(0)}'
                        .toLowerCase();
                if (!tokens.every((t) => searchable.contains(t))) continue;
              }
              if (_selectedCategory != 'ALL' &&
                  model.category.trim().toLowerCase() !=
                      _selectedCategory.toLowerCase()) {
                continue;
              }
              if (expenseId.isNotEmpty) pendingById[expenseId] = p;
              pendingById[model.key] = p;
              pendingById[p.key] = p;
              pendingModels.add(model);
            }
          }
          // Pending-inclusive totals (v2.7.183): the hero shows the
          // filtered total when a search/category is active, else the
          // full total; both include their pending share, with the
          // Pending marker next to the figure while any is inside it.
          final totalExpenses = allExpenses.fold<double>(
                  0, (sum, e) => sum + e.amount) +
              allPendingModels.fold<double>(0, (sum, e) => sum + e.amount);
          final filteredTotal = filteredExpenses.fold<double>(
                  0, (sum, e) => sum + e.amount) +
              pendingModels.fold<double>(0, (sum, e) => sum + e.amount);
          final shownPendingTotal =
              (_searchQuery.isNotEmpty || _selectedCategory != 'ALL')
                  ? pendingModels.fold<double>(0, (sum, e) => sum + e.amount)
                  : allPendingModels.fold<double>(
                      0, (sum, e) => sum + e.amount);
          // Pending first (they are the newest), then the server rows.
          final displayedExpenses = [...pendingModels, ...filteredExpenses];

          return Column(
            children: [
              // Hero Summary Header — Noir Graphite Card
              Container(
                margin: const EdgeInsets.all(AppTheme.spacingM),
                padding: const EdgeInsets.all(AppTheme.spacingL),
                decoration: GraphiteTheme.platinumCardDecoration,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (_searchQuery.isNotEmpty || _selectedCategory != 'ALL' ? 'FILTERED EXPENSES' : 'TOTAL EXPENSES').toUpperCase(),
                            style: GraphiteTheme.eyebrow,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text('Rs. ', style: GraphiteTheme.heroCurrency),
                                Text(
                                  AppDateUtils.formatAmount(_searchQuery.isNotEmpty || _selectedCategory != 'ALL' ? filteredTotal : totalExpenses),
                                  style: GraphiteTheme.heroAmount.copyWith(
                                    fontSize: 36,
                                    color: GraphiteTheme.errorRed,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Pending-inclusive total (v2.7.183): the
                          // figure above already counts pending
                          // expenses — this marker says so until they
                          // land.
                          if (shownPendingTotal > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Includes ${AppDateUtils.formatCurrency(shownPendingTotal)} pending — not yet on the server',
                                style: const TextStyle(
                                    color: AppTheme.warningOrange,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: GraphiteTheme.platinumFaint,
                        borderRadius: BorderRadius.circular(AppTheme.radiusM),
                        border: Border.all(color: GraphiteTheme.cardBorder),
                      ),
                      child: const Icon(CupertinoIcons.money_dollar_circle_fill, color: GraphiteTheme.errorRed, size: 28),
                    ),
                  ],
                ),
              ),

              // Search Bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
                child: TextField(
                  controller: _searchController,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Search expenses by description, category, amount...',
                    hintStyle: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                    prefixIcon: const Icon(CupertinoIcons.search, size: 20, color: AppTheme.textSecondary),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(CupertinoIcons.clear_circled_solid, size: 18, color: Colors.white54),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _searchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppTheme.radiusM), borderSide: const BorderSide(color: AppTheme.borderColor)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(AppTheme.radiusM), borderSide: const BorderSide(color: AppTheme.borderColor)),
                  ),
                  onChanged: (val) => setState(() => _searchQuery = val),
                ),
              ),

              // Category Filter Chips
              if (categories.length > 1)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SizedBox(
                    height: 34,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
                      scrollDirection: Axis.horizontal,
                      itemCount: categories.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (ctx, idx) {
                        final cat = categories[idx];
                        final isSel = _selectedCategory.toLowerCase() == cat.toLowerCase();
                        return ChoiceChip(
                          label: Text(
                            cat,
                            style: GraphiteTheme.pillText(filled: isSel).copyWith(
                              color: isSel ? GraphiteTheme.graphiteDeep : GraphiteTheme.slate,
                            ),
                          ),
                          selected: isSel,
                          selectedColor: GraphiteTheme.platinum,
                          backgroundColor: GraphiteTheme.cardSurface,
                          side: BorderSide(
                            color: isSel ? GraphiteTheme.platinum : GraphiteTheme.cardBorder,
                          ),
                          onSelected: (_) {
                            Haptics.select();
                            setState(() => _selectedCategory = cat);
                          },
                        );
                      },
                    ),
                  ),
                ),

              // Pending outbox banner (v2.7.183; decision dialog
              // v2.7.205): tap opens retry / send anyway / discard.
              if (pendingExpenseItems.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppTheme.spacingM, 0, AppTheme.spacingM, 8),
                  child: InkWell(
                    onTap: () => showPendingBannerAction(
                        context, pendingExpenseItems),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.warningOrange.withValues(alpha: 0.15),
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
                              pendingBannerText(
                                count: pendingExpenseItems.length,
                                heldCount:
                                    pendingHeldCount(pendingExpenseItems),
                                singularNoun: 'expense',
                                pluralNoun: 'expenses',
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

              // Expense List
              Expanded(
                child: displayedExpenses.isEmpty
                    ? GraphiteEmptyState(
                        icon: allExpenses.isEmpty
                            ? CupertinoIcons.creditcard
                            : CupertinoIcons.search,
                        title: allExpenses.isEmpty
                            ? 'No Expenses Logged'
                            : 'No Matching Expenses',
                        message: allExpenses.isEmpty
                            ? 'Tap the Log Expense button above to record your store overhead and operational payouts.'
                            : 'Try adjusting your search keywords or switching category filters.',
                        iconColor: GraphiteTheme.platinum,
                        actionLabel: allExpenses.isEmpty ? null : 'Reset Filters',
                        actionIcon: CupertinoIcons.arrow_counterclockwise,
                        onAction: allExpenses.isEmpty
                            ? null
                            : () {
                                setState(() {
                                  _searchController.clear();
                                  _searchQuery = '';
                                  _selectedCategory = 'ALL';
                                });
                              },
                      )
                    : RefreshIndicator(
                        onRefresh: _refreshExpenses,
                        child: ListView.separated(
                          physics:
                              const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.only(
                          left: AppTheme.spacingM,
                          right: AppTheme.spacingM,
                          bottom: AppTheme.spacingXL * 2,
                        ),
                        itemCount: displayedExpenses.length,
                        separatorBuilder: (_, __) => const SizedBox(height: AppTheme.spacingS),
                        itemBuilder: (context, index) {
                          final expense = displayedExpenses[index];
                          // Pending outbox row (v2.7.183): not on the
                          // server yet — no swipe-delete, no edit, tap
                          // opens Retry / Discard.
                          final pendingItem = pendingById[expense.key] ??
                              pendingById[expense.id.toString()];
                          if (pendingItem != null) {
                            return _pendingExpenseCard(
                                context, expense, pendingItem);
                          }
                          final formattedDate = AppDateUtils.formatDateTime(DateTime.parse(expense.date));

                          return SwipeToDelete(
                            key: ValueKey('expense_${expense.id}'),
                            onDelete: () =>
                                _confirmDeleteExpense(context, expense),
                            child: StaggeredEntrance(
                              delay: Duration(milliseconds: (index % 12) * 35),
                              child: Container(
                          padding: const EdgeInsets.all(AppTheme.spacingM),
                          decoration: BoxDecoration(
                            color: GraphiteTheme.graphiteCard,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: GraphiteTheme.cardBorder),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: const BoxDecoration(
                                  color: GraphiteTheme.platinumFaint,
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(CupertinoIcons.arrow_down_right, color: GraphiteTheme.errorRed, size: 20),
                              ),
                              const SizedBox(width: AppTheme.spacingM),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      expense.description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: GraphiteTheme.bodyStrong,
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: GraphiteTheme.cardSurface,
                                              border: Border.all(color: GraphiteTheme.cardBorder),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              expense.category,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GraphiteTheme.captionPlatinum.copyWith(fontSize: 10),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Flexible(
                                          child: Text(
                                            formattedDate,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GraphiteTheme.body.copyWith(color: GraphiteTheme.slateDim, fontSize: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: Text(
                                      AppDateUtils.formatCurrency(expense.amount),
                                      maxLines: 1,
                                      style: GraphiteTheme.metricValue.copyWith(
                                        color: GraphiteTheme.errorRed,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(CupertinoIcons.pencil, color: GraphiteTheme.slate, size: 18),
                                    onPressed: () => _showAddExpenseDialog(context, expense),
                                  ),
                                  IconButton(
                                    icon: const Icon(CupertinoIcons.trash, color: GraphiteTheme.slateDim, size: 18),
                                    onPressed: () => _confirmDeleteExpense(context, expense),
                                  ),
                                ],
                              ),
                            ],
                          ),
                            ),
                          ),
                        );
                        },
                        ),
                      ),
              ),
            ],
          );
        },
        ),
      ),
    );
  }

  /// Pending outbox row (v2.7.183): amber border + Pending chip, no
  /// swipe-delete, no edit — tap opens Retry / Discard. Mirrors the
  /// server row's layout so the list reads the same.
  Widget _pendingExpenseCard(
    BuildContext context,
    ExpenseModel expense,
    PendingWrite item,
  ) {
    final formattedDate =
        AppDateUtils.formatDateTime(DateTime.parse(expense.date));
    return GestureDetector(
      onTap: () => showPendingWriteDialog(context, item),
      child: Container(
        padding: const EdgeInsets.all(AppTheme.spacingM),
        decoration: BoxDecoration(
          color: GraphiteTheme.graphiteCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: AppTheme.warningOrange.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: const BoxDecoration(
                color: GraphiteTheme.platinumFaint,
                shape: BoxShape.circle,
              ),
              child: const Icon(CupertinoIcons.arrow_down_right,
                  color: GraphiteTheme.errorRed, size: 20),
            ),
            const SizedBox(width: AppTheme.spacingM),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          expense.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GraphiteTheme.bodyStrong,
                        ),
                      ),
                      const SizedBox(width: 8),
                      pendingChip(
                        duplicateSuspected: item.duplicateSuspected,
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: GraphiteTheme.cardSurface,
                            border: Border.all(
                                color: GraphiteTheme.cardBorder),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            expense.category,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GraphiteTheme.captionPlatinum
                                .copyWith(fontSize: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          formattedDate,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GraphiteTheme.body.copyWith(
                              color: GraphiteTheme.slateDim, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    AppDateUtils.formatCurrency(expense.amount),
                    maxLines: 1,
                    style: GraphiteTheme.metricValue.copyWith(
                      color: GraphiteTheme.errorRed,
                      fontSize: 16,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showAddExpenseDialog(BuildContext context, [ExpenseModel? expense]) {
    final isEdit = expense != null;
    final amountCtrl = TextEditingController(
        text: isEdit ? expense.amount.toStringAsFixed(0) : '');
    final descCtrl =
        TextEditingController(text: isEdit ? expense.description : '');
    final catCtrl =
        TextEditingController(text: isEdit ? expense.category : 'General');
    final shakeCtrl = ShakeController();
    // Payment method (v2.7.25): how the expense was paid. Cash
    // reduces the drawer; an online method reduces the online
    // balance instead. 'Cash (Previous Day)' (v2.7.44) pays from
    // saved / previous-day cash: it deducts from the Cash Pool and
    // never affects today's sale. Legacy rows carry no method and
    // read as Cash.
    // v2.7.96: 'Cash (Previous Day)' is no longer an item of its own
    // — the selector below asks Today's / Yesterday's cash whenever
    // the method is cash.
    const methods = [
      'Cash',
      'Bank Transfer',
      'JazzCash',
      'EasyPaisa',
      'Card',
      'Cheque',
    ];
    // Old stored value 'Cash (Tomorrow)' opens as the saved-cash
    // method, so editing an old record never silently resets it to
    // Cash.
    final storedMethod = isEdit
        ? (expense.paymentMethod.trim().toLowerCase() == 'cash (tomorrow)'
            ? 'Cash (Previous Day)'
            : expense.paymentMethod)
        : 'Cash';
    var method = isEdit
        ? (isPreviousDayCashMethod(storedMethod)
            ? 'Cash'
            : (methods.contains(storedMethod) ? storedMethod : 'Cash'))
        : 'Cash';
    // v2.7.96: the cash source, kept apart from the dropdown value so
    // a saved-cash expense still opens on its saved source.
    var cashSource = isEdit && isPreviousDayCashMethod(storedMethod)
        ? CashSource.saved
        : CashSource.today;
    // Today already has a saved Daily Closing: a new payout
    // defaults to the saved-cash source — never edit the closing.
    // Fail-open: a slow or failed load leaves the dialog as it was.
    final closingsFuture = context
        .read<FirebaseService>()
        .getDailyClosingsStream()
        .first
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () => const <DailyClosingModel>[],
        );
    var defaultApplied = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => FutureBuilder<List<DailyClosingModel>>(
        future: closingsFuture,
        builder: (ctx, snap) {
          final closed =
              snap.hasData ? closedDays(snap.data!) : <DateTime>{};
          final now = DateTime.now();
          final todayClosed =
              closed.contains(DateTime(now.year, now.month, now.day));
          if (snap.hasData && !defaultApplied) {
            defaultApplied = true;
            if (!isEdit && todayClosed) cashSource = CashSource.saved;
          }
          return Shakable(
            controller: shakeCtrl,
        child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          top: 20,
          left: 20,
          right: 20,
        ),
        child: SingleChildScrollView(
          child: StatefulBuilder(
            builder: (ctx, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    isEdit ? 'Edit Expense' : 'Log Business Expense',
                    style: GraphiteTheme.bodyStrong.copyWith(fontSize: 18),
                  ),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle, color: GraphiteTheme.slate),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: amountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(labelText: 'Expense Amount (PKR)', prefixIcon: Icon(CupertinoIcons.money_dollar)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: descCtrl,
                textCapitalization: TextCapitalization.sentences,
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(labelText: 'Description / Purpose', prefixIcon: Icon(CupertinoIcons.pencil)),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: catCtrl,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(color: AppTheme.textPrimary),
                decoration: const InputDecoration(labelText: 'Category (e.g. Rent, Utilities, Refreshments)', prefixIcon: Icon(CupertinoIcons.folder)),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: method,
                style: const TextStyle(color: AppTheme.textPrimary),
                dropdownColor: AppTheme.surfaceDark,
                decoration: const InputDecoration(
                  labelText: 'Paid via',
                  prefixIcon: Icon(CupertinoIcons.creditcard),
                ),
                items: methods
                    .map((m) => DropdownMenuItem(
                          value: m,
                          child: Text(displayPaymentMethod(m)),
                        ))
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => method = value);
                },
              ),
              // v2.7.96: a cash expense asks its source — today's cash
              // or yesterday's (saved) cash — before saving. Non-cash
              // methods hide the selector.
              if (method == 'Cash')
                CashSourceSelector(
                  value: cashSource,
                  onChanged: (source) => setState(() => cashSource = source),
                ),
              if (todayClosed && !isEdit) ...[
                const SizedBox(height: 8),
                const Text(
                  'A Daily Closing is already saved for today. Cash (Saved / Prev. Day) is recommended — never edit the closing.',
                  style: TextStyle(
                    color: AppTheme.warningOrange,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (method == 'Cash' && cashSource == CashSource.saved)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    "Paid from previous days' cash or after today's closing — deducts from Cash Pool, not from today's drawer.",
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (method == 'Cash' &&
                  cashSource == CashSource.today &&
                  todayClosed &&
                  !isEdit)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    "Only use if paid before counting today's closing, or reduce today's closing cash by this amount.",
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              Container(
                width: double.infinity,
                height: 48,
                decoration: GraphiteTheme.primaryButtonDecoration,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () async {
                      final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
                      final desc = descCtrl.text.trim();
                      final cat = catCtrl.text.trim().isEmpty ? 'General' : catCtrl.text.trim();

                      if (amount <= 0 || desc.isEmpty) {
                        Haptics.error();
                        shakeCtrl.shake();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Please enter an amount and description')),
                        );
                        return;
                      }

                      // v2.7.96: a cash expense stores its source.
                      final effectiveMethod = method == 'Cash'
                          ? cashMethodForSource(cashSource)
                          : method;
                      // v2.7.96 pile guard: a yesterday's-cash expense
                      // larger than the saved-cash pile warns instead
                      // of silently driving the pile negative. An edit
                      // adds the old amount back — it is already
                      // counted in the loaded pile when it was saved.
                      if (isPreviousDayCashMethod(effectiveMethod)) {
                        final expenseDay = isEdit
                            ? DateTime.tryParse(
                                  expense.timestamp.replaceAll(' ', 'T'),
                                ) ??
                                DateTime.now()
                            : DateTime.now();
                        final pile = await loadAvailableSavedCashPile(
                          context.read<FirebaseService>(),
                          expenseDay,
                        );
                        if (pile != null) {
                          final effectivePile = pile +
                              (isEdit &&
                                      isPreviousDayCashMethod(
                                        expense.paymentMethod,
                                      )
                                  ? expense.amount
                                  : 0);
                          if (!await confirmSavedCashPile(
                            context,
                            amount: amount,
                            pile: effectivePile,
                          )) {
                            return;
                          }
                        }
                      }

                      // v2.7.141: the sheet snaps shut first; the save
                      // runs after it. One expense id for the whole save,
                      // so a retry after a stalled write cannot
                      // double-add the expense; an edit writes the same
                      // row, so its retry is safe too.
                      final expenseId = isEdit
                          ? null
                          : DateTime.now().millisecondsSinceEpoch.toString();
                      await completeSheetSave<void>(
                        sheetContext: ctx,
                        screenContext: context,
                        savingMessage:
                            isEdit ? 'Saving expense…' : 'Recording expense…',
                        savedMessage: isEdit
                            ? 'Expense updated'
                            : 'Expense recorded',
                        failedMessage: 'Could not save the expense',
                        save: () async {
                          final fb = context.read<FirebaseService>();
                          if (isEdit) {
                            // Node key, not the numeric id: desktop-written
                            // rows live under a different key than their
                            // stored id, and updating under the id missed.
                            await fb.updateExpense(
                              id: expense.dbKey,
                              amount: amount,
                              description: desc,
                              category: cat,
                              paymentMethod: effectiveMethod,
                            );
                          } else {
                            await fb.addExpense(
                              amount: amount,
                              description: desc,
                              category: cat,
                              loggedBy: 'Mobile Admin',
                              paymentMethod: effectiveMethod,
                              expenseId: expenseId,
                            );
                          }
                        },
                      );
                    },
                    child: Center(
                      child: Text(isEdit ? 'Save Changes' : 'Record Expense',
                          style: GraphiteTheme.primaryButtonText),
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
        },
      ),
    );
  }

  /// Confirm dialog + delete. Returns true only when the expense was
  /// actually deleted, so the swipe-to-delete row dismisses on success
  /// and snaps back on cancel or failure.
  Future<bool> _confirmDeleteExpense(BuildContext context, ExpenseModel expense) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Expense?'),
        content: Text('Are you sure you want to delete expense of ${AppDateUtils.formatCurrency(expense.amount)}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    try {
      await context.read<FirebaseService>().deleteExpense(expense.dbKey);
    } catch (e) {
      if (!context.mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to delete expense: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return false;
    }
    if (!context.mounted) return true;
    showSuccessOverlay(context, message: 'Expense deleted');
    return true;
  }
}
