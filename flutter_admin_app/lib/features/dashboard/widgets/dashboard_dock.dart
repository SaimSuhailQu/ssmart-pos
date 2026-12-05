import 'dart:async' show unawaited;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';

/// Vertical clearance scrollable content under the dock needs so
/// its last row is never hidden behind the pill: the 48px segments
/// + 12px pill padding + 18px outer padding, with the dock flush
/// at the screen bottom (v2.7.79 — flush, resting just above the
/// home indicator like YouTube's bar, per the user's direct
/// instruction; the 6pt offset of v2.7.76 did not rest like it).
/// The dock's own SafeArea adds the device bottom inset on top of
/// this; callers add `MediaQuery.paddingOf(context).bottom` beside
/// it. Keep in step with the paddings in [_DashboardDockState] and
/// the dock's `Positioned(bottom:)` in the dashboard screen.
const double kDashboardDockClearance = 78.0;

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
/// The pill is ALWAYS visible: there is no collapse/show-hide
/// mechanism (the grip strip and its animation were removed in
/// v2.7.41 — the user's rule is that the floating pill shows all the
/// time). It renders tappable in every dashboard state.
class DashboardDock extends StatefulWidget {
  /// Icon tap: the dashboard maps the action to its screen.
  final ValueChanged<DockAction> onAction;

  const DashboardDock({super.key, required this.onAction});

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
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Container(
            key: const ValueKey('dockPill'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              // No drop shadow: the shadow painted a black band
              // around the pill over the page background. The pill
              // floats on its fill + hairline border alone; the
              // wrapper outside it is already transparent.
              color: GraphiteTheme.graphiteCard,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: GraphiteTheme.cardBorder),
            ),
            child: Row(
              children: [
                for (var i = 0; i < DockAction.values.length; i++)
                  Expanded(child: _dockSegment(i)),
              ],
            ),
          ),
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
}
