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
import 'package:ssmart_pos_admin/core/utils/full_data_export.dart';
import 'package:ssmart_pos_admin/core/utils/statement_pdf_helper.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/dashboard_status_pill.dart';
import 'package:ssmart_pos_admin/core/widgets/demo_mode_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/offline_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/pressable.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_page_route.dart';
import 'package:ssmart_pos_admin/core/widgets/liquid_scaffold.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_cash_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_closings_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_hero_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_metric_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_sales_chart.dart';
import 'package:ssmart_pos_admin/features/licensing/screens/license_manager_screen.dart';
import 'package:ssmart_pos_admin/features/pos/screens/mobile_checkout_screen.dart';
import 'package:ssmart_pos_admin/features/quick_entry/screens/quick_entry_screen.dart';
import 'package:ssmart_pos_admin/features/quick_entry/screens/quick_entry_settings_screen.dart';
import 'package:ssmart_pos_admin/features/printing/screens/printer_settings_screen.dart';
import 'package:ssmart_pos_admin/features/transactions/screens/transactions_screen.dart';
import 'package:ssmart_pos_admin/features/backup/screens/drive_backup_screen.dart';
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
/// knock, the chart scrubs, and a long-press on the hero copies the daily
/// closing summary.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver {
  /// Bumped on every successful refresh so entrance animations replay.
  int _refreshCycle = 0;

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

  @override
  void initState() {
    super.initState();
    _salesStream = context.read<FirebaseService>().getDashboardSalesStream();
    _itemsBadgeStream =
        context.read<FirebaseService>().getItemsToBringStream();
    _itemsBannerStream =
        context.read<FirebaseService>().getItemsToBringStream();
    _latestClosingStream =
        context.read<FirebaseService>().getLatestDailyCashStream();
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

  /// Shared by the hero long-press and the Copy Note button.
  Future<void> _copyDailySummary(DashboardMetrics m) async {
    final now = DateTime.now();
    final dateFormatted = '${now.day}/${now.month}/${now.year}';
    final timeFormatted =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final cashRev = m.revenueByPaymentMethod.entries
        .where((e) => e.key.toLowerCase().contains('cash'))
        .fold<double>(0.0, (sum, e) => sum + e.value);
    final onlineRev = m.revenueByPaymentMethod.entries
        .where(
          (e) =>
              e.key.toLowerCase().contains('online') ||
              e.key.toLowerCase().contains('bank') ||
              e.key.toLowerCase().contains('card') ||
              e.key.toLowerCase().contains('jazz') ||
              e.key.toLowerCase().contains('easy'),
        )
        .fold<double>(0.0, (sum, e) => sum + e.value);
    final khataRev = m.revenueByPaymentMethod.entries
        .where(
          (e) =>
              e.key.toLowerCase().contains('khata') ||
              e.key.toLowerCase().contains('credit'),
        )
        .fold<double>(0.0, (sum, e) => sum + e.value);

    final text = '🏪 *SS MART*\n'
        '📅 *DAILY CLOSING SALES NOTE*\n'
        '──────────────────────\n'
        '🗓️ *Date:* $dateFormatted\n'
        '⏰ *Time Recorded:* $timeFormatted\n'
        '──────────────────────\n'
        '📦 *Total Orders Completed:* ${m.transactionCount}\n'
        '✨ *NET DAILY SALES:* ${AppDateUtils.formatCurrency(m.totalRevenue)}\n'
        '──────────────────────\n'
        '💳 *PAYMENT BREAKDOWN:*\n'
        '• Cash in Drawer: ${AppDateUtils.formatCurrency(cashRev)}\n'
        '• Online / Bank / Card: ${AppDateUtils.formatCurrency(onlineRev)}\n'
        '• Khata / Credit: ${AppDateUtils.formatCurrency(khataRev)}\n'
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
        shape: const Border(
          bottom: BorderSide(
            color: GraphiteTheme.cardBorder,
          ),
        ),
        title: Row(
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
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'SS MART',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: GraphiteTheme.ink,
                  ),
                ),
                StreamBuilder<ConnectionStatus>(
                  stream: firebaseService.connectionStatusStream,
                  builder: (context, snapshot) {
                    final status = snapshot.data ?? ConnectionStatus.connecting;
                    final online = status.isOnline;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: online
                                ? GraphiteTheme.platinumLight
                                : GraphiteTheme.slateDim,
                            boxShadow: online
                                ? [
                                    BoxShadow(
                                      color: GraphiteTheme.platinumLight
                                          .withValues(alpha: 0.8),
                                      blurRadius: 6,
                                    ),
                                  ]
                                : null,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          status.displayName,
                          style: AppTheme.labelSmall.copyWith(
                            fontSize: 10,
                            color: online
                                ? GraphiteTheme.platinumLight
                                : GraphiteTheme.slate,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ],
        ),
        actions: [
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
              final pendingCount = (snap.data ?? []).where((i) => !i.isBrought).length;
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
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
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
              } else if (value == 'licenses') {
                _go(const LicenseManagerScreen());
              } else if (value == 'quick_entry') {
                _go(const QuickEntryScreen());
              } else if (value == 'ai_settings') {
                _go(const QuickEntrySettingsScreen());
              } else if (value == 'usb_printer') {
                _go(const PrinterSettingsScreen());
              } else if (value == 'drive_backup') {
                _go(const DriveBackupScreen());
              } else if (value == 'export_data') {
                try {
                  final result = await exportAndShareFullData(
                    context,
                    sharePositionOrigin:
                        StatementPdfHelper.shareOriginFromContext(context),
                  );
                  if (!context.mounted) return;
                  if (result.failedNodes.isNotEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Backup shared (${result.totalRecords} records), but these sections could not be read: ${result.failedNodes.join(', ')}. Deploy database.rules.json if a section is new.',
                        ),
                        backgroundColor: AppTheme.warningOrange,
                        duration: const Duration(seconds: 6),
                      ),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Backup shared — ${result.totalRecords} records.',
                        ),
                        backgroundColor: AppTheme.successGreen,
                      ),
                    );
                  }
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Could not export data: $e'),
                      backgroundColor: AppTheme.errorRed,
                    ),
                  );
                }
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
                value: 'licenses',
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.shield,
                      size: 18,
                      color: GraphiteTheme.platinumLight,
                    ),
                    SizedBox(width: 8),
                    Text('License Manager'),
                  ],
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'quick_entry',
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.bolt_fill,
                      size: 18,
                      color: Color(0xFFD4AF37),
                    ),
                    SizedBox(width: 8),
                    Text('Quick Entry'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'ai_settings',
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.sparkles,
                      size: 18,
                      color: GraphiteTheme.platinumLight,
                    ),
                    SizedBox(width: 8),
                    Text('AI Settings (Gemini key)'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'usb_printer',
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.printer_fill,
                      size: 18,
                      color: GraphiteTheme.platinumLight,
                    ),
                    SizedBox(width: 8),
                    Text('USB Printer (OTG)'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'export_data',
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.cloud_download,
                      size: 18,
                      color: GraphiteTheme.platinumLight,
                    ),
                    SizedBox(width: 8),
                    Text('Export Full Data (Backup)'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'drive_backup',
                child: Row(
                  children: [
                    Icon(
                      CupertinoIcons.cloud_upload,
                      size: 18,
                      color: GraphiteTheme.platinumLight,
                    ),
                    SizedBox(width: 8),
                    Text('Cloud Backup (Google Drive)'),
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
        ],
      ),
      // Primary action + quick actions live in a bottom-docked bar so they
      // never float over (or get overlapped by) dashboard content.
      bottomNavigationBar: _buildBottomActionBar(),
      body: Column(
        children: [
          const DemoModeBanner(),
          const LicenseBanner(),
          const OfflineBanner(),
          const DashboardStatusPill(),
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
                  final todaysMetrics =
                      DashboardMetrics.todayFromSales(allSales);
                  final weekMetrics = DashboardMetrics.fromSales(
                    allSales,
                    daysHistory: AppConstants.chartDaysHistory,
                  );
                  final dayStats = _dayStats(allSales);

                  return _buildDashboardContent(
                    todaysMetrics: todaysMetrics,
                    weekMetrics: weekMetrics,
                    yesterdayRevenue: dayStats.yesterday,
                    hourlyRevenue: dayStats.hourly,
                    allSales: allSales,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _appBarAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return IconButton(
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

  Widget _buildDashboardContent({
    required DashboardMetrics todaysMetrics,
    required DashboardMetrics weekMetrics,
    required double yesterdayRevenue,
    required List<double> hourlyRevenue,
    required List<Sale> allSales,
  }) {
    final deltaPct = yesterdayRevenue > 0
        ? (todaysMetrics.totalRevenue - yesterdayRevenue) /
            yesterdayRevenue *
            100
        : 0.0;
    final now = DateTime.now();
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

          // Hero — animated revenue, long-press copies summary
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 70),
              repeatKey: _refreshCycle,
              child: GraphiteHeroCard(
                revenue: todaysMetrics.totalRevenue,
                orderCount: todaysMetrics.transactionCount,
                averageOrder: todaysMetrics.averageTransactionValue,
                deltaPct: deltaPct,
                dateLabel: dateLabel,
                hourlyRevenue: hourlyRevenue,
                yesterdayRevenue: yesterdayRevenue,
                onCopySummary: () => _copyDailySummary(todaysMetrics),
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
                      // delta string here carries the text only. The ledger
                      // itself opens from a long-press, not a tap.
                      GraphiteMetricCard(
                        label: 'Revenue',
                        value: AppDateUtils.formatCurrency(
                          todaysMetrics.totalRevenue,
                        ),
                        animatedValue: todaysMetrics.totalRevenue,
                        valueFormat: AppDateUtils.formatCurrency,
                        delta:
                            '${deltaPct.abs().toStringAsFixed(1)}% vs yesterday',
                        deltaDirection: deltaPct > 0
                            ? DeltaDirection.up
                            : deltaPct < 0
                                ? DeltaDirection.down
                                : DeltaDirection.flat,
                        icon: CupertinoIcons.money_dollar_circle_fill,
                        onLongPress: () => _go(const TransactionsScreen()),
                      ),
                      GraphiteMetricCard(
                        label: 'Orders',
                        value: '${todaysMetrics.transactionCount}',
                        animatedValue:
                            todaysMetrics.transactionCount.toDouble(),
                        valueFormat: (v) => v.toStringAsFixed(0),
                        delta: 'completed today',
                        icon: CupertinoIcons.doc_text_fill,
                        onLongPress: () => _go(const TransactionsScreen()),
                      ),
                      GraphiteMetricCard(
                        label: 'Avg order',
                        value: AppDateUtils.formatCurrency(
                          todaysMetrics.averageTransactionValue,
                        ),
                        animatedValue:
                            todaysMetrics.averageTransactionValue,
                        valueFormat: AppDateUtils.formatCurrency,
                        delta: 'per transaction',
                        icon: CupertinoIcons.chart_bar_fill,
                      ),
                      GraphiteMetricCard(
                        label: 'Top method',
                        value: todaysMetrics.mostPopularPaymentMethod,
                        delta: 'payment method',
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
                  _closingCard(todaysMetrics),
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
  Widget _closingCard(DashboardMetrics m) {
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
        return Container(
          decoration: GraphiteTheme.cardDecoration,
          padding: const EdgeInsets.all(AppTheme.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _closingHeader(),
              const SizedBox(height: 12),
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
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: () async {
                      await Haptics.medium();
                      _copyDailySummary(m);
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
              if (closing != null)
                _closingBreakdown(closing.summary)
              else ...[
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
        const SizedBox(height: 12),
        _closingFigureRow('Opening cash', s.openingCash),
        const SizedBox(height: 12),
        Container(
          height: 1,
          color: GraphiteTheme.platinum.withValues(alpha: 0.08),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _cashColumn(
                'CASH IN',
                [
                  ('Cash sales', s.cashSales),
                  ('Khata Wasool', s.khataReceived),
                  if (s.adjustmentsIn > 0) ('Corrections', s.adjustmentsIn),
                ],
                'Total in',
                s.totalIn,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _cashColumn(
                'CASH OUT',
                [
                  ('Vendor payments', s.vendorPayments),
                  ('Expenses', s.expenses),
                  ('Udhaar out', s.khataLoans),
                  if (s.adjustmentsOut > 0)
                    ('Corrections', s.adjustmentsOut),
                ],
                'Total out',
                s.totalOut,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          height: 1,
          color: GraphiteTheme.platinum.withValues(alpha: 0.08),
        ),
        const SizedBox(height: 12),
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
        ],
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

  Widget _cashColumn(
    String head,
    List<(String, double)> rows,
    String totalLabel,
    double total,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(head, style: GraphiteTheme.metricLabel),
        for (final row in rows) ...[
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: Text(
                  row.$1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: GraphiteTheme.platinum.withValues(alpha: 0.72),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _wholeRs(row.$2),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: GraphiteTheme.ink,
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 9),
        Container(
          height: 1,
          color: GraphiteTheme.platinum.withValues(alpha: 0.08),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                totalLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: GraphiteTheme.ink,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              'Rs. ${_wholeRs(total)}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: GraphiteTheme.ink,
              ),
            ),
          ],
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
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: GraphiteTheme.ink,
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

  /// Bottom-docked action bar: the primary Make Bill / POS pill plus the
  /// Khata / Expenses / Vendors shortcuts, always within thumb reach and
  /// never overlapping dashboard content.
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
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.spacingM,
            10,
            AppTheme.spacingM,
            10,
          ),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () async {
                    await Haptics.medium();
                    if (mounted) goCheckout();
                  },
                  child: Container(
                    height: 50,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration:
                        GraphiteTheme.primaryButtonDecoration.copyWith(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    alignment: Alignment.center,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.cart_fill,
                            color: GraphiteTheme.graphiteDeep,
                            size: 19,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Make Bill / POS',
                            style: GraphiteTheme.primaryButtonText
                                .copyWith(fontSize: 14.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _barAction(
                'Quick Entry',
                CupertinoIcons.bolt_fill,
                () => _go(const QuickEntryScreen()),
                accent: true,
              ),
              const SizedBox(width: 8),
              _barAction(
                'Khata / Udhaar',
                CupertinoIcons.book_fill,
                () => _go(const CustomersKhataScreen()),
              ),
              const SizedBox(width: 8),
              _barAction(
                'Expenses Ledger',
                CupertinoIcons.money_dollar_circle_fill,
                () => _go(const ExpensesScreen()),
              ),
              const SizedBox(width: 8),
              _barAction(
                'Vendors / Stock',
                CupertinoIcons.cube_box_fill,
                () => _go(const VendorsScreen()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Compact square shortcut tile used in the bottom action bar.
  Widget _barAction(String tooltip, IconData icon, VoidCallback onTap,
      {bool accent = false}) {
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
                : null,
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 21,
            color: accent
                ? const Color(0xFFD4AF37)
                : GraphiteTheme.platinumLight,
          ),
        ),
      ),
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
