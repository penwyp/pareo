#if os(macOS)
import AppKit
import Testing
@testable import PareoApp

@MainActor @Suite(.serialized)
struct SessionTests {
    private struct Sandbox {
        let suite = "pareo.session." + UUID().uuidString
        let defaults: UserDefaults
        let urls: [URL]
        let root: URL

        init() throws {
            defaults = try #require(UserDefaults(suiteName: suite))
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
            root = folder
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            urls = ["a.md", "b.md", "c.txt"].map { folder.appendingPathComponent($0) }
            for url in urls {
                try "# Start\n\nbody\n\n## Two\n\nsecond".write(to: url, atomically: true, encoding: .utf8)
            }
        }

        func clear() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func loaded(_ reader: ReaderModel, _ url: URL) async throws {
        for _ in 0..<300 where reader.busy || reader.awaitingStartup {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!reader.busy && reader.openError == nil && reader.openURL == url)
    }

    @Test func deepMarkdownFallbackInReaderSession() async throws {
        let files = try Sandbox()
        defer { files.clear() }
        let url = files.urls[0]
        let prefix = String(repeating: "Ordinary **bold** paragraph with 中文 and `code`.\n\n", count: 7000)
        let deep = String(repeating: "> ", count: 66) + "Deep quote preserves the content.\n\n"
        try (prefix + deep + "# After deep block\n\nTail.").write(to: url, atomically: true, encoding: .utf8)
        let reader = SessionCoordinator(defaults: files.defaults, initialURL: url).session()
        try await loaded(reader, url)
        #expect(reader.document?.headings.last?.text == "After deep block")
        #expect(reader.document?.blocks.last?.text == "Tail.")
        #expect(reader.document?.blocks.last?.line == 14005)
    }

    @Test func launchOnceRestoreAndExplicitClose() async throws {
        let files = try Sandbox()
        defer { files.clear() }
        let url = files.urls[0]
        let app = SessionCoordinator(defaults: files.defaults, initialURL: url)
        app.recents.add(files.urls[1])
        let primary = app.session()
        #expect(primary.pendingURL == url && !primary.awaitingStartup && app.consumeLaunchURL() == nil)
        try await loaded(primary, url)
        let anchor = try #require(primary.document?.headings.last?.id)
        primary.navigate(anchor)
        primary.savePosition()
        let extra = app.session()
        #expect(!extra.busy && extra.openURL == nil && extra.showEmptyOpen)
        let resumed = SessionCoordinator(defaults: files.defaults).session()
        try await loaded(resumed, url)
        #expect(resumed.anchor == anchor && resumed.position.activeHeadingTitle == "Two")
        #expect(!resumed.canGoBack)
        resumed.coordinator.close(resumed)
        #expect(!resumed.coordinator.closedTabs.isEmpty)
        let next = SessionCoordinator(defaults: files.defaults).session()
        try await Task.sleep(for: .milliseconds(40))
        #expect(next.document == nil && !next.busy && next.recentDocuments.first?.url == url)
        files.defaults.removeObject(forKey: "pareo.closedLastDocument")
        for behavior in [StartupBehavior.showRecent, .emptyOpen] {
            app.preferences.startupBehavior = behavior
            let cold = SessionCoordinator(defaults: files.defaults).session()
            try await Task.sleep(for: .milliseconds(40))
            #expect(cold.document == nil && !cold.awaitingStartup && !cold.busy)
            #expect(cold.showEmptyOpen == (behavior == .emptyOpen))
        }
    }

    @Test func finderOpenTakesPriorityOverRestoreAndReusesReader() async throws {
        let files = try Sandbox()
        defer { files.clear() }
        let app = SessionCoordinator(defaults: files.defaults)
        app.recents.add(files.urls[2])
        app.waitingForLaunchFiles = true
        let delegate = PareoApplicationDelegate()
        delegate.coordinator = app
        delegate.application(.shared, open: [files.urls[0]])
        #expect(app.openSessions.isEmpty)
        let reader = app.session()
        #expect(reader.awaitingStartup && !reader.busy)
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        try await loaded(reader, files.urls[0])
        #expect(!reader.canGoBack)
        delegate.application(.shared, open: [files.urls[1]])
        try await loaded(reader, files.urls[1])
        #expect(app.openSessions.count == 1 && reader.canGoBack)
    }

    @Test func multiOpenReuseAndReopenKeepSeparatePositions() async throws {
        let files = try Sandbox()
        defer { files.clear() }
        let app = SessionCoordinator(defaults: files.defaults, initialURL: files.urls[0])
        let first = app.session()
        try await loaded(first, files.urls[0])
        var windows: [ReaderModel] = []
        app.presentWindow = { [weak app] id in
            if let app { windows.append(app.session(for: id)) }
        }
        defer { app.presentWindow = nil }
        let anchor = try #require(first.document?.headings.last?.id)
        first.navigate(anchor)
        first.paperOverride = .solarizedLight
        first.fontFamilyOverride = .mono
        first.columnWidthOverride = .full
        first.changeFont(18)
        #expect(first.effectiveFontSize == 30)
        #expect(first.handleDroppedURLs([files.urls[1], files.root.appendingPathComponent("other.bin"), files.urls[2]]))
        try #require(windows.count == 2)
        try await loaded(windows[0], files.urls[1])
        try await loaded(windows[1], files.urls[2])
        #expect(first.anchor == anchor && first.openURL == files.urls[0])
        #expect(app.openURLs.count == 3 && first.toast?.message.contains("已跳过 1 项") == true)
        let other = windows[0]
        other.open(files.urls[0])
        #expect(other.openURL == files.urls[1] && windows.count == 2)
        app.preferences.sameFileBehavior = .newTab
        other.open(files.urls[0])
        try #require(windows.count == 3)
        let copy = windows[2]
        try await loaded(copy, files.urls[0])
        #expect(copy.canonicalDocument === first.canonicalDocument && !copy.hasAppearanceOverride)
        #expect(copy.effectiveColumnWidth == .reading && copy.effectiveFontFamily == .sans)
        app.preferences.defaultPaper = .githubDark
        #expect(first.effectivePaper == .solarizedLight && copy.effectivePaper == .githubDark)
        first.resetDocumentAppearance()
        #expect(!first.hasAppearanceOverride && first.effectivePaper == .githubDark)
        app.close(first)
        app.reopenClosedTab(from: other)
        try #require(windows.count == 4)
        try await loaded(windows[3], files.urls[0])
        #expect(windows[3].anchor == anchor && app.closedTabs.isEmpty)
    }

    @Test func navigationOnlyTracksExplicitJumpsAndFailedOpenIsAtomic() async throws {
        let files = try Sandbox()
        defer { files.clear() }
        let app = SessionCoordinator(defaults: files.defaults, initialURL: files.urls[0])
        let model = app.session()
        try await loaded(model, files.urls[0])
        let first = try #require(model.document?.blocks.first?.id)
        let section = try #require(model.document?.headings.last?.id)
        model.anchor = section
        model.beginSearch()
        model.query = "body"
        await model.refreshSearch(debounce: false)
        model.endSearch()
        model.selectSidebar(.history)
        model.paperOverride = .solarizedLight
        #expect(!model.canGoBack)
        model.anchor = first
        model.navigate(section)
        let version = model.revision
        model.back()
        #expect(model.anchor == first && model.canGoForward && model.revision == version)
        model.forward()
        #expect(model.anchor == section && model.revision == version)
        model.open(files.urls[1])
        model.open(files.urls[0])
        try await loaded(model, files.urls[0])
        #expect(model.revision == version && model.anchor == section)
        model.commandPalette = true
        model.openQuickResult(files.root.appendingPathComponent("missing.md"), newTab: true)
        for _ in 0..<300 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.openError?.fileName == "missing.md" && model.openError?.reason.contains("不存在") == true)
        #expect(model.commandPalette && app.openSessions.count == 1)
        #expect(model.anchor == section && model.revision == version && model.effectivePaper == .solarizedLight)
        model.open(files.urls[1])
        try await loaded(model, files.urls[1])
        #expect(!model.hasAppearanceOverride && !model.canGoForward)
        model.back()
        try await loaded(model, files.urls[0])
        #expect(model.anchor == section)
    }
}
#endif
