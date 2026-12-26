import SwiftUI

/// Noir Graphite design tokens — ported 1:1 from the Flutter app's
/// GraphiteTheme (flutter_admin_app/lib/core/theme/graphite_theme.dart).
/// True monochrome: platinum on true black. Green = good, red = bad,
/// never decoration.
enum Graphite {
    static let deep = Color(red: 0x0A / 255, green: 0x0A / 255, blue: 0x0B / 255)
    static let cardStart = Color(red: 0x17 / 255, green: 0x17 / 255, blue: 0x1A / 255)
    static let cardEnd = Color(red: 0x10 / 255, green: 0x10 / 255, blue: 0x12 / 255)
    static let platinum = Color(red: 0xED / 255, green: 0xED / 255, blue: 0xEA / 255)
    static let ink = Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF4 / 255)
    static let slate = Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255)
    static let success = Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)
    static let danger = Color(red: 0xEF / 255, green: 0x44 / 255, blue: 0x44 / 255)
    static let redAccent = Color(red: 0xE6 / 255, green: 0x39 / 255, blue: 0x46 / 255)

    /// Pattern-in-cards alpha (Flutter patternCardAlpha, default ON):
    /// card gradient stops drop so the screen-fixed ASCII layer shows
    /// through every card at the same strength. Phase 5: the toggle
    /// in Settings → Background designs flips this live.
    static let patternCardAlpha = 0.42
    static let cardAlpha = 0.82
    static let floatingAlpha = 0.50
    static let cardRadius: CGFloat = 16

    static func cardGradient(patternInCards: Bool) -> LinearGradient {
        let alpha = patternInCards ? patternCardAlpha : cardAlpha
        return LinearGradient(
            colors: [cardStart.opacity(alpha), cardEnd.opacity(alpha)],
            startPoint: .top, endPoint: .bottom)
    }
}

/// Appearance storage keys — same names as Flutter's
/// AsciiBackgroundSettings, so the choice means the same design.
enum AppearanceKeys {
    static let design = "sspos_ascii_background_design"
    static let patternInCards = "sspos_ascii_pattern_in_cards"
}

struct GraphiteCard: ViewModifier {
    @AppStorage(AppearanceKeys.patternInCards)
    private var patternInCards = true
    @AppStorage("card_style") private var cardStyle = "pattern"
    func body(content: Content) -> some View {
        content
            .background(Graphite.cardGradient(
                patternInCards: cardStyle == "solid" ? false
                    : cardStyle == "glass" ? true : patternInCards))
            .clipShape(RoundedRectangle(cornerRadius: Graphite.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Graphite.cardRadius)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

extension View {
    func graphiteCard() -> some View { modifier(GraphiteCard()) }
}

extension AsciiInk {
    var color: Color { Color(red: r, green: g, blue: b).opacity(a) }
}

/// ASCII background — Phase 5: the full Flutter catalogue (100+
/// designs, same ids/fields/inks via AsciiCatalogue), picked in
/// Settings → Background designs and applied behind every screen.
/// Static per size, never animated, so scrolling never pays for it.
struct AsciiBackground: View {
    @AppStorage(AppearanceKeys.design) private var designId = "waves"
    @AppStorage("wallpaper_on") private var wallpaperOn = true
    /// Preview override for the designs picker (nil = chosen design).
    var previewEntry: AsciiDesignEntry?

    var body: some View {
        // Row-text rendering, NOT per-glyph Canvas: v0.5.2 drew
        // ~2,800 Canvas Text glyphs on the first frame — fine in
        // simulator, watchdog-killed on device. One Text per row
        // (~60) is cheap and keeps the ASCII pattern.
        let entry = previewEntry ?? AsciiCatalogue.byId(designId)
        GeometryReader { geo in
            ZStack {
                Graphite.deep
                if wallpaperOn && !entry.isOff {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(Self.rows(entry: entry, size: geo.size)
                                        .enumerated()),
                                id: \.offset) { _, row in
                            Text(row)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(entry.ink.color)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: .topLeading)
                    .clipped()
                }
            }
        }
        .ignoresSafeArea(previewEntry == nil ? .all : [])
    }

    static func rows(entry: AsciiDesignEntry, size: CGSize) -> [String] {
        if let art = entry.artLines { return art }
        let cols = max(1, min(90, Int(size.width / 6)))
        let rows = max(1, min(80, Int(size.height / 13)))
        if entry.fieldId == "text_repeat" {
            return AsciiCatalogue.lines(entry: entry, cols: cols, rows: rows)
        }
        let chars = Array(entry.chars.isEmpty ? " " : entry.chars)
        return (0..<rows).map { row in
            var line = ""
            line.reserveCapacity(cols)
            for col in 0..<cols {
                let b = AsciiCatalogue.brightness(
                    fieldId: entry.fieldId,
                    x: Double(col) / Double(cols),
                    y: Double(row) / Double(rows),
                    col: col, row: row)
                let safe = b.isFinite ? min(1, max(0, b)) : 0
                let idx = min(chars.count - 1,
                              max(0, Int(safe * Double(chars.count))))
                line.append(chars[idx])
            }
            return line
        }
    }

    static func draw(entry: AsciiDesignEntry,
                     context: inout GraphicsContext, size: CGSize) {
        if entry.isOff { return }
        if let art = entry.artLines {
            // Monogram watermark: scaled/centred art block.
            let fontSize = min(size.width / 9, size.height / 7)
            let lineHeight = fontSize * 1.15
            let totalHeight = lineHeight * CGFloat(art.count)
            var y = (size.height - totalHeight) / 2
            for line in art {
                context.draw(
                    Text(line)
                        .font(.system(size: fontSize,
                                      design: .monospaced).bold())
                        .foregroundColor(entry.ink.color),
                    at: CGPoint(x: size.width / 2, y: y),
                    anchor: .center)
                y += lineHeight
            }
            return
        }
        let stepX: CGFloat = 9
        let stepY: CGFloat = 13
        let cols = max(1, Int(size.width / stepX))
        let rows = max(1, Int(size.height / stepY))
        let chars = Array(entry.chars.isEmpty ? " " : entry.chars)
        let lines = entry.fieldId == "text_repeat"
            ? AsciiCatalogue.lines(entry: entry, cols: cols, rows: rows)
            : nil
        for row in 0..<rows {
            for col in 0..<cols {
                let brightness = AsciiCatalogue.brightness(
                    fieldId: entry.fieldId,
                    x: Double(col) / Double(cols),
                    y: Double(row) / Double(rows),
                    col: col, row: row)
                let ch: Character
                if let lines {
                    let line = Array(lines[row])
                    ch = col < line.count ? line[col] : " "
                } else {
                    let safe = brightness.isFinite
                        ? min(1, max(0, brightness)) : 0
                    let index = min(chars.count - 1,
                                    max(0, Int(safe
                                               * Double(chars.count))))
                    ch = chars[index]
                }
                if ch == " " { continue }
                let ink = entry.legacyInk
                    ?? entry.scheme.color(brightness: brightness)
                context.draw(
                    Text(String(ch))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(ink.color),
                    at: CGPoint(x: CGFloat(col) * stepX + stepX / 2,
                                y: CGFloat(row) * stepY + stepY / 2))
            }
        }
    }
}
