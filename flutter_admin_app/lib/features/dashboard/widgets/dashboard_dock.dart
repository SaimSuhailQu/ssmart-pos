import 'dart:async' show unawaited;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/frosted_surface.dart';
import 'package:ssmart_pos_admin/core/widgets/haptics.dart';

/// Vertical clearance scrollable content under the dock needs so
/// its last row is never hidden behind the pill: the 48px segments
/// + 12px pill padding + 24px outer padding (10 top + 14 bottom) +
/// 2px pill border = the dock's full height. (The border counts:
/// Container folds a BoxDecoration border into its effective
/// padding, so the pill measures 62px tall, not 60 — the old 78.0
/// value was 2px short of the real dock height.) Since v2.7.82 the
/// dock reserves NO device bottom inset under the pill (SafeArea
/// bottom: false), so the pill's bottom edge rests 14pt above the
/// screen bottom — 1pt above the home indicator's assumed top edge
/// (13pt: the standard iPhone geometry of an 8pt bottom margin +
/// 5pt indicator height; stated as an assumption, the device check
/// is the proof). The earlier flush (v2.7.79, bottom: 0) only
/// removed the 6pt offset; the ~34pt inset the SafeArea added
/// underneath kept the pill high, which is what the user reported
/// as still unfixed, and v2.7.83's 8pt bottom padding let the
/// indicator overlap the pill's bottom-centre background. Callers
/// use this constant alone — do NOT add
/// `MediaQuery.paddingOf(context).bottom` beside it; the dock no
/// longer reserves the inset. Keep in step with the paddings in
/// [_DashboardDockState] and the dock's `Positioned(bottom:)` in
/// the dashboard screen.
const double kDashboardDockClearance = 94.0; // v2.7.234: +8 for dock labels

/// Opacity of the pill's graphite surface. Translucent so the
/// ASCII background design shows through the pill (v2.7.217 user
/// ask); since v2.7.218 it is the shared floating-bar token, so
/// pill, floating buttons and the POS cart bar share one
/// transparency, backdrop-blurred via FrostedSurface.
const double kDashboardDockPillAlpha = GraphiteTheme.floatingAlpha;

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

  /// Short plain label shown under the icon (v2.7.234): icon-only
  /// was complex for a new user; words make the pill self-evident.
  String get label {
    switch (this) {
      case DockAction.checkout:
        return 'Bill';
      case DockAction.quickEntry:
        return 'Entry';
      case DockAction.khata:
        return 'Khata';
      case DockAction.expenses:
        return 'Kharcha';
      case DockAction.vendors:
        return 'Vendor';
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
/// and the capsule reads as floating over the page. Since v2.7.218
/// the capsule is backdrop-blurred (FrostedSurface, shared sigma) —
/// blur is restricted to floating bars like this one, never list
/// cards, so scroll frame cost is unchanged. The bar stays a Scaffold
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
        // v2.7.82: no bottom inset under the pill. The SafeArea
        // used to add the device bottom inset (~34pt on an
        // iPhone 15 Pro) beneath the pill, so even with
        // Positioned(bottom: 0) the pill sat ~42pt above the
        // screen bottom and the flush fix did not rest like
        // YouTube's bar. With bottom: false the pill's bottom
        // edge rests on its 14pt outer padding (v2.7.84) — 1pt
        // above the home indicator's assumed 13pt top edge
        // (8pt margin + 5pt height, standard iPhone geometry;
        // the device check is the proof) — with visible
        // daylight between pill and indicator, no overlap.
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: FrostedSurface(
            borderRadius: BorderRadius.circular(999),
            child: Container(
            key: const ValueKey('dockPill'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              // No drop shadow: the shadow painted a black band
              // around the pill over the page background. The pill
              // floats on its fill + hairline border alone; the
              // wrapper outside it is already transparent. Since
              // v2.7.217 the fill itself is translucent
              // (kDashboardDockPillAlpha) so the ASCII background
              // design shows through the pill; the border steps up
              // to cardBorderHi so the capsule edge stays defined
              // over busy designs and on plain Noir alike.
              color: GraphiteTheme.graphiteCard
                  .withValues(alpha: kDashboardDockPillAlpha),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: GraphiteTheme.cardBorderHi),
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
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: pressed
                    ? GraphiteTheme.platinumLight.withValues(alpha: 0.20)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    action.icon,
                    size: 20,
                    color: GraphiteTheme.platinumLight,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    action.label,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: GraphiteTheme.platinumLight,
                    ),
                    maxLines: 1,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
