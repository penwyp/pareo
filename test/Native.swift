import AppKit

@main struct Smoke {
  @MainActor static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      let url = URL(fileURLWithPath: CommandLine.arguments[1])
      let book = Markdown.read(url, try! document(url))
      let shell = Shell(frame: CGRect(x: 0, y: 0, width: 1220, height: 860))
      let window = NSWindow(
        contentRect: shell.bounds, styleMask: [.titled, .resizable], backing: .buffered,
        defer: false)
      window.contentView = shell
      window.orderBack(nil)
      shell.style = Style()
      shell.appearance()
      shell.display(book, false, 0, "")
      let reader = shell.reader
      @MainActor func capture(_ name: String) {
        shell.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let rep = shell.bitmapImageRepForCachingDisplay(in: shell.bounds)!
        shell.cacheDisplay(in: shell.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(
          to: URL(fileURLWithPath: ".evidence/" + name + ".png"))
      }
      capture("native")
      let result = await reader.verify()
      precondition(result["widthErrors"] as? Int == 0)
      guard let index = book.figures.first, let card = reader.card(index) else { exit(3) }
      precondition(card.figure != nil)
      reader.go(index)
      capture("native-graph")
      shell.toc()
      reader.go(index)
      capture("native-toc")
      reader.toggle(index, false)
      capture("native-pin")
      reader.toggle(index, true)
      capture("native-full")
      precondition(reader.escape())
      reader.toggle(index, false)
      shell.toc()
      shell.style.skin = "dark"
      shell.appearance()
      window.setContentSize(NSSize(width: 660, height: 800))
      reader.move(0)
      capture("native-narrow")
      reader.find("account_id")
      precondition(shell.counter.stringValue != "0")
      print("AppKit · 图形、目录、固定、全屏、主题、窄窗、搜索通过")
      exit(0)
    }
    app.run()
  }
}
