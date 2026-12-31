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
        var launchOnly, update, waveB, waveC: Bool?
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

    // Only the scenario cache is injected with this gate. The capture is of a
    // real, outstanding cache miss, independent of PDF renderer speed.
    actor RenderGate {
        private var blocked = false
        func hold(_ value: Bool) { blocked = value }
        func wait() async {
            while blocked && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        }
    }
    static let renderGate = RenderGate()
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

    private final class CaptureSize: ObservableObject {
        @Published var value = CGSize(width: 1280, height: 840)
    }
    private static let captureSize = CaptureSize()
    private struct HostedReader: View {
        let model: ReaderModel
        @ObservedObject var size: CaptureSize
        var body: some View {
            ReaderWindow(model: model).frame(width: size.value.width, height: size.value.height)
                .environment(\.accessibilityEnabled, true)
        }
    }

    static func start(coordinator: SessionCoordinator) {
        prepareOffscreenLaunch()
        // Independent of both the AppKit run loop and the Swift task executor.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 45) { Darwin._exit(1) }
        // A direct executable launch without a Finder open event may not
        // instantiate WindowGroup. Mount the same reader in that case.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard !launched else { return }
            windowMode = "NSHostingController"
            let model = coordinator.session()
            // A headless hosting controller has no Finder launch event to wait for.
            model.finishStartup()
            let size = CGSize(width: 1280, height: 840)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable, .closable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: HostedReader(model: model, size: captureSize))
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

    private static func editSheet(in window: NSWindow) -> NSWindow? {
        if let sheet = window.attachedSheet { return sheet }
        guard CGMainDisplayID() == 0, CGSessionCopyCurrentDictionary() == nil else { return nil }
        return (window.delegate as? ReaderWindowDelegate)?.presentedSheet
    }

    private static func capture(_ window: NSWindow, to url: URL) throws -> Sample {
        guard let view = window.contentView, view.window === window else { throw Failure("未挂载阅读窗口") }
        view.layoutSubtreeIfNeeded()
        let layout = window.contentLayoutRect
        let rect = view.convert(layout, from: nil)
        guard let image = view.bitmapImageRepForCachingDisplay(in: rect), image.pixelsWide > 300,
              image.pixelsHigh > 200 else { throw Failure("无法创建窗口位图 · \(rect)") }
        view.cacheDisplay(in: rect, to: image)
        // Sheets are separate AppKit windows and are absent from the parent
        // view bitmap. Capture the mounted sheet at its actual screen position.
        if let sheet = editSheet(in: window), let content = sheet.contentView {
            content.layoutSubtreeIfNeeded()
            guard let layer = content.bitmapImageRepForCachingDisplay(in: content.bounds),
                  let context = NSGraphicsContext(bitmapImageRep: image) else { throw Failure("无法采集 Sheet") }
            content.cacheDisplay(in: content.bounds, to: layer)
            var frame = window.convertFromScreen(sheet.convertToScreen(content.convert(content.bounds, to: nil)))
            if window.attachedSheet == nil {
                frame.origin = CGPoint(x: layout.midX - frame.width / 2, y: layout.maxY - frame.height)
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            layer.draw(in: frame.offsetBy(dx: -layout.minX, dy: -layout.minY))
            NSGraphicsContext.restoreGraphicsState()
        }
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
        @discardableResult func shot(_ name: String, viewer: NSWindow? = nil, atlas: Bool = false) async throws -> Sample {
            try await Task.sleep(for: .milliseconds(140))
            let file = atlas ? "\(name).png" : "e2e-\(name).png"
            let sample = try capture(viewer ?? window, to: screenshots.appendingPathComponent(file))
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
            try await Task.sleep(for: .milliseconds(100))
            try await wait("按钮 \(id)") { ReaderAccessibility.element(id, in: window) != nil }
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
        func resize(_ width: CGFloat, _ height: CGFloat) async throws {
            let size = CGSize(width: width, height: height)
            captureSize.value = size
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(220))
            // Some full-size content views count the unified toolbar in the requested height.
            if window.styleMask.contains(.fullSizeContentView), let view = window.contentView,
               window.contentLayoutRect.height < height, view.bounds.height >= height {
                var frame = window.frame
                frame.size.height += height - window.contentLayoutRect.height
                window.setFrame(frame, display: true)
                try await Task.sleep(for: .milliseconds(220))
            }
            guard window.contentLayoutRect.size == size else {
                throw Failure("窗口内容尺寸不符，期望 \(size)，实际 \(window.contentLayoutRect.size)")
            }
        }
        func writeReport() throws { try JSONEncoder().encode(result).write(to: report, options: .atomic) }
        do {
            let config = try JSONDecoder().decode(Scenario.self, from: Data(contentsOf: scenario))
            let main = URL(fileURLWithPath: config.main).standardizedFileURL
            try FileManager.default.createDirectory(at: screenshots, withIntermediateDirectories: true)
            try await Task.sleep(for: .milliseconds(200))
            try await resize(1280, 840)
            if config.waveC == true {
                try await waveC(main: main, window: window, model: model, loaded: loaded, press: press,
                                input: typeText) { name, viewer in
                    passed(name)
                    try await shot(name, viewer: viewer, atlas: true)
                }
            } else if config.waveB == true {
                try await waveB(main: main, window: window, model: model, loaded: loaded, press: press,
                                input: typeText, resize: resize) { name, viewer in
                    passed(name)
                    try await shot(name, viewer: viewer, atlas: true)
                }
                try await resize(1280, 840)
            } else if config.launchOnly == true {
                passed("启动文件参数")
                try await wait("启动文件") { model.openURL != nil || model.error != nil }
                try await loaded(main)
                try await shot("launch")
            } else {
                guard let siblingPath = config.sibling, let query = config.query, !query.isEmpty else {
                    throw Failure("场景缺少兄弟文档或查找词")
                }
                let sibling = URL(fileURLWithPath: siblingPath).standardizedFileURL
                if model.document == nil && model.recentDocuments.isEmpty {
                    passed("首次打开")
                    try check(ReaderAccessibility.element("welcome.open", in: window) != nil, "缺少打开文档按钮")
                    try await shot("welcome")
                }
                passed("打开文档")
                model.open(main)
                try await loaded(main)
                guard let doc = model.document, doc.headings.count >= 2, let graph = model.diagrams.first else {
                    throw Failure("主文档缺少标题或图形")
                }
                try check(!model.showSidebar && model.effectiveColumnWidth == .reading, "阅读默认值错误")
                try check(window.representedURL == main, "窗口未关联文档")
                try await shot("document")
                let actions = window.toolbar?.items.map(\.itemIdentifier.rawValue).filter { $0.hasPrefix("reader.") }
                try check(actions == ["reader.sidebar", "reader.back", "reader.forward", "reader.find", "reader.theme", "reader.appearance"],
                          "默认工具栏不符，实际为 \(actions ?? [])")

                passed("专注阅读与退出")
                model.toggleFocusMode()
                try await shot("focus")
                model.handleEscape()
                try check(!model.isFocusMode && !model.showSidebar, "专注阅读未恢复")
                passed("大纲与文件切换")
                model.selectSidebar(.outline)
                try await shot("outline")
                let target = doc.headings[1].id
                try await press("outline.\(target)")
                try await wait("大纲定位") { model.anchor == target }
                let revisionBeforeSwitch = model.revision
                passed("⌘R 切换预览与源文并保持锚点")
                guard let line = model.sourceLine else { throw Failure("缺少标题对应的源行") }
                func togglePreview() throws {
                    let enabled = model.allowsReaderShortcuts && !model.busy
                    let shortcut = model.coordinator.commands.menuShortcut(for: .toggleSourcePreview,
                        enabled: enabled, textFocus: window.firstResponder is NSTextView)
                    try check(enabled && shortcut == KeyboardShortcut("r"), "⌘R 未绑定到切换预览")
                    guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                        timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "r",
                        charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15) else {
                        throw Failure("无法创建 ⌘R 事件")
                    }
                    if launched, windowMode == "WindowGroup", window.isKeyWindow {
                        try check(NSApp.mainMenu?.performKeyEquivalent(with: event) == true, "主菜单未响应 ⌘R")
                    } else if #available(macOS 14.4, *) {
                        // Hosted windows lack a scene menu. Exercise AppKit routing with the registered binding.
                        let menu = NSHostingMenu(rootView: Button(ActionID.toggleSourcePreview.title,
                            action: model.toggleSourcePreview).keyboardShortcut(shortcut))
                        menu.update()
                        try check(!window.performKeyEquivalent(with: event), "阅读窗口拦截了 ⌘R")
                        try check(menu.performKeyEquivalent(with: event), "菜单未响应 ⌘R")
                    } else {
                        model.toggleSourcePreview()
                    }
                }
                try togglePreview()
                let pane = model.sourcePane
                try await wait("源文锚点") { model.viewMode == .source && pane.visibleAnchor == line }
                try check(window.makeFirstResponder(pane.textView) && window.firstResponder === pane.textView,
                          "源文未取得焦点")
                try togglePreview()
                try await wait("回到预览") { model.viewMode == .reading && pane.window == nil }
                try check(model.anchor == target && model.revision == revisionBeforeSwitch, "切换预览后阅读位置改变")
                passed("侧栏切换保持位置")
                model.coordinator.workspace.add(main.deletingLastPathComponent())
                model.selectSidebar(.history)
                try await shot("history")
                model.selectSidebar(.files)
                try await wait("文件树") {
                    ReaderAccessibility.element("file.\(sibling.lastPathComponent)", in: window) != nil
                }
                try check(model.revision == revisionBeforeSwitch && model.anchor == target, "切换侧栏改变了正文")
                try await shot("files")
                try await press("file.\(sibling.lastPathComponent)")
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
                model.selectSidebar(.outline)

                passed("快速打开")
                model.commandPalette = true
                let empty = try await typeText("no-such-file-zzzz", in: "quick.input")
                try await wait("无匹配") { ReaderAccessibility.element("quick.empty", in: window) != nil }
                empty.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                try check(model.commandPalette && model.anchor == target, "空结果误打开文件")
                try await shot("quick-empty")
                let editor = try await typeText(sibling.lastPathComponent, in: "quick.input")
                try await wait("找到最近文档") { ReaderAccessibility.element("quick.item.0", in: window) != nil }
                try await shot("quick")
                editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                try await wait("打开相邻文档") { !model.commandPalette && model.openURL == sibling }
                try await loaded(sibling)
                model.back()
                try await loaded(main)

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
                model.toggleOutline()
                try await Task.sleep(for: .milliseconds(120))
                model.navigate(graph.id)
                try await Task.sleep(for: .milliseconds(180))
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
                try await shot("node")
                passed("固定与取消固定")
                try await press("diagram.pin")
                try await wait("固定图同步") { model.pinnedBlockID == graph.id && canvas(true)?.selected == "A" }
                try await press("diagram.down.B")
                try await wait("下游节点 B") { state.selectedNode == "B" && canvas(true)?.selected == "B" }
                try await shot("pinned")
                try await press("diagram.unpin")
                try await wait("取消固定") { model.pinned == nil }

                passed("跟随系统与 IDE 主题")
                model.navigate(doc.headings[0].id)
                var samples: [Paper: Sample] = [:]
                let fixed = Paper.lightThemes + Paper.darkThemes
                for (index, paper) in ([Paper.system] + fixed).enumerated() {
                    model.paperOverride = paper
                    samples[paper] = try await shot("paper-\(index)")
                    try check(model.effectivePaper == paper && model.preferences.defaultPaper == .system, "主题切换失败")
                }
                try check(Set(fixed.compactMap { samples[$0]?.digest }).count == fixed.count, "固定主题截图重复或缺失")
                guard let light = Paper.lightThemes.compactMap({ samples[$0]?.meanLuma }).min(),
                      let dark = Paper.darkThemes.compactMap({ samples[$0]?.meanLuma }).max() else {
                    throw Failure("缺少主题截图")
                }
                try check(light - dark >= 60, "浅色与深色主题亮度差不足 · \(light), \(dark)")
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
                try check(model.reloadNotice?.message == "外部修改已重新读取", "缺少更新提示")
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

    private static func waveC(main: URL, window: NSWindow, model: ReaderModel,
                              loaded: (URL) async throws -> Void, press: (String) async throws -> Void,
                              input: (String, String) async throws -> NSTextView,
                              capture: (String, NSWindow?) async throws -> Void) async throws {
        let folder = main.deletingLastPathComponent()
        for name in ["storage.md", "quota-analysis.md", "overview.md"] {
            model.recents.add(folder.appendingPathComponent(name))
        }
        model.recents.add(main, heading: "2 资源关系")
        model.showEmptyOpen = false
        try await wait("继续阅读") { ReaderAccessibility.element("welcome.resume", in: window) != nil }
        try await capture("02-resume", nil)
        try await press("welcome.resume")
        try await loaded(main)
        try await Task.sleep(for: .milliseconds(360))
        model.dropCount = 2
        try await capture("37-drop-open", nil)
        model.dropCount = 0
        model.coordinator.workspace.add(folder)
        model.selectSidebar(.folderSearch)
        _ = try await input("ResourceRef", "folder.input")
        try await wait("文件夹查找结果") { ReaderAccessibility.element("folder.result.0", in: window) != nil }
        try await capture("39-folder-find", nil)
        model.toggleOutline()
        model.setViewMode(.source)
        let pane = model.sourcePane
        try await wait("只读源文") { pane.window === window && !pane.textView.isEditable && pane.textView.textLayoutManager != nil }
        try await capture("23-source", nil)
        try await press("source.begin")
        try await wait("分栏编辑") { pane.window === window && pane.textView.isEditable && model.viewMode == .split }
        let original = try Data(contentsOf: main)
        let selection = (pane.textView.string as NSString).range(of: "集群树")
        guard selection.location != NSNotFound, window.makeFirstResponder(pane.textView) else {
            throw Failure("无法选择第 12 行")
        }
        pane.textView.setSelectedRange(selection)
        pane.textView.insertText("集群目录", replacementRange: pane.textView.selectedRange())
        try await wait("预览当前版本") { model.isDirty && !model.previewPending }
        guard window.isDocumentEdited, model.caretLine == 12 else {
            throw Failure("编辑标志 \(window.isDocumentEdited)，光标第 \(model.caretLine) 行")
        }
        guard try Data(contentsOf: main) == original else { throw Failure("输入时写入了磁盘") }
        try await capture("24-edit-split", nil)
        try (original + Data("\n外部修改\n".utf8)).write(to: main, options: .atomic)
        try await wait("监听外部写入") { model.editPrompt == .conflict }
        try await wait("冲突面板") { editSheet(in: window)?.isVisible == true }
        try await capture("25-edit-conflict", nil)
        guard let conflict = editSheet(in: window), ReaderAccessibility.press("conflict.keep", in: conflict) else {
            throw Failure("未能选择继续编辑")
        }
        try await wait("冲突保留") { editSheet(in: window) == nil && model.externalConflict && model.isDirty }
        window.performClose(nil)
        try await wait("关闭拦截") { model.editPrompt == .unsaved && editSheet(in: window) != nil }
        try await capture("26-save-sheet", nil)
        guard let unsaved = editSheet(in: window), ReaderAccessibility.press("unsaved.cancel", in: unsaved) else {
            throw Failure("未能取消关闭")
        }
        try await wait("关闭已取消") { editSheet(in: window) == nil && model.isDirty && model.window === window }
        let copy = folder.appendingPathComponent("副本.md")
        model.selectDestination = { _ in copy }
        model.save()
        try await wait("保存仍检查冲突") { model.editPrompt == .conflict }
        model.respondToConflict(.copy)
        model.selectDestination = nil
        guard !model.isDirty, model.isEditing, try Data(contentsOf: copy) == Data(model.sourceText.utf8),
              try Data(contentsOf: main) == original + Data("\n外部修改\n".utf8) else { throw Failure("副本校验失败") }
        let settings = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 716, height: 680),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
        settings.isReleasedWhenClosed = false
        defer { settings.close() }
        let recorder = ShortcutRecorder(registry: model.coordinator.commands)
        settings.contentViewController = NSHostingController(rootView:
            ReaderSettings(coordinator: model.coordinator, recorder: recorder).environment(\.accessibilityEnabled, true))
        settings.setContentSize(NSSize(width: 716, height: 680))
        settings.orderFrontRegardless()
        let pages: [(SettingsPane, String)] = [(.general, "30-settings-general"), (.reading, "31-settings-reading"),
            (.diagrams, "32-settings-diagrams"), (.editing, "33-settings-edit"),
            (.shortcuts, "34-settings-shortcuts"), (.storage, "35-settings-storage")]
        for (pane, name) in pages {
            model.coordinator.settingsPane = pane
            try await Task.sleep(for: .milliseconds(200))
            if pane == .shortcuts {
                recorder.start(.quickOpen)
                recorder.receive(KeyboardShortcut("f"))
                try await wait("录制冲突") { ReaderAccessibility.element("settings.shortcuts.warning", in: settings) != nil }
            }
            try await capture(name, settings)
        }
    }

    private static func waveB(main: URL, window: NSWindow, model: ReaderModel,
                              loaded: (URL) async throws -> Void, press: (String) async throws -> Void,
                              input: (String, String) async throws -> NSTextView,
                              resize: (CGFloat, CGFloat) async throws -> Void,
                              capture: (String, NSWindow?) async throws -> Void) async throws {
        func view<T: NSView>(_ type: T.Type, in root: NSView?) -> T? {
            guard let root else { return nil }
            if let target = root as? T { return target }
            for child in root.subviews {
                if let match = view(type, in: child) { return match }
            }
            return nil
        }
        func canvas() -> DiagramCanvasView? { view(DiagramCanvasView.self, in: window.contentView) }
        func element(_ id: String) -> AnyObject? { ReaderAccessibility.element(id, in: window) }
        func open(_ filename: String) async throws {
            let file = main.deletingLastPathComponent().appendingPathComponent(filename)
            model.open(file)
            try await loaded(file)
        }
        await renderGate.hold(true)
        model.open(main)
        try await loaded(main)
        try await wait("绘制占位") { element("diagram.loading") != nil }
        try await capture("20-diagram-loading", nil)
        await renderGate.hold(false)
        try await wait("原文矢量图") { canvas()?.geometry != nil }
        model.beginSearch()
        _ = try await input("资源", "search.input")
        try await wait("七个匹配") { model.hitCount == 7 }
        try await press("search.next")
        try await press("search.next")
        try await wait("当前命中") { model.searchStatus == "3 / 7" }
        try await capture("10-find", nil)
        let origin = model.scrollView?.contentView.bounds.origin
        _ = try await input("unmatched", "search.input")
        try await wait("零匹配") { model.hasNoMatches && element("search.next")?.isAccessibilityEnabled?() == false }
        try await capture("11-find-empty", nil)
        try await press("search.done")
        try await wait("关闭查找") { !model.search }
        guard model.scrollView?.contentView.bounds.origin == origin else { throw Failure("关闭查找时正文移动") }

        model.goToBoundary(end: false)
        model.columnWidthOverride = .technical
        model.changeFont(4)
        try await wait("正文缩放") { element("reader.zoomHUD") != nil }
        try await capture("13-zoom", nil)
        model.resetDocumentAppearance()
        try await resize(560, 420)
        try await wait("字号反馈消失") { element("reader.zoomHUD") == nil }
        try await capture("27-narrow-560", nil)
        try await resize(1280, 840)
        try await wait("图形已就绪") { canvas()?.geometry != nil }
        guard let graph = canvas(), let block = model.diagrams.first else { throw Failure("未找到流程图") }
        let original = graph.convert(graph.visibleRect, to: nil)
        // Click or focus to reveal tools without changing the canvas geometry.
        graph.onDeselect?()
        try await wait("图内浮条") { element("diagram.expand") != nil }
        guard original == graph.convert(graph.visibleRect, to: nil) else { throw Failure("图内浮条移动了画布") }
        try await capture("16-diagram-hover", nil)
        graph.onNode?("P")
        try await press("diagram.expand")
        try await wait("独立图窗") {
            DiagramWindowController.active(for: model)?.presentation.result?.data != nil
        }
        guard let controller = DiagramWindowController.active(for: model), let detail = controller.window,
              window.attachedSheet == nil, detail.tabbingMode == .disallowed else { throw Failure("图窗未独立") }
        try await capture("17-diagram-window", detail)
        controller.close()
        try await press("diagram.pin")
        try await wait("固定图形") { model.pinnedBlockID == block.id && element("diagram.inspector") != nil }
        model.clearDiagramFocus()
        window.appearance = NSAppearance(named: .darkAqua)
        model.paperOverride = .githubDark
        try await Task.sleep(for: .milliseconds(320))
        try await capture("18-pin-inspector", nil)
        window.appearance = nil
        model.paperOverride = .githubLight
        model.selectSidebar(.outline)
        try await resize(840, 640)
        try await wait("窄窗上下对照") { element("diagram.pinned.expand") != nil }
        try await capture("28-narrow-pin-840", nil)
        try await press("diagram.unpin")
        model.toggleOutline()
        try await resize(1280, 840)
        try await open("diagnostic.md")
        try await wait("局部诊断") { element("diagram.retry") != nil }
        try await capture("19-diagram-fallback", nil)
        try await open("quota-analysis.md")
        try await capture("15-rich-blocks", nil)
        try await open("worker.log")
        model.goToLine()
        let field = try await input("18020", "plain.goto")
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await wait("日志第 18020 行") {
            guard let pane = model.scrollView?.superview as? PlainTextPane else { return false }
            return pane.firstVisibleLine == 18020
        }
        try await capture("14-plain-log", nil)
    }
}
#endif
