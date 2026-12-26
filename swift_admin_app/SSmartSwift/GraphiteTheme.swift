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
    /// through every card at the same strength.
    static let patternCardAlpha = 0.42
    static let cardAlpha = 0.82
    static let floatingAlpha = 0.50
    static let cardRadius: CGFloat = 16

    static var cardGradient: LinearGradient {
        LinearGradient(
            colors: [cardStart.opacity(patternCardAlpha), cardEnd.opacity(patternCardAlpha)],
            startPoint: .top, endPoint: .bottom)
    }
}

struct GraphiteCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Graphite.cardGradient)
            .clipShape(RoundedRectangle(cornerRadius: Graphite.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: Graphite.cardRadius)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1))
    }
}

extension View {
    func graphiteCard() -> some View { modifier(GraphiteCard()) }
}

/// ASCII wave background — the Flutter app's signature layer, drawn
/// once per size (static, no per-frame cost while scrolling).
struct AsciiBackground: View {
    var body: some View {
        Canvas { context, size in
            let chars: [Character] = [" ", ".", ":", "-", "=", "+", "*", "#", "%", "@"]
            let stepX: CGFloat = 14
            let stepY: CGFloat = 18
            var y: CGFloat = 0
            while y < size.height {
                var x: CGFloat = 0
                while x < size.width {
                    let wave = sin(Double(x) / 90.0 + Double(y) / 140.0)
                        + sin(Double(x) / 47.0 - Double(y) / 210.0)
                    let level = Int(((wave + 2) / 4) * Double(chars.count - 1))
                    let ch = chars[max(0, min(chars.count - 1, level))]
                    if ch != " " {
                        context.draw(
                            Text(String(ch))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(Graphite.platinum.opacity(0.10)),
                            at: CGPoint(x: x, y: y))
                    }
                    x += stepX
                }
                y += stepY
            }
        }
        .background(Graphite.deep)
        .ignoresSafeArea()
    }
}
