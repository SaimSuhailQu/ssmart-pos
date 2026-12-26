import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/dashboard_dock.dart';

/// The floating pill dock, tested in isolation: the dashboard screen
/// itself needs live Firebase streams, so the dock takes its callback
/// as an input and is pumped on its own here. The pill is always
/// visible — there is no collapse mechanism (removed in v2.7.41).

Future<void> _pumpDock(
  WidgetTester tester, {
  List<DockAction>? tapped,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        bottomNavigationBar: DashboardDock(
          onAction: (action) => tapped?.add(action),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('dock shows plain word labels under icons (v2.7.234)',
      (tester) async {
    await _pumpDock(tester);
    for (final label in ['Bill', 'Entry', 'Khata', 'Kharcha', 'Vendor']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('dock renders as a floating pill with side margins',
      (tester) async {
    await _pumpDock(tester);

    // The capsule: fully rounded, translucent graphite surface
    // (v2.7.217 — the ASCII background shows through the pill),
    // hairline border, NO drop shadow — the shadow painted a black
    // band around the pill.
    final pill = tester.widget<Container>(find.byKey(const ValueKey('dockPill')));
    final decoration = pill.decoration! as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(999));
    expect(
      decoration.color,
      GraphiteTheme.graphiteCard.withValues(alpha: kDashboardDockPillAlpha),
    );
    expect(decoration.color!.a, lessThan(1.0),
        reason: 'pill surface must stay translucent over the background');
    expect(decoration.border?.top.color, GraphiteTheme.cardBorderHi);
    expect(
      decoration.boxShadow,
      anyOf(isNull, isEmpty),
      reason: 'no shadow may paint black around the pill',
    );

    // Floating gaps: 16px of screen background on each side, 10px
    // above and 14px below (v2.7.84: the bottom padding keeps the
    // pill 1pt above the home indicator). (A second zero-padding
    // ancestor comes from the scaffold chrome.)
    final paddings = tester.widgetList<Padding>(
      find.ancestor(
        of: find.byKey(const ValueKey('dockPill')),
        matching: find.byType(Padding),
      ),
    );
    expect(
      paddings.map((p) => p.padding.resolve(TextDirection.ltr)),
      contains(const EdgeInsets.fromLTRB(16, 10, 16, 14)),
    );

    // v2.7.218: exactly one backdrop blur — the frosted pill.
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('pill stays translucent over a background design, icons readable',
      (tester) async {
    // Pumped over a bright stand-in for an ASCII design: the surface
    // must remain translucent (background visible through it) and
    // every glyph must still render at full platinum.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          backgroundColor: const Color(0xFF0B3D2E),
          body: const ColoredBox(color: Color(0xFF0B3D2E)),
          bottomNavigationBar: DashboardDock(onAction: (_) {}),
        ),
      ),
    );
    await tester.pump();

    final pill =
        tester.widget<Container>(find.byKey(const ValueKey('dockPill')));
    final decoration = pill.decoration! as BoxDecoration;
    expect(decoration.color!.a, kDashboardDockPillAlpha);
    for (final action in DockAction.values) {
      final icon = tester.widget<Icon>(find.byIcon(action.icon));
      expect(icon.color, GraphiteTheme.platinumLight);
    }
    // v2.7.218: pill is backdrop-blurred like every floating bar
    // (shared frostBlurSigma); blur stays off list cards.
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  testWidgets('five actions in order, tapping each fires its action',
      (tester) async {
    final tapped = <DockAction>[];
    await _pumpDock(tester, tapped: tapped);

    const icons = [
      CupertinoIcons.cart_fill,
      CupertinoIcons.bolt_fill,
      CupertinoIcons.book_fill,
      CupertinoIcons.money_dollar_circle_fill,
      CupertinoIcons.cube_box_fill,
    ];
    const tooltips = [
      'Make Bill / POS',
      'Quick Entry',
      'Khata / Udhaar',
      'Expenses Ledger',
      'Vendors / Stock',
    ];
    for (var i = 0; i < icons.length; i++) {
      expect(find.byIcon(icons[i]), findsOneWidget);
      expect(find.byTooltip(tooltips[i]), findsOneWidget);
      // Tap the segment (not the bare icon) and settle, so the press
      // animations have flushed before the next tap.
      await tester.tap(find.byKey(ValueKey('dockSegment-$i')));
      await tester.pumpAndSettle();
    }
    expect(tapped, DockAction.values);

    // Icons are uniform platinum, as in the approved mockup.
    for (final icon in icons) {
      expect(tester.widget<Icon>(find.byIcon(icon)).color,
          GraphiteTheme.platinumLight);
    }
  });

  testWidgets('press shows the lighter pill, release clears it',
      (tester) async {
    await _pumpDock(tester);

    BoxDecoration segmentDecoration(int index) {
      final animated = tester.widget<AnimatedContainer>(
        find.byKey(ValueKey('dockSegment-$index')),
      );
      return animated.decoration! as BoxDecoration;
    }

    expect(segmentDecoration(1).color, Colors.transparent);

    // The segment is laid out at full size: a zero rect here would
    // mean the press missed for layout reasons, not gesture reasons.
    final segmentRect = tester.getRect(find.byKey(const ValueKey('dockSegment-1')));
    expect(segmentRect.height, 56);
    expect(segmentRect.width, greaterThan(0));

    final gesture = await tester.startGesture(segmentRect.center);
    await tester.pump();
    expect(
      segmentDecoration(1).color,
      GraphiteTheme.platinumLight.withValues(alpha: 0.20),
    );

    await gesture.up();
    await tester.pump();
    expect(segmentDecoration(1).color, Colors.transparent);
  });

  testWidgets('dock is always visible with no collapse affordance',
      (tester) async {
    final tapped = <DockAction>[];
    await _pumpDock(tester, tapped: tapped);

    // No grip, chevron, or collapse/expand label anywhere.
    expect(find.text('TAP TO COLLAPSE'), findsNothing);
    expect(find.text('TAP TO EXPAND'), findsNothing);
    expect(find.byIcon(CupertinoIcons.chevron_up), findsNothing);
    // No collapse machinery: nothing animates the dock away. (The
    // framework's own IgnorePointer/FadeTransition widgets are not
    // asserted here — they appear in scaffold chrome regardless.)
    expect(find.byType(SizeTransition), findsNothing);

    // The pill and all five actions are present and tappable.
    expect(find.byKey(const ValueKey('dockPill')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('dockSegment-0')));
    await tester.pumpAndSettle();
    expect(tapped, [DockAction.checkout]);
  });

  testWidgets('no overflow at a small viewport', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await _pumpDock(tester);
    expect(tester.takeException(), isNull);
    expect(find.byIcon(CupertinoIcons.cart_fill), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.cube_box_fill), findsOneWidget);
  });
}
