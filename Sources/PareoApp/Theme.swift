#if os(macOS)
import AppKit
import SwiftUI
import MermaidRender
import PareoCore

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
    case system = "跟随系统"
    case githubLight = "GitHub Light"
    case xcodeLight = "Xcode Light"
    case solarizedLight = "Solarized Light"
    case githubDark = "GitHub Dark"
    case oneDarkPro = "One Dark Pro"
    case tokyoNight = "Tokyo Night"
    case dracula = "Dracula"

    static let lightThemes: [Paper] = [.githubLight, .xcodeLight, .solarizedLight]
    static let darkThemes: [Paper] = [.githubDark, .oneDarkPro, .tokyoNight, .dracula]

    static func fromStored(_ raw: String) -> Paper? {
        switch raw {
        case "素白": .githubLight
        case "暖纸": .solarizedLight
        case "夜读": .githubDark
        default: Paper(rawValue: raw)
        }
    }

    func resolved(for scheme: ColorScheme) -> Paper {
        self == .system ? (scheme == .dark ? .githubDark : .githubLight) : self
    }

    var scheme: ColorScheme? {
        self == .system ? nil : (Self.darkThemes.contains(self) ? .dark : .light)
    }

    func isDark(_ system: ColorScheme) -> Bool { (scheme ?? system) == .dark }

    var isDarkTheme: Bool {
        if let scheme { return scheme == .dark }
        // Diagram rendering runs off the main actor with an already resolved paper.
        guard Thread.isMainThread else {
            return NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        return MainActor.assumeIsolated {
            NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
    }

    private func tone(_ githubLight: Int, _ xcodeLight: Int, _ solarizedLight: Int,
                      _ githubDark: Int, _ oneDarkPro: Int, _ tokyoNight: Int, _ dracula: Int) -> Color {
        let hex: Int
        switch self {
        case .githubLight: hex = githubLight
        case .xcodeLight: hex = xcodeLight
        case .solarizedLight: hex = solarizedLight
        case .githubDark: hex = githubDark
        case .oneDarkPro: hex = oneDarkPro
        case .tokyoNight: hex = tokyoNight
        case .dracula: hex = dracula
        case .system:
            return Color(nsColor: NSColor(name: nil) { appearance in
                color(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? githubDark : githubLight)
            })
        }
        return Color(nsColor: color(hex))
    }

    //                                  GitHub L  Xcode L   Solarized GitHub D  One Dark  Tokyo     Dracula
    var background: Color           { tone(0xFFFFFF, 0xFFFFFF, 0xFDF6E3, 0x0D1117, 0x282C34, 0x1A1B26, 0x282A36) }
    var ink: Color                  { tone(0x1F2328, 0x000000, 0x40545B, 0xE6EDF3, 0xB3BAC8, 0xC0CAF5, 0xF8F8F2) }
    var muted: Color                { tone(0x59636E, 0x51565F, 0x51656E, 0x9198A1, 0x9098A9, 0x9099C0, 0xAEB7DA) }
    var rule: Color                 { tone(0xD1D9E0, 0xCECFD2, 0xD4CEBA, 0x30363D, 0x3E4451, 0x333649, 0x44475A) }
    var surface: Color              { tone(0xF6F8FA, 0xF5F5F7, 0xEEE8D5, 0x161B22, 0x21252B, 0x16161E, 0x21222C) }
    var elevatedSurface: Color      { tone(0xEAEFF2, 0xE8E8EA, 0xE7E0CB, 0x21262D, 0x2C313A, 0x24283B, 0x343746) }
    var link: Color                 { tone(0x0969DA, 0x0000FF, 0x196B9F, 0x58A6FF, 0x61AFEF, 0x7AA2F7, 0x8BE9FD) }
    var quoteBar: Color             { tone(0x57606A, 0x5D6C77, 0x487369, 0x8B949E, 0x98C379, 0x7DCFFF, 0xBD93F9) }
    var searchNormal: Color         { tone(0xFFF8C5, 0xFFEFA3, 0xF8E99C, 0x443500, 0x46402A, 0x3A3554, 0x453B58) }
    var searchCurrent: Color        { tone(0xFFD33D, 0xFFCB4D, 0xEFC366, 0x694D16, 0x514121, 0x534070, 0x644E7E) }
    var inlineCodeBackground: Color { tone(0xEFF1F3, 0xEFEFF4, 0xEEE8D5, 0x21262D, 0x333842, 0x292E42, 0x44475A) }
    var inlineCodeInk: Color        { tone(0x953800, 0x804FB8, 0xA53262, 0xFFA657, 0xE5C07B, 0xFF9E64, 0xF1FA8C) }
    var syntaxKeyword: Color        { tone(0xCF222E, 0xAD3DA4, 0x5F6F00, 0xFF7B72, 0xC678DD, 0xBB9AF7, 0xFF79C6) }
    var syntaxString: Color         { tone(0x0A3069, 0xD12F1B, 0x15756C, 0xA5D6FF, 0x98C379, 0x9ECE6A, 0xF1FA8C) }
    var syntaxComment: Color        { tone(0x59636E, 0x5D6C79, 0x687D80, 0x8B949E, 0x7A8394, 0x737EAC, 0x768AC0) }
    var syntaxNumber: Color         { tone(0x0550AE, 0x272AD8, 0xBE2C74, 0x79C0FF, 0xD19A66, 0xFF9E64, 0xBD93F9) }
    var syntaxType: Color           { tone(0x953800, 0x3F6E74, 0x826200, 0xFFA657, 0xE5C07B, 0x2AC3DE, 0x8BE9FD) }
    var syntaxFunction: Color       { tone(0x6639BA, 0x326D74, 0x1A679C, 0xD2A8FF, 0x61AFEF, 0x7AA2F7, 0x50FA7B) }
    var syntaxProperty: Color       { tone(0x0550AE, 0x703DAA, 0xB44213, 0x79C0FF, 0xE06C75, 0x73DACA, 0xFFB86C) }

    var border: Color { rule }
    var secondaryInk: Color { muted }
    var accent: Color { link }

    func syntaxColor(for kind: CodeToken.Kind) -> Color {
        switch kind {
        case .plain: ink
        case .keyword: syntaxKeyword
        case .string: syntaxString
        case .comment: syntaxComment
        case .number: syntaxNumber
        case .type: syntaxType
        case .function: syntaxFunction
        case .property: syntaxProperty
        }
    }

    func highlightedCode(_ source: String, language: String) -> AttributedString {
        var output = AttributedString()
        for token in Syntax.tokens(source, language: language) {
            var fragment = AttributedString(token.text)
            fragment.foregroundColor = syntaxColor(for: token.kind)
            output += fragment
        }
        return output
    }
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
            let paper = paper.resolved(for: dark ? .dark : .light)
            let muted = NSColor(paper.muted)
            return DiagramTheme(ink: NSColor(paper.ink), secondaryTextColor: muted,
                                tertiaryTextColor: muted, canvas: NSColor(paper.background),
                                accent: NSColor(paper.link), hairline: NSColor(paper.rule),
                                prefersDark: paper.isDarkTheme)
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
