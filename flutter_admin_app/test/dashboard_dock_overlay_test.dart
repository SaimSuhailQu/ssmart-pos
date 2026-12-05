import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/features/dashboard/widgets/dashboard_dock.dart';

/// The dashboard dock overlay contract (v2.7.61): the pill floats
/// OVER the scrollable body in a Stack — never in a reserved
/// bottomNavigationBar strip, where only the black page background
/// could show around it — and the scroll content ends with clearance
/// for the pill's full height plus the device bottom inset. The
/// dashboard screen itself needs live Firebase streams, so this
/// test pins the exact composition the screen uses (Stack +
/// Positioned.fill content + bottom Positioned dock) and the
/// clearance constant, against the real dock widget. Whether the
/// pill sits over live content is a device check (scroll to the
/// bottom: content visible around the pill, no black band).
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
                      // The screen adds the device bottom inset
                      // beside this constant; the harness pins the
                      // constant itself.
                      const SizedBox(height: kDashboardDockClearance),
                    ],
                  ),
                ),
              ),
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
    // No shadow paints black around the pill.
    final pill =
        tester.widget<Container>(find.byKey(const ValueKey('dockPill')));
    final decoration = pill.decoration! as BoxDecoration;
    expect(decoration.boxShadow, anyOf(isNull, isEmpty));
    // No blur anywhere in the overlay.
    expect(find.byType(BackdropFilter), findsNothing);
  });

  test('dock clearance matches the dock geometry', () {
    // 48px segments + 12px pill padding + 18px outer padding.
    expect(kDashboardDockClearance, 78.0);
  });
}
