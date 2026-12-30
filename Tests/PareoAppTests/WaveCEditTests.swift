#if os(macOS)
import AppKit
import SwiftUI
import Testing
import PareoCore
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveCEditTests {
    @MainActor private struct Fixture {
        let directory: URL
        let file: URL
        let other: URL
        let reader: ReaderModel

        init(_ contents: Data = Data("# 原文\n\n原始内容\n".utf8), suffix: String = "md") throws {
            _ = NSApplication.shared
            let name = "pareo.edit." + UUID().uuidString
            let defaults = try #require(UserDefaults(suiteName: name))
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
            file = directory.appendingPathComponent("source." + suffix)
            other = directory.appendingPathComponent("other.md")
            reader = ReaderModel(defaults: defaults, cache: DiagramCache())
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try contents.write(to: file)
            try Data("# 其他".utf8).write(to: other)
        }

        func clear() {
            reader.finishReading()
            reader.defaults.removePersistentDomain(forName: directory.lastPathComponent)
            try? FileManager.default.removeItem(at: directory)
        }

        func start() async throws {
            reader.open(file)
            try await loaded()
            reader.beginEditing()
            try #require(reader.isEditing && reader.viewMode == .split)
        }

        func loaded() async throws {
            for _ in 0..<200 where reader.busy { try await Task.sleep(for: .milliseconds(16)) }
            try #require(!reader.busy && reader.error == nil && reader.document != nil)
        }
    }

    @Test func canonicalOwnerAndSavePreserveSource() async throws {
        let bom = Data([0xef, 0xbb, 0xbf])
        let f = try Fixture(bom + Data("# 原文\r\n正文\r\n".utf8))
        defer { f.clear() }
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: f.file.path)
        let alias = f.directory.appendingPathComponent("alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: f.file)
        let m = f.reader
        try await f.start()
        let other = ReaderModel(coordinator: m.coordinator)
        other.openInPlace(alias)
        for _ in 0..<100 where other.busy { try await Task.sleep(for: .milliseconds(20)) }
        try #require(other.canonicalDocument === m.canonicalDocument)
        other.beginEditing()
        #expect(!other.isEditing && m.canonicalDocument?.buffer === m)
        m.sourceChanged("# 新文\n正文\n")
        #expect(try Data(contentsOf: f.file) == bom + Data("# 原文\r\n正文\r\n".utf8))
        #expect(m.save())
        #expect(!m.isDirty && !m.externalConflict && m.loadedStamp == FileStamp(f.file))
        #expect(m.toast?.message == "已保存")
        #expect(try Data(contentsOf: f.file) == bom + Data("# 新文\r\n正文\r\n".utf8))
        #expect(try Reader.readSource(f.file).posixPermissions == 0o640)
        m.endEditing()
        #expect(!m.isEditing && m.viewMode == .reading)
        other.beginEditing()
        #expect(other.isEditing && other.canonicalDocument?.buffer === other)
        other.sourceChanged("stale")
        #expect(!other.save() && other.externalConflict)
        other.respondToConflict(.keep)
        #expect(try Reader.readSource(f.file).normalizedText == "# 新文\n正文\n")
    }

    @Test func conflictWatcherKeepCopyAndConfirmedReload() async throws {
        let f = try Fixture()
        defer { f.clear() }
        let m = f.reader
        try await f.start()
        let monitor = Task { await m.watch(f.file) }
        defer { monitor.cancel() }
        m.sourceChanged("# 我的草稿")
        let external = Data("# 磁盘更新".utf8)
        try external.write(to: f.file, options: .atomic)
        for _ in 0..<150 where m.editPrompt == nil { try await Task.sleep(for: .milliseconds(20)) }
        try #require(m.externalConflict && m.editPrompt == .conflict)
        m.respondToConflict(.keep)
        #expect(m.isDirty && m.editPrompt == nil && m.sourceText == "# 我的草稿")
        #expect(!m.save() && m.editPrompt == .conflict)
        m.selectDestination = { _ in f.file }
        m.respondToConflict(.copy)
        #expect(m.isDirty && m.externalConflict)
        #expect(try Data(contentsOf: f.file) == external)
        m.selectDestination = { _ in f.other }
        #expect(!m.save())
        m.respondToConflict(.copy)
        #expect(m.isEditing && !m.externalConflict && !m.isDirty && m.openURL == f.other)
        #expect(try Data(contentsOf: f.file) == external)
        #expect(try Data(contentsOf: f.other) == Data("# 我的草稿".utf8))
        m.sourceChanged("副本已改动")
        try Data("# 第二次更新".utf8).write(to: f.other)
        #expect(!m.save())
        m.respondToConflict(.reload)
        #expect(m.editPrompt == .confirmReload)
        m.confirmReload(false)
        #expect(m.sourceText == "副本已改动" && m.isDirty)
        #expect(!m.save())
        m.respondToConflict(.reload)
        m.confirmReload(true)
        try await f.loaded()
        #expect(!m.isEditing && !m.isDirty && !m.externalConflict)
        #expect(m.viewMode == .source && m.sourceText == "# 第二次更新")
    }

    @Test func sameSizeRewriteAndConflictDuringDocumentSwitch() async throws {
        let f = try Fixture(Data("first".utf8))
        defer { f.clear() }
        let m = f.reader
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: f.file.path)
        try await f.start()
        m.sourceChanged("draft")
        let handle = try FileHandle(forWritingTo: f.file)
        try handle.write(contentsOf: Data("other".utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: f.file.path)
        #expect(m.loadedStamp?.inode == FileStamp(f.file)?.inode)
        #expect(!m.save() && m.editPrompt == .conflict)
        #expect(try Data(contentsOf: f.file) == Data("other".utf8))
        m.respondToConflict(.keep)
        m.open(f.other)
        m.respondToChanges(.discard)
        try #require(m.busy)
        m.markConflict()
        #expect(m.editPrompt == nil)
        try await f.loaded()
        #expect(m.openURL == f.other && m.editPrompt == nil && !m.externalConflict)
    }

    @Test func openReloadAndEndEditingDoNotLoseDraft() async throws {
        let f = try Fixture()
        defer { f.clear() }
        let m = f.reader
        try await f.start()
        m.sourceChanged("keep")
        m.open(f.other)
        #expect(m.editPrompt == .unsaved && !m.busy)
        m.respondToChanges(.cancel)
        #expect(m.isEditing && m.isDirty && m.openURL == f.file && m.sourceText == "keep")
        m.reload()
        m.respondToChanges(.discard)
        try await f.loaded()
        #expect(!m.isDirty && m.sourceText.contains("原始内容"))
        m.beginEditing()
        m.sourceChanged("# 已保存")
        m.open(f.other)
        m.respondToChanges(.save)
        try await f.loaded()
        #expect(m.openURL == f.other && !m.isEditing && m.viewMode == .reading)
        #expect(try Reader.readSource(f.file).text == "# 已保存")
        m.beginEditing()
        m.sourceChanged("# 不保留")
        m.endEditing()
        m.respondToChanges(.cancel)
        #expect(m.isDirty && m.sourceText == "# 不保留")
        m.setViewMode(.reading)
        m.respondToChanges(.discard)
        try await f.loaded()
        #expect(!m.isEditing && m.viewMode == .reading && m.sourceText == "# 其他")
        m.beginEditing()
        m.sourceChanged("# 切换失败")
        m.open(f.directory.appendingPathComponent("missing.md"))
        m.respondToChanges(.discard)
        m.markConflict()
        for _ in 0..<100 where m.busy { try await Task.sleep(for: .milliseconds(20)) }
        #expect(m.error != nil && m.isDirty && m.sourceText == "# 切换失败")
        #expect(m.editPrompt == .conflict)
    }

    @Test func sourceOnlyDraftLossyAndReadOnlyNeverOverwrite() async throws {
        for lossy in [false, true] {
            let original = lossy ? Data([0x61, 0xff]) : Data("text".utf8)
            let f = try Fixture(original, suffix: "txt")
            defer { f.clear() }
            if !lossy {
                try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: f.file.path)
            }
            let m = f.reader
            try await f.start()
            #expect(m.sourceMetadata.isLossy == lossy && m.toast != nil)
            m.sourceChanged("# just plain text\nline")
            for _ in 0..<120 where m.previewPending { try await Task.sleep(for: .milliseconds(20)) }
            #expect(m.document?.kind == .plain && m.plainText?.text == m.sourceText)
            var reason = ""
            m.selectDestination = { reason = $0; return nil }
            #expect(!m.save() && !reason.isEmpty && m.isDirty)
            let copy = f.directory.appendingPathComponent("copy.txt")
            m.selectDestination = { _ in copy }
            #expect(m.save())
            #expect(try Data(contentsOf: f.file) == original)
            #expect(try Reader.readSource(copy).text == m.sourceText)
            #expect(!m.isDirty && !m.sourceMetadata.isLossy)
        }
    }

    @Test func saveAsUsesDefaultPermissionsAndNormalizesFallback() async throws {
        let original = Data("a\r\nb\rc".utf8)
        let f = try Fixture(original)
        defer { f.clear() }
        let m = f.reader
        try await f.start()
        let copy = f.directory.appendingPathComponent("copy.md")
        let normalMode = try #require(Reader.readSource(f.other).posixPermissions)
        m.sourceChanged("甲\r\n乙\r丙\n丁")
        m.selectDestination = { _ in copy }
        try #require(m.saveAs())
        let expected = "甲\n乙\n丙\n丁"
        #expect(try Data(contentsOf: copy) == Data(expected.utf8))
        #expect(try Data(contentsOf: f.file) == original)
        #expect(try Reader.readSource(copy) == m.sourceMetadata)
        #expect(m.sourceMetadata.posixPermissions == normalMode && normalMode & 0o111 == 0)
        #expect(m.sourceText == expected && m.savedText == expected && !m.isDirty)
        #expect(m.sourceLines.starts == SourceLineIndex(expected).starts)
    }

    @Test func actualWindowRefusesToCloseOnSaveFailureAndCancel() async throws {
        let f = try Fixture()
        defer { f.clear() }
        let m = f.reader
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        m.makeUntitled()
        window.contentViewController = NSHostingController(rootView: ReaderWindow(model: m)
            .frame(width: 560, height: 420).environment(\.accessibilityEnabled, true))
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(200))
        m.sourceChanged("# 未保存草稿")
        try #require(m.window === window && window.isDocumentEdited)
        let invalid = f.directory.appendingPathComponent("absent/path.md")
        for target in [nil, invalid] {
            m.selectDestination = { _ in target }
            window.performClose(nil)
            try #require(m.editPrompt == .unsaved)
            let sheet = try #require(m.windowGuard?.presentedSheet)
            try await Task.sleep(for: .milliseconds(120))
            #expect(sheet.contentView?.bounds.size == CGSize(width: 486, height: 221))
            try #require(ReaderAccessibility.press("unsaved.save", in: sheet))
            try await Task.sleep(for: .milliseconds(150))
            #expect(m.isDirty && m.sourceText == "# 未保存草稿" && m.openURL == nil)
            #expect(window.isVisible && m.editPrompt == nil)
        }
        #expect(m.toast?.message.contains("保存失败") == true)
        window.performClose(nil)
        m.respondToChanges(.cancel)
        #expect(window.isVisible)
        window.performClose(nil)
        m.selectDestination = { _ in f.other }
        m.respondToChanges(.save)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!window.isVisible && !m.isDirty && m.window == nil)
        #expect(try Data(contentsOf: f.other) == Data("# 未保存草稿".utf8))
    }

    @Test func cleanWindowWithEditPromptBlocksClose() throws {
        let f = try Fixture()
        defer { f.clear() }
        let m = f.reader
        let window = NSWindow()
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let delegate = ReaderWindowDelegate(window: window, model: m)
        m.editPrompt = .conflict
        try #require(!m.isDirty && !m.isComposing)
        #expect(!delegate.windowShouldClose(window))
        #expect(m.toast?.message == "请先处理当前弹窗" && m.editPrompt == .conflict)
    }

    @Test func cleanSessionWithEditPromptBlocksQuit() async throws {
        let f = try Fixture()
        defer { f.clear() }
        let m = f.reader
        let delegate = PareoApplicationDelegate()
        delegate.coordinator = m.coordinator
        m.editPrompt = .conflict
        try #require(!m.isDirty && !m.isComposing)
        try #require(delegate.applicationShouldTerminate(.shared) == .terminateLater)
        for _ in 0..<100 where m.toast == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(m.toast?.message == "请先处理当前弹窗" && m.editPrompt == .conflict)
        var quit: Bool?
        m.coordinator.confirmTermination { quit = $0 }
        #expect(quit == false)
    }

    @Test func quitDecisionsCoverAllWindowsAndRejectOtherEditorsTarget() async throws {
        let f = try Fixture()
        defer { f.clear() }
        let m = f.reader
        try await f.start()
        var second: ReaderModel?
        let coordinator = m.coordinator
        coordinator.presentWindow = { [weak coordinator] id in second = coordinator?.session(for: id) }
        defer { coordinator.presentWindow = nil }
        coordinator.newDocument()
        let n = try #require(second)
        m.sourceChanged("first")
        n.sourceChanged("second")
        n.selectDestination = { _ in f.file }
        #expect(!n.saveAs() && n.isDirty)
        var quit: Bool?
        coordinator.confirmTermination { quit = $0 }
        let first = m.editPrompt == .unsaved ? m : n
        let last = first === m ? n : m
        first.confirmChanges { #expect(!$0) }
        #expect(first.toast?.message == "请先处理当前弹窗" && first.editPrompt == .unsaved)
        first.respondToChanges(.discard)
        #expect(quit == nil && last.editPrompt == .unsaved)
        last.respondToChanges(.cancel)
        #expect(quit == false && n.isDirty && m.isDirty)
        coordinator.confirmTermination { quit = $0 }
        for _ in 0..<2 { (m.editPrompt == .unsaved ? m : n).respondToChanges(.discard) }
        #expect(quit == true)
    }

    @Test func livePreviewScrollAndSplitResizePreserveSelection() async throws {
        let lines = (1...120).map { "# 标题 \($0)" }.joined(separator: "\n")
        let f = try Fixture(Data(lines.utf8))
        defer { f.clear() }
        let m = f.reader
        try await f.start()
        let size = CGSize(width: 1060, height: 540)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingController(rootView: ReaderWindow(model: m).frame(width: size.width, height: size.height))
        window.contentViewController = host
        window.setContentSize(size)
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(400))
        let pane = m.sourcePane
        let scroll = try #require(m.scrollView)
        let selection = NSRange(location: 2, length: 2)
        pane.textView.setSelectedRange(selection)
        var ancestor = pane.superview
        while ancestor != nil && !(ancestor is NSSplitView) { ancestor = ancestor?.superview }
        let divider = try #require(ancestor as? NSSplitView)
        let oldWidth = scroll.frame.width
        let target: CGFloat = pane.frame.width < 410 ? 440 : 360
        divider.setPosition(target, ofDividerAt: 0)
        try await Task.sleep(for: .milliseconds(230))
        #expect(abs(pane.frame.width - target) < 3)
        #expect(abs(scroll.frame.width - oldWidth) > 20)
        #expect(abs(scroll.frame.width + pane.frame.width - divider.frame.width) < 3)
        func scrollPreview(_ y: CGFloat) async throws {
            let center = NotificationCenter.default
            center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(220))
            center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        }
        try await scrollPreview(1800)
        let visibleLine = pane.firstVisibleLine
        #expect(visibleLine > 10 && visibleLine == m.sourceLine)
        m.syncOverride = false
        try await scrollPreview(600)
        #expect(pane.firstVisibleLine == visibleLine && m.sourceLine != visibleLine)
        host.rootView = ReaderWindow(model: m).frame(width: 680, height: 640)
        window.setContentSize(CGSize(width: 680, height: 640))
        try await Task.sleep(for: .milliseconds(260))
        #expect(pane.frame.width > 600 && scroll.frame.width > 600)
        #expect(pane.textView.selectedRange() == selection && scroll === m.scrollView)
    }

    @Test func editingRetainsSourceRangeAndUnchangedDiagramState() async throws {
        let suffix = "\n\n```mermaid\nflowchart LR\n A --> B\n```\n"
        let f = try Fixture(Data(("# 第一节\n\n原内容\n下一行" + suffix).utf8))
        defer { f.clear() }
        let m = f.reader
        try await f.start()
        let paragraph = try #require(m.document?.blocks.first { $0.kind == .prose })
        let diagram = try #require(m.diagrams.first)
        let state = m.diagramState(for: diagram)
        state.selectedNode = "A"
        m.pin(diagram)
        m.sourceScrolled(4)
        #expect(m.anchor == paragraph.id)
        m.syncOverride = false
        m.sourceChanged("# 第一节\n\n编辑后\n下一行" + suffix)
        m.sourceCaret(line: 7, column: 1)
        for _ in 0..<100 where m.previewPending { try await Task.sleep(for: .milliseconds(20)) }
        #expect(m.anchor != paragraph.id && m.sourceLine == 3)
        let unchanged = try #require(m.pinned)
        #expect(m.diagramState(for: unchanged) === state && state.selectedNode == "A")
        m.syncOverride = true
        m.sourceCaret(line: 8, column: 3)
        #expect(m.anchor == unchanged.id)
        m.sourceChanged("# 最新版本\n\n编辑后\n下一行" + suffix)
        m.sourceCaret(line: 1, column: 4)
        #expect(m.anchor == unchanged.id)
        for _ in 0..<100 where m.previewPending { try await Task.sleep(for: .milliseconds(20)) }
        #expect(m.sourceLine == 1 && m.document?.headings.first?.text == "最新版本")
    }
}
#endif
