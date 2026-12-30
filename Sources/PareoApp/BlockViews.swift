#if os(macOS)
import AppKit
import ImageIO
import SwiftUI
import PareoCore

private struct ReaderToastKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable (String) -> Void = { _ in }
}

extension EnvironmentValues {
    var readerToast: @MainActor @Sendable (String) -> Void {
        get { self[ReaderToastKey.self] }
        set { self[ReaderToastKey.self] = newValue }
    }
}

@MainActor final class CopyFeedback: ObservableObject {
    @Published private(set) var copied = false
    private var reset: Task<Void, Never>?

    private static func put(_ text: String, on board: NSPasteboard?) -> (NSPasteboardItem, Bool) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        board?.clearContents()
        return (item, board?.writeObjects([item]) == true)
    }

    static func write(_ text: String, to board: NSPasteboard?) -> NSPasteboardItem {
        put(text, on: board).0
    }

    @discardableResult
    func copy(_ text: String, to board: NSPasteboard? = .general) -> NSPasteboardItem {
        let (item, success) = Self.put(text, on: board)
        reset?.cancel()
        copied = success
        guard success else { return item }
        reset = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1800)) } catch { return }
            self?.copied = false
        }
        return item
    }

    func cancel() {
        reset?.cancel()
        copied = false
    }
}

struct CopyButton: View {
    private let text: () -> String
    private let title: String
    private let board: NSPasteboard?
    private let paper: Paper
    @StateObject private var feedback: CopyFeedback
    @Environment(\.readerToast) private var toast

    // 跨多个分块的代码只在点击时拼接。
    init(text: @autoclosure @escaping () -> String, title: String, board: NSPasteboard? = .general,
         feedback: CopyFeedback? = nil, paper: Paper = .system) {
        self.text = text
        self.title = title
        self.board = board
        self.paper = paper
        _feedback = StateObject(wrappedValue: feedback ?? CopyFeedback())
    }

    var body: some View {
        let label = feedback.copied ? "已复制" : (title.isEmpty ? "复制源码" : title)
        Button {
            feedback.copy(text(), to: board)
            toast(feedback.copied ? "已复制" : "无法访问剪贴板")
        } label: {
            Label {
                if !title.isEmpty { Text(label).lineLimit(1) }
            } icon: {
                Image(systemName: feedback.copied ? "checkmark.circle.fill" : "doc.on.doc")
            }
            .foregroundStyle(feedback.copied ? paper.link : paper.muted)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(title == "复制代码" ? "copy.code" : "copy.diagram")
        .help(label)
        .onDisappear { feedback.cancel() }
    }
}

func highlighted(_ text: AttributedString, query: String, current: Int? = nil, paper: Paper = .system,
                 options: SearchOptions = .init()) -> AttributedString {
    guard !query.isEmpty else { return text }
    var result = text
    let normal = paper.searchNormal
    let hits = SearchGroup.ranges(query, in: String(text.characters), options: options)
    // One background per contiguous span, even for thousands of adjacent hits.
    var index = 0
    while index < hits.count {
        let start = index
        index += 1
        while index < hits.count, hits[index].location == NSMaxRange(hits[index - 1]) { index += 1 }
        let span = NSUnionRange(hits[start], hits[index - 1])
        if let range = Range(span, in: result) { result[range].backgroundColor = normal }
    }
    if let current, hits.indices.contains(current), let range = Range(hits[current], in: result) {
        result[range].backgroundColor = paper.searchCurrent
        result[range].foregroundColor = paper.ink
        result[range].underlineStyle = Text.LineStyle(color: paper.ink)
    }
    return result
}

private extension View {
    // On macOS 14–15 lineSpacing only adds space *between* lines. Split the
    // remaining leading above and below the text for the same paragraph height.
    @ViewBuilder func readerLineHeight(_ height: CGFloat, fontSize: CGFloat) -> some View {
        if #available(macOS 26.0, *) {
            lineHeight(.exact(points: height))
        } else {
            let font = NSFont.systemFont(ofSize: fontSize)
            let extra = max(0, height - (font.ascender - font.descender + font.leading).rounded())
            lineSpacing(extra).padding(.vertical, extra / 2)
        }
    }
}

// A code or table match belongs to its own horizontal scroller. Calling
// scrollToVisible here would also move the enclosing reader vertically.
private struct HorizontalMatch: NSViewRepresentable {
    final class Probe: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let scroll = enclosingScrollView, let document = scroll.documentView else { return }
                let clip = scroll.contentView, rect = convert(bounds, to: document)
                var origin = clip.bounds.origin
                if rect.minX < clip.bounds.minX { origin.x = rect.minX }
                else if rect.maxX > clip.bounds.maxX { origin.x = min(rect.minX, rect.maxX - clip.bounds.width) }
                else { return }
                origin.x = max(0, min(origin.x, document.bounds.width - clip.bounds.width))
                clip.scroll(to: origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}

struct BlockView: View, Equatable {
    let block: Block
    let document: ReadingDocument
    let size: Double
    let paper: Paper
    var columnWidth: Double = 700
    var query: String = ""
    var searchOptions = SearchOptions()
    var folderHit: FolderHit?
    var currentHit: Int?
    var revision: UUID?
    var onPin: (() -> Void)?
    var shared: DiagramSharedState?
    var cache: DiagramCache = .shared
    var isPinned = false
    var board: NSPasteboard?
    var family: ReadingFontFamily = .sans
    var lineHeight: Double?
    var codeWrap = false
    var narrow = false
    var options: DiagramOptions?
    var onFocus: ((DiagramPresentation) -> Void)?
    private var bodyHeight: Double {
        // Standalone quote previews have their own leading. Document rows
        // always use the active reader typography, including on a single line.
        let ratio = lineHeight ?? (block.kind == .quote ? 1.875 : 1.55)
        return (size * max(1.2, ratio)).rounded()
    }
    private var codeSize: Double { max(11, size - 2) }
    private var codeHeight: Double { (codeSize * 1.5).rounded() }
    private var tableSize: Double { max(12, size - 2) }
    private var indent: Double { Double(min(8, block.level)) * 18 }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision && lhs.currentHit == rhs.currentHit && lhs.folderHit == rhs.folderHit &&
            lhs.block == rhs.block && lhs.document.url == rhs.document.url && lhs.size == rhs.size &&
            lhs.family == rhs.family && lhs.lineHeight == rhs.lineHeight && lhs.codeWrap == rhs.codeWrap &&
            lhs.narrow == rhs.narrow && lhs.options == rhs.options && lhs.paper == rhs.paper &&
            lhs.query == rhs.query && lhs.searchOptions == rhs.searchOptions && lhs.columnWidth == rhs.columnWidth &&
            lhs.isPinned == rhs.isPinned && lhs.shared === rhs.shared && lhs.cache === rhs.cache
    }

    var body: some View {
        content.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .heading: heading
        case .rule: paper.rule.frame(height: 1)
        case .code, .html: code
        case .plain:
            // Standalone block previews only. Documents use PlainTextView.
            Text(marked(AttributedString(block.text)))
                .font(.system(size: max(11, size - 3), design: .monospaced))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        case .quote:
            readingText()
                .readerLineHeight(bodyHeight, fontSize: size).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 14)
                .overlay(alignment: .leading) { paper.quoteBar.frame(width: 3) }
        case .list, .prose:
            if let split = splitListMarker(block.runs) {
                listItem(split).padding(.leading, indent)
            } else {
                readingText().readerLineHeight(bodyHeight, fontSize: size)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .padding(.leading, block.kind == .list ? indent : 0)
            }
        case .table: table
        case .image:
            LocalImage(url: Reader.localImage(block.info, relativeTo: document.url),
                       alt: block.text, columnWidth: columnWidth, paper: paper,
                       caption: marked(AttributedString(block.text)))
        case .diagram:
            DiagramCard(source: block.text, onPin: onPin, query: query, shared: shared, cache: cache,
                        paper: paper, isPinned: isPinned, board: board ?? .general, options: options, onFocus: onFocus)
                .id(shared.map(ObjectIdentifier.init))
        }
    }

    private func marked(_ text: AttributedString) -> AttributedString {
        highlighted(text, query: query, current: currentHit, paper: paper, options: searchOptions)
    }

    // Most headings and paragraphs need only the parent font. Keep their
    // layout on the plain Text path unless there is a link, style, or match.
    private func readingText(baseSize: Double? = nil, weight: Font.Weight = .regular) -> Text {
        if query.isEmpty, block.runs.count == 1, let run = block.runs.first,
           run.style.isEmpty, run.link == nil {
            return Text(verbatim: run.text).font(.system(size: baseSize ?? size, weight: weight, design: family.design))
        }
        return Text(attributed(block.runs, baseSize: baseSize, baseWeight: weight, current: currentHit))
    }

    var headingSize: Double {
        let base: Double = switch block.level {
        case 1: narrow ? 26 : 30
        case 2: 23
        case 3: 19
        case 4: 17
        default: 16
        }
        return min(48, max(size, base * size / 16))
    }

    var headingHeight: Double {
        let height: Double = switch block.level {
        case 1: 38
        case 2: 32
        case 3: 27
        default: 24
        }
        return (height * size / 16).rounded()
    }

    private var heading: some View {
        readingText(baseSize: headingSize, weight: block.level >= 5 ? .medium : .semibold)
            .readerLineHeight(headingHeight, fontSize: headingSize)
            .foregroundStyle(block.level == 6 ? paper.muted : paper.ink)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    struct ListMarker {
        let marker: String
        let body: [Run]
        let markerHit: Int?
        let bodyHit: Int?
        let checked: Bool?
    }

    func splitListMarker(_ runs: [Run]) -> ListMarker? {
        guard block.kind == .list, !block.continuesPrevious, var first = runs.first else { return nil }
        let text = first.text
        var end: String.Index
        if text.hasPrefix("• ") {
            end = text.index(text.startIndex, offsetBy: 2)
        } else {
            let digits = text.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, text[digits.endIndex...].hasPrefix(". ") else { return nil }
            end = text.index(digits.endIndex, offsetBy: 2)
        }
        let suffix = text[end...]
        var checked: Bool?
        if suffix.hasPrefix("☑ ") || suffix.hasPrefix("☐ ") {
            checked = suffix.first == "☑"
            end = text.index(end, offsetBy: 2)
        }
        let marker = String(text[..<end])
        first.text = String(text[end...])
        var body = Array(runs.dropFirst())
        if !first.text.isEmpty { body.insert(first, at: 0) }
        let hits = SearchGroup.occurrences(query, in: marker, options: searchOptions)
        return ListMarker(marker: marker, body: body,
                          markerHit: currentHit.flatMap { $0 < hits ? $0 : nil },
                          bodyHit: currentHit.flatMap { $0 >= hits ? $0 - hits : nil },
                          checked: checked)
    }

    private func listItem(_ split: ListMarker) -> some View {
        let parts = listText(split)
        return HStack(alignment: .firstTextBaseline, spacing: 0) {
            if let checked = split.checked, parts.marker.runs.allSatisfy({ $0.backgroundColor == nil }) {
                if !split.marker.hasPrefix("• ") {
                    Text(String(split.marker.dropLast(2))).font(.system(size: size)).foregroundStyle(paper.secondaryInk)
                }
                Image(systemName: checked ? "checkmark.square.fill" : "square")
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(checked ? paper.accent : paper.secondaryInk)
                    .accessibilityLabel(checked ? "已完成" : "未完成").padding(.trailing, 7)
            } else {
                Text(parts.marker).font(.system(size: size, weight: .medium))
                    .foregroundStyle(paper.accent).frame(minWidth: size, alignment: .leading)
            }
            Text(parts.body).readerLineHeight(bodyHeight, fontSize: size)
                .fixedSize(horizontal: false, vertical: true)
        }.textSelection(.enabled)
    }

    func listText(_ split: ListMarker) -> (marker: AttributedString, body: AttributedString) {
        // 带空格的查询可能跨过标记与正文的分界，先标记整行再切开，避免漏掉跨界命中。
        if query.contains(" ") {
            let line = attributed(block.runs, current: currentHit)
            let boundary = line.characters.index(line.startIndex, offsetBy: split.marker.count)
            return (AttributedString(line[..<boundary]), AttributedString(line[boundary...]))
        }
        return (highlighted(AttributedString(split.marker), query: query, current: split.markerHit,
                            paper: paper, options: searchOptions),
                attributed(split.body, current: split.bodyHit))
    }

    // Folder results inside a wrapped code fence need the actual prefix height.
    @ViewBuilder private func lineTarget(in value: String, start: Int) -> some View {
        if let folderHit, folderHit.line > start {
            let prefix = value.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .prefix(folderHit.line - start).joined(separator: "\n")
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: prefix).readerLineHeight(codeHeight, fontSize: codeSize)
                    .fixedSize(horizontal: !codeWrap, vertical: true).hidden()
                LineTarget().frame(width: 1, height: codeHeight).id(folderHit.request)
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var code: some View {
        let outline = RoundedRectangle(cornerRadius: 6)
        let language = block.kind == .html ? "HTML" : block.info.uppercased()
        return VStack(alignment: .leading, spacing: 0) {
            if !block.continuesPrevious {
                HStack {
                    Text(verbatim: language.isEmpty ? "代码" : language)
                        .font(.system(size: 10, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    CopyButton(text: completeCode, title: "复制代码", board: board ?? .general, paper: paper)
                        .labelStyle(.iconOnly).font(.system(size: 14)).frame(width: 24, height: 24)
                }
                .foregroundStyle(paper.muted)
                .padding(.leading, 14).padding(.trailing, 10).padding(.top, 6)
            }
            if codeWrap {
                codeBody
            } else {
                horizontalBlock(revealing: codeMatch) { codeBody }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(paper.surface, in: outline)
        .overlay { outline.strokeBorder(paper.rule, lineWidth: 1) }
    }

    // Reveal the active span within this block only. Closing Find removes the
    // marker without changing either scroll position or the block's dimensions.
    private func horizontalBlock<Content: View>(revealing span: Range<CGFloat>?,
                                                 @ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal) {
            content().background(alignment: .leading) {
                if let span {
                    HorizontalMatch()
                        .frame(width: span.upperBound - span.lowerBound, height: 1)
                        .id(span).padding(.leading, span.lowerBound)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var codeMatch: Range<CGFloat>? {
        guard let currentHit, !query.isEmpty else { return nil }
        let value = block.text
        let hits = SearchGroup.ranges(query, in: value, options: searchOptions)
        guard hits.indices.contains(currentHit) else { return nil }
        let hit = hits[currentHit], source = value as NSString
        let line = source.lineRange(for: NSRange(location: hit.location, length: 0))
        let font = NSFont.monospacedSystemFont(ofSize: codeSize, weight: .regular)
        let text = NSAttributedString(string: source.substring(with: line), attributes: [.font: font])
        let laidOut = CTLineCreateWithAttributedString(text)
        let x = CTLineGetOffsetForStringIndex(laidOut, hit.location - line.location, nil)
        let end = CTLineGetOffsetForStringIndex(laidOut, min(NSMaxRange(hit) - line.location, line.length), nil)
        return min(x, end)..<(max(x, end) + 28)
    }

    private var codeBody: some View {
        let value = block.kind == .code ? codeText(block.text, language: block.info) : AttributedString(block.text)
        return Text(marked(value))
            .readerLineHeight(codeHeight, fontSize: codeSize)
            .background(alignment: .topLeading) {
                if folderHit != nil {
                    lineTarget(in: block.text, start: block.line + (block.kind == .code ? 1 : 0))
                }
            }
            .font(.system(size: codeSize, design: .monospaced))
            .fixedSize(horizontal: !codeWrap, vertical: true)
            .textSelection(.enabled)
            .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 14)
    }

    var completeCode: String {
        guard let i = document.blocks.firstIndex(where: { $0.id == block.id }) else { return block.text }
        return block.text + document.blocks[(i+1)...].prefix(while: \.continuesPrevious).map(\.text).joined()
    }

    private func codeText(_ source: String, language: String) -> AttributedString {
        // Markdown 包含结束围栏前的换行。显示时去掉一行留白，复制仍保留原文。
        let display = source.last == "\n" && !query.contains("\n") ? String(source.dropLast()) : source
        var output = AttributedString()
        for token in Syntax.tokens(display, language: language) {
            var fragment = AttributedString(token.text)
            switch token.kind {
            case .keyword: fragment.foregroundColor = paper.syntaxKeyword
            case .string: fragment.foregroundColor = paper.syntaxString
            case .comment: fragment.foregroundColor = paper.syntaxComment
            case .number: fragment.foregroundColor = paper.syntaxNumber
            case .plain: break
            }
            output += fragment
        }
        return output
    }

    private var table: some View {
        let widths = Self.columnWidths(block.rows, width: columnWidth, font: tableSize)
        let active = tableSelection
        let span = active.map { hit in
            let x = widths.prefix(hit.column).reduce(0, +)
            return x..<(x + widths[hit.column])
        }
        let outline = RoundedRectangle(cornerRadius: 6)
        return horizontalBlock(revealing: span) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(block.rows.indices, id: \.self) { row in
                    tableRow(row, widths: widths, active: active)
                }
            }.frame(width: widths.reduce(0, +))
        }
        .background(paper.background).clipShape(outline)
        .overlay { outline.strokeBorder(paper.rule, lineWidth: 1) }
        .textSelection(.enabled)
    }

    static func columnWidths(_ rows: [[[Run]]], width: CGFloat, font: CGFloat) -> [CGFloat] {
        let count = max(1, rows.map(\.count).max() ?? 1)
        var weights = Array(repeating: CGFloat(0), count: count)
        for row in rows {
            for (column, cell) in row.enumerated() {
                let units = TerminalRenderer.columns(cell.map(\.text).joined())
                weights[column] = max(weights[column], min(56, CGFloat(units)) * font * 0.56)
            }
        }
        let minimum = weights.map { max(68, min(280, 24 + $0 * 0.55)) }
        let extra = max(0, width - minimum.reduce(0,+))
        let total = max(1, weights.map { $0 + 24 }.reduce(0,+))
        return weights.indices.map { minimum[$0] + extra * ((weights[$0] + 24) / total) }
    }
    // Resolve the block-relative hit once, in the same row-major order as the search.
    typealias TableHit = (row: Int, column: Int, occurrence: Int)
    var tableSelection: TableHit? {
        guard var remaining = currentHit, !query.isEmpty else { return nil }
        for (row, cells) in block.rows.enumerated() {
            for (column, runs) in cells.enumerated() {
                let count = SearchGroup.occurrences(query, in: runs.map(\.text).joined(), options: searchOptions)
                if remaining < count { return (row, column, remaining) }
                remaining -= count
            }
        }
        return nil
    }

    private func tableRow(_ row: Int, widths: [CGFloat], active: TableHit?) -> some View {
        let background = row == 0 ? paper.tableHeaderBackground
            : (row.isMultiple(of: 2) ? paper.tableStripeBackground : paper.background)
        return HStack(alignment: .top, spacing: 0) {
            ForEach(widths.indices, id: \.self) { column in
                let cells = block.rows[row]
                let current = active?.row == row && active?.column == column ? active?.occurrence : nil
                Text(attributed(column < cells.count ? cells[column] : [], baseSize: tableSize,
                                baseWeight: row == 0 ? .semibold : .regular, current: current))
                    .readerLineHeight((tableSize * 22 / 14).rounded(), fontSize: tableSize)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, row == 0 ? 8 : 10)
                    .frame(width: widths[column], alignment: .leading)
            }
        }
        .background(background)
        .overlay(alignment: .bottom) { paper.rule.frame(height: 1) }
    }

    func attributed(_ runs: [Run], baseSize: Double? = nil, baseWeight: Font.Weight = .regular,
                    current: Int? = nil) -> AttributedString {
        var total = AttributedString()
        for run in runs {
            var text = AttributedString(run.text)
            let code = run.style.contains(.code)
            let weight: Font.Weight = run.style.contains(.bold) && baseWeight == .regular ? .bold : baseWeight
            let font = Font.system(size: baseSize ?? size, weight: weight, design: code ? .monospaced : family.design)
            text.font = run.style.contains(.italic) ? font.italic() : font
            if code { text.backgroundColor = paper.inlineCodeBackground }
            if run.style.contains(.strike) { text.strikethroughStyle = .single }
            if let path = run.link { text.link = Reader.resolveLink(path, relativeTo: document.url) }
            total += text
        }
        return highlighted(total, query: query, current: current, paper: paper, options: searchOptions)
    }
}

struct LocalImage: View {
    let url: URL?
    let alt: String
    var columnWidth: CGFloat = 1000
    var paper: Paper = .system
    var caption: AttributedString?
    @State private var image: NSImage?
    @State private var preview = false
    @State private var loading = true

    var body: some View {
        Group {
            if let image {
                if image.size.width > 32 && image.size.height > 32 {
                    VStack(spacing: 7) {
                        Button { preview = true } label: {
                            picture(image)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(paper.rule) }
                        }
                        .buttonStyle(.plain).help("查看大图").accessibilityIdentifier("image.preview")
                        .sheet(isPresented: $preview) { ImagePreview(image: image, alt: alt) }
                        if !alt.isEmpty {
                            Text(caption ?? AttributedString(alt))
                                .font(.system(size: 11)).foregroundStyle(paper.muted).textSelection(.enabled)
                        }
                    }.frame(maxWidth: .infinity)
                } else {
                    picture(image).frame(maxWidth: .infinity, alignment: .center)
                }
            } else if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding()
            } else {
                VStack(spacing: 6) {
                    Label("图像不可用", systemImage: "photo.badge.exclamationmark").font(.callout.weight(.medium))
                    if !alt.isEmpty { Text(caption ?? AttributedString(alt)).font(.system(size: 11)).lineLimit(2) }
                }
                .foregroundStyle(paper.muted)
                .frame(maxWidth: .infinity).padding(18)
                .background(paper.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(paper.rule, style: StrokeStyle(dash: [5, 4])) }
                .accessibilityIdentifier("image.missing")
            }
        }
        .task(id: url) {
            image = nil
            loading = url != nil
            let loaded = await Self.thumbnail(url)
            guard !Task.isCancelled else { return }
            image = loaded
            loading = false
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().scaledToFit()
            .frame(maxWidth: min(image.size.width, columnWidth), maxHeight: min(image.size.height, 800))
            .accessibilityLabel(alt)
    }

    @MainActor static func thumbnail(_ url:URL?) async -> NSImage? {
        guard let url, url.isFileURL else { return nil }
        let loaded = await Task.detached(priority: .utility) { () -> (CGImage, CGSize)? in
            guard let n = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, n <= 32*1024*1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? CGFloat,
                  let height = info[kCGImagePropertyPixelHeight] as? CGFloat,
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:2048,
                    kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else { return nil }
            let retina = url.deletingPathExtension().lastPathComponent.hasSuffix("@2x")
            let dpi = info[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
            let factor = max(retina ? 2 : 1, dpi / 72)
            let rotated = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            return (thumb, CGSize(width: (rotated ? height : width) / factor, height: (rotated ? width : height) / factor))
        }.value
        guard !Task.isCancelled, let (thumb, size) = loaded else { return nil }
        return NSImage(cgImage: thumb, size: size)
    }
}

struct ImagePreview: View {
    let image: NSImage
    let alt: String
    @Environment(\.dismiss) private var dismiss
    @State private var actualSize = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(alt).font(.headline).lineLimit(1)
                Spacer()
                Button(actualSize ? "适应窗口" : "实际大小") { actualSize.toggle() }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("image.close")
            }.padding()
            Divider()
            if actualSize {
                ScrollView([.horizontal, .vertical]) { Image(nsImage: image).accessibilityLabel(alt) }
            } else {
                Image(nsImage: image).resizable().scaledToFit().accessibilityLabel(alt)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding()
            }
        }.frame(minWidth: 460, idealWidth: 860, minHeight: 320, idealHeight: 620)
    }
}
#endif
