#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import PareoApp

@MainActor struct PreferencesTests {
    private func contrast(_ foreground: Color, _ background: Color) throws -> Double {
        func luminance(_ color: Color) throws -> Double {
            let rgb = try #require(NSColor(color).usingColorSpace(.sRGB))
            func linear(_ component: CGFloat) -> Double {
                let value = Double(component)
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent)
                + 0.0722 * linear(rgb.blueComponent)
        }
        let a = try luminance(foreground), b = try luminance(background)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test(arguments: Paper.lightThemes + Paper.darkThemes)
    func fixedThemeContrast(_ paper: Paper) throws {
        #expect(try contrast(paper.ink, paper.background) >= 7)
        #expect(try contrast(paper.ink, paper.surface) >= 4.5)
        #expect(try contrast(paper.muted, paper.background) >= 4.5)
        #expect(try contrast(paper.link, paper.background) >= 4.5)
        #expect(try contrast(paper.syntaxComment, paper.surface) >= 3.5)
        #expect(try contrast(paper.ink, paper.searchCurrent) >= 4.5)
        #expect(try contrast(paper.inlineCodeInk, paper.inlineCodeBackground) >= 4.5)
        #expect(paper.resolved(for: .light) == paper && paper.resolved(for: .dark) == paper)
        let dark = Paper.darkThemes.contains(paper)
        #expect(paper.isDarkTheme == dark)
        #expect(DiagramPalette.auto.theme(dark: !dark, paper: paper).prefersDark == dark)
    }

    @Test func readingPaletteUsesExactSRGBAndTracksSystemAppearance() throws {
        func rgb(_ color: Color) -> Int {
            guard let color = NSColor(color).usingColorSpace(.sRGB) else { return -1 }
            return [color.redComponent, color.greenComponent, color.blueComponent]
                .reduce(0) { ($0 << 8) + Int(($1 * 255).rounded()) }
        }
        func palette(_ paper: Paper) -> [Int] {
            [paper.background, paper.ink, paper.muted, paper.rule, paper.surface, paper.elevatedSurface,
             paper.link, paper.quoteBar, paper.searchNormal, paper.searchCurrent,
             paper.inlineCodeInk, paper.inlineCodeBackground, paper.syntaxKeyword, paper.syntaxString,
             paper.syntaxComment, paper.syntaxNumber, paper.syntaxType, paper.syntaxFunction, paper.syntaxProperty].map(rgb)
        }
        #expect(Paper.lightThemes == [.githubLight, .xcodeLight, .solarizedLight])
        #expect(Paper.darkThemes == [.githubDark, .oneDarkPro, .tokyoNight, .dracula])
        let fixedThemes = Paper.lightThemes + Paper.darkThemes
        #expect(fixedThemes.map { rgb($0.background) } ==
                [0xFFFFFF, 0xFFFFFF, 0xFDF6E3, 0x0D1117, 0x282C34, 0x1A1B26, 0x282A36])
        #expect(Set(fixedThemes.map(palette)).count == 7)
        for (appearance, fixed) in [(NSAppearance.Name.aqua, Paper.githubLight), (.darkAqua, .githubDark)] {
            let dark = appearance == .darkAqua
            #expect(Paper.system.resolved(for: dark ? .dark : .light) == fixed)
            let request = DiagramRequest(source: "", dark: dark, width: 480, automatic: true, palette: .auto)
            #expect(request.paper == fixed && request.theme.prefersDark == dark)
            let current = try #require(NSAppearance(named: appearance))
            current.performAsCurrentDrawingAppearance { #expect(palette(.system) == palette(fixed)) }
        }
    }

    @Test func themeMigrationSupportsBothStorageKeys() throws {
        let suite = "pareo.paper.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let current = "pareo.preferences.defaultPaper"
        let legacy: [(String, Paper)] = [("素白", .githubLight), ("暖纸", .solarizedLight),
                                         ("夜读", .githubDark), ("跟随系统", .system)]
        for key in ["pareo.paper", current] {
            for (raw, expected) in legacy + Paper.allCases.map({ ($0.rawValue, $0) }) {
                defaults.removeObject(forKey: current)
                defaults.set(raw, forKey: key)
                #expect(PreferencesStore(defaults: defaults).defaultPaper == expected)
                #expect(defaults.string(forKey: current) == expected.rawValue)
            }
        }
    }

    @Test func isolatedDefaultsMigrateOnceAndClampSize() throws {
        let suite = "pareo.preferences.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let clean = PreferencesStore(defaults: defaults)
        #expect(clean.startupBehavior == .restoreLast && clean.defaultSidebar == .hidden && clean.recentLimit == 100)
        #expect(clean.defaultPaper == .system && clean.defaultFontFamily == .sans && clean.defaultColumnWidth.rawValue == 820)
        #expect(clean.defaultFontSize == 16 && clean.lineHeight == 1.55)
        #expect(clean.diagramFit == .fitContainer && !clean.remoteResources)
        #expect(clean.allowEditing && clean.sourceWrap && clean.syncScrolling && clean.saveMode == .manual)

        defaults.set("暖纸", forKey: "pareo.paper")
        defaults.set(22.0, forKey: "pareo.font")
        defaults.set(760.0, forKey: "pareo.width")
        defaults.set("jade", forKey: "pareo.diagramPalette")
        defaults.set("author", forKey: "pareo.diagramLayout")
        let migrated = PreferencesStore(defaults: defaults)
        #expect(migrated.defaultPaper == .solarizedLight && migrated.defaultFontSize == 22)
        #expect(migrated.defaultColumnWidth == .reading && migrated.diagramPalette == .jade && migrated.diagramLayout == .author)
        migrated.defaultFontSize = 3
        #expect(migrated.defaultFontSize == 12)
        migrated.defaultFontSize = 62
        migrated.defaultColumnWidth = .technical
        migrated.defaultPaper = .githubDark
        migrated.recentLimit = 50
        migrated.allowEditing = false
        migrated.indentation = .fourSpaces
        let restored = PreferencesStore(defaults: defaults)
        #expect(restored.defaultPaper == .githubDark && restored.defaultFontSize == 30 && restored.defaultColumnWidth == .technical)
        #expect(restored.recentLimit == 50 && !restored.allowEditing && restored.indentation == .fourSpaces)
    }
}
#endif
