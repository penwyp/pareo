#if os(macOS)
import AppKit
import SwiftUI

struct PlainTextView: View {
    @ObservedObject var model: ReaderModel
    let paper: Paper
    @State private var wrap = false

    var body: some View {
        if let plain = model.plainText {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text(plain.encoding)
                    Text("·")
                    Text(plain.byteCountLabel)
                    Text("·")
                    Button(wrap ? "软换行开启" : "软换行关闭") { wrap.toggle() }
                        .buttonStyle(.plain).help("切换软换行").accessibilityIdentifier("plain.wrap")
                    if plain.hasContinuations { Text("·  超长行分段显示").lineLimit(1) }
                }.padding(.horizontal, 32)
                    .font(.system(size: 11)).foregroundStyle(paper.muted)
                    .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                paper.rule.frame(height: 1)
                PlainTextHost(model: model, paper: paper, wrap: wrap)
            }
            .background(paper.background)
            .onChange(of: model.openURL) { _, _ in wrap = false }
            .overlay(alignment: .topLeading) {
                if model.showGoToLine && model.viewMode == .reading {
                    GoToLine(model: model, count: plain.lineStarts.count)
                        .padding(.leading, 12).padding(.top, model.search ? 66 : 52)
                }
            }
        }
    }
}

struct GoToLine: View {
    @ObservedObject var model: ReaderModel
    let count: Int
    @State private var value = ""

    private var line: Int? {
        guard let line = Int(value), (1...count).contains(line) else { return nil }
        return line
    }

    private func submit() {
        if let line { model.goToLine(line) }
    }

    var body: some View {
        HStack(spacing: 10) {
            Text("跳至行")
            ReaderInput(id: "plain.goto", prompt: "1 – \(count)", text: $value,
                        submit: { _ in submit() }, escape: { model.showGoToLine = false })
                .padding(.horizontal, 8).frame(width: 128, height: 30)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                .overlay {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(!value.isEmpty && line == nil ? Color.red : .accentColor)
                }
            Button("前往", action: submit).disabled(line == nil)
            Button { model.showGoToLine = false } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).accessibilityLabel("关闭跳至行").help("关闭跳至行 Esc")
        }.padding(10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
    }
}

private struct PlainTextHost: NSViewRepresentable {
    @ObservedObject var model: ReaderModel
    let paper: Paper
    let wrap: Bool

    func makeNSView(context: Context) -> PlainTextPane { PlainTextPane(frame: .zero) }
    func updateNSView(_ pane: PlainTextPane, context: Context) {
        pane.update(model: model, paper: paper, wrap: wrap)
    }
}

enum LogLevel {
    case warning, error

    static func level(in text: NSString, range: NSRange) -> Self? {
        func contains(_ word: String) -> Bool {
            text.range(of: word, options: .literal, range: range).location != NSNotFound
        }
        if contains("ERROR") || contains("FATAL") { return .error }
        if contains("WARN") { return .warning }
        return nil
    }

    static func level(in text: NSString, range: NSRange, plain: PlainTextDocument) -> Self? {
        guard plain.hasContinuations else { return level(in: text, range: range) }
        let line = plain.line(at: plain.sourceOffset(range.location))
        let start = plain.displayOffset(plain.lineStarts[line - 1])
        guard start != range.location else { return level(in: text, range: range) }
        // Inspect the first bounded display segment even if it is off screen.
        return level(in: text, range: text.lineRange(for: NSRange(location: start, length: 0)))
    }

    func colors(_ paper: Paper) -> (ink: NSColor, background: NSColor) {
        func rgb(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        switch (self, paper.isDarkTheme) {
        case (.warning, true): return (rgb(0xf2c97d), rgb(0x3b3118))
        case (.error, true): return (rgb(0xf59a9a), rgb(0x3e2022))
        case (.warning, false): return (rgb(0x92621f), rgb(0xfff2cd))
        case (.error, false): return (rgb(0xa53a32), rgb(0xfde7e5))
        }
    }
}

@MainActor final class LogTextView: NSTextView {
    var plain: PlainTextDocument?
    var paper = Paper.githubLight
    var lineHeight: CGFloat = 24
    weak var model: ReaderModel?

    struct Row {
        let line: Int
        let offset: Int
        let y: CGFloat
        let height: CGFloat
        let baseline: CGFloat
        let level: LogLevel?
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard let plain, plain.hasContinuations, type == .string else {
            return super.writeSelection(to: pasteboard, type: type)
        }
        return pasteboard.setString(selectedSource(in: plain), forType: .string)
    }

    func selectedSource(in plain: PlainTextDocument) -> String {
        let source = plain.text as NSString
        let selection = selectedRanges.map { source.substring(with: plain.sourceRange($0.rangeValue)) }
        return selection.joined(separator: "\n")
    }

    private func displayRange(_ fragment: NSTextLayoutFragment, layout: NSTextLayoutManager) -> NSRange {
        let range = fragment.rangeInElement
        return NSRange(location: layout.offset(from: layout.documentRange.location, to: range.location),
                       length: layout.offset(from: range.location, to: range.endLocation))
    }

    /// Enumerate visible TextKit fragments only. A wrapped line gets a single
    /// number, and its background extends across all of its visual rows.
    func visibleRows() -> [Row] {
        guard let plain, let layout = textLayoutManager, let string = textStorage?.mutableString,
              let viewport = enclosingScrollView?.contentView.bounds, !viewport.isEmpty else { return [] }
        var rows = [Row]()
        let origin = textContainerOrigin.y
        let top = CGPoint(x: 0, y: max(0, viewport.minY - origin + 0.5))
        let start = layout.textLayoutFragment(for: top)?.rangeInElement.location
            ?? layout.textViewportLayoutController.viewportRange?.location
        if start == nil && viewport.minY > origin { return [] }
        layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            let frame = fragment.layoutFragmentFrame
            let y = frame.minY + origin
            guard y < viewport.maxY else { return false }
            guard y + frame.height > viewport.minY else { return true }
            let range = displayRange(fragment, layout: layout)
            let offset = plain.sourceOffset(range.location)
            let line = plain.line(at: offset)
            let level = LogLevel.level(in: string, range: range, plain: plain)
            let baseline = fragment.textLineFragments.first?.glyphOrigin.y ?? lineHeight * 0.8
            rows.append(Row(line: line, offset: range.location, y: y, height: frame.height,
                            baseline: baseline, level: level))
            return true
        }
        return rows
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        for row in visibleRows() {
            guard let level = row.level else { continue }
            level.colors(paper).background.setFill()
            rect.intersection(CGRect(x: rect.minX, y: row.y, width: rect.width, height: row.height)).fill()
        }
    }

    /// Rendering attributes leave selection, scroll position and the original
    /// NSTextStorage intact when the query or current occurrence changes.
    private var painted: [Int: NSTextRange] = [:]

    func resetHighlights() {
        painted.removeAll()
        if let layout = textLayoutManager { layout.invalidateRenderingAttributes(for: layout.documentRange) }
        needsDisplay = true
    }

    func paint(_ rows: [Row]) {
        guard let layout = textLayoutManager else { return }
        let offsets = Set(rows.map(\.offset))
        for (offset, range) in painted where !offsets.contains(offset) {
            layout.setRenderingAttributes([:], for: range)
            painted.removeValue(forKey: offset)
        }
        for row in rows where painted[row.offset] == nil {
            guard let location = layout.location(layout.documentRange.location, offsetBy: row.offset),
                  let fragment = layout.textLayoutFragment(for: location) else { continue }
            painted[row.offset] = fragment.rangeInElement
            highlight(layout, fragment)
        }
    }

    private func highlight(_ layout: NSTextLayoutManager, _ fragment: NSTextLayoutFragment) {
        guard let plain, let model, let string = textStorage?.mutableString else { return }
        let range = displayRange(fragment, layout: layout)
        guard range.length > 0, NSMaxRange(range) <= string.length else { return }
        let level = LogLevel.level(in: string, range: range, plain: plain)
        let ink = level?.colors(paper).ink ?? NSColor(paper.ink)
        layout.setRenderingAttributes([.foregroundColor: ink], for: fragment.rangeInElement)
        let source = plain.sourceRange(range)
        let matches: [NSRange]
        if model.search {
            matches = model.plainMatches(in: source)
        } else if let hit = model.folderHit, hit.line == plain.line(at: source.location) {
            matches = SearchGroup.ranges(hit.query, in: string.substring(with: range)).map {
                NSRange(location: source.location + $0.location, length: $0.length)
            }
        } else { return }
        let selected = model.plainMatch
        var index = 0
        while index < matches.count {
            var match = matches[index]
            let current = !model.search || selected == match
            index += 1
            while index < matches.count, matches[index].location == NSMaxRange(match),
                  (!model.search || matches[index] == selected) == current {
                match.length += matches[index].length
                index += 1
            }
            let part = NSIntersectionRange(match, source)
            guard part.length > 0,
                  let start = layout.location(fragment.rangeInElement.location, offsetBy: part.location - source.location),
                  let end = layout.location(start, offsetBy: part.length),
                  let target = NSTextRange(location: start, end: end) else { continue }
            var attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: NSColor(paper.ink),
                .backgroundColor: NSColor(current ? paper.searchCurrent : paper.searchNormal)
            ]
            if current { attributes[.underlineStyle] = NSUnderlineStyle.thick.rawValue }
            layout.setRenderingAttributes(attributes, for: target)
        }
    }
}

@MainActor final class PlainGutter: NSView {
    weak var text: LogTextView?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let text, let plain = text.plain, let viewport = text.enclosingScrollView?.contentView else { return }
        NSColor(text.paper.surface).setFill()
        dirtyRect.fill()
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(text.paper.muted)]
        for row in text.visibleRows() where row.offset == plain.displayOffset(plain.lineStarts[row.line - 1]) {
            let label = String(row.line) as NSString
            let size = label.size(withAttributes: attributes)
            let at = CGPoint(x: bounds.width - size.width - 12,
                             y: row.y - viewport.bounds.minY + row.baseline - ceil(font.ascender))
            label.draw(at: at, withAttributes: attributes)
        }
    }
}

@MainActor final class PlainTextPane: NSView {
    let textView = LogTextView(usingTextLayoutManager: true)
    let gutter = PlainGutter()
    let scroll = NSScrollView()
    private(set) var wrap = false
    private var revision: UUID?
    private var targetID: UUID?
    private var folderHit: FolderHit?
    private var marker: LineTarget.Marker?
    private var request: SearchRequest?
    private var match: NSRange?
    private var fontSize: CGFloat = 0
    private var columnWidth: CGFloat = 0
    private var pending: PlainTextTarget?
    private var reflowAnchor: (offset: Int, inset: CGFloat, x: CGFloat)?
    private var scheduled = false
    var firstVisibleLine: Int { textView.visibleRows().first?.line ?? 1 }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        gutter.clipsToBounds = true
        addSubview(gutter)
        addSubview(scroll)
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.isVerticallyResizable = true
        // Automatic width measurement asks TextKit to shape the entire file
        // synchronously, even with viewport layout enabled.
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = []
        textView.minSize = .zero
        textView.maxSize = .init(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = CGSize(width: 16, height: 10)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        scroll.documentView = textView
        gutter.text = textView
        gutter.setAccessibilityIdentifier("plain.gutter")
        textView.setAccessibilityIdentifier("plain.text")
        textView.setAccessibilityLabel("只读文本")
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(userScrolled),
                                               name: NSScrollView.didLiveScrollNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scheduleSync),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        gutter.frame = CGRect(x: 0, y: 0, width: 72, height: bounds.height)
        scroll.frame = CGRect(x: 72, y: 0, width: max(0, bounds.width - 72), height: bounds.height)
        resizeText()
        scheduleSync()
    }

    // Preserve the actual top visual line, including a soft-wrapped continuation.
    private func rememberViewport() {
        guard pending == nil, reflowAnchor == nil, let layout = textView.textLayoutManager,
              let row = textView.visibleRows().first,
              let start = layout.location(layout.documentRange.location, offsetBy: row.offset),
              let fragment = layout.textLayoutFragment(for: start) else { return }
        let origin = scroll.contentView.bounds.origin
        let visual = fragment.textLineFragment(forVerticalOffset: max(0, origin.y - row.y), requiresExactMatch: false)
        reflowAnchor = (row.offset + (visual?.characterRange.location ?? 0),
                        row.y + (visual?.typographicBounds.minY ?? 0) - origin.y, origin.x)
    }

    private func resizeText() {
        guard let plain = textView.plain, scroll.contentSize.width > 0 else { return }
        let available = scroll.contentSize.width
        let width = wrap ? available : max(available, ceil(CGFloat(plain.columns) * columnWidth) + 34)
        let textWidth = max(1, width - 32)
        if textView.frame.width != width || textView.textContainer?.size.width != textWidth {
            if wrap { rememberViewport() }
            textView.textContainer?.size = CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
            textView.setFrameSize(CGSize(width: width, height: max(scroll.contentSize.height, textView.frame.height)))
        }
        textView.minSize = CGSize(width: width, height: scroll.contentSize.height)
    }

    func update(model: ReaderModel, paper: Paper, wrap: Bool) {
        guard let plain = model.plainText else { return }
        model.scrollView = scroll
        textView.model = model
        let changed = revision != model.revision
        let size = max(11, model.effectiveFontSize - 3)
        let reflow = changed || size != fontSize || self.wrap != wrap
        if !changed, reflow { rememberViewport() }
        if changed || targetID != model.plainTarget?.id {
            reflowAnchor = nil
            targetID = model.plainTarget?.id
            pending = model.plainTarget ?? PlainTextTarget(line: 1)
        }
        let colorsChanged = textView.paper != paper
        if changed || colorsChanged {
            textView.paper = paper
            scroll.applyDocumentAppearance(paper)
            scroll.backgroundColor = NSColor(paper.background)
            textView.backgroundColor = scroll.backgroundColor
        }
        if changed || folderHit != model.folderHit {
            marker?.removeFromSuperview()
            marker = nil
        }
        if reflow {
            revision = model.revision
            textView.plain = plain
            fontSize = size
            textView.lineHeight = max(24, ceil(size * 1.55))
            self.wrap = wrap
            scroll.hasHorizontalScroller = !wrap
            let font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            columnWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
            let paragraph = NSMutableParagraphStyle()
            paragraph.minimumLineHeight = textView.lineHeight
            paragraph.maximumLineHeight = textView.lineHeight
            paragraph.lineBreakMode = wrap ? .byWordWrapping : .byClipping
            paragraph.tabStops = []
            paragraph.defaultTabInterval = 4 * columnWidth
            let styling: [NSAttributedString.Key: Any] = [
                .font: font, .paragraphStyle: paragraph, .foregroundColor: NSColor(paper.ink)
            ]
            resizeText()
            if changed {
                textView.textStorage?.setAttributedString(NSAttributedString(string: plain.displayText, attributes: styling))
                textView.setSelectedRange(NSRange(location: 0, length: 0))
            } else if let storage = textView.textStorage {
                storage.setAttributes(styling, range: NSRange(location: 0, length: storage.length))
            }
        }
        let search = model.search ? model.searchRequest : nil
        if reflow || colorsChanged || search != request || match != model.plainMatch || folderHit != model.folderHit {
            folderHit = model.folderHit
            request = search
            match = model.plainMatch
            textView.resetHighlights()
        }
        scheduleSync()
    }

    @objc private func userScrolled() {
        guard let model = textView.model, model.viewMode == .split, !model.previewPending else { return }
        model.updatePlainPosition(firstVisibleLine)
        model.previewScrolled(toLine: firstVisibleLine)
    }

    @objc private func scheduleSync() {
        gutter.needsDisplay = true
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scheduled = false
            self.synchronize()
        }
    }

    private func synchronize() {
        guard let model = textView.model, revision == model.revision, let plain = textView.plain,
              window != nil, !bounds.isEmpty, !scroll.contentView.bounds.isEmpty else { return }
        if let target = pending {
            pending = nil
            guard (1...plain.lineStarts.count).contains(target.line) else { return }
            let offset = plain.displayOffset(target.range?.location ?? plain.lineStarts[target.line - 1])
            reveal(offset, hit: target.range, folder: folderHit?.line == target.line)
        } else if let anchor = reflowAnchor {
            reveal(anchor.offset, hit: nil, folder: false)
            reflowAnchor = nil
        }
        let rows = textView.visibleRows()
        textView.paint(rows)
        if let row = rows.first { model.updatePlainPosition(row.line) }
        gutter.needsDisplay = true
    }

    private func reveal(_ offset: Int, hit: NSRange?, folder: Bool) {
        guard let layout = textView.textLayoutManager,
              let location = layout.location(layout.documentRange.location, offsetBy: offset) else { return }
        textView.scrollRangeToVisible(NSRange(location: offset, length: min(hit?.length ?? 0, 128)))
        guard let fragment = layout.textLayoutFragment(for: location) else { return }
        let row = fragment.textLineFragment(for: location, isUpstreamAffinity: false)?.typographicBounds
        let y = fragment.layoutFragmentFrame.minY + (row?.minY ?? 0)
        let viewport = scroll.contentView.bounds
        let inset = reflowAnchor?.inset ?? (hit == nil ? (y == 0 ? textView.textContainerOrigin.y : 0)
                                                    : min(96, viewport.height / 3))
        let x = wrap ? 0 : reflowAnchor?.x ?? (hit == nil ? 0 : viewport.minX)
        textView.scroll(CGPoint(x: x, y: max(0, y + textView.textContainerOrigin.y - inset)))
        if folder {
            // Keep the same native line target used by folder results in Markdown.
            let rect = CGRect(x: 16, y: y + textView.textContainerOrigin.y, width: 1, height: textView.lineHeight)
            if let marker { marker.frame = rect }
            else {
                let marker = LineTarget.Marker(frame: rect)
                marker.autoScroll = false
                textView.addSubview(marker)
                self.marker = marker
            }
        }
    }
}
#endif
