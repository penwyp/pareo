#if os(macOS)
import SwiftUI

enum StartupBehavior: String { case restoreLast, showRecent, emptyOpen }
enum SameFileBehavior: String { case reuse, newTab }
enum MultipleFileBehavior: String { case tabs, windows }
enum DefaultSidebar: String { case hidden, outline, files, history }
enum LinkBehavior: String { case system, confirm }
enum DiagramFit: String { case protectLabels, fitContainer }
enum DiagramWindowPosition: String { case rememberPosition, center }
enum SaveMode: String { case manual }
enum Indentation: String { case twoSpaces, fourSpaces, tab }

// Standalone DiagramCard hosts may inject .defaultAppStorage without a ReaderModel.
struct LegacyDiagramDefaults: DynamicProperty {
    @AppStorage("pareo.diagramLayout") var layout = DiagramLayoutMode.auto
}

@MainActor final class PreferencesStore: ObservableObject {
    private enum Key: String, CaseIterable {
        case startupBehavior, sameFileBehavior, multipleFileBehavior, defaultSidebar, recentLimit
        case defaultPaper, defaultFontFamily, defaultFontSize, lineHeight, defaultColumnWidth, codeWrap, linkBehavior
        case diagramPalette, diagramLayout, diagramFit, diagramWindowPosition
        case allowEditing, saveMode, indentation, sourceWrap, syncScrolling, remoteResources

        var name: String { "pareo.preferences." + rawValue }
        var legacyName: String? {
            switch self {
            case .defaultPaper: "pareo.paper"
            case .defaultFontSize: "pareo.font"
            case .defaultColumnWidth: "pareo.width"
            case .diagramPalette: "pareo.diagramPalette"
            case .diagramLayout: "pareo.diagramLayout"
            default: nil
            }
        }
    }

    static let recentLimits = [20, 50, 100]
    static let fontSizes = 12.0...30.0
    static let lineHeights = 1.0...2.5
    let defaults: UserDefaults

    @Published var startupBehavior: StartupBehavior { didSet { save(startupBehavior.rawValue, .startupBehavior) } }
    @Published var sameFileBehavior: SameFileBehavior { didSet { save(sameFileBehavior.rawValue, .sameFileBehavior) } }
    @Published var multipleFileBehavior: MultipleFileBehavior { didSet { save(multipleFileBehavior.rawValue, .multipleFileBehavior) } }
    @Published var defaultSidebar: DefaultSidebar { didSet { save(defaultSidebar.rawValue, .defaultSidebar) } }
    @Published var recentLimit: Int {
        didSet {
            if !Self.recentLimits.contains(recentLimit) { recentLimit = 100 }
            save(recentLimit, .recentLimit)
        }
    }

    @Published var defaultPaper: Paper { didSet { save(defaultPaper.rawValue, .defaultPaper) } }
    @Published var defaultFontFamily: ReadingFontFamily { didSet { save(defaultFontFamily.rawValue, .defaultFontFamily) } }
    @Published var defaultFontSize: Double {
        didSet {
            if !Self.fontSizes.contains(defaultFontSize) { defaultFontSize = Self.fontSize(defaultFontSize) }
            save(defaultFontSize, .defaultFontSize)
        }
    }
    @Published var lineHeight: Double {
        didSet {
            if !Self.lineHeights.contains(lineHeight) { lineHeight = 1.55 }
            save(lineHeight, .lineHeight)
        }
    }
    @Published var defaultColumnWidth: ReadingColumnWidth { didSet { save(defaultColumnWidth.rawValue, .defaultColumnWidth) } }
    @Published var codeWrap: Bool { didSet { save(codeWrap, .codeWrap) } }
    @Published var linkBehavior: LinkBehavior { didSet { save(linkBehavior.rawValue, .linkBehavior) } }

    @Published var diagramPalette: DiagramPalette { didSet { save(diagramPalette.rawValue, .diagramPalette) } }
    @Published var diagramLayout: DiagramLayoutMode { didSet { save(diagramLayout.rawValue, .diagramLayout) } }
    @Published var diagramFit: DiagramFit { didSet { save(diagramFit.rawValue, .diagramFit) } }
    @Published var diagramWindowPosition: DiagramWindowPosition { didSet { save(diagramWindowPosition.rawValue, .diagramWindowPosition) } }

    @Published var allowEditing: Bool { didSet { save(allowEditing, .allowEditing) } }
    @Published var saveMode: SaveMode { didSet { save(saveMode.rawValue, .saveMode) } }
    @Published var indentation: Indentation { didSet { save(indentation.rawValue, .indentation) } }
    @Published var sourceWrap: Bool { didSet { save(sourceWrap, .sourceWrap) } }
    @Published var syncScrolling: Bool { didSet { save(syncScrolling, .syncScrolling) } }
    @Published var remoteResources: Bool { didSet { save(remoteResources, .remoteResources) } }

    // Keep the original preferences keys and publishers for existing installs.
    var allowExplicitEditing: Bool {
        get { allowEditing }
        set { allowEditing = newValue }
    }
    var syncScroll: Bool {
        get { syncScrolling }
        set { syncScrolling = newValue }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Do not overwrite a migrated preference on a subsequent launch.
        for key in Key.allCases where defaults.object(forKey: key.name) == nil {
            guard let old = key.legacyName, var value = defaults.object(forKey: old) else { continue }
            if key == .defaultColumnWidth, (value as? Double) == 760 {
                value = ReadingColumnWidth.reading.rawValue
            }
            defaults.set(value, forKey: key.name)
        }
        func choice<T: RawRepresentable & Sendable>(_ key: Key, _ fallback: T) -> T where T.RawValue == String {
            guard let raw = defaults.string(forKey: key.name) else { return fallback }
            return T(rawValue: raw) ?? fallback
        }
        func read<T>(_ key: Key, _ fallback: T) -> T { defaults.object(forKey: key.name) as? T ?? fallback }

        startupBehavior = choice(.startupBehavior, .restoreLast)
        sameFileBehavior = choice(.sameFileBehavior, .reuse)
        multipleFileBehavior = choice(.multipleFileBehavior, .tabs)
        defaultSidebar = choice(.defaultSidebar, .hidden)
        let limit = read(.recentLimit, 100)
        recentLimit = Self.recentLimits.contains(limit) ? limit : 100

        // The legacy key was copied above only when the current preference was absent.
        let storedPaper = defaults.string(forKey: Key.defaultPaper.name)
        let paper = storedPaper.flatMap(Paper.fromStored)
        defaultPaper = paper ?? .system
        if let paper, storedPaper != paper.rawValue {
            defaults.set(paper.rawValue, forKey: Key.defaultPaper.name)
        }
        defaultFontFamily = choice(.defaultFontFamily, .sans)
        defaultFontSize = Self.fontSize(read(.defaultFontSize, 16.0))
        let spacing = read(.lineHeight, 1.55)
        lineHeight = Self.lineHeights.contains(spacing) ? spacing : 1.55
        defaultColumnWidth = ReadingColumnWidth(rawValue: read(.defaultColumnWidth, 820.0)) ?? .reading
        codeWrap = read(.codeWrap, false)
        linkBehavior = choice(.linkBehavior, .system)

        diagramPalette = choice(.diagramPalette, .auto)
        diagramLayout = choice(.diagramLayout, .auto)
        diagramFit = choice(.diagramFit, .fitContainer)
        diagramWindowPosition = choice(.diagramWindowPosition, .rememberPosition)

        allowEditing = read(.allowEditing, true)
        saveMode = choice(.saveMode, .manual)
        indentation = choice(.indentation, .twoSpaces)
        sourceWrap = read(.sourceWrap, true)
        syncScrolling = read(.syncScrolling, true)
        remoteResources = read(.remoteResources, false)
    }

    private func save(_ value: Any, _ key: Key) { defaults.set(value, forKey: key.name) }

    private static func fontSize(_ size: Double) -> Double {
        size.isFinite ? min(fontSizes.upperBound, max(fontSizes.lowerBound, size)) : 16
    }
}
#endif
