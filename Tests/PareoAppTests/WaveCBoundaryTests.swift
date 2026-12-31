#if os(macOS)
import AppKit
import SwiftUI
import Testing
import PareoCore
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveCBoundaryTests {
    @MainActor private struct Fixture {
        let folder: URL
        let file: URL
        let owner: ReaderModel

        init(_ text: String, extension suffix: String = "md") throws {
            let name = "pareo.boundary." + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: name))
            folder = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
            file = folder.appendingPathComponent("example." + suffix)
            owner = ReaderModel(defaults: defaults, cache: DiagramCache())
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data(text.utf8).write(to: file)
        }

        func clean() {
            owner.finishReading()
            owner.defaults.removePersistentDomain(forName: folder.lastPathComponent)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition())
    }

    private func mount<V: View>(_ content: V) -> NSWindow {
        _ = NSApplication.shared
        let size = CGSize(width: 620, height: 420)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: content
            .frame(width: size.width, height: size.height).environment(\.accessibilityEnabled, true))
        window.setContentSize(size)
        window.orderFrontRegardless()
        return window
    }

    @Test func emptyQuickOpenReusesCanonicalSessionForBothCommandGestures() async throws {
        let f = try Fixture("# 已打开")
        defer { f.clean() }
        let alias = f.folder.appendingPathComponent("alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: f.file)
        let coordinator = f.owner.coordinator
        let empty = ReaderModel(coordinator: coordinator)
        defer { empty.finishReading() }
        coordinator.preferences.sameFileBehavior = .reuse
        f.owner.open(f.file)
        try await wait { f.owner.document != nil }
        let original = f.owner.revision
        let window = mount(Text("已打开"))
        defer { window.close() }
        f.owner.window = window
        for click in [false, true] {
            window.orderOut(nil)
            empty.commandPalette = true
            if click { empty.clickQuickResult(alias, modifiers: .command) }
            else { empty.openQuickResult(f.file, newTab: true) }
            #expect(!empty.commandPalette && !empty.busy && empty.document == nil)
            #expect(window.isVisible && f.owner.revision == original)
            #expect(coordinator.openSessions.count == 2)
        }
        coordinator.preferences.sameFileBehavior = .newTab
        empty.openQuickResult(f.file, newTab: true)
        try await wait { empty.document != nil }
        #expect(empty.canonicalDocument === f.owner.canonicalDocument)
    }

    @Test func wholeWordsRespectHanAndFolderSearchOptions() async throws {
        let text = "苹果**香蕉**芒果 𠀀香蕉𠀁 cat scatter cat_1 苹果cat汉字\n\nCafé cafe CAFÉ"
        let f = try Fixture(text)
        defer { f.clean() }
        let document = Reader.parse(text)
        let whole = SearchOptions(wholeWord: true)
        #expect(SearchGroup.find("香蕉", in: document, options: whole).first?.hits.count == 2)
        #expect(SearchGroup.find("cat", in: document, options: whole).first?.hits.count == 2)
        #expect(PlainMatches(.init(query: "香蕉", options: whole), text: "苹果香蕉芒果").count == 1)
        for sensitive in [false, true] {
            let hits = await FolderSearchEngine.search("cafe", roots: [f.folder], caseSensitive: sensitive)
            let count = hits.reduce(0) { $0 + $1.count }
            #expect(count == (sensitive ? 1 : 3))
            let options = SearchOptions(caseSensitive: sensitive)
            #expect(SearchGroup.find("cafe", in: document, options: options).first?.hits.count == count)
        }
    }

    @Test func onlyExplicitZoomSignalsTheActingWindow() throws {
        let f = try Fixture("第一篇")
        defer { f.clean() }
        let other = ReaderModel(coordinator: f.owner.coordinator)
        f.owner.preferences.defaultFontSize = 22
        #expect(f.owner.effectiveFontSize == 22 && other.effectiveFontSize == 22)
        #expect(f.owner.zoomNoticeID == nil && other.zoomNoticeID == nil)
        f.owner.changeFont(1)
        let first = try #require(f.owner.zoomNoticeID)
        f.owner.resetFont()
        let reset = try #require(f.owner.zoomNoticeID)
        #expect(first != reset && other.zoomNoticeID == nil)
        f.owner.resetDocumentAppearance()
        f.owner.preferences.defaultFontSize = 17
        #expect(f.owner.effectiveFontSize == 17 && f.owner.zoomNoticeID == reset)
        #expect(other.zoomNoticeID == nil)
    }

    @Test func logContinuationsAndGoToLineBelowMetadata() async throws {
        let body = String(repeating: "a", count: 34_000)
        let f = try Fixture("WARN " + body + "ERROR\r\nERROR " + body + "\nINFO ok", extension: "log")
        defer { f.clean() }
        f.owner.open(f.file)
        try await wait { f.owner.plainText != nil }
        let plain = try #require(f.owner.plainText)
        let display = plain.displayText as NSString
        var levels: [LogLevel?] = [], start = 0
        while start < display.length {
            let range = display.lineRange(for: NSRange(location: start, length: 0))
            levels.append(LogLevel.level(in: display, range: range, plain: plain))
            start = NSMaxRange(range)
        }
        #expect(levels == [.warning, .warning, .warning, .error, .error, .error, nil])
        let window = mount(PlainTextView(model: f.owner, paper: .githubLight))
        defer { window.close() }
        f.owner.goToLine()
        try await wait { ReaderAccessibility.element("plain.goto", in: window) != nil && f.owner.scrollView != nil }
        let field = try #require(ReaderAccessibility.element("plain.goto", in: window)?.accessibilityFrame?())
        let scroll = try #require(f.owner.scrollView)
        let content = window.convertToScreen(scroll.convert(scroll.bounds, to: nil))
        #expect(field.height > 0 && field.maxY < content.maxY)
    }

    @Test func shortFailedDiagramLaysOutFullDiagnostic() async throws {
        let state = DiagramPresentation(cache: DiagramCache(), zoomPolicy: .reader)
        let window = mount(DiagramCard(source: "broken", state: state, paper: .githubLight)
            .fixedSize(horizontal: false, vertical: true))
        defer { window.close() }
        try await wait { ReaderAccessibility.element("diagram.retry", in: window) != nil }
        window.contentView?.layoutSubtreeIfNeeded()
        let diagnostic = try #require(ReaderAccessibility.element("diagram.diagnostic", in: window)?.accessibilityFrame?())
        let card = try #require(ReaderAccessibility.element("diagram.inline", in: window)?.accessibilityFrame?())
        let retry = try #require(ReaderAccessibility.element("diagram.retry", in: window)?.accessibilityFrame?())
        #expect(card.height >= 237 && diagnostic.height > 0 && retry.height > 0)
        #expect(card.contains(diagnostic) && card.contains(retry) && !diagnostic.intersects(retry))
    }

    @Test func stackedSourceHasVisibleReturnToGraph() async throws {
        let f = try Fixture("flowchart LR\nA --> B", extension: "mmd")
        defer { f.clean() }
        f.owner.open(f.file)
        try await wait { !f.owner.diagrams.isEmpty }
        let block = try #require(f.owner.diagrams.first)
        let state = f.owner.diagramState(for: block)
        state.showSource = true
        let window = mount(DiagramInspector(model: f.owner, block: block, paper: .githubLight, stacked: true))
        defer { window.close() }
        try await wait { ReaderAccessibility.element("diagram.pinned.graph", in: window) != nil }
        try #require(ReaderAccessibility.press("diagram.pinned.graph", in: window))
        try await wait { !state.showSource }
    }
}
#endif
