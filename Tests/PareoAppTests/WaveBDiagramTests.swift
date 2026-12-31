#if os(macOS)
import AppKit
import SwiftUI
import Testing
import PareoCore
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveBDiagramTests {
    private let source = "flowchart LR\nA[Start] --> B[End]"

    private actor RenderGate {
        private var blocked = true
        private(set) var count = 0
        func wait() async {
            count += 1
            while blocked && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
        }
        func release() { blocked = false }
    }

    private func mount<V: View>(_ view: V, size: CGSize = .init(width: 820, height: 450)) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: view.frame(width: size.width, height: size.height).environment(\.accessibilityEnabled, true))
        window.setContentSize(size)
        window.orderFrontRegardless()
        return window
    }

    private func wait(_ label: String, for ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(ready(), "\(label)")
    }

    private func canvas(_ window: NSWindow, pinned: Bool = false) -> DiagramCanvasView? {
        func find(_ view: NSView) -> DiagramCanvasView? {
            if let value = view as? DiagramCanvasView,
               value.accessibilityIdentifier() == (pinned ? "diagram.pinned.canvas" : "diagram.canvas") { return value }
            for child in view.subviews { if let match = find(child) { return match } }
            return nil
        }
        return window.contentView.flatMap(find)
    }

    @Test func inlineDiagramUsesFullHeightAndToolsDoNotMoveCanvas() async throws {
        let gate = RenderGate()
        defer { Task { await gate.release() } }
        let cache = DiagramCache(beforeRender: { await gate.wait() })
        let state = DiagramPresentation(cache: cache, zoomPolicy: .reader)
        let tall = "flowchart TD\nA --> B --> C --> D --> E --> F --> G"
        let window = mount(ScrollView {
            DiagramCard(source: tall, onPin: {}, state: state, paper: .githubLight)
            Text("正文继续").accessibilityIdentifier("following")
        }, size: CGSize(width: 820, height: 800))
        defer { window.close() }
        func element(_ id: String) -> AnyObject? { ReaderAccessibility.element(id, in: window) }
        try await wait("异步占位") { element("diagram.loading") != nil }
        try await wait("窗口布局") {
            guard let frame = element("following")?.accessibilityFrame?() else { return false }
            return window.contentView?.bounds.width == 820 && abs(frame.midX - window.frame.midX) <= 1
        }
        await gate.release()
        try await wait("矢量图") { canvas(window)?.geometry != nil }
        let resting = element("diagram.controls") == nil
        #expect(resting)
        let graph = try #require(canvas(window))
        let scroll = try #require(graph.enclosingScrollView)
        try await wait("完整图高") {
            graph.pageSize.height > 280 && abs(scroll.contentSize.height - graph.pageSize.height) < 1
        }
        #expect(element("diagram.title") == nil)
        let frame = graph.convert(graph.visibleRect, to: nil)
        let paragraph = try #require(element("following")?.accessibilityFrame?())
        state.requestFocus()
        try await wait("聚焦显示局部工具") { element("diagram.expand") != nil }
        for id in ["diagram.pin", "diagram.more", "copy.diagram"] { #expect(element(id) != nil, "\(id)") }
        #expect(graph.convert(graph.visibleRect, to: nil) == frame)
        #expect(element("following")?.accessibilityFrame?() == paragraph)
        #expect(await gate.count == 1)
    }

    @Test func diagnosticsRetryOnlyOneCacheEntry() async throws {
        let gate = RenderGate()
        await gate.release()
        let cache = DiagramCache(beforeRender: { await gate.wait() })
        let other = DiagramRequest(source: source, dark: false, width: 800, automatic: true, palette: .auto)
        _ = await cache.render(other)
        let state = DiagramPresentation(cache: cache, zoomPolicy: .reader)
        let window = mount(DiagramCard(source: "not a diagram", state: state, paper: .githubLight))
        defer { window.close() }
        try await wait("诊断卡片") { ReaderAccessibility.element("diagram.retry", in: window) != nil }
        #expect(state.result?.data == nil && state.result?.diagnostics.isEmpty == false)
        #expect(canvas(window) == nil)
        let initial = await gate.count
        try #require(ReaderAccessibility.press("diagram.retry", in: window))
        try await wait("原块重新绘制") { state.retryRequest == nil && state.result?.diagnostics.isEmpty == false }
        #expect(await gate.count == initial + 1)
        #expect(cache.cached(other)?.data != nil)
    }

    @Test func pinNodeListSynchronizes() async throws {
        let suite = "pareo.diagram." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = ReaderModel(defaults: defaults, cache: DiagramCache())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        try "# 标题\n\n```mermaid\n\(source)\n```".write(to: url, atomically: true, encoding: .utf8)
        let window = mount(ReaderWindow(model: model), size: .init(width: 1280, height: 840))
        defer { window.close() }
        model.open(url)
        try await wait("内联") { canvas(window)?.geometry != nil }
        let block = try #require(model.diagrams.first)
        let state = model.diagramState(for: block)
        canvas(window)?.onNode?("B")
        model.pin(block)
        try await wait("固定") { canvas(window, pinned: true)?.selected == "B" }
        try await wait("上游入口") { ReaderAccessibility.element("diagram.up.A", in: window) != nil }
        #expect(ReaderAccessibility.press("diagram.up.A", in: window))
        #expect(state.selectedNode == "A")
        model.performDiagramAction(.diagramExpand)
        try await wait("绑定图窗") { DiagramWindowController.active(for: model) != nil }
        let other = url.deletingPathExtension().appendingPathExtension("txt")
        defer { try? FileManager.default.removeItem(at: other) }
        try "下一份文档".write(to: other, atomically: true, encoding: .utf8)
        model.open(other)
        try await wait("切换文档自动关闭图窗") {
            model.openURL == other && DiagramWindowController.active(for: model) == nil
        }
    }

    @Test func panSurvivesStackedWidthAndKeyboardZoom() async throws {
        _ = NSApplication.shared
        let chart = await DiagramCache().render("flowchart LR\nA --> B --> C --> D --> E", dark: false, automatic: false)
        let scroll = DiagramScrollView(frame: CGRect(x: 0, y: 0, width: 320, height: 220))
        func surface(_ scale: Double) -> DiagramSurface {
            DiagramSurface(result: chart, scale: scale, canvas: .white, selected: nil, query: "",
                           onNode: { _ in }, onZoom: { _ in }, embeddedInPin: true)
        }
        scroll.configure(surface(1))
        scroll.canvas.scroll(CGPoint(x: 80, y: 0))
        let origin = scroll.documentVisibleRect.minX
        try #require(origin > 0)
        scroll.setFrameSize(NSSize(width: 800, height: 234))
        scroll.setFrameSize(NSSize(width: 320, height: 220))
        #expect(abs(scroll.documentVisibleRect.minX - origin) <= 1)
        let center = scroll.documentVisibleRect.midX
        scroll.configure(surface(1.5))
        #expect(abs(scroll.documentVisibleRect.midX / 1.5 - center) <= 1)
    }

    @Test func independentWindowKeyRoutingAndCancellation() async throws {
        let parent = mount(Text("原文"))
        defer { parent.close() }
        let suite = "pareo.diagram." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = ReaderModel(defaults: defaults, cache: DiagramCache())
        model.window = parent
        model.preferences.diagramWindowPosition = .center
        let doc = Reader.parse("# 标题\n\n```mermaid\n\(source)\n```")
        let block = try #require(doc.blocks.first { $0.kind == .diagram })
        let context = DiagramContext(model: model, block: block)
        let origin = DiagramPresentation(cache: model.cache, zoomPolicy: .reader)
        origin.setExpanded(true)
        let controller = DiagramWindowController.present(source: source, title: context.title,
                                                         origin: origin, context: context)
        defer { controller.close() }
        let window = try #require(controller.window)
        #expect(window.tabbingMode == .disallowed && parent.attachedSheet == nil)
        #expect(window.minSize == NSSize(width: 680, height: 480))
        #expect(window.frame.size == NSSize(width: 1050, height: 666))
        try await wait("独立图窗矢量图") { canvas(window)?.result?.data != nil }
        let initialFont = model.effectiveFontSize
        func press(_ key: String) throws {
            let esc = key == "\u{1b}"
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: esc ? [] : .command, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false,
                keyCode: esc ? 53 : 0))
            try #require(window.performKeyEquivalent(with: event))
        }
        let state = controller.presentation
        #expect(state.scale == 1.8)
        state.zoom(-10)
        #expect(state.scale == 0.25)
        state.zoom(10)
        #expect(state.scale == 4)
        try press("0")
        #expect(state.scale == 1)
        try press("+")
        try press("=")
        #expect(state.scale == 1.5)
        try press("-")
        #expect(state.scale == 1.25)
        #expect(model.effectiveFontSize == initialFont && origin.scale == 1)
        state.showingNodes = true
        try press("\u{1b}")
        #expect(!state.showingNodes && origin.expanded)
        try press("\u{1b}")
        #expect(!origin.expanded && !window.isVisible)
    }

    @Test func cacheIdentityLabelProtectionAndCanvasSearch() async throws {
        _ = NSApplication.shared
        let request: (Paper) -> DiagramRequest = { paper in
            DiagramRequest(source: source, dark: paper.isDarkTheme, width: 256, automatic: false,
                           palette: .auto, paper: paper)
        }
        let keys = [Paper.githubLight, .solarizedLight, .githubDark].map(request)
        #expect(Set(keys.map(\.filename)).count == 3)
        #expect(Set(keys.map { $0.theme.fingerprint }).count == 3)
        let state = DiagramPresentation(cache: DiagramCache(), automatic: false, zoomPolicy: .reader)
        state.resize(90)
        await state.load(request(.solarizedLight))
        let chart = try #require(state.result)
        let width = try #require(chart.pageWidth)
        #expect(state.scale * width <= 90)
        state.resize(32)
        #expect(state.scale * width <= 32 && state.scale < 0.25)
        state.fitPolicy = .protectLabels
        #expect(state.scale * 12 >= 14)
        state.fit()
        #expect(state.scale * width <= 32)
        let view = DiagramCanvasView()
        view.configure(chart, scale: 1, canvas: .white, selected: nil, query: "start",
                       searchOptions: .init(caseSensitive: true))
        #expect(view.matches.isEmpty)
        view.configure(chart, scale: 1, canvas: .white, selected: nil, query: "Start",
                       searchOptions: .init(wholeWord: true), currentHit: 0)
        #expect(view.matches == ["A"] && view.currentNode == "A")
    }
}
#endif
