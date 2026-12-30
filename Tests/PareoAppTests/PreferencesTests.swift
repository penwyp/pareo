#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import PareoApp

@MainActor struct PreferencesTests {
    @Test func readingPaletteUsesExactSRGBAndTracksSystemAppearance() throws {
        func rgb(_ color: Color) -> Int {
            guard let color = NSColor(color).usingColorSpace(.sRGB) else { return -1 }
            return [color.redComponent, color.greenComponent, color.blueComponent]
                .reduce(0) { ($0 << 8) + Int(($1 * 255).rounded()) }
        }
        func palette(_ paper: Paper) -> [Int] {
            [paper.background, paper.ink, paper.muted, paper.rule, paper.surface, paper.link,
             paper.quoteBar, paper.searchNormal, paper.searchCurrent].map(rgb)
        }
        #expect(palette(.white) == [0xFCFCFD, 0x202124, 0x62666D, 0xDADCE1, 0xF1F3F5, 0x145BBB, 0x637FAD, 0xFFE6A1, 0xF5BD55])
        #expect(palette(.warm) == [0xF5F0E5, 0x2C2922, 0x686050, 0xD8CFBD, 0xEBE3D3, 0x235B92, 0x8D7854, 0xF4DB9A, 0xE7A84E])
        #expect(palette(.night) == [0x15171B, 0xE7E9ED, 0xA5ABB6, 0x353A43, 0x22262E, 0x8AB9FF, 0x9BAEC9, 0x564C25, 0x855D25])
        for (appearance, fixed) in [(NSAppearance.Name.aqua, Paper.white), (.darkAqua, .night)] {
            let current = try #require(NSAppearance(named: appearance))
            current.performAsCurrentDrawingAppearance { #expect(palette(.system) == palette(fixed)) }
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
        #expect(clean.diagramFit == .protectLabels && !clean.remoteResources)
        #expect(clean.allowEditing && clean.sourceWrap && clean.syncScrolling && clean.saveMode == .manual)

        defaults.set(Paper.warm.rawValue, forKey: "pareo.paper")
        defaults.set(22.0, forKey: "pareo.font")
        defaults.set(760.0, forKey: "pareo.width")
        defaults.set("jade", forKey: "pareo.diagramPalette")
        defaults.set("author", forKey: "pareo.diagramLayout")
        let migrated = PreferencesStore(defaults: defaults)
        #expect(migrated.defaultPaper == .warm && migrated.defaultFontSize == 22)
        #expect(migrated.defaultColumnWidth == .reading && migrated.diagramPalette == .jade && migrated.diagramLayout == .author)
        migrated.defaultFontSize = 3
        #expect(migrated.defaultFontSize == 12)
        migrated.defaultFontSize = 62
        migrated.defaultColumnWidth = .technical
        migrated.defaultPaper = .night
        migrated.recentLimit = 50
        migrated.allowEditing = false
        migrated.indentation = .fourSpaces
        let restored = PreferencesStore(defaults: defaults)
        #expect(restored.defaultPaper == .night && restored.defaultFontSize == 30 && restored.defaultColumnWidth == .technical)
        #expect(restored.recentLimit == 50 && !restored.allowEditing && restored.indentation == .fourSpaces)
    }
}
#endif
