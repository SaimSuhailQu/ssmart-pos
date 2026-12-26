import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/utils/date_utils.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';
import 'package:ssmart_pos_admin/core/widgets/pressable.dart';
import 'package:ssmart_pos_admin/core/widgets/sparkline.dart';

/// The signature Noir Graphite hero: today's Total Sale in big bold
/// grotesque-sans (Inter ExtraBold — the professional Arial-style numeral),
/// counting up on appearance, with a delta pill and an intraday sparkline.
/// The hero shows ONE number (v2.7.30): Total Sale — the closing sale
/// plus expenses and vendor payments; sale-linked udhaar is part of
/// the closing sale and is shown as an "of which" line, never added
/// (v2.7.35 — adding it counted credit sales twice). The [breakdown]
/// line spells out the three addends under the numeral, always, with
/// the [ofWhichUdhaar] line directly under it.
///
/// Structure: eyebrow badge → numeral → breakdown → of-which → delta
/// pill → sparkline → metric trio (bills / avg bill / date) → long-press hint.
/// The footer average is the unified Total Sale over the bill count
/// (computed by the caller) and is displayed rounded to whole rupees
/// as "avg bill Rs. X"; the footer shrinks its text rather than
/// ellipsizing, so the average can never clip mid-number.
/// Long-press opens the Total Sale history (haptic + callback); the
/// closing summary is still copied from the Daily Closing card's
/// Copy Note button.
class GraphiteHeroCard extends StatefulWidget {
  final double revenue;
  final int billCount;
  final double averageBill;
  final double deltaPct; // vs yesterday, e.g. 12.4
  final String dateLabel;
  final List<double> hourlyRevenue; // intraday buckets for the sparkline
  final double yesterdayRevenue; // for the calm no-sales-day line
  final VoidCallback onShowHistory;

  /// The Total Sale addends, e.g. "Closing 17,100 + Expenses 2,500 +
  /// Vendor 2,900". Shown under the numeral.
  final String breakdown;

  /// Second line under [breakdown], e.g. "of which Udhaar 3,800 on
  /// credit". Shown under the numeral in the same style. Tapping it
  /// opens the day-udhaar verification list ([onShowUdhaar]) — the
  /// line is the figure's own audit trail.
  final String ofWhichUdhaar;

  /// Opens the day-udhaar verification list for the hero's day. Null
  /// when the caller cannot build the list: the line then stays
  /// display-only.
  final VoidCallback? onShowUdhaar;

  const GraphiteHeroCard({
    super.key,
    required this.revenue,
    required this.billCount,
    required this.averageBill,
    required this.deltaPct,
    required this.dateLabel,
    this.hourlyRevenue = const [],
    this.yesterdayRevenue = 0,
    required this.onShowHistory,
    this.breakdown = '',
    this.ofWhichUdhaar = '',
    this.onShowUdhaar,
  });

  @override
  State<GraphiteHeroCard> createState() => _GraphiteHeroCardState();
}

class _GraphiteHeroCardState extends State<GraphiteHeroCard>
    with SingleTickerProviderStateMixin {
  double _from = 0;
  double _to = 0;
  late final AnimationController _shimmer;

  @override
  void initState() {
    super.initState();
    // Count up shortly after first frame so the entrance feels alive.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _to = widget.revenue);
    });
    // v2.7.234 perf: sheen sweeps once on appearance (and again when
    // revenue changes) instead of repainting forever — a perpetual
    // repeat kept the GPU busy on every dashboard frame.
    _shimmer = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..forward();
  }

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(GraphiteHeroCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.revenue != oldWidget.revenue) {
      _shimmer.forward(from: 0);
      setState(() {
        _from = _to;
        _to = widget.revenue;
      });
    }
  }

  /// Semantic numeral color: money-in is green, an empty day stays platinum.
  Color _heroNumberColor() => widget.revenue > 0
      ? GraphiteTheme.success
      : GraphiteTheme.platinumLight;

  @override
  Widget build(BuildContext context) {
    final d = widget.deltaPct;
    final DeltaDirection dir = d > 0
        ? DeltaDirection.up
        : d < 0
            ? DeltaDirection.down
            : DeltaDirection.flat;
    final sparkColor =
        widget.revenue > 0 ? GraphiteTheme.success : GraphiteTheme.slateDim;
    return Pressable(
      haptic: false,
      onLongPress: () {
        Haptics.fire(Haptics.medium());
        widget.onShowHistory();
      },
      child: Container(
        decoration: GraphiteTheme.platinumCardDecoration,
        child: Stack(
          children: [
            // Ambient platinum glow, top-right
            Positioned(
              top: -80,
              right: -60,
              child: Container(
                width: 220,
                height: 220,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      GraphiteTheme.platinum.withValues(alpha: 0.10),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            // Faint counter-glow, bottom-left (depth)
            Positioned(
              bottom: -90,
              left: -70,
              child: Container(
                width: 190,
                height: 190,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      GraphiteTheme.platinum.withValues(alpha: 0.05),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            // Animated sheen sweeping across the numeral zone
            Positioned.fill(
              // RepaintBoundary (v2.7.231): the perpetual sheen must
              // not dirty the whole dashboard layer every frame.
              child: RepaintBoundary(
                child: AnimatedBuilder(
                animation: _shimmer,
                builder: (context, _) {
                  final t = _shimmer.value;
                  return Align(
                    alignment: Alignment(-2.2 + t * 4.4, -0.6),
                    child: Transform.rotate(
                      angle: 0.35,
                      child: Container(
                        width: 90,
                        height: 300,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.transparent,
                              GraphiteTheme.platinum.withValues(alpha: 0.05),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
                ),
              ),
            ),
            // Top hairline highlight
            Positioned(
              top: 0,
              left: 40,
              right: 40,
              child: Container(
                height: 1,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.transparent,
                      GraphiteTheme.platinum.withValues(alpha: 0.45),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Eyebrow badge
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: GraphiteTheme.platinumFaint,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: GraphiteTheme.cardBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          CupertinoIcons.lock_shield_fill,
                          size: 12,
                          color: GraphiteTheme.slate,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'TOTAL SALE',
                          style: GraphiteTheme.eyebrow.copyWith(
                            letterSpacing: 2.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Animated counting numeral — bold grotesque sans.
                  // FittedBox guards against overflow on large amounts.
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: _from, end: _to),
                    duration: const Duration(milliseconds: 1100),
                    curve: Curves.easeOutCubic,
                    builder: (context, value, _) {
                      return FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: RichText(
                          text: TextSpan(
                            style: GraphiteTheme.heroAmount,
                            children: [
                              TextSpan(
                                text: 'Rs.  ',
                                style: GraphiteTheme.heroCurrency.copyWith(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.5,
                                ),
                              ),
                              TextSpan(
                                text: AppDateUtils.formatAmount(value),
                                style: GraphiteTheme.heroAmount.copyWith(
                                  color: _heroNumberColor(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 10),
                  // The three addends behind the Total Sale, always
                  // shown so the big number can be checked at a glance.
                  if (widget.breakdown.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        widget.breakdown,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: GraphiteTheme.slate,
                        ),
                      ),
                    ),
                  // The credit part of the recorded bills, always shown
                  // in the same style so the relationship is visible:
                  // udhaar is inside the bills, never added to the total.
                  // Tapping it opens the day-udhaar verification list.
                  if (widget.ofWhichUdhaar.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: GestureDetector(
                        onTap: widget.onShowUdhaar == null
                            ? null
                            : () {
                                Haptics.fire(Haptics.tap());
                                widget.onShowUdhaar!();
                              },
                        child: Text(
                          widget.ofWhichUdhaar,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: GraphiteTheme.slate,
                          ),
                        ),
                      ),
                    ),
                  // No sales yet: a calm line instead of a red -100%
                  // delta pill. A quiet day is not a bad day.
                  if (widget.revenue == 0)
                    _emptyDayLine()
                  else
                    _deltaPill(dir),
                  const SizedBox(height: 12),
                  // Intraday sparkline.
                  Sparkline(
                    values: widget.hourlyRevenue,
                    lineColor: sparkColor,
                    height: 52,
                  ),
                  const SizedBox(height: 12),
                  Container(
                    height: 1,
                    decoration: GraphiteTheme.platinumDivider,
                  ),
                  const SizedBox(height: 12),
                  // Footer: bills count, average bill, date. The
                  // money metas shrink (FittedBox scale-down) instead
                  // of ellipsizing, so "avg bill Rs. X" is always
                  // shown whole; the average is rounded to whole
                  // rupees here, the display contract for this label.
                  Row(
                    children: [
                      Flexible(
                        flex: 2,
                        child: _meta('${widget.billCount}', 'bills'),
                      ),
                      _metaDivider(),
                      Flexible(
                        flex: 4,
                        child: _meta(
                          'avg bill',
                          'Rs. ${AppDateUtils.formatAmount((widget.averageBill.isFinite ? widget.averageBill.round() : 0).toDouble())}',
                        ),
                      ),
                      _metaDivider(),
                      Flexible(
                        flex: 3,
                        child: Text(
                          widget.dateLabel,
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: GraphiteTheme.slate,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(
                        CupertinoIcons.hand_draw,
                        size: 11,
                        color: GraphiteTheme.slateDim,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          'Long-press for sale history',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.labelSmall.copyWith(
                            fontSize: 10,
                            color: GraphiteTheme.slateDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyDayLine() {
    final text = widget.yesterdayRevenue > 0
        ? 'No sales yet today · ${AppDateUtils.formatCurrency(widget.yesterdayRevenue)} yesterday'
        : 'No sales yet today';
    return Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: GraphiteTheme.slate,
      ),
    );
  }

  Widget _deltaPill(DeltaDirection dir) {
    final Color color = switch (dir) {
      DeltaDirection.up => GraphiteTheme.success,
      DeltaDirection.down => GraphiteTheme.danger,
      DeltaDirection.flat || DeltaDirection.none => GraphiteTheme.slateDim,
    };
    final String glyph = switch (dir) {
      DeltaDirection.up => '▲',
      DeltaDirection.down => '▼',
      DeltaDirection.flat || DeltaDirection.none => '•',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            glyph,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '${widget.deltaPct.abs().toStringAsFixed(1)}% vs yesterday',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// One footer meta ("13 bills", "avg bill Rs. 12,900"). Never
  /// ellipsizes: the text scales down to fit its Flexible slot, so
  /// the full label — the average bill amount in particular — is
  /// always readable in full, however long the amount is.
  Widget _meta(String bold, String rest) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: RichText(
        maxLines: 1,
        softWrap: false,
        text: TextSpan(
          children: [
            TextSpan(
              text: '$bold ',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                color: GraphiteTheme.ink,
              ),
            ),
            TextSpan(
              text: rest,
              style: const TextStyle(
                fontSize: 11.5,
                color: GraphiteTheme.slate,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _metaDivider() {
    return Container(
      width: 1,
      height: 12,
      color: GraphiteTheme.platinum.withValues(alpha: 0.14),
      margin: const EdgeInsets.symmetric(horizontal: 12),
    );
  }
}
