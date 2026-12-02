/// Pure geometry for the Option D dashboard header title slide. No Flutter,
/// no storage, no Firebase — unit-tested without any of those.
///
/// The title block (SS logo + "SS MART" + chevron + Online row) is a fixed
/// 139px wide: 34 logo + 8 gap + ~73 "SS MART" + 4 gap + 14 chevron + 6
/// sacrificial spacer (the same arithmetic the v2.7.9 fixed-width actions
/// area was built on). The trailing actions area is a fixed 200px (5 x 40px
/// icon slots). The title block slides between two positions, driven by the
/// header expansion animation:
///
/// * collapsed ([slide] = 0): centred in the full header width;
/// * expanded ([slide] = 1): at the left edge, 16px in — its exact
///   position before Option D.
///
/// While collapsed, the centred block overlaps the (invisible, tap-dead)
/// actions area by design; the icons fade in only as the block clears them.
/// At the expanded end the gap between the title block and the actions area
/// is [expandedGap]; it stays positive down to a 360px-wide bar, so the
/// title is never squeezed — the v2.7.9 toggle-back corruption class.
class HeaderTitleGeometry {
  /// Fixed width of the title block (logo + text + chevron + spacer).
  static const double titleWidth = 139.0;

  /// Fixed width of the trailing actions area (5 x 40px icon slots).
  static const double actionsWidth = 200.0;

  /// Left-edge inset of the title block when expanded.
  static const double edgeInset = 16.0;

  /// Left edge of the title block for a header [barWidth] wide and an
  /// expansion [slide] in 0.0 (collapsed, centred) .. 1.0 (expanded, left).
  /// Values outside 0..1 are clamped, so a retargeted animation can never
  /// push the block off the bar.
  static double titleLeft({
    required double barWidth,
    required double slide,
  }) {
    final s = slide.clamp(0.0, 1.0);
    final centred = (barWidth - titleWidth) / 2;
    return centred + (edgeInset - centred) * s;
  }

  /// Right edge of the title block at the expanded end.
  static double get expandedTitleRight => edgeInset + titleWidth;

  /// Gap between the title block and the actions area at the expanded end.
  /// Positive means the two never touch; zero or negative would squeeze
  /// the title (the v2.7.9 failure mode).
  static double expandedGap(double barWidth) =>
      barWidth - expandedTitleRight - actionsWidth;

  /// True when the expanded layout fits [barWidth] without squeezing.
  static bool fitsExpanded(double barWidth) => expandedGap(barWidth) >= 0;
}
