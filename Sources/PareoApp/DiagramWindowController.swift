#if os(macOS)
import AppKit
import SwiftUI
import PareoCore

// No app-wide event monitor. These equivalents are confined to this window's
// responder chain and never mutate the parent reader's font size.
private final class DiagramWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        guard let screen else { return frameRect }
        return super.constrainFrameRect(frameRect, to: screen)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, attachedSheet == nil,
           let controller = windowController as? DiagramWindowController, controller.handle(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        (windowController as? DiagramWindowController)?.escape()
    }
}

@MainActor final class DiagramWindowController: NSWindowController, NSWindowDelegate {
    private enum Key: Hashable {
        case document(UUID, String, UUID)
        case standalone(ObjectIdentifier)
    }
    private static var openWindows: [Key: DiagramWindowController] = [:]
    private let key: Key
    private weak var model: ReaderModel?
    private weak var parent: NSWindow?
    private weak var origin: DiagramPresentation?
    private let originalAnchor: String?
    private var returningFocus = true
    let presentation: DiagramPresentation

    @discardableResult
    static func present(source: String, title: String, origin: DiagramPresentation,
                        context: DiagramContext? = nil, paper: Paper = .system,
                        board: NSPasteboard? = .general, options: DiagramOptions = .init(),
                        onPin: (() -> Void)? = nil) -> DiagramWindowController {
        let key: Key = context.map { .document($0.model.id, $0.block.id, $0.model.revision) }
            ?? .standalone(ObjectIdentifier(origin))
        if let controller = openWindows[key] {
            if controller.origin !== origin { controller.origin?.setExpanded(false) }
            controller.origin = origin
            controller.window?.makeKeyAndOrderFront(nil)
            return controller
        }
        let controller = DiagramWindowController(key: key, title: title, origin: origin, model: context?.model)
        openWindows[key] = controller
        let initialFrame = controller.window?.frame
        if let context {
            controller.window?.contentView = NSHostingView(rootView: SessionDiagramDetail(
                model: context.model, block: context.block, state: controller.presentation, board: board)
                .environment(\.accessibilityEnabled, true))
        } else {
            controller.window?.contentView = NSHostingView(rootView: DiagramDetail(source: source, state: origin,
                paper: paper, board: board, options: options, detail: controller.presentation, onPin: onPin)
                .environment(\.accessibilityEnabled, true))
        }
        if let initialFrame { controller.window?.setFrame(initialFrame, display: false) }
        controller.window?.makeKeyAndOrderFront(nil)
        return controller
    }

    private init(key: Key, title: String, origin: DiagramPresentation, model: ReaderModel?) {
        self.key = key
        self.origin = origin
        self.model = model
        self.originalAnchor = model?.anchor
        self.parent = model?.window ?? NSApp.keyWindow
        self.presentation = origin.detailPresentation()
        let frame = NSRect(x: 0, y: 0, width: 1050, height: 666)
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        let window = DiagramWindow(contentRect: NSWindow.contentRect(forFrameRect: frame, styleMask: style),
                                   styleMask: style, backing: .buffered, defer: false)
        window.tabbingMode = .disallowed
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 680, height: 480)
        window.title = title
        window.identifier = NSUserInterfaceItemIdentifier("diagram.window")
        super.init(window: window)
        window.delegate = self
        if let parent {
            window.setFrameOrigin(NSPoint(x: parent.frame.midX - frame.width / 2, y: parent.frame.midY - frame.height / 2))
            if let screen = parent.screen {
                window.setFrame(window.constrainFrameRect(window.frame, to: screen), display: false)
            }
            NotificationCenter.default.addObserver(self, selector: #selector(parentWillClose),
                                                    name: NSWindow.willCloseNotification, object: parent)
        } else { window.center() }
        if model?.preferences.diagramWindowPosition == .rememberPosition {
            window.setFrameAutosaveName("Pareo.Diagram")
        }
    }

    required init?(coder: NSCoder) { nil }

    static func active(for model: ReaderModel) -> DiagramWindowController? {
        let windows = openWindows.values.filter { $0.model === model && $0.window?.isVisible == true }
        return windows.first { $0.window?.isKeyWindow == true } ?? windows.first
    }

    static func closeAll(for model: ReaderModel) {
        for item in openWindows.values.filter({ $0.model === model }) { item.parentWillClose() }
    }

    @objc private func parentWillClose() {
        returningFocus = false
        close()
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self)
        Self.openWindows[key] = nil
        origin?.setExpanded(false)
        guard returningFocus, let parent else { return }
        parent.makeKeyAndOrderFront(nil)
        // Reading can continue while the diagram window is open. In that case
        // restoring the previous responder would scroll away from the new text.
        if model?.anchor == originalAnchor { origin?.requestFocus() }
    }

    func escape() {
        if presentation.showingNodes { presentation.showingNodes = false }
        else { close() }
    }

    func zoom(_ step: Int) {
        if step == 0 { presentation.actualSize() }
        else { presentation.zoom(Double(step) * 0.25) }
    }

    fileprivate func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty && event.keyCode == 53 {
            guard (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
            escape()
            return true
        }
        guard !presentation.showingNodes, let key = event.charactersIgnoringModifiers?.first else { return false }
        var modifiers = EventModifiers()
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        for (id, delta) in [(ActionID.zoomIn, 1), (.zoomOut, -1), (.actualSize, 0)] {
            let shortcut = model.map { $0.coordinator.commands.shortcut(for: id) } ?? id.defaultShortcut
            let alternate = id == .zoomIn && shortcut == id.defaultShortcut && (key == "=" || key == "+") &&
                (flags == .command || flags == [.command, .shift])
            if alternate || (shortcut?.key.character == key && shortcut?.modifiers == modifiers) {
                zoom(delta)
                return true
            }
        }
        return false
    }
}

private struct SessionDiagramDetail: View {
    @ObservedObject var model: ReaderModel
    let block: Block
    let state: DiagramPresentation
    let board: NSPasteboard?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let paper: Paper = model.effectivePaper == .system ? (scheme == .dark ? .night : .white) : model.effectivePaper
        DiagramDetail(source: block.text, state: state, query: model.search ? model.query : "",
                      paper: paper, board: board, options: model.effectiveDiagramOptions,
                      detail: state, isPinned: model.pinnedBlockID == block.id, onPin: { model.togglePin(block) })
            .diagramContext(model: model, block: block)
    }
}

struct DiagramDetail: View {
    let source: String
    @StateObject private var detail: DiagramPresentation
    let query: String
    let paper: Paper
    let board: NSPasteboard?
    let options: DiagramOptions
    let isPinned: Bool
    let onPin: (() -> Void)?

    init(source: String, state: DiagramPresentation, query: String = "", paper: Paper = .system,
         board: NSPasteboard? = .general, options: DiagramOptions = .init(), detail: DiagramPresentation? = nil,
         isPinned: Bool = false, onPin: (() -> Void)? = nil) {
        self.source = source
        self.query = query
        self.paper = paper
        self.board = board
        self.options = options
        self.isPinned = isPinned
        self.onPin = onPin
        _detail = StateObject(wrappedValue: detail ?? state.detailPresentation())
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            DiagramViewport(source: source, state: detail, query: query, fill: true,
                            paper: paper, board: board, options: options) { EmptyView() }
                .background(paper.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(paper.rule).allowsHitTesting(false) }
                .contextMenu {
                    Button("复制源码") { detail.copy(source, to: board) }
                    Button("重新绘制", action: detail.retry)
                }
                .padding(.horizontal, 39).padding(.top, 16)
            HStack {
                Button {
                    detail.showingNodes = true
                } label: {
                    if let node = detail.selected {
                        Text("已选 \(node.label) · \(detail.upstream.count) 个上游 / \(detail.downstream.count) 个下游")
                    } else {
                        Label("选择节点", systemImage: "chevron.down").labelStyle(.titleAndIcon)
                    }
                }
                .buttonStyle(.plain).accessibilityIdentifier("diagram.nodes")
                .disabled(detail.result?.nodes.isEmpty != false)
                .popover(isPresented: $detail.showingNodes) { DiagramNodeList(state: detail) }
                Spacer()
                Text("滚动平移 · 双指缩放").font(.system(size: 12))
            }
            .foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 39).frame(height: 56)
        }.background(Color(nsColor: .windowBackgroundColor))
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Group {
                Button { detail.zoom(-0.25) } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                    .accessibilityLabel("缩小图形").help("缩小图形").disabled(detail.scale <= 0.25)
                    .accessibilityIdentifier("diagram.zoomOut")
                Button("\(Int((detail.scale * 100).rounded()))%") { detail.actualSize() }
                    .buttonStyle(.plain).monospacedDigit().frame(width: 48)
                    .accessibilityIdentifier("diagram.actualSize").help("实际大小")
                Button { detail.zoom(0.25) } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                    .accessibilityLabel("放大图形").help("放大图形").disabled(detail.scale >= 4)
                    .accessibilityIdentifier("diagram.zoomIn")
                Button(action: detail.fit) { Text("适宽").frame(width: 50) }.accessibilityIdentifier("diagram.fit")
            }.disabled(detail.showSource || detail.result?.data == nil)
            Picker("图形布局", selection: $detail.automatic) {
                Text("作者方向").tag(false)
                Text("自动布局").tag(true)
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            .accessibilityElement(children: .contain).accessibilityIdentifier("diagram.layout")
            Spacer(minLength: 0)
            if let onPin {
                Button(isPinned ? "取消固定" : "固定对照", systemImage: isPinned ? "pin.fill" : "pin", action: onPin)
                    .labelStyle(.iconOnly).buttonStyle(.plain).accessibilityIdentifier("diagram.pin")
                    .help(isPinned ? "取消固定" : "固定对照")
            }
            Button(action: detail.toggleSource) { Text(detail.showSource ? "查看图形" : "查看源码").frame(width: 78) }
                .accessibilityIdentifier("diagram.source")
                .disabled(detail.result?.data == nil)
        }.padding(.horizontal, 22).frame(height: 41)
    }
}
#endif
