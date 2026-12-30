#if os(macOS)
import AppKit
import SwiftUI
import PareoCore

/// Queries only the mounted window, without requesting system Accessibility permission.
@MainActor enum ReaderAccessibility {
    static func element(_ id: String, in window: NSWindow) -> AnyObject? {
        guard let host = window.contentViewController?.view ?? window.contentView else { return nil }
        var visited = Set<ObjectIdentifier>()
        // SwiftUI nodes implement individual AX selectors without necessarily
        // conforming to the full NSAccessibilityProtocol.
        func find(_ node: AnyObject) -> AnyObject? {
            guard visited.insert(ObjectIdentifier(node)).inserted else { return nil }
            if node.accessibilityIdentifier?() == id { return node }
            for child in node.accessibilityChildren?() ?? [] {
                if let match = find(child as AnyObject) { return match }
            }
            return nil
        }
        if let match = find(host) { return match }
        // Some SwiftUI scroll views expose lazy rows only via AX hit testing.
        // A hit on any row gives us the container for its visible siblings.
        for y in stride(from: host.bounds.minY + 8, to: host.bounds.maxY, by: 18) {
            for x in stride(from: host.bounds.minX + 16, to: host.bounds.maxX, by: 44) {
                let point = window.convertPoint(toScreen: host.convert(CGPoint(x: x, y: y), to: nil))
                guard let hit = host.accessibilityHitTest(point) else { continue }
                let node = hit as AnyObject
                if let match = find(node) { return match }
                if let parent = node.accessibilityParent?(), !(parent is NSWindow),
                   let match = find(parent as AnyObject) { return match }
            }
        }
        return nil
    }

    @discardableResult
    static func press(_ id: String, in window: NSWindow) -> Bool {
        element(id, in: window)?.accessibilityPerformPress?() == true
    }
}

// Only mount the window probe when a scenario was explicitly requested.
struct ScenarioHost: ViewModifier {
    private static let active = ProcessInfo.processInfo.environment["PAREO_E2E_SCENARIO"] != nil
    let model: ReaderModel
    func body(content: Content) -> some View {
        if Self.active {
            content.environment(\.accessibilityEnabled, true)
                .background(WindowProbe(model: model))
        } else { content }
    }

    private struct WindowProbe: NSViewRepresentable {
        let model: ReaderModel
        final class Probe: NSView {
            var model: ReaderModel?
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                guard let window, let model else { return }
                E2ERunner.launch(model: model, window: window)
            }
        }
        func makeNSView(context: Context) -> Probe {
            let probe = Probe()
            probe.model = model
            return probe
        }
        func updateNSView(_ nsView: Probe, context: Context) {}
    }
}

@MainActor enum E2ERunner {
    private struct Scenario: Decodable {
        let main: String
        var sibling, query, signal, marker: String?
        var launchOnly, update: Bool?
    }
    private struct Step: Codable {
        let name: String
        let passed: Bool
        var error: String?
    }
    private struct Report: Codable {
        var passed = false
        var processID = ProcessInfo.processInfo.processIdentifier
        var executable = Bundle.main.executableURL?.path
        var windowMode: String
        var steps: [Step] = []
        var screenshots: [String] = []
        var variance: [String: Double] = [:]
        var meanLuma: [String: Double] = [:]
        var digest: [String: String] = [:]
    }
    private struct Sample {
        let variance, meanLuma: Double
        let digest: String
    }
    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    private static var launched = false
    private static var windowMode = "WindowGroup"

    // Without a graphical session AppKit aborts during bundle registration,
    // before it can create an NSWindow. In this case only, run the same inode
    // as a command-line process. execv retains the PID, arguments and watchdog
    // in the parent script. No failure of a running scenario triggers a retry.
    private static func prepareOffscreenLaunch() {
        guard let scratch = ProcessInfo.processInfo.environment["PAREO_E2E_OFFSCREEN_DIR"],
              Bundle.main.bundleURL.pathExtension == "app",
              CGMainDisplayID() == 0, CGSessionCopyCurrentDictionary() == nil,
              let executable = Bundle.main.executableURL else { return }
        let entry = URL(fileURLWithPath: scratch, isDirectory: true).appendingPathComponent("PareoDesktop")
        guard Darwin.link(executable.path, entry.path) == 0 else {
            perror("Pareo E2E: link")
            Darwin.exit(1)
        }
        Darwin.execv(entry.path, CommandLine.unsafeArgv)
        perror("Pareo E2E: execv")
        Darwin.exit(1)
    }

    static func start(defaults: UserDefaults, cache: DiagramCache, initialURL: URL?) {
        prepareOffscreenLaunch()
        // Independent of both the AppKit run loop and the Swift task executor.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 45) { Darwin._exit(1) }
        // A direct executable launch without a Finder open event may not
        // instantiate WindowGroup. Mount the same reader in that case.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard !launched else { return }
            windowMode = "NSHostingController"
            let model = ReaderModel(defaults: defaults, cache: cache)
            let size = CGSize(width: 1120, height: 820)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: ReaderWindow(model: model, initialURL: initialURL)
                .frame(width: size.width, height: size.height)
                .defaultAppStorage(defaults).environment(\.accessibilityEnabled, true))
            window.setContentSize(size)
            window.orderFrontRegardless()
            launch(model: model, window: window)
        }
    }
    static func launch(model: ReaderModel, window: NSWindow) {
        guard !launched else { return }
        launched = true
        Task {
            let env = ProcessInfo.processInfo.environment
            guard let scenario = env["PAREO_E2E_SCENARIO"], let report = env["PAREO_E2E_REPORT"],
                  let shots = env["PAREO_E2E_SCREENSHOT_DIR"] else { Darwin.exit(1) }
            do {
                try await execute(scenario: URL(fileURLWithPath: scenario), report: URL(fileURLWithPath: report),
                                  screenshots: URL(fileURLWithPath: shots), model: model, window: window)
                NSApp.terminate(nil)
            } catch {
                FileHandle.standardError.write(Data("Pareo E2E: \(error)\n".utf8))
                Darwin.exit(1)
            }
        }
    }

    private static func wait(_ reason: String, for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(6))
        while !condition() {
            if ContinuousClock.now >= deadline { throw Failure("等待超时 · \(reason)") }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    private static func capture(_ window: NSWindow, to url: URL) throws -> Sample {
        guard let view = window.contentView, view.window === window else { throw Failure("未挂载阅读窗口") }
        view.layoutSubtreeIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds), image.pixelsWide > 300,
              image.pixelsHigh > 200 else { throw Failure("无法创建窗口位图 · \(view.bounds)") }
        view.cacheDisplay(in: view.bounds, to: image)
        var digest: UInt64 = 14695981039346656037
        var sum = 0.0, squares = 0.0, count = 0.0
        for y in stride(from: 0, to: image.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: image.pixelsWide, by: 8) {
                guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let luma = 54 * c.redComponent + 183 * c.greenComponent + 19 * c.blueComponent
                for channel in [c.redComponent, c.greenComponent, c.blueComponent] {
                    digest = (digest ^ UInt64(UInt8(clamping: Int((channel * 255).rounded())))) &* 1099511628211
                }
                sum += luma
                squares += luma * luma
                count += 1
            }
        }
        let variance = squares / count - pow(sum / count, 2)
        guard count > 0, variance > 16, let png = image.representation(using: .png, properties: [:])
        else { throw Failure("空白截图 · \(url.lastPathComponent)") }
        try png.write(to: url, options: .atomic)
        return Sample(variance: variance, meanLuma: sum / count, digest: String(digest, radix: 16))
    }

    static func execute(scenario: URL, report: URL, screenshots: URL, model: ReaderModel, window: NSWindow) async throws {
        var result = Report(windowMode: windowMode)
        var step = "读取场景"
        func passed(_ name: String) {
            result.steps.append(Step(name: step, passed: true))
            step = name
        }
        func check(_ value: Bool, _ message: String) throws {
            if !value { throw Failure(message) }
        }
        @discardableResult func shot(_ name: String) async throws -> Sample {
            try await Task.sleep(for: .milliseconds(140))
            let file = "e2e-\(name).png"
            let sample = try capture(window, to: screenshots.appendingPathComponent(file))
            result.variance[file] = sample.variance
            result.meanLuma[file] = sample.meanLuma
            result.digest[file] = sample.digest
            result.screenshots.append(file)
            return sample
        }
        func loaded(_ url: URL) async throws {
            try await wait("读取 \(url.lastPathComponent)") { !model.busy }
            try check(model.error == nil && model.openURL == url && model.document != nil,
                      model.error ?? "打开的文档与预期不符")
        }
        func press(_ id: String) async throws {
            try await Task.sleep(for: .milliseconds(80))
            try check(ReaderAccessibility.press(id, in: window), "无法触发按钮 \(id)")
        }
        func find<V: NSView>(_ type: V.Type, in view: NSView?, matching: (V) -> Bool) -> V? {
            guard let view else { return nil }
            if let match = view as? V, matching(match) { return match }
            for child in view.subviews {
                if let found = find(type, in: child, matching: matching) { return found }
            }
            return nil
        }
        @discardableResult func typeText(_ text: String, in id: String) async throws -> NSTextView {
            func input() -> ReaderTextField? {
                find(ReaderTextField.self, in: window.contentView) { $0.identifier?.rawValue == id }
            }
            try await wait("显示输入框 \(id)") { input() != nil }
            guard let field = input(), window.makeFirstResponder(field),
                  let editor = field.currentEditor() as? NSTextView else { throw Failure("无法编辑 \(id)") }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            return editor
        }
        func writeReport() throws { try JSONEncoder().encode(result).write(to: report, options: .atomic) }
        do {
            let config = try JSONDecoder().decode(Scenario.self, from: Data(contentsOf: scenario))
            let main = URL(fileURLWithPath: config.main).standardizedFileURL
            try FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true)
            try await Task.sleep(for: .milliseconds(200))
            if config.launchOnly == true {
                passed("启动文件参数")
                try await wait("启动文件") { model.openURL != nil || model.error != nil }
                try await loaded(main)
                try await shot("launch")
            } else {
                guard let siblingPath = config.sibling, let query = config.query, !query.isEmpty else {
                    throw Failure("场景缺少兄弟文档或查找词")
                }
                let sibling = URL(fileURLWithPath: siblingPath).standardizedFileURL
                passed("打开文档")
                model.open(main)
                try await loaded(main)
                guard let doc = model.document, doc.headings.count >= 2, let graph = model.diagrams.first else {
                    throw Failure("主文档缺少标题或图形")
                }
                try await shot("document")
                passed("大纲与文件切换")
                model.selectSidebar(.outline)
                let target = doc.headings[1].id
                try await press("outline.\(target)")
                try await wait("大纲定位") { model.anchor == target }
                try await press("sidebar.files")
                try await wait("切换到文件") { model.sidebarTab == .files }
                try await wait("相邻文件") { model.siblingFiles.contains { $0.url == sibling } }
                try await shot("files")
                guard let file = model.siblingFiles.first(where: { $0.url == sibling }) else {
                    throw Failure("找不到同目录文件")
                }
                try await press("file.\(file.relativePath)")
                try await wait("打开同目录文件") { model.openURL == sibling }
                try await loaded(sibling)
                let siblingAnchor = model.anchor
                passed("后退与前进恢复锚点")
                model.back()
                try await loaded(main)
                try check(model.anchor == target && model.canGoForward, "后退未还原主文档位置")
                model.forward()
                try await loaded(sibling)
                try check(model.anchor == siblingAnchor && !model.canGoForward, "前进未还原相邻文档位置")
                model.back()
                try await loaded(main)
                try await press("sidebar.outline")
                try await wait("切换到大纲") { model.sidebarTab == .outline }

                passed("快速跳转")
                model.commandPalette = true
                let heading = doc.headings.count > 2 ? doc.headings[2] : doc.headings[0]
                let editor = try await typeText(heading.text, in: "quick.input")
                try await shot("quick")
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                try await wait("执行标题跳转") { !model.commandPalette && model.anchor == heading.id }

                passed("文内查找")
                model.beginSearch()
                try await typeText(query, in: "search.input")
                try await wait("查找命中") { model.query == query && model.hitCount > 0 }
                try check(model.matches == doc.matches(query) && model.selection != nil, "查找命中区块不一致")
                let total = model.hitCount
                try await press("search.next")
                try await wait("下一个匹配") { model.matchCount == "\(min(2, total)) / \(total)" }
                try await press("search.previous")
                try await wait("上一个匹配") { model.matchCount == "1 / \(total)" }
                try await shot("search")
                try await press("search.done")
                try await wait("关闭查找") { !model.search }

                passed("点击与追踪节点")
                try await press("diagram.jump.\(graph.id)")
                func canvas(_ pinned: Bool = false) -> DiagramCanvasView? {
                    find(DiagramCanvasView.self, in: window.contentView) {
                        $0.accessibilityIdentifier() == (pinned ? "diagram.pinned.canvas" : "diagram.canvas")
                            && $0.result?.nodes.contains(where: { $0.id == "A" }) == true
                    }
                }
                func nodePoint() -> CGPoint? {
                    guard let view = canvas(), let frame = view.result?.nodes.first(where: { $0.id == "A" })?.frame,
                          let box = view.geometry?.rect(frame) else { return nil }
                    let center = CGPoint(x: box.midX, y: box.midY)
                    guard view.visibleRect.contains(center) else { return nil }
                    let point = view.convert(center, to: nil)
                    return window.contentView?.hitTest(point) === view ? point : nil
                }
                try await wait("图形定位与渲染") { model.anchor == graph.id && nodePoint() != nil }
                guard let point = nodePoint() else { throw Failure("找不到节点 A") }
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event: NSEvent? = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                    guard let event else { throw Failure("无法创建鼠标事件") }
                    window.sendEvent(event)
                }
                let state = model.diagramState(for: graph)
                try check(state.selectedNode == "A", "节点点击未生效")
                try await press("diagram.down.B")
                try await wait("下游节点 B") { state.selectedNode == "B" }
                passed("固定与取消固定")
                try await press("diagram.pin")
                try await wait("固定图同步") { model.pinnedBlockID == graph.id && canvas(true)?.selected == "B" }
                try await shot("pinned")
                try await press("diagram.unpin")
                try await wait("取消固定") { model.pinned == nil }

                passed("四套纸张")
                model.navigate(doc.headings[0].id)
                var samples: [Paper: Sample] = [:]
                for (index, paper) in Paper.allCases.enumerated() {
                    model.defaults.set(paper.rawValue, forKey: "pareo.paper")
                    samples[paper] = try await shot("paper-\(index)")
                    try check(model.defaults.string(forKey: "pareo.paper") == paper.rawValue, "纸张切换失败")
                }
                guard let white = samples[.white], let warm = samples[.warm], let night = samples[.night] else {
                    throw Failure("缺少纸张截图")
                }
                try check(Set([white.digest, warm.digest, night.digest]).count == 3, "固定纸色截图相同")
                try check(min(white.meanLuma, warm.meanLuma) - night.meanLuma >= 60,
                          "夜读亮度未显著降低 · \(white.meanLuma), \(warm.meanLuma), \(night.meanLuma)")
                passed("外部保存热更新")
                let revision = model.revision
                let marker = config.marker ?? UUID().uuidString
                if let signal = config.signal, config.marker != nil {
                    try Data("ready".utf8).write(to: URL(fileURLWithPath: signal), options: .atomic)
                } else if config.update == true {
                    var data = try Data(contentsOf: main)
                    data.append(Data("\n\n\(marker)\n".utf8))
                    try data.write(to: main, options: .atomic)
                } else { throw Failure("未配置更新信号") }
                try await wait("文件更新") {
                    !model.busy && model.revision != revision && model.document?.blocks.last?.text.contains(marker) == true
                }
                try check(model.toast?.message == "文件已更新", "缺少更新提示")
                try await shot("reloaded")

                passed("错误条与恢复")
                model.open(main.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".md"))
                try await wait("错误条") { !model.busy && model.error != nil }
                try check(model.openURL == main, "打开失败后阅读内容丢失")
                try await shot("error")
                try await press("reader.error.dismiss")
                try await wait("关闭错误条") { model.error == nil }
            }
            result.steps.append(Step(name: step, passed: true))
            result.passed = true
            try writeReport()
        } catch {
            result.steps.append(Step(name: step, passed: false, error: String(describing: error)))
            try writeReport()
            throw error
        }
    }
}
#endif
