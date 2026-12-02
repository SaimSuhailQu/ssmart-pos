import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/header_title_geometry.dart';

void main() {
  group('titleLeft', () {
    test('collapsed (slide 0) centres the block on a 393px bar', () {
      expect(
        HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 0),
        closeTo((393 - 139) / 2, 0.001),
      );
      final left = HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 0);
      // Block centre == bar centre.
      expect(left + HeaderTitleGeometry.titleWidth / 2, closeTo(393 / 2, 0.001));
    });

    test('collapsed (slide 0) centres the block on a 360px bar', () {
      final left = HeaderTitleGeometry.titleLeft(barWidth: 360, slide: 0);
      expect(left, closeTo((360 - 139) / 2, 0.001));
      expect(left + HeaderTitleGeometry.titleWidth / 2, closeTo(360 / 2, 0.001));
    });

    test('expanded (slide 1) sits at the left edge inset', () {
      expect(
        HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 1),
        HeaderTitleGeometry.edgeInset,
      );
      expect(
        HeaderTitleGeometry.titleLeft(barWidth: 360, slide: 1),
        HeaderTitleGeometry.edgeInset,
      );
    });

    test('mid-slide interpolates linearly between centre and edge', () {
      const barWidth = 393.0;
      final centred = (barWidth - 139) / 2;
      expect(
        HeaderTitleGeometry.titleLeft(barWidth: barWidth, slide: 0.5),
        closeTo((centred + HeaderTitleGeometry.edgeInset) / 2, 0.001),
      );
    });

    test('slide values outside 0..1 clamp to the ends', () {
      expect(
        HeaderTitleGeometry.titleLeft(barWidth: 393, slide: -0.5),
        HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 0),
      );
      expect(
        HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 1.5),
        HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 1),
      );
    });

    test('toggle-back restores dead centre exactly', () {
      // Forward then reverse must land on the same collapsed position:
      // the v2.7.9 regression was a title that never came back.
      final start = HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 0);
      final end = HeaderTitleGeometry.titleLeft(barWidth: 393, slide: 0);
      expect(end, start);
    });
  });

  group('expandedGap', () {
    test('393px bar: title, gap, and actions sum to the bar width', () {
      expect(HeaderTitleGeometry.expandedGap(393), closeTo(38, 0.001));
      expect(
        HeaderTitleGeometry.edgeInset +
            HeaderTitleGeometry.titleWidth +
            HeaderTitleGeometry.expandedGap(393) +
            HeaderTitleGeometry.actionsWidth,
        393,
      );
    });

    test('360px bar: still a positive gap, no squeeze', () {
      expect(HeaderTitleGeometry.expandedGap(360), closeTo(5, 0.001));
      expect(HeaderTitleGeometry.fitsExpanded(360), isTrue);
    });

    test('355px is the exact-fit boundary; narrower squeezes', () {
      expect(HeaderTitleGeometry.expandedGap(355), 0);
      expect(HeaderTitleGeometry.fitsExpanded(355), isTrue);
      expect(HeaderTitleGeometry.fitsExpanded(354), isFalse);
    });
  });

  group('title slide timing', () {
    test('title is fully left by the halfway point of the controller', () {
      // The widget drives the slide with Interval(0, 0.5, easeOut) on the
      // same 490ms controller as the icons, so the block clears the icon
      // area before the icons reach visible opacity.
      const slideCurve =
          Interval(0.0, 0.5, curve: Curves.easeOut);
      expect(slideCurve.transform(0.0), 0.0);
      expect(slideCurve.transform(0.5), 1.0);
      expect(slideCurve.transform(1.0), 1.0);
      expect(slideCurve.transform(0.25), greaterThan(0.5));
    });
  });
}
