/// Pure geometry for the Option J dashboard header (v2.7.18). No Flutter,
/// no storage, no Firebase — unit-tested without any of those.
///
/// The header is ONE row using the full bar width (mockup centered-j.png):
///
/// * left edge: the title block (SS logo + "SS MART" + chevron +
///   sacrificial spacer), pinned at [edgeInset] — it never moves. There
///   is no centred slide anymore (Option D is superseded);
/// * right edge: a fixed [actionsWidth] trailing slot holding EITHER the
///   status cluster (collapsed: Online / Synced / Drive) OR the five
///   action icons (expanded). The two swap with a fade; the layout
///   widths never change with the animation.
///
/// The title block is a fixed 139px wide: 34 logo + 8 gap + ~73 "SS MART"
/// + 4 gap + 14 chevron + 6 sacrificial spacer (the same arithmetic the
/// v2.7.9 fixed-width actions area was built on). The trailing slot is a
/// fixed 200px (5 x 40px icon slots, and the cluster's budget). The gap
/// between the title block and the trailing slot is [expandedGap]; it
/// stays positive down to a 360px-wide bar, so the title is never
/// squeezed — the v2.7.9 toggle-back corruption class.
class HeaderTitleGeometry {
  /// Fixed width of the title block (logo + text + chevron + spacer).
  static const double titleWidth = 139.0;

  /// Fixed width of the trailing slot (5 x 40px icon slots).
  static const double actionsWidth = 200.0;

  /// Left-edge inset of the title block.
  static const double edgeInset = 16.0;

  /// Left edge of the title block: pinned at the edge inset on every
  /// bar width. Under Option J the title never slides.
  static double get titleLeft => edgeInset;

  /// Right edge of the title block.
  static double get expandedTitleRight => edgeInset + titleWidth;

  /// Gap between the title block and the trailing slot. Positive means
  /// the two never touch; zero or negative would squeeze the title
  /// (the v2.7.9 failure mode).
  static double expandedGap(double barWidth) =>
      barWidth - expandedTitleRight - actionsWidth;

  /// True when the layout fits [barWidth] without squeezing.
  static bool fitsExpanded(double barWidth) => expandedGap(barWidth) >= 0;

  /// Width of the trailing slot shared by the status cluster and the
  /// action icons. The cluster's whole content budget is this slot.
  static double get trailingSlotWidth => actionsWidth;

  /// Left edge of the trailing slot for a [barWidth]-wide bar.
  static double trailingSlotLeft(double barWidth) => barWidth - actionsWidth;
}
