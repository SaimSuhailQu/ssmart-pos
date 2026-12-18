import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/dashboard_dock.dart';

/// The dashboard dock overlay contract (v2.7.61, raised v2.7.66,
/// lowered to 6pt v2.7.76, flush at the bottom edge v2.7.79,
/// bottom inset dropped v2.7.82 — resting just above the home
/// indicator like YouTube's bar, per the user's direct instruction
/// and picked design B; bottom padding raised 8pt → 14pt v2.7.84
/// so the pill clears the home indicator by at least 1pt with
/// visible daylight, no overlap):
/// the pill floats OVER the scrollable body in a Stack — never in a
/// reserved bottomNavigationBar strip, where only the black page
/// background could show around it — and the scroll content ends
/// with clearance for the pill's full height. The dock sits flush
/// at the screen bottom and reserves NO device bottom inset under
/// the pill: its bottom edge is the 14pt outer padding above the
/// screen bottom, whatever the device inset is. The dashboard
/// screen itself needs live Firebase streams, so this test pins
/// the exact composition the screen uses (Stack + Positioned.fill
/// content + bottom Positioned dock) and the clearance constant,
/// against the real dock widget. Whether the pill sits over live
/// content is a device check (scroll to the bottom: content
/// visible around the pill, no black band).
void main() {
  testWidgets('dock overlays the scroll content in a Stack',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const SizedBox(height: 400, child: Text('content')),
                      // The screen uses kDashboardDockClearance
                      // alone as its bottom clearance (v2.7.82:
                      // the dock reserves no bottom inset); the
                      // harness pins the constant itself.
                      const SizedBox(height: kDashboardDockClearance),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                // Sits flush at the screen bottom (v2.7.79),
                // matching the dashboard screen's dock Positioned.
                bottom: 0,
                child: DashboardDock(onAction: (_) {}),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    // The pill is present and painted above the content: the dock
    // is the last child of its Stack, so it draws on top.
    expect(find.byKey(const ValueKey('dockPill')), findsOneWidget);
    final stacks = tester.widgetList<Stack>(find.byType(Stack));
    expect(
      stacks.any((s) {
        if (s.children.isEmpty) return false;
        final last = s.children.last;
        // The dock is Positioned inside the Stack; the Positioned
        // wrapper is a layout detail, the dock is its child.
        return last is Positioned && last.child is DashboardDock;
      }),
      isTrue,
    );
    // The dock Positioned sits flush at the screen bottom
    // (v2.7.79), matching the dashboard screen.
    final dockPositioned = stacks
        .expand((s) => s.children)
        .whereType<Positioned>()
        .firstWhere((p) => p.child is DashboardDock);
    expect(dockPositioned.bottom, 0.0);
    // No shadow paints black around the pill.
    final pill =
        tester.widget<Container>(find.byKey(const ValueKey('dockPill')));
    final decoration = pill.decoration! as BoxDecoration;
    expect(decoration.boxShadow, anyOf(isNull, isEmpty));
    // v2.7.218: exactly one backdrop blur — the frosted pill.
    expect(find.byType(BackdropFilter), findsOneWidget);
  });

  test('dock clearance matches the dock geometry', () {
    // 48px segments + 12px pill padding + 24px outer padding
    // (10 top + 14 bottom, v2.7.84) + 2px pill border (the
    // BoxDecoration border counts in Container's effective
    // padding) — the dock sits flush at the bottom (v2.7.82)
    // and the clearance is its full height.
    expect(kDashboardDockClearance, 86.0);
  });

  testWidgets('pill bottom offset ignores the device bottom inset',
      (tester) async {
    // v2.7.82 regression: with SafeArea bottom: true the pill sat
    // ~42pt above the screen bottom on a 34pt-inset phone even
    // with Positioned(bottom: 0). The pill's bottom edge must sit
    // on the 14pt outer padding (v2.7.84) above the screen bottom
    // edge — 1pt above the home indicator's assumed 13pt top edge
    // (8pt bottom margin + 5pt height, standard iPhone geometry;
    // the assumption is stated, the device check is the proof) —
    // and the dock must measure its full height (86pt incl. the
    // 2px pill border), whatever the device bottom inset is.
    const assumedHomeIndicatorTop = 13.0;
    for (final inset in <double>[0.0, 34.0]) {
      await tester.pumpWidget(
        MediaQuery(
          // Only the bottom padding varies; the render surface
          // stays the harness view, whose height the offset math
          // below reads from tester.view.
          data: MediaQueryData(
            padding: EdgeInsets.only(bottom: inset),
          ),
          child: MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  const Positioned.fill(child: Text('content')),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: DashboardDock(onAction: (_) {}),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final screenHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      final pillRect = tester.getRect(find.byKey(const ValueKey('dockPill')));
      final pillBottomOffset = screenHeight - pillRect.bottom;
      expect(pillBottomOffset, 14.0);
      // At least 1pt of daylight above the home indicator's
      // assumed top edge: the user's v2.7.84 requirement.
      expect(pillBottomOffset, greaterThanOrEqualTo(assumedHomeIndicatorTop + 1.0));
      final dockRect = tester.getRect(find.byType(DashboardDock));
      expect(dockRect.height, kDashboardDockClearance);
    }
  });
}
