#if os(macOS)
import AppKit
import PareoCore
import SwiftUI

/// Physical source lines in the UTF-16 coordinates used by TextKit and Find.
/// Include the empty final line after a terminator, including a CRLF pair.
struct SourceLineIndex: Sendable {
    private(set) var starts = [0]
    var count: Int { starts.count }

    init(_ text: String) {
        let source = text as NSString
        update(in: source, range: NSRange(location: 0, length: source.length), delta: source.length)
    }

    func line(at offset: Int) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] <= offset { low = mid + 1 } else { high = mid }
        }
        return max(low, 1)
    }

    func offset(for line: Int) -> Int { starts[min(max(1, line), count) - 1] }

    /// Rescan only the edited paragraphs and the adjacent terminators. An edit
    /// at either edge of a CRLF can split or join an existing line break.
    mutating func update(in source: NSString, range: NSRange, delta: Int) {
        let first = line(at: range.location - 1)
        let after = line(at: NSMaxRange(range) - delta)
        var cursor = starts[first - 1]
        let limit = after < starts.count ? starts[after] + delta : source.length
        var replacement = [Int]()
        while cursor < limit {
            var end = 0, contents = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contents, for: NSRange(location: cursor, length: 0))
            if end > contents && (end < limit || after == starts.count) { replacement.append(end) }
            cursor = end
        }
        if delta != 0 {
            for i in after..<starts.count { starts[i] += delta }
        }
        starts.replaceSubrange(first..<after, with: replacement)
    }
}

/// Cache only the fence context. Code and inline markup are tokenized on demand
/// for visible TextKit fragments, even when scrolling into the middle of a block.
fileprivate struct SourceFences {
    enum Context: Equatable { case markdown, delimiter, code(String) }
    private var contexts = [Context]()

    func context(for line: Int) -> Context {
        contexts.indices.contains(line - 1) ? contexts[line - 1] : .markdown
    }

    mutating func update(in text: NSString, lines: SourceLineIndex, edit: NSRange? = nil) {
        guard lines.count <= 25_000 else {
            contexts.removeAll()
            return
        }
        if let edit, !contexts.isEmpty {
            // Outside delimiters the whole edited region has one context.
            // Keep the suffix aligned on line inserts/deletes without rescanning it.
            let first = lines.line(at: edit.location) - 1
            let end = lines.line(at: NSMaxRange(edit))
            let oldEnd = end + contexts.count - lines.count
            if first < oldEnd, !contexts[first..<oldEnd].contains(.delimiter),
               !lines.starts[first..<end].contains(where: { Self.marker(in: text, at: $0) != nil }) {
                if end != oldEnd {
                    contexts.replaceSubrange(first..<oldEnd, with: repeatElement(contexts[first], count: end - first))
                }
                return
            }
        }
        var current = Context.markdown
        var opening = ""
        contexts = lines.starts.map { start in
            guard let marker = Self.marker(in: text, at: start) else { return current }
            let range = text.lineRange(for: NSRange(location: start, length: 0))
            let line = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines)
            let run = line.prefix { $0 == marker }
            guard run.count >= 3 else { return current }
            if opening.isEmpty {
                let info = line[run.endIndex...]
                guard marker != "`" || !info.contains("`") else { return current }
                opening = String(run)
                current = .code(String(info.drop(while: \.isWhitespace).prefix { !$0.isWhitespace }).lowercased())
            } else {
                guard run.endIndex == line.endIndex, line.hasPrefix(opening) else { return current }
                opening = ""
                current = .markdown
            }
            return .delimiter
        }
    }

    // Avoid copying each line. A fence can be indented by up to three spaces.
    private static func marker(in text: NSString, at start: Int) -> Character? {
        for index in start..<min(start + 4, text.length) {
            switch text.character(at: index) {
            case 0x20: continue
            case 0x60: return "`"
            case 0x7E: return "~"
            default: return nil
            }
        }
        return nil
    }
}

struct SourceEditorView: NSViewRepresentable {
    @ObservedObject var model: ReaderModel
    let paper: Paper

    // The session owns its pane across source/split/reading switches. Keeping
    // the actual text system alive preserves selection and native undo groups.
    func makeNSView(context: Context) -> SourceEditorPane { model.sourcePane }
    func updateNSView(_ pane: SourceEditorPane, context: Context) {
        pane.update(model: model, paper: paper)
    }
}

@MainActor final class SourceTextView: NSTextView {
    weak var pane: SourceEditorPane?
    private var settingMark = false
    var isComposing: Bool { settingMark || hasMarkedText() }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard isEditable else { return }
        super.insertText(string, replacementRange: replacementRange)
        pane?.commitText()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        guard isEditable else { return }
        // AppKit may send a storage notification before hasMarkedText turns true.
        settingMark = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        settingMark = false
        pane?.commitText()
    }

    override func unmarkText() {
        super.unmarkText()
        pane?.commitText()
    }

    override func insertTab(_ sender: Any?) {
        guard isEditable, !isComposing, let indent = pane?.model?.preferences.indentation else { return }
        let value: String = switch indent {
        case .twoSpaces: "  "
        case .fourSpaces: "    "
        case .tab: "\t"
        }
        insertText(value, replacementRange: selectedRange())
    }

    struct Row {
        let line: Int
        let frame: CGRect
        let baseline: CGFloat
        let fragment: NSTextLayoutFragment?
    }

    func visibleRows() -> [Row] {
        guard let pane, let layout = textLayoutManager, let lines = pane.lines,
              let bounds = enclosingScrollView?.contentView.bounds, !bounds.isEmpty else { return [] }
        let origin = textContainerOrigin
        let top = CGPoint(x: 0, y: max(0, bounds.minY - origin.y + 0.5))
        let first = layout.textLayoutFragment(for: top)?.rangeInElement.location
            ?? layout.textViewportLayoutController.viewportRange?.location
        if first == nil && bounds.minY > origin.y { return [] }
        var rows = [Row]()
        layout.enumerateTextLayoutFragments(from: first, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            guard frame.minY < bounds.maxY else { return false }
            guard frame.maxY > bounds.minY else { return true }
            let offset = layout.offset(from: layout.documentRange.location, to: fragment.rangeInElement.location)
            let line = lines.line(at: offset)
            let baseline = fragment.textLineFragments.first?.glyphOrigin.y ?? 20
            // TextKit attaches the trailing empty line to the preceding
            // paragraph. Give it a separate number and caret background.
            if let last = fragment.textLineFragments.last, last.characterRange.length == 0,
               last.characterRange.location > 0, line < lines.count {
                let split = frame.divided(atDistance: last.typographicBounds.minY, from: .minYEdge)
                if split.slice.maxY > bounds.minY {
                    rows.append(Row(line: line, frame: split.slice, baseline: baseline, fragment: fragment))
                }
                if split.remainder.minY < bounds.maxY {
                    rows.append(Row(line: line + 1, frame: split.remainder, baseline: last.glyphOrigin.y, fragment: nil))
                }
            } else {
                rows.append(Row(line: line, frame: frame, baseline: baseline, fragment: fragment))
            }
            return true
        }
        return rows
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard isEditable, let lines = pane?.lines else { return }
        let line = lines.line(at: selectedRange().location)
        if let row = visibleRows().first(where: { $0.line == line }) {
            NSColor.selectedContentBackgroundColor.withAlphaComponent(0.12).setFill()
            rect.intersection(CGRect(x: rect.minX, y: row.frame.minY, width: rect.width, height: row.frame.height)).fill()
        }
    }

    fileprivate func target(_ range: NSRange, in layout: NSTextLayoutManager) -> NSTextRange? {
        guard range.length > 0, NSMaxRange(range) <= textStorage?.length ?? 0,
              let start = layout.location(layout.documentRange.location, offsetBy: range.location),
              let end = layout.location(start, offsetBy: range.length) else { return nil }
        return NSTextRange(location: start, end: end)
    }

    // Limit coloring to visible paragraphs. Neither syntax nor search changes
    // text storage, typing attributes, selection or undo.
    private var painted = [Int: NSTextRange]()

    func resetHighlights() {
        painted.removeAll()
        if let layout = textLayoutManager { layout.invalidateRenderingAttributes(for: layout.documentRange) }
        needsDisplay = true
    }

    func paint(_ rows: [Row]) {
        guard let layout = textLayoutManager, !isComposing else { return }
        let visible = Set(rows.map(\.line))
        for (line, range) in painted where !visible.contains(line) {
            layout.setRenderingAttributes([:], for: range)
            painted.removeValue(forKey: line)
        }
        for row in rows where painted[row.line] == nil {
            guard let fragment = row.fragment else { continue }
            painted[row.line] = fragment.rangeInElement
            style(fragment, using: layout)
        }
    }

    private static let markdownPrefix = try! NSRegularExpression(pattern:
        #"^[ \t]*(?:(#{1,6}[ \t])|(>[ \t])|((?:-{3,}|\*{3,}|_{3,})[ \t]*$)|((?:[-*+]|[0-9]+\.)[ \t]+(?:\[[ xX]\][ \t]+)?)|(`{3,}|~{3,}))"#)
    private static let markdownInline = try! NSRegularExpression(pattern:
        #"(`[^`]+`)|(\[[^\[\]]+\])(\([^()]*\))|(\*\*[^*]+\*\*|(?!__init__)(?<!\w)__[^_]+__(?!\w))"#)

    fileprivate func style(_ fragment: NSTextLayoutFragment, using layout: NSTextLayoutManager) {
        guard !isComposing, let pane, let model = pane.model, let lines = pane.lines,
              let text = textStorage?.mutableString else { return }
        let segment = fragment.rangeInElement
        let offset = layout.offset(from: layout.documentRange.location, to: segment.location)
        let length = layout.offset(from: segment.location, to: segment.endLocation)
        guard length > 0, offset >= 0, offset + length <= text.length else { return }
        let range = NSRange(location: offset, length: length)
        let paper = pane.paper
        func color(_ local: NSRange, _ foreground: Color, background: Color? = nil) {
            let absolute = NSRange(location: offset + local.location, length: local.length)
            guard let span = target(absolute, in: layout) else { return }
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor(foreground)]
            if let background { attributes[.backgroundColor] = NSColor(background) }
            layout.setRenderingAttributes(attributes, for: span)
        }
        layout.setRenderingAttributes([.foregroundColor: NSColor(paper.ink)], for: segment)
        switch pane.fences.context(for: lines.line(at: offset)) {
        case .delimiter:
            layout.setRenderingAttributes([.foregroundColor: NSColor(paper.syntaxComment)], for: segment)
        case .code(let language):
            var cursor = 0
            for token in Syntax.tokens(text.substring(with: range), language: language) {
                let count = token.text.utf16.count
                if token.kind != .plain {
                    color(NSRange(location: cursor, length: count), paper.syntaxColor(for: token.kind))
                }
                cursor += count
            }
        case .markdown:
            let line = text.substring(with: range)
            let full = NSRange(location: 0, length: length)
            if let prefix = Self.markdownPrefix.firstMatch(in: line, range: full) {
                if prefix.range(at: 1).length > 0 { color(full, paper.link) }
                else if prefix.range(at: 2).length > 0 { color(full, paper.quoteBar) }
                else if prefix.range(at: 3).length > 0 { color(full, paper.muted) }
                else if prefix.range(at: 4).length > 0 { color(prefix.range(at: 4), paper.syntaxKeyword) }
                else { color(full, paper.syntaxComment) }
            }
            for match in Self.markdownInline.matches(in: line, range: full) {
                if match.range(at: 1).length > 0 {
                    color(match.range, paper.inlineCodeInk, background: paper.inlineCodeBackground)
                } else if match.range(at: 2).length > 0 {
                    color(match.range(at: 2), paper.link)
                    color(match.range(at: 3), paper.syntaxString)
                } else {
                    color(match.range, paper.syntaxType)
                }
            }
        }
        guard model.search else { return }
        let hits = model.plainMatches(in: range)
        let selected = model.plainMatch
        var i = 0
        while i < hits.count {
            var hit = hits[i]
            let current = selected == hit
            i += 1
            while i < hits.count, !current, hits[i] != selected, hits[i].location == NSMaxRange(hit) {
                hit.length += hits[i].length
                i += 1
            }
            guard let match = target(NSIntersectionRange(range, hit), in: layout) else { continue }
            layout.setRenderingAttributes([.backgroundColor: NSColor(current ? paper.searchCurrent : paper.searchNormal),
                                           .foregroundColor: NSColor(paper.ink)], for: match)
        }
    }

    override func draw(_ rect: NSRect) {
        super.draw(rect)
        guard let pane, let model = pane.model, model.search, !isComposing, let hit = model.plainMatch,
              let layout = textLayoutManager, let match = target(hit, in: layout),
              let visible = layout.textViewportLayoutController.viewportRange,
              match.intersects(visible) else { return }
        NSColor(pane.paper.link).setStroke()
        let origin = textContainerOrigin
        layout.enumerateTextSegments(in: match, type: .standard, options: .rangeNotRequired) { _, frame, _, _ in
            let bounds = frame.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -0.5, dy: 0.5)
            if rect.intersects(bounds) { NSBezierPath(roundedRect: bounds, xRadius: 2, yRadius: 2).stroke() }
            return true
        }
    }
}

@MainActor final class SourceGutter: NSView {
    weak var pane: SourceEditorPane?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let pane else { return }
        NSColor(pane.paper.surface).setFill()
        dirtyRect.fill()
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(pane.paper.muted)]
        let top = pane.scroll.contentView.bounds.minY
        for row in pane.textView.visibleRows() {
            let number = String(row.line) as NSString
            let x = bounds.width - (pane.textView.isEditable ? 11 : 13) - number.size(withAttributes: attributes).width
            number.draw(at: CGPoint(x: x, y: row.frame.minY - top + row.baseline - ceil(font.ascender)),
                        withAttributes: attributes)
        }
    }
}

@MainActor final class SourceEditorPane: NSView, NSTextViewDelegate {
    let textView = SourceTextView(usingTextLayoutManager: true)
    let gutter = SourceGutter()
    let scroll = NSScrollView()
    private let history = UndoManager()
    private(set) weak var model: ReaderModel?
    private(set) var paper = Paper.githubLight
    private(set) var wrap = true
    var isComposing: Bool { textView.isComposing }
    var firstVisibleLine: Int { textView.visibleRows().first?.line ?? 1 }
    var visibleAnchor: Int? {
        guard window != nil, sourceID == model?.sourceID, pendingTarget == nil,
              targetID == model?.sourceTarget?.id else { return nil }
        return textView.visibleRows().first?.line
    }
    private var sourceID: UUID?
    private var presentedText = ""
    private var targetID: UUID?
    private var pendingTarget: PlainTextTarget?
    private var request: SearchRequest?
    private var match: NSRange?
    private var needsFocus = false
    private var deferredPaper: Paper?
    private var applying = false
    private var scheduled = false
    private var userScroll = false
    private var widest: CGFloat = 0
    private var pendingLines: SourceLineIndex?
    fileprivate var fences = SourceFences()
    var lines: SourceLineIndex? { pendingLines ?? model?.sourceLines }

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        addSubview(gutter)
        addSubview(scroll)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        textView.minSize = .zero
        textView.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.delegate = self
        textView.pane = self
        // TextKit can invalidate a visible fragment without changing its physical line number.
        textView.textLayoutManager?.renderingAttributesValidator = { [weak textView] layout, fragment in
            textView?.style(fragment, using: layout)
        }
        scroll.documentView = textView
        gutter.pane = self
        gutter.setAccessibilityIdentifier("source.gutter")
        textView.setAccessibilityIdentifier("source.text")
        scroll.contentView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(boundsChanged), name: NSView.boundsDidChangeNotification,
                           object: scroll.contentView)
        center.addObserver(self, selector: #selector(didLiveScroll), name: NSScrollView.didLiveScrollNotification, object: scroll)
        center.addObserver(self, selector: #selector(storageChanged), name: NSTextStorage.didProcessEditingNotification,
                           object: textView.textStorage)
        for name: Notification.Name in [.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            center.addObserver(self, selector: #selector(commitText), name: name, object: history)
        }
    }

    required init?(coder: NSCoder) { nil }

    func undoManager(for view: NSTextView) -> UndoManager? { history }

    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        textView.isEditable && model?.isEditing == true && sourceID == model?.sourceID
    }

    @objc private func storageChanged() {
        guard !applying, let storage = textView.textStorage, storage.editedMask.contains(.editedCharacters) else { return }
        // Marked text may change length many times. Keep the temporary line
        // numbers local to the pane until the input system commits them.
        if pendingLines == nil { pendingLines = model?.sourceLines }
        pendingLines?.update(in: storage.mutableString, range: storage.editedRange, delta: storage.changeInLength)
        if let pendingLines {
            fences.update(in: storage.mutableString, lines: pendingLines, edit: storage.editedRange)
        }
    }

    func textDidChange(_ notification: Notification) { commitText() }

    @objc func commitText() {
        guard !applying, !isComposing, let model, model.sourceID == sourceID, model.isEditing,
              let pendingLines else { return }
        self.pendingLines = nil
        let text = textView.string
        if presentedText.utf8.count != text.utf8.count || !presentedText.utf8.elementsEqual(text.utf8) {
            model.sourceLines = pendingLines
            presentedText = text
            model.sourceChanged(text, updateIndex: false)
            reportCaret()
        }
        textView.resetHighlights()
        if let deferredPaper { update(model: model, paper: deferredPaper) }
        if model.pendingConflictPresentation {
            DispatchQueue.main.async { [weak model] in model?.presentPendingConflict() }
        }
        scheduleLayout()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard !applying, !isComposing, pendingLines == nil else { return }
        reportCaret()
    }

    private func reportCaret() {
        guard let model, model.sourceID == sourceID, let text = textView.textStorage?.mutableString else { return }
        let offset = min(textView.selectedRange().location, text.length)
        let line = model.sourceLines.line(at: offset)
        let start = model.sourceLines.offset(for: line)
        let column = text.substring(with: NSRange(location: start, length: offset - start)).count + 1
        model.sourceCaret(line: line, column: column)
        textView.needsDisplay = true
    }

    func update(model: ReaderModel, paper: Paper) {
        self.model = model
        guard !isComposing else { deferredPaper = paper; return }
        deferredPaper = nil
        applying = true
        defer { applying = false }
        let replace = sourceID != model.sourceID || presentedText != model.sourceText
        let edit = model.isEditing
        let modeChanged = edit != textView.isEditable
        let wrapChanged = wrap != model.preferences.sourceWrap
        let restyle = replace || modeChanged || wrapChanged || paper != self.paper
        if replace || modeChanged {
            textView.breakUndoCoalescing()
            history.removeAllActions()
            textView.isEditable = edit
            textView.allowsUndo = edit
            textView.isContinuousSpellCheckingEnabled = edit
            textView.setAccessibilityLabel(edit ? "编辑源文" : "只读源文")
            needsFocus = edit
        }
        if replace || targetID != model.sourceTarget?.id {
            targetID = model.sourceTarget?.id
            pendingTarget = model.sourceTarget
        }
        if (model.search || model.showGoToLine), window?.firstResponder === textView {
            needsFocus = true
        }
        if restyle {
            self.paper = paper
            wrap = model.preferences.sourceWrap
            widest = 0
            scroll.hasHorizontalScroller = !wrap
            scroll.applyDocumentAppearance(paper)
            scroll.backgroundColor = NSColor(paper.background)
            textView.backgroundColor = scroll.backgroundColor
            textView.insertionPointColor = NSColor(paper.ink)
            textView.textContainerInset = CGSize(width: edit ? 14 : 20, height: edit ? 2 : 5)
            let font = NSFont.monospacedSystemFont(ofSize: edit ? 14 : 15, weight: .regular)
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = 27
            paragraph.maximumLineHeight = 27
            paragraph.tabStops = []
            paragraph.defaultTabInterval = 4 * ("0" as NSString).size(withAttributes: [.font: font]).width
            paragraph.lineBreakMode = wrap ? .byWordWrapping : .byClipping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor(paper.ink)
            ]
            resize()
            if replace {
                sourceID = model.sourceID
                presentedText = model.sourceText
                pendingLines = nil
                fences.update(in: presentedText as NSString, lines: model.sourceLines)
                textView.textStorage?.setAttributedString(NSAttributedString(string: presentedText, attributes: attributes))
                textView.setSelectedRange(NSRange(location: 0, length: 0))
            } else if let storage = textView.textStorage {
                storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
            }
            textView.defaultParagraphStyle = paragraph
            textView.typingAttributes = attributes
            needsLayout = true
        }
        let next = model.search ? model.searchRequest : nil
        let highlightsChanged = request != next || match != model.plainMatch
        if restyle || highlightsChanged {
            request = next
            match = model.plainMatch
            textView.resetHighlights()
        }
        if !restyle, window != nil, !scroll.contentView.bounds.isEmpty, pendingTarget != nil || highlightsChanged {
            revealPendingTarget(lines: model.sourceLines)
            textView.paint(textView.visibleRows())
        }
        scheduleLayout()
    }

    override func layout() {
        super.layout()
        resize()
        scheduleLayout()
    }

    private func resize() {
        let width: CGFloat = textView.isEditable ? 54 : 70
        gutter.frame = CGRect(x: 0, y: 0, width: width, height: bounds.height)
        scroll.frame = CGRect(x: width, y: 0, width: max(0, bounds.width - width), height: bounds.height)
        let viewport = scroll.contentSize
        guard viewport.width > 0 else { return }
        let insets = 2 * textView.textContainerInset.width
        let containerWidth = wrap ? max(1, viewport.width - insets) : CGFloat.greatestFiniteMagnitude
        let frameWidth = wrap ? viewport.width : max(viewport.width, widest + insets)
        if textView.textContainer?.size.width != containerWidth {
            textView.textContainer?.size = CGSize(width: containerWidth, height: CGFloat.greatestFiniteMagnitude)
            if !isComposing { textView.resetHighlights() }
        }
        textView.minSize = CGSize(width: frameWidth, height: viewport.height)
        if textView.frame.width != frameWidth || textView.frame.height < viewport.height {
            textView.setFrameSize(CGSize(width: frameWidth, height: max(viewport.height, textView.frame.height)))
        }
    }

    @objc private func boundsChanged() {
        if !applying, !isComposing, let event = NSApp.currentEvent, event.window === window,
           event.type == .scrollWheel || event.type == .leftMouseDragged ||
            (event.type == .keyDown && [115, 116, 119, 121].contains(event.keyCode)) {
            userScroll = true
        }
        scheduleLayout()
    }

    @objc private func didLiveScroll() {
        guard !isComposing else { return }
        userScroll = true
        scheduleLayout()
    }

    private func scheduleLayout() {
        gutter.needsDisplay = true
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            scheduled = false
            guard let model, window != nil, !scroll.contentView.bounds.isEmpty, !isComposing,
                  sourceID == model.sourceID, targetID == model.sourceTarget?.id else { return }
            applying = true
            defer { applying = false }
            if needsFocus, !model.search, !model.showGoToLine, !model.commandPalette {
                needsFocus = false
                window?.makeFirstResponder(textView)
            }
            revealPendingTarget(lines: model.sourceLines)
            let rows = textView.visibleRows()
            textView.paint(rows)
            if !wrap, let width = rows.map(\.frame.width).max(), width > widest {
                widest = ceil(width)
                resize()
            }
            if userScroll, let row = rows.first {
                userScroll = false
                model.sourceScrolled(row.line)
            }
            gutter.needsDisplay = true
        }
    }

    private func revealPendingTarget(lines: SourceLineIndex) {
        guard let target = pendingTarget else { return }
        userScroll = false
        if reveal(target, lines: lines), pendingTarget?.id == target.id {
            pendingTarget = nil
        }
    }

    private func reveal(_ target: PlainTextTarget, lines: SourceLineIndex) -> Bool {
        let offset = target.range?.location ?? lines.offset(for: target.line)
        guard let length = textView.textStorage?.length, (0...length).contains(offset),
              let layout = textView.textLayoutManager,
              let location = layout.location(layout.documentRange.location, offsetBy: offset) else { return false }
        if target.moveCaret && textView.isEditable {
            window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: offset, length: 0))
            reportCaret()
        }
        // Resolve the destination before scrolling. A deferred scrollRangeToVisible
        // can otherwise move the viewport back after a subsequent line jump.
        layout.ensureLayout(for: NSTextRange(location: location))
        guard let fragment = layout.textLayoutFragment(for: location) else { return false }
        let row = fragment.textLineFragment(for: location, isUpstreamAffinity: false)?.typographicBounds
        let y = fragment.layoutFragmentFrame.minY + (row?.minY ?? 0)
        let bounds = scroll.contentView.bounds
        let pad = target.range == nil ? 0 : min(96, bounds.height / 3)
        var x: CGFloat = 0
        if !wrap, let hit = target.range, let range = textView.target(hit, in: layout) {
            layout.enumerateTextSegments(in: range, type: .standard, options: .rangeNotRequired) { _, frame, _, _ in
                x = max(0, frame.minX - bounds.width / 3)
                return false
            }
        }
        textView.scroll(CGPoint(x: x, y: y == 0 ? 0 : max(0, y + textView.textContainerOrigin.y - pad)))
        layout.textViewportLayoutController.layoutViewport()
        return true
    }
}
#endif
