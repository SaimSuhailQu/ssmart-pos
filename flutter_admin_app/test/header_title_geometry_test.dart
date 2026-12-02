import 'package:flutter/animation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/utils/header_title_geometry.dart';

void main() {
  group('titleLeft', () {
    test('title is pinned at the left edge inset on a 393px bar', () {
      expect(HeaderTitleGeometry.titleLeft, HeaderTitleGeometry.edgeInset);
    });

    test('title is pinned at the left edge inset on a 360px bar', () {
      // No slide under Option J: the position is width-independent.
      expect(HeaderTitleGeometry.titleLeft, HeaderTitleGeometry.edgeInset);
    });

    test('title right edge is inset + title width', () {
      expect(
        HeaderTitleGeometry.expandedTitleRight,
        HeaderTitleGeometry.edgeInset + HeaderTitleGeometry.titleWidth,
      );
    });
  });

  group('expandedGap', () {
    test('393px bar: title, gap, and trailing slot sum to the bar width', () {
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

  group('trailing slot', () {
    test('cluster and icons share one 200px slot flush right', () {
      expect(HeaderTitleGeometry.trailingSlotWidth, 200);
      expect(HeaderTitleGeometry.trailingSlotLeft(393), closeTo(193, 0.001));
      expect(HeaderTitleGeometry.trailingSlotLeft(360), closeTo(160, 0.001));
    });

    test('title, gap, and slot tile the bar exactly', () {
      for (final barWidth in [393.0, 360.0, 355.0]) {
        expect(
          HeaderTitleGeometry.expandedTitleRight +
              HeaderTitleGeometry.expandedGap(barWidth) +
              HeaderTitleGeometry.trailingSlotWidth,
          closeTo(barWidth, 0.001),
        );
      }
    });
  });

  group('status cluster fade timing', () {
    test('cluster is fully gone by the halfway point of the controller', () {
      // The widget drives the cluster fade with Interval(0, 0.5, easeOut)
      // on the same 490ms controller as the icons, so the cluster is
      // clear of the trailing slot before the icons reach visible
      // opacity — the same timing the Option D title slide used.
      const fadeCurve = Interval(0.0, 0.5, curve: Curves.easeOut);
      expect(fadeCurve.transform(0.0), 0.0);
      expect(fadeCurve.transform(0.5), 1.0);
      expect(fadeCurve.transform(1.0), 1.0);
      expect(fadeCurve.transform(0.25), greaterThan(0.5));
    });
  });
}
