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
    @StateObject private var feedback: CopyFeedback
    @Environment(\.readerToast) private var toast

    // 跨多个分块的代码只在点击时拼接。
    init(text: @autoclosure @escaping () -> String, title: String, board: NSPasteboard? = .general,
         feedback: CopyFeedback? = nil) {
        self.text = text
        self.title = title
        self.board = board
        _feedback = StateObject(wrappedValue: feedback ?? CopyFeedback())
    }

    var body: some View {
        let label = feedback.copied ? "已复制" : (title.isEmpty ? "复制源码" : title)
        Button {
            feedback.copy(text(), to: board)
            toast(feedback.copied ? "已复制" : "无法访问剪贴板")
        } label: {
            HStack(spacing: 4) {
                Image(systemName: feedback.copied ? "checkmark.circle.fill" : "doc.on.doc")
                if !title.isEmpty { Text(label).lineLimit(1) }
            }
            .foregroundStyle(feedback.copied ? Color.green : Color.secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(title == "复制代码" ? "copy.code" : "copy.diagram")
        .help(label)
        .onDisappear { feedback.cancel() }
    }
}

func highlighted(_ text: AttributedString, query: String, current: Int? = nil) -> AttributedString {
    guard !query.isEmpty else { return text }
    var result = text, start = text.startIndex, index = 0
    while start < result.endIndex,
          let range = result[start...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current),
          !range.isEmpty {
        result[range].backgroundColor = current == index ? Color.orange.opacity(0.46) : Color.yellow.opacity(0.42)
        index += 1
        start = range.upperBound
    }
    return result
}

struct BlockView: View, Equatable {
    let block: Block
    let document: ReadingDocument
    let size: Double
    let paper: Paper
    var columnWidth: Double = 700
    var query: String = ""
    var currentHit: Int?
    var revision: UUID?
    var onPin: (() -> Void)?
    var shared: DiagramSharedState?
    var cache: DiagramCache = .shared
    var isPinned = false
    var board: NSPasteboard?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision && lhs.currentHit == rhs.currentHit &&
            lhs.block == rhs.block && lhs.document.url == rhs.document.url && lhs.size == rhs.size &&
            lhs.paper == rhs.paper && lhs.query == rhs.query && lhs.columnWidth == rhs.columnWidth &&
            lhs.isPinned == rhs.isPinned && lhs.shared === rhs.shared && lhs.cache === rhs.cache
    }

    var body: some View {
        switch block.kind {
        case .heading: heading
        case .rule: paper.border.frame(height: 1).padding(.vertical, 6)
        case .code, .html: code
        case .plain:
            let value = block.runs.count == 1 ? block.runs[0].text : block.text
            Group {
                if query.isEmpty { Text(verbatim: value) }
                else { Text(highlighted(AttributedString(value), query: query, current: currentHit)) }
            }
            .font(.system(size: max(11, size - 2), design: .monospaced))
            .lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        case .quote:
            readingText()
                .lineSpacing(4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(paper.quoteSurface, in: UnevenRoundedRectangle(bottomTrailingRadius: 7, topTrailingRadius: 7))
                .overlay(alignment: .leading) { paper.quoteBar.frame(width: 3) }
        case .list, .prose:
            if let split = splitListMarker(block.runs) {
                listItem(split).padding(.leading, CGFloat(min(8, block.level)) * 20)
            } else {
                readingText().lineSpacing(5).textSelection(.enabled)
                    .padding(.leading, block.kind == .list ? CGFloat(min(8, block.level)) * 20 : 0)
            }
        case .table: table
        case .image:
            LocalImage(url: Reader.localImage(block.info, relativeTo: document.url),
                       alt: block.text, columnWidth: columnWidth)
        case .diagram:
            DiagramCard(source: block.text, onPin: onPin, query: query, shared: shared, cache: cache,
                        paper: paper, isPinned: isPinned, board: board ?? .general)
                .id(shared.map(ObjectIdentifier.init))
        }
    }

    // Most headings and paragraphs need only the parent font. Keep their
    // layout on the plain Text path unless there is a link, style, or match.
    private func readingText(baseSize: Double? = nil, weight: Font.Weight = .regular) -> Text {
        if query.isEmpty, block.runs.count == 1, let run = block.runs.first,
           run.style.isEmpty, run.link == nil {
            return Text(verbatim: run.text).font(.system(size: baseSize ?? size, weight: weight))
        }
        return Text(attributed(block.runs, baseSize: baseSize, baseWeight: weight, current: currentHit))
    }

    var headingSize: Double {
        switch block.level {
        case 1: size + 12
        case 2: size + 7
        case 3: size + 3.5
        case 4: size + 1.5
        default: size
        }
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 8) {
            readingText(baseSize: headingSize, weight: .semibold)
                .foregroundStyle(block.level == 6 ? paper.secondaryInk : paper.ink)
                .textSelection(.enabled)
            if block.level <= 2 {
                paper.border.frame(height: block.level == 1 ? 1 : 0.5)
            }
        }
        .padding(.top, block.line == 1 ? 0 : (block.level <= 2 ? 16 : 8))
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
        let hits = query.isEmpty ? 0 : SearchGroup.occurrences(query, in: marker)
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
            Text(parts.body).lineSpacing(5)
        }.textSelection(.enabled)
    }

    func listText(_ split: ListMarker) -> (marker: AttributedString, body: AttributedString) {
        // 带空格的查询可能跨过标记与正文的分界，先标记整行再切开，避免漏掉跨界命中。
        if query.contains(" ") {
            let line = attributed(block.runs, current: currentHit)
            let boundary = line.characters.index(line.startIndex, offsetBy: split.marker.count)
            return (AttributedString(line[..<boundary]), AttributedString(line[boundary...]))
        }
        return (highlighted(AttributedString(split.marker), query: query, current: split.markerHit),
                attributed(split.body, current: split.bodyHit))
    }

    private var code: some View {
        VStack(alignment: .leading, spacing: 0) {
            if block.kind == .code && !block.continuesPrevious {
                HStack {
                    Text(block.info.isEmpty ? "代码" : block.info)
                        .font(.system(.caption, design: .monospaced, weight: .medium))
                    Spacer()
                    CopyButton(text: completeCode, title: "复制代码", board: board ?? .general)
                }
                .font(.caption).foregroundStyle(paper.secondaryInk)
                .padding(.horizontal, 14).padding(.vertical, 9)
                paper.border.frame(height: 0.5)
            }
            ScrollView(.horizontal) {
                let value = block.kind == .code ? codeText(block.text, language: block.info) : AttributedString(block.text)
                Text(highlighted(value, query: query, current: currentHit))
                    .font(.system(size: max(11, size - 2), design: .monospaced))
                    .lineSpacing(3).fixedSize(horizontal: true, vertical: false)
                    .textSelection(.enabled).padding(14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(paper.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(paper.border, lineWidth: 0.75) }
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
        let widths = Self.columnWidths(block.rows, width: columnWidth, font: size - 1)
        let active = tableSelection
        let outline = RoundedRectangle(cornerRadius: 8)
        return ScrollView(.horizontal) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(block.rows.indices, id: \.self) { row in
                    tableRow(row, widths: widths, active: active)
                }
            }.frame(width: widths.reduce(0, +))
        }
        .background(paper.background).clipShape(outline)
        .overlay { outline.strokeBorder(paper.border, lineWidth: 1) }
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
                let count = SearchGroup.occurrences(query, in: runs.map(\.text).joined())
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
                Text(attributed(column < cells.count ? cells[column] : [], baseSize: size - 1,
                                baseWeight: row == 0 ? .semibold : .regular, current: current))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(width: widths[column], alignment: .leading)
            }
        }
        .background(background)
        .overlay(alignment: .bottom) { paper.border.frame(height: 0.75) }
    }

    func attributed(_ runs: [Run], baseSize: Double? = nil, baseWeight: Font.Weight = .regular,
                    current: Int? = nil) -> AttributedString {
        var total = AttributedString()
        for run in runs {
            var text = AttributedString(run.text)
            let code = run.style.contains(.code)
            let weight: Font.Weight = run.style.contains(.bold) && baseWeight == .regular ? .bold : baseWeight
            let font = Font.system(size: baseSize ?? size, weight: weight, design: code ? .monospaced : nil)
            text.font = run.style.contains(.italic) ? font.italic() : font
            if code { text.backgroundColor = paper.inlineCodeBackground }
            if run.style.contains(.strike) { text.strikethroughStyle = .single }
            if let path = run.link { text.link = Reader.resolveLink(path, relativeTo: document.url) }
            total += text
        }
        return highlighted(total, query: query, current: current)
    }
}

struct LocalImage: View {
    let url: URL?
    let alt: String
    var columnWidth: CGFloat = 1000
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
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.secondary.opacity(0.22)) }
                        }
                        .buttonStyle(.plain).help("查看大图").accessibilityIdentifier("image.preview")
                        .sheet(isPresented: $preview) { ImagePreview(image: image, alt: alt) }
                        if !alt.isEmpty { Text(alt).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                    }.frame(maxWidth: .infinity)
                } else {
                    picture(image).frame(maxWidth: .infinity, alignment: .center)
                }
            } else if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding()
            } else {
                VStack(spacing: 6) {
                    Label("图像不可用", systemImage: "photo.badge.exclamationmark").font(.callout.weight(.medium))
                    if !alt.isEmpty { Text(alt).font(.caption).lineLimit(2) }
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).padding(18)
                .background(.secondary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.secondary.opacity(0.3), style: StrokeStyle(dash: [5, 4])) }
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
        guard let url else{return nil}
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
