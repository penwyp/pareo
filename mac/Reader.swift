import AppKit

final class Reader: Surface {
  let scroll = NSScrollView(), canvas = Surface(), store = DiagramCache()
  var book: Manuscript?
  var style = Style()
  var audit = false
  var open: ((String) -> Void)?, section: ((String, Double) -> Void)?
  private var heights = [CGFloat](), positions = [CGFloat](), tiles = [Int: NSView](),
    cards = [Int: GraphCard]()
  private var jobs = [Int: Task<Void, Never>](), requests = [Int: GraphRequest]()
  private var rendering = false
  private var width: CGFloat = 0
  private var embedded: CGFloat = 0
  private var pin: Int?, full: Int?
  private var ratio: CGFloat = 0.47
  private var divider = Divider()
  private var matches = [Int](), hit = 0, needle = ""
  var didSearch: ((String) -> Void)?
  private var pending: DispatchWorkItem?
  var offset: CGFloat { scroll.contentView.bounds.minY }
  override init(frame: NSRect) {
    super.init(frame: frame)
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.scrollerStyle = .overlay
    scroll.documentView = canvas
    addSubview(scroll)
    scroll.contentView.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
      object: scroll.contentView)
    divider.update = { [weak self] x in
      guard let self else { return }
      self.ratio = min(0.67, max(0.3, 1 - x / self.bounds.width))
      self.resize()
    }
    addSubview(divider)
    divider.isHidden = true
  }
  required init?(coder: NSCoder) { fatalError() }
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    if newSize.width > 1 && newSize.height > 1 { resize() }
  }
  func set(_ next: Manuscript, position: CGFloat = 0, hash: String = "") {
    let same = book?.url.path == next.url.path
    let oldIndex = same ? index(offset) : 0
    let anchor = same ? book?.blocks[safe: oldIndex]?.text : nil
    let delta = same ? offset - (positions[safe: oldIndex] ?? 0) : 0
    var saved = [Int: GraphCard]()
    var previousPin: Int?
    var previousFull: Int?
    if same, let old = book {
      var used = Set<Int>()
      for n in next.figures {
        if let i = old.figures.first(where: {
          !used.contains($0) && old.blocks[$0].text == next.blocks[n].text
        }), let card = cards[i] {
          saved[n] = card
          used.insert(i)
          if i == pin { previousPin = n }
          if i == full { previousFull = n }
        }
      }
    }
    reset()
    book = next
    pin = previousPin
    full = previousFull
    cards = saved
    for (i, card) in saved {
      card.index = i
      card.block = next.blocks[i]
      connect(card, i)
      if card.figure != nil { requests[i] = request(card) }
    }
    let target = anchor.flatMap { str in
      next.blocks.indices.filter { next.blocks[$0].text == str }.min {
        abs($0 - oldIndex) < abs($1 - oldIndex)
      }
    }
    resize(reset: true)
    if !hash.isEmpty {
      jump(hash)
    } else if let target {
      move(positions[target] + delta)
    } else if position > 0 {
      move(position)
    }
  }
  func restyle(_ next: Style) {
    let saved = book
    let pos = offset
    let oldPin = pin
    let oldFull = full
    reset()
    style = next
    book = saved
    pin = oldPin
    full = oldFull
    resize(reset: true)
    move(pos)
  }
  func reset() {
    rendering = true
    pending?.cancel()
    for t in jobs.values { t.cancel() }
    jobs.removeAll()
    requests.removeAll()
    for t in tiles.values { t.removeFromSuperview() }
    for c in cards.values { c.removeFromSuperview() }
    tiles.removeAll()
    cards.removeAll()
    heights = []
    positions = []
    pin = nil
    full = nil
    book = nil
    needle = ""
    matches = []
    scroll.contentView.scroll(to: .zero)
    rendering = false
  }
  func resize(reset: Bool = false) {
    if rendering { return }
    rendering = true
    fill(style.bg)
    divider.fill(style.line)
    let compact = bounds.width < 780
    let side = pin == nil ? 0 : round((compact ? bounds.height : bounds.width) * ratio)
    scroll.frame = bounds
    if pin != nil {
      if compact {
        scroll.frame.size.height -= side
        divider.frame = CGRect(x: 0, y: scroll.frame.height, width: bounds.width, height: 2)
      } else {
        scroll.frame.size.width -= side
        divider.frame = CGRect(x: scroll.frame.width, y: 0, width: 5, height: bounds.height)
      }
    }
    divider.isHidden = pin == nil || full != nil
    let available = scroll.contentSize.width
    let w = style.width(available)
    let anchor = reset ? 0 : index(offset)
    let dy = reset ? 0 : offset - (positions[safe: anchor] ?? 0)
    embedded = available
    if let book, reset || w != width || heights.count != book.blocks.count {
      width = w
      for t in tiles.values { t.removeFromSuperview() }
      tiles.removeAll()
      heights = book.blocks.map(estimate)
      positions = [CGFloat](repeating: 0, count: heights.count)
      geometry()
    } else {
      geometry()
    }
    if let pin, let c = card(pin) {
      c.pinned = true
      if c.superview !== self { addSubview(c) }
      let area =
        compact
        ? CGRect(x: 10, y: scroll.frame.height + 10, width: bounds.width - 20, height: side - 20)
        : CGRect(x: scroll.frame.width + 16, y: 14, width: side - 30, height: bounds.height - 28)
      c.arrange(area.width, fixed: area.height)
      c.frame.origin = area.origin
    }
    if let full, let c = card(full) {
      c.expanded = true
      addSubview(c, positioned: .above, relativeTo: nil)
      c.arrange(bounds.width, fixed: bounds.height)
      c.frame.origin = .zero
    }
    if reset {
      scroll.contentView.scroll(to: .zero)
    } else if anchor > 0 {
      scroll.contentView.scroll(to: CGPoint(x: 0, y: (positions[safe: anchor] ?? 0) + dy))
    }
    rendering = false
    refresh()
    if !audit && !reset {
      pending?.cancel()
      let work = DispatchWorkItem { [weak self] in
        guard let self else { return }
        for (i, c) in self.cards where c.superview != nil { self.run(i) }
      }
      pending = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }
  }
  func estimate(_ b: Block) -> CGFloat {
    switch b.kind {
    case .heading: return b.level == 1 ? 50 : 36
    case .rule: return 1
    case .diagram: return 300
    case .image: return 220
    case .table: return min(720, CGFloat(b.cells.count) * 60)
    case .code:
      return min(25000, 60 + CGFloat(b.text.utf8.reduce(1) { $0 + ($1 == 10 ? 1 : 0) }) * 21)
    default: return max(26, ceil(CGFloat(b.text.utf8.count) * 6 / width) * style.font * 1.75)
    }
  }
  func geometry() {
    guard let book else { return }
    var y: CGFloat = 30
    for i in heights.indices {
      if i > 0 && book.blocks[i].kind == .heading { y += 16 }
      positions[i] = y
      if i == pin { continue }
      y += heights[i] + (book.blocks[i].kind == .prose && book.blocks[i].level > 0 ? 8 : 16)
    }
    canvas.frame.size = CGSize(width: embedded, height: max(scroll.contentSize.height, y + 80))
    let x = floor((embedded - width) / 2)
    for (i, tile) in tiles where i != full && i != pin {
      tile.frame.origin = CGPoint(x: x, y: positions[i])
    }
  }
  func index(_ y: CGFloat) -> Int {
    var lo = 0
    var hi = positions.count
    while lo < hi {
      let m = (lo + hi) / 2
      if positions[m] <= y { lo = m + 1 } else { hi = m }
    }
    return max(0, lo - 1)
  }
  @objc func scrolled() { refresh() }
  func refresh() {
    guard let book, !rendering, !positions.isEmpty, width > 0 else { return }
    rendering = true
    defer { rendering = false }
    for _ in 0..<5 {
      let origin = offset
      let first = index(origin)
      let dy = origin - positions[first]
      let range = index(max(0, origin - 220))...index(origin + scroll.contentSize.height + 140)
      for (i, v) in tiles where !range.contains(i) {
        if v.superview === canvas { v.removeFromSuperview() }
        tiles.removeValue(forKey: i)
      }
      var changed = false
      for i in range where tiles[i] == nil && i != full && i != pin {
        let v = make(i, book.blocks[i])
        tiles[i] = v
        canvas.addSubview(v)
        v.frame.origin = CGPoint(x: floor((embedded - width) / 2), y: positions[i])
        if heights[i] != v.frame.height {
          changed = true
          heights[i] = v.frame.height
        }
      }
      if !changed { break }
      geometry()
      if first > 0 { scroll.contentView.scroll(to: CGPoint(x: 0, y: positions[first] + dy)) }
    }
    for i in [pin, full].compactMap({ $0 }) where jobs[i] == nil { run(i) }
    let top = index(offset + 32)
    let h = book.outline.last { $0 <= top }
    let progress = offset / max(1, canvas.frame.height - scroll.contentSize.height)
    section?(h.map { book.blocks[$0].text } ?? "", progress)
  }
  func make(_ i: Int, _ b: Block) -> NSView {
    let openLink: (String) -> Void = { [weak self] link in self?.open?(link) }
    switch b.kind {
    case .diagram:
      if let c = card(i) {
        c.arrange(width)
        run(i)
        return c
      }
    case .rule:
      let mark = Surface(frame: CGRect(x: 0, y: 0, width: width, height: 1))
      mark.fill(style.line)
      return mark
    case .table:
      let grid = Grid()
      grid.setup(b, width, style, openLink)
      return grid
    case .image:
      if let folder = book?.url.deletingLastPathComponent().resolvingSymlinksInPath(),
        let url = URL(string: b.info, relativeTo: folder)?.absoluteURL.resolvingSymlinksInPath(),
        url.isFileURL,
        url.path.hasPrefix(folder.path + "/"),
        ["png", "jpg", "jpeg", "gif", "webp", "tiff", "heic"].contains(
          url.pathExtension.lowercased()),
        (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
        let img = NSImage(contentsOf: url), img.size.width > 0
      {
        let image = NSImageView(
          frame: CGRect(
            x: 0, y: 0, width: width,
            height: min(2000, ceil(img.size.height * min(1, width / img.size.width)))))
        image.image = img
        image.imageScaling = .scaleProportionallyDown
        return image
      }
    default: break
    }
    let p = Passage()
    p.setup(b, width, style, openLink)
    return p
  }
  func card(_ i: Int) -> GraphCard? {
    if let c = cards[i] { return c }
    guard let block = book?.blocks[safe: i], block.kind == .diagram else { return nil }
    let c = GraphCard(block, i, style)
    connect(c, i)
    cards[i] = c
    return c
  }
  func connect(_ c: GraphCard, _ i: Int) {
    c.change = { [weak self] in self?.update(i) }
    c.redraw = { [weak self] in self?.run(i, force: true) }
    c.detach = { [weak self] fullscreen in self?.toggle(i, fullscreen) }
  }
  func request(_ card: GraphCard) -> GraphRequest {
    let w = (card.expanded || card.pinned) ? card.frame.width : width
    return GraphRequest(
      src: card.block.text, theme: style.graph, layout: card.original ? "original" : "read",
      width: max(160, Int(w - 34) / 32 * 32))
  }
  func run(_ i: Int, force: Bool = false) {
    guard let c = card(i) else { return }
    let key = request(c)
    if !force && requests[i] == key { return }
    requests[i] = key
    jobs[i]?.cancel()
    jobs[i] = Task { [weak self, weak c, store] in
      do {
        let value = try await store.figure(key)
        guard !Task.isCancelled, let self, let c else { return }
        c.apply(value)
        self.update(i)
        c.plot.find(self.needle)
      } catch {
        if !Task.isCancelled {
          c?.apply(nil, error.localizedDescription)
          self?.update(i)
        }
      }
      if !Task.isCancelled { self?.jobs[i] = nil }
    }
  }
  func update(_ i: Int) {
    guard let c = cards[i] else { return }
    if i == pin || i == full {
      c.arrange(c.frame.width, fixed: c.frame.height)
      return
    }
    let first = index(offset)
    let old = offset
    let before = heights[i]
    c.arrange(width)
    heights[i] = c.frame.height
    rendering = true
    geometry()
    if first > i { scroll.contentView.scroll(to: CGPoint(x: 0, y: old + heights[i] - before)) }
    rendering = false
    refresh()
  }
  func toggle(_ i: Int, _ fullscreen: Bool) {
    if fullscreen {
      if let old = full {
        cards[old]?.expanded = false
        cards[old]?.removeFromSuperview()
      }
      full = (i == full ? nil : i)
    } else {
      if let f = full {
        cards[f]?.expanded = false
        cards[f]?.removeFromSuperview()
        full = nil
      }
      if let old = pin {
        cards[old]?.pinned = false
        cards[old]?.removeFromSuperview()
      }
      pin = (i == pin ? nil : i)
    }
    for n in cards.keys {
      if let tile = tiles.removeValue(forKey: n), tile.superview === canvas {
        tile.removeFromSuperview()
      }
    }
    resize()
  }
  func escape() -> Bool {
    if let full {
      toggle(full, true)
      return true
    }
    return false
  }
  func move(_ y: CGFloat) {
    let pos = max(0, min(y, canvas.frame.height - scroll.contentSize.height))
    scroll.contentView.scroll(to: CGPoint(x: 0, y: pos))
    scroll.reflectScrolledClipView(scroll.contentView)
    refresh()
  }
  func go(_ i: Int) {
    if let full { toggle(full, true) }
    if let y = positions[safe: i] {
      move(y - 16)
      move(positions[i] - 16)
    }
  }
  func jump(_ hash: String) {
    guard let book else { return }
    let key = hash.removingPercentEncoding ?? hash
    if let i = book.outline.first(where: { book.blocks[$0].slug == key }) { go(i) }
  }
  func find(_ text: String, _ dir: Int = 0) {
    guard let book else { return }
    if let i = matches[safe: hit] {
      cards[i]?.plot.find("")
      tiles[i]?.layer?.borderColor = style.line.cgColor
      if let field = (tiles[i] as? Passage)?.body.editor {
        field.setSelectedRange(NSRange(location: 0, length: 0))
      }
    }
    if needle != text || dir == 0 {
      needle = text
      matches =
        text.isEmpty
        ? []
        : book.blocks.indices.filter { book.blocks[$0].text.localizedCaseInsensitiveContains(text) }
      hit = 0
    } else if !matches.isEmpty {
      hit = (hit + dir + matches.count) % matches.count
    }
    didSearch?(matches.isEmpty ? "0" : "\(hit+1) / \(matches.count)")
    if let i = matches[safe: hit] {
      go(i)
      cards[i]?.plot.find(text)
      if let p = tiles[i] as? Passage {
        let r = (p.body.string as NSString).range(of: text, options: [.caseInsensitive])
        if r.location != NSNotFound {
          let field = p.body.select()
          field.setSelectedRange(r)
          field.showFindIndicator(for: r)
          field.scrollRangeToVisible(r)
        }
      } else {
        tiles[i]?.layer?.borderColor = NSColor.systemOrange.cgColor
      }
    }
  }
  func verify() async -> [String: Any] {
    guard let book else { return [:] }
    let start = ProcessInfo.processInfo.systemUptime
    for i in book.figures where positions[i] < offset + scroll.contentSize.height {
      run(i)
      await jobs[i]?.value
    }
    let visible = ProcessInfo.processInfo.systemUptime
    for i in book.figures {
      run(i)
      await jobs[i]?.value
    }
    let list = book.figures.map { i -> [String: Any] in
      let m = cards[i]?.figure?.meta
      return [
        "line": String(book.blocks[i].line), "status": m == nil ? "error" : "ok",
        "tag": m?.tag ?? "", "reason": cards[i]?.error ?? "", "overflow": m?.overflow ?? 0,
        "offset": m?.offset ?? 0,
      ]
    }
    let mismatch = tiles.values.filter {
      abs($0.frame.width - width) > 0.5 || abs($0.frame.minX - floor((embedded - width) / 2)) > 0.5
    }.count
    return [
      "graphs": list, "widthErrors": mismatch, "firstMs": (visible - start) * 1000,
      "helperStarts": await store.starts, "blocks": book.blocks.count,
    ]
  }
}
final class Divider: Surface {
  var update: ((CGFloat) -> Void)?
  override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
  override func mouseDragged(with event: NSEvent) { update?(event.locationInWindow.x) }
}
extension Array {
  subscript(safe n: Int) -> Element? { indices.contains(n) ? self[n] : nil }
}
