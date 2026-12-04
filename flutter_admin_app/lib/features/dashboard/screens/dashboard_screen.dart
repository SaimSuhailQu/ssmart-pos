import 'dart:async' show unawaited;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_host.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/header_title_geometry.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/header_status_cluster.dart';
import 'package:ssmart_pos_admin/core/widgets/demo_mode_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/offline_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/pressable.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_page_route.dart';
import 'package:ssmart_pos_admin/core/widgets/liquid_scaffold.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_cash_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_closings_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/total_sale_history_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_sheet.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_hero_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_metric_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_sales_chart.dart';
import 'package:ssmart_pos_admin/features/pos/screens/mobile_checkout_screen.dart';
import 'package:ssmart_pos_admin/features/quick_entry/screens/quick_entry_screen.dart';
import 'package:ssmart_pos_admin/features/transactions/screens/transactions_screen.dart';
import 'package:ssmart_pos_admin/core/drive_backup_scheduler.dart';
import 'package:ssmart_pos_admin/features/settings/screens/settings_screen.dart';
import 'package:ssmart_pos_admin/features/catalog/screens/catalog_screen.dart';
import 'package:ssmart_pos_admin/features/catalog/screens/items_to_bring_screen.dart';
import 'package:ssmart_pos_admin/models/item_to_bring.dart';
import 'package:ssmart_pos_admin/features/customers/screens/customers_khata_screen.dart';
import 'package:ssmart_pos_admin/features/expenses/screens/expenses_screen.dart';
import 'package:ssmart_pos_admin/features/vendors/screens/vendors_screen.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/error_widget.dart';
import 'package:ssmart_pos_admin/widgets/license_banner.dart';
import 'package:ssmart_pos_admin/widgets/manual_closing_dialog.dart';

/// Noir Graphite dashboard — "Option K (refined)" premium redesign.
///
/// Pure monochrome: platinum on true black. Bold type does the talking.
///
/// Every section arrives in a staggered cascade, numbers count up, and the
/// whole screen speaks the haptic vocabulary: taps tick, primary actions
/// knock, the chart scrubs, a long-press on the hero opens the Total
/// Sale history, and taps on the Online/Offline cards open that side's
/// cash detail.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  /// Bumped on every successful refresh so entrance animations replay.
  int _refreshCycle = 0;

  /// Header action icons (Option J): hidden by default; tapping the
  /// title swaps the status cluster out for the five icons. Local state
  /// only — collapsed again on every fresh dashboard build, no persistence,
  /// no auto-collapse on outside taps; manual toggle only.
  bool _headerExpanded = false;
  late final AnimationController _headerController;

  /// One staggered reveal animation per header action icon: 250 ms
  /// ease-out each, starting 60 ms after the previous icon (5 icons, so
  /// the controller runs 250 + 4 x 60 = 490 ms).
  late final List<Animation<double>> _headerIconAnimations;

  /// Status cluster fade (Option J): 0 = cluster fully visible (header
  /// collapsed), 1 = cluster gone (header expanded, icons in). Driven by
  /// the SAME controller as the icon reveal, on its first half (250 ms
  /// ease-out) — the same timing the Option D title slide used — so the
  /// cluster is clear of the trailing slot before the icons reach
  /// visible opacity, and the toggle-back restores it by the same path.
  late final Animation<double> _statusClusterAnimation;

  /// Bottom dock (Option A "Slide out"): collapsed to a slim grip strip by
  /// default; the dock slides up out of the strip on tap. Local state only.
  bool _dockExpanded = false;
  late final AnimationController _dockController;
  late final Animation<double> _dockAnimation;

  /// One stable stream instance. getDashboardSalesStream() builds a new
  /// query stream per call, and StreamBuilder resubscribes (re-download)
  /// whenever its stream instance changes — so the stream must NOT be
  /// created in build(). Pull-to-refresh recreates it (see _handleRefresh)
  /// so the window rolls past midnight for a session left open overnight.
  Stream<List<Sale>>? _salesStream;

  /// Items-to-bring streams created once in initState, one instance
  /// per StreamBuilder: these are single-subscription streams, so
  /// sharing one instance between the badge and the banner would
  /// double-listen, and creating them in build() would replay the
  /// list on every rebuild.
  late final Stream<List<ItemToBring>> _itemsBadgeStream;
  late final Stream<List<ItemToBring>> _itemsBannerStream;

  /// Latest-closing stream for the closing card: one instance, created
  /// once, for the same single-subscription reason as the streams
  /// above. The card subscribes when sales data exists; until the
  /// stream emits, the card shows its net-sales-only shape.
  late final Stream<LatestClosingSnapshot?> _latestClosingStream;

  /// Dashboard inputs stream (expenses, purchase orders, khata
  /// entries, closing records) for the five plain numbers: one
  /// instance, created once, same reason as above.
  late final Stream<DashboardInputs> _dashboardInputsStream;

  @override
  void initState() {
    super.initState();
    _headerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 490),
    );
    _headerIconAnimations = List.generate(5, (index) {
      const totalMs = 490.0;
      return CurvedAnimation(
        parent: _headerController,
        curve: Interval(
          index * 60 / totalMs,
          (index * 60 + 250) / totalMs,
          curve: Curves.easeOut,
        ),
      );
    });
    _statusClusterAnimation = CurvedAnimation(
      parent: _headerController,
      curve: const Interval(0.0, 0.5, curve: Curves.easeOut),
    );
    _dockController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    _dockAnimation = CurvedAnimation(
      parent: _dockController,
      curve: Curves.easeOut,
    );
    _salesStream = context.read<FirebaseService>().getDashboardSalesStream();
    _itemsBadgeStream =
        context.read<FirebaseService>().getItemsToBringStream();
    _itemsBannerStream =
        context.read<FirebaseService>().getItemsToBringStream();
    _latestClosingStream =
        context.read<FirebaseService>().getLatestDailyCashStream();
    _dashboardInputsStream =
        context.read<FirebaseService>().getDashboardInputsStream();
    // Restart the print relay server when sharing is switched on
    // (Android only; the host no-ops on iOS and when sharing is off).
    // Without this, sharing would die with the app process and only
    // come back when the settings screen is opened again.
    unawaited(PrintRelayHost.instance.ensureStartedIfEnabled());

    // Automatic Drive backups: bind the scheduler to this screen's
    // FirebaseService (the dashboard outlives every sale screen),
    // and run the once-a-day check now and whenever the app comes
    // back to the foreground.
    WidgetsBinding.instance.addObserver(this);
    DriveBackupScheduler.bind(context.read<FirebaseService>());
    unawaited(DriveBackupScheduler.maybeNightly());

    // Claim master ownership for the UID-locked database rules
    // (first write wins; a no-op when already claimed). The phone is
    // the only claimer: its sign-in already enforces the owner account.
    unawaited(
      context.read<FirebaseService>().ensureMasterOwnership(
            context.read<AuthService>().currentUser?.uid,
          ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DriveBackupScheduler.unbind();
    _headerController.dispose();
    _dockController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(DriveBackupScheduler.maybeNightly());
    }
  }

  Future<void> _handleRefresh() async {
    try {
      final firebaseService = context.read<FirebaseService>();
      // Probe a THROWAWAY instance: .first listens to the stream, and a
      // single-subscription stream throws "Bad state: Stream has already
      // been listened to" if the StreamBuilder then listens to the SAME
      // instance (v2.6.4 regression: refresh showed that error over the
      // empty state). So the StreamBuilder gets its own fresh instance.
      await firebaseService
          .getDashboardSalesStream()
          .first
          .timeout(const Duration(seconds: 4));
      _salesStream = firebaseService.getDashboardSalesStream();
      await Haptics.success();
      if (mounted) setState(() => _refreshCycle++);
    } catch (_) {
      // Stream timeout or network fallback, state remains stable
    }
  }

  /// Header reveal toggle: tapping the SS MART title swaps the status
  /// cluster out for the action icons (or back in). Manual toggle only.
  /// forward()/reverse() retarget from the controller's current value,
  /// and the bool flips with the controller in the same setState, so
  /// rapid double-taps can't strand the animation mid-flight.
  void _toggleHeader() {
    unawaited(Haptics.tap());
    setState(() {
      _headerExpanded = !_headerExpanded;
      if (_headerExpanded) {
        _headerController.forward();
      } else {
        _headerController.reverse();
      }
    });
  }

  /// Bottom dock toggle: tapping the grip strip slides the dock up out of
  /// it (or back down into it). Manual toggle only.
  void _toggleDock() {
    unawaited(Haptics.tap());
    setState(() {
      _dockExpanded = !_dockExpanded;
      if (_dockExpanded) {
        _dockController.forward();
      } else {
        _dockController.reverse();
      }
    });
  }

  /// Option J header (mockup centered-j.png): ONE row using the full
  /// header width. Left edge: the title block, pinned — it never moves.
  /// Right edge: a fixed-width trailing slot holding EITHER the status
  /// cluster (collapsed: Online / Synced / Drive, tapping it opens the
  /// Sync & backup sheet) OR the five action icons (expanded). The
  /// title widget spans the full toolbar width (the AppBar has no
  /// leading, no actions slot, and zero title spacing). The cluster
  /// fades out with a small rightward drift on the first half of the
  /// same controller that reveals the icons, so the two never fight
  /// for the slot; the toggle-back restores the cluster by the same
  /// path. Both trailing subtrees are built ONCE here and captured by
  /// the animation builder as identical widget instances, so their
  /// stream/future state survives every animation tick.
  Widget _buildHeaderTitle(AuthService authService) {
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Built once: the subtrees below (badge stream, popup menu,
          // status streams) must not rebuild on every animation tick.
          // They are captured as identical widget instances; only the
          // Positioned/Opacity/Transform wrappers around them are
          // rebuilt per tick, so their stream/future state survives.
          final actionsArea = _buildHeaderActionsArea(authService);
          const statusCluster = HeaderStatusCluster();
          return AnimatedBuilder(
            animation: _headerController,
            builder: (context, child) {
              final v = _statusClusterAnimation.value;
              return Stack(
                children: [
                  // Title block: fixed at the left edge, its own tap
                  // target. Min-width row, so it sizes to its content
                  // and can never overflow its slot.
                  Positioned(
                    left: HeaderTitleGeometry.titleLeft,
                    top: 0,
                    bottom: 0,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggleHeader,
                      child: _headerTitleBlock(),
                    ),
                  ),
                  // Status cluster: opacity-0 and tap-dead when
                  // expanded, drifting ~8px right as it fades so the
                  // incoming icons read as pushing it aside. The
                  // Positioned stays a direct Stack child (a
                  // Positioned under an intervening render object
                  // throws); the ClipRect sits outside the drift so
                  // the slide stops at the slot's edge.
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: HeaderTitleGeometry.trailingSlotWidth,
                    child: ClipRect(
                      child: IgnorePointer(
                        ignoring: _headerExpanded,
                        child: Opacity(
                          opacity: 1 - v,
                          child: Transform.translate(
                            offset: Offset(8 * v, 0),
                            child: statusCluster,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Fixed-width actions area, flush right, exactly as
                  // before — the expanded state is pixel-identical.
                  Positioned(
                    right: 0,
                    top: 0,
                    bottom: 0,
                    width: HeaderTitleGeometry.actionsWidth,
                    child: actionsArea,
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  /// The SS MART title block: logo, "SS MART", flipping chevron,
  /// sacrificial spacer. Single line, vertically centred — no Online
  /// row under the title anymore (that status lives in the header
  /// cluster on the right now).
  Widget _headerTitleBlock() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          height: 34,
          width: 34,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: const LinearGradient(
              colors: [
                GraphiteTheme.platinumLight,
                GraphiteTheme.platinumDeep,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: GraphiteTheme.platinum.withValues(alpha: 0.25),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: const Text(
            'SS',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: GraphiteTheme.graphiteDeep,
            ),
          ),
        ),
        const SizedBox(width: 8),
        const Text(
          'SS MART',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: GraphiteTheme.ink,
          ),
        ),
        const SizedBox(width: 4),
        // Chevron affordance: flips with the header state so the
        // tap-to-reveal is discoverable.
        AnimatedRotation(
          turns: _headerExpanded ? 0.5 : 0.0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          child: const Icon(
            CupertinoIcons.chevron_down,
            size: 14,
            color: GraphiteTheme.slate,
          ),
        ),
        // Sacrificial spacer: if the title block is ever squeezed a
        // few px, this empty space overflows first — the chevron
        // keeps its own room (see _buildHeaderActionsArea).
        const SizedBox(width: 6),
      ],
    );
  }

  void _handleLogout() {
    showCupertinoDialog(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('Sign Out'),
        content: const Text('Are you sure you want to sign out?'),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(context),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () async {
              await Haptics.medium();
              if (!context.mounted) return;
              final auth = context.read<AuthService>();
              Navigator.pop(context);
              await auth.signOut();
            },
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }

  /// Yesterday's revenue (hero delta pill) + today's revenue bucketed by
  /// hour (hero sparkline) in ONE pass over the sales list. The old code ran
  /// two separate passes, each re-parsing every timestamp — on every sales
  /// stream event. Empty day → all zeros (flat baseline).
  ({double yesterday, List<double> hourly}) _dayStats(List<Sale> sales) {
    final now = DateTime.now();
    final yStart = DateTime(now.year, now.month, now.day - 1);
    final yEnd = DateTime(now.year, now.month, now.day);
    double yesterday = 0;
    final buckets = List<double>.filled(24, 0);
    for (final s in sales) {
      final ts = AppDateUtils.parseDateTime(s.timestamp);
      if (ts == null) continue;
      final local = ts.isUtc ? ts.toLocal() : ts;
      if (!local.isBefore(yStart) && local.isBefore(yEnd)) {
        yesterday += s.total;
      } else if (local.year == now.year &&
          local.month == now.month &&
          local.day == now.day) {
        buckets[local.hour] += s.total;
      }
    }
    return (
      yesterday: yesterday,
      hourly: buckets.sublist(0, now.hour + 1),
    );
  }

  /// Shared by the Copy Note button. Uses the dashboard's five plain
  /// numbers (v2.7.30 labels), so the note can never disagree with
  /// the cards on screen.
  Future<void> _copyDailySummary(DashboardDayTotals totals) async {
    final now = DateTime.now();
    final dateFormatted = '${now.day}/${now.month}/${now.year}';
    final timeFormatted =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final fmt = AppDateUtils.formatCurrency;

    final text = '🏪 *SS MART*\n'
        '📅 *DAILY CLOSING SALES NOTE*\n'
        '──────────────────────\n'
        '🗓️ *Date:* $dateFormatted\n'
        '⏰ *Time Recorded:* $timeFormatted\n'
        '──────────────────────\n'
        '✨ *TOTAL SALE:* ${fmt(totals.totalSale)}\n'
        '• Closing sale (online + offline): ${fmt(totals.closingSale)}\n'
        '• of which Udhaar from today\'s sales (already included in Closing sale above): ${fmt(totals.saleLinkedUdhaar)}\n'
        '• Expenses: ${fmt(totals.expensesTotal)}\n'
        '• Vendor payments: ${fmt(totals.vendorPaymentsTotal)}\n'
        '──────────────────────\n'
        '💳 *TODAY\'S TOTALS:*\n'
        '• Total Online: ${fmt(totals.totalOnline)}\n'
        '• Total Offline: ${fmt(totals.totalOffline)}\n'
        '• Total Udhaar Khata: ${fmt(totals.saleLinkedUdhaar)}\n'
        '• Total Expenses: ${fmt(totals.expensesTotal)}\n'
        '──────────────────────\n'
        '✅ *Generated via SS MART Admin Mobile*';

    await Clipboard.setData(ClipboardData(text: text));
    await Haptics.success();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('✅ Daily closing note copied to clipboard!'),
        backgroundColor: GraphiteTheme.graphiteCard,
        duration: Duration(seconds: 2),
      ),
    );
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final authService = context.read<AuthService>();
    final firebaseService = context.read<FirebaseService>();

    return LiquidScaffold(
      graphiteAmbience: true,
      appBar: AppBar(
        // Opaque graphite bar: scrolled content is masked cleanly under the
        // header instead of being chopped mid-glyph by the viewport edge.
        backgroundColor: GraphiteTheme.screenBase,
        elevation: 0,
        // No leading, no trailing actions slot, no title spacing: the
        // title widget below spans the full toolbar width, so the
        // left-pinned title and the flush-right trailing slot are
        // computed against the whole bar (see _buildHeaderTitle). The
        // geometry assumes no leading widget, as the header
        // arithmetic always has.
        automaticallyImplyLeading: false,
        titleSpacing: 0,
        centerTitle: false,
        shape: const Border(
          bottom: BorderSide(
            color: GraphiteTheme.cardBorder,
          ),
        ),
        title: _buildHeaderTitle(authService),
      ),
      // Primary action + quick actions live in a bottom-docked bar so they
      // never float over (or get overlapped by) dashboard content.
      bottomNavigationBar: _buildBottomActionBar(),
      body: Column(
        children: [
          const DemoModeBanner(),
          const LicenseBanner(),
          const OfflineBanner(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _handleRefresh,
              color: GraphiteTheme.platinum,
              child: StreamBuilder<List<Sale>>(
                initialData: firebaseService.cachedSales,
                stream: _salesStream ?? firebaseService.getSalesStream(),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      (!snapshot.hasData || snapshot.data == null)) {
                    // Skeleton placeholders shaped like the hero + metric
                    // grid — calmer than a spinner while metrics load.
                    return _buildLoadingSkeleton();
                  }
                  if (snapshot.hasError &&
                      (!snapshot.hasData || snapshot.data == null)) {
                    return AppErrorWidget(
                      message: 'Failed to load sales data',
                      error: snapshot.error.toString(),
                      onRetry: _handleRefresh,
                    );
                  }
                  if (!snapshot.hasData || snapshot.data!.isEmpty) {
                    return _buildEmptyState();
                  }

                  final allSales = snapshot.data!;
                  // The five plain numbers need the non-sales inputs
                  // too; until they arrive, keep the skeleton up
                  // rather than flashing sales-only figures.
                  return StreamBuilder<DashboardInputs>(
                    stream: _dashboardInputsStream,
                    builder: (context, inputsSnapshot) {
                      if (!inputsSnapshot.hasData) {
                        return _buildLoadingSkeleton();
                      }
                      final inputs = inputsSnapshot.data!;
                      final todaysMetrics =
                          DashboardMetrics.todayFromSales(allSales);
                      final weekMetrics = DashboardMetrics.fromSales(
                        allSales,
                        daysHistory: AppConstants.chartDaysHistory,
                      );
                      final dayStats = _dayStats(allSales);
                      final now = DateTime.now();
                      final today = DateTime(now.year, now.month, now.day);
                      final yesterday = today.subtract(
                        const Duration(days: 1),
                      );
                      final todayTotals = dashboardDayTotals(
                        day: today,
                        sales: allSales,
                        expenses: inputs.expenses,
                        orders: inputs.orders,
                        khata: inputs.khata,
                        closings: inputs.closings,
                      );
                      final yesterdayTotals = dashboardDayTotals(
                        day: yesterday,
                        sales: allSales,
                        expenses: inputs.expenses,
                        orders: inputs.orders,
                        khata: inputs.khata,
                        closings: inputs.closings,
                      );
                      // Computed here, where the inputs live, alongside
                      // the day totals — the history itself only opens
                      // on a hero long-press.
                      final historyRows = totalSaleHistory(
                        now: now,
                        sales: allSales,
                        expenses: inputs.expenses,
                        orders: inputs.orders,
                        khata: inputs.khata,
                        closings: inputs.closings,
                      );
                      return _buildDashboardContent(
                        todaysMetrics: todaysMetrics,
                        weekMetrics: weekMetrics,
                        hourlyRevenue: dayStats.hourly,
                        allSales: allSales,
                        todayTotals: todayTotals,
                        yesterdayTotals: yesterdayTotals,
                        historyRows: historyRows,
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Fixed-width header actions area — the v2.7.9 root-cause fix for the
  /// toggle-back corruption, kept verbatim under Option J. In v2.7.8 the
  /// trailing row's layout width changed with the animation: each icon
  /// collapsed to zero width when its interval value hit exactly 0, while
  /// the "TAP SS MART" hint kept its full layout width at every opacity
  /// (Opacity never shrinks layout). Mid-reverse the row measured ~242px
  /// against a 393px screen, the toolbar squeezed the title slot to ~0,
  /// and the title overflowed underneath the icons. Here the area is
  /// always exactly 5 x 40px = 200px and the reveal is visual only
  /// (opacity + translate, clipped to the area), so the trailing width
  /// is identical at every animation value, in both directions. There
  /// is no hint (the title itself is the button), so the Stack holds
  /// only the icons row.
  /// Width arithmetic at the expanded end (see HeaderTitleGeometry):
  /// title 139 + gap + trailing 200 = bar width with 38px spare at
  /// 393px and 5px spare at 360px — the title is never squeezed. The
  /// ClipRect below stops every icon's -18px slide at the area's edge.
  Widget _buildHeaderActionsArea(AuthService authService) {
    final actions = _headerActionWidgets(authService);
    return SizedBox(
      width: HeaderTitleGeometry.actionsWidth,
      child: ClipRect(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < actions.length; i++)
              _staggeredHeaderIcon(i, actions[i]),
          ],
        ),
      ),
    );
  }

  /// The five header action icons, in order. Destinations are exactly the
  /// v2.7.8 ones.
  List<Widget> _headerActionWidgets(AuthService authService) {
    return [
      _appBarAction(
        icon: CupertinoIcons.cart_badge_plus,
        tooltip: 'Mobile POS Billing',
        onTap: () => _go(const MobileCheckoutScreen()),
      ),
      _appBarAction(
        icon: CupertinoIcons.calendar_badge_plus,
        tooltip: 'Daily Closing Sales',
        onTap: () => _go(const DailyClosingsScreen()),
      ),
      StreamBuilder<List<ItemToBring>>(
        stream: _itemsBadgeStream,
        builder: (context, snap) {
          final pendingCount =
              (snap.data ?? []).where((i) => !i.isBrought).length;
          return Stack(
            alignment: Alignment.center,
            children: [
              _appBarAction(
                icon: CupertinoIcons.list_bullet_below_rectangle,
                tooltip: 'Items to Bring ($pendingCount pending)',
                onTap: () => _go(const ItemsToBringScreen()),
              ),
              if (pendingCount > 0)
                Positioned(
                  right: 6,
                  top: 8,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        pendingCount > 99 ? '99+' : '$pendingCount',
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      _appBarAction(
        icon: CupertinoIcons.square_grid_2x2_fill,
        tooltip: 'Items Catalog',
        onTap: () => _go(const CatalogScreen()),
      ),
      PopupMenuButton<String>(
        icon: const Icon(
          CupertinoIcons.person_circle,
          color: GraphiteTheme.platinumLight,
        ),
        offset: const Offset(0, 50),
        onSelected: (value) async {
          await Haptics.tap();
          if (!context.mounted) return;
          if (value == 'settings') {
            _go(const SettingsScreen());
          } else if (value == 'logout') {
            _handleLogout();
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            enabled: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  authService.userDisplayName,
                  style: AppTheme.titleMedium,
                ),
                if (authService.userEmail != null)
                  Text(
                    authService.userEmail!,
                    style: AppTheme.bodySmall,
                  ),
              ],
            ),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'settings',
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.settings,
                  size: 18,
                  color: GraphiteTheme.platinumLight,
                ),
                SizedBox(width: 8),
                Text('Settings'),
              ],
            ),
          ),
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'logout',
            child: Row(
              children: [
                Icon(CupertinoIcons.square_arrow_right, size: 18),
                SizedBox(width: 8),
                Text('Sign Out'),
              ],
            ),
          ),
        ],
      ),
    ];
  }

  /// One header action icon in the "Slide out" reveal: slides in from the
  /// left (from behind the title) and fades in on its staggered interval.
  /// The icon ALWAYS occupies its 40px slot — no zero-width collapse —
  /// so the trailing row's width never changes with the animation (see
  /// _buildHeaderActionsArea). A fully hidden icon is opacity-0 and
  /// tap-dead; the -18px slide is clipped to the actions area, so it can
  /// never paint over the title chevron.
  Widget _staggeredHeaderIcon(int index, Widget child) {
    final animation = _headerIconAnimations[index];
    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final v = animation.value;
        return IgnorePointer(
          ignoring: !_headerExpanded,
          child: Opacity(
            opacity: v,
            child: Transform.translate(
              offset: Offset(-18 * (1 - v), 0),
              child: child,
            ),
          ),
        );
      },
      child: SizedBox(
        width: 40,
        height: 48,
        child: Center(child: child),
      ),
    );
  }

  Widget _appBarAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return IconButton(
      // Aligned 40px containers with even spacing (Option A
      // beautification): the standard 48px IconButton boxes crowded the
      // title at narrow widths. The glyph stays 24px and the tap target
      // stays 48px tall; only the horizontal footprint tightens.
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
      icon: Icon(icon, color: GraphiteTheme.platinumLight),
      tooltip: tooltip,
      onPressed: () async {
        await Haptics.tap();
        onTap();
      },
    );
  }

  void _go(Widget screen) {
    graphitePush(context, screen);
  }

  /// Percent change of [today] against [yesterday]; 0.0 when
  /// yesterday is 0 so a first day never shows a surge.
  double _pct(double today, double yesterday) =>
      yesterday > 0 ? (today - yesterday) / yesterday * 100 : 0.0;

  DeltaDirection _deltaDirection(double today, double yesterday) {
    final pct = _pct(today, yesterday);
    if (pct > 0) return DeltaDirection.up;
    if (pct < 0) return DeltaDirection.down;
    return DeltaDirection.flat;
  }

  Widget _buildDashboardContent({
    required DashboardMetrics todaysMetrics,
    required DashboardMetrics weekMetrics,
    required List<double> hourlyRevenue,
    required List<Sale> allSales,
    required DashboardDayTotals todayTotals,
    required DashboardDayTotals yesterdayTotals,
    required List<TotalSaleHistoryRow> historyRows,
  }) {
    // Like-for-like: today's Total Sale against yesterday's Total
    // Sale, same formula both days. A quiet yesterday (0) shows a
    // flat 0.0% rather than a misleading surge.
    final deltaPct = yesterdayTotals.totalSale > 0
        ? (todayTotals.totalSale - yesterdayTotals.totalSale) /
            yesterdayTotals.totalSale *
            100
        : 0.0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dateLabel =
        '${_weekday(now.weekday)}, ${now.day} ${_month(now.month)}';

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: AppTheme.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Greeting
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: Duration.zero,
              repeatKey: _refreshCycle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_greeting()}, ${context.read<AuthService>().userDisplayName.split(' ').first}',
                    style: GraphiteTheme.bodyStrong.copyWith(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Here\'s your store today · $dateLabel',
                    style: GraphiteTheme.metricLabel,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingS),

          // Live notification alert banner for items to bring (shown live until items are brought)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StreamBuilder<List<ItemToBring>>(
              stream: _itemsBannerStream,
              builder: (context, snap) {
                final pending = (snap.data ?? []).where((i) => !i.isBrought).toList();
                if (pending.isEmpty) return const SizedBox.shrink();

                final firstThree = pending.take(3).map((e) => e.quantity.isNotEmpty ? '${e.name} (${e.quantity})' : e.name).join(', ');
                final extraCount = pending.length - 3;
                final itemsSummary = extraCount > 0 ? '$firstThree +$extraCount more' : firstThree;

                return GestureDetector(
                  onTap: () async {
                    await Haptics.tap();
                    _go(const ItemsToBringScreen());
                  },
                  child: Container(
                    margin: const EdgeInsets.only(bottom: AppTheme.spacingS),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          const Color(0xFFF59E0B).withValues(alpha: 0.18),
                          const Color(0xFF17171A),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFF59E0B).withValues(alpha: 0.1),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withValues(alpha: 0.25),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            CupertinoIcons.bell_fill,
                            color: Color(0xFFF59E0B),
                            size: 15,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  const Text(
                                    'TO BRING NOTIFICATION',
                                    style: TextStyle(
                                      color: Color(0xFFF59E0B),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    width: 5,
                                    height: 5,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFF59E0B),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    '${pending.length} pending',
                                    style: const TextStyle(
                                      color: Color(0xFFF59E0B),
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                itemsSummary,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(
                          CupertinoIcons.chevron_forward,
                          size: 14,
                          color: GraphiteTheme.slate,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: AppTheme.spacingS),

          // Hero — animated revenue, long-press opens sale history
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 70),
              repeatKey: _refreshCycle,
              child: GraphiteHeroCard(
                revenue: todayTotals.totalSale,
                orderCount: todaysMetrics.transactionCount,
                averageOrder: todaysMetrics.averageTransactionValue,
                deltaPct: deltaPct,
                dateLabel: dateLabel,
                hourlyRevenue: hourlyRevenue,
                yesterdayRevenue: yesterdayTotals.totalSale,
                onShowHistory: () => _go(
                  TotalSaleHistoryScreen(rows: historyRows),
                ),
                breakdown: todayTotals.breakdownLine(
                  AppDateUtils.formatAmount,
                ),
                ofWhichUdhaar: todayTotals.ofWhichUdhaarLine(
                  AppDateUtils.formatAmount,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),

          // Metrics grid
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 140),
              repeatKey: _refreshCycle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GraphiteTheme.sectionHeader(
                    'Performance',
                    trailing: Text(
                      '${todaysMetrics.transactionCount} orders',
                      style: GraphiteTheme.deltaUp.copyWith(
                        color: GraphiteTheme.platinum,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  GridView.count(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisCount: 2,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 1.22,
                    children: [
                      // Note: the card paints its own ▲/▼ marker, so the
                      // delta string here carries the text only. A tap
                      // opens the day's cash detail for the side; the
                      // ledger itself opens from a long-press, not a tap.
                      GraphiteMetricCard(
                        label: 'Total Online',
                        value: AppDateUtils.formatCurrency(
                          todayTotals.totalOnline,
                        ),
                        animatedValue: todayTotals.totalOnline,
                        valueFormat: AppDateUtils.formatCurrency,
                        delta:
                            '${_pct(todayTotals.totalOnline, yesterdayTotals.totalOnline).abs().toStringAsFixed(1)}% vs yesterday',
                        deltaDirection: _deltaDirection(
                          todayTotals.totalOnline,
                          yesterdayTotals.totalOnline,
                        ),
                        valueColor: GraphiteTheme.success,
                        icon: CupertinoIcons.money_dollar_circle_fill,
                        onTap: () => showCashDetailSheet(
                          context,
                          day: today,
                          side: CashDetailSide.online,
                        ),
                        onLongPress: () => _go(const TransactionsScreen()),
                      ),
                      GraphiteMetricCard(
                        label: 'Total Offline',
                        value: AppDateUtils.formatCurrency(
                          todayTotals.totalOffline,
                        ),
                        animatedValue: todayTotals.totalOffline,
                        valueFormat: AppDateUtils.formatCurrency,
                        delta:
                            '${_pct(todayTotals.totalOffline, yesterdayTotals.totalOffline).abs().toStringAsFixed(1)}% vs yesterday',
                        deltaDirection: _deltaDirection(
                          todayTotals.totalOffline,
                          yesterdayTotals.totalOffline,
                        ),
                        icon: CupertinoIcons.doc_text_fill,
                        onTap: () => showCashDetailSheet(
                          context,
                          day: today,
                          side: CashDetailSide.cash,
                        ),
                        onLongPress: () => _go(const TransactionsScreen()),
                      ),
                      GraphiteMetricCard(
                        label: 'Total Udhaar Khata',
                        value: AppDateUtils.formatCurrency(
                          todayTotals.saleLinkedUdhaar,
                        ),
                        animatedValue: todayTotals.saleLinkedUdhaar,
                        valueFormat: AppDateUtils.formatCurrency,
                        delta: 'goods on credit',
                        valueColor: GraphiteTheme.danger,
                        icon: CupertinoIcons.chart_bar_fill,
                      ),
                      GraphiteMetricCard(
                        label: 'Total Expenses',
                        value: AppDateUtils.formatCurrency(
                          todayTotals.expensesTotal,
                        ),
                        animatedValue: todayTotals.expensesTotal,
                        valueFormat: AppDateUtils.formatCurrency,
                        delta: 'spent today',
                        valueColor: GraphiteTheme.danger,
                        icon: CupertinoIcons.creditcard_fill,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),

          // Weekly chart
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 210),
              repeatKey: _refreshCycle,
              child: GraphiteSalesChart(
                dailyRevenue: weekMetrics.dailyRevenue,
                summaryLine: weekSummaryLine(allSales, now),
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),

          // Daily closing card
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 350),
              repeatKey: _refreshCycle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GraphiteTheme.sectionHeader('Daily Closing'),
                  const SizedBox(height: 10),
                  _closingCard(todaysMetrics, todayTotals),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingL),
        ],
      ),
    );
  }

  /// Daily closing card: the latest closing's full drawer picture, on
  /// the same computation as the Daily Cash page (see
  /// FirebaseService.getLatestDailyCashStream). While the closing
  /// loads, the card keeps its net-sales-only shape; with no closing
  /// record at all it says so instead of inventing numbers. The card
  /// uses plain GraphiteTheme.cardDecoration like every other
  /// dashboard card — no special border or glow.
  Widget _closingCard(DashboardMetrics m, DashboardDayTotals totals) {
    return StreamBuilder<LatestClosingSnapshot?>(
      stream: _latestClosingStream,
      builder: (context, snapshot) {
        final closing = snapshot.data;
        // A null event is a real answer ("nothing recorded"), not
        // loading: AsyncSnapshot.hasData is false for null events, so
        // loading is judged on the connection state instead.
        final loading =
            snapshot.connectionState == ConnectionState.waiting;
        final netSales = closing?.netSales ?? m.totalRevenue;
        // Display-only total including unrecorded drawer cash; null
        // when no counted closing exists for the day (row hidden).
        final totalSale = closing == null
            ? null
            : totalSaleInclDrawerCash(closing.summary, closing.netSales);
        // Payment split for the SAME day the hero shows. The day's
        // Daily Closing entry split wins when it has one (the same
        // record Counted is built from); otherwise the closing day's
        // bills buckets, else today's (the hero falls back to today's
        // revenue then too). The Copy Note keeps the bills split, so
        // rows and note may differ on a day with a closing entry.
        final cardSplit = closingCardSplit(
          closingCashAmount: closing?.closingCashAmount ?? 0.0,
          closingOnlineAmount: closing?.closingOnlineAmount ?? 0.0,
          billsSplit:
              closing?.revenueByPaymentMethod ?? m.revenueByPaymentMethod,
        );
        final cashRev = cardSplit.cash;
        final onlineRev = cardSplit.online;
        return Container(
          decoration: GraphiteTheme.cardDecoration,
          padding: const EdgeInsets.all(AppTheme.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _closingHeader(),
              // Divider between the header/buttons group and the
              // latest-closing summary group (v2.7.32 readability
              // pass): the groups were running together.
              const ClosingDivider(),
              if (closing != null) ...[
                Text(
                  _closingEyebrow(closing.day),
                  style: GraphiteTheme.metricLabel.copyWith(
                    letterSpacing: 2.4,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'NET DAILY SALES',
                          style: GraphiteTheme.metricLabel,
                        ),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            AppDateUtils.formatCurrency(netSales),
                            style: GraphiteTheme.metricValue.copyWith(
                              fontSize: 26,
                              color: GraphiteTheme.platinumLight,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        const ClosingCaption(netSalesCaption),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: () async {
                      await Haptics.medium();
                      _copyDailySummary(totals);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            GraphiteTheme.platinumLight,
                            GraphiteTheme.graphiteDeep,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.doc_on_clipboard,
                            size: 14,
                            color: GraphiteTheme.graphiteDeep,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'Copy Note',
                            style: TextStyle(
                              color: GraphiteTheme.graphiteDeep,
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (closing != null && totalSale != null) ...[
                const SizedBox(height: 12),
                _closingFigureRow(
                  'Total sale (incl. drawer cash)',
                  totalSale,
                ),
                const SizedBox(height: 5),
                ClosingCaption(drawerExtraCaption(closing.summary)),
              ],
              // Always shown: Rs. 0 in an empty bucket is information.
              const SizedBox(height: 12),
              _closingFigureRow('Cash (offline)', cashRev),
              const SizedBox(height: 8),
              _closingFigureRow('Online / Bank / Card', onlineRev),
              if (closing != null) ...[
                // Divider between the summary rows and the full
                // cash/online breakdown.
                const ClosingDivider(),
                _closingBreakdown(closing.summary),
              ] else ...[
                if (!loading) ...[
                  const SizedBox(height: 10),
                  const Text(
                    'No closing recorded yet — add one at the end of the day.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: GraphiteTheme.slate,
                    ),
                  ),
                ],
                if (m.revenueByPaymentMethod.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: m.revenueByPaymentMethod.entries.map((e) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: GraphiteTheme.cardSurface,
                          borderRadius: BorderRadius.circular(8),
                          border:
                              Border.all(color: GraphiteTheme.cardBorder),
                        ),
                        child: Text(
                          '${e.key}: ${AppDateUtils.formatCurrency(e.value)}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: GraphiteTheme.slate,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  /// Card header: title row, then the three actions as equal-width
  /// pills on their own row — all three survive at 360px wide with
  /// room to spare, where a single row would clip.
  Widget _closingHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: GraphiteTheme.platinumFaint,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: GraphiteTheme.platinum.withValues(alpha: 0.3),
                ),
              ),
              child: const Icon(
                CupertinoIcons.doc_on_clipboard_fill,
                color: GraphiteTheme.platinumLight,
                size: 16,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Daily Closing',
              style: GraphiteTheme.bodyStrong.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _closingBtn(
                'View All',
                CupertinoIcons.calendar,
                GraphiteTheme.platinum,
                () => _go(const DailyClosingsScreen()),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _closingBtn(
                'Daily Cash',
                CupertinoIcons.money_dollar_circle_fill,
                AppTheme.successGreen,
                () => _go(const DailyCashScreen()),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _closingBtn(
                'Add',
                CupertinoIcons.plus,
                GraphiteTheme.platinumLight,
                () => ManualClosingDialog.show(context),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _closingBtn(
    String label,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: () async {
        await Haptics.tap();
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        alignment: Alignment.center,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.w700,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _closingEyebrow(DateTime day) {
    final now = DateTime.now();
    final isToday = day.year == now.year &&
        day.month == now.month &&
        day.day == now.day;
    if (isToday) return 'TODAY · LATEST CLOSING';
    return '${_weekday(day.weekday).toUpperCase()} ${day.day} ${_month(day.month).toUpperCase()} · LATEST CLOSING';
  }

  /// Whole rupees for the dense breakdown rows: drawer counts are
  /// whole rupees in practice, and "11,200" reads cleaner than
  /// "11,200.00" at this size. Paisa is kept when present.
  String _wholeRs(double value) {
    final formatted = AppDateUtils.formatAmount(value);
    return formatted.endsWith('.00')
        ? formatted.substring(0, formatted.length - 3)
        : formatted;
  }

  Widget _closingBreakdown(DailyCashSummary s) {
    final chip = _differenceChip(s);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _closingFigureRow('Opening cash', s.openingCash),
        const SizedBox(height: 5),
        const ClosingCaption(openingCashCaption),
        const SizedBox(height: 8),
        _closingFigureRow('Opening online', s.openingOnline),
        const SizedBox(height: 5),
        const ClosingCaption(openingOnlineCaption),
        // Divider between the opening rows and the cash in/out
        // columns; the online section carries its own dividers.
        const ClosingDivider(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ClosingColumn(
                head: 'CASH IN',
                rows: [
                  ('Cash sales', s.cashSales),
                  ('Khata Wasool', s.khataReceived),
                  if (s.adjustmentsIn > 0) ('Corrections', s.adjustmentsIn),
                ],
                totalLabel: 'Total in',
                total: s.totalIn,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ClosingColumn(
                head: 'CASH OUT',
                rows: [
                  ('Vendor payments', s.vendorPayments),
                  ('Expenses', s.expenses),
                  ('Udhaar out', s.khataLoans),
                  if (s.adjustmentsOut > 0)
                    ('Corrections', s.adjustmentsOut),
                ],
                totalLabel: 'Total out',
                total: s.totalOut,
              ),
            ),
          ],
        ),
        // Divider between the cash columns and the
        // expected/counted rows.
        const SizedBox(height: 5),
        const ClosingCaption(cashColumnsCaption),
        const ClosingDivider(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: _expectedCounted('EXPECTED', s.closingCash)),
            const SizedBox(width: 12),
            Expanded(
              child: _expectedCounted('COUNTED', s.countedClosing),
            ),
            if (chip != null) ...[
              const SizedBox(width: 10),
              chip,
            ],
          ],
        ),
        if (s.countedClosing == null) ...[
          const SizedBox(height: 6),
          const Text(
            'No count recorded for this day yet.',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: GraphiteTheme.slate,
            ),
          ),
        ] else ...[
          // The gap in words, cause never asserted: the chip shows
          // the signed figure, this line says what it means.
          const SizedBox(height: 6),
          ClosingCaption(
            countedGapCaption(s.countedClosing!, s.closingCash),
          ),
        ],
        // Online mirror of the cash block above (v2.7.25): online
        // payments reduce the online balance, never the drawer.
        ClosingOnlineSection(
          onlineSales: s.onlineSales,
          onlineKhataReceived: s.onlineKhataReceived,
          onlineVendorPayments: s.onlineVendorPayments,
          onlineExpenses: s.onlineExpenses,
          onlineKhataLoans: s.onlineKhataLoans,
          onlineTotalIn: s.onlineTotalIn,
          onlineTotalOut: s.onlineTotalOut,
          expectedOnline: s.onlineClosing,
        ),
      ],
    );
  }

  Widget _closingFigureRow(String label, double value) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: GraphiteTheme.platinum.withValues(alpha: 0.72),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          'Rs. ${_wholeRs(value)}',
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: GraphiteTheme.ink,
          ),
        ),
      ],
    );
  }

  Widget _expectedCounted(String label, double? value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: GraphiteTheme.metricLabel),
        const SizedBox(height: 3),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value == null ? '—' : 'Rs. ${_wholeRs(value)}',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              // A negative expected is shown in red, like the detail
              // view: money spent beyond what came in.
              color: value != null && value < 0
                  ? GraphiteTheme.danger
                  : GraphiteTheme.ink,
            ),
          ),
        ),
      ],
    );
  }

  /// Signed difference between the counted drawer and the computed
  /// closing: short (counted below expected) is red, balanced or over
  /// is green. Null when no count was recorded.
  Widget? _differenceChip(DailyCashSummary s) {
    final counted = s.countedClosing;
    if (counted == null) return null;
    final shortfall = counted - s.closingCash;
    final Color color;
    final String text;
    if (shortfall == 0) {
      color = GraphiteTheme.success;
      text = 'Balanced';
    } else if (shortfall < 0) {
      color = GraphiteTheme.errorRed;
      text = '−Rs. ${_wholeRs(shortfall.abs())}';
    } else {
      color = GraphiteTheme.success;
      text = '+Rs. ${_wholeRs(shortfall)}';
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }

  /// Bottom-docked action bar: five icon-only shortcuts (Make Bill / POS,
  /// Quick Entry, Khata, Expenses, Vendors), always within thumb reach
  /// and never overlapping dashboard content.
  ///
  /// Option A "Slide out": collapsed to a slim 38px grip strip by default;
  /// tapping the strip slides the full dock up out of it (250 ms ease-out)
  /// and back down into it. The grip strip stays visible under the expanded
  /// dock so collapsing stays discoverable, and the dock ignores taps while
  /// collapsed. The dock expands inside the bar area, so page content
  /// above it never shifts.
  Widget _buildBottomActionBar() {
    void goCheckout() => _go(const MobileCheckoutScreen());

    return Container(
      decoration: const BoxDecoration(
        color: GraphiteTheme.screenBase,
        border: Border(
          top: BorderSide(color: GraphiteTheme.cardBorder),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizeTransition(
              sizeFactor: _dockAnimation,
              // Collapse toward the bottom: the dock sinks into the strip.
              axisAlignment: 1.0,
              child: FadeTransition(
                opacity: _dockAnimation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.35),
                    end: Offset.zero,
                  ).animate(_dockAnimation),
                  child: IgnorePointer(
                    ignoring: !_dockExpanded,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppTheme.spacingM,
                        10,
                        AppTheme.spacingM,
                        10,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _barAction(
                            'Make Bill / POS',
                            CupertinoIcons.cart_fill,
                            () async {
                              await Haptics.medium();
                              if (mounted) goCheckout();
                            },
                            glyphColor: GraphiteTheme.platinumLight,
                            brightBorder: true,
                          ),
                          const SizedBox(width: 10),
                          _barAction(
                            'Quick Entry',
                            CupertinoIcons.bolt_fill,
                            () => _go(const QuickEntryScreen()),
                            accent: true,
                          ),
                          const SizedBox(width: 10),
                          _barAction(
                            'Khata / Udhaar',
                            CupertinoIcons.book_fill,
                            () => _go(const CustomersKhataScreen()),
                            glyphColor: GraphiteTheme.redSoft,
                          ),
                          const SizedBox(width: 10),
                          _barAction(
                            'Expenses Ledger',
                            CupertinoIcons.money_dollar_circle_fill,
                            () => _go(const ExpensesScreen()),
                            glyphColor: GraphiteTheme.success,
                          ),
                          const SizedBox(width: 10),
                          _barAction(
                            'Vendors / Stock',
                            CupertinoIcons.cube_box_fill,
                            () => _go(const VendorsScreen()),
                            glyphColor: GraphiteTheme.platinumDeep,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _buildGripStrip(),
          ],
        ),
      ),
    );
  }

  /// Slim 38px grip strip: the always-visible trigger for the bottom dock.
  /// The grip bar, chevron, and label name the action in both states.
  Widget _buildGripStrip() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleDock,
      child: SizedBox(
        height: 38,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: GraphiteTheme.slateDim,
              ),
            ),
            const SizedBox(width: 8),
            AnimatedRotation(
              turns: _dockExpanded ? 0.5 : 0.0,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              child: const Icon(
                CupertinoIcons.chevron_up,
                size: 13,
                color: GraphiteTheme.slate,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              _dockExpanded ? 'TAP TO COLLAPSE' : 'TAP TO EXPAND',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color: GraphiteTheme.slate,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Compact square shortcut tile used in the bottom action bar.
  /// Glyph colors are the v2.7.9 dock mapping (all from the existing
  /// GraphiteTheme palette / established accents, no new hues): billing
  /// white, Quick Entry gold, Khata soft red, Expenses green, Vendors
  /// muted platinum. `brightBorder` keeps the billing tile primary.
  Widget _barAction(String tooltip, IconData icon, VoidCallback onTap,
      {bool accent = false, Color? glyphColor, bool brightBorder = false}) {
    final color = glyphColor ??
        (accent ? const Color(0xFFD4AF37) : GraphiteTheme.platinumLight);
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onTap: () {
          if (mounted) onTap();
        },
        child: Container(
          width: 50,
          height: 50,
          decoration: GraphiteTheme.cardDecoration.copyWith(
            borderRadius: BorderRadius.circular(16),
            border: accent
                ? Border.all(
                    color: const Color(0xFFD4AF37).withValues(alpha: 0.5))
                : brightBorder
                    ? Border.all(color: GraphiteTheme.cardBorderHi)
                    : null,
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 21,
            color: color,
          ),
        ),
      ),
    );
  }

  /// Skeleton placeholders shaped like the hero + metric grid —
  /// calmer than a spinner while the dashboard loads.
  Widget _buildLoadingSkeleton() {
    return ListView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppTheme.spacingM),
      children: const [
        ShimmerPlaceholder(height: 320, borderRadius: 20),
        SizedBox(height: AppTheme.spacingL),
        Row(
          children: [
            Expanded(
              child: ShimmerPlaceholder(height: 150),
            ),
            SizedBox(width: 10),
            Expanded(
              child: ShimmerPlaceholder(height: 150),
            ),
          ],
        ),
        SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: ShimmerPlaceholder(height: 150),
            ),
            SizedBox(width: 10),
            Expanded(
              child: ShimmerPlaceholder(height: 150),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppTheme.spacingXL),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: GraphiteTheme.platinumFaint,
                shape: BoxShape.circle,
                border: Border.all(
                  color: GraphiteTheme.platinum.withValues(alpha: 0.3),
                ),
              ),
              child: const Icon(
                CupertinoIcons.chart_bar_square,
                size: 44,
                color: GraphiteTheme.platinumLight,
              ),
            ),
            const SizedBox(height: AppTheme.spacingL),
            Text(
              'No Sales Data Yet',
              style: GraphiteTheme.bodyStrong.copyWith(
                fontSize: 19,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: AppTheme.spacingS),
            Text(
              'Sales from your POS system will appear here in real-time.',
              style: AppTheme.bodyMedium.copyWith(
                color: GraphiteTheme.slate,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppTheme.spacingL),
            GestureDetector(
              onTap: () async {
                await Haptics.medium();
                _handleRefresh();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [
                      GraphiteTheme.platinumLight,
                      GraphiteTheme.graphiteDeep,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.refresh,
                      color: GraphiteTheme.graphiteDeep,
                      size: 16,
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Refresh',
                      style: TextStyle(
                        color: GraphiteTheme.graphiteDeep,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _weekday(int w) {
    const d = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return d[w - 1];
  }

  String _month(int m) {
    const mo = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return mo[m - 1];
  }
}
