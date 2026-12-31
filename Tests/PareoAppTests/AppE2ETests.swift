#if os(macOS)
import AppKit
import SwiftUI
import Testing
import PareoCore
@testable import PareoApp

@MainActor @Suite(.serialized)
struct AppE2ETests {
    private static let graph = """
    ```mermaid
    flowchart LR
    A[Start] --> B[Middle]
    B --> C[Finish]
    ```
    """

    // Enough trailing content for the requested block to actually reach the top.
    private static let tail = (1...36).map { "\n\n继续阅读 · \($0)" }.joined()
    private static let guide = """
    # 入门

    欢迎阅读 Pareo。[下一篇](sibling.md#target)

    ## 流程

    \(graph)

    ### 细节

    了解 Pareo 节点。

    ## 安装

    ## 部署

    ## 验证

    ## 维护
    """ + tail

    private enum Failure: Error { case timeout(String), unexpectedSuccess }

    /// Observe state changes and the mounted NSView tree instead of depending on
    /// frame timing, the system appearance or key-window ownership in CI.
    private static func wait(_ description: String, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while !ready() {
            if ContinuousClock.now >= deadline { throw Failure.timeout(description) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @MainActor private final class Size: ObservableObject {
        @Published var value = CGSize(width: 1280, height: 840)
    }

    private struct WindowContent<Content: View>: View {
        @ObservedObject var size: Size
        let content: Content
        var body: some View {
            content.frame(width: size.value.width, height: size.value.height)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.accessibilityEnabled, true)
        }
    }

    @MainActor private final class Fixture {
        let root: URL
        let model: ReaderModel
        let suite = "pareo.journey." + UUID().uuidString
        let window: NSWindow
        let size = Size()
        let board: NSPasteboard?
        var main: URL { root.appendingPathComponent("guide.md") }
        var sibling: URL { root.appendingPathComponent("sibling.md") }

        init() throws {
            _ = NSApplication.shared
            root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let defaults = try #require(UserDefaults(suiteName: suite))
            let cache = DiagramCache(directory: root.appendingPathComponent(".cache", isDirectory: true))
            model = ReaderModel(defaults: defaults, cache: cache)
            board = NSPasteboard(name: NSPasteboard.Name(suite))
            window = NSWindow(contentRect: CGRect(origin: .zero, size: size.value),
                              styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            try write("guide.md", guide)
            try write("sibling.md", "# Sibling\n\n正文\n\n## Target\n\n目标" + tail)
            mount(ReaderWindow(model: model))
        }

        func close() {
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
            board?.releaseGlobally()
            model.defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }

        @discardableResult
        func write(_ name: String, _ text: String, atomic: Bool = true) throws -> URL {
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: atomic, encoding: .utf8)
            return url
        }

        func mount<V: View>(_ view: V) {
            let content = WindowContent(size: size, content: view).defaultAppStorage(model.defaults)
            window.contentViewController = NSHostingController(rootView: content)
            window.setContentSize(size.value)
            window.orderFrontRegardless()
        }

        func resize(_ width: CGFloat) async throws {
            size.value.width = width
            window.setContentSize(size.value)
            try await wait("窗口宽度 \(width)") { self.window.contentView?.bounds.width == width }
            try await settle()
        }

        func settle() async throws {
            try await Task.sleep(for: .milliseconds(110))
            window.contentView?.layoutSubtreeIfNeeded()
        }

        func loaded(_ url: URL) async throws {
            try await wait("读取 \(url.lastPathComponent)") { !self.model.busy }
            try #require(model.error == nil)
            try #require(model.openURL == url)
            try #require(model.document?.url == url)
        }

        func open() async throws {
            model.open(main)
            try await loaded(main)
            try await settle()
        }

        func element(_ id: String) -> AnyObject? {
            ReaderAccessibility.element(id, in: window)
        }

        func press(_ id: String) async throws {
            try await wait("按钮 \(id)") { self.element(id) != nil }
            try #require(ReaderAccessibility.press(id, in: window), "未能按下 \(id)")
            try await settle()
        }

        // SwiftUI's accessibility hit testing can return rows from the reader
        // behind the drawer. Send a real click to the filtered list instead.
        func clickDrawerRow(_ index: Int) async throws {
            try await settle()
            let scrolls = views(NSScrollView.self).map { $0.convert($0.bounds, to: nil) }
            let list = try #require(scrolls.first { $0.midX < 248 && $0.width > 150 && $0.height > 200 })
            let location = CGPoint(x: list.midX, y: list.maxY - 16 - CGFloat(index) * 31)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let mouse: NSEvent? = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1)
                window.sendEvent(try #require(mouse))
            }
            try await settle()
        }

        func views<V: NSView>(_ type: V.Type) -> [V] {
            func collect(_ view: NSView) -> [V] {
                if let value = view as? V { return [value] }
                return view.subviews.flatMap { collect($0) }
            }
            return window.contentView.map { collect($0) } ?? []
        }

        func input(_ id: String, text: String) async throws -> NSTextView {
            func field() -> NSTextField? {
                views(NSTextField.self).first { $0.identifier?.rawValue == id || $0.accessibilityIdentifier() == id }
            }
            try await wait("输入框 \(id)") { field() != nil }
            let input = try #require(field())
            window.makeFirstResponder(input)
            let editor = try #require(input.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            try await settle()
            return editor
        }

        func sheet(_ closeID: String) async throws -> NSWindow {
            // Without a WindowServer SwiftUI still mounts a presentation window,
            // but AppKit may leave its parent's attachedSheet nil.
            func presented() -> NSWindow? {
                if let sheet = window.attachedSheet { return sheet }
                return NSApp.windows.first {
                    $0 !== window && $0.isVisible && ReaderAccessibility.element(closeID, in: $0) != nil
                }
            }
            try await wait(closeID) { presented() != nil }
            let sheet = try #require(presented())
            try await settle()
            return sheet
        }

        func snapshot(_ name: String, window target: NSWindow? = nil) async throws {
            try await settle()
            let view = try #require((target ?? window).contentView)
            view.layoutSubtreeIfNeeded()
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            #expect(rep.pixelsWide >= 300 && rep.pixelsHigh >= 200)
            var levels = Set<Int>()
            for y in stride(from: 0, to: rep.pixelsHigh, by: 5) {
                for x in stride(from: 0, to: rep.pixelsWide, by: 5) {
                    if let rgb = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        levels.insert(Int((rgb.redComponent + rgb.greenComponent + rgb.blueComponent) * 85))
                    }
                }
                if levels.count > 16 { break }
            }
            #expect(levels.count > 4, "空白画面 \(name)")
            if let path = ProcessInfo.processInfo.environment["PAREO_RENDER_DIR"] {
                let dir = URL(fileURLWithPath: path, isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let png = try #require(rep.representation(using: .png, properties: [:]))
                try png.write(to: dir.appendingPathComponent("e2e-\(name).png"))
            }
        }
    }

    @Test func welcomeRecentsDropAndHistory() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        try await f.snapshot("welcome")
        #expect(f.element("welcome.open") != nil)
        #expect(!model.canGoBack && !model.canGoForward)
        let store = model.coordinator.recents
        for i in 0...103 { store.add(f.root.appendingPathComponent("\(i).md")) }
        store.add(f.sibling)
        store.add(f.main)
        store.add(f.sibling)
        let restored = ReaderModel(defaults: model.defaults, cache: model.cache)
        #expect(restored.recentDocuments.count == 100)
        #expect(restored.recentDocuments.prefix(2).map(\.url) == [f.sibling, f.main])
        #expect(Set(restored.recentDocuments.map(\.url)).count == 100)
        try await f.snapshot("recents")
        #expect(f.element("welcome.resume") != nil)
        #expect(f.element("recent.guide.md") != nil)
        #expect(f.element("recent.101.md") == nil)
        model.removeRecent(try #require(model.recentDocuments.first))
        #expect(store.documents.count == 99 && store.documents.first?.url == f.main)
        model.clearRecents()
        #expect(store.documents.isEmpty)
        let remote = try #require(URL(string: "https://example.org/demo.md"))
        #expect(!model.handleDroppedURLs([remote]))
        #expect(model.handleDroppedURLs([remote, f.main]))
        try await f.loaded(f.main)
        #expect(model.subtitle == (f.root.path as NSString).abbreviatingWithTildeInPath)
        #expect(model.toast?.message.contains("已跳过") == true)
        model.copyFilePath(to: f.board)
        if let board = f.board { #expect(board.string(forType: .string) == f.main.path) }
        let guide = try #require(model.document)
        let graph = try #require(model.diagrams.first)
        model.pin(graph)
        model.beginSearch()
        model.query = "流程"
        let same = URL(fileURLWithPath: f.root.path + "/./guide.md")
        #expect(same != f.main && same.standardizedFileURL == f.main)
        for url in [same, f.main] {
            model.open(url)
            try await f.loaded(f.main)
            #expect(!model.canGoBack && model.search && model.query == "流程")
            #expect(model.pinnedBlockID == graph.id && model.recentDocuments.count == 1)
        }
        model.endSearch()
        model.pin(nil)
        let original = try #require(guide.headingID(forFragment: "流程"))
        model.navigate(original)
        let path = try #require(guide.blocks.flatMap(\.runs).compactMap(\.link).first)
        let link = try #require(Reader.resolveLink(path, relativeTo: f.main))
        #expect(model.follow(link) == .handled)
        try await f.loaded(f.sibling)
        let target = try #require(model.document?.headingID(forFragment: "target"))
        #expect(model.anchor == target && model.canGoBack && !model.canGoForward)
        model.back()
        try await f.loaded(f.main)
        #expect(model.anchor == original && model.canGoBack && model.canGoForward)
        model.forward()
        try await f.loaded(f.sibling)
        #expect(model.anchor == target && !model.canGoForward)
        model.back()
        try await f.loaded(f.main)
        let branch = try f.write("branch.txt", "另一条路径")
        model.open(branch)
        try await f.loaded(branch)
        #expect(!model.canGoForward)
        model.forward()
        #expect(model.openURL == branch && !model.busy)
        model.openRecent(try #require(model.recentDocuments.first { $0.url == f.sibling }))
        try await f.loaded(f.sibling)
        #expect(store.documents.first?.url == f.sibling)
        model.clearRecents()
        #expect(store.documents.isEmpty)
    }

    @Test func sidebarSourcesAndNarrowDrawer() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        for name in ["node_modules/skip.md", ".git/skip.md", ".build/skip.md", ".other/skip.md",
                     "a/b/deep.txt", "readme.bin", "a/notes.mkd", "map.mmd", "a/guide.markdown", "a/guide.md",
                     "a/other.mdown", "a/test.mermaid", "a/out.log", "story.txt"] {
            try f.write(name, "没有标题的文档")
        }
        try await f.open()
        #expect(!model.showSidebar && model.sidebarWidth == 236)
        #expect(model.coordinator.workspace.roots.isEmpty)
        #expect(model.coordinator.workspace.add(f.root))
        let files = await WorkspaceScanner.scan(f.root)
        #expect(files.count == 11 && Set(files.map(\.icon)).count == 3)
        #expect(files.allSatisfy { !$0.relativePath.contains("skip") })
        #expect(files.contains { $0.relativePath == "a/b/deep.txt" })
        model.selectSidebar(.outline)
        let document = try #require(model.document)
        #expect(document.headings.map(\.level) == [1, 2, 3, 2, 2, 2, 2])
        let section = document.headings[2]
        try await f.snapshot("outline")
        #expect(f.element("outline.\(document.headings[0].id)") != nil)
        let menu = try #require(f.views(NSPopUpButton.self).first { $0.identifier?.rawValue == "sidebar.source" })
        #expect(menu.itemArray.dropFirst().map(\.title) == ["目录", "文件", "历史"])
        try await f.press("outline.\(section.id)")
        #expect(model.position.active == section.id && model.position.activeHeadingTitle == section.text)
        let index = try #require(document.blocks.firstIndex(of: section))
        #expect(abs(model.position.progress - Double(index) / Double(document.blocks.count - 1)) < 0.001)
        #expect(f.element("status.chapter") == nil)
        let graph = try #require(model.diagrams.first)
        let state = model.diagramState(for: graph)
        model.pin(graph)
        let revision = model.revision
        for source in [SidebarSource.files, .history, .folderSearch, .outline] {
            if let item = menu.itemArray.dropFirst().first(where: { $0.title == source.rawValue }) {
                menu.menu?.performActionForItem(at: menu.index(of: item))
            } else { model.selectSidebar(source) }
            try await f.settle()
            #expect(model.sidebarSource == source && model.openURL == f.main)
            #expect(menu.itemArray.dropFirst().filter { $0.state == .on }.map(\.title) ==
                    (source == .folderSearch ? [] : [source.rawValue]))
            #expect(model.revision == revision && model.anchor == section.id)
            #expect(model.pinnedBlockID == graph.id && model.diagramState(for: graph) === state)
        }
        model.pin(nil)
        model.selectSidebar(.folderSearch)
        _ = try await f.input("folder.input", text: "没有标题的文档")
        try await Self.wait("文件夹查找") { f.element("folder.result.0") != nil }
        try await f.snapshot("folder-search")
        try await f.press("folder.result.0")
        try await Self.wait("文件夹查找结果跳转") { model.folderHit?.query == "没有标题的文档" }
        #expect(model.anchor == model.folderHit?.id)
        try await f.press("folder.clear")
        #expect(model.folderHit == nil)
        model.back()
        try await f.loaded(f.main)
        model.selectSidebar(.files)
        try await Self.wait("授权根目录") { f.element("file.guide.md") != nil }
        try await f.press("folder.a")
        try await Self.wait("展开目录") { f.element("file.a/guide.md") != nil }
        model.fileFilter = "story"
        try await f.snapshot("files")
        #expect(f.element("file.sibling.md") == nil)
        try await f.press("file.story.txt")
        try await f.loaded(f.root.appendingPathComponent("story.txt"))
        #expect(model.canGoBack && model.document?.headings.isEmpty == true)
        model.selectSidebar(.outline)
        #expect(model.sidebarSource == .outline)
        try await f.snapshot("empty-outline")
        #expect(f.element("outline.empty") != nil)
        model.back()
        try await f.loaded(f.main)
        model.toggleOutline()
        #expect(!model.showSidebar)
        try await f.resize(780)
        model.toggleOutline()
        try await f.snapshot("drawer")
        #expect(f.element("reader.drawer") != nil && !model.showSidebar)
        try await f.clickDrawerRow(2)
        #expect(model.anchor == section.id && !model.showSidebar)
        try await f.settle()
        #expect(f.element("reader.drawer") == nil)
        model.selectSidebar(.files)
        model.fileFilter = "sibling"
        try await f.snapshot("drawer-files")
        try await f.clickDrawerRow(0)
        try await f.loaded(f.sibling)
        try await f.resize(980)
        #expect(!model.showSidebar && !model.defaults.bool(forKey: "pareo.outline"))
        let restored = ReaderModel(defaults: model.defaults, cache: model.cache)
        #expect(!restored.showSidebar)
        for i in 0..<205 { try f.write("cap/\(i).md", "") }
        let capped = await WorkspaceScanner.scan(f.root.appendingPathComponent("cap", isDirectory: true))
        #expect(capped.count == 205)
    }

    @Test func folderSearchRevealsLineInsideLongLogBlock() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        let lines = (1...200).map { $0 == 155 ? "target event" : "log line \($0)" }
        let log = try f.write("server.log", lines.joined(separator: "\r\n"))
        model.coordinator.workspace.add(f.root)
        model.selectSidebar(.folderSearch)
        _ = try await f.input("folder.input", text: "target event")
        try await f.press("folder.result.0")
        try await f.loaded(log)
        try await f.settle()
        #expect(model.folderHit?.line == 155 && model.document?.blocks.count == 1)
        let marker = try #require(f.views(LineTarget.Marker.self).first)
        let scroll = try #require(marker.enclosingScrollView)
        try await Self.wait("长日志命中行可见") {
            scroll.contentView.bounds.minY > 1000 && marker.visibleRect.height > 0
        }
        try await Self.wait("空窗打开后仍保留查询结果") { f.element("folder.result.0") != nil }
        let field = try #require(f.views(ReaderTextField.self).first { $0.identifier?.rawValue == "folder.input" })
        #expect(field.stringValue == "target event")
        try await f.snapshot("folder-log-line")
    }

    @Test func quickOpenFilesOnlyAndFocusMode() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        try await f.open()
        let commands = model.coordinator.commands
        #expect(commands.label(for: .quickOpen) == "⌘K")
        #expect(commands.shortcut(for: .quickOpen) != KeyboardShortcut("p"))
        let anchor = model.anchor
        model.commandPalette = true
        let empty = try await f.input("quick.input", text: "sibling")
        try await Self.wait("未授权目录不可搜索") { f.element("quick.empty") != nil }
        try await f.snapshot("quick-empty")
        empty.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(model.commandPalette && model.anchor == anchor && !model.canGoBack)
        empty.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        try await Self.wait("退出面板") { !model.commandPalette }
        model.coordinator.workspace.add(f.root)
        try await f.settle()
        model.commandPalette = true
        let editor = try await f.input("quick.input", text: "sblng")
        try await Self.wait("模糊匹配") { f.element("quick.item.0") != nil }
        try await f.snapshot("quick")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Self.wait("打开文件") { !model.commandPalette && model.openURL == f.sibling }
        try await f.loaded(f.sibling)
        try await f.settle()
        model.commandPalette = true
        let recent = try await f.input("quick.input", text: "")
        try await Self.wait("空查询返回最近文件") { f.element("quick.item.1") != nil }
        for key in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:))] {
            recent.doCommand(by: key)
            try await f.settle()
        }
        recent.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Self.wait("键盘选择") { !model.commandPalette && model.openURL == f.main }
        model.selectSidebar(.history)
        model.sidebarWidth = 300
        model.toggleFocusMode()
        #expect(!model.sidebarVisible && model.isFocusMode)
        try await f.snapshot("focus")
        model.handleEscape()
        #expect(!model.isFocusMode && model.showSidebar && model.sidebarSource == .history && model.sidebarWidth == 300)
        #expect(model.preferences.defaultSidebar == .hidden)
        f.size.value.height = 420
        try await f.resize(560)
        try await f.snapshot("minimum")
        #expect(!model.sidebarVisible && model.showSidebar)
        #expect(f.window.contentView?.bounds.size == CGSize(width: 560, height: 420))
        var newTab: ReaderModel?
        let coordinator = model.coordinator
        coordinator.presentWindow = { [weak coordinator] id in newTab = coordinator?.session(for: id) }
        defer { coordinator.presentWindow = nil }
        model.commandPalette = true
        _ = try await f.input("quick.input", text: "sibling")
        try await Self.wait("最小窗口的快速打开") { f.element("quick.item.0") != nil }
        let field = try #require(f.views(ReaderTextField.self).first { $0.identifier?.rawValue == "quick.input" })
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: f.window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(field.performKeyEquivalent(with: key))
        try await Self.wait("快速打开到新标签") { newTab?.openURL == f.sibling && !model.commandPalette }
        #expect(model.openURL == f.main && newTab?.tabParent === f.window)
    }

    @Test func nativeTabsAndWindowDispatch() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        try await f.open()
        let app = model.coordinator
        let other = try f.write("third.md", "# Third" + Self.tail)
        let revision = model.revision
        let previous = model.anchor
        let enabled = NSWindow.allowsAutomaticWindowTabbing
        NSWindow.allowsAutomaticWindowTabbing = true
        defer {
            for reader in app.openSessions where reader !== model { reader.window?.close() }
            NSWindow.allowsAutomaticWindowTabbing = enabled
        }
        try #require(model.handleDroppedURLs([f.sibling, other]))
        try await Self.wait("多文件标签载入") {
            app.openSessions.count == 3 && app.openSessions.allSatisfy { $0.window != nil && $0.document != nil }
        }
        try await f.settle()
        #expect(model.anchor == previous && model.revision == revision)
        #expect(app.openSessions.allSatisfy { $0.window?.representedURL == $0.openURL })
        #expect(f.window.tabbedWindows?.count == 3)
        let tab = try #require(app.existingSession(for: f.sibling))
        let section = try #require(tab.document?.headings.last?.id)
        tab.navigate(section)
        tab.window?.close()
        try await Self.wait("已关闭标签入栈") { !app.closedTabs.isEmpty && app.openSessions.count == 2 }
        app.reopenClosedTab(from: model)
        try await Self.wait("标签页恢复文档与位置") {
            app.existingSession(for: f.sibling)?.anchor == section && app.closedTabs.isEmpty
        }
        app.preferences.multipleFileBehavior = .windows
        let separate = try f.write("separate.md", "# Separate")
        try #require(model.handleDroppedURLs([separate]))
        try await Self.wait("独立窗口载入") { app.existingSession(for: separate)?.document != nil }
        try await f.settle()
        let separateWindow = try #require(app.existingSession(for: separate)?.window)
        #expect(separateWindow !== f.window && separateWindow.tabbedWindows?.contains(f.window) != true)
    }

    private static var chain: String {
        let links = (1...16).map { "N\($0) --> N\($0 + 1)" }.joined(separator: "\n")
        return "flowchart LR\nA[Start] --> B[Middle]\nB --> N1\n" + links + "\nN17 --> Z[Needle]"
    }

    @Test func floatingSearchAndReloadPreservation() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        let source = """
        # Needle

        needle in prose

        ```swift
        let needle = 3
        ```

        | 左 | 右 |
        |---|---|
        | a | **Needle** |

        ```mermaid
        \(Self.chain)
        ```
        """ + Self.tail
        try f.write("guide.md", source)
        model.preferences.diagramLayout = .author
        model.preferences.diagramFit = .protectLabels
        try await f.open()
        model.beginSearch()
        let editor = try await f.input("search.input", text: "needle")
        try await Self.wait("跨块匹配") { model.matchCount == "1 / 5" }
        let blocks = try #require(model.document?.blocks)
        let kinds = blocks.filter { model.matches.contains($0.id) }.map(\.kind)
        #expect(kinds == [.heading, .prose, .code, .table, .diagram])
        try await f.snapshot("floating-search")
        editor.doCommand(by: #selector(NSResponder.insertLineBreak(_:)))
        #expect(model.matchCount == "5 / 5")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(model.matchCount == "1 / 5")
        try await f.press("search.next")
        #expect(model.matchCount == "2 / 5")
        try await f.press("search.previous")
        #expect(model.matchCount == "1 / 5")
        model.moveMatch(-1)
        try await Self.wait("图形搜索滚动") {
            guard let canvas = f.views(DiagramCanvasView.self).first,
                  let frame = canvas.result?.nodes.first(where: { $0.id == "Z" })?.frame,
                  let rect = canvas.geometry?.rect(frame) else { return false }
            return canvas.matches == ["Z"] && canvas.visibleRect.minX > 0 && canvas.visibleRect.intersects(rect)
        }
        try await f.snapshot("match-in-diagram")
        editor.selectAll(nil)
        editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                             replacementRange: editor.selectedRange())
        #expect(editor.hasMarkedText() && model.query == "needle")
        editor.insertText("miss-123", replacementRange: editor.markedRange())
        #expect(model.query == "miss-123" && !model.hasNoMatches)
        try await Self.wait("零匹配") { model.matchCount == "0 项" && model.hasNoMatches }
        #expect(f.element("search.next")?.isAccessibilityEnabled?() == false)
        try await f.snapshot("no-matches")
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(!model.search && model.query.isEmpty && !model.hasNoMatches)
        try await f.settle()
        model.beginSearch()
        _ = try await f.input("search.input", text: "needle")
        try await Self.wait("查找已就绪") { model.hitCount == 5 }
        model.moveMatch(3)
        try await f.settle()
        let anchor = try #require(model.anchor), previous = model.revision
        try f.write("guide.md", source + "\n\nneedle appended")
        try await Self.wait("重载后保持搜索") { model.revision != previous && !model.busy }
        #expect(model.anchor == anchor && model.query == "needle" && model.matchCount == "4 / 6")
        try await f.press("search.clear")
        #expect(model.query.isEmpty && model.search)
        try await f.press("search.done")
        #expect(!model.search)
    }

    private func mouse(_ canvas: DiagramCanvasView, node id: String? = nil, clicks: Int = 1,
                       drag: CGFloat = 0) throws {
        let window = try #require(canvas.window)
        var point = CGPoint(x: canvas.visibleRect.minX + 3, y: canvas.visibleRect.minY + 3)
        if let id {
            let frame = try #require(canvas.result?.nodes.first(where: { $0.id == id })?.frame)
            let box = try #require(canvas.geometry?.rect(frame))
            point = CGPoint(x: box.midX, y: box.midY)
        }
        try #require(canvas.nodeID(at: point) == id)
        let location = canvas.convert(point, to: nil)
        func event(_ type: NSEvent.EventType, dx: CGFloat = 0) throws -> NSEvent {
            let mouse: NSEvent? = NSEvent.mouseEvent(with: type, location: CGPoint(x: location.x + dx, y: location.y),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: clicks, pressure: 1)
            return try #require(mouse)
        }
        canvas.mouseMoved(with: try event(.mouseMoved))
        canvas.mouseDown(with: try event(.leftMouseDown))
        if drag != 0 { canvas.mouseDragged(with: try event(.leftMouseDragged, dx: drag)) }
        canvas.mouseUp(with: try event(.leftMouseUp, dx: drag))
    }

    @Test func mermaidCanvasInteractionPinAndFullscreen() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        try f.write("guide.md", "# 图形\n\n" + Self.graph)
        try await f.open()
        let graph = try #require(model.diagrams.first)
        let shared = model.diagramState(for: graph)
        func canvas(_ pinned: Bool = false) -> DiagramCanvasView? {
            let id = pinned ? "diagram.pinned.canvas" : "diagram.canvas"
            return f.views(DiagramCanvasView.self).first { $0.accessibilityIdentifier() == id && $0.geometry != nil }
        }
        try await Self.wait("内联画布") { canvas() != nil }
        try mouse(try #require(canvas()), node: "B")
        #expect(shared.selectedNode == "B")
        try await f.press("diagram.pin")
        try await Self.wait("固定图节点关系") { canvas(true)?.selected == "B" }
        try await f.press("diagram.up.A")
        #expect(shared.selectedNode == "A")
        try await f.press("diagram.down.B")
        #expect(shared.selectedNode == "B")
        try await f.snapshot("trace")
        try await f.press("diagram.unpin")
        try mouse(try #require(canvas()))
        #expect(shared.selectedNode == nil)
        // Layout is now a menu action rather than a permanent inline button.
        try await f.press("diagram.expand")
        try await Self.wait("独立查看") {
            f.window.attachedSheet == nil && DiagramWindowController.active(for: model) != nil
        }
        let viewer = try #require(DiagramWindowController.active(for: model))
        try await Self.wait("图形布局入口") { viewer.presentation.result?.data != nil }
        let viewerWindow = try #require(viewer.window)
        #expect(ReaderAccessibility.element("diagram.layout", in: viewerWindow) != nil)
        viewer.presentation.toggleAutomatic()
        #expect(shared.automatic == false)
        viewer.close()
        try await f.settle()
        try mouse(try #require(canvas()), node: "B")
        try await f.press("diagram.pin")
        #expect(model.pinnedBlockID == graph.id)
        try await Self.wait("双栏同步") {
            canvas()?.selected == "B" && canvas(true)?.selected == "B" && shared.automatic == false
        }
        let inline = try #require(canvas()), pinned = try #require(canvas(true))
        let wide = inline.convert(inline.visibleRect, to: nil)
        let other = pinned.convert(pinned.visibleRect, to: nil)
        #expect(wide.maxX <= other.minX)
        #expect(f.element("diagram.unpin") != nil)
        try await f.snapshot("pin-wide")
        model.beginSearch()
        try await f.snapshot("pin-wide-search")
        let input = try #require(f.views(ReaderTextField.self).first { $0.identifier?.rawValue == "search.input" })
        let done = try #require(f.element("search.done")?.accessibilityFrame?())
        #expect(input.convert(input.bounds, to: nil).maxX < other.minX)
        #expect(f.window.convertFromScreen(done).maxX < other.minX)
        try await f.press("search.done")
        try mouse(pinned, node: "A")
        try await Self.wait("从固定图追踪") { inline.selected == "A" }
        try mouse(inline, node: "C")
        try await Self.wait("从内联图追踪") { pinned.selected == "C" }
        model.selectSidebar(.outline)
        f.size.value.height = 640
        try await f.resize(840)
        try await Self.wait("上下分栏") {
            guard let top = canvas(), let bottom = canvas(true) else { return false }
            return top.selected == "C" && bottom.selected == "C" &&
                top.convert(top.visibleRect, to: nil).minY >= bottom.convert(bottom.visibleRect, to: nil).maxY
        }
        try await f.snapshot("pin-narrow")
        model.performDiagramAction(.diagramSource)
        try await Self.wait("图形源码") { shared.showSource && f.views(DiagramCanvasView.self).isEmpty }
        model.performDiagramAction(.diagramSource)
        try await Self.wait("显示图形") { canvas() != nil && canvas(true) != nil }
        model.toggleOutline()
        f.size.value.height = 840
        try await f.resize(1280)
        try await Self.wait("恢复并排") { canvas(true)?.selected == "C" && f.element("diagram.clear") != nil }
        try await f.press("diagram.clear")
        #expect(shared.selectedNode == nil)
        try await f.press("diagram.unpin")
        #expect(model.pinned == nil && model.pinnedBlockID == nil)
        try await f.resize(760)

        // A wide authored chain has a real horizontal scroll range at 100%.
        let presentation = DiagramPresentation(cache: model.cache, automatic: false, shared: shared)
        let detail = presentation.detailPresentation()
        detail.resize(400)
        detail.zoom(0.75)
        detail.setExpanded(true)
        #expect(presentation.widthBucket != detail.widthBucket && presentation.scale == 1 && !presentation.expanded)
        presentation.actualSize()
        f.mount(DiagramCard(source: Self.chain, state: presentation, board: f.board))
        try await Self.wait("作者方向") { (canvas()?.pageSize.width ?? 0) > 760 }
        let long = try #require(canvas())
        try mouse(long, drag: -40)
        #expect(long.visibleRect.minX > 0 && presentation.selectedNode == nil)
        presentation.toggleActualSize()
        #expect(presentation.fitting && presentation.scale < 1)
        try await f.settle()
        presentation.toggleActualSize()
        #expect(!presentation.fitting && presentation.scale == 1)
        try mouse(long, clicks: 2)
        try await Self.wait("双击打开独立图窗") { presentation.expanded && NSApp.windows.contains {
            $0.windowController is DiagramWindowController && $0.isVisible
        } }
        let doubleClickViewer = try #require(NSApp.windows.first {
            $0.isVisible && $0.windowController is DiagramWindowController
        })
        doubleClickViewer.close()
        try await f.settle()
        try await f.press("copy.diagram")
        if let board = f.board {
            #expect(board.string(forType: .string) == Self.chain)
            #expect(f.element("copy.diagram")?.accessibilityLabel?() == "已复制")
        }
        #expect(presentation.copy(Self.chain, to: f.board).string(forType: .string) == Self.chain)
        try await f.press("diagram.expand")
        try await Self.wait("展开图窗") { presentation.expanded && NSApp.windows.contains {
            $0.isVisible && $0.windowController is DiagramWindowController
        } }
        let detailWindow = try #require(NSApp.windows.first {
            $0.isVisible && $0.windowController is DiagramWindowController
        })
        #expect(detailWindow.tabbingMode == .disallowed && f.window.attachedSheet == nil)
        #expect(ReaderCommands.commandTarget(model, window: detailWindow) == nil)
        #expect(ReaderCommands.commandTarget(model, window: f.window) === model)
        try await f.snapshot("detail", window: detailWindow)
        let esc = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: detailWindow.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        #expect(detailWindow.performKeyEquivalent(with: esc))
        try await Self.wait("退出图窗") { !presentation.expanded && !detailWindow.isVisible }
        #expect(ReaderCommands.commandTarget(model, window: f.window) === model)
    }

    @Test func editorialTypographyThemesStatsAndImages() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        let picture = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 80,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let blue = NSColor(deviceRed: 0.12, green: 0.45, blue: 0.89, alpha: 1)
        let teal = NSColor(deviceRed: 0.16, green: 0.76, blue: 0.72, alpha: 1)
        for x in 0..<120 {
            for y in 0..<80 { picture.setColor(x < 60 ? blue : teal, atX: x, y: y) }
        }
        let png = try #require(picture.representation(using: .png, properties: [:]))
        try png.write(to: f.root.appendingPathComponent("art.png"))
        try f.write("guide.md", """
        # **标题** ***组合***

        - [x] 已完成
        - [ ] 待办

        1. 第1项和第1行

        ```swift
        let value = "hello" // test
        ```

        ![蓝绿色块](art.png)

        ![缺失图](gone.png)

        ## 第二节
        ### 第三节
        #### 第四节
        ##### 第五节
        ###### 第六节
        """)
        try await f.open()
        let doc = try #require(model.document)
        #expect(model.stats.headingCount == 6 && model.stats.diagramCount == 0)
        let count = DocumentStats(Reader.parse("中文 Hello world"))
        #expect(count.wordCount == 4 && count.characterCount == 14 && count.estimatedMinutes == 1)
        #expect(DocumentStats(Reader.parse(String(repeating: "好", count: 351))).estimatedMinutes == 2)
        let continuous = Reader.parse(String(repeating: "a", count: 1_100_000) + "末尾", kind: .plain)
        let largeStats = await DocumentStats.measure(continuous)
        #expect(largeStats.wordCount == 3 && largeStats.characterCount == 1_100_002)
        #expect(f.element("status.stats") == nil)
        func view(_ block: Block, _ query: String = "", _ hit: Int? = nil) -> BlockView {
            BlockView(block: block, document: doc, size: 16, paper: .githubLight, query: query, currentHit: hit,
                      cache: model.cache, board: f.board)
        }
        let h1 = view(try #require(doc.headings.first))
        #expect(doc.headings.map { view($0).headingSize } == [30, 23, 19, 17, 16, 16])
        let rich = h1.attributed(h1.block.runs, baseSize: h1.headingSize, baseWeight: .semibold)
        let heading = Font.system(size: 30, weight: .semibold, design: .default)
        #expect(rich.runs.first?.font == heading && rich.runs.last?.font == heading.italic())
        let body = h1.attributed([Run("正文 Bold", style: .bold)])
        #expect(body.runs.first?.font == Font.system(size: 16, weight: .bold, design: .default))
        #expect(h1.splitListMarker([Run("1. 标题")]) == nil)
        let lists = doc.blocks.filter { $0.kind == .list }
        try #require(lists.count == 3)
        #expect(view(lists[0]).splitListMarker(lists[0].runs)?.checked == true)
        #expect(view(lists[1]).splitListMarker(lists[1].runs)?.checked == false)
        let index = view(lists[2], "1", 2)
        let split = try #require(index.splitListMarker(lists[2].runs))
        #expect(split.marker == "1. " && split.bodyHit == 1 && split.markerHit == nil)
        let colors = index.listText(split).body.runs.compactMap(\.backgroundColor)
        #expect(colors == [Paper.githubLight.searchNormal, Paper.githubLight.searchCurrent])
        let prefix = view(lists[2], "1", 0)
        #expect(prefix.splitListMarker(lists[2].runs)?.markerHit == 0)
        let across = view(lists[2], ". 第", 0)
        let marked = across.listText(try #require(across.splitListMarker(lists[2].runs)))
        #expect(marked.marker.runs.last?.backgroundColor == marked.body.runs.first?.backgroundColor)
        #expect(marked.body.runs.first?.backgroundColor == Paper.githubLight.searchCurrent)
        let appearance = f.window.effectiveAppearance.name
        for paper in Paper.allCases {
            model.paperOverride = paper
            try await f.snapshot("paper-\(paper.rawValue)")
            #expect(f.window.effectiveAppearance.name == appearance)
            if paper != .system {
                let scroll = try #require(model.scrollView)
                #expect(scroll.appearance?.name == (paper.isDarkTheme ? .darkAqua : .aqua))
                #expect(scroll.scrollerKnobStyle == (paper.isDarkTheme ? .light : .dark))
            }
            #expect(model.preferences.defaultPaper == .system)
        }
        #expect(f.element("image.missing") != nil)
        try await f.press("image.preview")
        let preview = try await f.sheet("image.close")
        try await f.snapshot("image-preview", window: preview)
        #expect(ReaderAccessibility.press("image.close", in: preview))
        model.changeFont(30)
        #expect(model.effectiveFontSize == 30)
        model.changeFont(-30)
        #expect(model.effectiveFontSize == 12)
        model.resetFont()
        #expect(model.effectiveFontSize == 16)
        let code = view(try #require(doc.blocks.first { $0.kind == .code }))
        let feedback = CopyFeedback()
        f.mount(CopyButton(text: code.completeCode, title: "复制代码", board: f.board, feedback: feedback)
            .environment(\.readerToast, { model.showToast($0) }))
        try await f.press("copy.code")
        if let board = f.board {
            #expect(feedback.copied && model.toast?.message == "已复制")
            #expect(board.string(forType: .string) == code.completeCode)
        } else {
            #expect(!feedback.copied && model.toast?.message == "无法访问剪贴板")
        }
        #expect(feedback.copy(code.completeCode, to: f.board).string(forType: .string) == code.completeCode)
        try await Self.wait("复制反馈自动消失") { !feedback.copied }
        let state = DiagramPresentation(cache: model.cache)
        f.mount(DiagramCard(source: "flowchart LR\nA --> B", state: state, paper: .githubLight).environment(\.colorScheme, .dark))
        for palette in DiagramPalette.allCases {
            model.preferences.diagramPalette = palette
            f.mount(DiagramCard(source: "flowchart TD\nA --> B", state: state, paper: .githubLight,
                                options: model.effectiveDiagramOptions).environment(\.colorScheme, .dark))
            try await Self.wait(palette.title) { state.requested?.palette == palette && state.result?.data != nil }
            #expect(state.requested?.dark == false)
            try await f.snapshot("palette-\(palette.rawValue)")
        }
    }

    @Test func liveWatchDeleteRecreateErrorsAndSecurity() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        try await f.open()
        let graph = try #require(model.diagrams.first)
        let shared = model.diagramState(for: graph)
        model.pin(graph)
        model.navigate(graph.id)
        try await f.settle()
        #expect(model.anchor == graph.id && model.toast == nil)
        model.reload()
        try await f.loaded(f.main)
        #expect(model.toast?.message == "已重新读取")
        func edit(_ label: String, atomic: Bool) async throws {
            let revision = model.revision
            try f.write("guide.md", "# \(label)\n\n" + Self.guide, atomic: atomic)
            try await Self.wait("外部修改 \(label)") { model.revision != revision && !model.busy }
            #expect(model.document?.headings.first?.text == label)
            #expect(model.anchor == graph.id && model.pinnedBlockID == graph.id)
            #expect(model.diagramState(for: graph) === shared)
            #expect(model.reloadNotice?.message == "外部修改已重新读取")
        }
        try await edit("原地保存", atomic: false)
        try await edit("原子替换", atomic: true)
        let revision = model.revision
        try FileManager.default.removeItem(at: f.main)
        try await Task.sleep(for: .milliseconds(350))
        #expect(model.openURL == f.main && model.revision == revision && model.error == nil)
        #expect(model.document?.headings.first?.text == "原子替换")
        try await f.snapshot("deleted-file")
        try await edit("文件重建", atomic: true)
        try await edit("再次原地保存", atomic: false)
        try await f.snapshot("reloaded")
        let binary = f.root.appendingPathComponent("binary.txt")
        try Data([1, 0, 1, 2, 3]).write(to: binary)
        for (url, explanation) in [(f.root.appendingPathComponent("absent.md"), "不存在"),
                                   (f.root, "文件夹"), (binary, "二进制")] {
            model.open(url)
            try await Self.wait(explanation) { !model.busy }
            #expect(model.error?.contains(explanation) == true)
            #expect(model.openURL == f.main && model.pinnedBlockID == graph.id)
            if url == binary { try await f.snapshot("error") }
            try await f.press("reader.error.dismiss")
            #expect(model.error == nil)
        }
        #expect(model.friendlyError(CocoaError(.fileReadNoPermission), url: f.main).contains("权限"))
        #expect(Reader.localImage("../private.png", relativeTo: f.main) == nil)
        #expect(Reader.localImage("%2e%2e/private.png", relativeTo: f.main) == nil)
        #expect(model.follow(try #require(URL(string: "javascript:alert(1)"))) == .rejected)
        shared.selectedNode = "A"
        model.beginSearch()
        model.commandPalette = true
        model.handleEscape()
        #expect(!model.commandPalette && model.search && shared.selectedNode == "A")
        model.handleEscape()
        #expect(!model.search && shared.selectedNode == "A")
        model.handleEscape()
        #expect(shared.selectedNode == nil)
        // Remove the first of two identical diagrams. Only the source can identify the pinned copy now.
        try f.write("guide.md", Self.graph + "\n\n" + Self.graph)
        try await Self.wait("两张同源图形") { !model.busy && model.diagrams.count == 2 }
        let second = try #require(model.diagrams.last)
        let tracked = model.diagramState(for: second)
        tracked.selectedNode = "B"
        tracked.automatic = false
        model.pin(second)
        try f.write("guide.md", Self.graph)
        try await Self.wait("同源图形重新绑定") { !model.busy && model.diagrams.count == 1 }
        let rebound = try #require(model.pinned)
        #expect(rebound.id != second.id && model.diagramStates[second.id] == nil)
        #expect(model.diagramState(for: rebound) === tracked)
        #expect(tracked.selectedNode == "B" && tracked.automatic == false)
        try f.write("guide.md", "# 删除图形")
        try await Self.wait("清除失效图形状态") {
            model.document?.diagramCount == 0 && model.pinned == nil && model.diagramStates.isEmpty
        }
        model.showToast("旧消息")
        model.showToast("新消息", icon: "star")
        #expect(model.toast?.message == "新消息" && model.toast?.icon == "star")
        try await Self.wait("消息自动消失") { model.toast == nil }
    }

    @Test func appearancePopoverSettingsCacheAndE2ERunner() async throws {
        let f = try Fixture(), model = f.model
        defer { f.close() }
        let other = ReaderModel(coordinator: model.coordinator)
        #expect(model.effectiveFontSize == 16)
        f.mount(ThemePopover(model: model))
        try await f.press("theme.Solarized Light")
        #expect(model.effectivePaper == .solarizedLight && other.effectivePaper == .system)
        try await f.press("theme.跟随系统")
        #expect(model.paperOverride == nil)
        #expect(f.element("theme.setDefault")?.isAccessibilityEnabled?() == false)
        #expect(f.element("theme.reset")?.isAccessibilityEnabled?() == false)
        try await f.press("theme.Solarized Light")
        try await f.snapshot("theme")
        try await f.press("theme.setDefault")
        #expect(model.paperOverride == nil && other.effectivePaper == .solarizedLight)
        #expect(model.toast?.message == "已设为默认主题")
        try await f.press("theme.Tokyo Night")
        #expect(model.effectivePaper == .tokyoNight && other.effectivePaper == .solarizedLight)
        model.preferences.defaultPaper = .tokyoNight
        try await f.settle()
        #expect(f.element("theme.setDefault")?.isAccessibilityEnabled?() == false)
        #expect(f.element("theme.reset")?.isAccessibilityEnabled?() == true)
        model.preferences.defaultPaper = .solarizedLight
        f.mount(AppearancePopover(model: model))
        try await f.press("font.increase")
        #expect(f.element("theme.Tokyo Night") == nil)
        #expect(model.effectiveFontSize == 17 && other.effectiveFontSize == 16)
        try await f.press("font.decrease")
        #expect(model.effectiveFontSize == 16)
        try await f.press("font.decrease")
        let segments = f.views(NSSegmentedControl.self)
        let fonts = try #require(segments.first { $0.accessibilityIdentifier() == "appearance.fontFamily" })
        #expect(fonts.segmentCount == 3 && fonts.selectedSegment == 0)
        fonts.selectedSegment = 1
        #expect(fonts.sendAction(fonts.action, to: fonts.target))
        #expect(model.effectiveFontFamily == .serif && other.effectiveFontFamily == .sans)
        let widths = try #require(segments.first { $0.accessibilityIdentifier() == "appearance.width" })
        #expect(widths.segmentCount == 3 && widths.selectedSegment == 0)
        widths.selectedSegment = 1
        #expect(widths.sendAction(widths.action, to: widths.target))
        #expect(model.effectiveColumnWidth == .technical && other.effectiveColumnWidth == .reading)
        try await f.snapshot("appearance")
        try await f.press("appearance.reset")
        #expect(!model.hasTypographyOverride && model.effectiveFontSize == 16)
        #expect(model.effectiveFontFamily == .sans && model.effectiveColumnWidth == .reading)
        #expect(model.paperOverride == .tokyoNight)
        f.mount(ThemePopover(model: model))
        try await f.press("theme.reset")
        #expect(!model.hasAppearanceOverride && model.effectivePaper == .solarizedLight)
        let disk = model.cache
        let before = await disk.stats()
        #expect(before.count == 0 && before.bytes == 0)
        _ = await disk.render("flowchart TD\nA --> B", dark: false)
        let cached = await disk.stats()
        #expect(cached.count == 1 && cached.bytes > 100)
        model.coordinator.settingsPane = .storage
        f.mount(ReaderSettings(coordinator: model.coordinator))
        try await f.snapshot("settings")
        #expect(f.element("settings.cache") != nil)
        try await f.press("settings.clear")
        let cleared = await disk.stats()
        #expect(cleared.count == 0 && cleared.bytes == 0)
        model.coordinator.settingsPane = .reading
        try await f.snapshot("settings-reading")
        #expect(f.element("settings.preview") != nil)
        model.preferences.defaultPaper = .system
        #expect(PareoApp.launchURL(["-ApplePersistenceIgnoreState", "YES", "--", f.main.path]) == f.main)
        #expect(PareoApp.launchURL(["-psn_0_123", f.sibling.path]) == f.sibling)
        #expect(PareoApp.launchURL(["-AppleLanguages", "(zh-Hans)", "--"]) == nil)
        let scenario = f.root.appendingPathComponent("scenario.json")
        let report = f.root.appendingPathComponent("report.json")
        let screenshots = f.root.appendingPathComponent("screenshots", isDirectory: true)
        let request: [String: Any] = ["main": f.main.path, "sibling": f.sibling.path, "query": "Pareo", "update": true]
        try JSONSerialization.data(withJSONObject: request).write(to: scenario)
        f.mount(ReaderWindow(model: model))
        try await f.settle()
        func execute() async throws {
            _ = try await E2ERunner.execute(scenario: scenario, report: report, screenshots: screenshots,
                                            model: model, window: f.window)
        }
        func readReport() throws -> [String: Any] {
            let data = try Data(contentsOf: report)
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        try await execute()
        let result = try readReport()
        #expect(result["passed"] as? Bool == true)
        let steps = try #require(result["steps"] as? [[String: Any]])
        #expect(steps.count >= 8 && steps.allSatisfy { $0["passed"] as? Bool == true })
        let names = try #require(result["screenshots"] as? [String])
        let luma = try #require(result["meanLuma"] as? [String: Double])
        let digests = try #require(result["digest"] as? [String: String])
        let fixed = (1...7).map { "e2e-paper-\($0).png" }
        #expect(Set(fixed.compactMap { digests[$0] }).count == 7)
        let levels = try fixed.map { try #require(luma[$0]) }
        let light = try #require(levels.prefix(3).min())
        let dark = try #require(levels.suffix(4).max())
        #expect(light - dark >= 60)
        #expect(steps.contains { ($0["name"] as? String)?.contains("⌘R") == true })
        #expect(names.contains("e2e-paper-0.png"))
        for name in names {
            let url = screenshots.appendingPathComponent((name as NSString).lastPathComponent)
            let image = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
            #expect(image.pixelsWide >= 560 && image.pixelsHigh >= 420)
        }
        let launch: [String: Any] = ["main": f.main.path, "launchOnly": true]
        try JSONSerialization.data(withJSONObject: launch).write(to: scenario)
        try await execute()
        let launched = try readReport()
        #expect(launched["screenshots"] as? [String] == ["e2e-launch.png"])
        try Data("invalid JSON".utf8).write(to: scenario)
        do {
            try await execute()
            throw Failure.unexpectedSuccess
        } catch is Failure { throw Failure.unexpectedSuccess }
        catch {
            let failed = try readReport()
            #expect(failed["passed"] as? Bool == false)
        }
    }
}
#endif
