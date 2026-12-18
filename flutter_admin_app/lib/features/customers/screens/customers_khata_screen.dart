import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/brain/brain_khata_photo.dart';
import 'package:ssmart_pos_admin/core/commands/ai_interpreter.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/checkout_tx.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/debouncer.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/quick_khata.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/utils/whatsapp_helper.dart';
import 'package:ssmart_pos_admin/core/widgets/app_error_widget.dart';
import 'package:ssmart_pos_admin/core/widgets/demo_mode_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/shakable.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/success_overlay.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_empty_state.dart';
import 'package:ssmart_pos_admin/core/widgets/liquid_scaffold.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/customer_khata_details_sheet.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/khata_batch_paste_sheet.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/khata_photo_picker.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/khata_photo_review_sheet.dart';
import 'package:ssmart_pos_admin/features/customers/widgets/promote_repair_sheet.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';

/// One picked line in the Khata Entry dialog's Items mode: either a
/// catalog snapshot at add time (catalog price + stock cap) or a
/// GENERAL line (v2.7.34: free-form name + rate, no catalog product,
/// no stock effect). Mirrors checkout's cart cap rule for catalog
/// lines: qty can never exceed the stock seen when the item was
/// added. General lines have no cap and never create a catalog
/// record, never touch stock, and never enter the picker.
class _KhataItemLine {
  final Product? product;
  final String name;
  final double unitPrice;
  final int? stockCap;
  int quantity;

  _KhataItemLine.catalog({required Product product, this.quantity = 1})
      : product = product,
        name = product.name,
        unitPrice = product.price,
        stockCap = product.stock;

  _KhataItemLine.general({
    required this.name,
    required this.unitPrice,
    this.quantity = 1,
  })  : product = null,
        stockCap = null;

  bool get isGeneral => product == null;

  double get lineTotal => quantity * unitPrice;
}

class CustomersKhataScreen extends StatefulWidget {
  /// When set (e.g. from the day-udhaar verification list), the list
  /// opens pre-filtered to this search text so the customer's ledger
  /// is one tap away. The user can clear it like any typed search.
  final String? initialSearch;

  const CustomersKhataScreen({super.key, this.initialSearch});

  @override
  State<CustomersKhataScreen> createState() => _CustomersKhataScreenState();
}

class _CustomersKhataScreenState extends State<CustomersKhataScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  // Keystroke filter updates wait for a typing pause (v2.7.81):
  // re-filtering the full customer + ledger lists on every keystroke
  // stuttered.
  final Debouncer _searchDebouncer = Debouncer();

  /// Created once in initState and reused by the StreamBuilder:
  /// creating it in build() would resubscribe — and replay the whole
  /// customer list — on every rebuild. Pull-to-refresh swaps in a
  /// fresh instance via setState; never .first-probe the live one
  /// (that is the dashboard double-listen bug).
  late Stream<List<CustomerModel>> _customersStream;

  /// Quick (name-only) ledgers, enumerated from the khata tree.
  late Stream<List<QuickKhataLedger>> _quickStream;

  /// Every khata entry across all customers (tombstone-filtered):
  /// Phase 5 aging badges, the Overdue filter and the WhatsApp
  /// breakdown all derive from this one read. Created once, like the
  /// streams above, for the same resubscribe reason.
  late Stream<List<KhataCashEntry>> _allKhataStream;

  /// Phase 5 Overdue filter: when on, only 30d+ rows show, longest
  /// waiting first. Off restores the existing order.
  bool _overdueOnly = false;

  /// The photo bytes of a khata page whose read failed, kept so the
  /// error SnackBar's Retry re-reads the same photo (never retakes).
  List<int>? _keptPhotoBytes;

  /// Pending outbox (v2.7.183): the list balances are pending-
  /// inclusive (a wasool deducts at once, marked Pending), so the
  /// screen rebuilds whenever the outbox changes — a queue, a flush,
  /// or a discard moves the figures. The streams are created once
  /// and are not resubscribed by the rebuild.
  late final ValueNotifier<int> _outboxVersion;
  VoidCallback? _outboxListener;

  @override
  void initState() {
    super.initState();
    final preset = widget.initialSearch?.trim() ?? '';
    if (preset.isNotEmpty) {
      _searchController.text = preset;
      _searchQuery = preset;
    }
    _customersStream = context.read<FirebaseService>().getCustomersStream();
    _quickStream =
        context.read<FirebaseService>().getQuickKhataLedgersStream();
    _allKhataStream =
        context.read<FirebaseService>().getAllKhataEntriesStream();
    _outboxVersion = context.read<FirebaseService>().outboxVersion;
    _outboxListener = () {
      if (mounted) setState(() {});
    };
    _outboxVersion.addListener(_outboxListener!);
  }

  Future<void> _refreshCustomers() async {
    setState(() {
      _customersStream =
          context.read<FirebaseService>().getCustomersStream();
      _quickStream =
          context.read<FirebaseService>().getQuickKhataLedgersStream();
      _allKhataStream =
          context.read<FirebaseService>().getAllKhataEntriesStream();
    });
  }

  /// Batch khata paste (v2.7.204): paste comma-separated lines
  /// (Name, Amount[, Date[, Note]]) to add many khata entries at
  /// once. The sheet previews and resolves every name first;
  /// nothing writes until Confirm, and the save reports on this
  /// screen after the sheet dismisses.
  Future<void> _showBatchKhataPaste() async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => KhataBatchPasteSheet(screenContext: context),
    );
  }

  /// Photograph a paper khata page from the list (v2.7.161): no
  /// person is known here, so every group on the page is matched —
  /// or picked — on the confirm card, each to its own ledger.
  Future<void> _photographKhataPage() async {
    final bytes = await pickKhataPhotoImage(context);
    if (bytes == null || !mounted) return;
    await _readKhataPhoto(bytes);
  }

  /// Run the vision read on [bytes] and open the confirm card. A
  /// failure shows an error SnackBar with a Retry that re-reads the
  /// kept bytes — the photo is never retaken for a read failure. No
  /// AI key saved is a plain message, never a silent nothing. The
  /// reading indicator closes via its own held controller (.151).
  Future<void> _readKhataPhoto(List<int> bytes) async {
    final svc = context.read<FirebaseService>();
    _keptPhotoBytes = bytes;
    final indicator = ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        duration: Duration(seconds: 30),
        content: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: GraphiteTheme.platinum,
              ),
            ),
            SizedBox(width: 10),
            Text('Reading the khata page…'),
          ],
        ),
      ),
    );
    KhataPhotoRead? read;
    Object? failure;
    try {
      read = await AiCommandInterpreter.readKhataPhoto(bytes);
    } catch (e) {
      failure = e;
    }
    indicator.close();
    if (!mounted) return;
    if (read == null && failure == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Add your Gemini or NVIDIA key in Settings → AI Settings to read photos.'),
          backgroundColor: GraphiteTheme.errorRed,
        ),
      );
      return;
    }
    if (failure != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not read the page — $failure'),
          backgroundColor: GraphiteTheme.errorRed,
          action: SnackBarAction(
            label: 'Retry',
            textColor: GraphiteTheme.platinum,
            onPressed: () {
              final kept = _keptPhotoBytes;
              if (kept != null) _readKhataPhoto(kept);
            },
          ),
        ),
      );
      return;
    }
    // The customer list for matching: the cached stream value, or
    // one bounded read when the stream has not emitted yet.
    var all = svc.cachedCustomers ?? <CustomerModel>[];
    if (all.isEmpty) {
      try {
        all = await svc
            .getCustomersStream()
            .first
            .timeout(const Duration(seconds: 5));
      } catch (_) {
        all = <CustomerModel>[];
      }
      if (!mounted) return;
    }
    // The review sheet pops itself on Confirm (completeSheetSave)
    // and reports the save on this screen; the streams re-emit the
    // new entries, so there is nothing to do with the result here.
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => KhataPhotoReviewSheet(
        allCustomers: all,
        read: read!,
        photoBytes: bytes,
        screenContext: context,
      ),
    );
  }

  @override
  void dispose() {
    if (_outboxListener != null) {
      _outboxVersion.removeListener(_outboxListener!);
    }
    _searchDebouncer.cancel();
    _searchController.dispose();
    super.dispose();
  }

  String _digitsOnly(String s) => s.replaceAll(RegExp(r'\D'), '');

  /// Total udhaar (what customers owe). Only positive balances count:
  /// a customer with credit (overpaid / negative ledger value) must not
  /// cancel out real debt — the headline previously showed e.g. PKR -7808.
  double _totalUdhaar(List<CustomerModel> customers) {
    return customers.fold<double>(0, (sum, c) => sum + (c.balance > 0 ? c.balance : 0));
  }

  /// Fire-and-report wrapper: surfaces silent CRUD failures instead of
  /// swallowing them (root cause of "nothing happens" delete/edit reports).
  Future<void> _runCrud(Future<void> Function() op, String successMsg) async {
    try {
      await op();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(successMsg), backgroundColor: AppTheme.successGreen),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Action failed: $e'),
          backgroundColor: AppTheme.errorRed,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final firebaseService = context.read<FirebaseService>();

    return LiquidScaffold(
      graphiteAmbience: true,
      appBar: AppBar(
        // Short title: with the back button + two actions, the longer
        // "Customer Khata & CRM" ellipsized at larger text scales.
        title: const Text('Customer Khata'),
        // Test-mode banner: pinned under the title bar while the list
        // scrolls (zero height when test mode is off).
        bottom: const DemoModeBanner(),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.camera_fill, color: GraphiteTheme.platinum),
            tooltip: 'Photograph khata page',
            onPressed: () => _photographKhataPage(),
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.bolt_fill, color: GraphiteTheme.platinum),
            tooltip: 'Quick khata (name only)',
            onPressed: () => _showQuickKhataDialog(context),
          ),
          IconButton(
            icon: const Icon(CupertinoIcons.person_add_solid, color: GraphiteTheme.platinum),
            tooltip: 'Add New Customer',
            onPressed: () => _showCustomerDialog(context, null),
          ),
          PopupMenuButton<String>(
            icon: const Icon(CupertinoIcons.ellipsis_vertical, color: GraphiteTheme.slate),
            onSelected: (val) {
              if (val == 'clear_khata') {
                _confirmClearAllKhata(context);
              } else if (val == 'repair_promoted') {
                _showPromoteRepairSheet(context);
              }
            },
            itemBuilder: (ctx) => [
              const PopupMenuItem(
                value: 'repair_promoted',
                child: Row(
                  children: [
                    Icon(CupertinoIcons.wrench, color: GraphiteTheme.platinum, size: 18),
                    SizedBox(width: 8),
                    Text('Repair promoted ledgers', style: TextStyle(color: GraphiteTheme.ink, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'clear_khata',
                child: Row(
                  children: [
                    Icon(CupertinoIcons.trash, color: GraphiteTheme.errorRed, size: 18),
                    SizedBox(width: 8),
                    Text('Reset / Clear All Khata', style: TextStyle(color: GraphiteTheme.errorRed, fontSize: 13, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: Container(
        decoration: GraphiteTheme.floatingButtonDecoration,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => _showCustomerDialog(context, null),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.plus_app, color: GraphiteTheme.platinum, size: 20),
                  const SizedBox(width: 8),
                  Text('Add Customer', style: GraphiteTheme.floatingButtonText.copyWith(fontSize: 14)),
                ],
              ),
            ),
          ),
        ),
      ),
      body: StreamBuilder<List<CustomerModel>>(
        initialData: firebaseService.cachedCustomers,
        stream: _customersStream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
            return const Padding(
              padding: EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
              child: ShimmerList(itemCount: 5, itemHeight: 170),
            );
          }

          if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
            return AppErrorWidget(
              message: 'Failed to load customers: ${snapshot.error}',
              onRetry: () => setState(() {}),
            );
          }

          final customers = snapshot.data ?? [];
          // Quick ledgers ride a second stream nested here (not a
          // combined stream) so a quick-ledger event never
          // resubscribes the customer list.
          return StreamBuilder<List<QuickKhataLedger>>(
            stream: _quickStream,
            builder: (context, quickSnap) {
              final quickLedgers = quickSnap.data ?? [];
              final quickByKey = <String, QuickKhataLedger>{
                for (final l in quickLedgers) l.key: l,
              };
              // One row per person: a stray `customers/<quickKey>` record
              // shares its key with the real quick ledger and would
              // otherwise render a second, nameless "Customer" card and
              // double-count the headline total. The ledger row wins.
              final rows = QuickKhata.mergeRows(
                customers: customers,
                ledgers: quickLedgers,
              );
              // Pending-inclusive list balances (v2.7.183): a pending
              // wasool deducts from the card and from TOTAL UDHAAR at
              // once, marked Pending — the same helper as the detail
              // sheet, so list and detail can never disagree. The
              // screen rebuilds on outbox changes (listener in
              // initState), so a queue, a flush or a discard moves
              // the figures at once.
              final pendingByCustomer = <String, List<PendingWrite>>{};
              for (final p in firebaseService.pendingOutbox) {
                if (p.customerId.isEmpty) continue;
                (pendingByCustomer[p.customerId] ??= []).add(p);
              }
              final pendingCustomerKeys = pendingByCustomer.keys.toSet();
              final totalPendingCount = pendingByCustomer.values
                  .fold<int>(0, (sum, items) => sum + items.length);
              final displayedRows = rows.map((c) {
                final delta = pendingKhataDelta(
                    pendingByCustomer[c.dbKey] ?? const []);
                return delta == 0
                    ? c
                    : c.copyWith(balance: c.balance + delta);
              }).toList();
              final totalKhata = _totalUdhaar(displayedRows);

              final q = _searchQuery.trim().toLowerCase();
              final digitsQuery = _digitsOnly(q);
              final tokens = q.split(RegExp(r'\s+'));

              final filtered = displayedRows.where((c) {
            if (q.isEmpty) return true;
            final cDigits = _digitsOnly(c.phone);
            final searchable = '${c.name} ${c.phone} ${c.email}'.toLowerCase();
            final matchesText = tokens.every((t) => searchable.contains(t));
            final matchesPhone = digitsQuery.isNotEmpty && cDigits.contains(digitsQuery);
            return matchesText || matchesPhone;
          }).toList();

          // One scrollable: the PKR total card AND the search box
          // scroll away above the list. Nothing stays pinned except
          // the AppBar: scrolling must move everything above the
          // list, totals card and search included.
          return RefreshIndicator(
            onRefresh: _refreshCustomers,
            child: StreamBuilder<List<KhataCashEntry>>(
              stream: _allKhataStream,
              builder: (context, khataSnap) {
                // Phase 5 aging + WhatsApp breakdown, from ONE
                // tombstone-filtered read of every khata entry. Until
                // the first event lands the maps are empty: no badges
                // and no breakdown, never a wrong one. The overdue
                // filter waits for the same read (an empty map means
                // "not overdue", so a stale filter can briefly show
                // no rows on a slow first load).
                final now = DateTime.now();
                final byCustomer =
                    <String, List<Map<String, dynamic>>>{};
                for (final e
                    in khataSnap.data ?? const <KhataCashEntry>[]) {
                  (byCustomer[e.customerId] ??= []).add({
                    'type': e.type,
                    'amount': e.amount,
                    'timestamp': e.timestamp,
                  });
                }
                final lastPaymentByKey = <String, DateTime?>{};
                final totalsByKey = <String,
                    ({double totalUdhaar, double totalWasool})>{};
                for (final entry in byCustomer.entries) {
                  lastPaymentByKey[entry.key] =
                      lastKhataPaymentDate(entry.value);
                  totalsByKey[entry.key] =
                      khataLedgerTotals(entry.value);
                }
                final visible = _overdueOnly
                    ? overdueKhataRowsFirst<CustomerModel>(
                        rows: filtered,
                        lastPaymentByKey: lastPaymentByKey,
                        keyOf: (c) => c.dbKey,
                        balanceOf: (c) => c.balance,
                        nameOf: (c) => c.name,
                        now: now,
                      )
                    : filtered;
                final overdueCount =
                    overdueKhataRowsFirst<CustomerModel>(
                  rows: displayedRows,
                  lastPaymentByKey: lastPaymentByKey,
                  keyOf: (c) => c.dbKey,
                  balanceOf: (c) => c.balance,
                  nameOf: (c) => c.name,
                  now: now,
                ).length;
                return CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
              // Hero Metric Card — Noir Graphite Signature Styling
              SliverToBoxAdapter(
                child: Container(
                margin: const EdgeInsets.all(AppTheme.spacingM),
                padding: const EdgeInsets.all(AppTheme.spacingL),
                decoration: GraphiteTheme.platinumCardDecoration,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'TOTAL UDHAAR (LOAN)',
                            style: GraphiteTheme.eyebrow,
                            // Two lines: the full label was ellipsised
                            // to "TOTAL CUSTOMER UDHAAR (L…" on narrow
                            // phones next to the book icon.
                            maxLines: 2,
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
                                  AppDateUtils.formatAmount(totalKhata),
                                  style: GraphiteTheme.heroAmount.copyWith(
                                    fontSize: 36,
                                    // Udhaar due = bad → red; nothing owed → slate.
                                    color: totalKhata > 0 ? GraphiteTheme.errorRed : GraphiteTheme.slate,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          // Pending-inclusive total (v2.7.183): the
                          // figure above already counts pending entries.
                          if (totalPendingCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Includes $totalPendingCount pending ${totalPendingCount == 1 ? 'entry' : 'entries'} — not yet on the server',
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
                      child: const Icon(CupertinoIcons.book_fill, color: GraphiteTheme.platinum, size: 28),
                    ),
                  ],
                ),
                ),
              ),

              // Search Box — scrolls away with the rest of the
              // header, like everything above the list.
              SliverToBoxAdapter(
                child: Container(
                    color: Colors.transparent,
                    padding: const EdgeInsets.fromLTRB(
                      AppTheme.spacingM,
                      0,
                      AppTheme.spacingM,
                      AppTheme.spacingM,
                    ),
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      height: 36,
                      child: CupertinoSearchTextField(
                        controller: _searchController,
                        placeholder: 'Search name, phone or quick khata...',
                        onChanged: (value) {
                          _searchDebouncer(() {
                            if (!mounted) return;
                            setState(() {
                              _searchQuery = value;
                            });
                          });
                        },
                        onSuffixTap: () {
                          _searchDebouncer.cancel();
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                          });
                        },
                      ),
                    ),
                  ),
              ),

              // Batch khata paste (v2.7.204): paste comma-separated
              // lines to add many entries at once. Scrolls away
              // with the header, like the search box above it.
              SliverToBoxAdapter(
                child: Container(
                  color: Colors.transparent,
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.spacingM,
                    0,
                    AppTheme.spacingM,
                    AppTheme.spacingS,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryTeal,
                        side: BorderSide(
                          color: AppTheme.primaryTeal.withValues(alpha: 0.5),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(CupertinoIcons.doc_on_clipboard,
                          size: 16),
                      label: const Text(
                        'Batch khata paste — add many at once',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      onPressed: _showBatchKhataPaste,
                    ),
                  ),
                ),
              ),

              // Phase 5 Overdue filter: one tap shows only 30d+
              // balances, longest waiting first. Scrolls away with
              // the header, like the search box above it.
              SliverToBoxAdapter(
                child: Container(
                  color: Colors.transparent,
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.spacingM,
                    0,
                    AppTheme.spacingM,
                    AppTheme.spacingS,
                  ),
                  child: Row(
                    children: [
                      FilterChip(
                        label: Text(
                          'Overdue (30d+)'
                          '${overdueCount > 0 ? ' · $overdueCount' : ''}',
                        ),
                        selected: _overdueOnly,
                        onSelected: (val) {
                          setState(() => _overdueOnly = val);
                        },
                        selectedColor:
                            AppTheme.errorRed.withValues(alpha: 0.2),
                        checkmarkColor: AppTheme.errorRed,
                        labelStyle: TextStyle(
                          color: _overdueOnly
                              ? AppTheme.errorRed
                              : GraphiteTheme.slate,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                        side: BorderSide(
                          color: _overdueOnly
                              ? AppTheme.errorRed.withValues(alpha: 0.5)
                              : GraphiteTheme.cardBorder,
                        ),
                      ),
                      if (_overdueOnly) ...[
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Longest waiting first',
                            style: TextStyle(
                              color: GraphiteTheme.slate,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              // Customers List
              if (visible.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: GraphiteEmptyState(
                        icon: rows.isEmpty
                            ? CupertinoIcons.person_2
                            : CupertinoIcons.search,
                        title: rows.isEmpty
                            ? 'No Khata Records'
                            : _overdueOnly
                                ? 'No Overdue Customers'
                                : 'No Matching Customers',
                        message: rows.isEmpty
                            ? 'Customers registered at your POS cash counter, added to the ledger, or quick khata names will appear here.'
                            : _overdueOnly
                                ? 'No customer with a balance has gone 30+ days since their last payment.'
                                : 'No customer or quick khata matches your name or phone number search.',
                        iconColor: GraphiteTheme.platinum,
                        actionLabel:
                            rows.isEmpty ? null : 'Clear Search & Filter',
                        actionIcon: CupertinoIcons.arrow_counterclockwise,
                        onAction: rows.isEmpty
                            ? null
                            : () {
                                setState(() {
                                  _searchController.clear();
                                  _searchQuery = '';
                                  _overdueOnly = false;
                                });
                              },
                      )
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.only(
                    left: AppTheme.spacingM,
                    right: AppTheme.spacingM,
                    bottom: AppTheme.spacingXL * 2,
                  ),
                  sliver: SliverList.separated(
                    itemCount: visible.length,
                        separatorBuilder: (_, __) => const SizedBox(height: AppTheme.spacingS),
                        itemBuilder: (context, index) {
                          final item = visible[index];
                          // The card shows the pending-inclusive
                          // balance, but the detail sheet and the
                          // add-entry dialog must receive the CONFIRMED
                          // customer: the sheet adds the pending delta
                          // itself, and the dialog's currentBalance is
                          // the pre-entry confirmed figure. Passing the
                          // adjusted row would double the pending delta
                          // wherever the sheet falls back to the stored
                          // balance (empty ledger).
                          final confirmedItem = rows.firstWhere(
                            (c) => c.dbKey == item.dbKey,
                            orElse: () => item,
                          );
                          final hasDebt = item.balance > 0;
                          final hasCredit = item.balance < 0;
                          final isQuick =
                              quickByKey.containsKey(item.dbKey);
                          final quickLedger = quickByKey[item.dbKey];
                          // Phase 5 aging: days since the last PAYMENT
                          // entry on this ledger. No payment date means
                          // no badge (never a wrong one); zero/credit
                          // balances never age.
                          final agingBand = khataAgingBand(
                            balance: item.balance,
                            lastPaymentDate: lastPaymentByKey[item.dbKey],
                            now: now,
                          );
                          final agingLabel =
                              khataAgingBadgeLabel(agingBand);

                          return StaggeredEntrance(
                            delay: Duration(milliseconds: (index % 12) * 20),
                            child: Container(
                          decoration: BoxDecoration(
                            // v2.7.217: same graphite surface as the
                            // dashboard cards, faintly translucent so
                            // the background reads in the gaps; red
                            // stays on the due amount/badge only, not
                            // the card frame.
                            color: GraphiteTheme.graphiteCard
                                .withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: GraphiteTheme.cardBorder,
                              width: 1,
                            ),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _showKhataDetailsSheet(context, confirmedItem, quickLedger: quickLedger),
                            child: Padding(
                              padding: const EdgeInsets.all(AppTheme.spacingM),
                              child: Column(
                                children: [
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      CircleAvatar(
                                        backgroundColor: hasDebt
                                            ? GraphiteTheme.redAccent.withValues(alpha: 0.12)
                                            : GraphiteTheme.platinumFaint,
                                        child: Icon(
                                          CupertinoIcons.person_fill,
                                          color: hasDebt ? GraphiteTheme.redAccent : GraphiteTheme.platinum,
                                        ),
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
                                                    item.name,
                                                    style: GraphiteTheme.bodyStrong,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                if (isQuick)
                                                  Container(
                                                    margin: const EdgeInsets.only(right: 4),
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(
                                                      color: GraphiteTheme.platinumFaint,
                                                      borderRadius: BorderRadius.circular(8),
                                                      border: Border.all(color: GraphiteTheme.cardBorder),
                                                    ),
                                                    child: const Text('Quick', style: TextStyle(color: GraphiteTheme.platinum, fontSize: 10, fontWeight: FontWeight.bold)),
                                                  ),
                                                const Icon(CupertinoIcons.chevron_right, size: 14, color: GraphiteTheme.slateDim),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              isQuick
                                                  ? 'Quick khata \u2022 No customer record'
                                                  : (item.phone.isNotEmpty ? item.phone : 'No Phone Listed'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GraphiteTheme.body.copyWith(color: GraphiteTheme.slate, fontSize: 12),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              isQuick
                                                  ? '${quickLedger!.entryCount} entries \u2022 Tap for statement'
                                                  : 'Loyalty Points: ${item.points}',
                                              style: GraphiteTheme.captionPlatinum.copyWith(fontSize: 10),
                                            ),
                                          ],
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
                                              AppDateUtils.formatCurrency(item.balance),
                                              maxLines: 1,
                                              style: GraphiteTheme.metricValue.copyWith(
                                                color: hasDebt
                                                    ? GraphiteTheme.redAccent
                                                    : hasCredit
                                                        ? GraphiteTheme.slate
                                                        : GraphiteTheme.platinumLight,
                                                fontSize: 18,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: hasDebt
                                                  ? GraphiteTheme.redAccent.withValues(alpha: 0.12)
                                                  : GraphiteTheme.platinumFaint,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Text(
                                              hasDebt
                                                  ? 'Udhaar Due'
                                                  : hasCredit
                                                      ? 'Advance / Credit'
                                                      : 'Cleared',
                                              style: TextStyle(
                                                color: hasDebt
                                                    ? GraphiteTheme.redAccent
                                                    : GraphiteTheme.slate,
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          // Pending-inclusive card balance
                                          // (v2.7.183): this customer's
                                          // shown balance already counts
                                          // their pending entries.
                                          if (pendingCustomerKeys
                                              .contains(item.dbKey))
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                  top: 4),
                                              child: Container(
                                                padding: const EdgeInsets
                                                    .symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: AppTheme
                                                      .warningOrange
                                                      .withValues(
                                                          alpha: 0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                          10),
                                                  border: Border.all(
                                                      color: AppTheme
                                                          .warningOrange
                                                          .withValues(
                                                              alpha: 0.4)),
                                                ),
                                                child: const Text(
                                                  'Pending',
                                                  style: TextStyle(
                                                    color: AppTheme
                                                        .warningOrange,
                                                    fontSize: 10,
                                                    fontWeight:
                                                        FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          // Phase 5 aging badge: banded
                                          // days since last payment.
                                          // 30d+ is red (overdue).
                                          if (agingLabel != null) ...[
                                            const SizedBox(height: 4),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: (agingBand == KhataAgingBand.thirtyDays
                                                        ? AppTheme.errorRed
                                                        : agingBand == KhataAgingBand.fifteenDays
                                                            ? AppTheme.warningOrange
                                                            : GraphiteTheme.slate)
                                                    .withValues(alpha: 0.12),
                                                borderRadius: BorderRadius.circular(10),
                                              ),
                                              child: Text(
                                                agingBand == KhataAgingBand.thirtyDays
                                                    ? 'OVERDUE $agingLabel'
                                                    : '$agingLabel unpaid',
                                                style: TextStyle(
                                                  color: agingBand == KhataAgingBand.thirtyDays
                                                      ? AppTheme.errorRed
                                                      : agingBand == KhataAgingBand.fifteenDays
                                                          ? AppTheme.warningOrange
                                                          : GraphiteTheme.slate,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 16, color: GraphiteTheme.cardBorder),
                                  // Wrap keeps every action reachable on narrow
                                  // screens; the old fixed Row pushed the delete
                                  // icon past the card edge (half-clipped trash).
                                  Wrap(
                                    alignment: WrapAlignment.end,
                                    spacing: 2,
                                    runSpacing: 0,
                                    children: [
                                      // WhatsApp Reminder button
                                      if (item.phone.isNotEmpty)
                                        TextButton.icon(
                                          icon: const Icon(CupertinoIcons.chat_bubble_2_fill, size: 15, color: Color(0xFF25D366)),
                                          label: const Text('WhatsApp', style: TextStyle(color: Color(0xFF25D366), fontSize: 12, fontWeight: FontWeight.bold)),
                                          onPressed: () async {
                                            // Phase 5: the reminder
                                            // carries the formatted
                                            // balance breakdown (Total
                                            // Udhaar / Total Wasool /
                                            // Current balance) when
                                            // this ledger's entries
                                            // loaded; without them it
                                            // falls back to the
                                            // single-balance message.
                                            final totals =
                                                totalsByKey[item.dbKey];
                                            final success = await WhatsAppHelper.sendCustomerKhataReminder(
                                              customer: item,
                                              totalUdhaar: totals?.totalUdhaar,
                                              totalWasool: totals?.totalWasool,
                                            );
                                            if (!context.mounted) return;
                                            if (!success) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Could not open WhatsApp app')),
                                              );
                                            }
                                          },
                                        ),
                                      // Record Wasool / Udhaar button
                                      TextButton.icon(
                                        icon: const Icon(CupertinoIcons.money_dollar_circle, size: 16, color: GraphiteTheme.platinum),
                                        label: const Text('Loan Entry', style: TextStyle(color: GraphiteTheme.platinum, fontSize: 12, fontWeight: FontWeight.bold)),
                                        onPressed: () => _showKhataTransactionDialog(context, confirmedItem),
                                      ),
                                      // Edit Customer button — quick
                                      // ledgers offer promotion instead:
                                      // there is no customer record to edit.
                                      if (isQuick)
                                        TextButton.icon(
                                          icon: const Icon(CupertinoIcons.person_crop_circle_badge_plus, size: 15, color: GraphiteTheme.platinum),
                                          label: const Text('Make customer', style: TextStyle(color: GraphiteTheme.platinum, fontSize: 12, fontWeight: FontWeight.bold)),
                                          onPressed: () => _showPromoteDialog(context, quickLedger!),
                                        )
                                      else
                                        TextButton.icon(
                                          icon: const Icon(CupertinoIcons.pencil, size: 15, color: GraphiteTheme.slate),
                                          label: const Text('Edit', style: TextStyle(color: GraphiteTheme.slate, fontSize: 12)),
                                          onPressed: () => _showCustomerDialog(context, item),
                                        ),
                                      // Delete button — visualSize keeps the icon
                                      // from being clipped by the card's rounded edge.
                                      IconButton(
                                        icon: const Icon(CupertinoIcons.trash, size: 15, color: GraphiteTheme.errorRed),
                                        onPressed: () => isQuick
                                            ? _confirmDeleteQuickLedger(context, quickLedger!)
                                            : _confirmDeleteCustomer(context, item),
                                        tooltip: 'Delete',
                                        padding: const EdgeInsets.symmetric(horizontal: 6),
                                        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                                        visualDensity: VisualDensity.compact,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          ),
                          );
                        },
                      ),
              ),
            ],
            );
              },
            ),
          );
            },
          );
        },
      ),
    );
  }

  void _showKhataDetailsSheet(BuildContext context, CustomerModel customer, {QuickKhataLedger? quickLedger}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => CustomerKhataDetailsSheet(
        customer: customer,
        onAddEntry: () => _showKhataTransactionDialog(context, customer),
        onPromote: quickLedger == null
            ? null
            : () => _showPromoteDialog(context, quickLedger),
      ),
    );
  }

  void _showCustomerDialog(BuildContext context, CustomerModel? customer) {
    final isEditing = customer != null;
    // v2.7.157: one key per dialog for a new customer, minted here
    // (not per save attempt) — the service verifies the write and a
    // retry with the same key writes the same node, so a retried save
    // can never duplicate the customer. An edit reuses its key.
    final String customerKey = customer?.key ??
        DateTime.now().millisecondsSinceEpoch.toString();
    final nameCtrl = TextEditingController(text: customer?.name ?? '');
    final phoneCtrl = TextEditingController(text: customer?.phone ?? '');
    final emailCtrl = TextEditingController(text: customer?.email ?? '');
    final pointsCtrl = TextEditingController(text: customer?.points != null ? customer!.points.toString() : '0');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          top: 20,
          left: 20,
          right: 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  isEditing ? 'Edit Customer' : 'Add New Customer',
                  style: AppTheme.headlineMedium.copyWith(color: AppTheme.primaryTeal),
                ),
                IconButton(
                  icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: nameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Customer Full Name', prefixIcon: Icon(CupertinoIcons.person)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone Number (Optional, WhatsApp)', prefixIcon: Icon(CupertinoIcons.phone)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: emailCtrl,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email Address (Optional)', prefixIcon: Icon(CupertinoIcons.mail)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: pointsCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Loyalty Points', prefixIcon: Icon(CupertinoIcons.star)),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryTeal,
                  foregroundColor: Colors.black,
                ),
                icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                label: Text(isEditing ? 'Update Customer' : 'Save Customer', style: const TextStyle(fontWeight: FontWeight.bold)),
                onPressed: () async {
                  final name = nameCtrl.text.trim();
                  final phone = phoneCtrl.text.trim();
                  final email = emailCtrl.text.trim();
                  final points = int.tryParse(pointsCtrl.text.trim()) ?? 0;

                  // v2.7.168: a name is required; a phone number is
                  // not. Identity is (record key + name) — phone is
                  // never an identity key — so a customer with no
                  // number is a full customer like any other, and
                  // blocking the save on a missing phone pushed
                  // phoneless people into the promote path instead.
                  if (name.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('A name is required')),
                    );
                    return;
                  }

                  // Warnings, never blocks: a duplicate name/phone may be
                  // a genuine second record, and a placeholder phone may
                  // be all the shop knows. The cashier can save anyway.
                  final warnings = <String>[];
                  final existing = context
                          .read<FirebaseService>()
                          .cachedCustomers ??
                      <CustomerModel>[];
                  final phoneDigits = _digitsOnly(phone);
                  for (final c in existing) {
                    if (isEditing && c.dbKey == customer!.dbKey) continue;
                    if (c.name.trim().toLowerCase() ==
                        name.toLowerCase()) {
                      warnings.add(
                          'A customer named "$name" already exists.');
                      break;
                    }
                  }
                  if (phoneDigits.isNotEmpty) {
                    for (final c in existing) {
                      if (isEditing && c.dbKey == customer!.dbKey) continue;
                      final otherDigits = _digitsOnly(c.phone);
                      if (otherDigits.isNotEmpty &&
                          otherDigits == phoneDigits) {
                        warnings.add(
                            'Phone $phone is already used by ${c.name}.');
                        break;
                      }
                    }
                  }
                  // A missing phone is not a placeholder warning: the
                  // customer simply has no number. Only a non-empty
                  // phone that does not look real warns.
                  if (phone.isNotEmpty && !isRealCustomerPhone(phone)) {
                    warnings.add(
                        'Phone "$phone" looks like a placeholder — WhatsApp receipts and phone matching will not work for this customer.');
                  }
                  if (warnings.isNotEmpty) {
                    final proceed = await showDialog<bool>(
                      context: context,
                      builder: (dialogCtx) => AlertDialog(
                        backgroundColor: AppTheme.surfaceDark,
                        title: const Text('Check before saving'),
                        content: Text(warnings.join('\n\n')),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogCtx, false),
                            child: const Text('Go back'),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryTeal),
                            onPressed: () => Navigator.pop(dialogCtx, true),
                            child: const Text('Save anyway'),
                          ),
                        ],
                      ),
                    );
                    if (proceed != true) return;
                    if (!context.mounted) return;
                  }

                  // v2.7.141: the sheet snaps shut first (keyboard
                  // dismissed, dismiss awaited); the save runs after
                  // it, so its stream rebuilds cannot jank the close.
                  await dismissSheetPromptly(ctx);
                  await _runCrud(
                    () => context.read<FirebaseService>().saveCustomer(
                      id: customer?.id.toString(),
                      key: customerKey,
                      name: name,
                      phone: phone,
                      email: email,
                      balance: customer?.balance ?? 0,
                      points: points,
                    ),
                    isEditing ? 'Customer "$name" updated!' : 'Customer "$name" added!',
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Type toggle for the khata entry dialog. ChoiceChip clipped the long
  /// labels ("Give Loan (Udhaar)" / "Cash Received (Wasool)") because its
  /// internal checkmark + padding overflow the half-width slot at 360px.
  /// This keeps the same look (pill, red/green fill + checkmark when
  /// selected) but the label is an Expanded + FittedBox, so it shrinks to
  /// fit instead of clipping — the full wording is always visible.
  Widget _khataTypeToggle({
    required String label,
    required bool selected,
    required Color selectedColor,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (!selected) onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? selectedColor : AppTheme.cardBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected ? selectedColor : GraphiteTheme.cardBorder,
          ),
        ),
        child: Row(
          children: [
            if (selected) ...[
              const Icon(CupertinoIcons.check_mark, size: 16),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.center,
                child: Text(label, maxLines: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Money / Items switch at the top of the khata entry dialog. Items
  /// mode records catalog goods on credit without a bill (Udhaar only);
  /// Money mode is the original amount + payment-method entry.
  Widget _entryModeSegment({
    required String entryMode,
    required void Function(String) onSelect,
  }) {
    Widget segment(String mode, String label) {
      final selected = entryMode == mode;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!selected) onSelect(mode);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? GraphiteTheme.cardBorderHi
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontWeight:
                    selected ? FontWeight.bold : FontWeight.normal,
                color:
                    selected ? GraphiteTheme.ink : GraphiteTheme.slate,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: GraphiteTheme.cardBorder),
      ),
      child: Row(
        children: [
          segment('MONEY', 'Money'),
          Container(width: 1, height: 22, color: GraphiteTheme.cardBorder),
          segment('ITEMS', 'Items'),
        ],
      ),
    );
  }

  /// Adds a catalog product to the Items-mode lines, enforcing the SAME
  /// stock cap checkout uses: qty can never exceed the stock on hand,
  /// and out-of-stock items are refused with the limit named.
  void _addKhataItemLine(
    StateSetter setModalState,
    List<_KhataItemLine> lines,
    Product product,
    BuildContext context,
  ) {
    final existingIndex = lines.indexWhere((l) =>
        !l.isGeneral &&
        ((product.id != 0 && l.product!.id == product.id) ||
            (product.barcode.isNotEmpty &&
                l.product!.barcode == product.barcode)));
    final inLines = existingIndex >= 0 ? lines[existingIndex].quantity : 0;
    if (inLines >= product.stock) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            product.stock <= 0
                ? '"${product.name}" is out of stock.'
                : 'Only ${product.stock} of "${product.name}" in stock — already added.',
          ),
          backgroundColor: AppTheme.errorRed,
        ),
      );
      return;
    }
    setModalState(() {
      if (existingIndex >= 0) {
        lines[existingIndex].quantity += 1;
      } else {
        lines.add(_KhataItemLine.catalog(product: product));
      }
    });
  }

  /// One picked line in Items mode: name + unit price, qty stepper
  /// capped at the stock seen at add time for catalog lines (general
  /// lines have no cap), line total, remove button.
  Widget _khataItemLineRow(
    StateSetter setModalState,
    List<_KhataItemLine> lines,
    _KhataItemLine line,
    BuildContext context,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  line.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: GraphiteTheme.ink),
                ),
                Text(
                  '${AppDateUtils.formatCurrency(line.unitPrice)} each${line.isGeneral ? ' · General' : ''}',
                  style: const TextStyle(color: GraphiteTheme.slate, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            iconSize: 16,
            icon: const Icon(CupertinoIcons.minus),
            onPressed: () {
              setModalState(() {
                if (line.quantity > 1) {
                  line.quantity -= 1;
                } else {
                  lines.remove(line);
                }
              });
            },
          ),
          // Wider cells + one line each (v2.7.203): qty >= 100 and
          // a six-figure line total wrapped mid-number in the old
          // 24/64dp boxes; the Expanded name absorbs the difference.
          SizedBox(
            width: 32,
            child: Text(
              '${line.quantity}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            iconSize: 16,
            icon: const Icon(CupertinoIcons.plus),
            onPressed: () {
              // General lines have no stock cap; catalog lines stop
              // at the stock seen when the item was added.
              if (!line.isGeneral && line.quantity >= (line.stockCap ?? 0)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Only ${line.stockCap} of "${line.name}" in stock.'),
                    backgroundColor: AppTheme.errorRed,
                  ),
                );
                return;
              }
              setModalState(() => line.quantity += 1);
            },
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: 96,
            child: Text(
              AppDateUtils.formatCurrency(line.lineTotal),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 28, height: 28),
            iconSize: 15,
            icon: const Icon(CupertinoIcons.xmark, color: GraphiteTheme.slate),
            onPressed: () => setModalState(() => lines.remove(line)),
          ),
        ],
      ),
    );
  }

  void _showKhataTransactionDialog(BuildContext context, CustomerModel customer) {
    // v2.7.141: the screen's context, captured BEFORE the sheet opens.
    // Inside the sheet the StatefulBuilder's builder parameter is also
    // named `context` and shadows this one — every post-save result
    // must use [screenContext], never the sheet's own context (it is
    // unmounted by the pop, which made the old success/error feedback
    // dead code).
    final screenContext = context;
    final firebaseService = context.read<FirebaseService>();
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final shakeCtrl = ShakeController();
    String type = 'LOAN'; // LOAN (Udhaar Diya) or PAYMENT (Wasool)
    // Payment method for the entry (default Cash, as before). Non-cash
    // methods flow through khataEntryMovesCash in Daily Cash: a Wasool
    // by bank/wallet adds no drawer cash, and a non-cash Udhaar is not
    // a cash loan out of the drawer.
    String paymentMethod = 'Cash';
    // v2.7.96: the cash source for a MONEY loan — today's cash or
    // yesterday's (saved) cash. Wasool never asks (it stays in today's
    // cash-in); Items mode never asks (goods on credit, no cash moves).
    CashSource cashSource = CashSource.today;
    // v2.7.97: which credit this Wasool repays — 'older' (previous
    // days' credit, the usual case) or 'today' (credit given today).
    // Asked on every Wasool entry, cash AND online; the same-day
    // Wasool counts in today's sale, the older one never does.
    // Defaults 'older': most Wasool is old credit.
    String wasoolFor = 'older';
    // v2.7.115: whether this Wasool arrived as Cash (offline) or
    // Online — asked on every Wasool entry, next to the today/older
    // question (the shopkeeper's word 2026-12-08 23:51 PKT: "the
    // wasool sometimes is online"). Null until picked: a Wasool is
    // never silently defaulted to Cash. Cash Wasool goes to the cash
    // buckets, online Wasool to the online buckets.
    String? wasoolChannel;
    // The online channel, when the Wasool is online. Defaults to the
    // bank transfer — the usual online route.
    String wasoolOnlineMethod = 'Bank Transfer';

    // Items mode: goods given on credit without going through Make
    // Bill. The catalog stream is created here (not in build) so the
    // sheet does not resubscribe on every keystroke; entering Items
    // mode swaps in a fresh instance (see the mode switch below),
    // because the picker StreamBuilder unmounts in Money mode and a
    // single-subscription stream cannot be listened to twice.
    String entryMode = 'MONEY'; // MONEY or ITEMS
    final List<_KhataItemLine> itemLines = [];
    String itemQuery = '';
    final itemSearchCtrl = TextEditingController();
    Stream<List<Product>> productsStream =
        context.read<FirebaseService>().getProductsStream();
    final cachedProducts = context.read<FirebaseService>().cachedProducts;

    // Book date for the entry (v2.7.34): today by default, changeable
    // to any previous day, never a future one (same cap as the vendor
    // backdate pickers). The whole entry — Money or Items — counts on
    // the picked day's card. Today stays null at save time (now-stamp,
    // as before); a picked past date goes through as the book date.
    final now = DateTime.now();
    DateTime entryDate = DateTime(now.year, now.month, now.day);
    // Today stays null at save time (now-stamp, as before); a picked
    // past date goes through as the book date.
    DateTime? bookDate() {
      final today = DateTime(now.year, now.month, now.day);
      return entryDate == today ? null : entryDate;
    }

    String _entryDateLabel(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    // General-item fields (Items mode): free-form name + qty + rate,
    // no catalog product behind the line.
    final generalNameCtrl = TextEditingController();
    final generalQtyCtrl = TextEditingController(text: '1');
    final generalRateCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Shakable(
          controller: shakeCtrl,
          child: Container(
          decoration: const BoxDecoration(
            color: AppTheme.surfaceDark,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + AppTheme.spacingL,
            top: AppTheme.spacingL,
            left: AppTheme.spacingL,
            right: AppTheme.spacingL,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text('Khata Entry: ${customer.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: GraphiteTheme.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    IconButton(icon: const Icon(CupertinoIcons.xmark_circle_fill, color: AppTheme.textSecondary), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                const SizedBox(height: AppTheme.spacingM),
                // Entry date — shared by Money and Items: the entry
                // counts on this day's card.
                InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: entryDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now(),
                      builder: (context, child) {
                        return Theme(
                          data: Theme.of(context).copyWith(
                            colorScheme: const ColorScheme.dark(
                              primary: AppTheme.primaryBlue,
                              surface: AppTheme.surfaceDark,
                              onSurface: AppTheme.textPrimary,
                            ),
                          ),
                          child: child!,
                        );
                      },
                    );
                    if (picked != null) {
                      setModalState(() => entryDate = DateTime(picked.year, picked.month, picked.day));
                    }
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(CupertinoIcons.calendar, size: 18, color: AppTheme.primaryBlue),
                            const SizedBox(width: 10),
                            Text(
                              'Entry date: ${_entryDateLabel(entryDate)}',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        const Text(
                          'Change',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.primaryBlue,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppTheme.spacingM),
                _entryModeSegment(
                  entryMode: entryMode,
                  onSelect: (mode) => setModalState(() {
                    entryMode = mode;
                    if (mode == 'ITEMS') {
                      // Fresh single-subscription stream per entry
                      // into Items mode: the picker StreamBuilder
                      // unmounts in Money mode, and re-listening to
                      // the same instance throws "Stream has already
                      // been listened to". A new instance replays the
                      // catalog from the shared collection, and the
                      // abandoned instance's subscription was already
                      // cancelled on unmount, so nothing leaks.
                      productsStream = context
                          .read<FirebaseService>()
                          .getProductsStream();
                    }
                  }),
                ),
                const SizedBox(height: AppTheme.spacingM),
                if (entryMode == 'MONEY') ...[
                Row(
                  children: [
                    Expanded(
                      child: _khataTypeToggle(
                        label: 'Cash Given (Udhaar Out)',
                        selected: type == 'LOAN',
                        selectedColor: GraphiteTheme.redAccent,
                        onTap: () {
                          Haptics.select();
                          setModalState(() => type = 'LOAN');
                        },
                      ),
                    ),
                    const SizedBox(width: AppTheme.spacingS),
                    Expanded(
                      child: _khataTypeToggle(
                        label: 'Cash Received (Wasool)',
                        selected: type == 'PAYMENT',
                        selectedColor: AppTheme.successGreen,
                        onTap: () {
                          Haptics.select();
                          setModalState(() => type = 'PAYMENT');
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppTheme.spacingM),
                TextField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: GraphiteTheme.ink, fontSize: 18, fontWeight: FontWeight.bold),
                  decoration: const InputDecoration(labelText: 'Amount (PKR)', prefixIcon: Icon(CupertinoIcons.money_dollar)),
                ),
                const SizedBox(height: AppTheme.spacingM),
                TextField(
                  controller: noteCtrl,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: const InputDecoration(labelText: 'Description / Notes (Optional)', prefixIcon: Icon(CupertinoIcons.doc_text)),
                ),
                // v2.7.115: Wasool asks Cash or Online explicitly —
                // the loan dropdown below is hidden for Wasool, and
                // no Wasool is ever silently stored as Cash. The
                // online channel picker appears once Online is
                // picked; Cash needs no further choice.
                if (type == 'PAYMENT') ...[
                  const SizedBox(height: AppTheme.spacingM),
                  const Text(
                    'Wasool received as',
                    style: TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppTheme.spacingS),
                  Row(
                    children: [
                      Expanded(
                        child: _khataTypeToggle(
                          label: 'Cash',
                          selected: wasoolChannel == 'cash',
                          selectedColor: AppTheme.successGreen,
                          onTap: () {
                            Haptics.select();
                            setModalState(() => wasoolChannel = 'cash');
                          },
                        ),
                      ),
                      const SizedBox(width: AppTheme.spacingS),
                      Expanded(
                        child: _khataTypeToggle(
                          label: 'Online',
                          selected: wasoolChannel == 'online',
                          selectedColor: AppTheme.successGreen,
                          onTap: () {
                            Haptics.select();
                            setModalState(() => wasoolChannel = 'online');
                          },
                        ),
                      ),
                    ],
                  ),
                  if (wasoolChannel == 'online') ...[
                    const SizedBox(height: AppTheme.spacingM),
                    DropdownButtonFormField<String>(
                      initialValue: wasoolOnlineMethod,
                      dropdownColor: AppTheme.surfaceDark,
                      style: const TextStyle(color: GraphiteTheme.ink),
                      decoration: InputDecoration(
                        labelText: 'Online method',
                        prefixIcon: const Icon(CupertinoIcons.creditcard),
                        filled: true,
                        fillColor: AppTheme.cardBackground,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: GraphiteTheme.cardBorder),
                        ),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'Bank Transfer', child: Text('Bank Transfer / Online')),
                        DropdownMenuItem(value: 'JazzCash / EasyPaisa', child: Text('JazzCash / EasyPaisa')),
                        DropdownMenuItem(value: 'Card', child: Text('Card')),
                      ],
                      onChanged: (val) {
                        if (val != null) setModalState(() => wasoolOnlineMethod = val);
                      },
                    ),
                  ],
                ],
                if (type == 'LOAN') ...[
                const SizedBox(height: AppTheme.spacingM),
                DropdownButtonFormField<String>(
                  initialValue: paymentMethod,
                  dropdownColor: AppTheme.surfaceDark,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    labelText: 'Payment Method',
                    prefixIcon: const Icon(CupertinoIcons.creditcard),
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: GraphiteTheme.cardBorder),
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                    DropdownMenuItem(value: 'Bank Transfer', child: Text('Bank Transfer / Online')),
                    DropdownMenuItem(value: 'JazzCash / EasyPaisa', child: Text('JazzCash / EasyPaisa')),
                    DropdownMenuItem(value: 'Card', child: Text('Card')),
                  ],
                  onChanged: (val) {
                    if (val != null) setModalState(() => paymentMethod = val);
                  },
                ),
                ],
                // v2.7.96: a cash loan asks its source — today's cash or
                // yesterday's (saved) cash — before saving. Wasool
                // never asks; non-cash methods hide the selector.
                if (type == 'LOAN' && paymentMethod == 'Cash')
                  CashSourceSelector(
                    value: cashSource,
                    onChanged: (source) =>
                        setModalState(() => cashSource = source),
                  ),
                // v2.7.97: every Wasool asks which credit it repays —
                // today's or older — cash AND online. Same-day Wasool
                // counts in today's sale; older Wasool is old-debt
                // recovery and never counts. Default older: most
                // Wasool is old credit. One tap to change.
                if (type == 'PAYMENT') ...[
                  const SizedBox(height: AppTheme.spacingS),
                  const Text(
                    'This wasool is for',
                    style: TextStyle(
                      color: GraphiteTheme.slate,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppTheme.spacingS),
                  Row(
                    children: [
                      Expanded(
                        child: _khataTypeToggle(
                          label: 'Today’s credit',
                          selected: wasoolFor == 'today',
                          selectedColor: AppTheme.successGreen,
                          onTap: () {
                            Haptics.select();
                            setModalState(() => wasoolFor = 'today');
                          },
                        ),
                      ),
                      const SizedBox(width: AppTheme.spacingS),
                      Expanded(
                        child: _khataTypeToggle(
                          label: 'Older credit',
                          selected: wasoolFor == 'older',
                          selectedColor: GraphiteTheme.slate,
                          onTap: () {
                            Haptics.select();
                            setModalState(() => wasoolFor = 'older');
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                ],
                if (entryMode == 'ITEMS') ...[
                  TextField(
                    controller: itemSearchCtrl,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: InputDecoration(
                      hintText: 'Search items by name or barcode…',
                      prefixIcon: const Icon(CupertinoIcons.search),
                      suffixIcon: itemQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(CupertinoIcons.clear_circled_solid, size: 18, color: Colors.white54),
                              onPressed: () {
                                itemSearchCtrl.clear();
                                setModalState(() => itemQuery = '');
                              },
                            )
                          : null,
                    ),
                    onChanged: (val) => setModalState(() => itemQuery = val),
                  ),
                  const SizedBox(height: AppTheme.spacingM),
                  StreamBuilder<List<Product>>(
                    initialData: cachedProducts,
                    stream: productsStream,
                    builder: (context, snap) {
                      final products = snap.data ?? [];
                      final q = itemQuery.trim().toLowerCase();
                      final filtered = products.where((p) {
                        if (q.isEmpty) return true;
                        final tokens = q.split(RegExp(r'\s+'));
                        final searchable = '${p.name} ${p.barcode.trim()} ${p.category.trim()} ${p.price.toStringAsFixed(0)}'.toLowerCase();
                        return tokens.every((t) => searchable.contains(t));
                      }).toList();
                      if (filtered.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            q.isEmpty ? 'No catalog items found.' : 'No items match "$itemQuery".',
                            style: const TextStyle(color: AppTheme.textSecondary),
                          ),
                        );
                      }
                      return SizedBox(
                        height: 168,
                        child: ListView.builder(
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final p = filtered[index];
                            final inLines = itemLines
                                .where((l) =>
                                    !l.isGeneral && l.product!.id == p.id)
                                .fold(0, (s, l) => s + l.quantity);
                            final outOfStock = p.stock <= 0;
                            return InkWell(
                              onTap: () => _addKhataItemLine(
                                setModalState,
                                itemLines,
                                p,
                                context,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        p.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: outOfStock ? GraphiteTheme.slate : GraphiteTheme.ink,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      AppDateUtils.formatCurrency(p.price),
                                      style: const TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.bold),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      outOfStock
                                          ? 'Out of stock'
                                          : '${p.stock - inLines} in stock',
                                      style: TextStyle(
                                        color: outOfStock ? GraphiteTheme.redAccent : GraphiteTheme.slate,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                  if (itemLines.isNotEmpty) ...[
                    const SizedBox(height: AppTheme.spacingM),
                    ...itemLines.map((line) => _khataItemLineRow(
                          setModalState,
                          itemLines,
                          line,
                          context,
                        )),
                    const SizedBox(height: AppTheme.spacingS),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Subtotal', style: TextStyle(fontWeight: FontWeight.bold, color: GraphiteTheme.ink)),
                        Text(
                          AppDateUtils.formatCurrency(itemLines.fold(0.0, (s, l) => s + l.lineTotal)),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: GraphiteTheme.ink),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Total', style: TextStyle(fontWeight: FontWeight.bold, color: GraphiteTheme.ink)),
                        Text(
                          AppDateUtils.formatCurrency(itemLines.fold(0.0, (s, l) => s + l.lineTotal)),
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: GraphiteTheme.ink),
                        ),
                      ],
                    ),
                  ],
                  // General item: a free-form line with no catalog
                  // product behind it. No stock check, no catalog
                  // write, no picker entry — the line lives only on
                  // this sale, as name + qty + rate.
                  const SizedBox(height: AppTheme.spacingM),
                  const Text(
                    'General item (not in catalog)',
                    style: TextStyle(fontWeight: FontWeight.bold, color: GraphiteTheme.ink),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: generalNameCtrl,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: const InputDecoration(
                      labelText: 'Item name',
                      prefixIcon: Icon(CupertinoIcons.tag),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: generalQtyCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: false),
                          style: const TextStyle(color: GraphiteTheme.ink),
                          decoration: const InputDecoration(labelText: 'Qty'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: generalRateCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: GraphiteTheme.ink),
                          decoration: const InputDecoration(labelText: 'Rate (PKR)'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () {
                          final qty = int.tryParse(generalQtyCtrl.text.trim()) ?? 0;
                          final rate = double.tryParse(generalRateCtrl.text.trim()) ?? -1;
                          final error = validateGeneralKhataLine(
                            name: generalNameCtrl.text,
                            quantity: qty,
                            rate: rate,
                          );
                          if (error != null) {
                            Haptics.error();
                            shakeCtrl.shake();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(error)),
                            );
                            return;
                          }
                          setModalState(() {
                            itemLines.add(_KhataItemLine.general(
                              name: generalNameCtrl.text.trim(),
                              unitPrice: rate,
                              quantity: qty,
                            ));
                            generalNameCtrl.clear();
                            generalQtyCtrl.text = '1';
                            generalRateCtrl.clear();
                          });
                        },
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.spacingM),
                  TextField(
                    controller: noteCtrl,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: const InputDecoration(labelText: 'Description / Notes (Optional)', prefixIcon: Icon(CupertinoIcons.doc_text)),
                  ),
                ],
                const SizedBox(height: AppTheme.spacingL),
                SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: entryMode == 'MONEY' && type == 'PAYMENT' ? AppTheme.successGreen : GraphiteTheme.redAccent,
                      foregroundColor: Colors.black,
                    ),
                    child: Text(entryMode == 'ITEMS' ? 'Confirm Udhaar' : 'Confirm ${type == 'PAYMENT' ? 'Wasool' : 'Udhaar'}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    onPressed: () async {
                      if (entryMode == 'ITEMS') {
                        // Goods on credit: a REAL Khata sale through the
                        // existing sale path (same as checkout) — stock
                        // decrements, the ledger entry carries the
                        // 'Khata Bill #' marker, so no cash moves.
                        if (itemLines.isEmpty) {
                          Haptics.error();
                          shakeCtrl.shake();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Add at least one item')),
                          );
                          return;
                        }
                        _KhataItemLine? overStock;
                        for (final line in itemLines) {
                          // General lines have no stock to check.
                          if (!line.isGeneral &&
                              (line.quantity < 1 ||
                                  line.quantity > (line.stockCap ?? 0))) {
                            overStock = line;
                            break;
                          }
                        }
                        if (overStock != null) {
                          Haptics.error();
                          shakeCtrl.shake();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Only ${overStock.stockCap} of "${overStock.name}" in stock.'),
                              backgroundColor: AppTheme.errorRed,
                            ),
                          );
                          return;
                        }
                        final itemsTotal = itemLines.fold(0.0, (s, l) => s + l.lineTotal);
                        if (itemsTotal <= 0) {
                          Haptics.error();
                          shakeCtrl.shake();
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Items total must be more than Rs. 0')),
                          );
                          return;
                        }
                        // v2.7.141: the sheet snaps shut FIRST (keyboard
                        // dismissed, dismiss awaited), the save runs
                        // after it, and the result lands on the live
                        // khata screen — never on this sheet's context,
                        // which is unmounted by the pop. One attempt id
                        // for the whole save, so a retry after a stalled
                        // write is idempotent instead of double-writing
                        // the sale (and finishes a missing ledger leg
                        // instead of reporting success without one).
                        final attemptId = newClientTxId();
                        await completeSheetSave(
                          sheetContext: ctx,
                          screenContext: screenContext,
                          savingMessage: 'Saving khata entry…',
                          savedMessage: 'Khata entry saved',
                          failedMessage: 'Khata entry failed',
                          save: () async {
                            final result =
                                await firebaseService.processMobileSale(
                              items: itemLines
                                  .map((l) => l.isGeneral
                                      // General line: productId 0 skips
                                      // the stock decrement in
                                      // processMobileSale and creates no
                                      // catalog record; the line survives
                                      // on the sale as name + qty + rate.
                                      ? SaleItem(
                                          productId: 0,
                                          productName: l.name,
                                          productBarcode: null,
                                          productCategory: 'General',
                                          quantity: l.quantity,
                                          price: l.unitPrice,
                                        )
                                      : SaleItem(
                                          productId: l.product!.id,
                                          productName: l.product!.name,
                                          productBarcode: l.product!.barcode,
                                          productCategory: l.product!.category,
                                          quantity: l.quantity,
                                          price: l.product!.price,
                                        ))
                                  .toList(),
                              subtotal: itemsTotal,
                              discount: 0,
                              tax: 0,
                              total: itemsTotal,
                              paymentMethod: 'Khata (Udhaar)',
                              amountTendered: 0,
                              changeGiven: 0,
                              cashierName: 'Mobile Admin',
                              customerId: customer.dbKey,
                              customerName: customer.name,
                              customerPhone: customer.phone,
                              khataNotes: noteCtrl.text.trim().isEmpty
                                  ? null
                                  : noteCtrl.text.trim(),
                              entryDate: bookDate(),
                              clientTxId: attemptId,
                            );
                            // The sale is recorded; a failed ledger leg
                            // must surface as a failure with retry, not
                            // as a silent success. A pending leg (no
                            // connection) surfaces as pending instead —
                            // the outbox sends it when back online.
                            if (result.khataError != null) {
                              throw Exception(
                                  'Sale recorded, but the Khata entry failed: ${result.khataError}');
                            }
                            if (result.khataPending &&
                                result.khataPendingItem != null) {
                              throw KhataWritePendingException(
                                  result.khataPendingItem!);
                            }
                            return result;
                          },
                        );
                        return;
                      }
                      final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
                      if (amount <= 0) {
                        Haptics.error();
                        shakeCtrl.shake();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Please enter a valid amount')),
                        );
                        return;
                      }

                      // v2.7.115: a Wasool must say Cash or Online —
                      // never silently default to Cash. The toggle
                      // starts unpicked; saving without a pick shakes
                      // and asks again.
                      if (type == 'PAYMENT' && wasoolChannel == null) {
                        Haptics.error();
                        shakeCtrl.shake();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Please choose Cash or Online for this wasool'),
                            backgroundColor: AppTheme.errorRed,
                          ),
                        );
                        return;
                      }

                      // v2.7.96: a cash loan stores its source — today's
                      // cash, or 'Cash (Previous Day)' for yesterday's.
                      // v2.7.115: a Wasool's method comes from the
                      // explicit Cash/Online ask — 'Cash', or the
                      // picked online channel — never the loan dropdown
                      // (hidden for Wasool) and never a silent default.
                      final wasoolMethod = wasoolChannel == 'cash'
                          ? 'Cash'
                          : wasoolOnlineMethod;
                      final effectiveMethod = type == 'PAYMENT'
                          ? wasoolMethod
                          : (type == 'LOAN' && paymentMethod == 'Cash'
                              ? cashMethodForSource(cashSource)
                              : paymentMethod);
                      // v2.7.96 pile guard: a yesterday's-cash loan
                      // larger than the saved-cash pile warns instead
                      // of silently driving the pile negative.
                      if (type == 'LOAN' &&
                          isPreviousDayCashMethod(effectiveMethod)) {
                        final pile = await loadAvailableSavedCashPile(
                          context.read<FirebaseService>(),
                          entryDate,
                        );
                        if (pile != null &&
                            !await confirmSavedCashPile(
                              context,
                              amount: amount,
                              pile: pile,
                            )) {
                          return;
                        }
                      }

                      // v2.7.141: same close discipline as Items mode
                      // — the sheet snaps shut first, the save runs
                      // after it, and the result (including the
                      // WhatsApp receipt prompt) lands on the live
                      // khata screen. One entry key for the whole
                      // save, so a retry after a stalled write reuses
                      // the key instead of double-writing the entry.
                      final entryKey = newKhataEntryKey();
                      await completeSheetSave<double>(
                        sheetContext: ctx,
                        screenContext: screenContext,
                        savingMessage: 'Saving khata entry…',
                        failedMessage: 'Khata entry failed',
                        save: () => firebaseService.recordKhataTransaction(
                          customerId: customer.dbKey,
                          customerName: customer.name,
                          currentBalance: customer.balance,
                          amount: amount,
                          type: type,
                          paymentMethod: effectiveMethod,
                          notes: noteCtrl.text.trim().isEmpty
                              ? null
                              : noteCtrl.text.trim(),
                          entryDate: bookDate(),
                          // v2.7.97: which credit this Wasool repays.
                          wasoolFor: type == 'PAYMENT' ? wasoolFor : null,
                          entryKey: entryKey,
                        ),
                        onSaved: (savedBalance) async {
                          // The verified post-save balance returned by
                          // the save itself — computed from the ledger
                          // after the entry was confirmed on the
                          // server. Never re-read it from a stream
                          // `.first`: the first emission is the
                          // pre-save cached snapshot, which is how the
                          // MQ receipt said Rs. 6,903 instead of the
                          // true Rs. 6,843 (2026-12-10). The save
                          // only reports success once the server has
                          // the entry, so this figure is the truth.
                          final double updatedBalance = savedBalance;

                          // Never auto-send to a placeholder phone ("0",
                          // all-zero, too short): WhatsApp would open
                          // with a nonsense number. The entry itself is
                          // still saved.
                          final canWhatsApp =
                              isRealCustomerPhone(customer.phone);

                          if (type == 'PAYMENT') {
                            // Wasool: ask before auto-sending. Awaiting
                            // the overlay first matters: it auto-pops
                            // after ~1s and would otherwise pop the
                            // confirm dialog stacked on top of it.
                            await showSuccessOverlay(screenContext,
                                message: 'Khata entry saved');
                            if (!screenContext.mounted) return;
                            if (canWhatsApp) {
                              final send = await showDialog<bool>(
                                context: screenContext,
                                builder: (dialogCtx) => AlertDialog(
                                  backgroundColor: AppTheme.surfaceDark,
                                  title: const Text('Send WhatsApp receipt?'),
                                  content: Text(
                                    'Send ${customer.name} a WhatsApp receipt for this Wasool of ${AppDateUtils.formatCurrency(amount)}? New balance: ${AppDateUtils.formatCurrency(updatedBalance)}.',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(
                                          dialogCtx, false),
                                      child: const Text('Don\'t send'),
                                    ),
                                    ElevatedButton(
                                      style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              AppTheme.successGreen),
                                      onPressed: () => Navigator.pop(
                                          dialogCtx, true),
                                      child: const Text('Send receipt'),
                                    ),
                                  ],
                                ),
                              );
                              if (send == true && screenContext.mounted) {
                                WhatsAppHelper.sendKhataReceipt(
                                  customerName: customer.name,
                                  phone: customer.phone,
                                  amount: amount,
                                  type: type,
                                  newBalance: updatedBalance,
                                );
                              }
                            }
                          } else {
                            await showSuccessOverlay(screenContext,
                                message: 'Khata entry saved');
                            if (!screenContext.mounted) return;
                            if (canWhatsApp) {
                              WhatsAppHelper.sendKhataReceipt(
                                customerName: customer.name,
                                phone: customer.phone,
                                amount: amount,
                                type: type,
                                newBalance: updatedBalance,
                              );
                            }
                          }
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          ),
        ),
      ),
    );
  }

  /// Name-only quick khata: type a name, no customer record is created.
  /// If the name already has a quick ledger, the entry lands there
  /// (same normalized key); the current balance is read one-shot so
  /// the transaction dialog starts from the true ledger balance.
  void _showQuickKhataDialog(BuildContext context) {
    final nameCtrl = TextEditingController();
    String name = '';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            top: 20,
            left: 20,
            right: 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Quick Khata', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: GraphiteTheme.ink)),
                  IconButton(
                    icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const Text(
                'For misc / minor people: just a name, no customer record, no phone needed. The debt is tracked under this name only.',
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Name (e.g. Ali Khan)', prefixIcon: Icon(CupertinoIcons.person)),
                onChanged: (v) => setModalState(() => name = v),
              ),
              const SizedBox(height: 8),
              if (_customerNameExists(name))
                const Text(
                  'A full customer with this name already exists — this quick ledger will stay separate from them.',
                  style: TextStyle(color: GraphiteTheme.platinum, fontSize: 12),
                ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.black),
                  icon: const Icon(CupertinoIcons.arrow_right_circle),
                  label: const Text('Continue to Khata Entry', style: TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: () async {
                    final displayName = QuickKhata.normalizeName(name);
                    if (displayName.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Please type a name')),
                      );
                      return;
                    }
                    final key = QuickKhata.keyForName(displayName);
                    // v2.7.141: snap the sheet shut first (keyboard
                    // dismissed, dismiss awaited), then read the
                    // balance and open the entry dialog — the old
                    // pop-then-read opened the next sheet mid-dismiss.
                    await dismissSheetPromptly(ctx);
                    double balance = 0;
                    try {
                      final entries = await context
                          .read<FirebaseService>()
                          .getCustomerKhataStream(key)
                          .first
                          .timeout(const Duration(seconds: 5));
                      balance = khataBalanceFromEntries(entries);
                    } catch (_) {
                      // New name or slow read: start from 0; the entry
                      // write recomputes from the ledger either way.
                    }
                    if (!context.mounted) return;
                    _showKhataTransactionDialog(
                      context,
                      QuickKhata.asCustomer(
                          key: key, displayName: displayName, balance: balance),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _customerNameExists(String name) {
    final normalized = QuickKhata.normalizeName(name).toLowerCase();
    if (normalized.isEmpty) return false;
    final existing = context.read<FirebaseService>().cachedCustomers ??
        <CustomerModel>[];
    return existing
        .any((c) => c.name.trim().toLowerCase() == normalized);
  }

  /// Turn a quick ledger into a full customer. The history is copied
  /// under a fresh numeric key in one atomic update (see
  /// FirebaseService.promoteQuickKhata); nothing is rewritten in
  /// place and the quick node is removed by the same update.
  void _showPromoteDialog(BuildContext context, QuickKhataLedger ledger) {
    final nameCtrl = TextEditingController(text: ledger.displayName);
    final phoneCtrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          top: 20,
          left: 20,
          right: 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Make Full Customer', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: GraphiteTheme.ink)),
                IconButton(
                  icon: const Icon(CupertinoIcons.xmark_circle, color: AppTheme.textSecondary),
                  onPressed: () => Navigator.pop(ctx),
                ),
              ],
            ),
            Text(
              'The ${ledger.entryCount} entries for "${ledger.displayName}" move with them into a full customer record. Their balance stays exactly as it is.',
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: nameCtrl,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Customer Full Name', prefixIcon: Icon(CupertinoIcons.person)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone Number (Optional)', prefixIcon: Icon(CupertinoIcons.phone)),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primaryTeal, foregroundColor: Colors.black),
                icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                label: const Text('Make Full Customer', style: TextStyle(fontWeight: FontWeight.bold)),
                onPressed: () async {
                  final displayName = QuickKhata.normalizeName(nameCtrl.text);
                  if (displayName.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Please type a name')),
                    );
                    return;
                  }
                  final phone = phoneCtrl.text.trim();
                  // v2.7.141: snap the sheet shut first, then save.
                  await dismissSheetPromptly(ctx);
                  await _runCrud(
                    () => context.read<FirebaseService>().promoteQuickKhata(
                          quickKey: ledger.key,
                          displayName: displayName,
                          phone: phone,
                          // v2.7.168: the count the dialog showed. The
                          // promote refuses when the read disagrees with
                          // it, so a stale or wrong-shaped read can never
                          // copy the wrong history.
                          expectedEntryCount: ledger.entryCount,
                        ),
                    '"$displayName" is now a full customer — history moved with them.',
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Repair sheet for the 2026-12-11 promote disaster (v2.7.168): a
  /// dry-run plan first, then a user-confirmed cleanup of the wrong
  /// copies. Deliberate only — nothing runs on open or on launch.
  void _showPromoteRepairSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const PromoteRepairSheet(),
    );
  }

  void _confirmDeleteQuickLedger(
      BuildContext context, QuickKhataLedger ledger) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Quick Khata?'),
        content: Text(
            'Are you sure you want to delete the quick ledger for ${ledger.displayName} (${ledger.entryCount} entries)? This only removes their khata entries — no customer record exists.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () async {
              // v2.7.141: snap the dialog shut first, then delete.
              await dismissSheetPromptly(ctx);
              await _runCrud(
                () => context
                    .read<FirebaseService>()
                    .deleteQuickKhataLedger(ledger.key),
                'Deleted quick khata for ${ledger.displayName}',
              );
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteCustomer(BuildContext context, CustomerModel customer) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Customer?'),
        content: Text('Are you sure you want to delete ${customer.name} and clear their record?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () async {
              // v2.7.141: snap the dialog shut first, then delete.
              await dismissSheetPromptly(ctx);
              await _runCrud(
                () => context.read<FirebaseService>().deleteCustomer(
                  customer.id.toString(),
                  key: customer.dbKey,
                ),
                'Deleted ${customer.name}',
              );
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  void _confirmClearAllKhata(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Reset All Khata Records?', style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.bold)),
        content: const Text(
          'This will permanently delete all audit loan/payment transactions and reset all customer balances to Rs. 0.00 in the cloud and local system. Are you sure?',
          style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed, foregroundColor: Colors.white),
            onPressed: () async {
              // v2.7.141: snap the dialog shut first, then reset.
              await dismissSheetPromptly(ctx);
              await _runCrud(
                () => context.read<FirebaseService>().clearAllKhataRecords(),
                'All Khata records cleared & balances reset to Rs. 0.00!',
              );
            },
            child: const Text('Yes, Reset All', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}
