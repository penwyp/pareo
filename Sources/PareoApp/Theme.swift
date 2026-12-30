#if os(macOS)
import AppKit
import SwiftUI
import MermaidRender

private func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255,
            green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

enum ReadingColumnWidth: Double, CaseIterable, Sendable {
    case reading = 820, technical = 1000, full = 0

    var title: String {
        switch self {
        case .reading: "阅读"
        case .technical: "技术"
        case .full: "全宽"
        }
    }
}

enum ReadingFontFamily: String, CaseIterable, Sendable {
    case sans, serif, mono

    var design: Font.Design {
        switch self {
        case .sans: .default
        case .serif: .serif
        case .mono: .monospaced
        }
    }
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

    // Only document content and the two reading samples use this palette.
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

    var background: Color    { tone(0xFCFCFD, 0xF5F0E5, 0x15171B) }
    var ink: Color           { tone(0x202124, 0x2C2922, 0xE7E9ED) }
    var muted: Color         { tone(0x62666D, 0x686050, 0xA5ABB6) }
    var rule: Color          { tone(0xDADCE1, 0xD8CFBD, 0x353A43) }
    var surface: Color       { tone(0xF1F3F5, 0xEBE3D3, 0x22262E) }
    var link: Color          { tone(0x145BBB, 0x235B92, 0x8AB9FF) }
    var quoteBar: Color      { tone(0x637FAD, 0x8D7854, 0x9BAEC9) }
    var searchNormal: Color  { tone(0xFFE6A1, 0xF4DB9A, 0x564C25) }
    var searchCurrent: Color { tone(0xF5BD55, 0xE7A84E, 0x855D25) }

    var border: Color                { rule }
    var secondaryInk: Color          { muted }
    var accent: Color                { link }
    var inlineCodeBackground: Color  { surface }
    var quoteSurface: Color          { background }
    var tableHeaderBackground: Color { surface }
    var tableStripeBackground: Color { surface }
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
    func theme(dark: Bool, paper: Paper = .system) -> DiagramTheme {
        let colors: [Int], canvas: Int, ink: Int, night: Bool
        switch self {
        case .auto:
            guard paper != .system else { return DiagramTheme(prefersDark: dark) }
            let muted = NSColor(paper.muted)
            return DiagramTheme(ink: NSColor(paper.ink), secondaryTextColor: muted,
                                tertiaryTextColor: muted, canvas: NSColor(paper.background),
                                accent: NSColor(paper.link), hairline: NSColor(paper.rule),
                                prefersDark: paper == .night)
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
enum DiagramLayoutMode: String, Sendable { case auto, author }
#endif
