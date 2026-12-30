import AppKit

final class Plot: Surface {
  var figure: Figure?, scale: CGFloat = 1, origin = CGPoint.zero
  var selected: String?, matches = Set<String>()
  var zoom: ((CGFloat) -> Void)?
  var drag: CGPoint?, moved = false
  override func draw(_ rect: NSRect) {
    guard let fig = figure, let page = fig.pdf.page(at: 1),
      let cg = NSGraphicsContext.current?.cgContext
    else { return }
    let m = fig.meta
    cg.saveGState()
    cg.translateBy(x: origin.x, y: origin.y + ceil(m.h * m.scale) * scale / m.scale)
    cg.scaleBy(x: scale / m.scale, y: -scale / m.scale)
    cg.drawPDFPage(page)
    cg.restoreGState()
    if selected == nil && matches.isEmpty { return }
    cg.saveGState()
    cg.translateBy(x: origin.x, y: origin.y)
    cg.scaleBy(x: scale, y: scale)
    var active = matches
    if let selected {
      for dir in [0, 1] {
        var todo = [selected]
        var seen = Set([selected])
        while let n = todo.popLast() {
          for pair in m.edges where pair.count == 2 && pair[dir] == n {
            if seen.insert(pair[1 - dir]).inserted { todo.append(pair[1 - dir]) }
          }
        }
        active.formUnion(seen)
      }
    }
    for n in m.nodes {
      if active.contains(n.id) {
        let key = selected == n.id || matches.contains(n.id)
        (key ? NSColor.systemOrange : NSColor.systemTeal).setStroke()
        let path = NSBezierPath(roundedRect: n.rect.insetBy(dx: -2, dy: -2), xRadius: 6, yRadius: 6)
        path.lineWidth = key ? 3 : 2
        path.stroke()
      } else {
        NSColor.gray.withAlphaComponent(0.35).setFill()
        n.rect.fill()
      }
    }
    cg.restoreGState()
  }
  func point(_ event: NSEvent) -> CGPoint {
    let pt = convert(event.locationInWindow, from: nil)
    return CGPoint(x: (pt.x - origin.x) / scale, y: (pt.y - origin.y) / scale)
  }
  override func mouseDown(with event: NSEvent) {
    drag = event.locationInWindow
    moved = false
  }
  override func mouseDragged(with event: NSEvent) {
    guard let start = drag, let clip = superview as? NSClipView else { return }
    moved = true
    let end = event.locationInWindow
    clip.scroll(
      to: CGPoint(x: clip.bounds.minX + start.x - end.x, y: clip.bounds.minY + end.y - start.y))
    drag = end
  }
  override func mouseUp(with event: NSEvent) {
    guard !moved, let drag,
      hypot(drag.x - event.locationInWindow.x, drag.y - event.locationInWindow.y) < 3
    else { return }
    let id = figure?.meta.nodes.first { $0.rect.contains(point(event)) }?.id
    selected = id == selected ? nil : id
    needsDisplay = true
  }
  override func magnify(with event: NSEvent) { zoom?(1 + event.magnification) }
  override func scrollWheel(with event: NSEvent) {
    if event.modifierFlags.contains(.command) {
      zoom?(exp(-event.scrollingDeltaY * 0.01))
      return
    }
    super.scrollWheel(with: event)
  }
  func find(_ needle: String) {
    matches = Set(
      figure?.meta.nodes.filter {
        !needle.isEmpty && $0.label.localizedCaseInsensitiveContains(needle)
      }.map(\.id) ?? [])
    if let first = figure?.meta.nodes.first(where: { matches.contains($0.id) }) {
      let r = first.rect
      scrollToVisible(
        CGRect(
          x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale,
          height: r.height * scale
        ).insetBy(dx: -8, dy: -8))
    }
    needsDisplay = true
  }
}
final class GraphCard: Surface {
  let bar = Surface(), title = label("Mermaid", 12, .medium), plot = Plot(),
    scroll = NSScrollView(), source = Text(frame: .zero)
  var block: Block, index: Int
  var style: Style, manual: CGFloat?, fit = false, showSource = false
  var figure: Figure?, error: String?
  var change: (() -> Void)?, redraw: (() -> Void)?, detach: ((Bool) -> Void)?
  var actions = [NSButton]()
  var expanded = false, pinned = false, original = false
  var desiredHeight: CGFloat = 200
  init(_ block: Block, _ index: Int, _ style: Style) {
    self.block = block
    self.index = index
    self.style = style
    original = style.layout == "original"
    super.init(frame: .zero)
    fill(style.bg, radius: 10, line: style.line)
    bar.fill(style.soft)
    addSubview(bar)
    bar.addSubview(title)
    title.textColor = style.accent
    addSubview(scroll)
    scroll.hasVerticalScroller = true
    scroll.hasHorizontalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.backgroundColor = style.graph == "ink" ? NSColor(hex: 0x172328) : .white
    scroll.documentView = plot
    plot.zoom = { [weak self] in self?.zoom($0) }
    for (i, item) in [
      ("arrow.triangle.branch", "自动布局 / 原向"), ("minus", "缩小"),
      ("arrow.left.and.right", "适宽 / 阅读比例"), ("plus", "放大"),
      ("chevron.left.forwardslash.chevron.right", "源码 / 重试"), ("doc.on.doc", "复制源码"),
      ("pin", "固定对照"), ("arrow.up.left.and.arrow.down.right", "全屏 / 返回"),
    ].enumerated() {
      let b = button(item.0, item.1, self, #selector(action(_:)))
      b.tag = i
      b.contentTintColor = style.muted
      bar.addSubview(b)
      actions.append(b)
    }
    actions[2].image = nil
    actions[2].font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
  }
  required init?(coder: NSCoder) { fatalError() }
  @objc func action(_ sender: NSButton) {
    switch sender.tag {
    case 0:
      original.toggle()
      manual = nil
      fit = false
      redraw?()
    case 1: zoom(1 / 1.2)
    case 2:
      fit.toggle()
      manual = nil
      change?()
    case 3: zoom(1.2)
    case 4:
      if error != nil {
        showSource = false
        redraw?()
      } else {
        showSource.toggle()
        change?()
      }
    case 5:
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(block.text, forType: .string)
    case 6: detach?(false)
    case 7: detach?(true)
    default: break
    }
  }
  func zoom(_ factor: CGFloat) {
    fit = false
    manual = min(5, max(0.05, plot.scale * factor))
    change?()
  }
  func apply(_ value: Figure?, _ reason: String? = nil) {
    figure = value
    plot.figure = value
    error = reason
    if reason != nil { showSource = true }
    plot.needsDisplay = true
  }
  func arrange(_ width: CGFloat, fixed: CGFloat? = nil) {
    let available = max(40, width - 34)
    let m = figure?.meta
    let natural = min(1, available / max(1, m?.w ?? 1))
    let scale = manual ?? (fit ? natural : max(0.875, natural))
    let h = (m?.h ?? 125) * scale + 34
    let height = fixed ?? (showSource ? 340 : max(145, ceil(h) + 41))
    desiredHeight = height
    frame.size = CGSize(width: width, height: height)
    bar.frame = CGRect(x: 1, y: 1, width: width - 2, height: 40)
    var x = width - 7
    for b in actions.reversed() {
      let w: CGFloat = b.tag == 2 ? 48 : min(32, max(23, (width - 120) / 7))
      x -= w
      b.frame = CGRect(x: x, y: 5, width: w, height: 30)
      b.contentTintColor =
        (b.tag == 4 && showSource) || (b.tag == 6 && pinned) || (b.tag == 7 && expanded)
          || (b.tag == 0 && original) ? style.accent : style.muted
    }
    title.frame = CGRect(x: 14, y: 11, width: max(0, x - 16), height: 18)
    title.stringValue =
      error != nil
      ? "第 \(block.line) 行 · 已保留源码"
      : m.map { "\($0.kind.replacingOccurrences(of:"-v2",with:""))   \($0.tag)" } ?? "Mermaid · 排版中"
    title.toolTip = title.stringValue
    actions[2].title = m == nil ? "适宽" : "\(Int((scale*100).rounded()))%"
    scroll.frame = CGRect(x: 1, y: 41, width: width - 2, height: max(1, height - 42))
    if showSource {
      if scroll.documentView !== source { scroll.documentView = source }
      scroll.backgroundColor = style.soft
      let text = style.rich(
        [Span(text: (error.map { $0 + "\n\n" } ?? "") + block.text, code: true)], size: style.font)
      source.textContainerInset = CGSize(width: 12, height: 10)
      source.set(text, max(60, width - 4), style)
    } else {
      if scroll.documentView !== plot { scroll.documentView = plot }
      scroll.backgroundColor = style.graph == "ink" ? NSColor(hex: 0x172328) : .white
      let w = (m?.w ?? 1) * scale
      plot.scale = scale
      plot.frame.size = CGSize(
        width: max(width - 2, ceil(w) + 32), height: max(scroll.frame.height, ceil(h)))
      plot.origin = CGPoint(
        x: floor((plot.frame.width - w) / 2), y: max(16, floor((plot.frame.height - h) / 2) + 16))
      plot.needsDisplay = true
    }
  }
}
