import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Two-column grid whose rows size to their content.
///
/// Replaces a fixed-[childAspectRatio] grid for the dashboard
/// PERFORMANCE cards: at aspect 1.22 a 393pt phone gave each card
/// ~144px of height while a card carrying the "Tap or hold for
/// detail" hint needs ~155px, so the hint row was clipped half off
/// the bottom edge. Fixed ratios can never fit at every width — a
/// narrower phone makes every cell shorter — so each row here is a
/// [Row] stretched to its tallest child, and every card keeps its
/// full content at any screen width. An odd trailing child takes
/// the left half of its row.
class PerformanceGrid extends StatelessWidget {
  final List<Widget> children;

  /// Gap between cards, horizontally and vertically.
  final double spacing;

  const PerformanceGrid({
    super.key,
    required this.children,
    this.spacing = 10,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += 2) {
      final pair = children.sublist(i, math.min(i + 2, children.length));
      // IntrinsicHeight bounds the row's height to its tallest
      // child: a stretched Row inside a scroll view gets unbounded
      // height constraints, which crashes layout. The intrinsic
      // pass gives the row a finite height, so both cards stretch
      // to the taller one and no content can clip.
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: pair[0]),
              SizedBox(width: spacing),
              if (pair.length == 2)
                Expanded(child: pair[1])
              else
                const Expanded(child: SizedBox()),
            ],
          ),
        ),
      );
      if (i + 2 < children.length) rows.add(SizedBox(height: spacing));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }
}
