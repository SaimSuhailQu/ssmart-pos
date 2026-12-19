import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// Themed surface for detail sheets (v2.7.233).
///
/// The Offline/Online Cash sheets were plain opaque black
/// (screenBase) while the rest of the app carries the chosen ASCII
/// design behind graphite-gradient cards — the owner asked for the
/// same theme in these screens as well. A modal sheet route sits
/// above the app shell's background layer and its barrier dims
/// whatever is behind it, so simply making the sheet translucent
/// would show a dimmed dashboard, not the artwork. This surface
/// recreates the shell stack inside the sheet — screen base, the
/// selected ASCII design, then the shared card gradient — so the
/// sheet reads exactly like a card on the dashboard.
///
/// The pattern-in-cards toggle is respected through
/// [GraphiteTheme.cardGradient]: ON drops the gradient to
/// patternCardAlpha so the artwork flows through the sheet, OFF
/// returns the denser cardAlpha look. [PatternInCardsScope.of]
/// registers this widget so flipping the toggle rebuilds an open
/// sheet at once; the design notifier does the same for a design
/// change. The painter is the existing static/cached
/// [AsciiBackground] (RepaintBoundary'd, bounded grid) and there
/// is no backdrop blur, so scrolling cost is unchanged (.232).
class ThemedSheetSurface extends StatelessWidget {
  final Widget child;

  /// Top corner radius, matching the sheet's own shape.
  final double topRadius;

  const ThemedSheetSurface({
    super.key,
    required this.child,
    this.topRadius = 20,
  });

  @override
  Widget build(BuildContext context) {
    // Rebuild on toggle flip; the value itself is read through
    // GraphiteTheme.effectiveCardAlpha via cardGradient.
    PatternInCardsScope.of(context);
    final radius = BorderRadius.vertical(top: Radius.circular(topRadius));
    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        children: [
          const Positioned.fill(
            child: ColoredBox(color: GraphiteTheme.screenBase),
          ),
          Positioned.fill(
            child: ValueListenableBuilder<AsciiDesignEntry>(
              valueListenable: AsciiBackgroundSettings.design,
              builder: (context, design, _) => design.isOff
                  ? const SizedBox.expand()
                  : AsciiBackground(design: design),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: GraphiteTheme.cardGradient,
                borderRadius: radius,
                border: const Border(
                  top: BorderSide(color: GraphiteTheme.cardBorder),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}
