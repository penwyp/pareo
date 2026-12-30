import AppKit

func document(_ url: URL) throws -> String {
  guard url.isFileURL,
    try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile
      == true
  else { throw CocoaError(.fileReadUnsupportedScheme) }
  let data = try Data(contentsOf: url, options: .mappedIfSafe)
  if data.starts(with: [255, 254]) || data.starts(with: [254, 255]),
    let s = String(data: data, encoding: .utf16)
  {
    return s
  }
  if data.prefix(8192).contains(0) { throw CocoaError(.fileReadCorruptFile) }
  if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
  let gb = String.Encoding(
    rawValue: CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
  return String(data: data, encoding: gb) ?? String(decoding: data, as: UTF8.self)
}

struct Span {
  var text: String
  var bold = false, italic = false, code = false, strike = false
  var link: String?
}
typealias Rich = [Span]
struct Block {
  enum Kind { case prose, heading, quote, rule, code, image, table, diagram }
  var kind: Kind
  var text: String
  var spans: Rich = []
  var level = 0
  var info = ""
  var line = 0
  var cells: [[Rich]] = []
  var slug = ""
}
struct Manuscript {
  let url: URL
  var blocks: [Block]
  var outline: [Int]
  var figures: [Int]
}

// 一次遍历生成轻量文本片段。字体、段落与单元格的实际尺寸由视口决定。
final class Markdown {
  private static let registered: Void = cmark_gfm_core_extensions_ensure_registered()
  private var blocks = [Block](), outline = [Int](), figures = [Int]()
  private var ids = [String: Int]()
  private var lines = [Substring]()
  private var prefix = ""
  static func read(_ url: URL, _ raw: String) -> Manuscript {
    let reader = Markdown()
    reader.parse(url, raw)
    if reader.blocks.isEmpty {
      reader.blocks.append(Block(kind: .prose, text: raw.isEmpty ? "空文档" : raw))
    }
    return Manuscript(
      url: url, blocks: reader.blocks, outline: reader.outline, figures: reader.figures)
  }
  private func parse(_ url: URL, _ raw: String) {
    let ext = url.pathExtension.lowercased()
    let standalone = ["mmd", "mermaid"].contains(ext)
    let markdown = ["md", "markdown", "mdown", "mdx", "rmd", "qmd", "mkdn", "mkd"].contains(ext)
    let fenced = raw.range(of: "mermaid", options: .caseInsensitive) != nil
    if !markdown
      && (!fenced
        || raw.range(of: #"(?im)^ {0,3}(`{3,}|~{3,})\s*mermaid\b"#, options: .regularExpression)
          == nil)
    {
      if standalone {
        figures.append(0)
        blocks.append(
          Block(kind: .diagram, text: raw.trimmingCharacters(in: .whitespacesAndNewlines), line: 1))
      } else {
        code(raw, ext)
      }
      return
    }
    var source = raw
    if fenced {
      source = raw.replacingOccurrences(
        of: #"(?m)^( {0,3}(?:`{3,}|~{3,}))(?=\s*!\[)"#, with: "$1\n", options: .regularExpression)
      lines = source.split(separator: "\n", omittingEmptySubsequences: false)
      if raw.contains("\r") {
        lines = source.replacingOccurrences(of: "\r\n", with: "\n").split(
          separator: "\n", omittingEmptySubsequences: false)
      }
    }
    _ = Self.registered
    guard let parser = cmark_parser_new(0) else { return }
    defer { cmark_parser_free(parser) }
    for n in ["table", "strikethrough"] {
      if let ext = cmark_find_syntax_extension(n) {
        cmark_parser_attach_syntax_extension(parser, ext)
      }
    }
    source.withCString { cmark_parser_feed(parser, $0, source.utf8.count) }
    guard let root = cmark_parser_finish(parser) else { return }
    defer { cmark_node_free(root) }
    visit(root, 0, false)
  }
  private func type(_ n: OpaquePointer) -> String { String(cString: cmark_node_get_type_string(n)) }
  private func literal(_ n: OpaquePointer) -> String {
    cmark_node_get_literal(n).map { String(cString: $0) } ?? ""
  }
  private func children(_ n: OpaquePointer, _ body: (OpaquePointer) -> Void) {
    var next = cmark_node_first_child(n)
    while let child = next {
      body(child)
      next = cmark_node_next(child)
    }
  }
  private func inline(_ n: OpaquePointer, _ style: Span = Span(text: "")) -> Rich {
    var result = Rich()
    children(n) { c in
      var s = style
      switch type(c) {
      case "strong": s.bold = true
      case "emph": s.italic = true
      case "strikethrough": s.strike = true
      case "link", "image": s.link = cmark_node_get_url(c).map { String(cString: $0) }
      case "softbreak": s.text = " "
      case "linebreak": s.text = "\n"
      case "code":
        s.code = true
        s.text = literal(c)
      case "html_inline":
        let tag = literal(c)
        s.text = ["<br>", "<br/>", "<br />"].contains(tag.lowercased()) ? "\n" : tag
      default: s.text = literal(c)
      }
      if !s.text.isEmpty {
        result.append(s)
      } else if cmark_node_first_child(c) != nil {
        result += inline(c, s)
      }
    }
    return result
  }
  private func code(_ text: String, _ info: String) {
    // 大代码分块，避免一次创建几万行的 TextKit 布局。
    if text.utf8.count < 24000 {
      blocks.append(Block(kind: .code, text: text, info: info))
      return
    }
    var part = ""
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
      if !part.isEmpty { part += "\n" }
      part += line
      if part.utf8.count > 16000 {
        blocks.append(Block(kind: .code, text: part, info: info))
        part = ""
      }
    }
    if !part.isEmpty { blocks.append(Block(kind: .code, text: part, info: info)) }
  }
  private func visit(_ node: OpaquePointer, _ depth: Int, _ quote: Bool) {
    let kind = type(node)
    switch kind {
    case "heading", "paragraph":
      if let first = cmark_node_first_child(node), type(first) == "image",
        cmark_node_next(first) == nil, let path = cmark_node_get_url(first)
      {
        blocks.append(
          Block(kind: .image, text: inline(first).map(\.text).joined(), info: String(cString: path))
        )
        prefix = ""
        return
      }
      var spans = inline(node)
      if !prefix.isEmpty {
        spans.insert(Span(text: prefix, bold: true), at: 0)
        prefix = ""
      }
      let title = spans.map(\.text).joined()
      if kind == "heading" {
        let slug = Self.slug(title)
        let ordinal = ids[slug, default: 0]
        ids[slug] = ordinal + 1
        outline.append(blocks.count)
        blocks.append(
          Block(
            kind: .heading, text: title, spans: spans,
            level: Int(cmark_node_get_heading_level(node)),
            slug: ordinal == 0 ? slug : "\(slug)-\(ordinal)"))
      } else {
        blocks.append(Block(kind: quote ? .quote : .prose, text: title, spans: spans, level: depth))
      }
    case "list":
      var number = cmark_node_get_list_start(node)
      children(node) { item in
        prefix = cmark_node_get_list_type(node) == 2 ? "\(number).  " : "•  "
        visit(item, min(depth + 1, 12), quote)
        prefix = ""
        number += 1
      }
    case "code_block":
      let language =
        cmark_node_get_fence_info(node).map { String(cString: $0) }?.split(whereSeparator: {
          $0.isWhitespace
        }).first.map(String.init) ?? ""
      let start = Int(cmark_node_get_start_line(node))
      let end = Int(cmark_node_get_end_line(node))
      var body = literal(node)
      if body.last == "\n" { body.removeLast() }
      if language.lowercased() == "mermaid", end > start, end <= lines.count,
        lines[end - 1].contains(where: { $0 == "`" || $0 == "~" })
      {
        figures.append(blocks.count)
        blocks.append(
          Block(
            kind: .diagram, text: body.trimmingCharacters(in: .whitespacesAndNewlines), line: start)
        )
      } else {
        code(body, language)
      }
    case "table":
      var rows = [[Rich]]()
      var text = ""
      children(node) { row in
        var values = [Rich]()
        children(row) { cell in
          let spans = inline(cell)
          values.append(spans)
          text += spans.map(\.text).joined() + "\t"
        }
        rows.append(values)
        text += "\n"
      }
      blocks.append(Block(kind: .table, text: text, cells: rows))
    case "thematic_break": blocks.append(Block(kind: .rule, text: ""))
    case "html_block": code(literal(node), "html")
    default: children(node) { visit($0, depth, quote || kind == "block_quote") }
    }
  }
  static func slug(_ title: String) -> String {
    title.lowercased().replacingOccurrences(
      of: #"[^\p{Letter}\p{Number}_\-\s]"#, with: "", options: .regularExpression
    ).split(whereSeparator: { $0.isWhitespace }).joined(separator: "-")
  }
}
