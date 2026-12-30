#if os(macOS)
import SwiftUI
import AppKit
import PareoCore

struct DiagramInspector: View {
    @ObservedObject var model: ReaderModel
    let block: Block
    let paper: Paper
    let stacked: Bool
    @StateObject private var state: DiagramPresentation

    init(model: ReaderModel, block: Block, paper: Paper, stacked: Bool) {
        self.model = model
        self.block = block
        self.paper = paper
        self.stacked = stacked
        _state = StateObject(wrappedValue: DiagramPresentation(
            cache: model.cache, automatic: model.effectiveDiagramOptions.layout == .auto,
            shared: model.diagramState(for: block), zoomPolicy: .reader))
    }

    private enum Mode: Int { case fit, actual, source }

    private struct ModeSelector: NSViewRepresentable {
        @Binding var selection: Mode
        @MainActor final class Coordinator: NSObject {
            var binding: Binding<Mode>
            init(_ binding: Binding<Mode>) { self.binding = binding }
            @objc func update(_ control: NSSegmentedControl) {
                if let mode = Mode(rawValue: control.selectedSegment) { binding.wrappedValue = mode }
            }
        }

        func makeCoordinator() -> Coordinator { Coordinator($selection) }
        func makeNSView(context: Context) -> NSSegmentedControl {
            let control = NSSegmentedControl(labels: ["适宽", "100%", "源码"], trackingMode: .selectOne,
                                             target: context.coordinator, action: #selector(Coordinator.update(_:)))
            control.segmentDistribution = .fillEqually
            control.setContentHuggingPriority(.defaultLow, for: .horizontal)
            control.setAccessibilityIdentifier("diagram.mode")
            control.setAccessibilityLabel("图形比例")
            return control
        }
        func updateNSView(_ control: NSSegmentedControl, context: Context) {
            context.coordinator.binding = $selection
            control.selectedSegment = selection.rawValue
        }
    }

    private var mode: Binding<Mode> {
        Binding(get: { state.showSource ? .source : state.atActualSize ? .actual : .fit },
                set: { selection in
                    state.showSource = selection == .source
                    switch selection {
                    case .fit: state.fit()
                    case .actual: state.actualSize()
                    case .source: break
                    }
                })
    }

    private func focus() { model.focusDiagram(block, presentation: state) }
    private func expand() { focus(); state.setExpanded(true) }

    var body: some View {
        GeometryReader { geometry in
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(stacked ? "固定图形 · 上下对照" : "固定图形")
                        .font(.system(size: stacked ? 14 : 15, weight: .semibold))
                        .accessibilityIdentifier("diagram.pinned.title")
                    Spacer()
                    Button("取消固定", systemImage: "xmark") {
                        model.clearDiagramFocus()
                        model.pin(nil)
                    }
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("取消固定")
                    .frame(width: 24, height: 24).accessibilityIdentifier("diagram.unpin")
                }.frame(height: stacked ? 41 : 47)
                if !stacked {
                    ModeSelector(selection: mode).frame(height: 28)
                    .padding(.bottom, 18)
                }
                DiagramViewport(source: block.text, state: state, query: model.search ? model.query : "",
                                fill: true, paper: paper, board: .general, options: model.effectiveDiagramOptions,
                                embeddedInPin: true, onFocus: focus, onExpand: expand) { EmptyView() }
                    .diagramContext(model: model, block: block)
                    .frame(height: stacked ? nil : max(110, geometry.size.height * 0.514))
                    .background(paper.background, in: RoundedRectangle(cornerRadius: 6))
                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(paper.rule).allowsHitTesting(false) }
                    .contextMenu {
                        Button("独立窗口查看", action: expand)
                        Button(state.automatic ? "作者方向" : "自动布局", action: state.toggleAutomatic)
                        Button(state.showSource ? "查看图形" : "查看源码", action: state.toggleSource)
                        Button("复制源码") { state.copy(block.text) }
                        Button("追踪节点…") { state.showingNodes = true }
                        Button("重新绘制", action: state.retry)
                    }
                    .popover(isPresented: $state.showingNodes) { DiagramNodeList(state: state) }
                if stacked {
                    HStack(spacing: 8) {
                        Button("适宽") { mode.wrappedValue = .fit }.accessibilityIdentifier("diagram.fit")
                        Text("·")
                        Button("100%") { mode.wrappedValue = .actual }.accessibilityIdentifier("diagram.actualSize")
                        Text("·")
                        Button("独立查看", action: expand).accessibilityIdentifier("diagram.pinned.expand")
                        if state.showSource {
                            Text("·")
                            Button("图形", action: state.toggleSource).accessibilityIdentifier("diagram.pinned.graph")
                        }
                    }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(height: 55)
                } else {
                    DiagramNodeList(state: state, inspector: true).padding(.top, 16)
                }
            }
            .padding(.horizontal, stacked ? 20 : 19)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: stacked ? .top : .leading) {
            Color(nsColor: .separatorColor).frame(width: stacked ? nil : 1, height: stacked ? 1 : nil)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(stacked ? "diagram.stacked" : "diagram.inspector")
        .onChange(of: state.expansionRequest) { _, _ in
            if state.expanded {
                let context = DiagramContext(model: model, block: block)
                DiagramWindowController.present(source: block.text, title: context.title, origin: state,
                                                context: context, paper: paper, options: model.effectiveDiagramOptions)
            }
        }
    }
}

struct DiagramNodeList: View {
    @ObservedObject var state: DiagramPresentation
    var inspector = false
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let selected = state.selected {
                HStack(spacing: 8) {
                    Text(selected.label).font(.system(size: 18, weight: .semibold)).lineLimit(1)
                        .help(selected.label)
                    Spacer()
                    Button("取消选择", systemImage: "xmark.circle") { state.select(nil) }
                        .labelStyle(.iconOnly).buttonStyle(.plain).accessibilityIdentifier("diagram.clear")
                }
                let upstream = state.upstream, downstream = state.downstream
                Text("\(upstream.count) 个上游 · \(downstream.count) 个下游")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Divider()
                let relations = VStack(alignment: .leading, spacing: 6) {
                    group("上游", id: "up", nodes: upstream)
                    group("下游", id: "down", nodes: downstream)
                }
                ViewThatFits(in: .vertical) {
                    relations.fixedSize(horizontal: false, vertical: true)
                    ScrollView { relations }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if let nodes = state.result?.nodes, !nodes.isEmpty {
                TextField("搜索节点", text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("diagram.nodeSearch")
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        group("选择节点查看上下游", id: "node",
                              nodes: nodes.filter { query.isEmpty || $0.label.localizedStandardContains(query) })
                    }
                }
            } else {
                Text("此图没有可追踪节点").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(inspector ? 0 : 14)
        .frame(width: inspector ? nil : 300, height: inspector ? nil : 270, alignment: .topLeading)
    }

    @ViewBuilder private func group(_ title: String, id: String, nodes: [FlowNode]) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        if nodes.isEmpty { Text("无").foregroundStyle(.secondary) }
        ForEach(nodes) { node in
            Button {
                state.select(node.id)
            } label: {
                Text(node.label).font(.system(size: 13)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("追踪 \(node.label)").accessibilityIdentifier("diagram.\(id).\(node.id)")
        }
    }
}
#endif
