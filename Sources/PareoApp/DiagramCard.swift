#if os(macOS)
import AppKit
import SwiftUI
import PareoCore

struct DiagramContext {
    let model: ReaderModel
    let block: Block
    let title: String
    let number: Int
    let focused: Bool
    let searchOptions: SearchOptions
    let currentHit: Int?

    @MainActor init(model: ReaderModel, block: Block) {
        self.model = model
        self.block = block
        number = (model.diagrams.firstIndex { $0.id == block.id } ?? 0) + 1
        let heading = model.document?.headings.last { $0.line < block.line }?.text
        title = Self.caption(source: block.text, number: number, fallback: heading)
        focused = model.focusedDiagram?.id == block.id
        searchOptions = model.searchOptions
        currentHit = model.selection.flatMap { model.search && $0.id == block.id ? $0.occurrence : nil }
    }

    static func caption(source: String, number: Int, fallback: String?) -> String {
        let lines = source.prefix(2048).split(whereSeparator: \.isNewline)
        let key = lines.first == "---" ? "title:" : "title "
        let title = lines.prefix(12).first(where: { $0.hasPrefix(key) })?.dropFirst(key.count)
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'")))
        let label = title.flatMap { $0.isEmpty ? nil : $0 } ?? fallback ?? "Mermaid"
        return "图 \(number) · \(label)"
    }
}

extension EnvironmentValues {
    @Entry var diagramContext: DiagramContext? = nil
}

extension View {
    @MainActor func diagramContext(model: ReaderModel, block: Block) -> some View {
        environment(\.diagramContext, DiagramContext(model: model, block: block))
    }
}

private struct StandaloneDiagram<Content: View>: View {
    private var defaults = LegacyDiagramDefaults()
    @ViewBuilder let content: (DiagramOptions) -> Content

    fileprivate init(@ViewBuilder content: @escaping (DiagramOptions) -> Content) {
        self.content = content
    }

    var body: some View { content(DiagramOptions(layout: defaults.layout)) }
}

struct DiagramCard: View {
    let source: String
    let onPin: (() -> Void)?
    let query: String
    let fill: Bool
    let paper: Paper
    let isPinned, embeddedInPin: Bool
    let board: NSPasteboard?
    @StateObject private var state: DiagramPresentation
    let options: DiagramOptions?
    let onFocus: ((DiagramPresentation) -> Void)?
    private let usesDefault: Bool
    @Environment(\.diagramContext) private var context
    @State private var hovered = false
    @State private var selected = false
    @FocusState private var focused: Bool
    @State private var keyboardFocus = false

    init(source: String, onPin: (() -> Void)? = nil, state: DiagramPresentation? = nil,
         query: String = "", fill: Bool = false, shared: DiagramSharedState? = nil,
         cache: DiagramCache = .shared, paper: Paper = .system, isPinned: Bool = false,
         embeddedInPin: Bool = false, board: NSPasteboard? = .general, options: DiagramOptions? = nil,
         onFocus: ((DiagramPresentation) -> Void)? = nil) {
        self.options = options
        self.onFocus = onFocus
        self.source = source
        self.onPin = onPin
        self.query = query
        self.fill = fill
        self.paper = paper
        self.isPinned = isPinned || embeddedInPin
        self.embeddedInPin = embeddedInPin
        self.board = board
        self.usesDefault = state == nil
        _state = StateObject(wrappedValue: state ?? DiagramPresentation(
            cache: cache, automatic: options?.layout != .author, shared: shared, zoomPolicy: .reader))
    }

    var body: some View {
        if let options { content(options) }
        else { StandaloneDiagram { content($0) } }
    }

    private var title: String {
        context?.title ?? DiagramContext.caption(source: source, number: 1, fallback: nil)
    }

    private func select() {
        if context == nil { selected = true }
        onFocus?(state)
    }

    private func expand() {
        select()
        state.setExpanded(true)
    }

    private func content(_ options: DiagramOptions) -> some View {
        let active = hovered || (context?.focused ?? (keyboardFocus || selected)) || state.showingNodes
        return DiagramViewport(source: source, state: state, query: query, fill: fill, paper: paper,
                               board: board, options: options, embeddedInPin: embeddedInPin,
                               caption: title, active: active, onFocus: select, onExpand: expand) {
            floatingTools
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: focused) { _, value in
            if value {
                // SwiftUI can choose the first focusable view automatically on
                // mount. That is not a user selection of the first diagram.
                guard NSApp.currentEvent?.type == .keyDown || keyboardFocus || NSWorkspace.shared.isVoiceOverEnabled
                else { focused = false; return }
                keyboardFocus = true
                onFocus?(state)
            } else if keyboardFocus {
                keyboardFocus = false
                if context?.focused == true && !state.expanded && !state.showingNodes {
                    context?.model.clearDiagramFocus()
                }
            }
        }
        .onChange(of: context?.focused) { _, value in
            if value == false && focused { focused = false }
        }
        .onChange(of: state.focusRequest) { _, _ in
            keyboardFocus = true
            focused = true
            onFocus?(state)
        }
        .onHover { hovered = $0 }
        .onAppear { if usesDefault { state.applyDefault(options.layout, reset: false) } }
        .contextMenu { actions }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("diagram.inline")
        .accessibilityAction(named: "独立窗口查看", expand)
        .accessibilityAction(named: Text(isPinned ? "取消固定" : "固定对照")) { onPin?() }
        .accessibilityAction(named: "复制源码") { state.copy(source, to: board) }
        .accessibilityAction(named: "追踪节点") { state.showingNodes = true }
        .popover(isPresented: $state.showingNodes) { DiagramNodeList(state: state) }
        .onChange(of: state.expansionRequest) { _, _ in
            if state.expanded {
                DiagramWindowController.present(source: source, title: title, origin: state, context: context,
                                                paper: paper, board: board, options: options, onPin: onPin)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("独立窗口查看", action: expand)
        if let onPin { Button(isPinned ? "取消固定" : "固定对照", action: onPin) }
        Button("复制源码") { state.copy(source, to: board) }
        Divider()
        Button(state.automatic ? "作者方向" : "自动布局", action: state.toggleAutomatic)
            .accessibilityIdentifier("diagram.layout")
        Button(state.showSource ? "查看图形" : "查看源码", action: state.toggleSource)
            .accessibilityIdentifier("diagram.source")
        Button("追踪节点…") { select(); state.showingNodes = true }
            .disabled(state.result?.nodes.isEmpty != false)
        if state.selected != nil { Button("取消选择") { state.select(nil) } }
        Divider()
        Button("适宽", action: state.fit).accessibilityIdentifier("diagram.fit")
        Button("100%", action: state.actualSize)
        Button("重新绘制", action: state.retry)
    }

    private var floatingTools: some View {
        HStack(spacing: 0) {
            Button(isPinned ? "取消固定" : "固定对照", systemImage: isPinned ? "pin.fill" : "pin") {
                select()
                onPin?()
            }
            .disabled(onPin == nil).help(isPinned ? "取消固定" : "固定对照")
            .accessibilityIdentifier("diagram.pin").frame(width: 37)
            Button("独立窗口查看", systemImage: "arrow.up.left.and.arrow.down.right", action: expand)
                .help("独立窗口查看").accessibilityIdentifier("diagram.expand").frame(width: 37)
            CopyButton(text: source, title: "", board: board).frame(width: 37)
            Menu { actions } label: { Label("更多图形操作", systemImage: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("更多图形操作").frame(width: 37)
                .accessibilityElement(children: .contain).accessibilityIdentifier("diagram.more")
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 14, weight: .medium))
        .foregroundStyle(Color(nsColor: .labelColor))
        .frame(width: 160, height: 34)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor)) }
        .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
        .padding(.top, 8).padding(.trailing, 10)
        .accessibilityElement(children: .contain).accessibilityIdentifier("diagram.controls")
    }
}

// A fixed viewport keeps the following paragraph stationary when a cache miss
// resolves, and confines zoom, pan, fallback source and scroll bars to the block.
struct DiagramViewport<Tools: View>: View {
    let source: String
    @ObservedObject var state: DiagramPresentation
    let query: String
    let fill: Bool
    let paper: Paper
    let board: NSPasteboard?
    let options: DiagramOptions
    var embeddedInPin = false
    var caption: String?
    var active = false
    var onFocus: (() -> Void)?
    var onExpand: (() -> Void)?
    @ViewBuilder let tools: () -> Tools
    @Environment(\.colorScheme) private var scheme
    @Environment(\.diagramContext) private var context
    @State private var measured = false

    private struct LoadID: Equatable {
        let key: DiagramRequest?
        let retry: UUID?
    }

    private var key: DiagramRequest? {
        guard measured else { return nil }
        return DiagramRequest(source: source, dark: paper.isDark(scheme), width: state.widthBucket,
                              automatic: state.automatic, palette: options.palette, paper: paper)
    }

    static func estimatedHeight(_ source: String) -> CGFloat {
        let lines = source.prefix(4096).split(maxSplits: 10, whereSeparator: \.isNewline).count
        return min(280, max(180, 222 + CGFloat(lines - 5) * 12))
    }

    var body: some View {
        let request = key
        let result = state.displayed(for: request)
        let failed = result != nil && result?.data == nil
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let result, failed {
                    diagnostic(result)
                } else if let result {
                    canvas(result, request: request)
                } else {
                    placeholder
                }
            }
            .frame(height: fill || failed ? nil : Self.estimatedHeight(source))
            .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil)
            .overlay {
                if active && !failed {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topTrailing) {
                if active && !failed { tools() }
            }
            if let caption, !fill {
                Text(result == nil ? "图 \(context?.number ?? 1) · 渲染未完成" : caption)
                    .font(.system(size: 11)).foregroundStyle(paper.muted)
                    .lineLimit(1).accessibilityIdentifier("diagram.title")
            }
        }
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { size in
            guard size.width > 0, size.height > 0 else { return }
            state.resize(Int(size.width), height: size.height)
            measured = true
        }
        .onChange(of: options.fit, initial: true) { _, fit in state.fitPolicy = fit }
        .onChange(of: options.layout) { _, layout in state.applyDefault(layout, reset: true) }
        .task(id: LoadID(key: request, retry: state.retryRequest)) {
            if let request { await state.load(request) }
        }
    }

    private var placeholder: some View {
        paper.surface.clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("正在绘制 Mermaid…").font(.system(size: 13)).foregroundStyle(paper.muted)
                }
            }
            .accessibilityElement(children: .combine).accessibilityIdentifier("diagram.loading")
    }

    @ViewBuilder private func canvas(_ result: DiagramResult, request: DiagramRequest?) -> some View {
        if state.showSource {
            sourceView.padding(10).background(paper.surface, in: RoundedRectangle(cornerRadius: 6))
        } else {
            DiagramSurface(result: result, scale: state.scale, canvas: request?.theme.canvas ?? NSColor(paper.background),
                           selected: state.selectedNode, query: query, onNode: { onFocus?(); state.select($0) },
                           onZoom: state.zoom, onDeselect: { onFocus?(); state.select(nil) },
                           onDoubleClick: onExpand, embeddedInPin: embeddedInPin,
                           searchOptions: context?.searchOptions ?? .init(), currentHit: context?.currentHit,
                           paper: paper)
                .clipShape(RoundedRectangle(cornerRadius: fill ? 6 : 7))
        }
    }

    private var sourceView: some View {
        ScrollView([.horizontal, .vertical]) {
            Text(highlighted(AttributedString(source), query: query, current: context?.currentHit,
                             paper: paper, options: context?.searchOptions ?? .init()))
                .font(.system(size: 14, design: .monospaced)).lineSpacing(5)
                .foregroundStyle(paper.ink).textSelection(.enabled).fixedSize()
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func diagnostic(_ result: DiagramResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 5) {
                    Text("这张图暂时无法完整显示").font(.system(size: 14, weight: .semibold))
                    Text(result.diagnostics.first ?? "无法解析图形，已保留 Mermaid 原文。")
                        .font(.system(size: 12)).foregroundStyle(paper.muted).lineLimit(2)
                        .help(result.diagnostics.joined(separator: "\n")).textSelection(.enabled)
                }
            }
            paper.rule.frame(height: 1)
            sourceView
            HStack(spacing: 9) {
                CopyButton(text: source, title: "复制源码", board: board, paper: paper)
                    .frame(width: 105, height: 30).background(paper.background, in: RoundedRectangle(cornerRadius: 6))
                Button("重新绘制", action: state.retry)
                    .buttonStyle(.plain).frame(width: 100, height: 30)
                    .background(paper.background, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityIdentifier("diagram.retry")
            }
        }.padding(16).foregroundStyle(paper.ink)
        .frame(minHeight: fill ? nil : 237, alignment: .topLeading)
        .background(paper.surface, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(paper.rule) }
        .accessibilityElement(children: .contain).accessibilityIdentifier("diagram.diagnostic")
    }
}
#endif
