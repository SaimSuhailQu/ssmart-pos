import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// ASCII wave background (v2.7.212, owner's pick "C" from the design
/// round): a soft character-grid wave pattern behind the main
/// screens, faint grey on the Noir Graphite base, cards floating
/// over it. Static — painted once per size, never animated — so the
/// .209 performance work cannot regress: the painter caches its
/// laid-out lines and [CustomPaint] sits in a [RepaintBoundary].
///
/// The pattern is a pure function ([asciiWaveLines]) so it is
/// deterministic and unit-testable without a canvas.

/// Characters from empty to dense, mirroring the approved mockup.
const String asciiWaveChars = ' .:-=+*#%@';

/// One cell's brightness in 0..1 for grid position ([x], [y]) in
/// 0..1 screen space. Same wave field as the design mockup.
double asciiWaveBrightness(double x, double y) {
  final wave =
      0.5 + 0.5 * math.sin((x * 3 + y * 6) * math.pi + math.sin(x * 10) * 1.2);
  return wave * 0.55;
}

/// The full character grid for [cols] x [rows]. Pure and
/// deterministic: same input, same lines, every time.
List<String> asciiWaveLines(int cols, int rows) {
  if (cols <= 0 || rows <= 0) return const [];
  final lines = <String>[];
  for (var r = 0; r < rows; r++) {
    final buffer = StringBuffer();
    for (var c = 0; c < cols; c++) {
      final brightness = asciiWaveBrightness(c / cols, r / rows);
      final index = (brightness * asciiWaveChars.length)
          .floor()
          .clamp(0, asciiWaveChars.length - 1);
      buffer.write(asciiWaveChars[index]);
    }
    lines.add(buffer.toString());
  }
  return lines;
}

/// Whether the ASCII wave background is on. Default ON (the owner
/// picked design C); persisted on device like [DemoMode], loaded
/// once in main() before runApp. A storage failure settles to ON —
/// the picked default — never to a broken state.
class AsciiBackgroundSettings {
  static const String _storageKey = 'sspos_ascii_wave_background';
  static final _storage = FlutterSecureStorage();

  /// Listenable so the Settings toggle applies immediately app-wide.
  static final ValueNotifier<bool> wavesEnabled = ValueNotifier<bool>(true);

  static Future<void> load() async {
    try {
      final value = await _storage.read(key: _storageKey);
      wavesEnabled.value = value != '0';
    } catch (_) {
      wavesEnabled.value = true;
    }
  }

  static Future<void> setWavesEnabled(bool value) async {
    wavesEnabled.value = value;
    try {
      await _storage.write(key: _storageKey, value: value ? '1' : '0');
    } catch (_) {
      // Best-effort only; the in-memory value already took effect.
    }
  }
}

/// The wave pattern filling its parent. Paints once per size; the
/// laid-out text lines are cached inside the painter, and
/// [RepaintBoundary] keeps scrolling content from repainting it.
class AsciiWaveBackground extends StatelessWidget {
  const AsciiWaveBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return const RepaintBoundary(
      child: CustomPaint(
        painter: _AsciiWavePainter(),
        size: Size.infinite,
      ),
    );
  }
}

class _AsciiWavePainter extends CustomPainter {
  const _AsciiWavePainter();

  static const double _fontSize = 13;
  static const double _lineHeight = 16;

  // Faint grey, as in mockup C: visible in the gaps between cards,
  // never competing with text. Alpha keeps contrast at least as
  // good as the plain base everywhere text sits on cards.
  static const Color _ink = Color(0x2EA0A0AF);

  static Size? _cachedSize;
  static List<TextPainter>? _cachedLines;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final lines = _linesFor(size);
    var y = 0.0;
    for (final line in lines) {
      line.paint(canvas, Offset(2, y));
      y += _lineHeight;
    }
  }

  List<TextPainter> _linesFor(Size size) {
    if (_cachedSize == size && _cachedLines != null) return _cachedLines!;
    const style = TextStyle(
      fontFamily: 'monospace',
      fontSize: _fontSize,
      height: _lineHeight / _fontSize,
      color: _ink,
    );
    // Measure one character to size the grid to the screen.
    final probe = TextPainter(
      text: const TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final charWidth = probe.width <= 0 ? _fontSize * 0.6 : probe.width;
    final cols = (size.width / charWidth).ceil();
    final rows = (size.height / _lineHeight).ceil();
    final painters = asciiWaveLines(cols, rows)
        .map(
          (line) => TextPainter(
            text: TextSpan(text: line, style: style),
            textDirection: TextDirection.ltr,
          )..layout(),
        )
        .toList(growable: false);
    _cachedSize = size;
    _cachedLines = painters;
    return painters;
  }

  @override
  bool shouldRepaint(covariant _AsciiWavePainter oldDelegate) => false;
}
