import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:ssmart_pos_admin/core/theme/ascii_wave_background.dart';

/// Semantic direction of a delta indicator.
/// up = good (green), down = bad (red), flat = neutral (gray),
/// none = no directional indicator (plain caption text).
enum DeltaDirection { up, down, flat, none }

/// Noir Graphite theme — the "Option K (refined)" premium dashboard identity.
/// True monochrome: platinum on true black. Bold type does the talking:
/// heavy serif numerals, wide-tracked eyebrows, hairline rules.
/// Color appears only with semantic meaning: green = good (money in, paid,
/// positive), red = bad (dues, money out, negative). Never decoration.
///
/// Supersedes ExecutiveTheme (champagne gold on navy), removed 2026-10-05.
class GraphiteTheme {
  // --- Palette: true monochrome ---
  static const Color graphiteDeep = Color(0xFF0A0A0B); // screen background
  static const Color graphiteCard = Color(0xFF17171A); // hero gradient start
  static const Color graphiteCardEnd = Color(0xFF101012); // hero gradient end
  static const Color platinum = Color(0xFFEDEDEA); // primary accent
  static const Color platinumLight = Color(0xFFFFFFFF); // bright highlights
  static const Color platinumDeep = Color(0xFF8E8E93); // deep platinum shadows
  static const Color platinumFaint = Color(0x14EDEDEA); // ~8% platinum wash

  static const Color ink = Color(0xFFF5F5F4); // near-white text
  static const Color slate = Color(0xFF8E8E93); // secondary text
  static const Color slateDim = Color(0xFF6E6E72); // tertiary text

  static const Color cardSurface = Color(0x08FFFFFF); // ~3% white cards
  static const Color cardBorder = Color(0x14FFFFFF); // ~8% white borders
  static const Color cardBorderHi = Color(0x28FFFFFF); // ~16% white borders (highlight)
  static const Color platinumBorder = Color(0x21EDEDEA); // ~13% platinum border

  /// Functional-only colors. The theme itself is near-monochrome; these exist
  /// solely for semantic meaning across the app — never decoration.
  ///   green = good  → money in, paid, received, healthy, positive deltas
  ///   red   = bad   → money owed/out, dues, expenses, negative deltas
  static const Color errorRed = Color(0xFFF87171);

  // --- Debt/due red family (khata, payables, negative semantics) ---
  /// Red used for debt/due accents (khata, payables). Semantic red = bad.
  static const Color redAccent = Color(0xFFE63946);
  /// Brighter red for large due numerals so they stay luminous on black.
  static const Color redBright = Color(0xFFFF4D5E);
  /// Soft red for secondary due labels (readable, not neon).
  static const Color redSoft = Color(0xFFF2727E);

  /// Semantic green: revenue, collections, paid, received, positive deltas.
  static const Color success = Color(0xFF10B981);

  /// Semantic red: dues, payables, expenses out, negative deltas.
  static const Color danger = Color(0xFFEF4444);

  // --- Hero gradient (revenue card) ---
  static const LinearGradient heroGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [graphiteCard, graphiteCardEnd],
  );

  // --- One surface system (v2.7.218) ---
  /// The user compared screens on video and found gradient, blur and
  /// transparency uneven: card fills ran 70% (GlassCard) / 88%
  /// (customers) / 100% flat (vendors, expenses, hero), the pill sat
  /// at 45% while floating buttons and the POS cart bar sat at 55%,
  /// and nothing blurred. These named tokens are now the ONLY
  /// surface alphas in the app — no per-screen magic numbers.
  ///
  /// Cards: hero gradient stops at [cardAlpha] everywhere, so the
  /// ASCII background reads through every card at the same strength.
  /// This is the pattern-behind-cards look (v2.7.219–.228).
  static const double cardAlpha = 0.82;

  /// Pattern inside cards (owner, 2026-12-18, mockup B: artwork
  /// inside cards + background as one continuous picture, on/off
  /// in Settings, default ON). Card gradient stops drop to this
  /// alpha so the single screen-fixed ASCII layer shows through
  /// the cards at readable strength — same artwork, perfectly
  /// aligned across card boundaries, no per-card painting, scroll
  /// cost unchanged. Figures stay readable: the ink itself is
  /// faint (~19% max) and the hairline/shadow still define cards.
  static const double patternCardAlpha = 0.42;

  /// The card alpha in force right now, per the owner's toggle.
  /// OFF returns exactly [cardAlpha] (the v2.7.228 look).
  static double get effectiveCardAlpha =>
      AsciiBackgroundSettings.patternInCards.value
          ? patternCardAlpha
          : cardAlpha;

  /// Sheets/dialogs/modals: denser, still the same gradient family.
  static const double modalAlpha = 0.90;

  /// Floating bars: bottom pill, floating Add/Log/New buttons, POS
  /// cart bar. One alpha, backdrop-blurred (see FrostedSurface).
  static const double floatingAlpha = 0.50;

  /// Search fields and text inputs.
  static const double inputAlpha = 0.65;

  /// Unselected chips/filters.
  static const double chipAlpha = 0.65;

  /// Backdrop blur behind floating bars only. Cards in scrolling
  /// lists never blur (per-frame GPU cost, .209 performance); the
  /// pill/buttons/cart bar are small, fixed, and RepaintBoundary'd.
  static const double frostBlurSigma = 8; // v2.7.234: cheaper blur, same frosted look

  /// List-card corner radius, everywhere.
  static const double cardRadius = 16;

  /// The card gradient: hero stops/direction at
  /// [effectiveCardAlpha] — [patternCardAlpha] while pattern-in-
  /// cards is on, [cardAlpha] when off. Every card surface in the
  /// app resolves through here, so the toggle is app-wide by
  /// construction; screens register with PatternInCardsScope to
  /// rebuild the moment it flips.
  static LinearGradient get cardGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          graphiteCard.withValues(alpha: effectiveCardAlpha),
          graphiteCardEnd.withValues(alpha: effectiveCardAlpha),
        ],
      );

  /// Modal/sheet gradient: same stops at [modalAlpha].
  static LinearGradient get modalGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          graphiteCard.withValues(alpha: modalAlpha),
          graphiteCardEnd.withValues(alpha: modalAlpha),
        ],
      );

  /// Search/input fill.
  static Color get inputFill => graphiteCard.withValues(alpha: inputAlpha);

  /// Unselected chip fill.
  static Color get chipFill => graphiteCard.withValues(alpha: chipAlpha);

  /// Dialog/sheet flat fill where a gradient can't apply
  /// (AlertDialog backgroundColor): modal alpha, same family.
  static Color get modalFill => graphiteCard.withValues(alpha: modalAlpha);

  /// The one list-card decoration: gradient, hairline, radius.
  /// [borderColor] overrides only for semantic accents (pending
  /// amber, alert red) — fill/gradient/radius never vary.
  static BoxDecoration surfaceCardDecoration({
    double radius = cardRadius,
    Color? borderColor,
  }) =>
      BoxDecoration(
        gradient: cardGradient,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? cardBorder, width: 1),
      );

  // --- Text styles: bold is the brand ---
  /// Big bold grotesque-sans revenue numeral — the signature graphite look.
  /// Inter ExtraBold reads like a professional Arial/Helvetica bold:
  /// confident, neutral, tabular. (Previously Playfair serif.)
  /// Explicit line height so tall ascenders are never clipped by
  /// the line box on any device.
  static TextStyle get heroAmount => GoogleFonts.inter(
        fontSize: 48,
        fontWeight: FontWeight.w800,
        color: platinumLight,
        letterSpacing: -1.0,
        height: 1.15,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle get heroCurrency => GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: slate,
        letterSpacing: 2.0,
      );

  /// Wide-tracked eyebrow over the hero numeral.
  static TextStyle get eyebrow => GoogleFonts.inter(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: slate,
        letterSpacing: 3.2,
      );

  /// Section label, always paired with a hairline rule (see sectionHeader).
  static TextStyle get sectionLabel => GoogleFonts.inter(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: slate,
        letterSpacing: 2.8,
      );

  static TextStyle get metricValue => GoogleFonts.inter(
        fontSize: 24,
        fontWeight: FontWeight.w800,
        color: ink,
        letterSpacing: -0.5,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle get metricLabel => GoogleFonts.inter(
        fontSize: 9,
        fontWeight: FontWeight.w700,
        color: slate,
        letterSpacing: 2.2,
      );

  static TextStyle get deltaUp => GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: success,
      );

  static TextStyle get deltaDown => GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: danger,
      );

  /// Flat delta (0.0%) — neutral, neither good nor bad.
  static TextStyle get deltaFlat => GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: slateDim,
      );

  static TextStyle get bodyStrong => GoogleFonts.inter(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: ink,
        letterSpacing: 0.2,
      );

  static TextStyle get body => GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: ink,
      );

  static TextStyle get screenTitle => GoogleFonts.inter(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: ink,
        letterSpacing: -0.4,
      );

  static TextStyle get caption => GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: slate,
      );

  static TextStyle get captionPlatinum => GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: platinum,
        letterSpacing: 0.4,
      );

  static TextStyle get overlinePlatinum => GoogleFonts.inter(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: platinum,
        letterSpacing: 1.8,
      );

  static TextStyle get monoText => GoogleFonts.jetBrainsMono(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: slate,
      );

  // --- Screen ambience ---
  /// True-black screen base for graphite surfaces.
  static const Color screenBase = Color(0xFF070708);

  /// Ambient platinum aura stops for background meshes (top glow).
  static List<Color> get auraTop => [
        platinum.withValues(alpha: 0.07),
        platinumDeep.withValues(alpha: 0.04),
        Colors.transparent,
      ];

  /// Ambient platinum aura stops for background meshes (bottom glow).
  static List<Color> get auraBottom => [
        platinumDeep.withValues(alpha: 0.05),
        Colors.transparent,
      ];

  // --- Components ---
  /// Hairline platinum divider (gradient fading at both ends).
  static BoxDecoration get platinumDivider => BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.transparent,
            platinum.withValues(alpha: 0.35),
            Colors.transparent,
          ],
        ),
      );

  /// Section header: bold tracked label with a hairline rule running off it.
  static Widget sectionHeader(String label, {Widget? trailing}) {
    return Row(
      children: [
        Text(label.toUpperCase(), style: GraphiteTheme.sectionLabel),
        const SizedBox(width: 12),
        Expanded(
          child: Container(height: 1, color: platinum.withValues(alpha: 0.1)),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 12),
          trailing,
        ],
      ],
    );
  }

  /// Outlined platinum pill (chips, filters, payment badges).
  static BoxDecoration pillDecoration({bool filled = false}) =>
      BoxDecoration(
        color: filled ? platinum : platinumFaint,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: platinum.withValues(alpha: filled ? 0.0 : 0.45),
        ),
      );

  static TextStyle pillText({bool filled = false}) =>
      GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        color: filled ? graphiteDeep : platinumLight,
        letterSpacing: 0.3,
      );

  /// Platinum glow shadow for primary buttons / FAB.
  static List<BoxShadow> get platinumGlow => [
        BoxShadow(
          color: platinum.withValues(alpha: 0.22),
          blurRadius: 20,
          offset: const Offset(0, 6),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.5),
          blurRadius: 14,
          offset: const Offset(0, 4),
        ),
      ];

  /// Shimmer sweep gradient for loading states.
  static LinearGradient get shimmerGradient => LinearGradient(
        colors: [
          cardSurface,
          platinum.withValues(alpha: 0.1),
          cardSurface,
        ],
        stops: const [0.35, 0.5, 0.65],
      );

  // --- Shared decorations ---
  static BoxDecoration get cardDecoration => BoxDecoration(
        // v2.7.218: same gradient + alpha as every other card
        // (was a flat 3% white wash, unlike the hero gradient).
        gradient: cardGradient,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cardBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
          BoxShadow(
            color: platinum.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 1),
          ),
        ],
      );

  /// Signature hero card: dark gradient, platinum hairline, top highlight.
  static BoxDecoration get platinumCardDecoration => BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        // v2.7.218: hero stops at the shared cardAlpha, so the
        // background reads through the hero exactly as through
        // every other card. Layout/content untouched.
        gradient: cardGradient,
        border: Border.all(color: platinumBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: platinum.withValues(alpha: 0.08),
            blurRadius: 28,
            offset: const Offset(0, 6),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.6),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      );

  /// Elevated card with directional specular sheen highlight on the top edge.
  static BoxDecoration specularCardDecoration({double borderRadius = 18}) => BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: cardBorder, width: 1),
        // v2.7.218: was blue-grey stops (0xFF1E2129/0xFF13151A) at
        // full opacity; now the shared card gradient.
        gradient: cardGradient,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 18,
            offset: const Offset(0, 5),
          ),
          BoxShadow(
            color: platinum.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 1),
          ),
        ],
      );

  /// Top hairline highlight widget to overlay inside cards for specular bevel look.
  static Widget get cardSpecularHighlight => Container(
        height: 1,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              Colors.transparent,
              platinum.withValues(alpha: 0.35),
              Colors.transparent,
            ],
            stops: const [0.0, 0.5, 1.0],
          ),
        ),
      );

  /// Primary action button: platinum gradient, black text.
  static BoxDecoration get primaryButtonDecoration => BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [platinumLight, Color(0xFFD9D9DC)],
        ),
        boxShadow: platinumGlow,
      );

  /// Floating action button surface (v2.7.217): translucent graphite
  /// like the dashboard pill, so the ASCII background shows through
  /// and floating buttons match the dashboard theme instead of the
  /// opaque white primary-button slab. Platinum glyph/text on top.
  static BoxDecoration get floatingButtonDecoration => BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        // v2.7.218: shared floatingAlpha (pill/buttons/cart bar
        // one transparency), backdrop-blurred via FrostedSurface
        // at the call sites.
        color: graphiteCard.withValues(alpha: floatingAlpha),
        border: Border.all(color: cardBorderHi),
      );

  static TextStyle get floatingButtonText => GoogleFonts.inter(
        fontSize: 15,
        fontWeight: FontWeight.w800,
        color: platinum,
        letterSpacing: 0.3,
      );

  static TextStyle get primaryButtonText => GoogleFonts.inter(
        fontSize: 15,
        fontWeight: FontWeight.w800,
        color: graphiteDeep,
        letterSpacing: 0.3,
      );
}
