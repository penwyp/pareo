#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveCSourceEditorTests {
    @Test func incrementalPhysicalLineNumbers() {
        let text = NSMutableString(string: "🦊\r\n甲\n乙\r丙")
        var lines = SourceLineIndex(text as String)
        #expect(lines.starts == [0, 4, 6, 8])
        for (range, replacement) in [(NSRange(location: 3, length: 0), "X"),
                                     (NSRange(location: 3, length: 1), ""),
                                     (NSRange(location: 2, length: 4), "\n"),
                                     (NSRange(location: 6, length: 0), "\r\n")] {
            text.replaceCharacters(in: range, with: replacement)
            let length = replacement.utf16.count
            lines.update(in: text, range: NSRange(location: range.location, length: length), delta: length - range.length)
            #expect(lines.starts == SourceLineIndex(text as String).starts)
            for i in 1...lines.count { #expect(lines.line(at: lines.offset(for: i)) == i) }
        }
        #expect(lines.line(at: text.length) == 4)
    }

    private func withSource(_ source: String, _ body: @MainActor (ReaderModel, SourceEditorPane) async throws -> Void) async throws {
        _ = NSApplication.shared
        let suite = "pareo.source." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".md")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        try source.write(to: file, atomically: true, encoding: .utf8)
        let model = ReaderModel(defaults: defaults, cache: DiagramCache())
        model.open(file)
        for _ in 0..<150 where model.busy { try await Task.sleep(for: .milliseconds(20)) }
        try #require(model.document != nil)
        model.setViewMode(.source)
        let size = CGSize(width: 920, height: 510)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.orderOut(nil)
            window.contentViewController = nil
            window.close()
        }
        window.contentViewController = NSHostingController(rootView:
            SourceWorkspace(model: model, paper: .githubLight, available: size.width) { Color.clear }
                .frame(width: size.width, height: size.height))
        window.setContentSize(size)
        window.orderFrontRegardless()
        try await waitUntil { model.sourcePane.visibleAnchor != nil }
        try #require(model.sourcePane.window === window)
        try await body(model, model.sourcePane)
    }

    private func waitUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(condition(), sourceLocation: sourceLocation)
    }

    private func attributes(in text: SourceTextView, at offset: Int) throws -> [NSAttributedString.Key: Any] {
        let layout = try #require(text.textLayoutManager)
        let start = try #require(layout.location(layout.documentRange.location, offsetBy: offset))
        var result = [NSAttributedString.Key: Any]()
        layout.enumerateRenderingAttributes(from: start, reverse: false) { _, attributes, range in
            if layout.offset(from: range.location, to: start) >= 0 { result = attributes }
            return false
        }
        return result
    }

    @Test func markdownAndFencedCodeUseRenderingColorsOnly() async throws {
        let source = """
        # Heading
        > 引言
        ---
        - [x] 🦊 `needle` [标签](https://example.org) **bold** __strong__
        1. `needle`
        ```swift extra
        let title: ReaderModel = make("字", 42) // note
        ```
        ~~~yaml
        name: "value"
        ~~~
        # Final
        """
        try await withSource(source) { model, pane in
            let text = pane.textView, paper = pane.paper
            @MainActor func check(_ sample: String, _ foreground: Color, background: Color? = nil,
                                  sourceLocation: SourceLocation = #_sourceLocation) throws {
                let offset = (text.string as NSString).range(of: sample).location
                try #require(offset != NSNotFound, sourceLocation: sourceLocation)
                let style = try attributes(in: text, at: offset)
                #expect(style[.foregroundColor] as? NSColor == NSColor(foreground), sourceLocation: sourceLocation)
                #expect(style[.backgroundColor] as? NSColor == background.map { NSColor($0) }, sourceLocation: sourceLocation)
                #expect(style[.font] == nil, sourceLocation: sourceLocation)
            }
            try check("Heading", paper.link)
            try check("引言", paper.quoteBar)
            try check("---", paper.muted)
            try check("[x]", paper.syntaxKeyword)
            try check("1.", paper.syntaxKeyword)
            try check("needle", paper.inlineCodeInk, background: paper.inlineCodeBackground)
            try check("标签", paper.link)
            try check("https", paper.syntaxString)
            try check("bold", paper.syntaxType)
            try check("strong", paper.syntaxType)
            try check("```swift", paper.syntaxComment)
            try check("let", paper.syntaxKeyword)
            try check("ReaderModel", paper.syntaxType)
            try check("make", paper.syntaxFunction)
            try check("字", paper.syntaxString)
            try check("42", paper.syntaxNumber)
            try check("note", paper.syntaxComment)
            try check("~~~yaml", paper.syntaxComment)
            try check("name", paper.syntaxProperty)
            try check("~~~\n", paper.syntaxComment)
            try check("Final", paper.link)
            #expect(text.visibleRows().allSatisfy { $0.frame.height == 27 })

            model.beginSearch()
            model.query = "needle"
            await model.refreshSearch(debounce: false)
            try await waitUntil { model.plainMatch != nil && pane.visibleAnchor != nil }
            try check("needle", paper.ink, background: paper.searchCurrent)
            try check("needle`\n```", paper.ink, background: paper.searchNormal)
            model.endSearch()
            model.preferences.allowEditing = true
            model.beginEditing()
            model.setViewMode(.source)
            try await waitUntil { text.isEditable && pane.visibleAnchor != nil }
            let insertion = (text.string as NSString).range(of: "let title").location
            text.insertText("var x\n", replacementRange: NSRange(location: insertion, length: 0))
            text.paint(text.visibleRows())
            try check("var", paper.syntaxKeyword)
            try check("name", paper.syntaxProperty)
            text.insertText("", replacementRange: (text.string as NSString).range(of: "var x\n"))
            let opening = (text.string as NSString).range(of: "```")
            text.insertText("", replacementRange: opening)
            text.paint(text.visibleRows())
            try check("let", paper.ink)
            text.insertText("```", replacementRange: NSRange(location: opening.location, length: 0))
            text.paint(text.visibleRows())
            try check("let", paper.syntaxKeyword)
            #expect(text.string == source)
        }
    }

    @Test func readOnlySelectionFindJumpAndDirectionalScroll() async throws {
        var rows = (1...140).map { "# 标题 \($0)" }
        rows[2] = String(repeating: "source ", count: 100)
        rows[52] = "# Needle needle NeedleTip"
        rows[88] = "# Needle"
        let source = rows.joined(separator: "\r\n")
        try await withSource(source) { model, pane in
            let text = pane.textView
            #expect(pane.gutter.bounds.width == 70)
            #expect(text.visibleRows().first?.frame.height == 27)
            #expect(text.isSelectable && !text.isEditable)
            let heading = try attributes(in: text, at: 0)
            #expect(heading[.foregroundColor] as? NSColor == NSColor(Paper.githubLight.link))
            let selection = NSRange(location: 2, length: 2)
            text.setSelectedRange(selection)
            text.insertText("禁止写入", replacementRange: selection)
            text.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: selection)
            text.insertTab(nil)
            #expect(model.sourceMetadata.text == source)
            #expect(text.string == rows.joined(separator: "\n") && !text.hasMarkedText())
            #expect(!model.isEditing && !model.isDirty && text.selectedRange() == selection)
            model.preferences.sourceWrap = false
            try await waitUntil { !pane.wrap && text.frame.width > pane.scroll.contentSize.width }
            #expect(!pane.wrap && pane.scroll.hasHorizontalScroller)
            #expect(text.frame.width > pane.scroll.contentSize.width)
            model.beginSearch()
            model.query = "Needle"
            model.searchOptions = SearchOptions(caseSensitive: true, wholeWord: true)
            await model.refreshSearch(debounce: false)
            try await waitUntil { pane.visibleAnchor != nil && text.visibleRows().contains { $0.line == 53 } }
            #expect(model.hitCount == 2)
            let range = try #require(model.plainMatch)
            #expect(range.location == model.sourceLines.offset(for: 53) + 2)
            let hit = try attributes(in: text, at: range.location)
            #expect(hit[.backgroundColor] as? NSColor == NSColor(Paper.githubLight.searchCurrent))
            model.moveMatch(1)
            try await waitUntil { text.visibleRows().contains { $0.line == 89 } }
            #expect(text.visibleRows().contains { $0.line == 89 })
            model.endSearch()
            model.goToLine(53)
            try await waitUntil { pane.visibleAnchor == 53 }
            #expect(pane.firstVisibleLine == 53)
            #expect(text.selectedRange() == selection)
            let oldAnchor = model.anchor
            model.setViewMode(.reading)
            try await waitUntil { pane.window == nil }
            model.setViewMode(.split)
            try await waitUntil { pane.visibleAnchor == 53 }
            #expect(model.anchor == oldAnchor && !model.isEditing)
            #expect(pane.window != nil && text.selectedRange() == selection)
            #expect(pane.firstVisibleLine == 53)

            let block = try #require(model.document?.blocks.first { $0.line == 20 })
            model.previewScrolled(to: block.id)
            try await waitUntil { pane.visibleAnchor == 20 }
            #expect(pane.firstVisibleLine == 20)
            model.syncOverride = false
            model.previewScrolled(to: try #require(oldAnchor))
            try await waitUntil { pane.visibleAnchor == 20 }
            #expect(pane.firstVisibleLine == 20)
            text.scroll(CGPoint(x: 0, y: 0))
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: pane.scroll)
            // Let the queued scroll handler run before checking that sync stayed off.
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            #expect(model.anchor == oldAnchor)
            model.syncOverride = true
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: pane.scroll)
            try await waitUntil { model.anchor == model.document?.blocks.first?.id }
            #expect(model.anchor == model.document?.blocks.first?.id)
        }
    }

    @Test func compositionUndoIndentAndLatestPreview() async throws {
        let original = "# 原文\n\n正文\n"
        try await withSource(original) { model, pane in
            let text = pane.textView
            model.preferences.allowEditing = false
            model.beginEditing()
            #expect(!model.isEditing)
            model.preferences.allowEditing = true
            model.beginEditing()
            try await waitUntil { pane.window != nil && text.isEditable && pane.visibleAnchor != nil }
            try #require(pane.window != nil && model.isEditing && text.isEditable)
            #expect(pane.gutter.bounds.width == 54)
            #expect(text.allowsUndo && text.isContinuousSpellCheckingEnabled)
            #expect(text.visibleRows().map(\.line) == [1, 2, 3, 4])
            text.setSelectedRange(NSRange(location: 2, length: 0))
            let version = model.editRevision
            let revision = model.revision
            text.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                               replacementRange: text.selectedRange())
            text.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0),
                               replacementRange: text.markedRange())
            pane.update(model: model, paper: .solarizedLight)
            try await Task.sleep(for: .milliseconds(210))
            #expect(pane.isComposing && text.string.hasPrefix("# nihao"))
            #expect(model.sourceText == original && !model.isDirty && !model.previewPending)
            #expect(model.revision == revision && model.editRevision == version)
            text.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: text.markedRange())
            text.unmarkText()
            #expect(!pane.isComposing && model.editRevision == version)
            text.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0),
                               replacementRange: text.selectedRange())
            text.insertText("你好", replacementRange: text.markedRange())
            #expect(!pane.isComposing && model.isDirty && model.previewPending)
            #expect(model.editRevision != version && model.revision == revision)
            #expect(model.sourceText.hasPrefix("# 你好原文"))
            #expect(model.caretLine == 1 && model.caretColumn == 5)
            text.breakUndoCoalescing()
            try await waitUntil { text.undoManager?.groupingLevel == 0 }
            let beforeTab = model.sourceText
            text.insertTab(nil)
            text.breakUndoCoalescing()
            try await waitUntil { text.undoManager?.groupingLevel == 0 }
            let undo = try #require(text.undoManager)
            #expect(undo.canUndo && model.sourceText.hasPrefix("# 你好  原文"))
            undo.undo()
            #expect(model.sourceText == beforeTab && text.string == beforeTab)
            undo.redo()
            #expect(model.sourceText == text.string && text.string.hasPrefix("# 你好  原文"))
            for (indent, value) in [(Indentation.fourSpaces, "    "), (.tab, "\t")] {
                model.preferences.indentation = indent
                let offset = text.selectedRange().location
                text.insertTab(nil)
                #expect(text.selectedRange().location == offset + value.utf16.count)
                #expect((model.sourceText as NSString).substring(with: NSRange(location: offset, length: value.utf16.count)) == value)
            }
            text.insertText("# 过期\n", replacementRange: NSRange(location: 0, length: text.string.utf16.count))
            text.insertText("# 最终\n\n新正文\n", replacementRange: NSRange(location: 0, length: text.string.utf16.count))
            try await waitUntil { !model.previewPending }
            #expect(model.document?.headings.first?.text == "最终")
            #expect(model.sourceLines.starts == SourceLineIndex(text.string).starts)
            #expect(model.caretLine == 4 && model.caretColumn == 1)
            #expect(model.revision != revision && !model.previewPending)
            text.setSelectedRange(NSRange(location: 2, length: 2))
            model.goToLine(3)
            try await waitUntil { text.selectedRange() == NSRange(location: model.sourceLines.offset(for: 3), length: 0) }
            #expect(text.selectedRange() == NSRange(location: model.sourceLines.offset(for: 3), length: 0))
            #expect(model.caretLine == 3 && model.caretColumn == 1)
            text.insertText("修改", replacementRange: text.selectedRange())
            #expect(model.sourceText == "# 最终\n\n修改新正文\n")
        }
    }
}
#endif
