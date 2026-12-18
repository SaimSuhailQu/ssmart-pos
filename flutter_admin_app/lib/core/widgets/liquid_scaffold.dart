import 'package:flutter/material.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';

/// A wrapper that applies Apple Liquid Glassmesh radial glow underlays behind screens,
/// giving BackdropFilter and GlassCard elements vivid refraction, specular rim sheen, and true glass depth.
///
/// Set [graphiteAmbience] for the Noir Graphite look: true-black base with
/// platinum auras instead of the default indigo/cyan/emerald mesh.
class LiquidScaffold extends StatelessWidget {
  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? floatingActionButton;
  final Widget? bottomNavigationBar;
  final bool extendBodyBehindAppBar;
  final bool graphiteAmbience;

  const LiquidScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.floatingActionButton,
    this.bottomNavigationBar,
    this.extendBodyBehindAppBar = false,
    this.graphiteAmbience = true,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Transparent: MaterialApp.builder paints the Noir base plus
      // the ASCII wave background (v2.7.212) behind every screen.
      backgroundColor: Colors.transparent,
      appBar: appBar,
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: bottomNavigationBar,
      extendBodyBehindAppBar: extendBodyBehindAppBar,
      body: Stack(
        children: [
          // Background ambient light mesh
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: const BoxDecoration(),
                child: graphiteAmbience
                    ? _graphiteMesh()
                    : _defaultMesh(),
              ),
            ),
          ),
          // Actual Screen Content with Glassmorphic refraction
          Positioned.fill(
            child: body,
          ),
        ],
      ),
    );
  }

  /// Platinum auras on true black — the Noir Graphite ambience.
  Widget _graphiteMesh() {
    return Stack(
      children: [
        // Top-center platinum aura
        Positioned(
          top: -120,
          left: -50,
          right: -50,
          height: 380,
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: GraphiteTheme.auraTop,
                stops: const [0.0, 0.5, 1.0],
              ),
            ),
          ),
        ),
        // Mid-left deep platinum refraction orb
        Positioned(
          top: 260,
          left: -100,
          width: 280,
          height: 280,
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  GraphiteTheme.platinumDeep.withValues(alpha: 0.10),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        // Bottom-right soft platinum glow
        Positioned(
          bottom: -80,
          right: -80,
          width: 340,
          height: 340,
          child: Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: GraphiteTheme.auraBottom,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// v2.7.217: one theme throughout — the old indigo/cyan/emerald
  /// mesh is gone; every screen gets the graphite ambience.
  Widget _defaultMesh() => _graphiteMesh();
}
