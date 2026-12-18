import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// Backdrop blur for floating bars (v2.7.218): bottom pill,
/// floating Add/Log/New buttons, POS cart bar.
///
/// The user compared screens on video: the ASCII background showed
/// sharp through the translucent pill while cards carried a
/// gradient — blur and transparency were uneven app-wide. Blur is
/// deliberately restricted to these small, fixed-position bars:
/// cards inside scrolling lists never blur, because a live
/// BackdropFilter re-renders every scroll frame (the jank class
/// removed from GlassCard, .209 performance). Each frosted bar is
/// RepaintBoundary'd so scrolling content underneath does not
/// repaint the bar's own layer; the blur samples the backdrop at
/// the shared [GraphiteTheme.frostBlurSigma].
class FrostedSurface extends StatelessWidget {
  final Widget child;

  /// Corner radius the blur is clipped to. Match the child's own
  /// decoration radius so corners never show unblurred wedges.
  final BorderRadius borderRadius;

  const FrostedSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: GraphiteTheme.frostBlurSigma,
            sigmaY: GraphiteTheme.frostBlurSigma,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The one floating Add/Log/New button (v2.7.218): frosted blur +
/// shared floatingAlpha decoration + platinum glyph/label. Every
/// screen's floating action uses this, so transparency and blur
/// match the bottom pill exactly.
class FloatingActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const FloatingActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FrostedSurface(
      child: Container(
        decoration: GraphiteTheme.floatingButtonDecoration,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: GraphiteTheme.platinum, size: 20),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: GraphiteTheme.floatingButtonText
                        .copyWith(fontSize: 14),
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
