import 'dart:async' show Timer, unawaited;
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:ssmart_pos_admin/core/brain/ai_brain.dart';
import 'package:ssmart_pos_admin/core/brain/brain_anomaly_alerts.dart';
import 'package:ssmart_pos_admin/core/brain/brain_bill_photo.dart';
import 'package:ssmart_pos_admin/core/brain/brain_corrections.dart';
import 'package:ssmart_pos_admin/core/brain/brain_due_reminders.dart';
import 'package:ssmart_pos_admin/core/brain/brain_duplicate_guard.dart';
import 'package:ssmart_pos_admin/core/brain/brain_entry_parse.dart';
import 'package:ssmart_pos_admin/core/brain/brain_morning_brief.dart';
import 'package:ssmart_pos_admin/core/brain/brain_price_watch.dart';
import 'package:ssmart_pos_admin/core/brain/brain_reports.dart';
import 'package:ssmart_pos_admin/core/brain/brain_search.dart';
import 'package:ssmart_pos_admin/core/brain/brain_self_check.dart';
import 'package:ssmart_pos_admin/core/brain/brain_shop.dart';
import 'package:ssmart_pos_admin/core/brain/brain_smart_order.dart';
import 'package:ssmart_pos_admin/core/commands/ai_interpreter.dart';
import 'package:ssmart_pos_admin/core/commands/command_execution.dart';
import 'package:ssmart_pos_admin/core/commands/command_parser.dart';
import 'package:ssmart_pos_admin/core/constants/firebase_constants.dart';
import 'package:ssmart_pos_admin/core/dashboard_section_prefs.dart';
import 'package:ssmart_pos_admin/core/morning_brief_prefs.dart';
import 'package:ssmart_pos_admin/core/printing/print_relay_host.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/checkout_tx.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/utils/header_title_geometry.dart';
import 'package:ssmart_pos_admin/core/utils/identity_memo.dart';
import 'package:ssmart_pos_admin/core/utils/khata_utils.dart';
import 'package:ssmart_pos_admin/core/utils/perf_timings.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/header_status_cluster.dart';
import 'package:ssmart_pos_admin/core/widgets/demo_mode_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/offline_banner.dart';
import 'package:ssmart_pos_admin/core/widgets/graphite_page_route.dart';
import 'package:ssmart_pos_admin/core/widgets/liquid_scaffold.dart';
import 'package:ssmart_pos_admin/core/widgets/shimmer.dart';
import 'package:ssmart_pos_admin/core/widgets/staggered_entrance.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_cash_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/daily_closings_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/day_udhaar_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/screens/total_sale_history_screen.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_sheet.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/cash_detail_view.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/ai_brain_cards.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_captions.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/closing_online_section.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/dashboard_dock.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_hero_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_metric_card.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/graphite_sales_chart.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/performance_grid.dart';
import 'package:ssmart_pos_admin/features/pos/screens/mobile_checkout_screen.dart';
import 'package:ssmart_pos_admin/features/quick_entry/screens/quick_entry_screen.dart';
import 'package:ssmart_pos_admin/core/drive_backup_scheduler.dart';
import 'package:ssmart_pos_admin/features/settings/screens/settings_screen.dart';
import 'package:ssmart_pos_admin/features/catalog/screens/catalog_screen.dart';
import 'package:ssmart_pos_admin/features/catalog/screens/items_to_bring_screen.dart';
import 'package:ssmart_pos_admin/models/item_to_bring.dart';
import 'package:ssmart_pos_admin/features/customers/screens/customers_khata_screen.dart';
import 'package:ssmart_pos_admin/features/expenses/screens/expenses_screen.dart';
import 'package:ssmart_pos_admin/features/vendors/screens/vendors_screen.dart';
import 'package:ssmart_pos_admin/features/transactions/screens/transactions_screen.dart';
import 'package:ssmart_pos_admin/models/daily_cash.dart';
import 'package:ssmart_pos_admin/models/daily_closing.dart';
import 'package:ssmart_pos_admin/models/dashboard_metrics.dart';
import 'package:ssmart_pos_admin/models/customer.dart';
import 'package:ssmart_pos_admin/models/product.dart';
import 'package:ssmart_pos_admin/models/vendor.dart';
import 'package:ssmart_pos_admin/models/sale.dart';
import 'package:ssmart_pos_admin/services/auth_service.dart';
import 'package:ssmart_pos_admin/services/firebase_service.dart';
import 'package:ssmart_pos_admin/widgets/cash_source_selector.dart';
import 'package:ssmart_pos_admin/widgets/error_widget.dart';
import 'package:ssmart_pos_admin/widgets/manual_closing_dialog.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

/// Noir Graphite dashboard — "Option K (refined)" premium redesign.
///
/// Pure monochrome: platinum on true black. Bold type does the talking.
///
/// Every section arrives in a staggered cascade, numbers count up, and the
/// whole screen speaks the haptic vocabulary: taps tick, primary actions
/// knock, the chart scrubs, a long-press on the hero opens the Total
/// Sale history, and taps on the Online/Offline cards open that side's
/// cash detail.
///
/// Pull-to-refresh / day-rollover policy (v2.7.86): returns a fresh
/// sales stream ONLY when the PKT business day rolled over since
/// [shownDay]; otherwise null, and the caller keeps the live stream.
/// The streams are live — the data is already fresh — so an ordinary
/// refresh must not probe or recreate: recreating makes the
/// StreamBuilder resubscribe (blank flash) and hands the v2.7.81 memo
/// new list instances, so the unified day engine recomputes ~50x over
/// full history on the UI thread (the pull-to-refresh hang). The
/// recreate exists for one legitimate reason only: rolling the window
/// past midnight for a session left open overnight. This function
/// never listens to the stream it returns — no `.first` probe, no
/// network wait: a stalled probe hung the refresh up to 4s.
@visibleForTesting
Stream<List<Sale>>? dashboardSalesStreamForRefresh({
  required FirebaseService service,
  required DateTime shownDay,
  required DateTime nowUtc,
}) {
  if (pktBusinessDay(nowUtc) == shownDay) return null;
  return service.getDashboardSalesStream();
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  /// Bumped on every successful refresh so entrance animations replay.
  int _refreshCycle = 0;

  /// Collapsible Daily Closing card and Daily Statement section
  /// (v2.7.103): each header folds its section away and back, tap
  /// to collapse, tap again to expand. Both start expanded; the
  /// choice persists across restarts, per section, in
  /// [DashboardSectionPrefs]. Collapsing hides the section's
  /// content — nothing is removed, no figure moves.
  bool _closingCollapsed = false;
  bool _statementCollapsed = false;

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

  /// One stable stream instance. getDashboardSalesStream() builds a new
  /// query stream per call, and StreamBuilder resubscribes (re-download)
  /// whenever its stream instance changes — so the stream must NOT be
  /// created in build(). It is recreated only when the PKT business day
  /// rolls over (see [dashboardSalesStreamForRefresh]): pull-to-refresh
  /// and resume reuse the live stream.
  Stream<List<Sale>>? _salesStream;

  /// Items-to-bring streams created once in initState, one instance
  /// per StreamBuilder: creating them in build() would replay the
  /// list on every rebuild. Since v2.7.235 the collection stream is
  /// broadcast-with-replay, so a stored instance survives the lazy
  /// ListView disposing/recreating the banner's StreamBuilder on
  /// scroll (before that, re-listening threw "Bad state: Stream has
  /// already been listened to" and the error widget replaced the
  /// banner).
  late final Stream<List<ItemToBring>> _itemsBadgeStream;
  late final Stream<List<ItemToBring>> _itemsBannerStream;

  /// Latest-closing stream for the closing card: one instance, created
  /// once. The card subscribes when sales data exists; until the
  /// stream emits, the card shows its net-sales-only shape.
  late final Stream<LatestClosingSnapshot?> _latestClosingStream;

  /// Dashboard inputs stream (expenses, purchase orders, khata
  /// entries, closing records) for the five plain numbers: one
  /// instance, created once.
  late final Stream<DashboardInputs> _dashboardInputsStream;

  /// Memoized dashboard derivations (v2.7.81): the hero, chart,
  /// history, and udhaar figures run the unified day engine ~50 times
  /// over the full sales/khata/orders lists. They used to recompute on
  /// EVERY build of this subtree — including header taps and scroll
  /// state changes with unchanged snapshot data. Keyed by the list
  /// instances plus the calendar day and hour, so a new emission
  /// recomputes and any other rebuild reuses the same figures.
  final _metricsMemo = IdentityMemo<_DashboardBundle>();

  /// The alive brain's memory (v2.7.110): the catalog, read once at
  /// startup for the stock section of the shop context. Null until
  /// the read lands — the brain then says the stock list is not
  /// loaded yet, never that nothing is low. A failed read stays
  /// null; the dashboard does not retry on every build.
  List<Product>? _brainProducts;

  /// The morning brief (v2.7.129): the date it was last shown,
  /// read once at startup from secure storage; null until the read
  /// lands. The card shows on the first dashboard load of the day
  /// — once per day, never a push — and the date is recorded when
  /// it first appears, so a restart the same morning never shows
  /// it twice. Dismissal is in-memory for the day; the recorded
  /// date already stops a second show. Both session flags reset
  /// when the business day rolls over
  /// ([_refreshBusinessDayIfChanged]), so a session left open
  /// overnight still gets the next morning's brief.
  String? _morningBriefLastShown;
  bool _morningBriefLoaded = false;
  bool _morningBriefDismissed = false;
  bool _morningBriefRecorded = false;

  /// The corrections memory, opened lazily on first use so a secure
  /// storage read never blocks the dashboard's first paint.
  BrainCorrections? _brainCorrectionsMemo;

  /// The rule parser the Ask bar shares with Quick Entry.
  final _brainParser = CommandParser();

  /// The last words the Ask bar was asked, for the entry notes
  /// ('Brain: Falak got 5000') and the correction record.
  String? _lastBrainQuestion;

  /// A name alias the cloud interpreter resolved, waiting for the
  /// shopkeeper's Confirm before it is learned (v2.7.110).
  ({String wrongName, String entityId, String entityName})?
      _pendingBrainAlias;

  /// The PKT business day the screen is currently showing, and the
  /// timer that fires at the next PKT midnight. A session left open
  /// overnight must roll "Today" forward on its own (see
  /// [_refreshBusinessDayIfChanged]): the sales window and every
  /// "today" label are derived from the clock at build time, but the
  /// sales stream instance is created once, so without this refresh
  /// the hero would keep showing yesterday. Cancelled in [dispose].
  late DateTime _pktBusinessDay;
  Timer? _midnightTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSectionCollapse());
    unawaited(_loadMorningBriefShown());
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
    _salesStream = context.read<FirebaseService>().getDashboardSalesStream();
    _itemsBadgeStream =
        context.read<FirebaseService>().getItemsToBringStream();
    _itemsBannerStream =
        context.read<FirebaseService>().getItemsToBringStream();
    _latestClosingStream =
        context.read<FirebaseService>().getLatestDailyCashStream();
    _dashboardInputsStream =
        context.read<FirebaseService>().getDashboardInputsStream();
    // The alive brain's stock section (v2.7.110): one shot of the
    // catalog, cached copy first. The dashboard rebuilds when it
    // lands, and the shop context gains its stock section then.
    unawaited(_loadBrainProducts());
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
    _pktBusinessDay = pktBusinessDay(DateTime.now().toUtc());
    _scheduleMidnightTimer();

    // Claim master ownership for the UID-locked database rules
    // (first write wins; a no-op when already claimed). Only the
    // OWNER claims master: an allowed admin must never claim it — if
    // the node were ever unclaimed, their claim would lock the owner
    // out of his own rules. The phone is the only claimer, and its
    // sign-in enforces the allowlist before this runs.
    final currentUser = context.read<AuthService>().currentUser;
    if (OwnerConfig.isMasterEmail(currentUser?.email)) {
      unawaited(
        context.read<FirebaseService>().ensureMasterOwnership(
              currentUser?.uid,
            ),
      );
    }
  }

  @override
  void dispose() {
    _midnightTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    DriveBackupScheduler.unbind();
    _headerController.dispose();
    super.dispose();
  }

  /// The morning brief's last-shown date, loaded once at startup
  /// (v2.7.129). Until the read lands the card stays hidden — a
  /// missing date must never flash the brief twice on a slow
  /// read. A read failure just means "never shown".
  Future<void> _loadMorningBriefShown() async {
    final lastShown = await MorningBriefPrefs.lastShown();
    if (!mounted) return;
    setState(() {
      _morningBriefLastShown = lastShown;
      _morningBriefLoaded = true;
    });
  }

  /// Collapsed state, loaded once at startup (v2.7.103). Both
  /// sections start expanded; a saved choice restores itself, and
  /// a read failure just keeps the expanded default.
  Future<void> _loadSectionCollapse() async {
    final closing = await DashboardSectionPrefs.closingCollapsed();
    final statement = await DashboardSectionPrefs.statementCollapsed();
    if (!mounted) return;
    setState(() {
      _closingCollapsed = closing;
      _statementCollapsed = statement;
    });
  }

  /// Fold/unfold the Daily Closing card. The in-memory toggle moves
  /// at once; the saved choice follows best-effort.
  void _toggleClosingCollapsed() {
    Haptics.fire(Haptics.tap());
    final next = !_closingCollapsed;
    setState(() => _closingCollapsed = next);
    unawaited(DashboardSectionPrefs.setClosingCollapsed(next));
  }

  /// Fold/unfold the Daily Statement section, same pattern.
  void _toggleStatementCollapsed() {
    Haptics.fire(Haptics.tap());
    final next = !_statementCollapsed;
    setState(() => _statementCollapsed = next);
    unawaited(DashboardSectionPrefs.setStatementCollapsed(next));
  }

  /// Which Daily Statement detail sections are open (Variant S1,
  /// v2.7.104): session-only — the summary is the default view, a
  /// long-press (or tap) on a summary line opens that section's
  /// full detail below the summary, again closes it. Several can
  /// be open at once. Not persisted; the whole statement still
  /// folds via the chevron above.
  final Set<int> _openStatementDetails = <int>{};

  void _toggleStatementDetail(int index) {
    Haptics.fire(Haptics.tap());
    setState(() {
      if (_openStatementDetails.contains(index)) {
        _openStatementDetails.remove(index);
      } else {
        _openStatementDetails.add(index);
      }
    });
  }

  /// Which Daily Closing detail sections are open (v2.7.109):
  /// 0 SALE, 1 CASH, 2 ONLINE — session-only, same pattern as the
  /// statement's. The five summary lines map onto them: Total sale
  /// opens SALE, Cash in / Cash out / Closing cash open CASH,
  /// Closing online opens ONLINE. Several can be open at once.
  final Set<int> _openClosingDetails = <int>{};

  int _closingLineSection(int line) => line == 0 ? 0 : line == 4 ? 2 : 1;

  void _toggleClosingDetail(int line) {
    Haptics.fire(Haptics.tap());
    final section = _closingLineSection(line);
    setState(() {
      if (_openClosingDetails.contains(section)) {
        _openClosingDetails.remove(section);
      } else {
        _openClosingDetails.add(section);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(DriveBackupScheduler.maybeNightly());
      // The app may have slept past PKT midnight: re-derive the
      // business day (and re-arm the timer, which cannot fire while
      // suspended) so "Today" never stays stuck on yesterday.
      _refreshBusinessDayIfChanged();
    }
  }

  /// Arms [_midnightTimer] to fire at the next PKT midnight. Any
  /// previous timer is cancelled first, so resume + timer-fire can
  /// never stack two timers.
  void _scheduleMidnightTimer() {
    _midnightTimer?.cancel();
    _midnightTimer = Timer(
      durationUntilNextPktMidnight(DateTime.now().toUtc()),
      () {
        if (!mounted) return;
        _refreshBusinessDayIfChanged();
      },
    );
  }

  /// Re-derives the PKT business day and, when it changed, rolls the
  /// dashboard forward: a fresh sales stream (the window is built
  /// from the clock at creation) plus a rebuild so every "today"
  /// label and day-scoped computation reads the new day. Always
  /// re-arms the midnight timer, even when the day did not change
  /// (a resume after suspension needs a live timer again).
  void _refreshBusinessDayIfChanged() {
    _scheduleMidnightTimer();
    final fresh = dashboardSalesStreamForRefresh(
      service: context.read<FirebaseService>(),
      shownDay: _pktBusinessDay,
      nowUtc: DateTime.now().toUtc(),
    );
    if (fresh == null) return;
    _pktBusinessDay = pktBusinessDay(DateTime.now().toUtc());
    _salesStream = fresh;
    // A new business day gets a new morning brief: the session's
    // dismissal and recorded flags belong to the old day (v2.7.129).
    _morningBriefDismissed = false;
    _morningBriefRecorded = false;
    if (mounted) setState(() => _refreshCycle++);
  }

  /// Pull-to-refresh: the live streams are already fresh, so an
  /// ordinary refresh completes promptly without touching them. Only
  /// a PKT-midnight rollover recreates the sales stream (via
  /// [dashboardSalesStreamForRefresh], the same policy as
  /// [_refreshBusinessDayIfChanged]). No throwaway `.first` probe:
  /// the probe stalled the refresh on the network up to 4s, and the
  /// recreate it fed flashed the screen blank and rebuilt the whole
  /// dashboard (v2.7.86).
  Future<void> _handleRefresh() async {
    try {
      final fresh = dashboardSalesStreamForRefresh(
        service: context.read<FirebaseService>(),
        shownDay: _pktBusinessDay,
        nowUtc: DateTime.now().toUtc(),
      );
      if (fresh != null) {
        _pktBusinessDay = pktBusinessDay(DateTime.now().toUtc());
        _salesStream = fresh;
      }
      Haptics.fire(Haptics.success());
      if (mounted) setState(() => _refreshCycle++);
    } catch (_) {
      // State remains stable.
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
              Haptics.fire(Haptics.medium());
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

  /// Every dashboard figure derived from the snapshot lists, computed
  /// once per snapshot identity (v2.7.81). The day engine buckets by
  /// calendar day and [_dayStats] by hour, so the memo key carries the
  /// day bucket plus the hour: same lists + same day + same hour means
  /// byte-identical figures, and any new emission or hour rollover
  /// recomputes. No figure changes — only repeated work is skipped.
  /// (v2.7.102: the hero is back, so the hourly sparkline and the
  /// vs-yesterday delta are computed again.)
  _DashboardBundle _dashboardBundle(
    List<Sale> allSales,
    DashboardInputs inputs,
    DateTime now,
  ) {
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    return _metricsMemo.get(
      <Object?>[
        allSales,
        inputs.expenses,
        inputs.orders,
        inputs.khata,
        inputs.closings,
        inputs.movements,
        inputs.adjustments,
        today,
        now.hour,
        // The customers cache (v2.7.128): the due reminders resolve
        // names from it, and the cache is reassigned on every
        // emission — so a newly loaded name list recomputes the
        // bundle and the reminders re-resolve instead of keeping a
        // 'Customer <id>' fallback.
        context.read<FirebaseService>().cachedCustomers,
        // The catalog (v2.7.132): smart ordering reads stock and
        // matches sales to products, and the catalog loads once at
        // startup — so a newly loaded catalog recomputes the bundle
        // and the order list appears instead of staying empty.
        _brainProducts,
      ],
      // v2.7.209: time the WHOLE bundle recompute (the .199 timing
      // covered only the two summary calls), and compute every day
      // once from day-bucketed slices shared by the chart, the week
      // line, the history and the hero — previously ~53 full-list
      // day computations per snapshot. Figures identical; the
      // golden tests in dashboard_recompute_perf_test.dart prove it.
      () => PerfTimings.timeSync('dashboard.recompute', () {
        final totalsCache = DashboardDayTotalsCache(
          sales: allSales,
          expenses: inputs.expenses,
          orders: inputs.orders,
          khata: inputs.khata,
          closings: inputs.closings,
          movements: inputs.movements,
          adjustments: inputs.adjustments,
        );
        // The chart rows and the week summary line read the SAME
        // unified day engine as the hero (weeklyChartRevenue /
        // weekSummaryLine), never the sales-only DashboardMetrics
        // summation, so the LAST 7 DAYS total includes unbilled
        // closing sales exactly as the hero does.
        final weeklyRevenue = weeklyChartRevenue(
          now: now,
          sales: allSales,
          expenses: inputs.expenses,
          orders: inputs.orders,
          khata: inputs.khata,
          closings: inputs.closings,
          movements: inputs.movements,
          adjustments: inputs.adjustments,
          days: AppConstants.chartDaysHistory,
          totalsForDay: totalsCache.totalsFor,
        );
        final weekSummary = weekSummaryLine(
          allSales,
          now,
          expenses: inputs.expenses,
          orders: inputs.orders,
          khata: inputs.khata,
          closings: inputs.closings,
          movements: inputs.movements,
          adjustments: inputs.adjustments,
          totalsForDay: totalsCache.totalsFor,
        );
        // The hero's "of which Udhaar" verification list: the same
        // computation as the hero figure, built once here so the tap
        // target and the line can never disagree.
        // The days' true openings (v2.7.119): the Daily Cash
        // summary's pool-chain opening — yesterday's closing balance
        // carried forward. [dashboardDayTotals] defaulted the opening
        // to 0.0, so the Daily Statement header read "Opening Rs. 0"
        // on every day, including Dec 9, which opens at Dec 8's
        // closing 22,320. Same call shape as [totalSaleHistory]'s
        // per-day summary, so the opening can never disagree with the
        // history row's. The events are built once here and shared by
        // both days; the summary never moves a figure — it only reads
        // the chain.
        final chainCashEvents = buildCashFlowEvents(
          sales: allSales,
          expenses: inputs.expenses,
          orders: inputs.orders,
          khata: inputs.khata,
          customerNames: const {},
          adjustments: inputs.adjustments,
        );
        final chainOnlineEvents = buildOnlineFlowEvents(
          sales: allSales,
          expenses: inputs.expenses,
          orders: inputs.orders,
          khata: inputs.khata,
          customerNames: const {},
        );
        final chainCountedByDay = countedClosingsByDay(inputs.closings);
        final chainOnlineAmountsByDay =
            onlineClosingAmountsByDay(inputs.closings);
        final chainRecordsByDay = latestClosingsByDay(inputs.closings);
        // Memoised per snapshot (v2.7.209): the history rows read
        // the same summaries for their carried-forward balances, so
        // each day's summary is computed once and shared — the
        // history no longer rebuilds the flow events or re-summarises
        // today/yesterday.
        final summaryMemo = <DateTime, DailyCashSummary>{};
        DailyCashSummary summaryForDay(DateTime d) {
          final dayKey = DateTime(d.year, d.month, d.day);
          return summaryMemo.putIfAbsent(
            dayKey,
            () => summarizeDailyCash(
              dayKey,
              chainCashEvents,
              countedClosingsByDay: chainCountedByDay,
              onlineEvents: chainOnlineEvents,
              onlineClosingAmountsByDay: chainOnlineAmountsByDay,
              closingRecordsByDay: chainRecordsByDay,
              movements: inputs.movements,
            ),
          );
        }

        // Computed here, where the inputs live, alongside the day
        // totals — the history opens from the hero's long-press, and
        // the brain reads today's row for the true closing balance
        // behind the drawer/pile split.
        final historyRows = totalSaleHistory(
          now: now,
          sales: allSales,
          expenses: inputs.expenses,
          orders: inputs.orders,
          khata: inputs.khata,
          closings: inputs.closings,
          movements: inputs.movements,
          adjustments: inputs.adjustments,
          totalsForDay: totalsCache.totalsFor,
          summaryForDay: summaryForDay,
          breakdownForDay: (day) => dayUdhaarBreakdown(
            day: day,
            sales: totalsCache.salesOn(day),
            khata: totalsCache.khataOn(day),
          ),
        );
        final todayOpening = summaryForDay(today);
        final yesterdayOpening = summaryForDay(yesterday);
        final todayTotals = totalsCache.totalsFor(
          today,
          openingCash: todayOpening.openingCash,
          openingOnline: todayOpening.openingOnline,
        );
        final yesterdayTotals = totalsCache.totalsFor(
          yesterday,
          openingCash: yesterdayOpening.openingCash,
          openingOnline: yesterdayOpening.openingOnline,
        );
        // The brain's self-check (v2.7.117): the brain re-adds
        // today's figures from the same raw nodes the totals above
        // were built from. It runs here, inside the memoized bundle,
        // so it runs once per snapshot — on dashboard load and on
        // every new snapshot — never on a bare rebuild.
        final selfCheck = _selfCheckForDay(
          day: today,
          sales: allSales,
          inputs: inputs,
          todayTotals: todayTotals,
          historyRows: historyRows,
        );
        // The brain's anomaly alerts (v2.7.126): anything
        // off-pattern in today's figures — a big drawer or pile
        // gap, a sale or payout far off the recent usual, a vendor
        // overpaid. Same place as the self-check, inside the
        // memoized bundle, so it runs once per snapshot.
        final anomalies = _anomalyAlertsForDay(
          day: today,
          inputs: inputs,
          todayTotals: todayTotals,
          historyRows: historyRows,
        );
        // The brain's due reminders (v2.7.128): what is owed and
        // getting old — a khata balance past 7 days, a vendor
        // order past 7 days. Same place as the self-check and the
        // anomaly alerts, inside the memoized bundle, so it runs
        // once per snapshot. Names come from the customers cache
        // (loaded by the customers stream; the cache is
        // reassigned on every emission, so it is in the memo key
        // and the reminders re-resolve when the names arrive).
        // Before the cache loads, a name falls back to the
        // ledger's quick name, then to 'Customer <id>' — the
        // reminder never invents a name.
        final cachedCustomers =
            context.read<FirebaseService>().cachedCustomers ?? const [];
        final customerNames = <String, String>{
          for (final c in cachedCustomers) c.id: c.name,
          for (final c in cachedCustomers) c.key: c.name,
        };
        final dueReminders = _dueRemindersForDay(
          day: today,
          inputs: inputs,
          customerNames: customerNames,
        );
        // The brain's smart ordering (v2.7.132): what to order,
        // from whom, when items run out — from sales speed. Same
        // place as the checks above, inside the memoized bundle,
        // so it runs once per snapshot.
        final smartOrder = _smartOrderForDay(
          day: today,
          sales: allSales,
          inputs: inputs,
        );
        // The brain's vendor price watch (v2.7.135): which vendors
        // raised which prices on their latest bills. Same place as
        // the checks above, inside the memoized bundle, so it runs
        // once per snapshot.
        final priceWatch = _priceWatchForDay(inputs: inputs);
        return _DashboardBundle(
          todaysMetrics: DashboardMetrics.todayFromSales(allSales),
          weeklyRevenue: weeklyRevenue,
          weekSummary: weekSummary,
          dayStats: _dayStats(allSales),
          todayTotals: todayTotals,
          yesterdayTotals: yesterdayTotals,
          historyRows: historyRows,
          todayUdhaarBreakdown: dayUdhaarBreakdown(
            day: today,
            sales: totalsCache.salesOn(today),
            khata: totalsCache.khataOn(today),
          ),
          selfCheck: selfCheck,
          anomalies: anomalies,
          dueReminders: dueReminders,
          smartOrder: smartOrder,
          priceWatch: priceWatch,
        );
      }),
    );
  }

  /// The brain's self-check for [day] (v2.7.117): the displayed
  /// figures come from the dashboard's own model — the hero's
  /// [todayTotals] for sale, cash in and cash out, the history
  /// row's Daily Cash summary balance for the closing, drawer and
  /// pile — and the check re-adds them from the raw nodes. Null
  /// when today has no history row yet: an empty morning has no
  /// closing balance to check against, so the brain shows dashes
  /// instead of inventing one. The drawer/pile split is exactly
  /// the brain's ([brainDrawer]/[brainPile]): the counted take on
  /// a closed day, the expected take before the count.
  BrainSelfCheckResult? _selfCheckForDay({
    required DateTime day,
    required List<Sale> sales,
    required DashboardInputs inputs,
    required DashboardDayTotals todayTotals,
    required List<TotalSaleHistoryRow> historyRows,
  }) {
    TotalSaleHistoryRow? rowFor(DateTime d) {
      for (final row in historyRows) {
        if (row.day.year == d.year &&
            row.day.month == d.month &&
            row.day.day == d.day) {
          return row;
        }
      }
      return null;
    }

    final todayRow = rowFor(day);
    if (todayRow == null) return null;
    final yesterdayRow = rowFor(day.subtract(const Duration(days: 1)));
    final a = todayTotals.accounting;
    final drawerForPile = a.hasClosing
        ? (a.closingCash ?? 0.0)
        : (a.effectiveCashIn - a.todayCashOut);
    final closing = todayRow.closingCashBalance;
    return brainSelfCheck(BrainSelfCheckInput(
      day: day,
      sales: sales,
      expenses: inputs.expenses,
      orders: inputs.orders,
      khata: inputs.khata,
      movements: inputs.movements,
      adjustments: inputs.adjustments,
      closings: inputs.closings,
      openingCash: todayRow.openingCashBalance,
      displayedSale: todayTotals.totalSale,
      displayedCashIn: a.effectiveCashIn,
      displayedCashOut: a.cashOut,
      displayedClosingCash: closing,
      displayedDrawer: a.hasClosing ? a.closingCash : null,
      displayedPile: closing - drawerForPile,
      yesterdayClosingCash: yesterdayRow?.closingCashBalance,
      yesterdayCashShortage: yesterdayRow?.totals.accounting.cashShortage,
    ));
  }

  /// The brain's anomaly alerts for [day] (v2.7.126): anything
  /// off-pattern in today's figures. The gap figures come from the
  /// same split as the self-check's drawer/pile — the counted take
  /// against what the recorded flows say should be in it, and the
  /// app pile against the pile the shopkeeper counted by hand. The
  /// pattern figures come from the history rows: the previous 7
  /// days' sales and cash out, above zero only. Nothing here writes
  /// or moves a figure — the alerts only reach the watch banner and
  /// the statement flags footer through [brainFlags].
  List<BrainAnomaly> _anomalyAlertsForDay({
    required DateTime day,
    required DashboardInputs inputs,
    required DashboardDayTotals todayTotals,
    required List<TotalSaleHistoryRow> historyRows,
  }) {
    TotalSaleHistoryRow? rowFor(DateTime d) {
      for (final row in historyRows) {
        if (row.day.year == d.year &&
            row.day.month == d.month &&
            row.day.day == d.day) {
          return row;
        }
      }
      return null;
    }

    final a = todayTotals.accounting;
    final todayRow = rowFor(day);
    // The app pile, the same split the self-check uses: the true
    // closing balance minus the drawer (the counted take on a
    // closed day, the expected take before the count). Null with no
    // history row — an empty morning has no balance to split.
    double? appPile;
    if (todayRow != null) {
      final drawerForPile = a.hasClosing
          ? (a.closingCash ?? 0.0)
          : (a.effectiveCashIn - a.todayCashOut);
      appPile = todayRow.closingCashBalance - drawerForPile;
    }
    // The previous 7 days' sale and cash out, above zero only —
    // a day with no sale (or no payout) is not a "usual" day for
    // the pattern, and a zero in the median would make every
    // ordinary day look off-pattern.
    final recentSales = <double>[];
    final recentCashOuts = <double>[];
    for (var i = 1; i <= 7; i++) {
      final row = rowFor(day.subtract(Duration(days: i)));
      if (row == null) continue;
      final sale = row.totals.accounting.totalSale;
      if (sale > 0) recentSales.add(sale);
      final out = row.totals.accounting.cashOut;
      if (out > 0) recentCashOuts.add(out);
    }
    final todayClosing = latestClosingForDay(inputs.closings, day);
    return brainAnomalyAlerts(BrainAnomalyAlertsInput(
      day: day,
      hasClosing: a.hasClosing,
      displayedSale: a.totalSale,
      displayedCashOut: a.cashOut,
      expectedTillCash: a.hasClosing ? a.expectedTillCash : null,
      countedDrawer: a.hasClosing ? a.closingCash : null,
      appPile: appPile,
      countedPile: todayClosing?.countedPile,
      recentSales: recentSales,
      recentCashOuts: recentCashOuts,
      orders: inputs.orders,
    ));
  }

  /// The brain's due reminders for [day] (v2.7.128): what is owed
  /// and getting old — a khata balance past 7 days, a vendor order
  /// past 7 days. Same place as the self-check and the anomaly
  /// alerts, inside the memoized bundle, so it runs once per
  /// snapshot. Nothing here writes or moves a figure — the
  /// reminders only reach the watch banner and the statement flags
  /// footer through [brainFlags].
  List<BrainDueReminder> _dueRemindersForDay({
    required DateTime day,
    required DashboardInputs inputs,
    required Map<String, String> customerNames,
  }) {
    return brainDueReminders(BrainDueRemindersInput(
      day: day,
      khata: inputs.khata,
      customerNames: customerNames,
      orders: inputs.orders,
    ));
  }

  /// The brain's smart ordering for [day] (v2.7.132): what to
  /// order, from whom, when items run out — from sales speed over
  /// the last 7 days. Same place as the self-check, the anomaly
  /// alerts and the due reminders, inside the memoized bundle, so
  /// it runs once per snapshot. The catalog loads once at startup
  /// ([_loadBrainProducts]) and is in the memo key, so the order
  /// list appears when it lands; until then the check returns
  /// empty and the brain says the stock list is not loaded yet.
  /// Nothing here writes, orders or messages anyone — the list
  /// only reaches the watch banner and the statement flags footer
  /// through [brainFlags], and the "what should I order?" answer.
  BrainSmartOrderResult _smartOrderForDay({
    required DateTime day,
    required List<Sale> sales,
    required DashboardInputs inputs,
  }) {
    return brainSmartOrder(BrainSmartOrderInput(
      day: day,
      sales: sales,
      products: _brainProducts ?? const [],
      stockLoaded: _brainProducts != null,
      orders: inputs.orders,
    ));
  }

  /// The brain's vendor price watch for [day] (v2.7.135): which
  /// vendors raised which prices on their latest bills — from the
  /// purchase orders the dashboard already holds.
  BrainPriceWatchResult _priceWatchForDay({
    required DashboardInputs inputs,
  }) {
    return brainPriceWatch(BrainPriceWatchInput(
      orders: inputs.orders,
    ));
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

    final a = totals.accounting;
    final text = '🏪 *SS MART*\n'
        '📅 *DAILY CLOSING SALES NOTE*\n'
        '──────────────────────\n'
        '🗓️ *Date:* $dateFormatted\n'
        '⏰ *Time Recorded:* $timeFormatted\n'
        '──────────────────────\n'
        '✨ *TOTAL SALE:* ${fmt(totals.totalSale)}\n'
        '• Recorded POS bills: ${fmt(a.recordedBills)} (cash ${fmt(a.cashBills)} + online ${fmt(a.onlineBills)} + udhaar ${fmt(a.udhaarBills)})\n'
        '• Unbilled cash sales (from closing): ${fmt(a.extraCashSales)}\n'
        '• Unbilled online sales (from closing): ${fmt(a.extraOnlineSales)}\n'
        '• of which Udhaar (already included in bills above): ${fmt(totals.saleLinkedUdhaar)}\n'
        '──────────────────────\n'
        '💵 *CASH IN:* ${fmt(totals.totalOffline)} (bills + unbilled)\n'
        '💳 *ONLINE IN:* ${fmt(totals.totalOnline)} (bills + unbilled)\n'
        '💸 *CASH OUT:* ${fmt(a.cashOut)} (today\'s drawer ${fmt(a.todayCashOut)} + saved cash ${fmt(a.savedCashOut)})\n'
        '🌐 *ONLINE OUT:* ${fmt(a.onlineOut)}\n'
        '• Total Expenses: ${fmt(totals.expensesTotal)}\n'
        '• Vendor payments: ${fmt(totals.vendorPaymentsTotal)}\n'
        '• Total Udhaar: ${fmt(totals.saleLinkedUdhaar)}\n'
        '──────────────────────\n'
        '✅ *Generated via SS MART Admin Mobile*';

    await Clipboard.setData(ClipboardData(text: text));
    Haptics.fire(Haptics.success());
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
    // Pattern-in-cards toggle rebuilds this screen live.
    PatternInCardsScope.of(context);
    final authService = context.read<AuthService>();
    final firebaseService = context.read<FirebaseService>();

    return LiquidScaffold(
      graphiteAmbience: true,
      appBar: AppBar(
        // Opaque graphite bar: scrolled content is masked cleanly under the
        // header instead of being chopped mid-glyph by the viewport edge.
        backgroundColor: Colors.transparent,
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
      // The dock is a TRUE overlay, not a Scaffold bottomNavigationBar
      // strip: it floats over the scrollable body in a Stack, so the
      // page content itself shows around the pill instead of a black
      // band. The scroll content carries bottom clearance (see
      // _buildDashboardContent) so the last content is never hidden
      // behind the pill. The dock stays always visible, no collapse.
      body: Stack(
        children: [
          Positioned.fill(
            child: Column(
        children: [
          const DemoModeBanner(),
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
                      final now = DateTime.now();
                      // One memoized pass over the full lists (see
                      // _metricsMemo): every figure below derives from
                      // the same snapshot data, so an unchanged
                      // snapshot never recomputes on rebuild.
                      final bundle = _dashboardBundle(
                        allSales,
                        inputs,
                        now,
                      );
                      return _buildDashboardContent(
                        todaysMetrics: bundle.todaysMetrics,
                        weeklyRevenue: bundle.weeklyRevenue,
                        weekSummary: bundle.weekSummary,
                        hourlyRevenue: bundle.dayStats.hourly,
                        todayTotals: bundle.todayTotals,
                        yesterdayTotals: bundle.yesterdayTotals,
                        historyRows: bundle.historyRows,
                        todayUdhaarBreakdown: bundle.todayUdhaarBreakdown,
                        selfCheck: bundle.selfCheck,
                        anomalies: bundle.anomalies,
                        dueReminders: bundle.dueReminders,
                        smartOrder: bundle.smartOrder,
                        priceWatch: bundle.priceWatch,
                        inputs: inputs,
                        allSales: allSales,
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
          ),
          Positioned(
            left: 0,
            right: 0,
            // Sits flush at the screen bottom (v2.7.82: the dock
            // reserves no bottom inset under the pill; v2.7.84:
            // the pill's bottom edge rests 14pt above the screen
            // bottom, 1pt above the home indicator's assumed 13pt
            // top edge, with daylight between them and no overlap
            // — the v2.7.83 8pt padding let the indicator overlap
            // the pill's bottom-centre background).
            // Keep in step with kDashboardDockClearance, which is
            // the dock's full height now, so content still clears
            // the pill at max scroll.
            bottom: 0,
            child: _buildBottomActionBar(),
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
        onSelected: (value) {
          Haptics.fire(Haptics.tap());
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
      onPressed: () {
        Haptics.fire(Haptics.tap());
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

  /// The statement header's sync pill: the same connection signal
  /// the header cluster reads, so it can never disagree with the
  /// Online/Live indicator above. Green while online, amber while
  /// reconnecting or offline.
  Widget _statementSyncPill() {
    final service = context.read<FirebaseService>();
    return StreamBuilder<ConnectionStatus>(
      stream: service.connectionStatusStream,
      initialData: service.currentStatus,
      builder: (context, snap) {
        final status = snap.data ?? ConnectionStatus.connecting;
        final online = status == ConnectionStatus.online;
        final color =
            online ? GraphiteTheme.success : const Color(0xFFF59E0B);
        final label = online
            ? 'Synced'
            : status == ConnectionStatus.offline
                ? 'Offline'
                : 'Syncing…';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// The true carried-forward closing cash balance for [day], from
  /// the Total Sale history row — the Daily Cash summary's balance,
  /// corrections and movements folded in. Null when the day has no
  /// history row (an empty morning), so the brain shows dashes
  /// instead of inventing a balance.
  double? _historyBalanceForDay(
    List<TotalSaleHistoryRow> rows,
    DateTime day,
  ) {
    for (final row in rows) {
      if (row.day.year == day.year &&
          row.day.month == day.month &&
          row.day.day == day.day) {
        return row.closingCashBalance;
      }
    }
    return null;
  }

  /// The history row's carried-forward online balance for [day]
  /// (v2.7.112): the same Daily Cash summary's online balance the
  /// cash balance comes from. Null when the day has no history row,
  /// so the brain says the online closing is not counted instead of
  /// quoting the day's online take (the closing record's
  /// onlineAmount) as a balance.
  double? _historyOnlineBalanceForDay(
    List<TotalSaleHistoryRow> rows,
    DateTime day,
  ) {
    for (final row in rows) {
      if (row.day.year == day.year &&
          row.day.month == day.month &&
          row.day.day == day.day) {
        return row.closingOnlineBalance;
      }
    }
    return null;
  }

  /// Answer one Ask-bar question (v2.7.110, the alive brain). The
  /// order matters:
  /// 1. Entry attempt — the Ask bar understands instructions, not
  ///    just questions. Stored name aliases rewrite the text first;
  ///    the rule parser runs next; a stored phrase correction
  ///    overrides by synthesising the corrected command and
  ///    re-parsing it; the cloud interpreter is the last resort, and
  ///    only when the text looks like an instruction (digits + an
  ///    action word). A confident parse returns an understood-entry
  ///    answer — words only, nothing written until Confirm.
  /// 2. On-device question intents — yesterday, stock, vendor dues,
  ///    pending deliveries, then the day's own intents.
  /// 3. Cloud fallback — Gemini, then NVIDIA NIM — over the
  ///    whole-shop snapshot. A cloud failure shows the real error,
  ///    not a generic line.
  /// The brain never writes or moves money here — an entry answer is
  /// words only; [_executeEntry] writes, after Confirm.
  /// Search by words (v2.7.137): a tap on a found record opens the
  /// record's own screen, filtered to the record itself — the
  /// Transactions screen for a sale, the khata screen for a khata
  /// entry, the Vendors screen for a vendor order or payment, Daily
  /// Cash on the record's day for an expense, a movement or a
  /// correction. The sheet closes itself before this runs.
  void _openSearchResult(BrainSearchResult result) {
    final target = result.target;
    switch (target.kind) {
      case BrainSearchTargetKind.sale:
        _go(TransactionsScreen(initialSearch: target.searchText));
      case BrainSearchTargetKind.khata:
        _go(CustomersKhataScreen(initialSearch: target.searchText));
      case BrainSearchTargetKind.vendorOrder:
        _go(VendorsScreen(initialPoSearch: target.searchText));
      case BrainSearchTargetKind.dailyCash:
        _go(DailyCashScreen(
          initialDate: target.day ?? DateTime.now(),
        ));
    }
  }

  Future<BrainAnswer> _askBrain(String question, BrainDayData brain) async {
    _lastBrainQuestion = question;
    _pendingBrainAlias = null;
    // 1. Entry attempt — only when the text looks like an instruction
    // (a number plus an action word). A bare question never pays the
    // name-list loads or the cloud call, so "yesterday cash?" answers
    // as fast as it did before the Ask bar learned entries. A search
    // question is never an entry: "find the 5000 sale" has a digit
    // and the word 'sale', so without this the parser would offer
    // to WRITE a sale (v2.7.137).
    if (_looksLikeInstruction(question) &&
        !brainIsSearchQuestion(question)) {
      final entry = await _tryParseEntry(question);
      if (entry != null) return _entryAnswer(entry, brain);
    }

    // 2. On-device question intents.
    var contextBrain = brain;
    if (brainLooksLikeDebtorsQuestion(question)) {
      // Debtor names come from the customers node, loaded on demand
      // so the dashboard does not carry a seventh stream for a
      // question asked once in a while. No names at all still
      // answers, with the ledger's quick names.
      final customers = await _loadBrainCustomers();
      final names = {
        for (final c in customers) c.id: c.name,
        for (final c in customers) c.key: c.name,
      };
      if (names.isNotEmpty) {
        contextBrain = brain.copyWith(customerNames: names);
      }
    }
    final direct = brainAnswerQuestion(question, contextBrain);
    if (direct.kind != BrainAnswerKind.unknown) return direct;

    // 3. Cloud fallback over the whole-shop snapshot.
    if (!await AiCommandInterpreter.isEnabled &&
        !await AiCommandInterpreter.isNvidiaEnabled) {
      return BrainAnswer(
        text: '${direct.text} For anything else, add a Gemini key in '
            'Settings → AI Settings and ask again.',
        kind: BrainAnswerKind.unknown,
      );
    }
    try {
      final answer = await AiCommandInterpreter.answerQuestion(
        question,
        brainShopSnapshot(contextBrain),
      );
      if (answer != null && answer.text.trim().isNotEmpty) {
        return BrainAnswer(
          text: answer.text.trim(),
          kind: answer.source == AiAnswerSource.nvidia
              ? BrainAnswerKind.nvidia
              : BrainAnswerKind.gemini,
          viaGemini: answer.source == AiAnswerSource.gemini,
          viaNvidia: answer.source == AiAnswerSource.nvidia,
        );
      }
      // The cloud fallback replied but said nothing usable.
      return BrainAnswer(
        text: AiCommandInterpreter.askBarMessage(
          const GeminiFailure(reason: 'empty'),
        ),
        kind: BrainAnswerKind.unknown,
      );
    } catch (e) {
      // The real failure, then the on-device list — no more guessing.
      return BrainAnswer(
        text: AiCommandInterpreter.askBarMessage(e),
        kind: BrainAnswerKind.unknown,
      );
    }
  }

  /// Try to understand [question] as an entry to write. Null when it
  /// is not an entry — a question, or words the brain cannot resolve.
  /// The order: stored name aliases rewrite the text first; the rule
  /// parser runs next; a stored phrase correction overrides by
  /// synthesising the corrected command and re-parsing it; the cloud
  /// interpreter is the last resort. A confident parse is returned
  /// for the Confirm card — nothing is written here.
  Future<ParsedCommand?> _tryParseEntry(String question) async {
    final customers = await _loadBrainCustomers();
    final vendors = await _loadBrainVendors();
    final products = await _loadProductsForEntry();
    final customerEntries = [
      for (final c in customers)
        NameEntry(c.key.isNotEmpty ? c.key : c.id, c.name),
    ];
    final vendorEntries = [
      for (final v in vendors) NameEntry(v.key, v.name),
    ];
    // v2.7.122, step 4: the catalog pool for word-based sales —
    // without it a sale has nothing to match its item against.
    final productEntries = [
      for (final p in products)
        ProductEntry(p.id, p.name, p.price, p.stock),
    ];
    final corrections = _brainCorrections();
    // v2.7.121: the corrections lookup is shared with Quick Entry
    // (parseEntryWithCorrections) — aliases, rule parse, stored
    // phrase override — so a correction taught on either path
    // applies on the other.
    var parsed = await parseEntryWithCorrections(
      parser: _brainParser,
      text: question,
      customers: customerEntries,
      vendors: vendorEntries,
      products: productEntries,
      corrections: corrections,
    );
    if (!parsed.confident) {
      try {
        final ai = await AiCommandInterpreter.interpret(
          question,
          customers: customerEntries,
          vendors: vendorEntries,
        );
        if (ai != null && ai.action != CommandAction.unknown) {
          // The AI's raw name runs through the SAME fuzzy matcher
          // and safety rules as typed text (Quick Entry's pattern):
          // the synthesised string carries its action keyword,
          // method and date, and the rule parser resolves them.
          var synth =
              '${ai.rawName} ${commandKeywordForAction(ai.action)}';
          if (ai.method != null && ai.method!.isNotEmpty) {
            synth +=
                ' ${ai.method!.toLowerCase().replaceAll(RegExp(r'[()]'), '')}';
          }
          if (ai.entryDate != null) {
            final d = ai.entryDate!;
            synth +=
                ' ${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-${d.year}';
          }
          synth += ' ${ai.amount}';
          final reparsed = _brainParser.parse(
            synth,
            customers: customerEntries,
            vendors: vendorEntries,
            products: productEntries,
            actionHint: ai.action,
          );
          if (reparsed.confident) {
            parsed = reparsed;
            // Learn the name, once confirmed: the typed name the
            // cloud resolved, against the record it picked.
            // Never for a sale on credit: the typed name then
            // bundles the item AND the customer ("atta jamshad"),
            // and an alias for that phrase would strip the
            // customer out of a later khata sale.
            final isSaleWithCustomer =
                reparsed.action == CommandAction.sale &&
                    reparsed.saleCustomerId != null;
            final typedName = _namePartOf(question);
            if (!isSaleWithCustomer &&
                typedName.isNotEmpty &&
                reparsed.entityName != null &&
                typedName != reparsed.entityName!.toLowerCase() &&
                reparsed.entityId != null) {
              _pendingBrainAlias = (
                wrongName: typedName,
                entityId: reparsed.entityId!,
                entityName: reparsed.entityName!,
              );
            }
          }
        }
      } catch (_) {
        // The interpreter failing never blocks a question answer.
      }
    }
    // v2.7.120: a wasool whose words name no channel carries no
    // method — the card asks Cash or Online instead of silently
    // writing Cash. The cloud interpreter defaults method to Cash,
    // so a cloud parse can carry a method the words never named.
    if (parsed.confident &&
        parsed.action == CommandAction.khataWasool &&
        CommandParser.detectWasoolChannel(question) == null) {
      parsed = parsed.withMethod(null);
    }
    // v2.7.122: the same rule for a sale — a cloud parse can carry
    // a Cash the words never named. A khata sale keeps its method:
    // 'Khata (Udhaar)' is the credit side, not a channel.
    if (parsed.confident &&
        parsed.action == CommandAction.sale &&
        parsed.method != null &&
        !isKhataPaymentMethod(parsed.method!) &&
        CommandParser.detectWasoolChannel(question) == null) {
      parsed = parsed.withMethod(null);
    }
    return parsed.confident ? parsed : null;
  }

  /// Read a photographed vendor bill (v2.7.133, step 10): the
  /// vision read over the photo bytes, then the vendor match
  /// against the loaded vendors. Returns the understood entry for
  /// the card — or null when no AI key is saved. Throws the real
  /// failure so the sheet can name it and offer a retry from the
  /// kept photo. The photo rides along as a base64 data URL (the
  /// same shape the vendor PO sheet stores in `bill_url`), so it
  /// stays with the purchase order. The notes carry "Bill photo:"
  /// so the order's origin is visible; no phrase correction is
  /// recorded for it — there are no typed words to learn from.
  Future<ParsedCommand?> _readBillPhoto(List<int> bytes) async {
    final read = await AiCommandInterpreter.readBillPhoto(bytes);
    if (read == null) return null;
    final vendors = await _loadBrainVendors();
    final vendorEntries = [
      for (final v in vendors) NameEntry(v.key, v.name),
    ];
    final dataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
    _lastBrainQuestion =
        'Bill photo: ${read.vendorName.isEmpty ? 'vendor bill' : read.vendorName}';
    return billPhotoToParsedCommand(
      read,
      vendorEntries,
      photoDataUrl: dataUrl,
    );
  }

  /// The understood-entry answer for a confident parse: the plain
  /// sentence with its reasoning, and the due before/after when the
  /// caller could read it — the vendor's open dues for a vendor
  /// payment, the khata balance for wasool/loan. Null due means
  /// "not known", and the sentence claims no due.
  ///
  /// The duplicate guard (v2.7.139, step 13) runs here too, over
  /// the dashboard's live lists ([brain] — the same lists the
  /// search reads, so the warning never fetches and never
  /// disagrees with the screen): when the entry looks like a record
  /// already entered today, the card warns and Confirm still writes
  /// — a genuine repeat must always be saveable.
  Future<BrainAnswer> _entryAnswer(
    ParsedCommand parsed,
    BrainDayData brain,
  ) async {
    double? dueBefore;
    if (parsed.action == CommandAction.vendorPayment &&
        parsed.entityName != null) {
      final svc = context.read<FirebaseService>();
      final pos = await vendorPOsFor(
        svc,
        parsed.entityId ?? '',
        parsed.entityName!,
      );
      dueBefore = pos.fold<double>(0, (sum, po) => sum + po.balanceDue);
    } else if ((parsed.action == CommandAction.khataLoan ||
            parsed.action == CommandAction.khataWasool) &&
        parsed.entityId != null) {
      final customers = await _loadBrainCustomers();
      for (final c in customers) {
        if ((c.key.isNotEmpty ? c.key : c.id) == parsed.entityId) {
          dueBefore = c.balance;
          break;
        }
      }
    } else if (parsed.action == CommandAction.sale &&
        parsed.saleCustomerId != null) {
      // v2.7.122: a sale on credit shows the customer's due before
      // and after, like a loan — the sentence builder adds the
      // total to it. A cash/online sale has no due to show.
      final customers = await _loadBrainCustomers();
      for (final c in customers) {
        if ((c.key.isNotEmpty ? c.key : c.id) ==
            parsed.saleCustomerId) {
          dueBefore = c.balance;
          break;
        }
      }
    }
    final sentence = brainEntrySentence(parsed, dueBefore: dueBefore);
    // v2.7.139: the duplicate guard, over the dashboard's live
    // lists — a warning on the card, never a block.
    final duplicate = brainDuplicateGuard(
      BrainDuplicateGuardInput(
        day: brain.day,
        sales: brain.sales,
        khata: brain.khata,
        customerNames: brain.customerNames,
        orders: brain.orders,
        expenses: brain.expenses,
      ),
      parsed,
    );
    return BrainAnswer(
      text: sentence.sentence,
      kind: BrainAnswerKind.entry,
      entry: parsed,
      entryReasoning: sentence.reasoning,
      entryDueBefore: dueBefore,
      entryDueAfter: sentence.dueAfter,
      entryDuplicate: duplicate,
    );
  }

  /// Write a confirmed entry through the shared executor — the same
  /// writes Quick Entry makes, with the same pile guard. The Ask
  /// bar's entries are today's cash by default: the brain does not
  /// ask the source question, it writes what was understood. Returns
  /// true when the write landed. On a write, the correction is
  /// learned: the confirmed interpretation for these words, and any
  /// name alias the cloud interpreter resolved.
  Future<bool> _executeEntry(ParsedCommand entry) async {
    final svc = context.read<FirebaseService>();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // v2.7.122: a sale mints its checkout-attempt id once, here,
    // before Confirm — the executor claims it, so a Confirm
    // retried after a flaky save writes the sale exactly once.
    // Every other action writes idempotently already.
    final toWrite = entry.action == CommandAction.sale &&
            entry.clientTxId == null
        ? entry.copyWith(clientTxId: newClientTxId())
        : entry;
    final written = await executeParsedCommand(
      svc: svc,
      parsed: toWrite,
      cashSource: CashSource.today,
      paymentMethod: entry.method ?? 'Cash',
      vendorMethod: entry.method ?? 'Cash',
      expenseMethod: entry.method ?? 'Cash',
      entryDate: entry.entryDate ?? today,
      rawText: _lastBrainQuestion ?? entry.preview,
      notesPrefix: 'Brain',
      confirmPile: ({required double amount, required double pile}) =>
          confirmSavedCashPile(context, amount: amount, pile: pile),
    );
    if (!written) return false;
    final corrections = _brainCorrections();
    // v2.7.133: no phrase correction for a photographed bill —
    // there are no typed words to learn from, and the "words" were
    // a photo. A typed entry still records its correction.
    if (_lastBrainQuestion != null &&
        _lastBrainQuestion!.isNotEmpty &&
        toWrite.billLines.isEmpty) {
      await corrections.recordPhrase(
        typedText: _lastBrainQuestion!,
        finalParsed: toWrite,
      );
    }
    final alias = _pendingBrainAlias;
    if (alias != null) {
      await corrections.recordAlias(
        wrongName: alias.wrongName,
        entityId: alias.entityId,
        entityName: alias.entityName,
      );
      _pendingBrainAlias = null;
    }
    Haptics.fire(Haptics.success());
    return true;
  }

  /// True when the text looks like an instruction the cloud
  /// interpreter should try: a number plus an action word. A bare
  /// question ("how much cash?") never reaches the interpreter.
  bool _looksLikeInstruction(String q) {
    final lower = q.toLowerCase();
    if (!RegExp(r'\d').hasMatch(lower)) return false;
    const words = {
      'got',
      'pay',
      'paid',
      'loan',
      'udhaar',
      'udhar',
      'wasool',
      'wasooli',
      'order',
      'bill',
      'kharcha',
      'expense',
      'diya',
      'dena',
      'jama',
      // v2.7.122: "sold 2 atta for 500" is an instruction too — a
      // sale has no digit-free form, so the digit check above
      // already gates it.
      'sold',
      'sell',
      'sale',
      'becha',
      'bech',
      'bechna',
      'beche',
      'bechay',
    };
    return words.any((w) => RegExp('\\b$w\\b').hasMatch(lower));
  }

  /// The name as typed, for the alias record: the question with the
  /// amount, action words, method words and fillers stripped. Empty
  /// when nothing that looks like a name is left.
  String _namePartOf(String q) {
    var s = q.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), ' ');
    s = s.replaceAll(RegExp(r'\d+(\.\d+)?k?'), ' ');
    const drop = {
      'rs',
      'rps',
      'got',
      'pay',
      'paid',
      'payment',
      'loan',
      'udhaar',
      'udhar',
      'wasool',
      'wasooli',
      'order',
      'bill',
      'kharcha',
      'expense',
      'diya',
      'diye',
      'dena',
      'jama',
      // v2.7.122: sale words and their fillers, so the typed name
      // for "sold 2 atta" is the item ("atta"), not the verb.
      'sold',
      'sell',
      'sale',
      'becha',
      'bech',
      'bechna',
      'beche',
      'bechay',
      'for',
      'to',
      'on',
      'credit',
      'khata',
      'each',
      'per',
      'cash',
      'bank',
      'jazzcash',
      'easypaisa',
      'cheque',
      'ko',
      'ka',
      'ki',
      'se',
      'ne',
      'hua',
      'hai',
      'paisay',
      'paisa',
      'rupees',
      'rupee',
    };
    return s
        .split(' ')
        .where((w) => w.isNotEmpty && !drop.contains(w))
        .join(' ')
        .trim();
  }

  /// The corrections memory, opened lazily on first use.
  BrainCorrections _brainCorrections() =>
      _brainCorrectionsMemo ??= BrainCorrections();

  /// One shot of the catalog for the brain's stock section. Cached
  /// copy first, else a 5-second one-shot read. Empty on any
  /// failure — the brain says the stock list is not loaded yet.
  Future<void> _loadBrainProducts() async {
    final service = context.read<FirebaseService>();
    final cached = service.cachedProducts;
    if (cached != null && cached.isNotEmpty) {
      if (!mounted) return;
      setState(() => _brainProducts = cached);
      return;
    }
    try {
      final products = await service
          .getProductsStream()
          .first
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      setState(() => _brainProducts = products);
    } catch (_) {
      // Stock stays unloaded; the brain says so plainly.
    }
  }

  /// Customers for the entry parse and debtor names. Cached copy
  /// first, else a 5-second one-shot read. Empty on any failure —
  /// the brain falls back to quick names, never to a made-up name.
  Future<List<CustomerModel>> _loadBrainCustomers() async {
    final service = context.read<FirebaseService>();
    final cached = service.cachedCustomers;
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      return await service
          .getCustomersStream()
          .first
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return const [];
    }
  }

  /// Vendors for the entry parse. Cached copy first, else a 5-second
  /// one-shot read. Empty on any failure.
  Future<List<VendorModel>> _loadBrainVendors() async {
    final service = context.read<FirebaseService>();
    final cached = service.cachedVendors;
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      return await service
          .getVendorsStream()
          .first
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return const [];
    }
  }

  /// Catalog for the word-based sale parse (v2.7.122, step 4).
  /// The dashboard's own stock list first (loaded at startup by
  /// [_loadBrainProducts]), then the service cache, then a 5-second
  /// one-shot read. Empty on any failure — a sale with no catalog
  /// to match against is refused by the parser, never guessed.
  Future<List<Product>> _loadProductsForEntry() async {
    if (_brainProducts != null && _brainProducts!.isNotEmpty) {
      return _brainProducts!;
    }
    final service = context.read<FirebaseService>();
    final cached = service.cachedProducts;
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      return await service
          .getProductsStream()
          .first
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return const [];
    }
  }



  /// The "count the pile" flow: ask the shopkeeper for the pile they
  /// counted by hand, save it on the day's closing record, and let
  /// the dashboard inputs stream re-emit — the flag or the match
  /// confirmation then appears on its own. No-op without a closing
  /// record or a pile to check against.
  Future<void> _countPile(
    BrainDayData brain,
    DailyClosingModel? closing,
  ) async {
    if (closing == null) return;
    final pile = brainPile(brain);
    if (pile == null) return;
    final counted = await showCountPileDialog(
      context,
      appPile: pile,
      currentCounted: brain.countedPile,
    );
    if (counted == null) return;
    try {
      await context.read<FirebaseService>().saveCountedPile(
            closingId: closing.id,
            amount: counted,
          );
      Haptics.fire(Haptics.success());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save the pile count: $e'),
          backgroundColor: GraphiteTheme.graphiteCard,
        ),
      );
    }
  }

  Widget _buildDashboardContent({
    required DashboardMetrics todaysMetrics,
    required List<DailyRevenue> weeklyRevenue,
    required String weekSummary,
    required List<double> hourlyRevenue,
    required DashboardDayTotals todayTotals,
    required DashboardDayTotals yesterdayTotals,
    required List<TotalSaleHistoryRow> historyRows,
    required DayUdhaarBreakdown todayUdhaarBreakdown,
    required BrainSelfCheckResult? selfCheck,
    required List<BrainAnomaly> anomalies,
    required List<BrainDueReminder> dueReminders,
    required BrainSmartOrderResult smartOrder,
    required BrainPriceWatchResult priceWatch,
    required DashboardInputs inputs,
    // The search by words (v2.7.137): the sales from the dashboard
    // sales stream — the BrainDayData is built in here, and the
    // stream's list lives in the caller, not in DashboardInputs.
    required List<Sale> allSales,
  }) {
    // Like-for-like: today's Total Sale against yesterday's Total
    // Sale, same formula both days. A quiet yesterday (0) shows a
    // flat 0.0% rather than a misleading surge.
    final deltaPct = yesterdayTotals.totalSale > 0
        ? (todayTotals.totalSale - yesterdayTotals.totalSale) /
            yesterdayTotals.totalSale *
            100
        : 0.0;
    // An empty morning must not read as a collapse: with no bills,
    // no closing, and no sale yet, the vs-yesterday comparison is
    // meaningless, so the hero pill and both Performance cards
    // render neutrally until the first activity lands. The delta
    // math above is untouched — only the display is gated.
    final todayIsEmpty = dayHasNoActivityYet(
      totals: todayTotals,
      billCount: todaysMetrics.transactionCount,
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dateLabel =
        '${_weekday(now.weekday)}, ${now.day} ${_month(now.month)}';

    // The AI brain (Variant A, v2.7.102): every figure in the
    // statement below reads the same unified day model the hero
    // reads — the brain only turns it into words. The true closing
    // balance comes from the Total Sale history row for today (the
    // Daily Cash summary's balance, corrections and movements folded
    // in); the history omits closed-day refunds, the one known gap,
    // so the Daily Cash screen stays authoritative when a refund
    // posted.
    final todayBalance = _historyBalanceForDay(historyRows, today);
    final todayClosing = latestClosingForDay(inputs.closings, today);
    final brain = BrainDayData(
      day: today,
      totals: todayTotals,
      closingCashBalance: todayBalance,
      khata: inputs.khata,
      countedPile: todayClosing?.countedPile,
      selfCheck: selfCheck,
      anomalies: anomalies,
      dueReminders: dueReminders,
      smartOrder: smartOrder,
      priceWatch: priceWatch,
      // The natural-language reports (v2.7.130): the recent days
      // from the Total Sale history rows (the same unified day
      // model as the hero), the 30-day history's start so a
      // last-month question can say when its window ran past the
      // history, and all purchase orders for the vendor figures.
      recentDays: historyRows
          .map((r) => BrainReportDay.fromRow(r))
          .toList(),
      historyStart: today.subtract(const Duration(days: 29)),
      orders: inputs.orders,
      // The search by words (v2.7.137): the sales from the
      // dashboard sales stream and the rest from the dashboard
      // inputs — the records the brain can find. No new stream.
      sales: allSales,
      expenses: inputs.expenses,
      movements: inputs.movements,
      adjustments: inputs.adjustments,
    );
    // The alive brain's shop context (v2.7.110): everything beyond
    // today, from data the dashboard already holds — yesterday's
    // totals and closing, the vendor dues and pending deliveries
    // from all purchase orders — plus the catalog, read once at
    // startup. Nothing here computes a new money figure; the
    // brain only turns these into words. No section is invented:
    // an unloaded stock list stays unloaded, not empty.
    final yesterdayDay = today.subtract(const Duration(days: 1));
    // Yesterday's closing record, read ONLY for its counted pile
    // (v2.7.112): the closing balances come from the history row
    // below, never from this record's takes — its onlineAmount is
    // the day's online take (a flow), not the closing online
    // balance, and feeding it to the brain quoted Dec 7's 2,130
    // take as the closing online when the balance was 11,880.
    final yesterdayClosing = latestClosingForDay(inputs.closings, yesterdayDay);
    final lowStock = _brainProducts == null
        ? (low: const <BrainLowStock>[], out: 0)
        : brainLowStock(_brainProducts!);
    final brainWithShop = brain.copyWith(
      shop: BrainShopContext(
        yesterdayTotals: yesterdayTotals,
        // Both closings from the history row (v2.7.112): the row's
        // two balances come from the SAME Daily Cash summary call,
        // so the brain's yesterday answer can never quote a take
        // as a balance or a balance from different data. The
        // counted pile is passed through for its own sentence —
        // it is never added to either balance.
        yesterdayClosingCash:
            _historyBalanceForDay(historyRows, yesterdayDay),
        yesterdayClosingOnline:
            _historyOnlineBalanceForDay(historyRows, yesterdayDay),
        yesterdayCountedPile: yesterdayClosing?.countedPile,
        vendorDues: brainVendorDues(inputs.orders),
        pendingDeliveries: brainPendingDeliveries(inputs.orders),
        lowStock: lowStock.low,
        outOfStockCount: lowStock.out,
        stockLoaded: _brainProducts != null,
        stockByName: _brainProducts == null
            ? const {}
            : {
                for (final p in _brainProducts!)
                  p.name.trim().toLowerCase(): p.stock,
              },
      ),
    );
    final brainFlagsList = brainFlags(brain);
    final pile = brainPile(brain);

    // v2.7.234 perf: lazy ListView — below-fold sections (chart,
    // statement, brain cards) build only near the viewport instead
    // of every section building on every dashboard rebuild, which
    // was the main scroll/rebuild hang. Same sections, same order;
    // hero/Performance/histogram untouched.
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(vertical: AppTheme.spacingM),
      cacheExtent: 600,
        children: [
          // The morning brief (v2.7.129): the day's first thing —
          // yesterday's close, who owes, what's low, what's due,
          // and any live flags, in plain words. It shows on the
          // first dashboard load of the day, once per day, and the
          // date is recorded when it first appears, so a restart
          // the same morning never shows it twice. The ✕ dismisses
          // it for the day; tapping it opens the Ask sheet on
          // "morning brief". It sits above the watch banner: the
          // summary first, the warnings below it.
          Builder(
            builder: (context) {
              final brief = brainMorningBriefForDay(brainWithShop);
              final showBrief = _morningBriefLoaded &&
                  !_morningBriefDismissed &&
                  morningBriefShouldShow(today, _morningBriefLastShown);
              if (!showBrief) return const SizedBox.shrink();
              if (!_morningBriefRecorded) {
                _morningBriefRecorded = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  unawaited(MorningBriefPrefs.markShown(today));
                });
              }
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingM,
                ),
                child: Column(
                  children: [
                    BrainMorningBriefCard(
                      brief: brief,
                      onDismiss: () {
                        Haptics.fire(Haptics.tap());
                        setState(() => _morningBriefDismissed = true);
                      },
                      onTap: () {
                        Haptics.fire(Haptics.tap());
                        unawaited(showBrainAskSheet(
                          context,
                          initialQuestion: 'morning brief',
                          onAsk: (question) =>
                              _askBrain(question, brainWithShop),
                          onConfirmEntry: _executeEntry,
                          onBillPhoto: _readBillPhoto,
                          onOpenSearchResult: _openSearchResult,
                        ));
                      },
                    ),
                    const SizedBox(height: AppTheme.spacingS),
                  ],
                ),
              );
            },
          ),

          // The alive brain's watch banner (v2.7.110): the first
          // thing the assistant noticed, in plain words, visible
          // without opening anything. Tapping it opens the Ask sheet
          // on that item's question. Nothing here is new UI chrome
          // for its own sake — the banner only appears when there is
          // something to warn about.
          Builder(
            builder: (context) {
              final watchItems = brainWatchItems(brainWithShop);
              if (watchItems.isEmpty) return const SizedBox.shrink();
              final first = watchItems.first;
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.spacingM,
                ),
                child: Column(
                  children: [
                    BrainWatchBanner(
                      item: first,
                      onTap: () {
                        Haptics.fire(Haptics.tap());
                        unawaited(showBrainAskSheet(
                          context,
                          initialQuestion: first.question,
                          onAsk: (question) =>
                              _askBrain(question, brainWithShop),
                          onConfirmEntry: _executeEntry,
                          onBillPhoto: _readBillPhoto,
                          onOpenSearchResult: _openSearchResult,
                        ));
                      },
                    ),
                    const SizedBox(height: AppTheme.spacingS),
                  ],
                ),
              );
            },
          ),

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
                  onTap: () {
                    Haptics.fire(Haptics.tap());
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

          // Hero — animated revenue, long-press opens sale history.
          // Restored in v2.7.102: v2.7.100 removed it and the user
          // rejected that — the dashboard stays as it is, and the
          // statement is added beneath it instead.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 70),
              repeatKey: _refreshCycle,
              child: GraphiteHeroCard(
                revenue: todayTotals.totalSale,
                // Bill count from today's bills; the average is the
                // unified Total Sale spread over those bills (not
                // the recorded-bills-only average), so the footer
                // can never disagree with the hero number on a day
                // with unbilled closing sales. The card rounds the
                // average to whole rupees for display. An empty
                // morning passes a flat 0.0 so the pill reads
                // neutral slate, never a red collapse.
                billCount: todaysMetrics.transactionCount,
                averageBill: todaysMetrics.transactionCount > 0
                    ? todayTotals.totalSale /
                        todaysMetrics.transactionCount
                    : 0,
                deltaPct: todayIsEmpty ? 0.0 : deltaPct,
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
                onShowUdhaar: () => _go(
                  DayUdhaarScreen(
                    day: today,
                    breakdown: todayUdhaarBreakdown,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),

          // Metrics grid — restored in v2.7.102, same reason as the hero.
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
                      '${todaysMetrics.transactionCount} bills',
                      style: GraphiteTheme.deltaUp.copyWith(
                        color: GraphiteTheme.platinum,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Rows size to their content: a fixed grid aspect
                  // ratio clipped the "Tap or hold for detail" hint
                  // off the bottom of the Online/Offline cards.
                  PerformanceGrid(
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
                        delta: todayIsEmpty
                            ? '— vs yesterday'
                            : '${_pct(todayTotals.totalOnline, yesterdayTotals.totalOnline).abs().toStringAsFixed(1)}% vs yesterday',
                        deltaDirection: todayIsEmpty
                            ? DeltaDirection.none
                            : _deltaDirection(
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
                        onLongPress: () => showCashDetailSheet(
                          context,
                          day: today,
                          side: CashDetailSide.online,
                        ),
                        hint: 'Tap or hold for detail',
                      ),
                      GraphiteMetricCard(
                        label: 'Total Offline',
                        value: AppDateUtils.formatCurrency(
                          todayTotals.totalOffline,
                        ),
                        animatedValue: todayTotals.totalOffline,
                        valueFormat: AppDateUtils.formatCurrency,
                        delta: todayIsEmpty
                            ? '— vs yesterday'
                            : '${_pct(todayTotals.totalOffline, yesterdayTotals.totalOffline).abs().toStringAsFixed(1)}% vs yesterday',
                        deltaDirection: todayIsEmpty
                            ? DeltaDirection.none
                            : _deltaDirection(
                                todayTotals.totalOffline,
                                yesterdayTotals.totalOffline,
                              ),
                        icon: CupertinoIcons.doc_text_fill,
                        onTap: () => showCashDetailSheet(
                          context,
                          day: today,
                          side: CashDetailSide.cash,
                        ),
                        onLongPress: () => showCashDetailSheet(
                          context,
                          day: today,
                          side: CashDetailSide.cash,
                        ),
                        hint: 'Tap or hold for detail',
                      ),
                      GraphiteMetricCard(
                        label: 'Total Udhaar',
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

          // Quick work (v2.7.234): plain big buttons for the four
          // daily jobs, so a new user (brother) need not decode the
          // icon pill or hunt through cards. Same screens as dock.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GraphiteTheme.sectionHeader('Quick work'),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _quickWorkButton(
                    icon: CupertinoIcons.cart_fill,
                    title: 'New Bill',
                    subtitle: 'Customer ko bill',
                    onTap: () => _onDockAction(DockAction.checkout),
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: _quickWorkButton(
                    icon: CupertinoIcons.book_fill,
                    title: 'Khata',
                    subtitle: 'Udhaar / wasool',
                    onTap: () => _onDockAction(DockAction.khata),
                  )),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(child: _quickWorkButton(
                    icon: CupertinoIcons.money_dollar_circle_fill,
                    title: 'Kharcha',
                    subtitle: 'Expense likho',
                    onTap: () => _onDockAction(DockAction.expenses),
                  )),
                  const SizedBox(width: 10),
                  Expanded(child: _quickWorkButton(
                    icon: CupertinoIcons.cube_box_fill,
                    title: 'Vendor',
                    subtitle: 'Stock / payment',
                    onTap: () => _onDockAction(DockAction.vendors),
                  )),
                ]),
              ],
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
                dailyRevenue: weeklyRevenue,
                summaryLine: weekSummary,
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
                  _closingCard(todaysMetrics, todayTotals, brain),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingL),

          // Daily Statement (Variant S1, v2.7.104) — the Variant A
          // statement restyled like the Daily Closing card above
          // it: one compact SUMMARY card with the four section
          // totals, long-press (or tap) a line to open that
          // section's full detail below. The detail content is
          // unchanged from Variant A — same figures, same
          // workings, same badges and flags. Nothing above
          // changed: the hero, the Performance grid, the chart
          // and the Daily Closing card are exactly as before.
          // The statement reuses the v2.7.101 brain (Ask bar,
          // flags, workings, pile check) and reads the same day
          // model, so no figure moves.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 380),
              repeatKey: _refreshCycle,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Section label, same as the DAILY CLOSING label above
                  // the Daily Closing card (v2.7.107).
                  GraphiteTheme.sectionHeader('Daily Statement'),
                  const SizedBox(height: 10),
                  // Tap the header to fold the whole statement away
                  // and back (v2.7.103). Folded, only this row
                  // shows; the Ask bar, the four sections, the pile
                  // row and the footer hide — nothing is removed.
                  GestureDetector(
                    onTap: _toggleStatementCollapsed,
                    behavior: HitTestBehavior.opaque,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Daily Statement',
                            style: GraphiteTheme.bodyStrong.copyWith(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        _statementSyncPill(),
                        const SizedBox(width: 8),
                        Icon(
                          _statementCollapsed
                              ? CupertinoIcons.chevron_right
                              : CupertinoIcons.chevron_down,
                          size: 18,
                          color: GraphiteTheme.slate,
                        ),
                      ],
                    ),
                  ),
                  if (!_statementCollapsed) ...[
                    const SizedBox(height: 4),
                    Text(
                      '$dateLabel ${now.year} • Opening '
                      '${AppDateUtils.formatCurrency(todayTotals.accounting.openingCash)}',
                      style: GraphiteTheme.metricLabel,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (!_statementCollapsed) ...[
          const SizedBox(height: AppTheme.spacingM),

          // Ask bar — answers from the whole shop, and writes an
          // entry only after the shopkeeper taps Confirm in the
          // sheet (v2.7.110).
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 410),
              repeatKey: _refreshCycle,
              child: BrainAskBar(
                onTap: () {
                  Haptics.fire(Haptics.tap());
                  unawaited(showBrainAskSheet(
                    context,
                    onAsk: (question) => _askBrain(question, brainWithShop),
                    onConfirmEntry: _executeEntry,
                    onBillPhoto: _readBillPhoto,
                    onOpenSearchResult: _openSearchResult,
                  ));
                },
              ),
            ),
          ),
          const SizedBox(height: AppTheme.spacingM),

          // Daily Statement summary (Variant S1, v2.7.104) — the
          // statement restyled like the Daily Closing card above
          // it: one compact card with the four section totals,
          // long-press (or tap) a line to open that section's full
          // detail below. The detail content is unchanged from
          // Variant A (same figures, same workings, same badges
          // and flags) — only the default view is compact, and
          // nothing is removed.
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: StaggeredEntrance(
              delay: const Duration(milliseconds: 440),
              repeatKey: _refreshCycle,
              child: BrainStatementSummaryCard(
                figures: brainStatementSummaryFigures(brain),
                openSections: _openStatementDetails,
                onToggleSection: _toggleStatementDetail,
              ),
            ),
          ),

          // Detail sub-cards, one per summary line, open only
          // while their line is open. Each is the same full
          // section as before — rows, workings caption under the
          // total, badges, and (for Closing) the flags footer.
          if (_openStatementDetails.contains(0)) ...[
            const SizedBox(height: AppTheme.spacingM),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
              child: StaggeredEntrance(
                delay: const Duration(milliseconds: 470),
                repeatKey: _refreshCycle,
                child: BrainFiguresCard(
                  title: 'Sale',
                  figures: brainStatementSaleFigures(brain),
                  cardWhyTitle: 'About this section',
                  cardWhyBody:
                      'Billed sales plus sales with no bill, from today\'s closing. The total is the same sale the hero card shows above.',
                ),
              ),
            ),
          ],
          if (_openStatementDetails.contains(1)) ...[
            const SizedBox(height: AppTheme.spacingM),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
              child: StaggeredEntrance(
                delay: const Duration(milliseconds: 470),
                repeatKey: _refreshCycle,
                child: BrainFiguresCard(
                  title: 'Cash in',
                  figures: brainStatementCashInFigures(brain),
                  cardWhyTitle: 'About this section',
                  cardWhyBody:
                      'Money into the drawer: billed cash and unbilled cash from the closing count. Same-day wasool is already inside the unbilled figure. Older wasool goes to previous cash (the pile), not today\'s drawer.',
                ),
              ),
            ),
          ],
          if (_openStatementDetails.contains(2)) ...[
            const SizedBox(height: AppTheme.spacingM),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
              child: StaggeredEntrance(
                delay: const Duration(milliseconds: 470),
                repeatKey: _refreshCycle,
                child: BrainFiguresCard(
                  title: 'Cash out',
                  figures: brainStatementCashOutFigures(brain),
                  cardWhyTitle: 'About this section',
                  cardWhyBody:
                      'Money out of the drawer, split by source: today\'s cash counts in the sale, saved cash does not.',
                ),
              ),
            ),
          ],
          if (_openStatementDetails.contains(3)) ...[
            const SizedBox(height: AppTheme.spacingM),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
              child: StaggeredEntrance(
                delay: const Duration(milliseconds: 470),
                repeatKey: _refreshCycle,
                child: BrainFiguresCard(
                  title: 'Closing',
                  figures: brainStatementClosingFigures(brain),
                  footerFlags:
                      brainFlagsList.isEmpty ? null : brainFlagsList,
                  cardWhyTitle: 'About this section',
                  cardWhyBody:
                      'What is left after today: the counted drawer plus the saved pile. The pile is the balance minus the drawer.',
                ),
              ),
            ),
          ],
          if (todayTotals.accounting.hasClosing && pile != null) ...[
            const SizedBox(height: AppTheme.spacingS),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
              child: BrainPileRow(
                pile: pile,
                countedPile: brain.countedPile,
                matchText: brainPileMatchText(brain),
                onCountPile: () => _countPile(brain, todayClosing),
              ),
            ),
          ],
          const SizedBox(height: AppTheme.spacingS),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppTheme.spacingM),
            child: Text(
              todayTotals.accounting.hasClosing
                  ? 'Figures from today\'s closing • Long-press a summary line for its full detail'
                  : 'No closing counted yet — figures are recorded bills only',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                color: GraphiteTheme.slate,
              ),
            ),
          ),
          ],
          const SizedBox(height: AppTheme.spacingL),
          // Bottom clearance for the overlaid dock: the last content
          // must scroll fully clear of the pill. kDashboardDockClearance
          // is the dock's full height since v2.7.82 (it reserves no
          // bottom inset); do not add the device bottom inset here.
          SizedBox(
            height: kDashboardDockClearance,
          ),
        ],
    );
  }

  /// Daily closing card: the latest closing's full drawer picture, on
  /// the same computation as the Daily Cash page (see
  /// FirebaseService.getLatestDailyCashStream). While the closing
  /// loads, the card keeps its net-sales-only shape; with no closing
  /// record at all it says so instead of inventing numbers. The card
  /// uses plain GraphiteTheme.cardDecoration like every other
  /// dashboard card — no special border or glow.
  /// The Daily Closing card, restyled as a SUMMARY card (v2.7.109)
  /// in exactly the Daily Statement's style (v2.7.106): five lines —
  /// Total sale, Cash in, Cash out, Closing cash, Closing online —
  /// and tapping a line opens its full detail below as a sub-card.
  /// The first four lines ARE the statement's summary lines (same
  /// figures, never a second computation); the fifth is the closing
  /// record's carried-forward online balance. The full detail
  /// content is unchanged from the old card — same rows, same
  /// caption, same Copy Note, same CASH/ONLINE sections — only the
  /// default view is compact, and nothing is removed.
  Widget _closingCard(
    DashboardMetrics m,
    DashboardDayTotals totals,
    BrainDayData brain,
  ) {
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
        // ONE primary total: the closing day's unified day model when
        // the stream built one (the same model the hero reads), else
        // the day's recorded sales. No second total: the old NET
        // DAILY SALES vs "Total sale (incl. drawer cash)" pair
        // disagreed with each other and with the hero.
        final cardTotals = closing?.totals;
        final headlineSale = cardTotals?.totalSale ?? netSales;
        // The summary's figures: the statement's four lines plus the
        // closing online balance. The SALE detail reads the same
        // model the headline came from, falling back to today's
        // model when the stream could not build one.
        final summaryFigures = brainClosingSummaryFigures(
          brain,
          headlineSale: headlineSale,
          closingSummary: closing?.summary,
        );
        final saleAccounting =
            cardTotals?.accounting ?? totals.accounting;
        return Container(
          decoration: GraphiteTheme.cardDecoration,
          padding: const EdgeInsets.all(AppTheme.spacingM),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _closingHeader(),
              if (!_closingCollapsed) ...[
                const SizedBox(height: 12),
                _closingActions(),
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
                BrainStatementSummaryCard(
                  figures: summaryFigures,
                  openSections: {
                    for (var i = 0; i < summaryFigures.length; i++)
                      if (_openClosingDetails
                          .contains(_closingLineSection(i)))
                        i,
                  },
                  onToggleSection: _toggleClosingDetail,
                  hintText: 'Tap a line to open its full detail.',
                  aboutBody:
                      'The day in five lines: what you sold, what came in, '
                      'what went out, what is left in the drawer, and what '
                      'is left online. Tap a line to open its full detail '
                      '— every row and its workings — and tap it again to '
                      'close it.',
                ),
                if (_openClosingDetails.contains(0)) ...[
                  const SizedBox(height: 12),
                  _closingSaleDetail(
                    closing: closing,
                    cardTotals: cardTotals,
                    saleAccounting: saleAccounting,
                    headlineSale: headlineSale,
                    totals: totals,
                    metrics: m,
                    loading: loading,
                  ),
                ],
                if (_openClosingDetails.contains(1)) ...[
                  const SizedBox(height: 12),
                  if (closing != null)
                    ClosingCashSection(summary: closing.summary)
                  else
                    _closingDetailNote(
                      loading
                          ? 'Loading the closing…'
                          : 'No closing counted yet — the cash detail '
                              'appears once the day\'s closing is counted.',
                    ),
                ],
                if (_openClosingDetails.contains(2)) ...[
                  const SizedBox(height: 12),
                  if (closing != null)
                    ClosingOnlineSection(summary: closing.summary)
                  else
                    _closingDetailNote(
                      loading
                          ? 'Loading the closing…'
                          : 'No closing counted yet — the online detail '
                              'appears once the day\'s closing is counted.',
                    ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  /// The SALE detail sub-card: the closing card's old rows (Recorded
  /// POS bills, Unbilled cash, Unbilled online, of which Udhaar)
  /// with the headline as the total, the wasool caption and Copy
  /// Note below it. When no closing is recorded yet the no-closing
  /// text and the payment chips show in the footer, exactly as the
  /// old card body showed them.
  Widget _closingSaleDetail({
    required LatestClosingSnapshot? closing,
    required DashboardDayTotals? cardTotals,
    required DayAccounting saleAccounting,
    required double headlineSale,
    required DashboardDayTotals totals,
    required DashboardMetrics metrics,
    required bool loading,
  }) {
    return BrainFiguresCard(
      title: 'Sale',
      figures: brainClosingSaleFigures(saleAccounting, headlineSale),
      cardWhyTitle: 'About this section',
      cardWhyBody:
          'Billed sales plus sales with no bill, from today\'s closing. The total is the same sale the hero card shows above.',
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (closing == null && !loading) ...[
            const Text(
              'No closing recorded yet — add one at the end of the day.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: GraphiteTheme.slate,
              ),
            ),
            const SizedBox(height: 10),
          ],
          ClosingCaption(
            cardTotals == null ? netSalesCaption : totalSaleHeadlineCaption,
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: _copyNoteButton(totals),
          ),
          if (closing == null &&
              metrics.revenueByPaymentMethod.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: metrics.revenueByPaymentMethod.entries.map((e) {
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: GraphiteTheme.cardSurface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: GraphiteTheme.cardBorder),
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
      ),
    );
  }

  /// The placeholder inside a CASH/ONLINE detail that cannot render
  /// yet — no closing counted, so there is no summary to show.
  Widget _closingDetailNote(String text) {
    return Container(
      decoration: GraphiteTheme.cardDecoration,
      padding: const EdgeInsets.all(AppTheme.spacingM),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: GraphiteTheme.slate,
        ),
      ),
    );
  }

  /// The platinum Copy Note pill, extracted from the old headline
  /// row: it now lives in the SALE detail footer.
  Widget _copyNoteButton(DashboardDayTotals totals) {
    return GestureDetector(
      onTap: () {
        Haptics.fire(Haptics.medium());
        _copyDailySummary(totals);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 9,
        ),
        // Solid platinum, never a gradient: the old
        // light-to-dark fade put the dark label text
        // over the dark right end of the pill, washing
        // out the end of "Copy Note". Uniform
        // background, uniform contrast across the
        // whole label.
        decoration: BoxDecoration(
          color: GraphiteTheme.platinumLight,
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
    );
  }

  /// Card header: the title row is the collapse toggle (v2.7.103)
  /// — tap it to fold the card to just this row, tap again to
  /// bring the rest back. The chevron shows the state: down when
  /// open, right when folded. The three action pills live on their
  /// own row below ([_closingActions]) — all three survive at 360px
  /// wide with room to spare, where a single row would clip.
  Widget _closingHeader() {
    return GestureDetector(
      onTap: _toggleClosingCollapsed,
      behavior: HitTestBehavior.opaque,
      child: Row(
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
          Expanded(
            child: Text(
              'Daily Closing',
              style: GraphiteTheme.bodyStrong.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
          Icon(
            _closingCollapsed
                ? CupertinoIcons.chevron_right
                : CupertinoIcons.chevron_down,
            size: 16,
            color: GraphiteTheme.slate,
          ),
        ],
      ),
    );
  }

  /// The three actions as equal-width pills on their own row.
  Widget _closingActions() {
    return Row(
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
    );
  }

  Widget _closingBtn(
    String label,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: () {
        Haptics.fire(Haptics.tap());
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

  /// Bottom-docked action bar: the five icon-only shortcuts (Make Bill /
  /// POS, Quick Entry, Khata, Expenses, Vendors) as a floating pill dock
  /// ([DashboardDock]), always visible, always within thumb reach. It
  /// overlays the scrollable body (see [build]) — never a reserved
  /// strip — and the scroll content carries clearance for it.
  Widget _quickWorkButton({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        unawaited(Haptics.tap());
        onTap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: GraphiteTheme.cardDecoration,
        child: Row(
          children: [
            Icon(icon, size: 22, color: GraphiteTheme.success),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      style: GraphiteTheme.bodyStrong
                          .copyWith(fontSize: 15, fontWeight: FontWeight.w700),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  Text(subtitle,
                      style: GraphiteTheme.metricLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomActionBar() {
    return DashboardDock(onAction: _onDockAction);
  }

  /// Dock taps navigate away from the dashboard; the pill itself keeps
  /// no selected state. The cart keeps its medium haptic from the old
  /// bar; the rest navigate exactly as before.
  void _onDockAction(DockAction action) {
    switch (action) {
      case DockAction.checkout:
        _goCheckoutFromDock();
      case DockAction.quickEntry:
        _go(const QuickEntryScreen());
      case DockAction.khata:
        _go(const CustomersKhataScreen());
      case DockAction.expenses:
        _go(const ExpensesScreen());
      case DockAction.vendors:
        _go(const VendorsScreen());
    }
  }

  Future<void> _goCheckoutFromDock() async {
    Haptics.fire(Haptics.medium());
    if (mounted) _go(const MobileCheckoutScreen());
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
              onTap: () {
                Haptics.fire(Haptics.medium());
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

/// The dashboard's derived figures for one snapshot identity: every
/// number the dashboard content reads, computed together so a
/// memoized bundle can never show a hero from one snapshot and a
/// chart from another.
class _DashboardBundle {
  final DashboardMetrics todaysMetrics;
  final List<DailyRevenue> weeklyRevenue;
  final String weekSummary;
  final ({double yesterday, List<double> hourly}) dayStats;
  final DashboardDayTotals todayTotals;
  final DashboardDayTotals yesterdayTotals;
  final List<TotalSaleHistoryRow> historyRows;
  final DayUdhaarBreakdown todayUdhaarBreakdown;

  /// The brain's self-check verdict for today (v2.7.117), or null
  /// when today has no history row yet.
  final BrainSelfCheckResult? selfCheck;

  /// The brain's anomaly alerts for today (v2.7.126) — anything
  /// off-pattern. Empty when nothing is off-pattern.
  final List<BrainAnomaly> anomalies;

  /// The brain's due reminders for today (v2.7.128) — what is owed
  /// and getting old. Empty when nothing is past due.
  final List<BrainDueReminder> dueReminders;

  /// The brain's smart ordering for today (v2.7.132) — what to
  /// order, from whom, when items run out. Empty when nothing is
  /// running out.
  final BrainSmartOrderResult smartOrder;

  /// The brain's vendor price watch for today (v2.7.135) — which
  /// vendors raised which prices on their latest bills. Empty when
  /// no vendor raised a price.
  final BrainPriceWatchResult priceWatch;

  const _DashboardBundle({
    required this.todaysMetrics,
    required this.weeklyRevenue,
    required this.weekSummary,
    required this.dayStats,
    required this.todayTotals,
    required this.yesterdayTotals,
    required this.historyRows,
    required this.todayUdhaarBreakdown,
    required this.selfCheck,
    required this.anomalies,
    required this.dueReminders,
    required this.smartOrder,
    required this.priceWatch,
  });
}
