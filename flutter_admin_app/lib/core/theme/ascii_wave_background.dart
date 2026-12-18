import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// ASCII backgrounds (owner's design round, 2026-12-18): design C
/// (waves) shipped in v2.7.214, then "Add multiple designs to choose
/// from" — Settings -> Appearance now offers every design from the
/// round, plus five more (Circles/Diamonds/Text Repeat/Sunset/
/// Big S, "Multiple"), each a soft pattern behind the main screens,
/// faint on the Noir Graphite base, cards floating over it. Static —
/// painted once per size, never animated — so the .209 performance
/// work cannot regress: painters cache laid-out lines and
/// [CustomPaint] sits in a [RepaintBoundary].
///
/// Patterns are pure functions ([asciiBackgroundLines]) so they are
/// deterministic and unit-testable without a canvas. The brightness
/// fields port the approved mockups' maths.

/// The designs the owner can pick. [off] is plain Noir Graphite.
enum AsciiBackgroundDesign {
  off('off', 'Off'),
  waves('waves', 'Waves'),
  scene('scene', 'Scene'),
  rain('rain', 'Rain'),
  skyline('skyline', 'Skyline'),
  stars('stars', 'Stars'),
  contour('contour', 'Contour'),
  monogram('monogram', 'SS Monogram'),
  circles('circles', 'Circles'),
  diamonds('diamonds', 'Diamonds'),
  textRepeat('text_repeat', 'Text Repeat'),
  sunset('sunset', 'Sunset'),
  bigS('big_s', 'Big S'),
  greatWave('great_wave', 'Great Wave'),
  fujiMoon('fuji_moon', 'Fuji & Moon'),
  pineTree('pine_tree', 'Pine Tree'),
  koiPond('koi_pond', 'Koi Pond'),
  mountainValley('mountain_valley', 'Mountain Valley'),
  // Red picture art (owner, 2026-12-18: "Also picture arts with
  // red colour"). Same artwork, vermillion ink at the same faint
  // alpha, so red amounts (bad) still read over it.
  greatWaveRed('great_wave_red', 'Great Wave (Red)'),
  fujiMoonRed('fuji_moon_red', 'Fuji & Sun (Red)'),
  koiPondRed('koi_pond_red', 'Koi Pond (Red)');

  const AsciiBackgroundDesign(this.id, this.label);

  /// Persisted id; stable across releases.
  final String id;
  final String label;

  /// Picture-art scenes (owner, 2026-12-18, Hokusai Great Wave
  /// inspiration: "Look how beautiful these are" / "Also add like
  /// these designs like these") vs character patterns. The picker
  /// groups them under separate headings.
  bool get isPictureArt => switch (this) {
        AsciiBackgroundDesign.greatWave ||
        AsciiBackgroundDesign.fujiMoon ||
        AsciiBackgroundDesign.pineTree ||
        AsciiBackgroundDesign.koiPond ||
        AsciiBackgroundDesign.mountainValley ||
        AsciiBackgroundDesign.greatWaveRed ||
        AsciiBackgroundDesign.fujiMoonRed ||
        AsciiBackgroundDesign.koiPondRed =>
          true,
        _ => false,
      };

  static AsciiBackgroundDesign fromId(String? id) {
    for (final design in values) {
      if (design.id == id) return design;
    }
    return AsciiBackgroundDesign.waves;
  }

  /// Ink for the character grid: the mockup colour at roughly half
  /// its alpha, the same faint discipline waves shipped with —
  /// visible in the gaps between cards, never competing with text.
  Color get ink => switch (this) {
        AsciiBackgroundDesign.off => const Color(0x00000000),
        AsciiBackgroundDesign.waves => const Color(0x2EA0A0AF),
        AsciiBackgroundDesign.scene => const Color(0x302DD4BF),
        AsciiBackgroundDesign.rain => const Color(0x2A3CDC78),
        AsciiBackgroundDesign.skyline => const Color(0x30FFBE50),
        AsciiBackgroundDesign.stars => const Color(0x42DCE1FF),
        AsciiBackgroundDesign.contour => const Color(0x2C2DD4BF),
        AsciiBackgroundDesign.monogram => const Color(0x382DD4BF),
        AsciiBackgroundDesign.circles => const Color(0x2D2DD4BF),
        AsciiBackgroundDesign.diamonds => const Color(0x2DFFBE50),
        AsciiBackgroundDesign.textRepeat => const Color(0x22A0A0AF),
        AsciiBackgroundDesign.sunset => const Color(0x30FF8C50),
        AsciiBackgroundDesign.bigS => const Color(0x2E3CDC78),
        AsciiBackgroundDesign.greatWave => const Color(0x345AA8FF),
        AsciiBackgroundDesign.fujiMoon => const Color(0x38C8D2FF),
        AsciiBackgroundDesign.pineTree => const Color(0x3050DC8C),
        AsciiBackgroundDesign.koiPond => const Color(0x30FF965A),
        AsciiBackgroundDesign.mountainValley => const Color(0x3078DCC8),
        AsciiBackgroundDesign.greatWaveRed => const Color(0x34FF4638),
        AsciiBackgroundDesign.fujiMoonRed => const Color(0x38FF5040),
        AsciiBackgroundDesign.koiPondRed => const Color(0x30FF4638),
      };

  /// Characters from empty to dense, per mockup.
  String get chars => switch (this) {
        AsciiBackgroundDesign.rain => ' .:-=+*#%@01',
        AsciiBackgroundDesign.stars => ' .:*',
        AsciiBackgroundDesign.contour => ' .:-=+*#',
        AsciiBackgroundDesign.diamonds => ' .:+#',
        _ => ' .:-=+*#%@',
      };
}

/// Deterministic 0..1 hash of two ints (no platform Random, so the
/// pattern is identical on every phone and in tests).
double _hash(int a, int b) {
  final v = math.sin(a * 127.1 + b * 311.7) * 43758.5453;
  return v - v.floorToDouble();
}


double _clamp01(double v) => v.clamp(0.0, 1.0).toDouble();

/// Soft disc in screen space (y stretched: character cells are
/// taller than wide, so shapes need the 1.9 correction to read
/// round on the grid).
double _disc(double x, double y, double cx, double cy, double r) =>
    _clamp01(1 - math.sqrt(math.pow(x - cx, 2) + math.pow((y - cy) * 1.9, 2)) / r);

double _ellipse(
        double x, double y, double cx, double cy, double rx, double ry) =>
    _clamp01(1 - math.sqrt(math.pow((x - cx) / rx, 2) + math.pow((y - cy) / ry, 2)));

/// Filled triangle (mountain) between [peakY] and [baseY].
double _triangle(
    double x, double y, double cx, double peakY, double baseY, double halfW) {
  if (y < peakY || y > baseY) return 0;
  final w = halfW * (y - peakY) / (baseY - peakY);
  return (x - cx).abs() < w ? 1 : 0;
}

/// One koi: rotated elongated body + tail fan, eye punched out.
double _koi(double x, double y, double cx, double cy, double angle,
    double scale) {
  final dx = x - cx;
  final dy = (y - cy) * 1.9;
  final u = dx * math.cos(angle) + dy * math.sin(angle);
  final v = -dx * math.sin(angle) + dy * math.cos(angle);
  final body = _clamp01(1 -
      math.sqrt(math.pow(u / (0.20 * scale), 2) +
          math.pow(v / (0.055 * scale), 2)));
  var tail = 0.0;
  if (u > -0.34 * scale && u < -0.18 * scale) {
    tail = _clamp01(
        1 - v.abs() / (0.09 * scale * (1 - (-u - 0.18 * scale) / (0.16 * scale) + 0.2)));
  }
  final eye = _disc(u, v, 0.13 * scale, 0.02 * scale, 0.018 * scale);
  return math.max(body, tail * 0.8) - eye * 0.9;
}

/// One cell's brightness in 0..1. [x]/[y] are 0..1 screen space,
/// [col]/[row] the grid position (window/star detail needs ints).
double asciiBackgroundBrightness(
  AsciiBackgroundDesign design,
  double x,
  double y,
  int col,
  int row,
) {
  switch (design) {
    case AsciiBackgroundDesign.off:
    case AsciiBackgroundDesign.monogram:
    case AsciiBackgroundDesign.textRepeat:
    case AsciiBackgroundDesign.bigS:
      return 0;
    case AsciiBackgroundDesign.waves:
      final wave = 0.5 +
          0.5 * math.sin((x * 3 + y * 6) * math.pi + math.sin(x * 10) * 1.2);
      return wave * 0.55;
    case AsciiBackgroundDesign.scene:
      final dx = x - 0.78;
      final dy = (y - 0.16) * 1.6;
      final sun = math.max(0.0, 1 - math.sqrt(dx * dx + dy * dy) * 3.2);
      final ridge = 0.55 + 0.16 * math.sin(x * 9) + 0.08 * math.sin(x * 23 + 2);
      final mtn = y > ridge ? (y - ridge) * 1.5 : 0.0;
      final ridge2 = 0.72 + 0.10 * math.sin(x * 7 + 4);
      final mtn2 = y > ridge2 ? (y - ridge2) * 1.8 : 0.0;
      return math.min(1.0, sun * 0.9 + mtn + mtn2);
    case AsciiBackgroundDesign.rain:
      // Static falling columns: each column has a fixed head, the
      // trail fades behind it. No animation, ever.
      final head = _hash(col, 7);
      final dist = (head - y) % 1.0;
      return dist < 0.55 ? math.max(0.0, 0.85 - dist * 1.6) : 0.02;
    case AsciiBackgroundDesign.skyline:
      final building = (x * 14).floor();
      final height = 0.35 + _hash(building, 3) * 0.4;
      if (y <= 1 - height) return 0.02;
      final window = (col % 3 == 0 && row % 4 == 0) ? 1.0 : 0.35;
      return window * 0.8;
    case AsciiBackgroundDesign.stars:
      // One possible star per cell of a coarse grid, offset inside
      // its cell by hash; brightness falls off from its centre.
      const cellW = 1 / 26;
      const cellH = 1 / 52;
      final cx = (x / cellW).floor();
      final cy = (y / cellH).floor();
      if (_hash(cx, cy) > 0.22) return 0;
      final sx = (cx + 0.25 + _hash(cx, cy + 100) * 0.5) * cellW;
      final sy = (cy + 0.25 + _hash(cx + 100, cy) * 0.5) * cellH;
      final dx = x - sx;
      final dy = (y - sy) * 2;
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist >= 0.012) return 0;
      return (1 - dist / 0.012) * (0.4 + _hash(cx + 200, cy) * 0.6);
    case AsciiBackgroundDesign.contour:
      final v = math.sin(x * 7 + math.sin(y * 5) * 2) +
          math.cos(y * 9 + math.sin(x * 6) * 2);
      return (1 - ((v * 2) % 1 - 0.5).abs() * 2) * 0.6;
    case AsciiBackgroundDesign.circles:
      final dx = (x - 0.5) * 1.4;
      final dy = (y - 0.42) * 2.0;
      final d = math.sqrt(dx * dx + dy * dy);
      return (0.5 + 0.5 * math.sin(d * 55)) * 0.75;
    case AsciiBackgroundDesign.diamonds:
      final v = (((x * 8 + y * 14) % 2) - 1).abs() +
          (((x * 8 - y * 14) % 2) - 1).abs();
      return math.max(0.0, 1 - v * 0.8) * 0.7;
    case AsciiBackgroundDesign.sunset:
      final dx = x - 0.5;
      final dy = (y - 0.30) * 1.8;
      final sun = math.max(0.0, 1 - math.sqrt(dx * dx + dy * dy) * 2.6);
      final bands = 0.5 + 0.5 * math.sin(y * 70);
      return math.min(1.0, sun * 0.95 + (y > 0.45 ? bands * 0.30 : 0));

    case AsciiBackgroundDesign.greatWave:
    case AsciiBackgroundDesign.greatWaveRed:
      // Hokusai's Great Wave off Kanagawa (public domain), redrawn
      // 2026-12-18 to his composition after the owner compared it
      // with his screenshot ("the great tide on my screenshot is
      // different from what you made"): wave mass dominating the
      // left, crest curling in an arc over the top, foam claw
      // fingers reaching right, hollow under the curl, Mt Fuji
      // small centre-right beneath it, second wave + sea bands
      // below. Procedural distance fields; no bundled image.
      // Prototype-rendered and eyeballed against the print.
      var b = 0.0;
      // Wave body: right edge sweeps out at the crest and the base
      // trough, pinching in at the hollow. Flow-line stripes follow
      // the curl like the woodblock's line work.
      final edge = 0.28 +
          0.36 * math.exp(-math.pow((y - 0.18) / 0.15, 2)) +
          0.32 * math.exp(-math.pow((y - 0.68) / 0.20, 2));
      if (y > 0.09 && x < edge) {
        final ang = math.atan2((y - 0.34) * 1.55, x - 0.34);
        final d = math.sqrt(
            math.pow(x - 0.34, 2) + math.pow((y - 0.34) * 1.55, 2));
        final stripes = 0.5 + 0.5 * math.sin(d * 40 - ang * 2);
        final depth = _clamp01((edge - x) / 0.22);
        b = math.max(b, (0.40 + 0.38 * stripes) * (0.55 + 0.45 * depth));
      }
      // Curling crest arc over the top.
      final cdx = x - 0.36;
      final cdy = (y - 0.34) * 1.55;
      final cd = math.sqrt(cdx * cdx + cdy * cdy);
      final cang = math.atan2(cdy, cdx);
      if (cang > -3.05 && cang < 0.55) {
        b = math.max(b, _clamp01(1 - (cd - 0.34).abs() / 0.055) * 0.9);
      }
      // Foam claw fingers: separated teardrops just beyond the
      // crest, stretched tangentially, brightest element.
      const fingers = [
        (-2.45, 0.42),
        (-1.95, 0.45),
        (-1.45, 0.47),
        (-0.95, 0.475),
        (-0.45, 0.47),
        (0.05, 0.455),
        (0.5, 0.43),
      ];
      for (final (a, r) in fingers) {
        final fx = 0.36 + math.cos(a) * r;
        final fy = 0.34 + math.sin(a) * r / 1.55;
        final tx = -math.sin(a);
        final ty = math.cos(a) / 1.55;
        final u = (x - fx) * tx + ((y - fy) * 1.9) * ty;
        final v = -(x - fx) * ty + ((y - fy) * 1.9) * tx;
        b = math.max(
            b,
            _clamp01(1 -
                math.sqrt(math.pow(u / 0.07, 2) + math.pow(v / 0.026, 2))));
      }
      // Hollow under the curl, carved so Fuji shows through.
      b *= 1 - _disc(x, y, 0.54, 0.45, 0.30) * 0.94;
      // Mt Fuji, small, centre-right under the curl; snowcap bright.
      b = math.max(b, _triangle(x, y, 0.62, 0.505, 0.70, 0.16) * 0.52);
      b = math.max(b, _triangle(x, y, 0.62, 0.505, 0.56, 0.052) * 0.95);
      // Second smaller wave in the right trough.
      final sdx = x - 0.87;
      final sdy = (y - 0.67) * 1.55;
      final sd = math.sqrt(sdx * sdx + sdy * sdy);
      final sang = math.atan2(sdy, sdx);
      if (sang > -3.0 && sang < 0.4) {
        b = math.max(b, _clamp01(1 - (sd - 0.16).abs() / 0.045) * 0.75);
      }
      b = math.max(
          b,
          _ellipse(x, y, 0.89, 0.79, 0.19, 0.13) *
              (0.35 + 0.4 * math.sin(x * 16 + y * 26)) *
              0.8);
      // Layered sea bands below.
      if (y > 0.71) {
        b = math.max(
            b, (0.5 + 0.5 * math.sin(y * 95 + math.sin(x * 11) * 2.2)) * 0.34);
      }
      // Spray dots thrown off the crest.
      for (final (sx, sy, sr) in const [
        (0.76, 0.14, 0.02),
        (0.84, 0.23, 0.016),
        (0.70, 0.06, 0.014),
        (0.92, 0.33, 0.013),
      ]) {
        b = math.max(b, _disc(x, y, sx, sy, sr) * 0.9);
      }
      return _clamp01(b);
    case AsciiBackgroundDesign.fujiMoon:
    case AsciiBackgroundDesign.fujiMoonRed:
      var b = _disc(x, y, 0.74, 0.20, 0.13) * 0.95;
      final shade = x < 0.46 ? 0.75 : 0.35;
      b = math.max(b, _triangle(x, y, 0.46, 0.34, 0.86, 0.46) * shade);
      b = math.max(b, _triangle(x, y, 0.46, 0.34, 0.47, 0.12) * 0.95);
      for (final cy in const [0.44, 0.58]) {
        b = math.max(b, _ellipse(x, y, 0.5, cy, 0.55, 0.035) * 0.5);
      }
      if (y > 0.86) {
        b = math.max(b, (0.5 + 0.5 * math.sin(y * 80)) * 0.4);
      }
      return _clamp01(b);
    case AsciiBackgroundDesign.pineTree:
      var b = 0.0;
      final tx = 0.5 + 0.06 * math.sin(y * 5);
      if (y > 0.42 && y < 0.92) {
        b = math.max(b, _clamp01(1 - (x - tx).abs() / 0.022) * 0.9);
      }
      const pads = [
        (0.5, 0.20, 0.30, 0.10),
        (0.34, 0.34, 0.26, 0.09),
        (0.66, 0.36, 0.26, 0.09),
        (0.42, 0.48, 0.22, 0.08),
        (0.62, 0.52, 0.20, 0.07),
      ];
      for (final (cx, cy, rx, ry) in pads) {
        final texture = 0.6 + 0.4 * math.sin(x * 90 + y * 40);
        b = math.max(b, _ellipse(x, y, cx, cy, rx, ry) * texture * 0.9);
      }
      if (y > 0.92) b = math.max(b, 0.5);
      return _clamp01(b);
    case AsciiBackgroundDesign.koiPond:
    case AsciiBackgroundDesign.koiPondRed:
      var b = 0.0;
      for (final (cx, cy) in const [(0.35, 0.35), (0.68, 0.66)]) {
        final d = math.sqrt(
            math.pow(x - cx, 2) + math.pow((y - cy) * 1.9, 2));
        b = math.max(b, _clamp01(1 - ((d * 7) % 1 - 0.5).abs() * 2) * 0.16);
      }
      b = math.max(b, _koi(x, y, 0.38, 0.38, 0.7, 1.25));
      b = math.max(b, _koi(x, y, 0.66, 0.68, -2.2, 1.0));
      b = math.max(b, _ellipse(x, y, 0.82, 0.22, 0.11, 0.05) * 0.7);
      b = math.max(b, _ellipse(x, y, 0.16, 0.80, 0.09, 0.04) * 0.7);
      return _clamp01(b);
    case AsciiBackgroundDesign.mountainValley:
      var b = _disc(x, y, 0.24, 0.18, 0.10) * 0.9;
      const ridges = [(0.42, 0.10, 0.45), (0.58, 0.14, 0.65), (0.74, 0.12, 0.85)];
      for (final (base, amp, bright) in ridges) {
        final r = base + amp * math.sin(x * 6 + base * 20) + amp * 0.5 * math.sin(x * 13);
        if (y > r) {
          b = math.max(b, bright * (0.85 + 0.15 * math.sin(x * 18 + y * 12)));
        }
      }
      final rx = 0.5 + 0.16 * math.sin(y * 7);
      if (y > 0.55) {
        b = math.max(b, _clamp01(1 - (x - rx).abs() / 0.035) * 0.95);
      }
      return _clamp01(b);
  }
}

/// The slant SS art (pure ASCII, keyboard characters only), centred
/// as the monogram watermark.
const List<String> asciiMonogramArt = [
  r'   __________',
  r'  / ___/ ___/',
  r'  \__ \\__ \',
  r' ___/ /__/ /',
  r'/____/____/',
];

/// The single slant S art (pure ASCII), centred as a watermark.
const List<String> asciiBigSArt = [
  r'   _____',
  r'  / ___/',
  r'  \__ \',
  r' ___/ /',
  r'/____/',
];

/// Art-block designs: the painter scales/centres these lines
/// instead of laying out a full character grid.
List<String>? asciiArtLines(AsciiBackgroundDesign design) =>
    switch (design) {
      AsciiBackgroundDesign.monogram => asciiMonogramArt,
      AsciiBackgroundDesign.bigS => asciiBigSArt,
      _ => null,
    };

/// The full character grid for [design] at [cols] x [rows]. Pure and
/// deterministic. Off is all spaces; art designs return their art
/// lines (the painter scales them; grid size does not apply).
List<String> asciiBackgroundLines(
  AsciiBackgroundDesign design,
  int cols,
  int rows,
) {
  if (cols <= 0 || rows <= 0) return const [];
  final art = asciiArtLines(design);
  if (art != null) return art;
  if (design == AsciiBackgroundDesign.textRepeat) {
    // Tiny repeated shop-name rows, offset every third row like the
    // mockup. Pure ASCII separator so any monospace font renders it.
    const unit = 'SS MART - ';
    return List.generate(rows, (r) {
      final shift = (r % 3) * 4;
      final repeated = unit * ((cols + shift) ~/ unit.length + 2);
      return repeated.substring(shift, shift + cols);
    });
  }
  final chars = design.chars;
  final lines = <String>[];
  for (var r = 0; r < rows; r++) {
    final buffer = StringBuffer();
    for (var c = 0; c < cols; c++) {
      final brightness =
          asciiBackgroundBrightness(design, c / cols, r / rows, c, r);
      final index = (brightness * chars.length)
          .floor()
          .clamp(0, chars.length - 1);
      buffer.write(chars[index]);
    }
    lines.add(buffer.toString());
  }
  return lines;
}

/// Back-compat for the .214 waves pattern/tests.
const String asciiWaveChars = ' .:-=+*#%@';

double asciiWaveBrightness(double x, double y) =>
    asciiBackgroundBrightness(AsciiBackgroundDesign.waves, x, y, 0, 0);

List<String> asciiWaveLines(int cols, int rows) =>
    asciiBackgroundLines(AsciiBackgroundDesign.waves, cols, rows);

/// Which ASCII background is on. Default Waves (the owner's pick
/// "C"); persisted on device like [DemoMode], loaded once in main()
/// before runApp. Migrates the .214 toggle: ON -> Waves, OFF -> Off.
/// A storage failure settles to Waves, never to a broken state.
class AsciiBackgroundSettings {
  static const String _designKey = 'sspos_ascii_background_design';
  static const String _legacyToggleKey = 'sspos_ascii_wave_background';
  static final _storage = FlutterSecureStorage();

  /// Listenable so the Settings picker applies immediately app-wide.
  static final ValueNotifier<AsciiBackgroundDesign> design =
      ValueNotifier<AsciiBackgroundDesign>(AsciiBackgroundDesign.waves);

  /// Pure migration/parse rule, unit-tested: a stored design id wins;
  /// otherwise the .214 toggle decides; otherwise Waves.
  static AsciiBackgroundDesign resolve(String? designId, String? legacy) {
    if (designId != null) return AsciiBackgroundDesign.fromId(designId);
    if (legacy == '0') return AsciiBackgroundDesign.off;
    return AsciiBackgroundDesign.waves;
  }

  static Future<void> load() async {
    try {
      final designId = await _storage.read(key: _designKey);
      final legacy =
          designId == null ? await _storage.read(key: _legacyToggleKey) : null;
      design.value = resolve(designId, legacy);
    } catch (_) {
      design.value = AsciiBackgroundDesign.waves;
    }
  }

  static Future<void> setDesign(AsciiBackgroundDesign value) async {
    design.value = value;
    try {
      await _storage.write(key: _designKey, value: value.id);
    } catch (_) {
      // Best-effort only; the in-memory value already took effect.
    }
  }
}

/// The chosen pattern filling its parent. Paints once per size; the
/// laid-out text lines are cached inside the painter, and
/// [RepaintBoundary] keeps scrolling content from repainting it.
/// [fontSize]/[lineHeight] shrink for Settings preview thumbnails,
/// which run this same painter at small size.
class AsciiBackground extends StatelessWidget {
  const AsciiBackground({
    super.key,
    required this.design,
    this.fontSize = 13,
    this.lineHeight = 16,
  });

  final AsciiBackgroundDesign design;
  final double fontSize;
  final double lineHeight;

  @override
  Widget build(BuildContext context) {
    if (design == AsciiBackgroundDesign.off) return const SizedBox.expand();
    return RepaintBoundary(
      child: CustomPaint(
        painter: _AsciiBackgroundPainter(design, fontSize, lineHeight),
        size: Size.infinite,
      ),
    );
  }
}

/// Back-compat name from .214 (waves at full size).
class AsciiWaveBackground extends StatelessWidget {
  const AsciiWaveBackground({super.key});

  @override
  Widget build(BuildContext context) =>
      const AsciiBackground(design: AsciiBackgroundDesign.waves);
}

class _AsciiBackgroundPainter extends CustomPainter {
  const _AsciiBackgroundPainter(this.design, this.fontSize, this.lineHeight);

  final AsciiBackgroundDesign design;
  final double fontSize;
  final double lineHeight;

  // Cache keyed by everything that changes the layout, so the
  // full-screen background and the picker thumbnails never share
  // wrong-sized lines.
  static final Map<String, List<TextPainter>> _cache = {};

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || design == AsciiBackgroundDesign.off) return;
    final lines = _linesFor(size);
    if (asciiArtLines(design) != null) {
      // Art block centred; line height scales with the fitted font.
      final step = _artFontSize(size) * 1.15;
      var y = (size.height - step * lines.length) / 2;
      for (final line in lines) {
        line.paint(canvas, Offset((size.width - line.width) / 2, y));
        y += step;
      }
      return;
    }
    var y = 0.0;
    for (final line in lines) {
      line.paint(canvas, Offset(2, y));
      y += lineHeight;
    }
  }

  double _artFontSize(Size size) {
    // Fit ~92% of width at monospace advance ~0.6em, capped so
    // previews stay proportionate. Widest line: monogram 12 chars,
    // big S 8.
    final widest = design == AsciiBackgroundDesign.bigS ? 8 : 12;
    final byWidth = size.width * 0.92 / (widest * 0.6);
    return math.min(byWidth, size.height / 6);
  }

  List<TextPainter> _linesFor(Size size) {
    final key =
        '${design.id}|${size.width}x${size.height}|$fontSize|$lineHeight';
    final cached = _cache[key];
    if (cached != null) return cached;
    final effectiveFontSize =
        asciiArtLines(design) != null ? _artFontSize(size) : fontSize;
    final style = TextStyle(
      fontFamily: 'monospace',
      fontSize: effectiveFontSize,
      height: lineHeight / fontSize,
      color: design.ink,
    );
    final probe = TextPainter(
      text: TextSpan(text: 'M', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    final charWidth =
        probe.width <= 0 ? effectiveFontSize * 0.6 : probe.width;
    final cols = (size.width / charWidth).ceil();
    final rows = (size.height / lineHeight).ceil();
    final painters = asciiBackgroundLines(design, cols, rows)
        .map(
          (line) => TextPainter(
            text: TextSpan(text: line, style: style),
            textDirection: TextDirection.ltr,
          )..layout(),
        )
        .toList(growable: false);
    // Bounded: full screen + a handful of thumbnails; never grow
    // without limit across resizes.
    if (_cache.length > 24) _cache.clear();
    _cache[key] = painters;
    return painters;
  }

  @override
  bool shouldRepaint(covariant _AsciiBackgroundPainter oldDelegate) =>
      oldDelegate.design != design ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.lineHeight != lineHeight;
}
