import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/app_theme.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/frosted_surface.dart';
import 'package:ssmart_pos_admin/core/widgets/glass_card.dart';

/// v2.7.218: one surface system — gradient, blur, transparency
/// uniform app-wide (user video comparison). Card fills ran
/// 70/88/100% across screens, pill 45% vs floating buttons 55%,
/// nothing blurred. These tests pin the shared tokens.
void main() {
  // v2.7.229 pattern-in-cards defaults ON (patternCardAlpha);
  // these .218 token pins describe the OFF look. The ON state is
  // pinned in pattern_in_cards_test.dart.
  setUp(() => AsciiBackgroundSettings.patternInCards.value = false);
  tearDown(() => AsciiBackgroundSettings.patternInCards.value = true);

  test('card gradient stops carry the shared cardAlpha', () {
    for (final c in GraphiteTheme.cardGradient.colors) {
      expect(c.a, closeTo(GraphiteTheme.cardAlpha, 0.01));
    }
    expect(GraphiteTheme.cardGradient.begin, Alignment.topCenter);
    expect(GraphiteTheme.cardGradient.end, Alignment.bottomCenter);
  });

  test('hero, tiles and list cards resolve to the same gradient', () {
    expect(GraphiteTheme.platinumCardDecoration.gradient,
        GraphiteTheme.cardGradient);
    expect(
        GraphiteTheme.cardDecoration.gradient, GraphiteTheme.cardGradient);
    expect(GraphiteTheme.surfaceCardDecoration().gradient,
        GraphiteTheme.cardGradient);
    expect(GraphiteTheme.specularCardDecoration().gradient,
        GraphiteTheme.cardGradient);
  });

  test('floating bars share one alpha', () {
    expect(GraphiteTheme.floatingButtonDecoration.color!.a,
        closeTo(GraphiteTheme.floatingAlpha, 0.01));
  });

  test('input and chip fills share their token alphas', () {
    expect(GraphiteTheme.inputFill.a,
        closeTo(GraphiteTheme.inputAlpha, 0.01));
    expect(GraphiteTheme.chipFill.a, closeTo(GraphiteTheme.chipAlpha, 0.01));
    expect(GraphiteTheme.modalFill.a,
        closeTo(GraphiteTheme.modalAlpha, 0.01));
    expect(AppTheme.surfaceDark.a,
        closeTo(GraphiteTheme.modalAlpha, 0.01));
  });

  testWidgets('GlassCard regular paints the card gradient, not flat fill',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: GlassCard(child: Text('x'))),
      ),
    );
    await tester.pump();
    final gradients = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>();
    expect(
      gradients.any((g) =>
          g.colors.length == 2 &&
          g.colors.every(
              (c) => (c.a - GraphiteTheme.cardAlpha).abs() < 0.01)),
      isTrue,
      reason: 'POS/dashboard cards must share gradient + alpha',
    );
  });

  testWidgets('floating action pill is backdrop-blurred', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: const ColoredBox(color: Color(0xFF0B3D2E)),
          floatingActionButton: FloatingActionPill(
            icon: Icons.add,
            label: 'Add',
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
  });
}
