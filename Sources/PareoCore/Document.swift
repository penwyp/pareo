import Foundation
import Markdown
import cmark_gfm
import cmark_gfm_extensions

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
    // Kept until chunking: a GFM soft break renders as a space but advances the source.
    fileprivate var softBreak = false
    fileprivate static func softBreak(style: TextStyle, link: String?) -> Self {
        var run = Run(" ", style: style, link: link)
        run.softBreak = true
        return run
    }
    public init(_ text: String, style: TextStyle = [], link: String? = nil) {
        self.text = text; self.style = style; self.link = link
    }
}
public struct Block: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable { case prose, heading, code, quote, list, table, diagram, image, rule, html, plain }
    public var id: String
    public var kind: Kind
    public var line: Int
    public var endLine: Int
    public var level: Int
    public var info: String
    public var runs: [Run]
    public var rows: [[[Run]]]
    public var continuesPrevious: Bool
    public var text: String {
        if kind == .table { return rows.map { $0.map { $0.map(\.text).joined() }.joined(separator: " | ") }.joined(separator: "\n") }
        return runs.map(\.text).joined()
    }
    public init(id: String, kind: Kind, line: Int, endLine: Int? = nil, level: Int = 0, info: String = "", runs: [Run] = [], rows: [[[Run]]] = [], continuesPrevious: Bool = false) {
        self.id = id; self.kind = kind; self.line = line; self.endLine = endLine ?? line; self.level = level; self.info = info; self.runs = runs; self.rows = rows; self.continuesPrevious = continuesPrevious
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
        return blocks.filter { block in
            if block.kind == .table {
                return block.rows.joined().contains { $0.map(\.text).joined().localizedStandardContains(query) }
            }
            return block.text.localizedStandardContains(query)
        }.map(\.id)
    }
    public func headingID(forFragment fragment: String) -> String? {
        let raw = fragment.hasPrefix("#") ? String(fragment.dropFirst()) : fragment
        let target = Reader.headingSlug(raw.removingPercentEncoding ?? raw)
        guard !target.isEmpty else { return nil }
        // A literal heading such as "Title-1" also occupies its generated slug.
        var suffixes: [String: Int] = [:]
        for heading in headings {
            let base = Reader.headingSlug(heading.text)
            var suffix = suffixes[base, default: 0]
            var slug = base
            while suffixes[slug] != nil {
                suffix += 1
                slug = "\(base)-\(suffix)"
            }
            if slug == target { return heading.id }
            suffixes[base] = suffix
            suffixes[slug] = 0
        }
        return nil
    }
    public func restoreAnchor(_ id: String?, line: Int?) -> String? {
        if let id, blocks.contains(where: { $0.id == id }) { return id }
        guard let line else { return blocks.first?.id }
        func distance(_ block: Block) -> Int { max(0, block.line - line, line - block.endLine) }
        return blocks.min { distance($0) < distance($1) }?.id
    }
}

public enum Reader {
    private static let markdownExtensions: Set<String> = ["md","markdown","mdown","mkd","mkdn","mdx","qmd","rmd"]
    public static func headingSlug(_ text: String) -> String {
        text.lowercased().precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: #"[^\p{Letter}\p{Number}_\-\s]"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: "-")
    }
    public static func resolveLink(_ destination: String, relativeTo documentURL: URL?) -> URL? {
        guard !destination.isEmpty else { return nil }
        // Preserve valid escapes and IPv6 hosts, including in links with unencoded CJK or spaces.
        let allowed = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "#%[]"))
        let link = destination.contains("%")
            ? destination.replacingOccurrences(of: #"%(?![0-9a-fA-F]{2})"#, with: "%25", options: .regularExpression)
            : destination
        guard let encoded = link.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: encoded, relativeTo: documentURL)?.absoluteURL,
              let scheme = url.scheme?.lowercased(), ["http", "https", "file"].contains(scheme) else { return nil }
        return url
    }
    public static func kind(for url: URL?) -> DocumentKind {
        guard let url else { return .markdown }
        let ext = url.pathExtension.lowercased()
        if ["mmd","mermaid"].contains(ext) { return .diagram }
        if markdownExtensions.contains(ext) || ["readme","changelog","license"].contains(url.lastPathComponent.lowercased()) { return .markdown }
        return .plain
    }
    public static func decode(_ data: Data) throws -> String {
        try SourceEncoding.decode(data).text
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
            if text.utf8.count >= 256 * 1024, let direct = directMarkdown(text) {
                builder = direct
            } else {
                builder.markdown = text[...]
                let root = Document(parsing: text)
                for child in root.children { builder.visit(child) }
            }
        case .plain: builder.append(.plain, line: 1, runs: [Run(text)], chunk: true)
        case .diagram: builder.append(.diagram, line: 1, runs: [Run(text)], info: "mermaid")
        }
        return ReadingDocument(url: url, kind: kind, byteCount: byteCount ?? text.utf8.count, blocks: builder.blocks)
    }
    // Both paths use the same pinned GFM parser, options and Builder. The
    // direct path avoids copying hundreds of thousands of cmark nodes into
    // the Swift Markdown tree before extracting identical reading blocks.
    static func markdownBlocks(_ text: String, direct: Bool) -> [Block]? {
        if direct { return directMarkdown(text)?.blocks }
        var b=Builder()
        b.markdown = text[...]
        for child in Document(parsing:text).children { b.visit(child) }
        return b.blocks
    }
    private static func directMarkdown(_ text: String) -> Builder? {
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser=cmark_parser_new(CMARK_OPT_TABLE_SPANS | CMARK_OPT_SMART | CMARK_OPT_SOURCEPOS) else { return nil }
        defer { cmark_parser_free(parser) }
        for name in ["table","strikethrough","tasklist"] {
            guard let ext=cmark_find_syntax_extension(name) else { return nil }
            cmark_parser_attach_syntax_extension(parser,ext)
        }
        cmark_parser_feed(parser,text,text.utf8.count)
        guard let document=cmark_parser_finish(parser) else { return nil }
        defer { cmark_node_free(document) }
        var builder=Builder()
        builder.markdown = text[...]
        var child=cmark_node_first_child(document)
        while let node=child {
            guard builder.visitCmark(node) else { return nil }
            child=cmark_node_next(node)
        }
        return builder
    }
    public static func localImage(_ path: String, relativeTo document: URL?) -> URL? {
        guard let document, document.isFileURL, !path.isEmpty,
              !path.hasPrefix("/"), !path.hasPrefix("\\"),
              URLComponents(string: path)?.scheme == nil,
              !path.hasPrefix("//") else { return nil }
        let base = document.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let candidate = base.appendingPathComponent(path.removingPercentEncoding ?? path).resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path.hasPrefix(base.path == "/" ? "/" : base.path + "/"),
              ["png","jpg","jpeg","gif","webp","tif","tiff","heic","bmp"].contains(candidate.pathExtension.lowercased()) else { return nil }
        return candidate
    }
}
private struct Builder {
    var blocks: [Block] = []
    var occurrences: [UInt64: Int] = [:]
    var markdown: Substring = ""
    private var sourceLine = 1

    // Rows arrive in document order. Advance only to this row, without splitting
    // the rest of the document or rescanning earlier tables.
    mutating func tableRow(_ cells: [[Run]], at start: SourceLocation?) -> [[Run]] {
        guard !cells.isEmpty, cells.count < 256, let start else { return cells }
        while sourceLine < start.line {
            guard let end = markdown.utf8.firstIndex(where: { $0 == 10 || $0 == 13 }) else { return cells }
            markdown = markdown[markdown.index(after: end)...] // CRLF is one Character.
            sourceLine += 1
        }
        var bytes = markdown.utf8.dropFirst(start.column - 1).prefix { $0 != 10 && $0 != 13 }
        while bytes.last == 32 || bytes.last == 9 { bytes = bytes.dropLast() }
        if bytes.first == 124 { bytes = bytes.dropFirst() }

        var count = 1, slashes = 0, keep = cells.count
        var fixes: [String.Index] = []
        for i in bytes.indices {
            let byte = bytes[i]
            if byte == 92 { slashes += 1; continue }
            if byte == 124 && slashes.isMultiple(of: 2) {
                // cmark otherwise treats even a doubled backslash as escaping the pipe.
                if slashes > 0 { fixes.append(i); keep = min(keep, count - 1) }
                if bytes.index(after: i) != bytes.endIndex { count += 1 }
                if count > 256 { return cells }
            }
            slashes = 0
        }
        guard count > cells.count else { return cells }
        var raw = "|"
        var cursor = bytes.startIndex
        for i in fixes {
            raw += String(decoding: bytes[cursor..<i], as: UTF8.self) + " "
            cursor = i
        }
        raw += String(decoding: bytes[cursor...], as: UTF8.self)
        let head = String(repeating: "|x", count: count) + "|\n" + String(repeating: "|---", count: count) + "|\n"
        guard let table = Document(parsing: head + raw).child(at: 0) as? Table,
              let wider = table.body.child(at: 0) as? Table.Row, wider.childCount == count else { return cells }
        return Array(cells.prefix(keep)) + wider.cells.dropFirst(keep).map { Self.inline($0) }
    }
    private static func lineBreaks(_ text: String) -> Int {
        if text.utf8.contains(13) {
            return text.reduce(0) { $0 + ($1 == "\n" || $1 == "\r" || $1 == "\r\n" ? 1 : 0) }
        }
        return text.utf8.reduce(0) { $0 + ($1 == 10 ? 1 : 0) }
    }

    mutating func append(_ kind: Block.Kind, line: Int, endLine: Int? = nil, runs: [Run] = [], level: Int = 0, info: String = "", rows: [[[Run]]] = [], chunk: Bool = false, continuesPrevious: Bool = false) {
        if chunk {
            // UTF-8 byte count is an upper bound on grapheme count.
            if runs.reduce(0, { $0 + $1.text.utf8.count }) <= 12_000 {
                let nonempty = runs.compactMap { run -> Run? in
                    guard !run.text.isEmpty else { return nil }
                    return run.softBreak ? Run(run.text, style: run.style, link: run.link) : run
                }
                if !nonempty.isEmpty {
                    append(kind, line: line, endLine: endLine, runs: nonempty, level: level, info: info)
                }
                return
            }
            let start = blocks.count
            var current: [Run] = [], length = 0, row = line, cursor = line
            // Fenced code's first rendered character follows the opening fence.
            if kind == .code, let endLine, let literal = runs.first?.text,
               endLine - line + 1 > Self.lineBreaks(literal) { cursor += 1 }
            for run in runs {
                var rest = run.text[...]
                while !rest.isEmpty {
                    let remaining = 12_000 - length
                    let part = rest.prefix(remaining)
                    let value = String(part)
                    current.append(Run(value, style: run.style, link: run.link))
                    rest = rest[part.endIndex...]
                    length += rest.isEmpty ? part.count : remaining
                    if endLine != line {
                        cursor += run.softBreak ? 1 : Self.lineBreaks(value)
                        if let endLine { cursor = min(cursor, endLine) }
                    }
                    if length >= 12_000 {
                        let endsAtBreak = run.softBreak || value.utf8.last == 10 || value.utf8.last == 13
                        let last = max(row, cursor - (endsAtBreak ? 1 : 0))
                        append(kind, line: row, endLine: last, runs: current, level: level, info: info, continuesPrevious: blocks.count > start)
                        row = cursor
                        current = []; length = 0
                    }
                }
            }
            if !current.isEmpty {
                append(kind, line: row, endLine: endLine ?? cursor, runs: current, level: level, info: info, continuesPrevious: blocks.count > start)
            }
            // The closing fence or a source-only suffix can be outside the rendered runs.
            if let endLine, blocks.count > start { blocks[blocks.count - 1].endLine = endLine }
            return
        }
        let endLine = endLine ?? (line + runs.reduce(0) { $0 + Self.lineBreaks($1.text) })
        // Stable content-derived anchor plus occurrence, independent of line shifts.
        var hash: UInt64 = 14695981039346656037
        func add(_ string: String) { for b in string.utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 } }
        add(kind.rawValue); add(info); for run in runs { add(run.text) }
        for row in rows { for cell in row { for run in cell { add(run.text) }; add("|") }; add("\n") }
        let n = occurrences[hash, default: 0]; occurrences[hash] = n + 1
        blocks.append(Block(id: "\(hash)-\(n)", kind: kind, line: line, endLine: endLine, level: level, info: info, runs: runs, rows: rows, continuesPrevious: continuesPrevious))
    }
    mutating func visit(_ node: any Markup, depth: Int = 0, quote: Bool = false) {
        let line = node.range?.lowerBound.line ?? 1
        let endLine = node.range?.upperBound.line ?? line
        if depth > 64 { append(.plain, line: line, endLine: endLine, runs: [Run(node.format())], chunk: true); return }
        switch node {
        case let heading as Heading:
            append(.heading, line: line, endLine: endLine, runs: Self.inline(heading), level: heading.level)
        case let paragraph as Paragraph:
            if paragraph.childCount == 1, let image = paragraph.child(at: 0) as? Markdown.Image {
                append(.image, line: line, endLine: endLine, runs: Self.inline(image), info: image.source ?? "")
            } else { append(quote ? .quote : .prose, line: line, endLine: endLine, runs: Self.inline(paragraph), level: depth, chunk: true) }
        case let code as CodeBlock:
            let language = code.language?.lowercased() ?? ""
            append(language == "mermaid" ? .diagram : .code, line: line, endLine: endLine, runs: [Run(code.code)], info: language, chunk: language != "mermaid")
        case let table as Table:
            var rows = [Array(table.head.cells.map { Self.inline($0) })]
            for row in table.body.rows {
                let cells = Array(row.cells.map { Self.inline($0) })
                rows.append(tableRow(cells, at: row.range?.lowerBound))
            }
            append(.table, line: line, endLine: endLine, rows: rows)
        case is ThematicBreak: append(.rule, line: line, endLine: endLine)
        case let html as HTMLBlock: append(.html, line: line, endLine: endLine, runs: [Run(html.rawHTML)], chunk: true)
        case let list as OrderedList:
            for (offset,item) in list.children.enumerated() { visitItem(item, marker: "\(list.startIndex + UInt(offset)). ", depth: depth, quote: quote) }
        case let list as UnorderedList:
            for item in list.children { visitItem(item, marker: "• ", depth: depth, quote: quote) }
        case is BlockQuote:
            for child in node.children { visit(child, depth: depth + 1, quote: true) }
        default: append(.plain, line: line, endLine: endLine, runs: [Run(node.format())], chunk: true)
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
                append(.list, line: p.range?.lowerBound.line ?? 1, endLine: p.range?.upperBound.line, runs: [Run(prefix)] + Self.inline(p), level: depth, chunk: true)
            } else { visit(child, depth: depth + 1, quote: quote) }
            first = false
        }
        if first { append(.list, line: item.range?.lowerBound.line ?? 1, endLine: item.range?.upperBound.line, runs: [Run(prefix)], level: depth) }
    }
    static func inline(_ node: any Markup, style: TextStyle = [], link: String? = nil) -> [Run] {
        var style = style; var link = link
        switch node {
        case let text as Markdown.Text: return [Run(text.string, style: style, link: link)]
        case let code as InlineCode: return [Run(code.code, style: style.union(.code), link: link)]
        case is SoftBreak: return [.softBreak(style: style, link: link)]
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

// cmark AST traversal for large documents. Unsupported extension nodes or
// excessive nesting reject the *entire* fast-path result; the original
// Swift Markdown path remains authoritative, including its fallback blocks.
private extension Builder {
    typealias CNode = UnsafeMutablePointer<cmark_node>
    static func literal(_ node:CNode)->String {
        cmark_node_get_literal(node).map{String(cString:$0)} ?? ""
    }
    static func name(_ node:CNode)->String {
        String(cString:cmark_node_get_type_string(node))
    }
    static func url(_ node:CNode)->String? {
        guard let pointer=cmark_node_get_url(node) else{return nil}
        let value=String(cString:pointer)
        return value.isEmpty ? nil:value
    }
    static func lines(_ node: CNode) -> ClosedRange<Int> {
        let first = Int(cmark_node_get_start_line(node)), last = Int(cmark_node_get_end_line(node))
        let startColumn = cmark_node_get_start_column(node), endColumn = cmark_node_get_end_column(node) + 1
        guard first > 0, startColumn > 0, endColumn > 0, (first, startColumn) <= (last, endColumn) else { return 1...1 }
        return first...last
    }
    static func inlineCmark(_ node:CNode)->[Run]? {
        var runs:[Run]=[]
        guard appendInline(node,style:[],link:nil,depth:0,to:&runs,isContainer:true) else{return nil}
        return runs
    }
    static func appendInline(_ node:CNode,style:TextStyle,link:String?,depth:Int,to runs:inout [Run],isContainer:Bool=false)->Bool {
        guard depth<=128 else{return false}
        var style=style,link=link
        if !isContainer {
            switch cmark_node_get_type(node) {
            case CMARK_NODE_TEXT,CMARK_NODE_HTML_INLINE: runs.append(Run(literal(node),style:style,link:link));return true
            case CMARK_NODE_CODE: runs.append(Run(literal(node),style:style.union(.code),link:link));return true
            case CMARK_NODE_SOFTBREAK: runs.append(.softBreak(style: style, link: link)); return true
            case CMARK_NODE_LINEBREAK: runs.append(Run("\n",style:style,link:link));return true
            case CMARK_NODE_STRONG: style.insert(.bold)
            case CMARK_NODE_EMPH: style.insert(.italic)
            case CMARK_NODE_LINK,CMARK_NODE_IMAGE: link=url(node)
            default:
                guard name(node)=="strikethrough" else{return false}
                style.insert(.strike)
            }
        } else if cmark_node_get_type(node)==CMARK_NODE_IMAGE {
            link=url(node)
        }
        var current=cmark_node_first_child(node)
        while let child=current {
            guard appendInline(child,style:style,link:link,depth:depth+1,to:&runs) else{return false}
            current=cmark_node_next(child)
        }
        return true
    }
    mutating func visitCmark(_ node:CNode,depth:Int=0,quote:Bool=false)->Bool {
        guard depth<=64 else{return false}
        let range = Self.lines(node)
        switch cmark_node_get_type(node) {
        case CMARK_NODE_HEADING:
            guard let runs=Self.inlineCmark(node) else{return false}
            append(.heading,line:range.lowerBound,endLine:range.upperBound,runs:runs,level:Int(cmark_node_get_heading_level(node)))
        case CMARK_NODE_PARAGRAPH:
            if let first=cmark_node_first_child(node),cmark_node_next(first)==nil,cmark_node_get_type(first)==CMARK_NODE_IMAGE {
                guard let runs=Self.inlineCmark(first) else{return false}
                append(.image,line:range.lowerBound,endLine:range.upperBound,runs:runs,info:Self.url(first) ?? "")
            } else {
                guard let runs=Self.inlineCmark(node) else{return false}
                append(quote ? .quote:.prose,line:range.lowerBound,endLine:range.upperBound,runs:runs,level:depth,chunk:true)
            }
        case CMARK_NODE_CODE_BLOCK:
            let language=cmark_node_get_fence_info(node).map{String(cString:$0).lowercased()} ?? ""
            append(language=="mermaid" ? .diagram:.code,line:range.lowerBound,endLine:range.upperBound,runs:[Run(Self.literal(node))],info:language,chunk:language != "mermaid")
        case CMARK_NODE_THEMATIC_BREAK: append(.rule,line:range.lowerBound,endLine:range.upperBound)
        case CMARK_NODE_HTML_BLOCK: append(.html,line:range.lowerBound,endLine:range.upperBound,runs:[Run(Self.literal(node))],chunk:true)
        case CMARK_NODE_BLOCK_QUOTE:
            var child=cmark_node_first_child(node)
            while let item=child {
                guard visitCmark(item,depth:depth+1,quote:true) else{return false}
                child=cmark_node_next(item)
            }
        case CMARK_NODE_LIST:
            let ordered=cmark_node_get_list_type(node)==CMARK_ORDERED_LIST
            var offset=Int(cmark_node_get_list_start(node))
            var child=cmark_node_first_child(node)
            while let item=child {
                guard visitCmarkItem(item,marker:ordered ? "\(offset). ":"• ",depth:depth,quote:quote) else{return false}
                offset+=1;child=cmark_node_next(item)
            }
        default:
            guard Self.name(node)=="table" else{return false}
            var rows:[[[Run]]]=[]
            var nextRow=cmark_node_first_child(node)
            while let row=nextRow {
                let type=Self.name(row)
                guard type=="table_header" || type=="table_row" else{return false}
                var cells:[[Run]]=[]
                var nextCell=cmark_node_first_child(row)
                while let cell=nextCell {
                    guard Self.name(cell)=="table_cell",let runs=Self.inlineCmark(cell) else{return false}
                    cells.append(runs);nextCell=cmark_node_next(cell)
                }
                if type == "table_row" {
                    // GFM truncates body rows to the header width in both ASTs.
                    let line = Int(cmark_node_get_start_line(row))
                    let column = Int(cmark_node_get_start_column(row))
                    let endLine = Int(cmark_node_get_end_line(row))
                    let endColumn = Int(cmark_node_get_end_column(row)) + 1
                    guard line > 0, column > 0, endColumn > 0, (line, column) <= (endLine, endColumn) else { return false }
                    cells = tableRow(cells, at: SourceLocation(line: line, column: column, source: nil))
                }
                rows.append(cells);nextRow=cmark_node_next(row)
            }
            guard !rows.isEmpty else{return false}
            append(.table,line:range.lowerBound,endLine:range.upperBound,rows:rows)
        }
        return true
    }
    mutating func visitCmarkItem(_ item:CNode,marker:String,depth:Int,quote:Bool)->Bool {
        var prefix=marker
        let type=Self.name(item)
        if type=="tasklist" {prefix+=cmark_gfm_extensions_get_tasklist_item_checked(item) ? "☑ ":"☐ "}
        else if type != "item" {return false}
        var first=true,child=cmark_node_first_child(item)
        while let node=child {
            if first,cmark_node_get_type(node)==CMARK_NODE_PARAGRAPH {
                guard let runs=Self.inlineCmark(node) else{return false}
                let range = Self.lines(node)
                append(.list,line:range.lowerBound,endLine:range.upperBound,runs:[Run(prefix)]+runs,level:depth,chunk:true)
            } else if !visitCmark(node,depth:depth+1,quote:quote) {return false}
            first=false;child=cmark_node_next(node)
        }
        if first {
            let range = Self.lines(item)
            append(.list, line: range.lowerBound, endLine: range.upperBound, runs: [Run(prefix)], level: depth)
        }
        return true
    }
}
