import AppKit

final class Shell: Surface, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
  let reader = Reader(), top = Surface(), progress = Surface(), sidebar = Surface()
  let name = label("PenRead", 14, .semibold), current = label("", 13), hint = label("", 13),
    tocTitle = label("文档目录", 13, .semibold)
  let outline = NSTableView(), nav = NSScrollView(), search = NSSearchField(),
    counter = label("", 12)
  let pref = NSPopover()
  var controls = [NSButton]()
  var back: (() -> Void)?, open: (() -> Void)?
  var style = Style(), active = -1
  var visible = false
  var timer: Timer?
  override init(frame: NSRect) {
    super.init(frame: frame)
    addSubview(reader)
    addSubview(top)
    addSubview(progress)
    addSubview(sidebar)
    sidebar.isHidden = true
    for item in [name, current, search, counter] { top.addSubview(item) }
    for (i, item) in [
      ("sidebar.left", "章节目录"), ("chevron.left", "后退"), ("folder", "打开文件"),
      ("magnifyingglass", "查找"), ("slider.horizontal.3", "阅读设置"), ("chevron.up", "上一个"),
      ("chevron.down", "下一个"), ("xmark", "关闭查找"),
    ].enumerated() {
      let b = button(item.0, item.1, self, #selector(action(_:)))
      b.tag = i
      top.addSubview(b)
      controls.append(b)
    }
    search.delegate = self
    search.placeholderString = "查找正文与图形"
    search.sendsSearchStringImmediately = true
    search.target = self
    search.action = #selector(findNext)
    search.isHidden = true
    outline.headerView = nil
    outline.rowHeight = 30
    outline.intercellSpacing = .zero
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading"))
    column.resizingMask = .autoresizingMask
    outline.addTableColumn(column)
    outline.delegate = self
    outline.dataSource = self
    outline.target = self
    outline.action = #selector(jump)
    outline.style = .plain
    outline.allowsEmptySelection = true
    nav.documentView = outline
    nav.drawsBackground = false
    nav.hasVerticalScroller = true
    nav.autohidesScrollers = true
    sidebar.addSubview(tocTitle)
    sidebar.addSubview(nav)
    let defaults = UserDefaults.standard
    style.skin = defaults.string(forKey: "skin") ?? "auto"
    style.palette = defaults.string(forKey: "palette") ?? "auto"
    style.layout = defaults.string(forKey: "layout") ?? "read"
    style.font = CGFloat(defaults.integer(forKey: "font").clamped(12, 26, 16))
    style.measure = defaults.integer(forKey: "measure").clamped(650, 100000, 1000)
    reader.section = { [weak self] heading, part in
      guard let self else { return }
      self.current.stringValue = heading
      self.progress.frame = CGRect(
        x: 0, y: 45, width: self.bounds.width * min(1, max(0, part)), height: 2)
      if self.visible, let book = self.reader.book,
        let n = book.outline.firstIndex(where: { book.blocks[$0].text == heading }),
        n != self.active
      {
        self.active = n
        self.outline.selectRowIndexes(IndexSet(integer: n), byExtendingSelection: false)
        self.outline.scrollRowToVisible(n)
      }
    }
    reader.didSearch = { [weak self] in self?.counter.stringValue = $0 }
    appearance()
  }
  required init?(coder: NSCoder) { fatalError() }
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    if style.skin == "auto", !controls.isEmpty,
      style.dark != (effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    {
      appearance()
    }
  }
  func appearance() {
    style.dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    window?.appearance =
      style.skin == "auto" ? nil : NSAppearance(named: style.ink ? .darkAqua : .aqua)
    fill(style.line)
    top.fill(style.bg)
    sidebar.fill(style.soft)
    outline.backgroundColor = style.soft
    for b in controls { b.contentTintColor = style.muted }
    name.textColor = style.accent
    current.textColor = style.muted
    counter.textColor = style.muted
    progress.fill(style.accent)
    reader.restyle(style)
    outline.reloadData()
  }
  func display(_ book: Manuscript, _ history: Bool, _ position: CGFloat, _ hash: String) {
    name.stringValue = book.url.lastPathComponent
    name.toolTip = book.url.path
    controls[1].isHidden = !history
    active = -1
    arrange()
    reader.set(book, position: position, hash: hash)
    outline.reloadData()
    if !search.isHidden { reader.find(search.stringValue) }
  }
  func numberOfRows(in tableView: NSTableView) -> Int { reader.book?.outline.count ?? 0 }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    guard let book = reader.book, let index = book.outline[safe: row] else { return nil }
    let b = book.blocks[index]
    let l = label(
      String(repeating: "    ", count: max(0, b.level - 2)) + b.text, b.level < 3 ? 13 : 12,
      b.level < 3 ? .medium : .regular)
    l.toolTip = b.text
    l.textColor = b.level < 3 ? style.fg : style.muted
    let v = NSTableCellView()
    v.addSubview(l)
    v.textField = l
    l.frame = CGRect(x: 8, y: 6, width: max(1, (tableColumn?.width ?? 200) - 18), height: 18)
    l.autoresizingMask = [.width]
    return v
  }
  @objc func jump() {
    guard let i = reader.book?.outline[safe: outline.clickedRow] else { return }
    if bounds.width < 800 { toc() }
    reader.go(i)
  }
  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(size)
    if controls.count == 8 { arrange() }
  }
  func arrange() {
    let w = bounds.width
    let h = bounds.height
    let wide: CGFloat = (visible && w >= 800) ? 245 : 0
    top.frame = CGRect(x: 0, y: 0, width: w, height: 46)
    sidebar.frame = CGRect(x: 0, y: 47, width: 244, height: h - 47)
    tocTitle.frame = CGRect(x: 18, y: 16, width: 196, height: 19)
    nav.frame = CGRect(x: 8, y: 48, width: 228, height: max(0, h - 100))
    outline.tableColumns[0].width = 226
    reader.frame = CGRect(x: wide, y: 47, width: w - wide, height: max(1, h - 47))
    controls[0].frame.origin = CGPoint(x: 12, y: 8)
    controls[1].frame.origin = CGPoint(x: 44, y: 8)
    let start: CGFloat = controls[1].isHidden ? 50 : 80
    let find = !search.isHidden
    for i in 2...4 {
      controls[i].isHidden = find
      controls[i].frame.origin = CGPoint(x: w - 46 - CGFloat(4 - i) * 38, y: 8)
    }
    for i in 5...7 {
      controls[i].isHidden = !find
      controls[i].frame.origin = CGPoint(x: w - 42 - CGFloat(7 - i) * 30, y: 8)
    }
    let s = min(w - start - 6, 430)
    search.frame = CGRect(x: w - s, y: 9, width: max(90, s - 178), height: 28)
    counter.frame = CGRect(x: w - 170, y: 15, width: 69, height: 20)
    counter.isHidden = !find
    let maxWidth = max(0, w - start - (find ? s + 14 : 130))
    name.sizeToFit()
    name.frame = CGRect(x: start, y: 13, width: min(maxWidth, name.frame.width + 1), height: 21)
    current.frame = CGRect(
      x: name.frame.maxX + 20, y: 14, width: max(0, maxWidth - name.frame.width - 20), height: 20)
  }
  func toc() {
    visible.toggle()
    sidebar.isHidden = !visible
    controls[0].contentTintColor = visible ? style.accent : style.muted
    arrange()
    reader.refresh()
  }
  func find() {
    search.isHidden = false
    arrange()
    window?.makeFirstResponder(search)
    search.selectText(nil)
  }
  func closeSearch() {
    search.isHidden = true
    search.stringValue = ""
    reader.find("")
    arrange()
    window?.makeFirstResponder(reader.scroll)
  }
  func controlTextDidChange(_ obj: Notification) { reader.find(search.stringValue) }
  @objc func findNext() {
    reader.find(
      search.stringValue, NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)
  }
  @objc func action(_ sender: NSButton) {
    switch sender.tag {
    case 0: toc()
    case 1: back?()
    case 2: open?()
    case 3: find()
    case 4: settings()
    case 5: reader.find(search.stringValue, -1)
    case 6: reader.find(search.stringValue, 1)
    case 7: closeSearch()
    case 8, 9: resizeFont(sender.tag == 8 ? -1 : 1)
    default: break
    }
  }
  func persist() {
    let d = UserDefaults.standard
    d.set(style.skin, forKey: "skin")
    d.set(style.palette, forKey: "palette")
    d.set(style.layout, forKey: "layout")
    d.set(Int(style.font), forKey: "font")
    d.set(style.measure, forKey: "measure")
    appearance()
  }
  func resizeFont(_ amount: CGFloat) {
    style.font = min(26, max(12, style.font + amount))
    persist()
    if let l = pref.contentViewController?.view.viewWithTag(900) as? NSTextField {
      l.stringValue = "\(Int(style.font)) pt"
    }
  }
  let choices = [
    ["auto", "light", "paper", "dark"], ["auto", "jade", "ink", "blue", "original"],
    ["read", "original"], ["760", "1000", "100000"],
  ]
  @objc func choose(_ sender: NSPopUpButton) {
    let value = choices[sender.tag][sender.indexOfSelectedItem]
    switch sender.tag {
    case 0: style.skin = value
    case 1: style.palette = value
    case 2: style.layout = value
    case 3: style.measure = Int(value) ?? 1000
    default: return
    }
    persist()
  }
  func settings() {
    if pref.isShown {
      pref.close()
      return
    }
    if !search.isHidden { closeSearch() }
    let vc = NSViewController()
    let v = Surface(frame: NSRect(x: 0, y: 0, width: 272, height: 264))
    vc.view = v
    let title = label("阅读设置", 15, .semibold)
    title.frame = CGRect(x: 20, y: 17, width: 190, height: 25)
    v.addSubview(title)
    let values = [style.skin, style.palette, style.layout, String(style.measure)]
    for (i, t) in ["页面", "图形", "布局", "阅读宽度", "字号"].enumerated() {
      let y: CGFloat = 53 + CGFloat(i) * 40
      let l = label(t, 13)
      l.frame = CGRect(x: 20, y: y + 4, width: 86, height: 20)
      v.addSubview(l)
      if i == 4 { continue }
      let pop = NSPopUpButton(frame: NSRect(x: 100, y: y, width: 156, height: 28), pullsDown: false)
      pop.addItems(
        withTitles: [
          ["跟随系统", "素白", "暖纸", "夜读"], ["跟随页面", "青瓷", "墨色", "蓝图", "Mermaid 原色"], ["自动阅读", "作者方向"],
          ["紧凑", "标准", "全宽"],
        ][i])
      pop.selectItem(at: choices[i].firstIndex(of: values[i]) ?? 0)
      pop.tag = i
      pop.target = self
      pop.action = #selector(choose(_:))
      v.addSubview(pop)
    }
    let size = label("\(Int(style.font)) pt", 13)
    size.tag = 900
    size.alignment = .center
    size.frame = CGRect(x: 140, y: 217, width: 76, height: 20)
    v.addSubview(size)
    for i in 0..<2 {
      let b = button(i == 0 ? "minus" : "plus", i == 0 ? "缩小" : "放大", self, #selector(action(_:)))
      b.tag = 8 + i
      b.frame.origin = CGPoint(x: 104 + 120 * i, y: 212)
      v.addSubview(b)
    }
    pref.behavior = .transient
    pref.contentViewController = vc
    pref.show(relativeTo: controls[4].bounds, of: controls[4], preferredEdge: .maxY)
  }
  func notice(_ text: String) {
    timer?.invalidate()
    hint.removeFromSuperview()
    hint.stringValue = text
    hint.sizeToFit()
    let w = min(bounds.width - 40, hint.frame.width + 28)
    hint.frame = CGRect(x: (bounds.width - w) / 2, y: bounds.height - 56, width: w, height: 32)
    hint.alignment = .center
    hint.drawsBackground = true
    hint.backgroundColor = style.soft
    hint.textColor = style.fg
    addSubview(hint)
    timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
      Task { @MainActor in self?.hint.removeFromSuperview() }
    }
  }
}
extension Int {
  func clamped(_ lo: Int, _ hi: Int, _ fallback: Int) -> Int {
    self >= lo && self <= hi ? self : fallback
  }
}
