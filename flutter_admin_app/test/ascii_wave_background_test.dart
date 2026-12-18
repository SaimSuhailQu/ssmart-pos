import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssmart_pos_admin/core/printing/usb_receipt_builder.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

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

  group('AsciiWaveBackground widget', () {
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

    testWidgets('toggle off renders plain background (no wave widget)',
        (tester) async {
      AsciiBackgroundSettings.wavesEnabled.value = false;
      addTearDown(() => AsciiBackgroundSettings.wavesEnabled.value = true);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: AsciiBackgroundSettings.wavesEnabled,
            builder: (context, waves, _) => Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: Color(0xFF070708)),
                ),
                if (waves)
                  const Positioned.fill(child: AsciiWaveBackground()),
                const Center(child: Text('plain')),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(AsciiWaveBackground), findsNothing);
      expect(find.text('plain'), findsOneWidget);
    });
  });

  group('slant ASCII receipt header', () {
    test('80mm (48 cols) gets full SS MART art, every line fits', () {
      final lines = UsbReceiptBuilder.slantHeaderLines(48);
      expect(lines.length, 5);
      for (final line in lines) {
        expect(line.length, lessThanOrEqualTo(48));
      }
      expect(lines.join('\n'), contains('/____/____/'));
    });

    test('58mm (32 cols) and 38-col text receipt get compact SS art', () {
      for (final width in [32, 38]) {
        final lines = UsbReceiptBuilder.slantHeaderLines(width);
        expect(lines.length, 5);
        for (final line in lines) {
          expect(line.length, lessThanOrEqualTo(width));
        }
      }
    });

    test('header is pure printable ASCII at every width', () {
      for (final width in [32, 38, 48]) {
        for (final line in UsbReceiptBuilder.slantHeaderLines(width)) {
          for (final rune in line.runes) {
            expect(rune, inInclusiveRange(0x20, 0x7E));
          }
        }
      }
    });
  });
}
