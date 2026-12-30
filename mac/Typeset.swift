import AppKit

extension NSColor {
  convenience init(hex: Int) {
    self.init(
      srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
      blue: CGFloat(hex & 255) / 255, alpha: 1)
  }
}
struct Style {
  var skin = "auto", palette = "auto", layout = "read", measure = 1000, font: CGFloat = 16
  var dark = false
  var ink: Bool { skin == "dark" || skin == "ink" || (skin == "auto" && dark) }
  var paper: Bool { skin == "paper" }
  var bg: NSColor { NSColor(hex: ink ? 0x181d21 : paper ? 0xfaf6eb : 0xffffff) }
  var soft: NSColor { NSColor(hex: ink ? 0x232b30 : paper ? 0xf2ecde : 0xf4f7f8) }
  var line: NSColor { NSColor(hex: ink ? 0x3d474c : paper ? 0xded7c9 : 0xdde4e6) }
  var fg: NSColor { NSColor(hex: ink ? 0xe3e8eb : paper ? 0x3f362e : 0x202931) }
  var accent: NSColor { NSColor(hex: ink ? 0x7ddbc7 : paper ? 0x955523 : 0x007365) }
  var muted: NSColor { NSColor(hex: ink ? 0xa2afb6 : 0x63717a) }
  var graph: String { palette == "auto" ? (ink ? "ink" : "jade") : palette }
  func width(_ available: CGFloat) -> CGFloat {
    let inset = max(16, min(52, floor(available * 0.045)))
    return max(100, min(CGFloat(measure), available - inset * 2))
  }
  func rich(_ spans: Rich, size: CGFloat, weight: NSFont.Weight = .regular, spacing: CGFloat = 4)
    -> NSAttributedString
  {
    let text = NSMutableAttributedString()
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = spacing
    paragraph.lineBreakMode = .byWordWrapping
    for s in spans {
      let w: NSFont.Weight = s.bold ? .semibold : weight
      let face =
        s.code
        ? NSFont.monospacedSystemFont(ofSize: size * 0.90, weight: w)
        : NSFont.systemFont(ofSize: size, weight: w)
      var attrs: [NSAttributedString.Key: Any] = [
        .paragraphStyle: paragraph, .font: face, .foregroundColor: s.link == nil ? fg : accent,
      ]
      if s.code { attrs[.backgroundColor] = soft }
      if s.italic { attrs[.obliqueness] = 0.14 }
      if s.strike { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
      if let link = s.link { attrs[.link] = link }
      text.append(NSAttributedString(string: s.text, attributes: attrs))
    }
    return text
  }
  func formatted(_ b: Block) -> NSAttributedString {
    switch b.kind {
    case .heading:
      let ratio: [CGFloat] = [1, 1.95, 1.46, 1.2, 1.08, 1, 1]
      return rich(
        b.spans, size: font * ratio[min(b.level, 6)], weight: b.level == 1 ? .bold : .semibold,
        spacing: 3)
    case .code:
      let value = NSMutableAttributedString(
        attributedString: rich([Span(text: b.text, code: true)], size: font, spacing: 3))
      if b.text.utf8.count < 24000 && !b.info.isEmpty {
        let range = NSRange(location: 0, length: value.length)
        for (re, color) in Self.syntax {
          for hit in re.matches(in: b.text, range: range) {
            value.addAttribute(
              .foregroundColor,
              value: color == 0
                ? accent : color == 1 ? NSColor(hex: ink ? 0xf3b187 : 0x98451e) : muted,
              range: hit.range)
          }
        }
      }
      return value
    default:
      return rich(
        b.spans.isEmpty ? [Span(text: b.text)] : b.spans, size: font, spacing: font * 0.36)
    }
  }
  static let syntax: [(NSRegularExpression, Int)] = [
    (
      #"(?i)\b(create|from|select|not|null|table|if|where|update|key|primary|default|return|var|let|func|struct|class|import|const|true|false|else|for|int|bool|in|def|async|await|type|package|switch|case|break)\b"#,
      0
    ),
    (#""[^"\n]*"|'[^'\n]*'"#, 1),
    (#"(?m)^\s*(?://|#|--).*"#, 2),
  ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
}
@MainActor func button(_ symbol: String, _ title: String, _ target: AnyObject, _ action: Selector)
  -> NSButton
{
  let b = NSButton(
    image: NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(),
    target: target, action: action)
  b.isBordered = false
  b.imageScaling = .scaleNone
  b.toolTip = title
  b.setAccessibilityLabel(title)
  b.frame.size = NSSize(width: 30, height: 30)
  return b
}
@MainActor func label(_ value: String, _ size: CGFloat, _ weight: NSFont.Weight = .regular)
  -> NSTextField
{
  let l = NSTextField(labelWithString: value)
  l.font = NSFont.systemFont(ofSize: size, weight: weight)
  l.lineBreakMode = .byTruncatingTail
  l.maximumNumberOfLines = 1
  return l
}
class Surface: NSView {
  override var isFlipped: Bool { true }
  func fill(_ color: NSColor, radius: CGFloat = 0, line: NSColor? = nil) {
    wantsLayer = true
    layer?.backgroundColor = color.cgColor
    layer?.cornerRadius = radius
    layer?.borderWidth = line == nil ? 0 : 1
    layer?.borderColor = line?.cgColor
  }
}
final class Selection: NSTextView, NSTextViewDelegate {
  var openLink: ((String) -> Void)?
  override func scrollWheel(with event: NSEvent) { superview?.scrollWheel(with: event) }
  @discardableResult
  func set(
    _ value: NSAttributedString, _ width: CGFloat, _ style: Style, _ open: ((String) -> Void)? = nil
  ) -> CGFloat {
    isEditable = false
    isSelectable = true
    drawsBackground = false
    isRichText = true
    isVerticallyResizable = true
    isHorizontallyResizable = false
    textContainerInset = .zero
    textContainer?.lineFragmentPadding = 0
    textContainer?.widthTracksTextView = true
    delegate = self
    openLink = open
    linkTextAttributes = [
      .foregroundColor: style.accent, .underlineStyle: NSUnderlineStyle.single.rawValue,
    ]
    frame.size = CGSize(width: max(1, width), height: 1)
    textStorage?.setAttributedString(value)
    if let lm = layoutManager, let tc = textContainer {
      lm.ensureLayout(for: tc)
      frame.size.height = ceil(lm.usedRect(for: tc).height) + 2
    }
    return frame.height
  }
  func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
    if let url = link as? URL {
      openLink?(url.relativeString)
    } else if let s = link as? String {
      openLink?(s)
    }
    return true
  }
}
// 正常阅读只绘制可见行。开始框选、点击链接或查找时才建立完整的 TextKit 选择视图。
final class Text: NSView {
  override var isFlipped: Bool { true }
  var value = NSAttributedString()
  var style = Style()
  var link: ((String) -> Void)?
  var editor: Selection?
  var string: String { value.string }
  var textContainerInset = CGSize.zero
  @discardableResult func set(
    _ value: NSAttributedString, _ width: CGFloat, _ style: Style, _ open: ((String) -> Void)? = nil
  ) -> CGFloat {
    self.value = value
    self.style = style
    link = open
    editor?.removeFromSuperview()
    editor = nil
    let room = max(1, width - 2 * textContainerInset.width)
    let size = value.boundingRect(
      with: CGSize(width: room, height: 1_000_000),
      options: [.usesLineFragmentOrigin, .usesFontLeading])
    frame.size = CGSize(
      width: width, height: max(2, ceil(size.height) + 2 + 2 * textContainerInset.height))
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityValue(value.string)
    needsDisplay = true
    return frame.height
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
  override func draw(_ rect: NSRect) {
    if editor == nil {
      value.draw(
        with: bounds.insetBy(dx: textContainerInset.width, dy: textContainerInset.height),
        options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
  }
  func select() -> Selection {
    if let editor { return editor }
    let field = Selection(frame: .zero)
    field.set(value, bounds.width - 2 * textContainerInset.width, style, link)
    field.frame.origin = CGPoint(x: textContainerInset.width, y: textContainerInset.height)
    addSubview(field)
    editor = field
    needsDisplay = true
    return field
  }
  override func mouseDown(with event: NSEvent) {
    let field = select()
    window?.makeFirstResponder(field)
    field.mouseDown(with: event)
  }
}
final class Passage: Surface {
  let body = Text(frame: .zero)
  @objc func copyBody() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(body.string, forType: .string)
  }
  func setup(_ b: Block, _ width: CGFloat, _ style: Style, _ open: @escaping (String) -> Void) {
    let code = b.kind == .code
    let quote = b.kind == .quote
    let x: CGFloat =
      code || quote ? 16 : CGFloat(b.level > 1 && b.kind == .prose ? b.level - 1 : 0) * 16
    let y: CGFloat = code ? 42 : quote ? 11 : 0
    let height = body.set(style.formatted(b), width - x - (code || quote ? 16 : 0), style, open)
    body.frame.origin = CGPoint(x: x, y: y)
    addSubview(body)
    frame.size = CGSize(width: width, height: height + y + (code || quote ? 14 : 0))
    if code || quote { fill(style.soft, radius: 9, line: style.line) }
    if code {
      let lang = label(b.info.isEmpty ? "文本" : b.info, 12, .medium)
      lang.textColor = style.muted
      lang.frame = CGRect(x: 16, y: 11, width: width - 65, height: 19)
      addSubview(lang)
      let copy = button("doc.on.doc", "复制代码", self, #selector(copyBody))
      copy.frame.origin = CGPoint(x: width - 38, y: 5)
      addSubview(copy)
    }
    if quote {
      let mark = Surface(frame: NSRect(x: 0, y: 0, width: 4, height: frame.height))
      mark.fill(style.accent)
      addSubview(mark)
    }
  }
}
final class Grid: Surface, NSTableViewDelegate, NSTableViewDataSource {
  let table = NSTableView(), scroll = NSScrollView()
  var rows = [[Rich]](), style = Style(), widths = [CGFloat](), heights = [CGFloat]()
  var content = [Int: [NSAttributedString]]()
  var open: ((String) -> Void)?
  func setup(_ b: Block, _ width: CGFloat, _ s: Style, _ link: @escaping (String) -> Void) {
    style = s
    rows = b.cells
    open = link
    let count = max(1, rows.first?.count ?? 1)
    let size = max(12, s.font - 1)
    var weights = [CGFloat](repeating: 0, count: count)
    for row in rows.prefix(32) {
      for (j, cell) in row.prefix(count).enumerated() {
        let length = cell.reduce(0) { $0 + min(200, $1.text.utf8.count) }
        weights[j] = max(weights[j], sqrt(CGFloat(min(144, 14 + length))))
      }
    }
    let sum = max(weights.reduce(0, +), 1)
    let available = width - 2
    let minWidth = min(available / CGFloat(count), size * 7)
    let base = max(minWidth, min(available, size * 5.6))
    widths = weights.map { floor(base + max(0, available - base * CGFloat(count)) * $0 / sum) }
    widths[count - 1] += max(0, available - widths.reduce(0, +))
    table.style = .plain
    table.headerView = nil
    table.intercellSpacing = .zero
    table.columnAutoresizingStyle = .noColumnAutoresizing
    table.backgroundColor = s.bg
    table.gridColor = s.line
    table.gridStyleMask = [.solidHorizontalGridLineMask, .solidVerticalGridLineMask]
    table.selectionHighlightStyle = .none
    table.allowsColumnReordering = false
    table.usesAutomaticRowHeights = false
    for (i, w) in widths.enumerated() {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(String(i)))
      column.minWidth = 1
      column.width = w
      column.resizingMask = []
      table.addTableColumn(column)
    }
    heights = Array(repeating: 0, count: rows.count)
    var height: CGFloat = 0
    for i in rows.indices {
      height += rowHeight(i)
      if height >= 720 { break }
    }
    let horizontal = widths.reduce(0, +) > available + 0.5
    height = min(720, height) + (horizontal ? 14 : 0)
    frame.size = CGSize(width: width, height: height + 2)
    fill(s.bg, radius: 9, line: s.line)
    scroll.frame = bounds.insetBy(dx: 1, dy: 1)
    scroll.drawsBackground = false
    scroll.hasHorizontalScroller = horizontal
    scroll.hasVerticalScroller = height >= 720
    scroll.autohidesScrollers = true
    table.frame.size = CGSize(width: widths.reduce(0, +), height: height)
    table.delegate = self
    table.dataSource = self
    scroll.documentView = table
    addSubview(scroll)
    table.reloadData()
  }
  func values(_ row: Int) -> [NSAttributedString] {
    if let v = content[row] { return v }
    let v = rows[row].map {
      style.rich(
        $0, size: max(12, style.font - 1), weight: row == 0 ? .semibold : .regular, spacing: 3)
    }
    if content.count < 120 { content[row] = v }
    return v
  }
  func rowHeight(_ row: Int) -> CGFloat {
    if heights[row] == 0 {
      var h: CGFloat = 20
      for (j, t) in values(row).prefix(widths.count).enumerated() {
        h = max(
          h,
          ceil(
            t.boundingRect(
              with: CGSize(width: max(1, widths[j] - 26), height: 100000),
              options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height))
      }
      heights[row] = h + 22
    }
    return heights[row]
  }
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
  func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rowHeight(row) }
  func tableView(_ tableView: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
    guard let col, let i = Int(col.identifier.rawValue), i < rows[row].count else { return nil }
    let cell = Surface(frame: CGRect(x: 0, y: 0, width: col.width, height: rowHeight(row)))
    if row == 0 { cell.fill(style.soft) }
    let text = Text(frame: .zero)
    text.set(values(row)[i], col.width - 24, style, open)
    text.frame.origin = CGPoint(x: 12, y: 9)
    cell.addSubview(text)
    if text.frame.height + 16 > heights[row] + 1 {
      heights[row] = text.frame.height + 18
      DispatchQueue.main.async { [weak self] in
        self?.table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
      }
    }
    return cell
  }
}
