#if os(macOS)
import AppKit
import SwiftUI
import MermaidRender

private func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255,
            green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

enum Paper: String, CaseIterable, Sendable {
    case system = "跟随系统", white = "素白", warm = "暖纸", night = "夜读"

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .night: .dark
        case .white, .warm: .light
        }
    }

    func isDark(_ system: ColorScheme) -> Bool { (scheme ?? system) == .dark }

    // 固定纸色也固定文字、代码和控件的对比度，只有「跟随系统」使用动态颜色。
    private func tone(_ white: Int, _ warm: Int, _ night: Int) -> Color {
        switch self {
        case .white: Color(nsColor: color(white))
        case .warm: Color(nsColor: color(warm))
        case .night: Color(nsColor: color(night))
        case .system:
            Color(nsColor: NSColor(name: nil) { appearance in
                color(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? night : white)
            })
        }
    }

    var background: Color            { tone(0xFFFFFF, 0xFBF5E8, 0x181C22) }
    var surface: Color               { tone(0xF6F8FA, 0xF5EEDC, 0x20262F) }
    var elevatedSurface: Color       { tone(0xFFFFFF, 0xFFFBF1, 0x2B323D) }
    var sidebarBackground: Color     { tone(0xF6F7F9, 0xF3EBD9, 0x14181D) }
    var border: Color                { tone(0xDCE1E7, 0xE1D6BF, 0x38424E) }
    var ink: Color                   { tone(0x202731, 0x382F27, 0xE6EAF0) }
    var secondaryInk: Color          { tone(0x606D7B, 0x74634F, 0xA7B4C4) }
    var accent: Color                { tone(0x186BB8, 0x99551C, 0x8AC6FF) }
    var inlineCodeBackground: Color  { tone(0xEEF1F5, 0xEFE5D0, 0x303947) }
    var quoteSurface: Color          { tone(0xF4F8FB, 0xF6EDDB, 0x202B36) }
    var quoteBar: Color              { tone(0x819FB9, 0xB18351, 0x7DA5CE) }
    var tableHeaderBackground: Color { tone(0xEEF2F6, 0xEDE3CC, 0x2C3542) }
    var tableStripeBackground: Color { tone(0xF8FAFC, 0xF7F0E1, 0x1E242C) }
    var syntaxKeyword: Color         { tone(0x9144A0, 0x923858, 0xD8A6F7) }
    var syntaxString: Color          { tone(0x11664F, 0x426329, 0x91D6B4) }
    var syntaxComment: Color         { tone(0x5E6F7C, 0x75674F, 0xA1ADBC) }
    var syntaxNumber: Color          { tone(0xA34015, 0x9B4718, 0xF4B273) }
}

enum DiagramPalette: String, CaseIterable, Sendable {
    case auto, jade, ink, blue, original
    var title: String {
        switch self {
        case .auto: "跟随页面"
        case .jade: "青瓷"
        case .ink: "墨色"
        case .blue: "蓝图"
        case .original: "Mermaid 原色"
        }
    }
    func theme(dark: Bool) -> DiagramTheme {
        let colors: [Int], canvas: Int, ink: Int, night: Bool
        switch self {
        case .auto: return DiagramTheme(prefersDark: dark)
        case .jade:
            (canvas, ink, night) = (0xF1F8F4, 0x183F3B, false)
            colors = [0x168373, 0x5887AA, 0xAD823A, 0x9876AB, 0xC86448]
        case .ink:
            (canvas, ink, night) = (0x1C2228, 0xF1EEE6, true)
            colors = [0xA6C8D0, 0xDAB881, 0x93C5A5, 0xB4ACCE, 0xEB9D91]
        case .blue:
            (canvas, ink, night) = (0x102F54, 0xE0F3FF, true)
            colors = [0x61CFFF, 0xB8D6FF, 0x67E2D6, 0xFBD18D, 0xB9B4FF]
        case .original:
            (canvas, ink, night) = (0xFFFFFF, 0x333333, false)
            colors = [0x9370DB, 0xC8BB40, 0x80AD96, 0xE08E82, 0x76ACDB]
        }
        let foreground = color(ink)
        return DiagramTheme(ink: foreground, secondaryTextColor: foreground.withAlphaComponent(0.76),
                            tertiaryTextColor: foreground.withAlphaComponent(0.61), canvas: color(canvas),
                            accent: color(colors[0]), hairline: foreground.withAlphaComponent(0.20),
                            prefersDark: night, palette: colors.map(color))
    }
}
enum DiagramLayoutMode: String { case auto, author }
#endif
