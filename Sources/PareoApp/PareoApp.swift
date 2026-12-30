#if os(macOS)
import SwiftUI
import AppKit

@main struct PareoApp: App {
    private let defaults: UserDefaults
    private let cache: DiagramCache
    private let initialURL = launchURL(Array(CommandLine.arguments.dropFirst()))

    init() {
        let environment = ProcessInfo.processInfo.environment
        defaults = environment["PAREO_E2E_DEFAULTS_SUITE"].flatMap(UserDefaults.init(suiteName:)) ?? .standard
        cache = environment["PAREO_E2E_CACHE_DIR"].map {
            DiagramCache(directory: URL(fileURLWithPath: $0, isDirectory: true))
        } ?? .shared
        if environment["PAREO_E2E_SCENARIO"] != nil {
            E2ERunner.start(defaults: defaults, cache: cache, initialURL: initialURL)
        }
    }

    static func launchURL(_ arguments: [String]) -> URL? {
        var args = arguments.makeIterator()
        while let value = args.next() {
            switch value {
            case "-ApplePersistenceIgnoreState", "-AppleLanguages", "-AppleLocale", "-NSDocumentRevisionsDebugMode":
                _ = args.next()
            case "--": return args.next().map { URL(fileURLWithPath: $0) }
            default:
                if value.hasPrefix("-") || value.isEmpty { continue }
                return URL(fileURLWithPath: value)
            }
        }
        return nil
    }

    var body: some Scene {
        WindowGroup {
            ReaderWindow(model: ReaderModel(defaults: defaults, cache: cache), initialURL: initialURL)
                .frame(minWidth: 560, minHeight: 420)
        }
        .defaultAppStorage(defaults)
        .defaultSize(width: 1120, height: 820)
        .commands { ReaderCommands() }

        Settings { ReaderSettings(cache: cache).defaultAppStorage(defaults) }
    }
}

struct ReaderCommands: Commands {
    @FocusedObject private var focusedReader: ReaderModel?

    // Check again when dispatching a shortcut, even if the menu was built before presentation.
    static func commandTarget(_ reader: ReaderModel?, window: NSWindow?) -> ReaderModel? {
        guard window?.sheetParent == nil, window?.attachedSheet == nil else { return nil }
        return reader
    }
    private var model: ReaderModel? { Self.commandTarget(focusedReader, window: NSApp.keyWindow) }
    private var font: Double { model?.fontSize ?? 16 }
    private var noDocument: Bool { model?.document == nil }
    private var noMatch: Bool { (model?.hitCount ?? 0) == 0 }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("打开文档…") { model?.choose() }.keyboardShortcut("o").disabled(model == nil)
            Button("重读文档") { model?.reload() }.keyboardShortcut("r").disabled(noDocument || model?.busy == true)
            Divider()
            Button("在 Finder 中显示") { model?.revealInFinder() }.disabled(noDocument)
            Button("复制文件路径") { model?.copyFilePath() }.disabled(noDocument)
        }
        CommandGroup(after: .textEditing) {
            Button("查找…") { model?.beginSearch() }.keyboardShortcut("f").disabled(noDocument)
            Button("下一个匹配") { model?.moveMatch(1) }.keyboardShortcut("g").disabled(noMatch)
            Button("上一个匹配") { model?.moveMatch(-1) }
                .keyboardShortcut("g", modifiers: [.command, .shift]).disabled(noMatch)
        }
        CommandGroup(after: .toolbar) {
            Button("显示或隐藏侧栏") { model?.toggleOutline() }.keyboardShortcut("j").disabled(noDocument)
            Button("大纲") { model?.selectSidebar(.outline) }.keyboardShortcut("1").disabled(noDocument)
            Button("文件") { model?.selectSidebar(.files) }.keyboardShortcut("2").disabled(noDocument)
            Divider()
            Button("放大正文") { model?.changeFont(1) }.keyboardShortcut("=").disabled(model == nil || font >= 26)
            Button("缩小正文") { model?.changeFont(-1) }.keyboardShortcut("-").disabled(model == nil || font <= 12)
            Button("重置字号") { model?.resetFont() }.keyboardShortcut("0").disabled(model == nil || font == 16)
        }
        CommandMenu("前往") {
            Button("快速跳转…") { model?.commandPalette = true }.keyboardShortcut("p").disabled(model == nil)
            Button("搜索命令…") { model?.commandPalette = true }.keyboardShortcut("k").disabled(model == nil)
            Divider()
            Button("后退") { model?.back() }.keyboardShortcut("[").disabled(model?.canGoBack != true)
            Button("前进") { model?.forward() }.keyboardShortcut("]").disabled(model?.canGoForward != true)
        }
    }
}
#else
import Foundation
@main struct UnsupportedApp { static func main() { print("Pareo App requires macOS.") } }
#endif
