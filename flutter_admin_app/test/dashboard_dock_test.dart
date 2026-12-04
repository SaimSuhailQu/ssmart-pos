import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/dashboard_dock.dart';

/// The floating pill dock, tested in isolation: the dashboard screen
/// itself needs live Firebase streams, so the dock takes its animation
/// and callbacks as inputs and is pumped on its own here.

Future<void> _pumpDock(
  WidgetTester tester, {
  required AnimationController controller,
  bool expanded = true,
  List<DockAction>? tapped,
  VoidCallback? onToggle,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        bottomNavigationBar: DashboardDock(
          animation: controller.view,
          expanded: expanded,
          onToggle: onToggle ?? () {},
          onAction: (action) => tapped?.add(action),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  late AnimationController controller;

  setUp(() {
    controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 250),
    );
    controller.value = 1.0;
  });

  tearDown(() {
    controller.dispose();
  });

  testWidgets('dock renders as a floating pill with side margins',
      (tester) async {
    await _pumpDock(tester, controller: controller);

    // The capsule: fully rounded, graphite surface, hairline border,
    // soft drop shadow.
    final pill = tester.widget<Container>(find.byKey(const ValueKey('dockPill')));
    final decoration = pill.decoration! as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(999));
    expect(decoration.color, GraphiteTheme.graphiteCard);
    expect(decoration.border?.top.color, GraphiteTheme.cardBorder);
    expect(decoration.boxShadow, hasLength(1));

    // Floating gaps: 16px of screen background on each side. (A second
    // zero-padding ancestor comes from the scaffold chrome.)
    final paddings = tester.widgetList<Padding>(
      find.ancestor(
        of: find.byKey(const ValueKey('dockPill')),
        matching: find.byType(Padding),
      ),
    );
    expect(
      paddings.map((p) => p.padding.resolve(TextDirection.ltr)),
      contains(const EdgeInsets.fromLTRB(16, 10, 16, 8)),
    );

    // No live blur anywhere in the dock.
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('five actions in order, tapping each fires its action',
      (tester) async {
    final tapped = <DockAction>[];
    await _pumpDock(tester, controller: controller, tapped: tapped);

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
      // Tap the segment (not the bare icon) and settle, so the
      // Pressable haptic await inside the tap handler has flushed
      // before the next tap.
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
    await _pumpDock(tester, controller: controller);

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
    expect(segmentRect.height, 48);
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

  testWidgets('collapsed dock ignores taps and grip toggles it',
      (tester) async {
    var toggles = 0;
    controller.value = 0.0;
    await _pumpDock(
      tester,
      controller: controller,
      expanded: false,
      onToggle: () => toggles++,
    );

    expect(find.text('TAP TO EXPAND'), findsOneWidget);
    final sizeTransition = tester.widget<SizeTransition>(
      find.descendant(
        of: find.byType(DashboardDock),
        matching: find.byType(SizeTransition),
      ),
    );
    expect(sizeTransition.sizeFactor.value, 0.0);
    final ignorePointer = tester.widget<IgnorePointer>(
      find.descendant(
        of: find.byType(DashboardDock),
        matching: find.byType(IgnorePointer),
      ),
    );
    expect(ignorePointer.ignoring, isTrue);

    await tester.tap(find.text('TAP TO EXPAND'));
    await tester.pump();
    expect(toggles, 1);
  });

  testWidgets('expanded dock shows collapse label and accepts taps',
      (tester) async {
    await _pumpDock(tester, controller: controller, expanded: true);

    expect(find.text('TAP TO COLLAPSE'), findsOneWidget);
    final ignorePointer = tester.widget<IgnorePointer>(
      find.descendant(
        of: find.byType(DashboardDock),
        matching: find.byType(IgnorePointer),
      ),
    );
    expect(ignorePointer.ignoring, isFalse);
  });

  testWidgets('no overflow at a small viewport', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await _pumpDock(tester, controller: controller);
    expect(tester.takeException(), isNull);
    expect(find.byIcon(CupertinoIcons.cart_fill), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.cube_box_fill), findsOneWidget);
  });
}
