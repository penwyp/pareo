import AppKit
import WebKit

// 此进程没有阅读窗口。只接受标准输入中的图源，不接收文档路径或原生桥接请求。
@MainActor final class Render: NSObject, NSApplicationDelegate, WKNavigationDelegate {
  var page: WKWebView!
  func applicationDidFinishLaunching(_ notification: Notification) {
    let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Resources")
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    page = WKWebView(frame: CGRect(x: 0, y: 0, width: 1600, height: 900), configuration: config)
    page.navigationDelegate = self
    page.loadFileURL(folder.appendingPathComponent("vector.html"), allowingReadAccessTo: folder)
  }
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { exit(1) }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    Task {
      while let line = await Task.detached(operation: { readLine() }).value {
        do {
          let options = try JSONSerialization.jsonObject(with: Data(line.utf8))
          let raw = try await page.callAsyncJavaScript(
            "return await window.vector(options)", arguments: ["options": options],
            contentWorld: .page)
          guard let raw = raw as? String,
            var meta = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
            let w = meta["w"] as? Double, let h = meta["h"] as? Double,
            let s = meta["scale"] as? Double, w > 0, h > 0
          else { throw CocoaError(.fileReadCorruptFile) }
          let conf = WKPDFConfiguration()
          conf.rect = CGRect(x: 0, y: 0, width: ceil(w * s), height: ceil(h * s))
          let data = try await page.pdf(configuration: conf)
          meta["data"] = data.base64EncodedString()
          send(meta)
        } catch {
          let ns = error as NSError
          let description =
            ns.userInfo["WKJavaScriptExceptionMessage"] as? String ?? ns.localizedDescription
          send(["error": String(description.prefix(260))])
        }
      }
      exit(0)
    }
  }
  func send(_ obj: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: obj, options: .withoutEscapingSlashes)
    {
      FileHandle.standardOutput.write(data + Data([10]))
    }
  }
}
@main struct Program {
  @MainActor static func main() {
    let app = NSApplication.shared
    let delegate = Render()
    app.setActivationPolicy(.prohibited)
    app.delegate = delegate
    app.run()
  }
}
