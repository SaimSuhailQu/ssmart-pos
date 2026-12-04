import 'dart:async' show unawaited;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';

/// The five dashboard dock destinations, in dock order.
///
/// The dock navigates AWAY from the dashboard, so no action is ever a
/// "current tab": this enum only names which icon was tapped. There is
/// deliberately no selected state — the lighter pill is press feedback
/// only (see [_DashboardDockState]).
enum DockAction {
  checkout,
  quickEntry,
  khata,
  expenses,
  vendors,
}

/// Tooltip + glyph for each dock action. Glyphs are uniform platinum,
/// as in the approved floating-pill mockup (the tile-era per-action
/// glyph colors were dropped with the tiles).
extension DockActionDetails on DockAction {
  String get tooltip {
    switch (this) {
      case DockAction.checkout:
        return 'Make Bill / POS';
      case DockAction.quickEntry:
        return 'Quick Entry';
      case DockAction.khata:
        return 'Khata / Udhaar';
      case DockAction.expenses:
        return 'Expenses Ledger';
      case DockAction.vendors:
        return 'Vendors / Stock';
    }
  }

  IconData get icon {
    switch (this) {
      case DockAction.checkout:
        return CupertinoIcons.cart_fill;
      case DockAction.quickEntry:
        return CupertinoIcons.bolt_fill;
      case DockAction.khata:
        return CupertinoIcons.book_fill;
      case DockAction.expenses:
        return CupertinoIcons.money_dollar_circle_fill;
      case DockAction.vendors:
        return CupertinoIcons.cube_box_fill;
    }
  }
}

/// The dashboard's bottom action bar as a floating pill dock.
///
/// The pill floats: the outer container is transparent with horizontal
/// margins, so screen background shows on the left, right, and bottom
/// and the capsule reads as floating over the page. No live blur —
/// BackdropFilter stays out of the dock (it was removed from the cards
/// for the same frame-cost reason). The bar stays a Scaffold
/// `bottomNavigationBar`, so it is in layout flow and page content
/// above it can never hide behind the pill.
///
/// Collapse behaviour is unchanged from the old full-width bar:
/// tapping the grip strip slides the pill up out of it (250 ms
/// ease-out, driven by [animation]) and back down into it; the grip
/// strip stays visible under the expanded dock so collapsing stays
/// discoverable, and the dock ignores taps while collapsed.
class DashboardDock extends StatefulWidget {
  /// Collapse/expand animation, owned by the dashboard screen.
  final Animation<double> animation;

  /// Whether the dock is expanded (drives tap-ignoring + grip label).
  final bool expanded;

  /// Grip-strip tap: toggles the dock.
  final VoidCallback onToggle;

  /// Icon tap: the dashboard maps the action to its screen.
  final ValueChanged<DockAction> onAction;

  const DashboardDock({
    super.key,
    required this.animation,
    required this.expanded,
    required this.onToggle,
    required this.onAction,
  });

  @override
  State<DashboardDock> createState() => _DashboardDockState();
}

class _DashboardDockState extends State<DashboardDock> {
  /// Index of the segment currently pressed, or -1. Drives the
  /// lighter-pill press highlight only; it clears on release.
  int _pressedIndex = -1;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizeTransition(
              sizeFactor: widget.animation,
              // Collapse toward the bottom: the dock sinks into the strip.
              axisAlignment: 1.0,
              child: FadeTransition(
                opacity: widget.animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.35),
                    end: Offset.zero,
                  ).animate(widget.animation),
                  child: IgnorePointer(
                    ignoring: !widget.expanded,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                      child: Container(
                        key: const ValueKey('dockPill'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: GraphiteTheme.graphiteCard,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: GraphiteTheme.cardBorder,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x80000000),
                              blurRadius: 24,
                              offset: Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            for (var i = 0;
                                i < DockAction.values.length;
                                i++)
                              Expanded(child: _dockSegment(i)),
                          ],
                        ),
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

  /// One pill segment: icon only, no label. While the finger is down
  /// the segment fills with a lighter pill (a platinum wash from the
  /// existing theme, no new hue) and squashes slightly; on release the
  /// highlight clears as navigation starts.
  ///
  /// The two jobs are split across two proven pieces, because each
  /// half failed on its own in the automated tests: press state comes
  /// from a raw [Listener] — a [GestureDetector]'s `onTapDown` does not
  /// fire for a held pointer in the test harness — and the tap comes
  /// from a plain [GestureDetector] whose handler fires the haptic
  /// unawaited — the shared [Pressable] wrapper awaits the haptic
  /// tick before firing, an await that never resolves in tests and
  /// could stall a real tap too.
  Widget _dockSegment(int index) {
    final action = DockAction.values[index];
    final pressed = _pressedIndex == index;
    return Tooltip(
      message: action.tooltip,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => setState(() => _pressedIndex = index),
        onPointerUp: (_) => setState(() => _pressedIndex = -1),
        onPointerCancel: (_) => setState(() => _pressedIndex = -1),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            unawaited(Haptics.tap());
            widget.onAction(action);
          },
          child: AnimatedScale(
            scale: pressed ? 0.96 : 1.0,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              key: ValueKey('dockSegment-$index'),
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
              height: 48,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: pressed
                    ? GraphiteTheme.platinumLight.withValues(alpha: 0.20)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Icon(
                action.icon,
                size: 22,
                color: GraphiteTheme.platinumLight,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Slim 38px grip strip: the always-visible trigger for the dock.
  /// The grip bar, chevron, and label name the action in both states.
  Widget _buildGripStrip() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onToggle,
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
              turns: widget.expanded ? 0.5 : 0.0,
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
              widget.expanded ? 'TAP TO COLLAPSE' : 'TAP TO EXPAND',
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
}
