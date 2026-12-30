import AppKit

let startup = ProcessInfo.processInfo.systemUptime
func logLine(_ item: [String: Any]) {
  guard let bytes = try? JSONSerialization.data(withJSONObject: item) else { return }
  FileHandle.standardOutput.write(bytes + Data([10]))
}

@MainActor final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var window: NSWindow!
  var shell: Shell!
  var launchTheme = CommandLine.arguments.first(where: { $0.hasPrefix("--penread-theme=") })?.split(
    separator: "="
  ).last.map(String.init)
  var current: URL?, ready = false, history: [(URL, Double)] = []
  var watcher: DispatchSourceFileSystemObject?, pending: DispatchWorkItem?
  var generation = 0

  let audit = ProcessInfo.processInfo.environment["PENREAD_CHECK_FILES"]
  func menu() {
    let bar = NSMenu()
    func add(_ title: String, _ actions: [(String, Selector, String, AnyObject?)]) {
      let sub = NSMenu(title: title)
      bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
      for (name, sel, key, target) in actions {
        let item = sub.addItem(withTitle: name, action: sel, keyEquivalent: key)
        item.target = target
      }
    }
    add(
      "PenRead",
      [
        ("关于 PenRead", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", NSApp),
        ("清除图形磁盘缓存", #selector(clearCache), "", self),
        ("隐藏 PenRead", #selector(NSApplication.hide(_:)), "h", NSApp),
        ("退出 PenRead", #selector(NSApplication.terminate(_:)), "q", NSApp),
      ])
    add(
      "文件",
      [
        ("打开…", #selector(selectFile), "o", self), ("后退", #selector(back), "[", self),
        ("重新读取", #selector(refresh), "r", self),
        ("关闭", #selector(NSWindow.performClose(_:)), "w", nil),
      ])
    add(
      "编辑",
      [
        ("复制", #selector(NSText.copy(_:)), "c", nil), ("粘贴", #selector(NSText.paste(_:)), "v", nil),
        ("全选", #selector(NSText.selectAll(_:)), "a", nil), ("查找", #selector(find), "f", self),
      ])
    add(
      "显示",
      [
        ("目录", #selector(toc), "j", self), ("阅读设置", #selector(settings), ",", self),
        ("放大正文", #selector(larger), "=", self), ("缩小正文", #selector(smaller), "-", self),
      ])
    NSApp.mainMenu = bar
  }

  @objc func clearCache() {
    Task { shell.notice(await shell.reader.store.clear() ? "已清除图形缓存" : "无法清除所有缓存") }
  }
  @objc func find() { shell.find() }
  @objc func toc() { shell.toc() }
  @objc func settings() { shell.settings() }
  @objc func larger() { shell.resizeFont(1) }
  @objc func smaller() { shell.resizeFont(-1) }
  @objc func refresh() { if let current { show(current) } }
  @objc func back() { if let last = history.popLast() { show(last.0, scroll: last.1) } }
  @objc func selectFile() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    if panel.runModal() == .OK, let url = panel.url { openURL(url) }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    menu()

    signal(SIGPIPE, SIG_IGN)
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1220, height: 820),
      styleMask: [.titled, .resizable, .closable, .miniaturizable], backing: .buffered, defer: false
    )
    window.contentMinSize = NSSize(width: 420, height: 300)
    window.title = "PenRead"

    shell = Shell(frame: window.contentLayoutRect)
    shell.reader.audit = audit != nil
    shell.open = { [weak self] in self?.selectFile() }
    shell.back = { [weak self] in self?.back() }
    shell.reader.open = { [weak self] in self?.follow($0) }
    window.contentView = shell
    if let launchTheme { shell.style.skin = launchTheme == "ink" ? "dark" : launchTheme }
    shell.appearance()
    shell.arrange()
    window.isReleasedWhenClosed = false
    window.delegate = self
    window.center()
    if audit == nil {
      window.setFrameAutosaveName("PenRead")
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    } else {
      window.orderBack(nil)
    }

    ready = true
    if let audit {
      Task { await replay(audit) }
      return
    }
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let self, e.window === self.window else { return e }
      if e.keyCode == 53 {
        if self.shell.reader.escape() { return nil }
        if !self.shell.search.isHidden {
          self.shell.closeSearch()
          return nil
        }
        if self.shell.visible {
          self.shell.toc()
          return nil
        }
      }
      return e
    }
    if let current {
      show(current)
    } else {
      DispatchQueue.main.async { if self.current == nil { self.selectFile() } }
    }
  }
  func follow(_ path: String) {
    guard let current else { return }
    if path.hasPrefix("#") {
      shell.reader.jump(String(path.dropFirst()))
      return
    }
    guard let url = URL(string: path, relativeTo: current)?.absoluteURL else { return }
    if ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
      NSWorkspace.shared.open(url)
      return
    }
    if url.isFileURL, url.host?.isEmpty != false { openURL(url) }
  }
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.last else { return }
    history.append(contentsOf: urls.dropLast().map { ($0, 0.0) })
    if ready { openURL(url) } else { current = url }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !flag {
      window.makeKeyAndOrderFront(nil)
      if current == nil { selectFile() }
    }
    return true
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func openURL(_ url: URL) {
    guard url.isFileURL else { return }
    if let current, current.path != url.path {
      history.append((current, Double(shell.reader.offset)))
    }
    show(url)
    window.makeKeyAndOrderFront(nil)
  }
  func watch(_ url: URL) {
    watcher?.cancel()
    pending?.cancel()
    let dir = url.deletingLastPathComponent()
    let fd = open(dir.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.write, .rename, .delete, .attrib], queue: .main)
    source.setCancelHandler { Darwin.close(fd) }
    // 目录事件负责原子替换，文件事件处理编辑器直接写入。
    source.setEventHandler { [weak self] in self?.changed(url) }
    watcher = source
    source.resume()
    watchFile(url)
  }
  var fileWatcher: DispatchSourceFileSystemObject?
  func watchFile(_ url: URL) {
    fileWatcher?.cancel()
    let fd = open(url.path, O_EVTONLY)
    guard fd >= 0 else { return }
    let s = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
    s.setCancelHandler { Darwin.close(fd) }
    s.setEventHandler { [weak self] in self?.changed(url) }
    fileWatcher = s
    s.resume()
  }
  var previous = ""
  func changed(_ url: URL) {
    guard url.path == current?.path else { return }
    pending?.cancel()
    let item = DispatchWorkItem { [weak self] in
      guard let self, self.current?.path == url.path else { return }
      self.show(url, onlyChanged: true)
    }
    pending = item
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: item)
  }

  func show(_ url: URL, scroll: Double = 0, onlyChanged: Bool = false) {
    generation += 1
    let serial = generation
    Task {
      do {
        let prior = onlyChanged ? previous : nil
        let (raw, parsed) = try await Task.detached(priority: .userInitiated) {
          () throws -> (String, Manuscript?) in
          let raw = try document(url)
          return (raw, raw == prior ? nil : Markdown.read(url, raw))
        }.value
        guard serial == generation else { return }
        guard let parsed else {
          watchFile(url)
          return
        }
        current = url
        previous = raw
        window.title = url.lastPathComponent
        window.representedURL = url
        watch(url)
        shell.display(parsed, !history.isEmpty, CGFloat(scroll), url.fragment ?? "")
        window.makeFirstResponder(shell.reader.scroll)
        window.displayIfNeeded()
        logLine([
          "visible": true, "elapsed": (ProcessInfo.processInfo.systemUptime - startup) * 1000,
        ])
      } catch { if serial == generation { shell.notice("读取失败 · " + error.localizedDescription) } }
    }
  }
  func replay(_ list: String) async {
    guard let data = FileManager.default.contents(atPath: list),
      let paths = try? JSONDecoder().decode([String].self, from: data)
    else {
      logLine(["error": "invalid manifest"])
      NSApp.terminate(nil)
      return
    }
    logLine(["startupMs": (ProcessInfo.processInfo.systemUptime - startup) * 1000])
    for (index, path) in paths.enumerated() {
      let t = ProcessInfo.processInfo.systemUptime
      do {

        let url = URL(fileURLWithPath: path)
        let book = try autoreleasepool { try Markdown.read(url, document(url)) }
        autoreleasepool {
          shell.display(book, false, 0, "")
          shell.layoutSubtreeIfNeeded()
        }
        let text = (ProcessInfo.processInfo.systemUptime - t) * 1000
        var info = await shell.reader.verify()
        info["firstMs"] = text + (info["firstMs"] as? Double ?? 0)
        info["textMs"] = text
        info["fullMs"] = (ProcessInfo.processInfo.systemUptime - t) * 1000
        info["ms"] = (ProcessInfo.processInfo.systemUptime - t) * 1000
        info["index"] = index
        logLine(info)
      } catch { logLine(["index": index, "error": error.localizedDescription]) }
    }
    NSApp.terminate(nil)
  }
}
MainActor.assumeIsolated {
  let app = NSApplication.shared
  let delegate = App()
  app.delegate = delegate
  app.setActivationPolicy(delegate.audit == nil ? .regular : .accessory)
  app.run()
}
