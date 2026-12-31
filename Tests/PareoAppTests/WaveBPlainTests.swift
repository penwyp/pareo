#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveBPlainTests {
    @Test func mixedLineEndingsAndVeryLongSelections() throws {
        _ = NSApplication.shared
        let prefix = "🦊\r\n甲\r\n\n乙\r"
        let source = prefix + String(repeating: "a", count: 16_382) + "needle" + String(repeating: "中", count: 20_000)
        let plain = try PlainTextDocument(source, byteCount: 10 * 1_024 * 1_024)
        #expect(plain.byteCountLabel == "10 MiB")
        #expect(plain.lineStarts == [0, 4, 7, 8, 10])
        #expect(plain.hasContinuations)
        let hit = (source as NSString).range(of: "needle")
        #expect(plain.line(at: hit.location) == 5)
        #expect(plain.displayOffset(hit.location + 2) == hit.location + 3)
        let view = LogTextView(usingTextLayoutManager: true)
        view.plain = plain
        view.string = plain.displayText
        view.selectAll(nil)
        #expect(view.selectedSource(in: plain) == source)
        let destination: NSPasteboard? = NSPasteboard(name: .init(UUID().uuidString))
        if let board = destination {
            defer { board.releaseGlobally() }
            #expect(view.writeSelection(to: board, types: [.string]))
            #expect(board.string(forType: .string) == source)
        }
    }

    @Test func semanticLogColors() throws {
        func level(_ value: String) -> LogLevel? {
            LogLevel.level(in: value as NSString, range: NSRange(location: 0, length: value.utf16.count))
        }
        func hex(_ color: NSColor) -> Int {
            Int((color.redComponent * 255).rounded()) << 16
                | Int((color.greenComponent * 255).rounded()) << 8
                | Int((color.blueComponent * 255).rounded())
        }
        #expect(level("12:00 WARN") == .warning && level("WARNING memory") == .warning)
        #expect(level("ERROR job failed") == .error && level("FATAL after WARN") == .error)
        #expect(level("INFO healthy") == nil)
        for paper in Paper.lightThemes + Paper.darkThemes {
            let warning = LogLevel.warning.colors(paper), error = LogLevel.error.colors(paper)
            #expect(hex(warning.ink) == (paper.isDarkTheme ? 0xf2c97d : 0x92621f))
            #expect(hex(warning.background) == (paper.isDarkTheme ? 0x3b3118 : 0xfff2cd))
            #expect(hex(error.ink) == (paper.isDarkTheme ? 0xf59a9a : 0xa53a32))
            #expect(hex(error.background) == (paper.isDarkTheme ? 0x3e2022 : 0xfde7e5))
        }
    }

    @Test func nativeLogSelectionWrappingFindAndJump() async throws {
        _ = NSApplication.shared
        let suite = "pareo.plain." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = ReaderModel(defaults: defaults, cache: DiagramCache())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".log")
        defer { try? FileManager.default.removeItem(at: file) }
        var lines = (1...240).map { "\($0) INFO 一般日志" }
        lines[0] = String(repeating: "abcdefghijklmnop", count: 36)
        lines[50] = "50 WARN slow"
        lines[51] = "51 ERROR failure"
        lines[52] = "52 WARNING backup"
        lines[160] = "160 WARN last"
        try lines.joined(separator: "\r\n").write(to: file, atomically: true, encoding: .utf16)
        model.open(file)
        for _ in 0..<100 where model.plainText == nil { try await Task.sleep(for: .milliseconds(20)) }
        let plain = try #require(model.plainText)
        #expect(plain.encoding == "UTF-16")
        let size = CGSize(width: 780, height: 540)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.contentViewController = nil; window.close() }
        window.contentViewController = NSHostingController(rootView: PlainTextView(model: model, paper: .githubLight)
            .frame(width: size.width, height: size.height)
            .environment(\.accessibilityEnabled, true))
        window.setContentSize(size)
        window.orderFrontRegardless()

        func settle() async throws {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(90))
            window.displayIfNeeded()
        }
        try await settle()
        let pane = try #require(model.scrollView?.superview as? PlainTextPane)
        let text = pane.textView
        let layout = try #require(text.textLayoutManager)
        func attributes(at offset: Int) throws -> [NSAttributedString.Key: Any] {
            let start = try #require(layout.location(layout.documentRange.location, offsetBy: offset))
            var result = [NSAttributedString.Key: Any]()
            layout.enumerateRenderingAttributes(from: start, reverse: false) { _, attributes, range in
                if layout.offset(from: range.location, to: start) >= 0 { result = attributes }
                return false
            }
            return result
        }
        #expect(text.textLayoutManager != nil && text.isSelectable && !text.isEditable)
        #expect(pane.gutter.bounds.width == 72)
        #expect(!pane.wrap && pane.scroll.hasHorizontalScroller)
        #expect(text.frame.width > pane.scroll.contentSize.width)
        #expect(text.visibleRows().first?.height == 24)
        text.setSelectedRange(NSRange(location: 1, length: plain.lineStarts[2]))
        let selection = text.selectedRange()
        try #require(ReaderAccessibility.press("plain.wrap", in: window))
        try await settle()
        #expect(pane.wrap && !pane.scroll.hasHorizontalScroller)
        #expect(text.frame.width == pane.scroll.contentSize.width)
        #expect(text.visibleRows().first?.height ?? 0 > 24)
        #expect(text.selectedRange() == selection)

        model.goToLine()
        try await settle()
        func field(_ view: NSView) -> ReaderTextField? {
            if let input = view as? ReaderTextField, input.identifier?.rawValue == "plain.goto" { return input }
            return view.subviews.lazy.compactMap(field).first
        }
        let input = try #require(window.contentView.flatMap(field))
        window.makeFirstResponder(input)
        let editor = try #require(input.currentEditor() as? NSTextView)
        editor.insertText("51", replacementRange: editor.selectedRange())
        try await settle()
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await settle()
        #expect(!model.showGoToLine)
        #expect(pane.firstVisibleLine == 51)
        #expect(text.visibleRows().prefix(2).compactMap(\.level) == [.warning, .error])
        let error = try attributes(at: plain.lineStarts[51])
        #expect(error[.foregroundColor] as? NSColor == LogLevel.error.colors(.githubLight).ink)

        model.beginSearch()
        model.query = "WARN"
        model.searchOptions = SearchOptions(caseSensitive: true, wholeWord: true)
        await model.refreshSearch(debounce: false)
        try await settle()
        #expect(model.hitCount == 2)
        #expect(model.plainMatch?.location == plain.lineStarts[50] + 3)
        #expect(text.visibleRows().contains { $0.line == 51 })
        let current = try attributes(at: plain.lineStarts[50] + 3)
        #expect(current[.underlineStyle] as? Int == NSUnderlineStyle.thick.rawValue)
        #expect(current[.backgroundColor] as? NSColor == NSColor(Paper.githubLight.searchCurrent))
        model.moveMatch(1)
        try await settle()
        #expect(text.visibleRows().contains { $0.line == 161 })
        #expect(text.selectedRange() == selection)
        model.moveMatch(-1)
        try await settle()
        let before = pane.scroll.contentView.bounds
        if let path = ProcessInfo.processInfo.environment["PAREO_RENDER_DIR"], let view = window.contentView {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("native-plain.png"))
        }
        model.endSearch()
        try await settle()
        #expect(pane.scroll.contentView.bounds == before)
        let restored = try attributes(at: plain.lineStarts[50] + 3)
        #expect(restored[.underlineStyle] == nil && restored[.backgroundColor] == nil)
        let beforeZoom = pane.firstVisibleLine
        model.fontSizeOverride = 22
        try await settle()
        #expect(abs(pane.firstVisibleLine - beforeZoom) <= 1)
        #expect(text.selectedRange() == selection)
    }
}
#endif
