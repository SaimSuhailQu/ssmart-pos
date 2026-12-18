import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';
import 'package:ssmart_pos_admin/features/settings/screens/background_designs_screen.dart';

void main() {
  group('asciiWaveLines (design C pattern)', () {
    test('deterministic: same grid, same lines', () {
      expect(asciiWaveLines(40, 20), asciiWaveLines(40, 20));
    });

    test('grid shape matches request', () {
      final lines = asciiWaveLines(37, 11);
      expect(lines.length, 11);
      for (final line in lines) {
        expect(line.length, 37);
      }
    });

    test('only wave charset, with real variation', () {
      final joined = asciiWaveLines(80, 40).join();
      for (final rune in joined.runes) {
        expect(asciiWaveChars.contains(String.fromCharCode(rune)), isTrue);
      }
      // A wave, not a blank or solid field.
      expect(joined.contains(' '), isTrue);
      expect(joined.contains('='), isTrue);
    });

    test('degenerate sizes are empty, never throw', () {
      expect(asciiWaveLines(0, 10), isEmpty);
      expect(asciiWaveLines(10, 0), isEmpty);
    });
  });

  group('every design pattern (v2.7.215 picker)', () {
    for (final design in AsciiBackgroundDesign.values) {
      test('${design.id}: deterministic, shaped, own charset', () {
        final lines = asciiBackgroundLines(design, 60, 90);
        expect(lines, asciiBackgroundLines(design, 60, 90));
        final art = asciiArtLines(design);
        if (art != null) {
          expect(lines, art);
          return;
        }
        if (design == AsciiBackgroundDesign.textRepeat) {
          expect(lines.length, 90);
          for (final line in lines) {
            expect(line.length, 60);
          }
          expect(lines.join(), contains('SS MART'));
          return;
        }
        expect(lines.length, 90);
        for (final line in lines) {
          expect(line.length, 60);
        }
        final joined = lines.join();
        for (final rune in joined.runes) {
          expect(
            design.chars.contains(String.fromCharCode(rune)),
            isTrue,
            reason: '${design.id} emitted a foreign character',
          );
        }
      });
    }

    test('off is blank; every other design has real variation', () {
      expect(
        asciiBackgroundLines(AsciiBackgroundDesign.off, 40, 40).join().trim(),
        isEmpty,
      );
      for (final design in AsciiBackgroundDesign.values) {
        if (design == AsciiBackgroundDesign.off ||
            asciiArtLines(design) != null) {
          continue;
        }
        final joined = asciiBackgroundLines(design, 80, 120).join();
        final distinct = joined.split('').toSet();
        expect(distinct.length, greaterThan(2),
            reason: '${design.id} should not be a flat field');
        expect(joined.contains(' '), isTrue,
            reason: '${design.id} should have empty sky/gaps');
      }
    });

    test('degenerate sizes are empty for every design', () {
      for (final design in AsciiBackgroundDesign.values) {
        expect(asciiBackgroundLines(design, 0, 10), isEmpty);
        expect(asciiBackgroundLines(design, 10, 0), isEmpty);
      }
    });

    test('picker offers all 21 choices (v2.7.220 five + picture art + red)', () {
      expect(AsciiBackgroundDesign.values.length, 21);
      expect(
        AsciiBackgroundDesign.values.map((d) => d.label),
        containsAll([
          'Circles',
          'Diamonds',
          'Text Repeat',
          'Sunset',
          'Big S',
          'Great Wave',
          'Fuji & Moon',
          'Pine Tree',
          'Koi Pond',
          'Mountain Valley',
          'Great Wave (Red)',
          'Fuji & Sun (Red)',
          'Koi Pond (Red)',
        ]),
      );
    });

    test('new design ids resolve and persist by id', () {
      for (final design in [
        AsciiBackgroundDesign.circles,
        AsciiBackgroundDesign.diamonds,
        AsciiBackgroundDesign.textRepeat,
        AsciiBackgroundDesign.sunset,
        AsciiBackgroundDesign.bigS,
        AsciiBackgroundDesign.greatWave,
        AsciiBackgroundDesign.fujiMoon,
        AsciiBackgroundDesign.pineTree,
        AsciiBackgroundDesign.koiPond,
        AsciiBackgroundDesign.mountainValley,
        AsciiBackgroundDesign.greatWaveRed,
        AsciiBackgroundDesign.fujiMoonRed,
        AsciiBackgroundDesign.koiPondRed,
      ]) {
        expect(AsciiBackgroundSettings.resolve(design.id, null).id, design.id);
      }
    });

    test('red picture art shares artwork, vermillion ink (v2.7.225)', () {
      expect(
        asciiBackgroundLines(AsciiBackgroundDesign.greatWaveRed, 50, 55),
        asciiBackgroundLines(AsciiBackgroundDesign.greatWave, 50, 55),
      );
      expect(
        asciiBackgroundLines(AsciiBackgroundDesign.fujiMoonRed, 50, 55),
        asciiBackgroundLines(AsciiBackgroundDesign.fujiMoon, 50, 55),
      );
      expect(
        asciiBackgroundLines(AsciiBackgroundDesign.koiPondRed, 50, 55),
        asciiBackgroundLines(AsciiBackgroundDesign.koiPond, 50, 55),
      );
      for (final design in [
        AsciiBackgroundDesign.greatWaveRed,
        AsciiBackgroundDesign.fujiMoonRed,
        AsciiBackgroundDesign.koiPondRed,
      ]) {
        expect(design.isPictureArt, isTrue, reason: design.id);
        // Red-dominant ink at the same faint alpha discipline.
        expect(design.ink.r, greaterThan(design.ink.g), reason: design.id);
        expect(design.ink.a, lessThan(0.3), reason: design.id);
      }
      // Existing selection preserved: great_wave still resolves to
      // the (redrawn) blue Great Wave, never silently to red.
      expect(AsciiBackgroundSettings.resolve('great_wave', null).id,
          'great_wave');
    });

    test('monogram and big S art are pure printable ASCII', () {
      for (final line in [...asciiMonogramArt, ...asciiBigSArt]) {
        for (final rune in line.runes) {
          expect(rune, inInclusiveRange(0x20, 0x7E));
        }
      }
    });
  });

  group('design persistence + .214 toggle migration', () {
    test('stored design id wins', () {
      expect(AsciiBackgroundSettings.resolve('rain', '0').id, 'rain');
      expect(AsciiBackgroundSettings.resolve('off', '1').id, 'off');
    });

    test('legacy toggle migrates: on -> waves, off -> off', () {
      expect(AsciiBackgroundSettings.resolve(null, '1').id, 'waves');
      expect(AsciiBackgroundSettings.resolve(null, '0').id, 'off');
      expect(AsciiBackgroundSettings.resolve(null, null).id, 'waves');
    });

    test('unknown stored id settles to waves, never throws', () {
      expect(AsciiBackgroundSettings.resolve('bogus', null).id, 'waves');
    });

    test('setDesign applies in memory at once', () async {
      addTearDown(() => AsciiBackgroundSettings.design.value =
          asciiDesignById('waves'));
      await AsciiBackgroundSettings.setDesign(asciiDesignById('stars'));
      expect(AsciiBackgroundSettings.design.value.id, 'stars');
    });
  });

  group('AsciiBackground widget', () {
    testWidgets('paints behind content without error', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Stack(
            children: [
              Positioned.fill(child: AsciiWaveBackground()),
              Center(child: Text('Rs. 24,845')),
            ],
          ),
        ),
      );
      expect(find.text('Rs. 24,845'), findsOneWidget);
      expect(find.byType(AsciiWaveBackground), findsOneWidget);
    });

    testWidgets('every legacy design paints at preview size', (tester) async {
      for (final design in asciiDesignCatalogue.take(21)) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: SizedBox(
                width: 96,
                height: 150,
                child: AsciiBackground(
                  design: design,
                  fontSize: 4.5,
                  lineHeight: 5.5,
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull, reason: design.id);
      }
    });

    testWidgets('dedicated page lists catalogue sections, tap applies',
        (tester) async {
      AsciiBackgroundSettings.design.value = asciiDesignById('waves');
      addTearDown(() => AsciiBackgroundSettings.design.value =
          asciiDesignById('waves'));
      await tester.pumpWidget(
        const MaterialApp(home: BackgroundDesignsScreen()),
      );
      expect(find.text('Background designs'), findsOneWidget);
      // GridView builds lazily: assert sections + visible previews,
      // then scroll the rest into existence below.
      expect(find.textContaining('PICTURE ART'), findsOneWidget);
      expect(find.text('All colours'), findsOneWidget);
      expect(find.byType(AsciiDesignPreview), findsWidgets);
      await tester.scrollUntilVisible(find.text('Great Wave (Red)'), 120,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      await tester.tap(find.text('Great Wave (Red)'));
      await tester.pump();
      expect(AsciiBackgroundSettings.design.value.id, 'great_wave_red');
    });

    testWidgets('off renders plain background (no painter)', (tester) async {
      AsciiBackgroundSettings.design.value = asciiDesignById('off');
      addTearDown(() => AsciiBackgroundSettings.design.value =
          asciiDesignById('waves'));
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<AsciiDesignEntry>(
            valueListenable: AsciiBackgroundSettings.design,
            builder: (context, design, _) => Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: Color(0xFF070708)),
                ),
                if (!design.isOff)
                  Positioned.fill(child: AsciiBackground(design: design)),
                const Center(child: Text('plain')),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(AsciiBackground), findsNothing);
      expect(find.text('plain'), findsOneWidget);
    });
  });

  group('100+ design catalogue (v2.7.226)', () {
    test('catalogue has at least 100 designs, ids unique', () {
      expect(asciiDesignCatalogue.length, greaterThanOrEqualTo(100));
      final ids = asciiDesignCatalogue.map((e) => e.id).toSet();
      expect(ids.length, asciiDesignCatalogue.length);
    });

    test('categories populated; multi-colour picture art present', () {
      for (final category in AsciiCategory.values) {
        expect(
          asciiDesignCatalogue.where((e) => e.category == category).length,
          greaterThan(0),
          reason: category.name,
        );
      }
      final labels = asciiDesignCatalogue.map((e) => e.label);
      expect(
        labels,
        containsAll([
          'Great Wave Original Colours',
          'Great Wave Sunset',
          'Fuji Multi Colour',
          'Waves Blue',
          'Rain Red',
          'Spiral Teal',
          'SS Purple',
        ]),
      );
    });

    test('every catalogue entry deterministic, shaped, own charset', () {
      for (final entry in asciiDesignCatalogue) {
        final lines = asciiDesignLines(entry, 40, 50);
        expect(lines, asciiDesignLines(entry, 40, 50), reason: entry.id);
        if (entry.artLines != null) continue;
        if (entry.fieldId == 'text_repeat') {
          expect(lines.join(), contains('SS MART'), reason: entry.id);
          continue;
        }
        expect(lines.length, 50, reason: entry.id);
        for (final line in lines) {
          expect(line.length, 40, reason: entry.id);
          for (final rune in line.runes) {
            expect(entry.chars.contains(String.fromCharCode(rune)), isTrue,
                reason: '${entry.id} foreign character');
          }
        }
        expect(asciiDesignLines(entry, 0, 10), isEmpty, reason: entry.id);
        expect(asciiDesignLines(entry, 10, 0), isEmpty, reason: entry.id);
      }
    });

    test('old ids resolve to exact legacy entries; selection persists', () {
      for (final design in AsciiBackgroundDesign.values) {
        final entry = asciiDesignById(design.id);
        expect(entry.label, design.label, reason: design.id);
        expect(entry.ink, design.ink, reason: design.id);
        expect(AsciiBackgroundSettings.resolve(design.id, null), entry);
      }
    });

    test('ramp schemes colour by brightness band, faint alpha', () {
      final original = asciiDesignById('art_great_wave_original');
      expect(original.scheme.isRamp, isTrue);
      final low = original.scheme.colorFor(0.1);
      final high = original.scheme.colorFor(0.9);
      expect(low, isNot(high));
      for (final scheme in AsciiScheme.values) {
        for (final b in [0.0, 0.4, 0.7, 1.0]) {
          expect(scheme.colorFor(b).a, lessThan(0.3),
              reason: '${scheme.label} at $b');
        }
      }
    });
  });
}
