#if os(macOS)
import SwiftUI
import Testing
import PareoCore
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveBReaderTests {
    private func wait(_ description: String, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !ready(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ready(), "\(description)")
    }

    @Test func appearanceOwnsEscapeAndZoom() {
        let model = ReaderModel()
        model.document = Reader.parse("hello")
        model.toggleFocusMode()
        model.beginSearch()
        model.narrowDrawer = true
        let popovers: [ReferenceWritableKeyPath<ReaderModel, Bool>] =
            [\.showAppearance, \.toolbarTheme, \.toolbarAppearance, \.showTheme]
        for popover in popovers {
            for previous in popovers where previous != popover {
                model[keyPath: previous] = true
                model[keyPath: popover] = true
                #expect(!model[keyPath: previous])
                model[keyPath: previous] = false
                #expect(model[keyPath: popover])
            }
            #expect(model.isAnyAppearancePopoverPresented && !model.allowsReaderShortcuts)
            model.changeFont(1)
            let font = model.effectiveFontSize
            for step in [1.0, -1, 0] {
                model.zoom(step)
                #expect(model.effectiveFontSize == font)
            }
            model.handleEscape()
            #expect(!model.isAnyAppearancePopoverPresented && model.search && model.narrowDrawer && model.isFocusMode)
            #expect(model.allowsReaderShortcuts)
        }
        model.handleEscape()
        #expect(!model.search && model.narrowDrawer && model.isFocusMode)
        model.handleEscape()
        #expect(!model.narrowDrawer && model.isFocusMode)
    }

    @Test func togglePreviewHonorsEditingAndComposition() throws {
        _ = NSApplication.shared
        let suite = "pareo.toggle." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = ReaderModel(defaults: defaults, cache: DiagramCache())
        model.toggleSourcePreview()
        #expect(model.viewMode == .reading)
        model.document = Reader.parse("")
        model.busy = true
        model.toggleSourcePreview()
        #expect(model.viewMode == .reading)
        model.busy = false
        model.toggleSourcePreview()
        #expect(model.viewMode == .source && !model.isEditing)
        model.toggleSourcePreview()
        #expect(model.viewMode == .reading)
        model.setViewMode(.split)
        model.toggleSourcePreview()
        #expect(model.viewMode == .reading)
        model.beginEditing()
        model.toggleSourcePreview()
        #expect(model.viewMode == .reading && !model.isEditing)

        model.beginEditing()
        model.sourcePane.update(model: model, paper: .githubLight)
        let text = model.sourcePane.textView
        text.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                           replacementRange: text.selectedRange())
        try #require(model.isComposing)
        model.toggleSourcePreview()
        #expect(model.viewMode == .split && model.isComposing && model.editPrompt == nil)
        text.insertText("你", replacementRange: text.markedRange())
        try #require(model.isDirty && !model.isComposing)
        model.toggleSourcePreview()
        #expect(model.editPrompt == .unsaved && model.viewMode == .split && model.isEditing)
        model.respondToChanges(.cancel)
        #expect(model.isDirty && model.sourceText == "你" && model.viewMode == .split)
        model.setViewMode(.source)
        model.toggleSourcePreview()
        #expect(model.editPrompt == .unsaved && model.viewMode == .source && model.isEditing)
        model.respondToChanges(.discard)
        #expect(!model.isEditing && !model.isDirty && model.viewMode == .reading)
    }

    @Test func quickOpenAndMissingFiles() async throws {
        let suite = "pareo.quick." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let first = folder.appendingPathComponent("one.md")
        let next = folder.appendingPathComponent("two.md")
        try "needle".write(to: first, atomically: true, encoding: .utf8)
        try "second".write(to: next, atomically: true, encoding: .utf8)
        let coordinator = SessionCoordinator(defaults: defaults)
        let model = ReaderModel(coordinator: coordinator)
        var tabs = [ReaderModel]()
        coordinator.presentWindow = { [weak coordinator] id in
            if let coordinator { tabs.append(coordinator.session(for: id)) }
        }
        defer { coordinator.presentWindow = nil }
        model.commandPalette = true
        model.openQuickResult(first, newTab: true)
        try await wait("复用空窗") { !model.busy }
        #expect(!model.commandPalette && model.openURL == first && tabs.isEmpty)
        model.clickQuickResult(next, modifiers: .command)
        try await wait("⌘ 点按") { !model.busy }
        #expect(model.openURL == first && tabs.count == 1 && tabs.first?.openURL == next)
        model.openQuickResult(next, newTab: true)
        try await wait("⌘ Return 显式创建新标签") { !model.busy }
        #expect(model.openURL == first && tabs.count == 2 && tabs.last?.openURL == next)
        let recents = coordinator.recents
        await recents.refreshMissing()
        try FileManager.default.removeItem(at: next)
        #expect(recents.missingURLs.isEmpty)
        await recents.refreshMissing()
        #expect(recents.missingURLs == [next])
        recents.clear()
        #expect(recents.missingURLs.isEmpty)
        let large = folder.appendingPathComponent("giant.log")
        try "needle".write(to: large, atomically: true, encoding: .utf8)
        let file = try FileHandle(forWritingTo: large)
        try file.seekToEnd()
        let chunk = Data(repeating: 0x61, count: 1 << 20)
        for _ in 0..<32 { try file.write(contentsOf: chunk) }
        try file.close()
        let hits = await FolderSearchEngine.search("needle", roots: [folder], caseSensitive: false)
        #expect(hits.map(\.url) == [first])
    }

    @Test func queryOptionsInvalidateResultsAndWrap() async throws {
        let model = ReaderModel()
        model.document = Reader.parse("cat Cat CAT scatter cat_1\n\n**cat** 资源。")
        model.beginSearch()
        model.query = "cat"
        #expect(model.searchStatus == "查找中…" && model.hitCount == 0)
        await model.refreshSearch(debounce: false)
        #expect(model.searchStatus == "1 / 6")
        model.searchOptions.wholeWord = true
        #expect(model.hitCount == 0 && model.selection == nil && model.searchStatus == "查找中…")
        await model.refreshSearch(debounce: false)
        #expect(model.searchStatus == "1 / 4")
        model.searchOptions.caseSensitive = true
        await model.refreshSearch(debounce: false)
        #expect(model.searchStatus == "1 / 2")
        model.moveMatch(-1)
        #expect(model.searchStatus == "2 / 2")
        let target = model.anchor
        model.query = "CatX"
        await model.refreshSearch(debounce: false)
        model.moveMatch(1)
        #expect(model.searchStatus == "0 个匹配" && model.hitCount == 0)
        model.endSearch()
        #expect(model.anchor == target)
        let plain = PlainMatches(.init(query: "cat", options: .init()), text: "😺catcatcat…cat")
        #expect(plain.count == 4 && plain[1] == NSRange(location: 5, length: 3))
        #expect(plain.intersecting(NSRange(location: 4, length: 2)) == [plain[0]!, plain[1]!])
    }

    @Test func viewportPreservesPartlyVisibleBlockAndFallsBackWithinHeadingPath() async throws {
        _ = NSApplication.shared
        let suite = "pareo.anchor." + UUID().uuidString
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".md")
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: url)
            defaults.removePersistentDomain(forName: suite)
        }
        let model = ReaderModel(defaults: defaults, cache: DiagramCache())
        let before = (1...40).map { "第\($0)段 " + String(repeating: "中英排版 mixed content ", count: 10) }.joined(separator: "\n\n")
        let text = "# A\n\n## 重复\n\n" + before + "\n\n# B\n\n## 重复\n\n原文保留位置\n\n下一段\n\n" +
            before + "\n\n```mermaid\nflowchart LR\nA --> B\n```"
        try text.write(to: url, atomically: true, encoding: .utf8)
        model.open(url)
        try await wait("文档已打开") { !model.busy }
        let doc = try #require(model.document)
        let block = try #require(doc.blocks.first { $0.text == "原文保留位置" })
        let graph = try #require(model.diagrams.first)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 840),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = NSHostingController(rootView: ReaderWindow(model: model)
            .frame(width: 1280, height: 840).environment(\.accessibilityEnabled, true))
        window.orderFrontRegardless()
        try await wait("读窗已挂载") { model.scrollView != nil }
        func settle() async throws {
            try await Task.sleep(for: .milliseconds(200))
            window.contentView?.layoutSubtreeIfNeeded()
        }
        try await settle()
        model.navigate(block.id)
        try await settle()
        let scroll = try #require(model.scrollView)
        let origin = scroll.contentView.bounds.origin
        scroll.contentView.scroll(to: CGPoint(x: 0, y: origin.y + 7))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
        let baseline = try #require(model.viewport.offset(block.id))
        #expect(abs(baseline) < 40)
        let initial = scroll.contentView.bounds.origin
        let height = try #require(scroll.documentView).bounds.height
        model.beginSearch()
        try await settle()
        #expect(scroll.documentView!.bounds.height == height, "高度变化 \(height) → \(scroll.documentView!.bounds.height)")
        model.query = "nonexistent"
        try await settle()
        #expect(scroll.contentView.bounds.origin == initial)
        #expect(scroll.documentView!.bounds.height == height, "高度变化 \(height) → \(scroll.documentView!.bounds.height)")
        #expect(model.viewport.offset(block.id) == baseline)
        model.endSearch()
        model.showToast("通知")
        try await settle()
        #expect(scroll.contentView.bounds.origin == initial)
        #expect(scroll.documentView!.bounds.height == height, "高度变化 \(height) → \(scroll.documentView!.bounds.height)")
        #expect(model.viewport.offset(block.id) == baseline)
        let actions: [() -> Void] = [
            { model.changeFont(4) }, { model.paperOverride = .solarizedLight }, { model.columnWidthOverride = .technical },
            { model.toggleOutline() }, { model.pin(graph) }, { model.pin(nil) }
        ]
        for (index, action) in actions.enumerated() {
            action()
            try await settle()
            let y = try #require(model.viewport.offset(block.id))
            #expect(abs(y - baseline) <= 25, "重排步骤 \(index) 偏移 \(y - baseline) pt")
        }
        #expect(model.position.headingPath == ["B", "重复"])
        let old = model.revision
        try text.replacingOccurrences(of: "原文保留位置", with: "替换后的段落").write(to: url, atomically: true, encoding: .utf8)
        try await wait("热重载") { !model.busy && model.revision != old }
        try await settle()
        let replacement = try #require(model.document?.blocks.first { $0.text == "替换后的段落" })
        #expect(model.anchor == replacement.id && model.position.headingPath == ["B", "重复"])
        #expect(model.toast?.message.contains("原阅读位置") == true)
    }
}
#endif
