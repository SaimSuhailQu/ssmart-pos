import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/core/theme/graphite_theme.dart';
import 'package:ssmart_pos_admin/core/widgets/glass_card.dart';

/// v2.7.217: one Noir Graphite theme throughout the application.
/// The POS product cards read blue because GlassCard's regular
/// surface was navy-tinted obsidian (0xB2121726) against the
/// dashboard's neutral graphite; the floating Add buttons were
/// opaque white slabs. These tests pin the unified surfaces.
void main() {
  // v2.7.229 pattern-in-cards defaults ON; pin the OFF alpha here.
  setUp(() => AsciiBackgroundSettings.patternInCards.value = false);
  tearDown(() => AsciiBackgroundSettings.patternInCards.value = true);

  Future<Color?> glassSurface(WidgetTester tester, LiquidMaterial m) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlassCard(material: m, child: const Text('x')),
        ),
      ),
    );
    await tester.pump();
    // v2.7.218: surface is the shared gradient; its first stop is
    // the surface colour at the tier alpha.
    final containers = tester.widgetList<Container>(find.byType(Container));
    for (final c in containers) {
      final d = c.decoration;
      if (d is BoxDecoration && d.gradient is LinearGradient) {
        final g = d.gradient! as LinearGradient;
        if (g.colors.length == 2 && g.colors.first.a > 0.5) {
          return g.colors.first;
        }
      }
    }
    return null;
  }

  testWidgets('GlassCard regular surface is neutral graphite, not navy',
      (tester) async {
    final color = await glassSurface(tester, LiquidMaterial.regular);
    expect(color, isNotNull);
    // Same hue family as the dashboard card token: channels near-equal.
    expect((color!.r - color.b).abs(), lessThan(0.05),
        reason: 'surface must not carry a blue/navy tint');
    expect(color.a, closeTo(GraphiteTheme.cardAlpha, 0.02));
  });

  testWidgets('GlassCard thick surface is neutral graphite, not navy',
      (tester) async {
    final color = await glassSurface(tester, LiquidMaterial.thick);
    expect(color, isNotNull);
    expect((color!.r - color.b).abs(), lessThan(0.05));
    expect(color.a, closeTo(0.90, 0.02));
  });

  test('floating button decoration is translucent graphite', () {
    final d = GraphiteTheme.floatingButtonDecoration;
    expect(d.color, isNotNull);
    expect(d.color!.a, lessThan(1.0),
        reason: 'background must show through floating buttons');
    expect((d.color!.r - d.color!.b).abs(), lessThan(0.05));
    expect(GraphiteTheme.floatingButtonText.color, GraphiteTheme.platinum);
  });
}
