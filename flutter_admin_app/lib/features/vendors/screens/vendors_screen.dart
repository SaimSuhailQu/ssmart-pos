import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/admin_password_utils.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/debouncer.dart';
import 'package:ssmart_pos_admin/core/utils/pending_outbox.dart';
import 'package:ssmart_pos_admin/core/utils/pending_write_dialog.dart';
import 'package:ssmart_pos_admin/core/utils/sheet_completion.dart';
import 'package:ssmart_pos_admin/core/utils/vendor_delete_guard.dart';
import 'package:ssmart_pos_admin/core/utils/whatsapp_helper.dart';
import 'package:ssmart_pos_admin/core/widgets/app_error_widget.dart';
import 'package:ssmart_pos_admin/features/settings/widgets/admin_password_dialogs.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/swipe_to_delete.dart';
import 'package:ssmart_pos_admin/features/vendors/widgets/vendor_po_details_sheet.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';

class VendorsScreen extends StatefulWidget {
  /// When set (e.g. from the brain's search by words), the purchase
  /// orders open pre-filtered to this order id so the found order
  /// is the top row. The user can clear it like any typed search.
  final String? initialPoSearch;

  const VendorsScreen({super.key, this.initialPoSearch});

  @override
  State<VendorsScreen> createState() => _VendorsScreenState();
}

class _VendorsScreenState extends State<VendorsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _poSearchController = TextEditingController();
  final TextEditingController _vendorSearchController = TextEditingController();
  String _poSearchQuery = '';
  // Keystroke filter updates wait for a typing pause (v2.7.81):
  // re-filtering the full PO list on every keystroke stuttered.
  final Debouncer _poSearchDebouncer = Debouncer();
  String _poFilter = 'ALL'; // ALL, PENDING, RECEIVED, PAYABLE, PAID
  String _vendorSearchQuery = '';
  final Debouncer _vendorSearchDebouncer = Debouncer();
  String _selectedCategory = 'ALL';

  final List<String> _vendorCategories = [
    'ALL',
    'General',
    'Beverages',
    'Snacks',
    'Dairy',
    'Bakery',
    'Frozen',
    'Personal Care',
    'Cleaning',
    'Wholesale',
  ];

  /// Pending outbox (v2.7.183): the PO totals are pending-inclusive
  /// (a pending bill/payment counts at once, marked Pending), so the
  /// screen rebuilds whenever the outbox changes — a queue, a flush,
  /// or a discard moves the figures. The streams are created once
  /// and are not resubscribed by the rebuild.
  late final ValueNotifier<int> _outboxVersion;
  VoidCallback? _outboxListener;

  @override
  void initState() {
    super.initState();
    final preset = widget.initialPoSearch?.trim() ?? '';
    if (preset.isNotEmpty) {
      _poSearchController.text = preset;
      _poSearchQuery = preset;
    }
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        Haptics.select();
        setState(() {});
      }
    });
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
    _poSearchDebouncer.cancel();
    _vendorSearchDebouncer.cancel();
    _tabController.dispose();
    _poSearchController.dispose();
    _vendorSearchController.dispose();
    super.dispose();
  }

  void _showPODetailsSheet(BuildContext context, PurchaseOrderModel po) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VendorPODetailsSheet(
        po: po,
        onEdit: ({bool passwordGated = false}) =>
            _showAddEditPODialog(context, po: po, passwordGated: passwordGated),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final firebaseService = context.read<FirebaseService>();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Vendors & Purchase Orders'),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: GraphiteTheme.platinum,
          labelColor: GraphiteTheme.platinum,
          unselectedLabelColor: GraphiteTheme.slate,
          labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          tabs: const [
            Tab(icon: Icon(CupertinoIcons.doc_text_fill, size: 18), text: 'Purchase Orders'),
            Tab(icon: Icon(CupertinoIcons.building_2_fill, size: 18), text: 'Vendors Directory'),
            Tab(icon: Icon(CupertinoIcons.creditcard_fill, size: 18), text: 'Payment Ledger'),
            Tab(icon: Icon(CupertinoIcons.cube_box_fill, size: 18), text: 'Order Entries'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(CupertinoIcons.plus_circle_fill, color: GraphiteTheme.platinum),
            tooltip: 'Add',
            onPressed: () {
              if (_tabController.index == 0) {
                _showAddEditPODialog(context);
              } else {
                _showAddEditVendorDialog(context);
              }
            },
          ),
        ],
      ),
      floatingActionButton: (_tabController.index == 0 || _tabController.index == 1)
          ? Container(
              decoration: GraphiteTheme.floatingButtonDecoration,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    if (_tabController.index == 0) {
                      _showAddEditPODialog(context);
                    } else {
                      _showAddEditVendorDialog(context);
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(CupertinoIcons.plus, color: GraphiteTheme.platinum, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          _tabController.index == 0 ? 'New Purchase Order' : 'Add New Vendor',
                          style: GraphiteTheme.floatingButtonText.copyWith(fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : null,
      body: TabBarView(
        controller: _tabController,
        children: [
          _VendorKeepAliveWrapper(child: _buildPurchaseOrdersTab(firebaseService)),
          _VendorKeepAliveWrapper(child: _buildVendorsDirectoryTab(firebaseService)),
          _VendorKeepAliveWrapper(child: _buildPaymentLedgerTab(firebaseService)),
          _VendorKeepAliveWrapper(child: _buildOrderEntriesTab(firebaseService)),
        ],
      ),
    );
  }

  // ============================================================================
  // TAB 1: PURCHASE ORDERS
  // ============================================================================
  Widget _buildPurchaseOrdersTab(FirebaseService firebaseService) {
    return StreamBuilder<List<PurchaseOrderModel>>(
      initialData: firebaseService.cachedPurchaseOrders,
      stream: firebaseService.getPurchaseOrdersStream(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
          return const Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: ShimmerList(itemCount: 5, itemHeight: 180),
          );
        }

        if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
          return AppErrorWidget(
            message: 'Failed to load purchase orders: ${snapshot.error}',
            onRetry: () => setState(() {}),
          );
        }

        final pos = snapshot.data ?? [];
        // Pending vendor writes (v2.7.183): pending bills/payments
        // count in the shown PO totals and in the KPI above at once,
        // marked Pending — never reported as saved. Per-PO shown
        // figures are computed once here, so the cards, the filter,
        // the chips and the KPI all read the same numbers.
        final outbox = firebaseService.pendingOutbox;
        final existingPoIds = {
          for (final p in pos) p.key,
          for (final p in pos) p.id.toString(),
        };
        final shownPos = pos.map((p) {
          final d = pendingVendorDeltaForPo(outbox,
              poKey: p.key, poId: p.id.toString());
          final billed = d.billed;
          final paid = d.paid;
          if (billed == 0 && paid == 0) return p;
          return p.copyWith(
            totalCost: p.totalCost + billed,
            paidAmount: p.paidAmount + paid,
          );
        }).toList();
        final pendingPoKeys = <String>{};
        final pendingVendorItems = <PendingWrite>[];
        for (final item in outbox) {
          if (item.kind != PendingWriteKind.vendorBill &&
              item.kind != PendingWriteKind.vendorPayment &&
              item.kind != PendingWriteKind.vendorPo) {
            continue;
          }
          pendingVendorItems.add(item);
          final itemPoId = item.payload['poId']?.toString() ?? '';
          if (itemPoId.isNotEmpty) pendingPoKeys.add(itemPoId);
        }
        final pendingVendorCount = pendingVendorItems.length;
        // Pending NEW purchase orders: a whole-PO save for a PO the
        // server does not have yet. Shown as their own cards above
        // the server list — never merged into an existing PO.
        final pendingNewPos = <PendingWrite>[];
        for (final item in outbox) {
          if (item.kind != PendingWriteKind.vendorPo) continue;
          final itemPoId = item.payload['poId']?.toString() ?? '';
          if (itemPoId.isEmpty || existingPoIds.contains(itemPoId)) {
            continue;
          }
          pendingNewPos.add(item);
        }
        final hasPendingVendor = pendingVendorCount > 0;
        final totalPayable = shownPos.fold<double>(0, (sum, p) => sum + p.balanceDue);
        final totalPaid = shownPos.fold<double>(0, (sum, p) => sum + p.paidAmount);
        final pendingCount = pos.where((p) => !p.isReceived).length;

        final q = _poSearchQuery.trim().toLowerCase();
        final tokens = q.split(RegExp(r'\s+'));
        final filtered = shownPos.where((po) {
          if (q.isNotEmpty) {
            final itemsSearchable = po.items.map((i) => '${i.productName} ${i.barcode ?? ''}').join(' ');
            final searchable = '${po.id} ${po.vendorName} ${po.phone} ${po.notes} $itemsSearchable'.toLowerCase();
            final matchesQuery = tokens.every((t) => searchable.contains(t));
            if (!matchesQuery) return false;
          }

          switch (_poFilter) {
            case 'PENDING':
              return !po.isReceived;
            case 'RECEIVED':
              return po.isReceived;
            case 'PAYABLE':
              return po.balanceDue > 0;
            case 'PAID':
              return po.balanceDue <= 0 && po.totalCost > 0;
            default:
              return true;
          }
        }).toList();

        // One scrollable: the KPI card, search and chips scroll away
        // above the list — nothing stays pinned except the AppBar.
        return RefreshIndicator(
          onRefresh: () async => setState(() {}),
          child: CustomScrollView(
            slivers: [
              // Summary KPI Header — Noir Graphite Card
              SliverToBoxAdapter(
                child: Container(
                margin: const EdgeInsets.fromLTRB(AppTheme.spacingM, AppTheme.spacingM, AppTheme.spacingM, 0),
                padding: const EdgeInsets.all(AppTheme.spacingM),
                decoration: GraphiteTheme.platinumCardDecoration,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Expanded (v2.7.203): the pending note below
                    // overflowed the card beside the icon whenever
                    // a vendor write was pending.
                    Expanded(
                      child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'TOTAL VENDOR PAYABLE DUE',
                          style: GraphiteTheme.eyebrow,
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
                              AppDateUtils.formatAmount(totalPayable),
                              style: GraphiteTheme.heroAmount.copyWith(
                                fontSize: 32,
                                color: totalPayable > 0 ? GraphiteTheme.errorRed : GraphiteTheme.platinumLight,
                              ),
                            ),
                          ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Paid: ${AppDateUtils.formatCurrency(totalPaid)} • Pending Fulfillment: $pendingCount',
                          style: GraphiteTheme.body.copyWith(color: GraphiteTheme.slate, fontSize: 11),
                        ),
                        // Pending-inclusive KPI (v2.7.183): the due
                        // above already counts pending bills/payments.
                        if (hasPendingVendor)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Includes pending bills/payments — not yet on the server',
                              style: const TextStyle(
                                  color: AppTheme.warningOrange,
                                  fontSize: 11,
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
                      child: const Icon(CupertinoIcons.cube_box_fill, color: GraphiteTheme.platinum, size: 28),
                    ),
                  ],
                ),
                ),
              ),

              // Search & Filter Bar
              SliverToBoxAdapter(
                child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM, vertical: 8),
                child: TextField(
                  controller: _poSearchController,
                  style: const TextStyle(color: GraphiteTheme.ink),
                  decoration: InputDecoration(
                    hintText: 'Search POs by vendor, phone, notes...',
                    hintStyle: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                    prefixIcon: const Icon(CupertinoIcons.search, size: 20, color: AppTheme.textSecondary),
                    suffixIcon: _poSearchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(CupertinoIcons.clear_circled_solid, size: 18, color: Colors.white54),
                            onPressed: () {
                              _poSearchDebouncer.cancel();
                              _poSearchController.clear();
                              setState(() => _poSearchQuery = '');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: AppTheme.cardBackground,
                    contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusM),
                      borderSide: const BorderSide(color: AppTheme.borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusM),
                      borderSide: const BorderSide(color: AppTheme.borderColor),
                    ),
                  ),
                  onChanged: (val) => _poSearchDebouncer(
                    () {
                      if (mounted) setState(() => _poSearchQuery = val);
                    },
                  ),
                ),
              ),
              ),

              // Filter Chips
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
                child: Row(
                  children: [
                    _buildFilterChip('ALL', 'All (${shownPos.length + pendingNewPos.length})'),
                    _buildFilterChip('PAYABLE', 'Payable (${shownPos.where((p) => p.balanceDue > 0).length})'),
                    _buildFilterChip('PENDING', 'Pending Delivery ($pendingCount)'),
                    _buildFilterChip('RECEIVED', 'Received (${shownPos.where((p) => p.isReceived).length})'),
                    _buildFilterChip('PAID', 'Cleared / Paid (${shownPos.where((p) => p.balanceDue <= 0 && p.totalCost > 0).length})'),
                  ],
                ),
                ),
              ),

              // Pending outbox banner + pending new POs (v2.7.183):
              // queued bills/payments show on their PO cards below;
              // a whole new PO shows as its own card here.
              if (hasPendingVendor)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppTheme.spacingM, 8, AppTheme.spacingM, 0),
                    child: InkWell(
                      // Tap opens the decision dialog (or chooser) —
                      // a duplicate-held item is skipped by every
                      // flush, so retry-only was a silent dead end
                      // (v2.7.205).
                      onTap: () => showPendingBannerAction(
                          context, pendingVendorItems),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: AppTheme.warningOrange
                              .withValues(alpha: 0.15),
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
                                  count: pendingVendorCount,
                                  heldCount:
                                      pendingHeldCount(pendingVendorItems),
                                  singularNoun: 'vendor bill/payment',
                                  pluralNoun: 'vendor bills/payments',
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
              if (pendingNewPos.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.spacingM,
                    8,
                    AppTheme.spacingM,
                    0,
                  ),
                  sliver: SliverList.separated(
                    itemCount: pendingNewPos.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppTheme.spacingS),
                    itemBuilder: (context, index) {
                      return _buildPendingPOCard(
                          context, pendingNewPos[index]);
                    },
                  ),
                ),

              // PO List — scrolls as one with the header above.
              if (filtered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      pos.isEmpty ? 'No purchase orders recorded yet.' : 'No POs matching your search/filter.',
                      style: const TextStyle(color: AppTheme.textSecondary),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.spacingM,
                    8,
                    AppTheme.spacingM,
                    AppTheme.spacingXL * 3,
                  ),
                  sliver: SliverList.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: AppTheme.spacingS),
                    itemBuilder: (context, index) {
                          final po = filtered[index];
                          // The card shows the pending-inclusive PO,
                          // but the details sheet must receive the
                          // CONFIRMED PO: the sheet adds the pending
                          // deltas itself — passing the adjusted one
                          // would double them.
                          final originalPo = pos.firstWhere(
                            (p) => p.key == po.key,
                            orElse: () => po,
                          );
                          final hasPending =
                              pendingPoKeys.contains(po.key) ||
                                  pendingPoKeys.contains(po.id.toString());
                          return SwipeToDelete(
                            key: ValueKey('po_${po.key.isNotEmpty ? po.key : po.id}'),
                            label: 'Delete PO',
                            onDelete: () => _confirmDeletePO(context, po),
                            child: StaggeredEntrance(
                              delay: Duration(milliseconds: (index % 12) * 35),
                              child: _buildPOCard(
                                context,
                                po,
                                originalPo: originalPo,
                                hasPendingVendor: hasPending,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilterChip(String filterKey, String label) {
    final isSelected = _poFilter == filterKey;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: FilterChip(
        label: Text(label),
        selected: isSelected,
        selectedColor: GraphiteTheme.platinum,
        backgroundColor: GraphiteTheme.cardSurface,
        labelStyle: TextStyle(
          color: isSelected ? GraphiteTheme.graphiteDeep : GraphiteTheme.slate,
          fontSize: 11,
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: isSelected ? GraphiteTheme.platinum : GraphiteTheme.cardBorder),
        ),
        onSelected: (val) {
          Haptics.select();
          setState(() => _poFilter = filterKey);
        },
      ),
    );
  }

  Widget _buildPOCard(
    BuildContext context,
    PurchaseOrderModel po, {
    PurchaseOrderModel? originalPo,
    bool hasPendingVendor = false,
  }) {
    final isCleared = po.balanceDue <= 0;

    return Container(
      decoration: BoxDecoration(
        color: GraphiteTheme.graphiteCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: hasPendingVendor
                ? AppTheme.warningOrange.withValues(alpha: 0.4)
                : GraphiteTheme.cardBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _showPODetailsSheet(context, originalPo ?? po),
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            po.vendorName,
                            style: GraphiteTheme.bodyStrong,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(CupertinoIcons.chevron_right, size: 14, color: GraphiteTheme.slateDim),
                      ],
                    ),
                  ),
                  Row(
                    children: [
                      // Pending-sync chip (v2.7.183): this PO's shown
                      // figures already count pending bills or
                      // payments. Labelled SYNC so it cannot be read
                      // as the delivery status chip beside it.
                      if (hasPendingVendor)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(
                            color: AppTheme.warningOrange.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppTheme.warningOrange.withValues(alpha: 0.4)),
                          ),
                          child: const Text(
                            'PENDING SYNC',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.warningOrange,
                            ),
                          ),
                        ),
                      // Status chip (Pending / Received)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        margin: const EdgeInsets.only(right: 4),
                        decoration: BoxDecoration(
                          color: po.isReceived ? AppTheme.successGreen.withValues(alpha: 0.15) : AppTheme.warningOrange.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          po.status.toUpperCase(),
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: po.isReceived ? AppTheme.successGreen : AppTheme.warningOrange,
                          ),
                        ),
                      ),
                      // Payment chip
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: isCleared ? AppTheme.successGreen.withValues(alpha: 0.15) : GraphiteTheme.errorRed.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          isCleared ? 'PAID' : (po.paidAmount > 0 ? 'PARTIAL' : 'UNPAID'),
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                            color: isCleared ? AppTheme.successGreen : GraphiteTheme.errorRed,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // Billed, Paid, Due row
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: GraphiteTheme.cardSurface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: GraphiteTheme.cardBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildAmountColumn('Total Billed', '${AppDateUtils.formatCurrency(po.totalCost)}', GraphiteTheme.ink),
                    _buildAmountColumn('Paid', '${AppDateUtils.formatCurrency(po.paidAmount)}', AppTheme.successGreen),
                    _buildAmountColumn('Balance Due', '${AppDateUtils.formatCurrency(po.balanceDue)}', isCleared ? AppTheme.successGreen : GraphiteTheme.errorRed, isBold: true),
                  ],
                ),
              ),

              if (po.notes.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  po.notes,
                  style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11, fontStyle: FontStyle.italic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],

              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    AppDateUtils.formatDateTime(po.timestamp),
                    style: GraphiteTheme.body.copyWith(color: GraphiteTheme.slateDim, fontSize: 10),
                  ),
                  if (po.items.isNotEmpty)
                    Text(
                      '${po.items.length} items',
                      style: GraphiteTheme.captionPlatinum.copyWith(fontSize: 10),
                    ),
                ],
              ),

              const Divider(height: 14, color: GraphiteTheme.cardBorder),

              // Actions Row
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (po.phone.isNotEmpty) ...[
                    TextButton.icon(
                      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
                      icon: const Icon(CupertinoIcons.chat_bubble_2_fill, size: 15, color: Color(0xFF25D366)),
                      label: const Text('WhatsApp', style: TextStyle(color: Color(0xFF25D366), fontSize: 11, fontWeight: FontWeight.bold)),
                      onPressed: () => WhatsAppHelper.sendVendorPO(po: originalPo ?? po),
                    ),
                    const SizedBox(width: 4),
                  ],
                  TextButton.icon(
                    style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
                    icon: const Icon(CupertinoIcons.money_dollar, size: 15, color: GraphiteTheme.platinum),
                    label: const Text('Pay', style: TextStyle(color: GraphiteTheme.platinum, fontSize: 11, fontWeight: FontWeight.bold)),
                    onPressed: () => _showPODetailsSheet(context, originalPo ?? po),
                  ),
                  Builder(
                    builder: (context) {
                      // Grace runs from when the PO was entered
                      // (created_at, else id epoch), not its
                      // backdated book date (v2.7.206).
                      final poRecord = <String, dynamic>{
                        'id': po.id,
                        'created_at': po.createdAt,
                        'timestamp': po.timestamp,
                      };
                      final bool poIsOld =
                          isVendorRecordPastGraceWindow(poRecord);
                      final int poRemainingMins =
                          vendorRecordGraceRemainingMinutes(poRecord);

                      // Records older than 30 minutes stay editable and
                      // deletable, but only after the admin password.
                      // Young records work exactly as before, no prompt.
                      Future<bool> passGate(String action) {
                        return AdminPasswordGate.requireAdminPassword(
                          context,
                          isOldRecord: poIsOld,
                          actionLabel: action,
                        );
                      }

                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton.icon(
                            style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
                            icon: const Icon(CupertinoIcons.pencil, size: 14, color: GraphiteTheme.slate),
                            label: Text(
                              poIsOld ? 'Edit' : 'Edit (${poRemainingMins}m)',
                              style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11),
                            ),
                            onPressed: () async {
                              if (!await passGate('Edit this purchase order.')) {
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Admin password is required to edit an entry entered more than 30 minutes ago.'),
                                      backgroundColor: AppTheme.errorRed,
                                    ),
                                  );
                                }
                                return;
                              }
                              if (!context.mounted) return;
                              _showAddEditPODialog(
                                context,
                                po: originalPo ?? po,
                                passwordGated: poIsOld,
                              );
                            },
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            icon: const Icon(CupertinoIcons.trash, size: 16, color: GraphiteTheme.errorRed),
                            tooltip: poIsOld
                                ? 'Delete PO (admin password needed)'
                                : 'Undo / Delete PO (${poRemainingMins}m left)',
                            onPressed: () => _confirmDeletePO(context, originalPo ?? po),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Card for a pending NEW purchase order (v2.7.183): a whole-PO
  /// save the server does not have yet. It counts in nothing else —
  /// it is its own card, amber-bordered, with a Pending chip. Tap
  /// opens Retry / Discard / Close for that one save.
  Widget _buildPendingPOCard(BuildContext context, PendingWrite item) {
    final vendorName = item.payload['vendorName']?.toString().isNotEmpty == true
        ? item.payload['vendorName']!.toString()
        : (item.customerName.isNotEmpty ? item.customerName : 'Vendor');
    final total =
        (item.payload['totalAmount'] as num?)?.toDouble() ?? item.amount;
    final paid =
        (item.payload['paidAmount'] as num?)?.toDouble() ?? 0.0;
    final due = (total - paid).clamp(0.0, double.infinity);

    return Container(
      decoration: BoxDecoration(
        color: GraphiteTheme.graphiteCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: AppTheme.warningOrange.withValues(alpha: 0.4)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => showPendingWriteDialog(context, item),
        child: Padding(
          padding: const EdgeInsets.all(AppTheme.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      vendorName,
                      style: GraphiteTheme.bodyStrong,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color:
                          AppTheme.warningOrange.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: AppTheme.warningOrange
                              .withValues(alpha: 0.4)),
                    ),
                    child: const Text(
                      'PENDING',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.warningOrange,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: GraphiteTheme.cardSurface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: GraphiteTheme.cardBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildAmountColumn('Total Billed',
                        AppDateUtils.formatCurrency(total), GraphiteTheme.ink),
                    _buildAmountColumn('Paid',
                        AppDateUtils.formatCurrency(paid), AppTheme.successGreen),
                    _buildAmountColumn('Balance Due',
                        AppDateUtils.formatCurrency(due),
                        due > 0
                            ? GraphiteTheme.errorRed
                            : AppTheme.successGreen,
                        isBold: true),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'New purchase order — not yet on the server. Tap to retry or discard.',
                style: TextStyle(
                    color: AppTheme.warningOrange,
                    fontSize: 11,
                    fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAmountColumn(String title, String value, Color valueColor, {bool isBold = false}) {
    return Flexible(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10)),
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                color: valueColor,
                fontSize: 12,
                fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================================
  // TAB 2: VENDORS DIRECTORY
  // ============================================================================
  Widget _buildVendorsDirectoryTab(FirebaseService firebaseService) {
    return StreamBuilder<List<VendorModel>>(
      initialData: firebaseService.cachedVendors,
      stream: firebaseService.getVendorsStream(),
      builder: (context, vendorSnapshot) {
        if (vendorSnapshot.connectionState == ConnectionState.waiting && (!vendorSnapshot.hasData || vendorSnapshot.data == null)) {
          return const Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: ShimmerList(itemCount: 5, itemHeight: 140),
          );
        }

        if (vendorSnapshot.hasError && (!vendorSnapshot.hasData || vendorSnapshot.data == null)) {
          return AppErrorWidget(
            message: 'Failed to load vendors: ${vendorSnapshot.error}',
            onRetry: () => setState(() {}),
          );
        }

        final vendors = vendorSnapshot.data ?? [];

        // Also stream POs to calculate real-time vendor balances
        return StreamBuilder<List<PurchaseOrderModel>>(
          initialData: firebaseService.cachedPurchaseOrders,
          stream: firebaseService.getPurchaseOrdersStream(),
          builder: (context, poSnapshot) {
            final pos = poSnapshot.data ?? [];

            // Map vendor balances & PO counts
            final Map<String, double> vendorBalances = {};
            final Map<String, int> vendorPOCounts = {};

            // Pending-inclusive vendor balances (v2.7.183): a pending
            // bill/payment counts in the vendor's shown due at once,
            // marked Pending on the card.
            final vendorPendingKeys = <String>{};
            for (final po in pos) {
              final vKey = po.vendorName.trim().toLowerCase();
              final d = pendingVendorDeltaForPo(
                  firebaseService.pendingOutbox,
                  poKey: po.key,
                  poId: po.id.toString());
              final billed = d.billed;
              final paid = d.paid;
              final shownDue =
                  ((po.totalCost + billed) - (po.paidAmount + paid))
                      .clamp(0.0, double.infinity);
              vendorBalances[vKey] = (vendorBalances[vKey] ?? 0.0) + shownDue;
              vendorPOCounts[vKey] = (vendorPOCounts[vKey] ?? 0) + 1;
            }
            for (final item in firebaseService.pendingOutbox) {
              if (item.kind != PendingWriteKind.vendorBill &&
                  item.kind != PendingWriteKind.vendorPayment &&
                  item.kind != PendingWriteKind.vendorPo) {
                continue;
              }
              final name = item.customerName.trim().toLowerCase();
              if (name.isNotEmpty) vendorPendingKeys.add(name);
            }

            final filteredVendors = vendors.where((v) {
              final q = _vendorSearchQuery.trim().toLowerCase();
              if (q.isNotEmpty) {
                final tokens = q.split(RegExp(r'\s+'));
                final searchable = '${v.name} ${v.contact} ${v.category}'.toLowerCase();
                final matchesAll = tokens.every((t) => searchable.contains(t));
                if (!matchesAll) return false;
              }

              if (_selectedCategory != 'ALL' && v.category.trim().toLowerCase() != _selectedCategory.toLowerCase()) {
                return false;
              }

              return true;
            }).toList();

            // One scrollable: search and chips scroll away above
            // the list — nothing stays pinned except the AppBar.
            return RefreshIndicator(
              onRefresh: () async => setState(() {}),
              child: CustomScrollView(
                slivers: [
              // Top Search & Category Filter
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(AppTheme.spacingM, AppTheme.spacingM, AppTheme.spacingM, 4),
                  child: TextField(
                    controller: _vendorSearchController,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: InputDecoration(
                      hintText: 'Search vendors by name, phone, category...',
                      hintStyle: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                      prefixIcon: const Icon(CupertinoIcons.search, size: 20, color: AppTheme.textSecondary),
                      suffixIcon: _vendorSearchQuery.isNotEmpty
                          ? IconButton(
                              icon: const Icon(CupertinoIcons.clear_circled_solid, size: 18, color: Colors.white54),
                              onPressed: () {
                                _vendorSearchDebouncer.cancel();
                                _vendorSearchController.clear();
                                setState(() => _vendorSearchQuery = '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: AppTheme.cardBackground,
                      contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusM),
                        borderSide: const BorderSide(color: AppTheme.borderColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusM),
                        borderSide: const BorderSide(color: AppTheme.borderColor),
                      ),
                    ),
                    onChanged: (val) => _vendorSearchDebouncer(
                      () {
                        if (mounted) {
                          setState(() => _vendorSearchQuery = val);
                        }
                      },
                    ),
                  ),
                ),
                ),

                // Category Chips
                SliverToBoxAdapter(
                  child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM, vertical: 4),
                  child: Row(
                    children: _vendorCategories.map((cat) {
                      final isSelected = _selectedCategory == cat;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: FilterChip(
                          label: Text(cat),
                          selected: isSelected,
                          selectedColor: GraphiteTheme.platinum.withValues(alpha: 0.25),
                          backgroundColor: AppTheme.cardBackground,
                          labelStyle: TextStyle(
                            color: isSelected ? AppTheme.primaryTeal : GraphiteTheme.slate,
                            fontSize: 11,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: BorderSide(color: isSelected ? GraphiteTheme.platinum : AppTheme.borderColor),
                          ),
                          onSelected: (val) {
                            Haptics.select();
                            setState(() => _selectedCategory = cat);
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                ),

                // Vendors List — scrolls as one with the header above.
                if (filteredVendors.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(CupertinoIcons.building_2_fill, size: 64, color: AppTheme.textSecondary),
                          const SizedBox(height: 12),
                          Text(
                            vendors.isEmpty ? 'No vendors added yet.' : 'No vendors matching "$_vendorSearchQuery".',
                            style: const TextStyle(color: AppTheme.textSecondary),
                          ),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: GraphiteTheme.redAccent,
                              foregroundColor: Colors.black,
                            ),
                            icon: const Icon(CupertinoIcons.plus),
                            label: const Text('Add New Vendor Profile'),
                            onPressed: () => _showAddEditVendorDialog(context),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      AppTheme.spacingM,
                      4,
                      AppTheme.spacingM,
                      AppTheme.spacingXL * 3,
                    ),
                    sliver: SliverList.separated(
                      itemCount: filteredVendors.length,
                      separatorBuilder: (_, __) => const SizedBox(height: AppTheme.spacingS),
                      itemBuilder: (context, index) {
                            final vendor = filteredVendors[index];
                            final double due = vendorBalances[vendor.name.trim().toLowerCase()] ?? 0.0;
                            final int poCount = vendorPOCounts[vendor.name.trim().toLowerCase()] ?? 0;
                            final hasPendingVendor = vendorPendingKeys
                                .contains(vendor.name.trim().toLowerCase());

                            return _buildVendorCard(
                              context,
                              vendor,
                              due,
                              poCount,
                              hasPendingVendor: hasPendingVendor,
                            );
                          },
                        ),
                ),
              ],
            ),
            );
          },
        );
      },
    );
  }

  Widget _buildVendorCard(BuildContext context, VendorModel vendor,
      double due, int poCount,
      {bool hasPendingVendor = false}) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(AppTheme.radiusM),
        border: Border.all(color: AppTheme.borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.spacingM),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: GraphiteTheme.redAccent.withValues(alpha: 0.2),
                        child: Text(
                          vendor.name.isNotEmpty ? vendor.name[0].toUpperCase() : 'V',
                          style: const TextStyle(color: GraphiteTheme.redAccent, fontWeight: FontWeight.bold, fontSize: 16),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              vendor.name,
                              style: AppTheme.bodyLarge.copyWith(fontWeight: FontWeight.bold),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            // Flexible + ellipsis (v2.7.203): a long
                            // category plus a phone number overflowed
                            // this row beside the Balance Due column.
                            Row(
                              children: [
                                Flexible(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.white10,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      vendor.category,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: GraphiteTheme.slate, fontSize: 10),
                                    ),
                                  ),
                                ),
                                if (vendor.contact.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  const Icon(CupertinoIcons.phone, size: 11, color: AppTheme.textSecondary),
                                  const SizedBox(width: 2),
                                  Flexible(
                                    child: Text(
                                      vendor.contact,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('Balance Due', style: TextStyle(color: AppTheme.textSecondary, fontSize: 10)),
                    Text(
                      '${AppDateUtils.formatCurrency(due)}',
                      style: TextStyle(
                        color: due > 0 ? Colors.redAccent : AppTheme.successGreen,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    // Pending-inclusive due (v2.7.183): the figure
                    // above already counts pending bills/payments.
                    if (hasPendingVendor)
                      const Text(
                        'Pending',
                        style: TextStyle(
                          color: AppTheme.warningOrange,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    Text(
                      '$poCount POs recorded',
                      style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                    ),
                  ],
                ),
              ],
            ),
            const Divider(height: 16, color: AppTheme.borderColor),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    if (vendor.contact.isNotEmpty) ...[
                      // 40dp targets (v2.7.203): four default 48dp
                      // buttons plus Create PO sat at the card's
                      // width limit on a 360dp phone.
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                        icon: const Icon(CupertinoIcons.phone_fill, size: 18, color: AppTheme.primaryCyan),
                        tooltip: 'Call Vendor',
                        onPressed: () async {
                          final uri = Uri.parse('tel:${vendor.contact}');
                          if (await canLaunchUrl(uri)) await launchUrl(uri);
                        },
                      ),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                        icon: const Icon(CupertinoIcons.chat_bubble_2_fill, size: 18, color: Color(0xFF25D366)),
                        tooltip: 'WhatsApp Vendor',
                        onPressed: () => WhatsAppHelper.openWhatsApp(
                          phone: vendor.contact,
                          message: 'Assalam-o-Alaikum ${vendor.name}, regarding SS Mart purchase orders and ledger balance.',
                        ),
                      ),
                    ],
                  ],
                ),
                Row(
                  children: [
                    TextButton.icon(
                      icon: const Icon(CupertinoIcons.plus_circle, size: 14, color: GraphiteTheme.redAccent),
                      label: const Text('Create PO', style: TextStyle(color: GraphiteTheme.redAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                      onPressed: () => _showAddEditPODialog(context, prefillVendor: vendor),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                      icon: const Icon(CupertinoIcons.pencil, size: 16, color: GraphiteTheme.slate),
                      tooltip: 'Edit Vendor Profile',
                      onPressed: () => _showAddEditVendorDialog(context, vendor: vendor),
                    ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                      icon: const Icon(CupertinoIcons.trash, size: 16, color: AppTheme.errorRed),
                      tooltip: 'Delete Vendor Profile',
                      onPressed: () => _confirmDeleteVendor(context, vendor),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================================
  // DIALOGS: ADD / EDIT PURCHASE ORDER
  // ============================================================================
  void _showAddEditPODialog(BuildContext context,
      {PurchaseOrderModel? po,
      VendorModel? prefillVendor,
      // True when opening this editor passed the admin-password gate
      // (old PO). Save appends a CORRECTED audit note to the PO notes
      // when the totals actually change.
      bool passwordGated = false}) {
    final isEditing = po != null;
    // v2.7.157: one entry id per dialog, minted here (not per save
    // attempt) — the merge path skips an append when an entry with
    // this id is already recorded, so a retried save with the same id
    // can never double-add the bill. An edit reuses the PO's rows.
    final int poEntryId = DateTime.now().millisecondsSinceEpoch;
    final nameCtrl = TextEditingController(text: po?.vendorName ?? prefillVendor?.name ?? '');
    final contactCtrl = TextEditingController(text: po?.contactPerson ?? prefillVendor?.name ?? '');
    final phoneCtrl = TextEditingController(text: po?.phone ?? prefillVendor?.contact ?? '');
    final emailCtrl = TextEditingController(text: po?.email ?? '');
    final billedCtrl = TextEditingController(text: po != null && po.totalCost > 0 ? po.totalCost.toStringAsFixed(0) : '');
    final paidCtrl = TextEditingController(text: po != null && po.paidAmount > 0 ? po.paidAmount.toStringAsFixed(0) : '0');
    final noteCtrl = TextEditingController(text: po?.notes ?? '');
    String selectedStatus = po?.status ?? 'Pending';
    String? attachedBillUrl = po?.billUrl;
    DateTime selectedDate = DateTime.now();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Expanded (v2.7.203): the subtitle alone is
                      // wider than the sheet; it overflowed beside
                      // the close button even with a short name.
                      Expanded(
                        child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isEditing
                                ? 'Update Purchase Order #${po.id}'
                                : (prefillVendor != null ? 'Add to ${prefillVendor.name} PO' : 'New Purchase Order / Bill'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.headlineMedium.copyWith(color: GraphiteTheme.redAccent),
                          ),
                          if (!isEditing)
                            const Text(
                              'Orders for the same vendor automatically accumulate into one unified ledger',
                              style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                            ),
                        ],
                        ),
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
                    decoration: const InputDecoration(
                      labelText: 'Vendor / Company Name *',
                      prefixIcon: Icon(CupertinoIcons.building_2_fill),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: const InputDecoration(
                      labelText: 'Phone (WhatsApp Ledger)',
                      prefixIcon: Icon(CupertinoIcons.phone),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: billedCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: GraphiteTheme.ink),
                          decoration: const InputDecoration(
                            labelText: 'Total Bill (PKR) *',
                            prefixIcon: Icon(CupertinoIcons.money_dollar),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: paidCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: GraphiteTheme.ink),
                          decoration: const InputDecoration(
                            labelText: 'Paid Amount (PKR)',
                            prefixIcon: Icon(CupertinoIcons.checkmark_seal_fill),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (!isEditing) ...[
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: selectedDate,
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
                          setDialogState(() => selectedDate = picked);
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 12),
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
                                const Icon(CupertinoIcons.calendar,
                                    size: 18, color: AppTheme.primaryBlue),
                                const SizedBox(width: 10),
                                Text(
                                  'Entry date: ${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}',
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
                    const SizedBox(height: 12),
                  ],
                  // Order Status Selector
                  Row(
                    children: [
                      const Text('Fulfillment Status:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
                      const SizedBox(width: 12),
                      ChoiceChip(
                        label: const Text('Pending'),
                        selected: selectedStatus == 'Pending',
                        selectedColor: AppTheme.warningOrange.withValues(alpha: 0.3),
                        labelStyle: TextStyle(
                          color: selectedStatus == 'Pending' ? AppTheme.warningOrange : GraphiteTheme.slate,
                          fontWeight: selectedStatus == 'Pending' ? FontWeight.bold : FontWeight.normal,
                        ),
                        onSelected: (val) {
                          if (val) setDialogState(() => selectedStatus = 'Pending');
                        },
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: const Text('Received'),
                        selected: selectedStatus == 'Received',
                        selectedColor: AppTheme.successGreen.withValues(alpha: 0.3),
                        labelStyle: TextStyle(
                          color: selectedStatus == 'Received' ? AppTheme.successGreen : GraphiteTheme.slate,
                          fontWeight: selectedStatus == 'Received' ? FontWeight.bold : FontWeight.normal,
                        ),
                        onSelected: (val) {
                          if (val) setDialogState(() => selectedStatus = 'Received');
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    style: const TextStyle(color: GraphiteTheme.ink),
                    decoration: const InputDecoration(
                      labelText: 'Invoice # / Notes / Items description',
                      prefixIcon: Icon(CupertinoIcons.doc_plaintext),
                    ),
                  ),
                  const SizedBox(height: 14),
                  // Vendor Bill / Receipt Attachment
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.cardBackground,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: attachedBillUrl != null
                            ? GraphiteTheme.redAccent.withValues(alpha: 0.5)
                            : Colors.white10,
                      ),
                    ),
                    child: Row(
                      children: [
                        if (attachedBillUrl != null) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.memory(
                              base64Decode(
                                attachedBillUrl!.contains(',')
                                    ? attachedBillUrl!.split(',')[1]
                                    : attachedBillUrl!,
                              ),
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 48,
                                height: 48,
                                color: Colors.white10,
                                child: const Icon(CupertinoIcons.photo, color: Colors.white54),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Vendor Bill Attached',
                                  style: TextStyle(color: GraphiteTheme.redAccent, fontWeight: FontWeight.bold, fontSize: 13),
                                ),
                                Text(
                                  'Bill receipt photo saved with PO',
                                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(CupertinoIcons.trash, color: Colors.redAccent, size: 20),
                            onPressed: () => setDialogState(() => attachedBillUrl = null),
                          ),
                        ] else ...[
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: GraphiteTheme.redAccent.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(CupertinoIcons.photo_on_rectangle, color: GraphiteTheme.redAccent, size: 22),
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Attach Vendor Bill / Invoice',
                                  style: TextStyle(color: GraphiteTheme.ink, fontWeight: FontWeight.w600, fontSize: 13),
                                ),
                                Text(
                                  'Snap a picture of the paper bill or invoice',
                                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                                ),
                              ],
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: GraphiteTheme.redAccent,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            ),
                            icon: const Icon(CupertinoIcons.plus, size: 16),
                            label: const Text('Add', style: TextStyle(fontWeight: FontWeight.bold)),
                            onPressed: () async {
                              final img = await VendorPODetailsSheet.pickReceiptImage(ctx);
                              if (img != null) {
                                setDialogState(() => attachedBillUrl = img);
                              }
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryTeal,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                      label: Text(isEditing ? 'Update Purchase Order' : 'Save Purchase Order', style: const TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: () async {
                        final name = nameCtrl.text.trim();
                        final phone = phoneCtrl.text.trim();
                        final billed = double.tryParse(billedCtrl.text.trim()) ?? 0;
                        final paid = double.tryParse(paidCtrl.text.trim()) ?? 0;

                        if (name.isEmpty || billed <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter vendor name and billed amount (> 0)')),
                          );
                          return;
                        }

                        final paymentStatus = paid >= billed && billed > 0 ? 'Paid' : (paid > 0 ? 'Partially Paid' : 'Unpaid');

                        // Backdate only when creating: a picked past date
                        // stamps the new rows with their book date; today
                        // keeps the exact now-stamp behavior.
                        final now = DateTime.now();
                        final isToday = selectedDate.year == now.year &&
                            selectedDate.month == now.month &&
                            selectedDate.day == now.day;
                        final DateTime? entryDate =
                            (!isEditing && !isToday) ? selectedDate : null;

                        // Password-gated PO edits leave an audit note in
                        // the PO notes, but only when totals change.
                        final totalsChanged = isEditing &&
                            (billed != po!.totalCost ||
                                paid != po.paidAmount);
                        final auditSuffix =
                            (passwordGated && totalsChanged)
                                ? poCorrectionAuditSuffix(
                                    oldBilled: po!.totalCost,
                                    oldPaid: po!.paidAmount,
                                    newBilled: billed,
                                    newPaid: paid,
                                  )
                                : '';

                        // v2.7.141: the sheet snaps shut first (keyboard
                        // dismissed, dismiss awaited); the save runs after
                        // it, so its stream rebuilds cannot jank the
                        // close. The upsert is idempotent (same PO id),
                        // so a retry is safe.
                        await dismissSheetPromptly(ctx);
                        await runSaveWithFeedback<void>(
                          screenContext: context,
                          savingMessage: 'Saving purchase order…',
                          failedMessage: 'Failed to save purchase order',
                          failureMessageForError: (e) =>
                              vendorRecordActionFailureMessage(
                            action: 'save this purchase order',
                            error: e,
                          ),
                          save: () => context.read<FirebaseService>().saveVendorPurchaseOrder(
                            // The PO node key, not the legacy numeric id:
                            // push-key POs parse to id 0, so saving under
                            // "0" created a duplicate instead of editing.
                            id: po?.key,
                            vendorId: po?.vendorId ?? prefillVendor?.id,
                            vendorName: name,
                            contactPerson: contactCtrl.text.trim().isNotEmpty ? contactCtrl.text.trim() : name,
                            phone: phone,
                            email: emailCtrl.text.trim(),
                            totalAmount: billed,
                            paidAmount: paid,
                            status: selectedStatus,
                            paymentStatus: paymentStatus,
                            notes: noteCtrl.text.trim() + auditSuffix,
                            billUrl: attachedBillUrl,
                            items: po?.items,
                            payments: po?.payments,
                            orderEntries: po?.orderEntries,
                            entryDate: entryDate,
                            entryId: poEntryId,
                          ),
                          onSaved: (_) async {},
                        );

                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            // Black text (v2.7.203): primaryTeal is
                            // near-white platinum and the theme's
                            // SnackBar text is near-white too — the
                            // message was invisible.
                            content: Text(isEditing ? 'Purchase Order updated!' : 'Purchase Order created!', style: const TextStyle(color: Colors.black)),
                            backgroundColor: AppTheme.primaryTeal,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ============================================================================
  // DIALOGS: ADD / EDIT VENDOR PROFILE
  // ============================================================================
  void _showAddEditVendorDialog(BuildContext context, {VendorModel? vendor}) {
    final isEditing = vendor != null;
    // v2.7.157: one key per dialog for a new vendor, minted here (not
    // per save attempt) — the service verifies the write and a retry
    // with the same key writes the same node, so a retried save can
    // never duplicate the vendor. An edit reuses its key.
    final String vendorKey = vendor?.key ??
        DateTime.now().millisecondsSinceEpoch.toString();
    final nameCtrl = TextEditingController(text: vendor?.name ?? '');
    final phoneCtrl = TextEditingController(text: vendor?.contact ?? '');
    String selectedCat = vendor?.category ?? 'General';
    if (!_vendorCategories.contains(selectedCat) && selectedCat != 'ALL') {
      selectedCat = 'General';
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        isEditing ? 'Edit Vendor Profile' : 'New Vendor Profile',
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
                    decoration: const InputDecoration(
                      labelText: 'Vendor / Company Name *',
                      prefixIcon: Icon(CupertinoIcons.building_2_fill),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Contact Phone Number (WhatsApp)',
                      prefixIcon: Icon(CupertinoIcons.phone),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('Category:', style: TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _vendorCategories.where((c) => c != 'ALL').map((c) {
                      final isSelected = selectedCat == c;
                      return ChoiceChip(
                        label: Text(c),
                        selected: isSelected,
                        selectedColor: AppTheme.primaryTeal.withValues(alpha: 0.3),
                        labelStyle: TextStyle(
                          color: isSelected ? AppTheme.primaryTeal : GraphiteTheme.slate,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                          fontSize: 12,
                        ),
                        onSelected: (val) {
                          if (val) setDialogState(() => selectedCat = c);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryTeal,
                        foregroundColor: Colors.black,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(CupertinoIcons.checkmark_alt_circle),
                      label: Text(isEditing ? 'Update Vendor' : 'Save Vendor Profile', style: const TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: () async {
                        final name = nameCtrl.text.trim();
                        final phone = phoneCtrl.text.trim();

                        if (name.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Please enter vendor name')),
                          );
                          return;
                        }

                        // v2.7.141: the sheet snaps shut first; the save
                        // runs after it. The upsert is idempotent (same
                        // vendor id), so a retry is safe.
                        await dismissSheetPromptly(ctx);
                        await runSaveWithFeedback<void>(
                          screenContext: context,
                          savingMessage: 'Saving vendor…',
                          failedMessage: 'Failed to save vendor',
                          save: () => context.read<FirebaseService>().saveVendor(
                            id: vendor?.id.toString(),
                            key: vendorKey,
                            name: name,
                            contact: phone,
                            category: selectedCat,
                          ),
                          onSaved: (_) async {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                // Black text (v2.7.203): near-white
                                // on near-white was invisible.
                                content: Text(isEditing ? 'Vendor updated!' : 'Vendor profile saved!', style: const TextStyle(color: Colors.black)),
                                backgroundColor: AppTheme.primaryTeal,
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ============================================================================
  // TAB 3: PAYMENT LEDGER (Audit stream of all vendor payments with 30-min undo)
  // ============================================================================
  Widget _buildPaymentLedgerTab(FirebaseService firebaseService) {
    return StreamBuilder<List<PurchaseOrderModel>>(
      initialData: firebaseService.cachedPurchaseOrders,
      stream: firebaseService.getPurchaseOrdersStream(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
          return const Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: ShimmerList(itemCount: 5, itemHeight: 120),
          );
        }
        if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
          return AppErrorWidget(
            message: 'Failed to load payments: ${snapshot.error}',
            onRetry: () => setState(() {}),
          );
        }

        final pos = snapshot.data ?? [];
        final List<Map<String, dynamic>> allPayments = [];

        for (final po in pos) {
          for (int i = 0; i < po.payments.length; i++) {
            final p = po.payments[i];
            if (p is Map) {
              final map = Map<String, dynamic>.from(p);
              map['po_id'] = po.id;
              map['po_key'] = po.key.isNotEmpty ? po.key : po.id.toString();
              map['vendor_name'] = po.vendorName;
              map['payment_index'] = i;
              allPayments.add(map);
            }
          }
        }

        // Pending vendor payments (v2.7.183): queued payments show
        // here too, marked Pending, and count in the total above.
        // Server-landed ones are skipped — the server row is the
        // truth once it lands.
        final pendingPaymentItems = <PendingWrite>[];
        for (final item in firebaseService.pendingOutbox) {
          if (item.kind != PendingWriteKind.vendorPayment) continue;
          final paymentId = item.payload['paymentId']?.toString() ?? '';
          final alreadyOnServer = paymentId.isNotEmpty &&
              allPayments.any(
                  (p) => p['id']?.toString() == paymentId);
          if (alreadyOnServer) continue;
          pendingPaymentItems.add(item);
          allPayments.add(<String, dynamic>{
            'id': paymentId,
            'amount': item.amount,
            'payment_method': item.payload['paymentMethod'] ?? 'Cash',
            'timestamp': (item.payload['displayRow'] is Map
                    ? (item.payload['displayRow'] as Map)['timestamp']
                    : null) ??
                item.payload['paymentDateIso'] ??
                DateTime.fromMillisecondsSinceEpoch(item.createdAtMs)
                    .toIso8601String(),
            'created_at': item.payload['createdAtIso'] ??
                DateTime.fromMillisecondsSinceEpoch(item.createdAtMs)
                    .toIso8601String(),
            'notes': item.payload['paymentNotes'] ?? '',
            'po_id': item.payload['poId'] ?? '',
            'po_key': item.payload['poId'] ?? '',
            'vendor_name': item.customerName,
            'payment_index': -1,
            'is_pending': true,
            'pending_item': item,
          });
        }

        // Sort descending by timestamp
        allPayments.sort((a, b) {
          final tA = a['timestamp']?.toString() ?? '';
          final tB = b['timestamp']?.toString() ?? '';
          return tB.compareTo(tA);
        });

        final double totalPaidAllTime = allPayments.fold<double>(
          0.0,
          (sum, p) => sum + ((p['amount'] is num) ? (p['amount'] as num).toDouble() : (double.tryParse(p['amount']?.toString() ?? '') ?? 0.0)),
        );

        // One scrollable: the KPI card scrolls away above the list —
        // nothing stays pinned except the AppBar.
        return RefreshIndicator(
          onRefresh: () async => setState(() {}),
          child: CustomScrollView(
            slivers: [
              // Summary KPI
              SliverToBoxAdapter(
                child: Container(
                margin: const EdgeInsets.all(AppTheme.spacingM),
                padding: const EdgeInsets.all(AppTheme.spacingM),
                decoration: BoxDecoration(
                  color: AppTheme.cardBackground,
                  borderRadius: BorderRadius.circular(AppTheme.radiusL),
                  border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Expanded (v2.7.203): the pending note below
                    // overflowed the card beside the icon.
                    Expanded(
                      child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total Vendor Payments Disbursed',
                          style: AppTheme.labelMedium.copyWith(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                          '${AppDateUtils.formatCurrency(totalPaidAllTime)}',
                          style: AppTheme.headlineLarge.copyWith(
                            color: AppTheme.successGreen,
                            fontWeight: FontWeight.bold,
                          ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${allPayments.length} Payment installments recorded',
                          style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11),
                        ),
                        // Pending-inclusive total (v2.7.183): the figure
                        // above already counts pending payments.
                        if (pendingPaymentItems.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Includes ${AppDateUtils.formatCurrency(pendingPaymentItems.fold<double>(0.0, (sum, item) => sum + item.amount))} pending — not yet on the server',
                              style: const TextStyle(
                                color: AppTheme.warningOrange,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.green.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(AppTheme.radiusM),
                      ),
                      child: const Icon(CupertinoIcons.creditcard_fill, color: AppTheme.successGreen, size: 30),
                    ),
                  ],
                ),
                ),
              ),

              // Payments list — scrolls as one with the KPI above.
              if (allPayments.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(CupertinoIcons.creditcard, size: 64, color: AppTheme.textSecondary),
                        SizedBox(height: 12),
                        Text('No vendor payments recorded yet.', style: TextStyle(color: AppTheme.textSecondary)),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM, vertical: 8),
                  sliver: SliverList.separated(
                        itemCount: allPayments.length,
                        separatorBuilder: (_, __) => const SizedBox(height: AppTheme.spacingS),
                        itemBuilder: (context, index) {
                          final pay = allPayments[index];
                          final double amount = (pay['amount'] is num) ? (pay['amount'] as num).toDouble() : (double.tryParse(pay['amount']?.toString() ?? '') ?? 0.0);
                          final String method = displayPaymentMethod(pay['payment_method']?.toString() ?? 'Cash');
                          final String time = pay['timestamp']?.toString() ?? '';
                          final String notes = pay['notes']?.toString() ?? '';
                          // Pending row (v2.7.183): queued payment, not
                          // yet on the server.
                          final isPending = pay['is_pending'] == true;
                          final String vendorName = pay['vendor_name']?.toString() ?? 'Vendor';
                          final dynamic poId = pay['po_id'];
                          final dynamic paymentId = pay['id'] ?? pay['payment_index'];

                          // Grace window runs from entry time, not
                          // the possibly backdated book date.
                          final remainingMins =
                              vendorRecordGraceRemainingMinutes(pay);

                          return Container(
                            padding: const EdgeInsets.all(AppTheme.spacingM),
                            decoration: BoxDecoration(
                              color: AppTheme.cardBackground,
                              borderRadius: BorderRadius.circular(AppTheme.radiusM),
                              border: Border.all(color: isPending
                                  ? AppTheme.warningOrange.withValues(alpha: 0.4)
                                  : Colors.green.withValues(alpha: 0.2)),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 20,
                                  backgroundColor: Colors.green.withValues(alpha: 0.2),
                                  child: const Icon(CupertinoIcons.checkmark_alt, color: AppTheme.successGreen, size: 20),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        vendorName,
                                        style: AppTheme.bodyLarge.copyWith(fontWeight: FontWeight.bold),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'PO #$poId • $method ${notes.isNotEmpty ? '• $notes' : ''}',
                                        style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11),
                                      ),
                                      if (time.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          AppDateUtils.formatDateTime(time),
                                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      '${AppDateUtils.formatCurrency(amount)}',
                                      style: AppTheme.titleMedium.copyWith(
                                        color: AppTheme.successGreen,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    // Pending rows (v2.7.183) have no Undo:
                                    // the server row does not exist yet, so
                                    // there is nothing to undo — Discard
                                    // lives in the pending dialog.
                                    if (isPending)
                                      InkWell(
                                        onTap: () => showPendingWriteDialog(
                                            context,
                                            pay['pending_item']
                                                as PendingWrite),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: AppTheme.warningOrange
                                                .withValues(alpha: 0.15),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(
                                                color: AppTheme.warningOrange
                                                    .withValues(alpha: 0.4)),
                                          ),
                                          child: const Text(
                                            'PENDING',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color:
                                                  AppTheme.warningOrange,
                                            ),
                                          ),
                                        ),
                                      )
                                    else
                                      InkWell(
                                        onTap: () async {
                                          // Old records need the admin password
                                        // first; young records undo as before.
                                        final isOld =
                                            isVendorRecordPastGraceWindow(pay);
                                        if (isOld) {
                                          final allowed = await AdminPasswordGate
                                              .requireAdminPassword(
                                            context,
                                            isOldRecord: true,
                                            actionLabel:
                                                'Delete this payment of ${AppDateUtils.formatCurrency(amount)} for $vendorName.',
                                          );
                                          if (!context.mounted) {
                                            return;
                                          }
                                          if (!allowed) {
                                            // A refused gate must report
                                            // instead of returning silently
                                            // and leaving the row on screen
                                            // with no explanation.
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                    'Admin password is required to undo an entry entered more than 30 minutes ago.'),
                                                backgroundColor:
                                                    AppTheme.errorRed,
                                              ),
                                            );
                                            return;
                                          }
                                        }
                                        final confirm = await showDialog<bool>(
                                          context: context,
                                          builder: (c) => AlertDialog(
                                            backgroundColor: AppTheme.surfaceDark,
                                            title: const Text('Undo Vendor Payment?'),
                                            content: Text('Remove this payment installment of ${AppDateUtils.formatCurrency(amount)} for $vendorName?${isOld ? '' : ' ($remainingMins min left in 30-min window)'}'),
                                            actions: [
                                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                              ElevatedButton(
                                                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
                                                onPressed: () => Navigator.pop(c, true),
                                                child: const Text('Remove'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (confirm == true) {
                                          try {
                                            final targetKey = pay['po_key']?.toString() ?? poId.toString();
                                            // Bounded wait, like the PO
                                            // sheet: a stalled delete must
                                            // report instead of hanging
                                            // silently with no message.
                                            await awaitVendorDelete(
                                              firebaseService.deleteVendorPayment(
                                                poId: targetKey,
                                                paymentId: paymentId,
                                                bypassTimeCheck: isOld,
                                              ),
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Payment installment removed and balance restored!'), backgroundColor: AppTheme.errorRed),
                                              );
                                            }
                                          } catch (e) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(content: Text(vendorRecordActionFailureMessage(action: 'delete this payment', error: e)), backgroundColor: AppTheme.errorRed),
                                              );
                                            }
                                          }
                                        }
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.red.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
                                        ),
                                        child: Text(
                                          isVendorRecordPastGraceWindow(pay)
                                              ? 'Undo'
                                              : 'Undo (${remainingMins}m)',
                                          style: const TextStyle(color: Colors.redAccent, fontSize: 10, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ============================================================================
  // TAB 4: ORDER ENTRIES (Itemized invoice deliveries ledger across all vendors)
  // ============================================================================
  Widget _buildOrderEntriesTab(FirebaseService firebaseService) {
    return StreamBuilder<List<PurchaseOrderModel>>(
      initialData: firebaseService.cachedPurchaseOrders,
      stream: firebaseService.getPurchaseOrdersStream(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && (!snapshot.hasData || snapshot.data == null)) {
          return const Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: ShimmerList(itemCount: 5, itemHeight: 120),
          );
        }
        if (snapshot.hasError && (!snapshot.hasData || snapshot.data == null)) {
          return AppErrorWidget(
            message: 'Failed to load order deliveries: ${snapshot.error}',
            onRetry: () => setState(() {}),
          );
        }

        final pos = snapshot.data ?? [];
        final List<Map<String, dynamic>> allEntries = [];

        for (final po in pos) {
          for (int i = 0; i < po.orderEntries.length; i++) {
            final entry = po.orderEntries[i];
            if (entry is Map) {
              final map = Map<String, dynamic>.from(entry);
              map['po_id'] = po.id;
              map['po_key'] = po.key.isNotEmpty ? po.key : po.id.toString();
              map['vendor_name'] = po.vendorName;
              map['entry_index'] = i;
              allEntries.add(map);
            }
          }
        }

        // Pending order entries (v2.7.183): queued bills — and the
        // bill inside a queued whole new PO — show here too, marked
        // Pending, and count in the total above. Server-landed ones
        // are skipped.
        final pendingEntryItems = <PendingWrite>[];
        for (final item in firebaseService.pendingOutbox) {
          if (item.kind != PendingWriteKind.vendorBill &&
              item.kind != PendingWriteKind.vendorPo) {
            continue;
          }
          final entryId = item.payload['entryId']?.toString() ?? '';
          final alreadyOnServer = entryId.isNotEmpty &&
              allEntries.any((e) => e['id']?.toString() == entryId);
          if (alreadyOnServer) continue;
          pendingEntryItems.add(item);
          allEntries.add(<String, dynamic>{
            'id': entryId,
            'amount': item.amount,
            'notes': item.payload['notes']?.toString() ??
                'Stock delivery invoice',
            'timestamp': (item.payload['displayRow'] is Map
                    ? (item.payload['displayRow'] as Map)['timestamp']
                    : null) ??
                DateTime.fromMillisecondsSinceEpoch(item.createdAtMs)
                    .toIso8601String(),
            'created_at': item.payload['createdAtIso'] ??
                DateTime.fromMillisecondsSinceEpoch(item.createdAtMs)
                    .toIso8601String(),
            'po_id': item.payload['poId'] ?? '',
            'po_key': item.payload['poId'] ?? '',
            'vendor_name': item.customerName,
            'entry_index': -1,
            'is_pending': true,
            'pending_item': item,
          });
        }

        // Sort descending by timestamp
        allEntries.sort((a, b) {
          final tA = a['timestamp']?.toString() ?? '';
          final tB = b['timestamp']?.toString() ?? '';
          return tB.compareTo(tA);
        });

        final double totalDeliveriesBilled = allEntries.fold<double>(
          0.0,
          (sum, e) => sum + ((e['amount'] is num) ? (e['amount'] as num).toDouble() : (double.tryParse(e['amount']?.toString() ?? '') ?? 0.0)),
        );

        // One scrollable: the KPI card scrolls away above the list —
        // nothing stays pinned except the AppBar.
        return RefreshIndicator(
          onRefresh: () async => setState(() {}),
          child: CustomScrollView(
            slivers: [
              // Summary KPI
              SliverToBoxAdapter(
                child: Container(
                margin: const EdgeInsets.all(AppTheme.spacingM),
                padding: const EdgeInsets.all(AppTheme.spacingM),
                decoration: BoxDecoration(
                  color: AppTheme.cardBackground,
                  borderRadius: BorderRadius.circular(AppTheme.radiusL),
                  border: Border.all(color: GraphiteTheme.platinum.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Expanded (v2.7.203): the pending note below
                    // overflowed the card beside the icon.
                    Expanded(
                      child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Total Stock Deliveries Invoiced',
                          style: AppTheme.labelMedium.copyWith(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                          '${AppDateUtils.formatCurrency(totalDeliveriesBilled)}',
                          style: AppTheme.headlineLarge.copyWith(
                            color: AppTheme.primaryCyan,
                            fontWeight: FontWeight.bold,
                          ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${allEntries.length} Stock deliveries logged',
                          style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11),
                        ),
                        // Pending-inclusive total (v2.7.183): the figure
                        // above already counts pending bills.
                        if (pendingEntryItems.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Includes ${AppDateUtils.formatCurrency(pendingEntryItems.fold<double>(0.0, (sum, item) => sum + item.amount))} pending — not yet on the server',
                              style: const TextStyle(
                                color: AppTheme.warningOrange,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: GraphiteTheme.platinum.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(AppTheme.radiusM),
                      ),
                      child: const Icon(CupertinoIcons.cube_box_fill, color: AppTheme.primaryCyan, size: 30),
                    ),
                  ],
                ),
                ),
              ),

              // Deliveries list — scrolls as one with the KPI above.
              if (allEntries.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: const Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(CupertinoIcons.cube_box, size: 64, color: AppTheme.textSecondary),
                        SizedBox(height: 12),
                        Text('No order deliveries recorded yet.', style: TextStyle(color: AppTheme.textSecondary)),
                      ],
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM, vertical: 8),
                  sliver: SliverList.separated(
                        itemCount: allEntries.length,
                        separatorBuilder: (_, __) => const SizedBox(height: AppTheme.spacingS),
                        itemBuilder: (context, index) {
                          final entry = allEntries[index];
                          final double amount = (entry['amount'] is num) ? (entry['amount'] as num).toDouble() : (double.tryParse(entry['amount']?.toString() ?? '') ?? 0.0);
                          final String notes = entry['notes']?.toString() ?? 'Stock delivery invoice';
                          final String time = entry['timestamp']?.toString() ?? '';
                          final String vendorName = entry['vendor_name']?.toString() ?? 'Vendor';
                          final dynamic poId = entry['po_id'];
                          final dynamic entryId = entry['id'] ?? entry['entry_index'];
                          // Pending row (v2.7.183): queued bill, not yet
                          // on the server.
                          final isPending = entry['is_pending'] == true;

                          // Grace window runs from entry time, not
                          // the possibly backdated book date.
                          final remainingMins =
                              vendorRecordGraceRemainingMinutes(entry);

                          return Container(
                            padding: const EdgeInsets.all(AppTheme.spacingM),
                            decoration: BoxDecoration(
                              color: AppTheme.cardBackground,
                              borderRadius: BorderRadius.circular(AppTheme.radiusM),
                              border: Border.all(color: isPending
                                  ? AppTheme.warningOrange.withValues(alpha: 0.4)
                                  : GraphiteTheme.platinum.withValues(alpha: 0.2)),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 20,
                                  backgroundColor: GraphiteTheme.platinum.withValues(alpha: 0.2),
                                  child: const Icon(CupertinoIcons.cube_box, color: AppTheme.primaryCyan, size: 20),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        vendorName,
                                        style: AppTheme.bodyLarge.copyWith(fontWeight: FontWeight.bold),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'PO #$poId • $notes',
                                        style: const TextStyle(color: GraphiteTheme.slate, fontSize: 11),
                                      ),
                                      if (time.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          AppDateUtils.formatDateTime(time),
                                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      '${AppDateUtils.formatCurrency(amount)}',
                                      style: AppTheme.titleMedium.copyWith(
                                        color: AppTheme.primaryCyan,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    // Pending rows (v2.7.183) have no Undo:
                                    // the server row does not exist yet, so
                                    // there is nothing to undo — Discard
                                    // lives in the pending dialog.
                                    if (isPending)
                                      InkWell(
                                        onTap: () => showPendingWriteDialog(
                                            context,
                                            entry['pending_item']
                                                as PendingWrite),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 7, vertical: 3),
                                          decoration: BoxDecoration(
                                            color: AppTheme.warningOrange
                                                .withValues(alpha: 0.15),
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(
                                                color: AppTheme.warningOrange
                                                    .withValues(alpha: 0.4)),
                                          ),
                                          child: const Text(
                                            'PENDING',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color:
                                                  AppTheme.warningOrange,
                                            ),
                                          ),
                                        ),
                                      )
                                    else
                                      InkWell(
                                        onTap: () async {
                                          // Old records need the admin password
                                          // first; young records undo as before.
                                          final isOld =
                                              isVendorRecordPastGraceWindow(entry);
                                          if (isOld) {
                                            final allowed = await AdminPasswordGate
                                                .requireAdminPassword(
                                              context,
                                              isOldRecord: true,
                                              actionLabel:
                                                  'Delete this order delivery of ${AppDateUtils.formatCurrency(amount)} for $vendorName.',
                                          );
                                          if (!context.mounted) {
                                            return;
                                          }
                                          if (!allowed) {
                                            // A refused gate must report
                                            // instead of returning silently
                                            // and leaving the row on screen
                                            // with no explanation.
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                    'Admin password is required to undo an entry entered more than 30 minutes ago.'),
                                                backgroundColor:
                                                    AppTheme.errorRed,
                                              ),
                                            );
                                            return;
                                          }
                                        }
                                        final confirm = await showDialog<bool>(
                                          context: context,
                                          builder: (c) => AlertDialog(
                                            backgroundColor: AppTheme.surfaceDark,
                                            title: const Text('Undo Order Delivery?'),
                                            content: Text('Remove this order delivery of ${AppDateUtils.formatCurrency(amount)} for $vendorName?${isOld ? '' : ' ($remainingMins min left in 30-min window)'}'),
                                            actions: [
                                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                                              ElevatedButton(
                                                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
                                                onPressed: () => Navigator.pop(c, true),
                                                child: const Text('Remove'),
                                              ),
                                            ],
                                          ),
                                        );
                                        if (confirm == true) {
                                          try {
                                            final targetKey = entry['po_key']?.toString() ?? poId.toString();
                                            // Bounded wait, like the PO
                                            // sheet: a stalled delete must
                                            // report instead of hanging
                                            // silently with no message.
                                            await awaitVendorDelete(
                                              firebaseService.deleteVendorOrderEntry(
                                                poId: targetKey,
                                                entryId: entryId,
                                                bypassTimeCheck: isOld,
                                              ),
                                            );
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                const SnackBar(content: Text('Order delivery invoice removed and PO cost adjusted!'), backgroundColor: AppTheme.errorRed),
                                              );
                                            }
                                          } catch (e) {
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(content: Text(vendorRecordActionFailureMessage(action: 'delete this bill', error: e)), backgroundColor: AppTheme.errorRed),
                                              );
                                            }
                                          }
                                        }
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Colors.red.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(4),
                                          border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
                                        ),
                                        child: Text(
                                          isVendorRecordPastGraceWindow(entry)
                                              ? 'Undo'
                                              : 'Undo (${remainingMins}m)',
                                          style: const TextStyle(color: Colors.redAccent, fontSize: 10, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Confirm dialog + delete. Returns true only when the PO was
  /// actually deleted, so the swipe-to-delete row dismisses on success
  /// and snaps back on cancel or failure. Records older than 30 minutes
  /// need the admin password first; young records work as before.
  /// The delete itself runs through the existing service transaction
  /// with the time check bypassed only after the gate passes.
  Future<bool> _confirmDeletePO(BuildContext context, PurchaseOrderModel po) async {
    final poRecord = <String, dynamic>{
      'id': po.id,
      'created_at': po.createdAt,
      'timestamp': po.timestamp,
    };
    final isOld = isVendorRecordPastGraceWindow(poRecord);
    if (isOld) {
      final allowed = await AdminPasswordGate.requireAdminPassword(
        context,
        isOldRecord: true,
        actionLabel:
            'Delete PO #${po.id} for "${po.vendorName}".',
      );
      if (!allowed) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'Admin password is required to delete an entry entered more than 30 minutes ago.'),
              backgroundColor: AppTheme.errorRed,
            ),
          );
        }
        return false;
      }
      if (!context.mounted) return false;
    }
    final remainingMins = vendorRecordGraceRemainingMinutes(poRecord);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Purchase Order?'),
        content: Text(
          'Delete PO #${po.id} for "${po.vendorName}"?\n'
          'Billed ${AppDateUtils.formatCurrency(po.totalCost)} • '
          'paid ${AppDateUtils.formatCurrency(po.paidAmount)} • '
          'due ${AppDateUtils.formatCurrency(po.balanceDue)}.'
          '${isOld ? '' : ' ($remainingMins min left to undo)'}',
        ),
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
      await context.read<FirebaseService>().deleteVendorPurchaseOrder(
            po.key.isNotEmpty ? po.key : po.id.toString(),
            bypassTimeCheck: isOld,
          );
    } catch (e) {
      if (!context.mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(vendorRecordActionFailureMessage(action: 'delete this purchase order', error: e)), backgroundColor: AppTheme.errorRed),
      );
      return false;
    }
    if (!context.mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Deleted PO for ${po.vendorName}'), backgroundColor: AppTheme.errorRed),
    );
    return true;
  }

  void _confirmDeleteVendor(BuildContext context, VendorModel vendor) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        title: const Text('Delete Vendor Profile?'),
        content: Text('Are you sure you want to delete vendor "${vendor.name}"? This will not delete historical purchase orders.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppTheme.errorRed),
            onPressed: () async {
              // v2.7.141: the dialog snaps shut first; the delete runs
              // after it. Removing a row twice is a no-op, so a retry
              // is safe.
              await dismissSheetPromptly(ctx);
              await runSaveWithFeedback<void>(
                screenContext: context,
                savingMessage: 'Deleting vendor…',
                failedMessage: 'Failed to delete vendor',
                save: () => context.read<FirebaseService>().deleteVendor(
                  vendor.id.toString(),
                  key: vendor.key,
                ),
                onSaved: (_) async {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Deleted vendor profile for ${vendor.name}'), backgroundColor: AppTheme.errorRed),
                  );
                },
              );
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

/// Helper wrapper that preserves TabBarView tab state to eliminate re-rendering or screen blinking
class _VendorKeepAliveWrapper extends StatefulWidget {
  final Widget child;
  const _VendorKeepAliveWrapper({required this.child});

  @override
  State<_VendorKeepAliveWrapper> createState() => _VendorKeepAliveWrapperState();
}

class _VendorKeepAliveWrapperState extends State<_VendorKeepAliveWrapper>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
