import Foundation
import Markdown
#if canImport(CoreFoundation)
import CoreFoundation
#endif

public enum DocumentError: Error, LocalizedError {
    case notRegularFile, binary
    public var errorDescription: String? {
        switch self {
        case .notRegularFile: "Expected a local regular file"
        case .binary: "This file does not contain supported text"
        }
    }
}
public enum DocumentKind: String, Sendable { case markdown, plain, diagram }
public struct TextStyle: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let bold = Self(rawValue: 1)
    public static let italic = Self(rawValue: 2)
    public static let code = Self(rawValue: 4)
    public static let strike = Self(rawValue: 8)
}
public struct Run: Sendable, Hashable {
    public var text: String
    public var style: TextStyle
    public var link: String?
    public init(_ text: String, style: TextStyle = [], link: String? = nil) {
        self.text = text; self.style = style; self.link = link
    }
}
public struct Block: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable { case prose, heading, code, quote, list, table, diagram, image, rule, html, plain }
    public var id: String
    public var kind: Kind
    public var line: Int
    public var level: Int
    public var info: String
    public var runs: [Run]
    public var rows: [[[Run]]]
    public var continuesPrevious: Bool
    public var text: String {
        if kind == .table { return rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " | ") }.joined(separator: "\n") }
        return runs.map(\.text).joined()
    }
    public init(id: String, kind: Kind, line: Int, level: Int = 0, info: String = "", runs: [Run] = [], rows: [[[Run]]] = [], continuesPrevious: Bool = false) {
        self.id = id; self.kind = kind; self.line = line; self.level = level; self.info = info; self.runs = runs; self.rows = rows; self.continuesPrevious = continuesPrevious
    }
}
public struct ReadingDocument: Sendable {
    public let url: URL?
    public let kind: DocumentKind
    public let byteCount: Int
    public let blocks: [Block]
    public let headings: [Block]
    public let diagramCount: Int
    public init(url: URL?, kind: DocumentKind, byteCount: Int, blocks: [Block]) {
        self.url = url; self.kind = kind; self.byteCount = byteCount; self.blocks = blocks
        headings = blocks.filter { $0.kind == .heading }; diagramCount = blocks.filter { $0.kind == .diagram }.count
    }
    public func matches(_ query: String) -> [String] {
        guard !query.isEmpty else { return [] }
        return blocks.filter { $0.text.localizedStandardContains(query) }.map(\.id)
    }
    public func restoreAnchor(_ id: String?, line: Int?) -> String? {
        if let id, blocks.contains(where: { $0.id == id }) { return id }
        guard let line else { return blocks.first?.id }
        return blocks.min { abs($0.line - line) < abs($1.line - line) }?.id
    }
}

public enum Reader {
    private static let markdownExtensions: Set<String> = ["md","markdown","mdown","mkd","mkdn","mdx","qmd","rmd"]
    public static func kind(for url: URL?) -> DocumentKind {
        guard let url else { return .markdown }
        let ext = url.pathExtension.lowercased()
        if ["mmd","mermaid"].contains(ext) { return .diagram }
        if markdownExtensions.contains(ext) || ["readme","changelog","license"].contains(url.lastPathComponent.lowercased()) { return .markdown }
        return .plain
    }
    public static func decode(_ data: Data) throws -> String {
        if data.starts(with: [0xFF,0xFE,0,0]) || data.starts(with: [0,0,0xFE,0xFF]) {
            if let text = String(data: data, encoding: .utf32) { return text }
        }
        if data.starts(with: [0xFF,0xFE]) || data.starts(with: [0xFE,0xFF]) {
            if let text = String(data: data, encoding: .utf16) { return text }
        }
        guard !data.contains(0) else { throw DocumentError.binary }
        if let text = String(data: data, encoding: .utf8) { return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text }
        #if os(macOS)
        let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        if let decoded = String(data: data, encoding: gb) { return decoded }
        #endif
        return String(decoding: data, as: UTF8.self)
    }
    public static func read(_ url: URL, force: DocumentKind? = nil) throws -> ReadingDocument {
        guard url.isFileURL, try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw DocumentError.notRegularFile
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return parse(try decode(data), url: url, kind: force ?? kind(for: url), byteCount: data.count)
    }
    public static func parse(_ text: String, url: URL? = nil, kind: DocumentKind = .markdown, byteCount: Int? = nil) -> ReadingDocument {
        var builder = Builder()
        switch kind {
        case .markdown:
            let root = Document(parsing: text)
            for child in root.children { builder.visit(child) }
        case .plain: builder.append(.plain, line: 1, runs: [Run(text)], chunk: true)
        case .diagram: builder.append(.diagram, line: 1, runs: [Run(text)], info: "mermaid")
        }
        return ReadingDocument(url: url, kind: kind, byteCount: byteCount ?? text.utf8.count, blocks: builder.blocks)
    }
    public static func localImage(_ path: String, relativeTo document: URL?) -> URL? {
        guard let document, document.isFileURL, !path.isEmpty,
              !path.hasPrefix("/"), !path.hasPrefix("\\"),
              URLComponents(string: path)?.scheme == nil,
              !path.hasPrefix("//") else { return nil }
        let base = document.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let candidate = base.appendingPathComponent(path.removingPercentEncoding ?? path).resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/"),
              ["png","jpg","jpeg","gif","webp","tif","tiff","heic","bmp"].contains(candidate.pathExtension.lowercased()) else { return nil }
        return candidate
    }
}
private struct Builder {
    var blocks: [Block] = []
    var occurrences: [UInt64: Int] = [:]
    mutating func append(_ kind: Block.Kind, line: Int, runs: [Run] = [], level: Int = 0, info: String = "", rows: [[[Run]]] = [], chunk: Bool = false, continuesPrevious: Bool = false) {
        if chunk {
            var current: [Run] = []; var length = 0; var row = line; var continuation = false
            for run in runs {
                var rest = run.text[...]
                while !rest.isEmpty {
                    let part = rest.prefix(max(1, 12_000 - length))
                    current.append(Run(String(part), style: run.style, link: run.link))
                    length += part.count
                    rest = rest.dropFirst(part.count)
                    if length >= 12_000 {
                        append(kind, line: row, runs: current, level: level, info: info, continuesPrevious: continuation)
                        row += current.reduce(0) { $0 + $1.text.utf8.reduce(0) { $0 + ($1 == 10 ? 1 : 0) } }
                        current = []; length = 0; continuation = true
                    }
                }
            }
            if !current.isEmpty { append(kind, line: row, runs: current, level: level, info: info, continuesPrevious: continuation) }
            return
        }
        // Stable content-derived anchor plus occurrence, independent of line shifts.
        var hash: UInt64 = 14695981039346656037
        func add(_ string: String) { for b in string.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 } }
        add(kind.rawValue); add(info); for run in runs { add(run.text) }
        for row in rows { for cell in row { for run in cell { add(run.text) }; add("|") }; add("\n") }
        let n = occurrences[hash, default: 0]; occurrences[hash] = n + 1
        blocks.append(Block(id: "\(hash)-\(n)", kind: kind, line: line, level: level, info: info, runs: runs, rows: rows, continuesPrevious: continuesPrevious))
    }
    mutating func visit(_ node: any Markup, depth: Int = 0, quote: Bool = false) {
        let line = node.range?.lowerBound.line ?? 1
        if depth > 64 { append(.plain, line: line, runs: [Run(node.format())], chunk: true); return }
        switch node {
        case let heading as Heading:
            append(.heading, line: line, runs: Self.inline(heading), level: heading.level)
        case let paragraph as Paragraph:
            if paragraph.childCount == 1, let image = paragraph.child(at: 0) as? Markdown.Image {
                append(.image, line: line, runs: Self.inline(image), info: image.source ?? "")
            } else { append(quote ? .quote : .prose, line: line, runs: Self.inline(paragraph), level: depth, chunk: true) }
        case let code as CodeBlock:
            let language = code.language?.lowercased() ?? ""
            append(language == "mermaid" ? .diagram : .code, line: line, runs: [Run(code.code)], info: language, chunk: language != "mermaid")
        case let table as Table:
            let rows = [Array(table.head.cells.map { Self.inline($0) })] + table.body.rows.map { Array($0.cells.map { Self.inline($0) }) }
            append(.table, line: line, rows: rows)
        case is ThematicBreak: append(.rule, line: line)
        case let html as HTMLBlock: append(.html, line: line, runs: [Run(html.rawHTML)], chunk: true)
        case let list as OrderedList:
            for (offset,item) in list.children.enumerated() { visitItem(item, marker: "\(list.startIndex + UInt(offset)). ", depth: depth, quote: quote) }
        case let list as UnorderedList:
            for item in list.children { visitItem(item, marker: "• ", depth: depth, quote: quote) }
        case is BlockQuote:
            for child in node.children { visit(child, depth: depth + 1, quote: true) }
        default: append(.plain, line: line, runs: [Run(node.format())], chunk: true)
        }
    }
    mutating func visitItem(_ item: any Markup, marker: String, depth: Int, quote: Bool) {
        var prefix = marker
        if let item = item as? ListItem {
            if let checkbox = item.checkbox { prefix += checkbox == .checked ? "☑ " : "☐ " }
        }
        var first = true
        for child in item.children {
            if let p = child as? Paragraph, first {
                append(.list, line: p.range?.lowerBound.line ?? 1, runs: [Run(prefix)] + Self.inline(p), level: depth, chunk: true)
            } else { visit(child, depth: depth + 1, quote: quote) }
            first = false
        }
        if first { append(.list, line: item.range?.lowerBound.line ?? 1, runs: [Run(prefix)], level: depth) }
    }
    static func inline(_ node: any Markup, style: TextStyle = [], link: String? = nil) -> [Run] {
        var style = style; var link = link
        switch node {
        case let text as Markdown.Text: return [Run(text.string, style: style, link: link)]
        case let code as InlineCode: return [Run(code.code, style: style.union(.code), link: link)]
        case is SoftBreak: return [Run(" ", style: style, link: link)]
        case is LineBreak: return [Run("\n", style: style, link: link)]
        case let html as InlineHTML: return [Run(html.rawHTML, style: style, link: link)]
        case is Strong: style.insert(.bold)
        case is Emphasis: style.insert(.italic)
        case is Strikethrough: style.insert(.strike)
        case let l as Link: link = l.destination
        case let i as Markdown.Image: link = i.source
        default: break
        }
        return node.children.flatMap { Self.inline($0, style: style, link: link) }
    }
}
