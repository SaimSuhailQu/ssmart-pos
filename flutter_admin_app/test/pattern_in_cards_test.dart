import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/glass_card.dart';
import 'package:ssmart_pos_admin/features/settings/screens/background_designs_screen.dart';

/// v2.7.229: pattern inside cards + background (owner mockup B,
/// "B with on off option in the settings"). ON (default): card
/// surfaces drop to patternCardAlpha so the one screen-fixed
/// artwork flows continuously through cards. OFF: exactly the
/// v2.7.228 cardAlpha look.
void main() {
  setUp(() => AsciiBackgroundSettings.patternInCards.value = true);
  tearDown(() => AsciiBackgroundSettings.patternInCards.value = true);

  test('stored value parse: absent means on, only 0 means off', () {
    expect(AsciiBackgroundSettings.resolvePatternInCards(null), isTrue);
    expect(AsciiBackgroundSettings.resolvePatternInCards('1'), isTrue);
    expect(AsciiBackgroundSettings.resolvePatternInCards('0'), isFalse);
  });

  test('on: card gradient carries patternCardAlpha everywhere', () {
    expect(GraphiteTheme.effectiveCardAlpha,
        GraphiteTheme.patternCardAlpha);
    for (final c in GraphiteTheme.cardGradient.colors) {
      expect(c.a, closeTo(GraphiteTheme.patternCardAlpha, 0.01));
    }
    expect(GraphiteTheme.platinumCardDecoration.gradient,
        GraphiteTheme.cardGradient);
    expect(
        GraphiteTheme.cardDecoration.gradient, GraphiteTheme.cardGradient);
    expect(GraphiteTheme.surfaceCardDecoration().gradient,
        GraphiteTheme.cardGradient);
    expect(GraphiteTheme.specularCardDecoration().gradient,
        GraphiteTheme.cardGradient);
    // Sheets/dialogs keep the .219 modal treatment either way.
    expect(GraphiteTheme.modalFill.a,
        closeTo(GraphiteTheme.modalAlpha, 0.01));
  });

  test('off: exactly the v2.7.228 cardAlpha look', () {
    AsciiBackgroundSettings.patternInCards.value = false;
    expect(GraphiteTheme.effectiveCardAlpha, GraphiteTheme.cardAlpha);
    for (final c in GraphiteTheme.cardGradient.colors) {
      expect(c.a, closeTo(GraphiteTheme.cardAlpha, 0.01));
    }
  });

  test('catalogue still 154 entries (153 designs + Off)', () {
    expect(asciiDesignCatalogue.length, 154);
  });

  testWidgets('scope rebuilds a dependent card when toggled',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PatternInCardsScope(
          notifier: AsciiBackgroundSettings.patternInCards,
          child: Builder(
            builder: (context) {
              PatternInCardsScope.of(context);
              return Scaffold(
                body: Container(
                  decoration: GraphiteTheme.surfaceCardDecoration(),
                  child: const Text('card'),
                ),
              );
            },
          ),
        ),
      ),
    );
    double alpha() {
      final container = tester.widget<Container>(find.byType(Container));
      final gradient =
          (container.decoration! as BoxDecoration).gradient!
              as LinearGradient;
      return gradient.colors.first.a;
    }

    expect(alpha(), closeTo(GraphiteTheme.patternCardAlpha, 0.01));
    AsciiBackgroundSettings.patternInCards.value = false;
    await tester.pump();
    expect(alpha(), closeTo(GraphiteTheme.cardAlpha, 0.01));
  });

  testWidgets('GlassCard follows the toggle without a scope',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: GlassCard(child: Text('x'))),
      ),
    );
    await tester.pump();
    bool hasAlpha(double target) => tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>()
        .any((g) =>
            g.colors.length == 2 &&
            g.colors.every((c) => (c.a - target).abs() < 0.01));
    expect(hasAlpha(GraphiteTheme.patternCardAlpha), isTrue);
    AsciiBackgroundSettings.patternInCards.value = false;
    await tester.pump();
    expect(hasAlpha(GraphiteTheme.cardAlpha), isTrue);
  });

  testWidgets('designs page switch flips the toggle', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: BackgroundDesignsScreen()),
    );
    await tester.pump();
    expect(find.text('Pattern inside cards'), findsOneWidget);
    final tile = find.byType(SwitchListTile);
    expect(tile, findsOneWidget);
    expect(AsciiBackgroundSettings.patternInCards.value, isTrue);
    await tester.tap(tile);
    await tester.pump();
    expect(AsciiBackgroundSettings.patternInCards.value, isFalse);
  });
}
