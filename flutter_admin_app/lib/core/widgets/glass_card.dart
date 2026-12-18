import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// quickLiquid material density levels based on Apple Liquid Glass design specifications
enum LiquidMaterial {
  /// Low blur (8px), strong refraction, ideal for floating controls and chips
  clear,
  /// Light frost (12px), ideal for toolbars, filters, and small cards
  thin,
  /// Balanced frost (18px blur, 160% saturation boost), ideal for main cards & panels
  regular,
  /// Dense frost (28px blur), high contrast for modals, sheets, and overlays
  thick,
}

/// Apple Liquid Glass-style container conforming to `quickLiquid` specifications.
///
/// NOTE (perf): this used to wrap content in a live BackdropFilter blur. On
/// Android that forces a GPU blur pass on every frame while scrolling, and on
/// the Noir Graphite theme the backdrop is near-black anyway, so the blur was
/// visually negligible. The blur is gone; the specular border, gradient and
/// press animations keep the glass look without the per-frame cost.
/// - Directional specular edge highlight (-35° angle / top-left to bottom-right sheen)
/// - Liquid Sheen flash & spring scale animation on tap
/// - Inner bezel sheen and ambient refraction simulation
/// - Multi-layer backdrop blur with configurable material presets
class GlassCard extends StatefulWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double borderRadius;
  final Color? backgroundColor;
  final Color? borderColor;
  final double borderWidth;
  final Gradient? gradient;
  final VoidCallback? onTap;
  final bool enableGlow;
  final Color? glowColor;
  final LiquidMaterial material;

  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.borderRadius = AppTheme.radiusM,
    this.backgroundColor,
    this.borderColor,
    this.borderWidth = 1.0,
    this.gradient,
    this.onTap,
    this.enableGlow = false,
    this.glowColor,
    this.material = LiquidMaterial.regular,
  });

  @override
  State<GlassCard> createState() => _GlassCardState();
}

class _GlassCardState extends State<GlassCard> with SingleTickerProviderStateMixin {
  late AnimationController _pressController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _flashAnimation;
  late Animation<double> _borderGlowAnimation;

  @override
  void initState() {
    super.initState();
    _pressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 120),
      reverseDuration: const Duration(milliseconds: 320),
    );

    // Spring scale down & rebound
    _scaleAnimation = Tween<double>(begin: 1.0, end: 0.95).animate(
      CurvedAnimation(
        parent: _pressController,
        curve: Curves.easeInOutCubic,
        reverseCurve: Curves.elasticOut,
      ),
    );

    // Liquid flash / shine ripple across surface
    _flashAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _pressController,
        curve: Curves.easeOutQuad,
      ),
    );

    // Dynamic border highlight glow flare on press
    _borderGlowAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _pressController,
        curve: Curves.easeOut,
      ),
    );
  }

  @override
  void dispose() {
    _pressController.dispose();
    super.dispose();
  }

  /// v2.7.218: every material resolves to the shared surface
  /// system — hero gradient stops at the token alpha for its tier
  /// (card / modal / input), so POS cards, dashboard cards and
  /// sheets share gradient and transparency exactly. Flat fills
  /// (70% regular, white washes) are gone.
  Gradient _resolveSurfaceGradient() {
    switch (widget.material) {
      case LiquidMaterial.clear:
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            GraphiteTheme.graphiteCard
                .withValues(alpha: GraphiteTheme.inputAlpha),
            GraphiteTheme.graphiteCardEnd
                .withValues(alpha: GraphiteTheme.inputAlpha),
          ],
        );
      case LiquidMaterial.thin:
      case LiquidMaterial.regular:
        return GraphiteTheme.cardGradient;
      case LiquidMaterial.thick:
        return GraphiteTheme.modalGradient;
    }
  }

  @override
  Widget build(BuildContext context) {
    final glow = widget.glowColor ?? AppTheme.primaryCyan;

    // Pattern-in-cards toggle: rebuild with the new card alpha
    // the moment it flips, wherever this card sits (POS, login,
    // sheets). Thick/modal material keeps modalAlpha either way.
    return ValueListenableBuilder<bool>(
      valueListenable: AsciiBackgroundSettings.patternInCards,
      builder: (context, _, __) {
        final surfaceGradient = _resolveSurfaceGradient();
        return AnimatedBuilder(
      animation: _pressController,
      builder: (context, child) {
        final flashOpacity = _flashAnimation.value;
        final borderGlow = _borderGlowAnimation.value;

        // Directional specular gradient with dynamic flare when pressed
        final specularGradient = LinearGradient(
          begin: Alignment(-0.8 - (0.3 * borderGlow), -1.0),
          end: const Alignment(0.8, 1.0),
          colors: [
            Colors.white.withValues(
              alpha: (widget.material == LiquidMaterial.thick ? 0.45 : 0.3) + (0.45 * borderGlow),
            ),
            Colors.white.withValues(alpha: 0.12 + (0.2 * borderGlow)),
            Colors.white.withValues(alpha: 0.03),
            Colors.black.withValues(alpha: 0.35),
          ],
          stops: const [0.0, 0.35, 0.7, 1.0],
        );

        // Inner liquid glass content
        Widget content = Container(
          padding: widget.padding ?? const EdgeInsets.all(AppTheme.spacingM),
          decoration: BoxDecoration(
            color: widget.backgroundColor,
            gradient: widget.gradient ??
                (widget.backgroundColor == null ? surfaceGradient : null),
            borderRadius: BorderRadius.circular(widget.borderRadius),
            boxShadow: widget.enableGlow
                ? [
                    BoxShadow(
                      color: glow.withValues(alpha: 0.25 + (0.3 * borderGlow)),
                      blurRadius: 20 + (10 * borderGlow),
                      spreadRadius: 1 + (2 * borderGlow),
                      offset: const Offset(0, 4),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.4),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : [
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.15 * borderGlow),
                      blurRadius: 16 * borderGlow,
                      spreadRadius: 1 * borderGlow,
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
          ),
          child: Stack(
            children: [
              widget.child,
              // Liquid glass click flash sheen wave
              if (widget.onTap != null && flashOpacity > 0.01)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(widget.borderRadius),
                        gradient: RadialGradient(
                          center: Alignment.center,
                          radius: 1.2,
                          colors: [
                            Colors.white.withValues(alpha: 0.25 * flashOpacity),
                            Colors.white.withValues(alpha: 0.08 * flashOpacity),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );

        // Filter + Specular Bevel Border Frame
        Widget glassBezel = Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: specularGradient,
          ),
          padding: EdgeInsets.all(widget.borderWidth),
          // No BackdropFilter here on purpose: a live blur re-renders every
          // frame while scrolling (the classic Android jank source), and over
          // a true-black backdrop it adds nothing visible. The translucent
          // surface + specular border carry the glass look on their own.
          child: ClipRRect(
            borderRadius: BorderRadius.circular(
              (widget.borderRadius - widget.borderWidth).clamp(0.0, double.infinity),
            ),
            child: content,
          ),
        );

        // If interactive, apply spring physics gesture detectors
        if (widget.onTap != null) {
          glassBezel = GestureDetector(
            onTapDown: (_) => _pressController.forward(),
            onTapUp: (_) {
              _pressController.reverse();
              HapticFeedback.lightImpact();
              widget.onTap!();
            },
            onTapCancel: () => _pressController.reverse(),
            behavior: HitTestBehavior.opaque,
            child: Transform.scale(
              scale: _scaleAnimation.value,
              child: glassBezel,
            ),
          );
        }

        if (widget.margin != null) {
          return Padding(
            padding: widget.margin!,
            child: glassBezel,
          );
        }

        return glassBezel;
        },
        );
      },
    );
  }
}
