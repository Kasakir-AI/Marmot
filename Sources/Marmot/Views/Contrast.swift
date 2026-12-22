import SwiftUI
import AppKit

/// Label color and fill opacity for treemap cells and sidebar tiles.
/// Picks black or white from the fill that is actually drawn, so labels
/// meet WCAG AA in light and dark mode.
enum Contrast {

    struct RGB: Equatable {
        var r: Double
        var g: Double
        var b: Double
    }

    static let darkLabel = RGB(r: 0, g: 0, b: 0)
    static let lightLabel = RGB(r: 1, g: 1, b: 1)
    static let lightBackground = RGB(r: 0.95, g: 0.95, b: 0.96)
    static let darkBackground = RGB(r: 0.11, g: 0.11, b: 0.12)

    /// WCAG relative luminance.
    static func luminance(_ c: RGB) -> Double {
        func channel(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
    }

    static func contrastRatio(_ a: RGB, _ b: RGB) -> Double {
        let l1 = luminance(a), l2 = luminance(b)
        let lighter = max(l1, l2), darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// True when black text reads better on this fill than white text.
    static func prefersDarkLabel(on fill: RGB) -> Bool {
        contrastRatio(darkLabel, fill) >= contrastRatio(lightLabel, fill)
    }

    /// Blend a fill over a background at the given opacity.
    static func composite(fill: RGB, opacity: Double, over background: RGB) -> RGB {
        let o = min(max(opacity, 0), 1)
        return RGB(r: fill.r * o + background.r * (1 - o),
                   g: fill.g * o + background.g * (1 - o),
                   b: fill.b * o + background.b * (1 - o))
    }

    static func shownFill(_ fill: Color, opacity: Double, darkMode: Bool) -> RGB {
        composite(fill: rgb(of: fill),
                  opacity: opacity,
                  over: darkMode ? darkBackground : lightBackground)
    }

    static func labelColor(on fill: Color, opacity: Double = 1, darkMode: Bool = false) -> Color {
        prefersDarkLabel(on: shownFill(fill, opacity: opacity, darkMode: darkMode))
            ? .black : .white
    }

    static func rgb(of color: Color) -> RGB {
        let ns = NSColor(color)
        guard let converted = ns.usingColorSpace(.sRGB) else {
            return RGB(r: 0.5, g: 0.5, b: 0.5)
        }
        return RGB(r: Double(converted.redComponent),
                   g: Double(converted.greenComponent),
                   b: Double(converted.blueComponent))
    }
}
