#if os(macOS)
import SwiftUI
import AppKit
import Combine
import CryptoKit
import os
import PareoCore
import MermaidRender

struct DiagramResult: Sendable, Codable {
    let data: Data?
    let diagnostics: [String]
    let nodes: [FlowNode]
    var pageWidth, pageHeight: Double?
    var transform: DiagramCanvasTransform?
    var repaired = false

    static func page(_ data: Data) -> CGPDFPage? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGPDFDocument(provider)?.page(at: 1)
    }
}

struct DiagramRequest: Hashable, Sendable {
    let source: String
    let dark: Bool
    let width: Int
    let automatic: Bool
    let palette: DiagramPalette
    var filename: String {
        let version = "Pareo-0.3.1:MermaidKit-2.13.0:\(ProcessInfo.processInfo.operatingSystemVersionString)"
        let key = "\(version):\(dark):\(width):\(automatic):\(palette.rawValue):" + source
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".plist"
    }
    func render() -> DiagramResult {
        let choice = Diagrams.layout(source, width: Double(width), automatic: automatic,
                                     measure: MermaidRenderer.textMeasurer, captionMeasure: { title, size in
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: font]))
            return CGSize(width: CTLineGetTypographicBounds(line, nil, nil, nil), height: 0)
        })
        let review = Diagrams.review(choice.source)
        let pdf = review.structuralLoss ? nil : MermaidRenderer.pdfData(source: choice.source, theme: palette.theme(dark: dark))
        let box = pdf.flatMap(DiagramResult.page)?.getBoxRect(.mediaBox)
        var diagnostics = review.messages + choice.diagnostics
        if box == nil && diagnostics.isEmpty { diagnostics.append("图形无法渲染，已保留源码。") }
        return DiagramResult(data: box == nil ? nil : pdf, diagnostics: diagnostics, nodes: choice.nodes,
                             pageWidth: box.map { Double($0.width) }, pageHeight: box.map { Double($0.height) }, transform: choice.transform, repaired: choice.repaired)
    }
}

struct CacheStats: Sendable, Equatable {
    var count = 0
    var bytes = 0
}

actor DiagramCache {
    static let shared = DiagramCache(directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Pareo/Diagrams",isDirectory:true))
    private let directory: URL?
    init(directory: URL? = nil) { self.directory = directory }

    private struct Memory {
        var entries: [DiagramRequest: DiagramResult] = [:]
        var order: [DiagramRequest] = []
        var bytes = 0
        mutating func remove(_ key: DiagramRequest) {
            if let previous = entries.removeValue(forKey: key) {
                bytes -= (previous.data?.count ?? 0) + key.source.utf8.count
                order.removeAll { $0 == key }
            }
        }
        mutating func insert(_ result: DiagramResult, key: DiagramRequest) {
            remove(key)
            let cost = (result.data?.count ?? 0) + key.source.utf8.count
            guard cost <= 4 * 1024 * 1024 else { return }
            while bytes + cost > 32*1024*1024 || order.count >= 128 { remove(order[0]) }
            entries[key] = result; order.append(key); bytes += cost
        }
    }
    // This lock only protects the bounded map. Disk access and layout never hold it.
    private nonisolated let memory = OSAllocatedUnfairLock(initialState: Memory())
    private var inFlight: [DiagramRequest: Task<DiagramResult, Never>] = [:]
    private var generation = 0
    private var written = 0
    private var initialized = false

    nonisolated func cached(_ key: DiagramRequest) -> DiagramResult? {
        memory.withLock { $0.entries[key] }
    }
    func render(_ source: String, dark: Bool, width: Int = 1000, automatic: Bool = true,
                palette: DiagramPalette = .auto) async -> DiagramResult {
        await render(DiagramRequest(source: source, dark: dark, width: width, automatic: automatic, palette: palette))
    }
    func render(_ key: DiagramRequest) async -> DiagramResult {
        if let value = cached(key) { return value }
        if let task = inFlight[key] { return await task.value }
        if !initialized, let directory {
            initialized = true
            pruneDisk(directory)
        }
        let file = directory?.appendingPathComponent(key.filename)
        if let file, let values = try? file.resourceValues(forKeys: [.contentModificationDateKey,.fileSizeKey]),
           let date = values.contentModificationDate, Date().timeIntervalSince(date) < 7*86400,
           let count = values.fileSize, count <= 4*1024*1024,
           let data = try? Data(contentsOf: file), let value = try? PropertyListDecoder().decode(DiagramResult.self, from: data) {
            memory.withLock { $0.insert(value, key: key) }
            return value
        }
        let epoch = generation
        let task = Task.detached(priority: .userInitiated) { key.render() }
        inFlight[key] = task
        let result = await task.value
        guard generation == epoch else { return result }
        inFlight[key] = nil
        memory.withLock { $0.insert(result, key: key) }
        if result.data != nil, let directory, let file, let encoded = try? PropertyListEncoder().encode(result),
           encoded.count <= 4*1024*1024 {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try encoded.write(to: file, options: .atomic)
                written += encoded.count
                if written >= 4*1024*1024 { pruneDisk(directory); written = 0 }
            } catch { /* A cache failure must not prevent reading. */ }
        }
        return result
    }

    private struct Entry {
        let file: URL
        let modified: Date
        let bytes: Int
    }

    private func entries(in directory: URL) -> [Entry] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
        return (files ?? []).compactMap { file in
            guard file.pathExtension == "plist",
                  let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true,
                  let date = values.contentModificationDate, let bytes = values.fileSize else { return nil }
            return Entry(file: file, modified: date, bytes: bytes)
        }
    }

    func stats() -> CacheStats {
        guard let directory else { return CacheStats() }
        let files = entries(in: directory)
        return CacheStats(count: files.count, bytes: files.reduce(0) { $0 + $1.bytes })
    }

    func clear() {
        generation += 1
        inFlight.removeAll()
        memory.withLock { $0 = Memory() }
        written = 0
        guard let directory else { return }
        for entry in entries(in: directory) { try? FileManager.default.removeItem(at: entry.file) }
        // A custom directory may also contain unrelated files. Only remove it if empty.
        _ = Darwin.rmdir(directory.path)
    }

    private func pruneDisk(_ directory: URL) {
        let inventory = entries(in: directory)
        let cutoff = Date(timeIntervalSinceNow: -7 * 86400)
        var total = inventory.reduce(0) { $0 + $1.bytes }
        for entry in inventory.sorted(by: { $0.modified < $1.modified }) {
            guard entry.modified < cutoff || total > 64 * 1024 * 1024 else { break }
            if (try? FileManager.default.removeItem(at: entry.file)) != nil { total -= entry.bytes }
        }
    }
}

func defaultReadingScale(availableWidth: Double, pageWidth: Double) -> Double {
    guard pageWidth > 0 else { return 1 }
    return max(0.875, min(1, availableWidth / pageWidth))
}

@MainActor final class DiagramPresentation: ObservableObject {
    // One per viewport. Only the three user choices cross between panes.
    private let shared: DiagramSharedState
    private var observation: AnyCancellable?
    private var defaultAutomatic: Bool
    var automatic: Bool {
        get { shared.automatic ?? defaultAutomatic }
        set { shared.automatic = newValue }
    }
    var selectedNode: String? {
        get { shared.selectedNode }
        set { shared.selectedNode = newValue }
    }
    var showSource: Bool {
        get { shared.showSource }
        set { shared.showSource = newValue }
    }
    @Published private(set) var widthBucket = 1000
    @Published private(set) var result: DiagramResult?
    @Published var expanded = false
    @Published private(set) var scale = 1.0
    private enum Zoom { case reading, fit, manual }
    @Published private var zoomMode = Zoom.reading
    private var availableWidth = 1000.0
    private let cache: DiagramCache
    private(set) var requested: DiagramRequest?

    init(cache: DiagramCache = .shared, automatic: Bool = true, shared: DiagramSharedState? = nil) {
        self.cache = cache
        self.defaultAutomatic = automatic
        self.shared = shared ?? DiagramSharedState()
        observation = self.shared.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    func detailPresentation() -> DiagramPresentation {
        DiagramPresentation(cache: cache, automatic: defaultAutomatic, shared: shared)
    }

    func applyDefault(_ layout: DiagramLayoutMode, reset: Bool) {
        let value = layout == .auto
        if defaultAutomatic != value {
            objectWillChange.send()
            defaultAutomatic = value
        }
        if reset {
            shared.automatic = nil
            selectedNode = nil
        }
    }

    var fitting: Bool { zoomMode == .fit }
    private func adjustScale() {
        guard let width = result?.pageWidth, width > 0 else { return }
        switch zoomMode {
        case .reading: scale = defaultReadingScale(availableWidth: availableWidth, pageWidth: width)
        case .fit: scale = max(0.15, min(1, availableWidth / width))
        case .manual: break
        }
    }
    func zoom(_ delta: Double) { zoomMode = .manual; scale = max(0.15, min(4, scale + delta)) }
    func fit() { zoomMode = .fit; adjustScale() }
    func toggleFit() { zoomMode = fitting ? .reading : .fit; adjustScale() }
    func actualSize() { zoomMode = .manual; scale = 1 }
    func toggleActualSize() { if fitting { actualSize() } else { fit() } }
    func toggleAutomatic() { automatic.toggle(); selectedNode = nil }
    func toggleSource() { showSource.toggle() }
    func resize(_ width: Int) {
        availableWidth = Double(max(width, 1))
        let bucket = max(256, width / 128 * 128)
        if widthBucket != bucket { widthBucket = bucket }
        adjustScale()
    }
    func select(_ id: String?) { selectedNode = selectedNode == id ? nil : id }
    func setExpanded(_ value: Bool) { expanded = value }
    @discardableResult func copy(_ source: String, to board: NSPasteboard? = .general) -> NSPasteboardItem {
        CopyFeedback.write(source, to: board)
    }
    func displayed(for key: DiagramRequest?) -> DiagramResult? {
        guard let key else { return result }
        if requested == key, let result { return result }
        return cache.cached(key) ?? (requested?.source == key.source ? result : nil)
    }
    func load(_ source: String, dark: Bool, palette: DiagramPalette = .auto) async {
        guard !Task.isCancelled else { return }
        let key = DiagramRequest(source: source, dark: dark, width: widthBucket, automatic: automatic, palette: palette)
        // A newly mounted pin inherits selection, including on its first cache miss.
        if let previous = requested, previous.source != source {
            selectedNode = nil
            result = nil
        }
        requested = key
        if let hit = cache.cached(key) {
            result = hit
        } else {
            let rendered = await cache.render(key)
            guard !Task.isCancelled, key == requested, key.width == widthBucket, key.automatic == automatic else { return }
            result = rendered
        }
        adjustScale()
    }
    var selected: FlowNode? { result?.nodes.first { $0.id == selectedNode } }

    private func related(_ links: (FlowNode, [FlowNode]) -> Set<String>) -> [FlowNode] {
        guard let node = selected, let nodes = result?.nodes else { return [] }
        let ids = links(node, nodes)
        return nodes.filter { ids.contains($0.id) }
    }
    var upstream: [FlowNode] { related { $0.upstream(in: $1) } }
    var downstream: [FlowNode] { related { $0.downstream(in: $1) } }
    var trace: String? {
        guard selected != nil else { return nil }
        func names(_ nodes: [FlowNode]) -> String {
            nodes.isEmpty ? "无" : nodes.map(\.label).joined(separator: "、")
        }
        return "上游 \(names(upstream))  ·  下游 \(names(downstream))"
    }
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
    @AppStorage("pareo.diagramLayout") private var defaultLayout = DiagramLayoutMode.auto
    private let usesDefault: Bool

    init(source: String, onPin: (() -> Void)? = nil, state: DiagramPresentation? = nil,
         query: String = "", fill: Bool = false, shared: DiagramSharedState? = nil,
         cache: DiagramCache = .shared, paper: Paper = .system, isPinned: Bool = false,
         embeddedInPin: Bool = false, board: NSPasteboard? = .general) {
        self.source = source
        self.onPin = onPin
        self.query = query
        self.fill = fill
        self.paper = paper
        self.isPinned = isPinned || embeddedInPin
        self.embeddedInPin = embeddedInPin
        self.board = board
        self.usesDefault = state == nil
        _state = StateObject(wrappedValue: state ?? DiagramPresentation(cache: cache, shared: shared))
    }

    var body: some View {
        DiagramContent(source: source, state: state, query: query, fill: fill, paper: paper, board: board,
                       isPinned: isPinned, embeddedInPin: embeddedInPin, onPin: onPin)
            .padding(10)
            .background(paper.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(paper.border, lineWidth: 0.8) }
            .onAppear { if usesDefault { state.applyDefault(defaultLayout, reset: false) } }
            .onChange(of: defaultLayout) { _, layout in state.applyDefault(layout, reset: true) }
            .sheet(isPresented: $state.expanded) {
                DiagramDetail(source: source, state: state, query: query, paper: paper, board: board)
            }
    }
}

struct DiagramDetail: View {
    let source: String
    @ObservedObject var state: DiagramPresentation
    @StateObject private var detail: DiagramPresentation
    let query: String
    let paper: Paper
    let board: NSPasteboard?

    init(source: String, state: DiagramPresentation, query: String = "",
         paper: Paper = .system, board: NSPasteboard? = .general) {
        self.source = source
        self.state = state
        self.query = query
        self.paper = paper
        self.board = board
        _detail = StateObject(wrappedValue: state.detailPresentation())
    }

    var body: some View {
        DiagramContent(source: source, state: detail, query: query, fill: true, paper: paper, board: board,
                       closeDetail: { state.setExpanded(false) })
            .padding(16).frame(minWidth: 700, idealWidth: 1080, minHeight: 560, idealHeight: 780)
            .background(paper.background)
    }
}

struct DiagramContent: View {
    let source: String
    @ObservedObject var state: DiagramPresentation
    let query: String
    let fill: Bool
    let paper: Paper
    let board: NSPasteboard?
    var isPinned = false
    var embeddedInPin = false
    var onPin: (() -> Void)?
    var closeDetail: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @AppStorage("pareo.diagramPalette") private var palette = DiagramPalette.auto
    @State private var measuredWidth = 0

    private var dark: Bool { paper.isDark(scheme) }
    private var key: DiagramRequest? {
        guard measuredWidth > 0 else { return nil }
        return DiagramRequest(source: source, dark: dark, width: state.widthBucket,
                              automatic: state.automatic, palette: palette)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let displayed = state.displayed(for: key)
            toolbar(displayed)
            if let result = displayed {
                if result.data != nil, !state.showSource {
                    DiagramSurface(result: result, scale: state.scale, canvas: palette.theme(dark: dark).canvas,
                                   selected: state.selectedNode, query: query, onNode: state.select, onZoom: state.zoom,
                                   onDeselect: { state.select(nil) }, onDoubleClick: state.toggleActualSize,
                                   embeddedInPin: embeddedInPin)
                        .frame(height: fill ? nil : min(600, max(120, (result.pageHeight ?? 350) * state.scale + 16)))
                        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    if !result.nodes.isEmpty { tracking(result.nodes) }
                } else {
                    ScrollView(fill ? [.vertical, .horizontal] : .horizontal) {
                        Text(highlighted(AttributedString(source), query: query))
                            .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            .padding(8)
                    }.frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
                }
                ForEach(Array(result.diagnostics.enumerated()), id: \.offset) { _, message in
                    diagnostic(message)
                }
            } else {
                Color.clear.frame(maxWidth: .infinity, minHeight: 100, maxHeight: fill ? .infinity : 100)
                    .overlay { if measuredWidth > 0 { ProgressView().controlSize(.small) } }
            }
        }
        .foregroundStyle(paper.ink)
        .onGeometryChange(for: Int.self, of: { Int($0.size.width) }) { width in
            measuredWidth = width
            state.resize(width)
        }
        .task(id: key) { if let key { await state.load(key.source, dark: key.dark, palette: key.palette) } }
    }

    @ViewBuilder private func diagnostic(_ message: String) -> some View {
        if message.hasPrefix("info:") {
            Label(message.dropFirst(5).trimmingCharacters(in: .whitespaces), systemImage: "info.circle")
                .font(.caption).foregroundStyle(paper.secondaryInk)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(paper.secondaryInk.opacity(0.08), in: Capsule())
        } else {
            let color = message.hasPrefix("error:") ? Color.red : Color.orange
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(paper.ink).textSelection(.enabled)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: 3) }
        }
    }

    private var typeLabel: String {
        if embeddedInPin { return "固定图形" }
        guard measuredWidth >= 595 else { return "Mermaid" }
        let header = source.prefix(100).trimmingCharacters(in: .whitespacesAndNewlines)
        if header.hasPrefix("flowchart") || header.hasPrefix("graph") { return "Mermaid · 流程图" }
        if header.hasPrefix("sequenceDiagram") { return "Mermaid · 时序图" }
        if header.hasPrefix("classDiagram") { return "Mermaid · 类图" }
        if header.hasPrefix("stateDiagram") { return "Mermaid · 状态图" }
        return "Mermaid"
    }

    private func toolbar(_ displayed: DiagramResult?) -> some View {
        let compact = measuredWidth < 595
        let narrow = measuredWidth < (displayed?.repaired == true ? 390 : 355)
        let hasGraphic = displayed?.data != nil
        let viewingSource = state.showSource || !hasGraphic
        return HStack(spacing: narrow ? 6 : 9) {
            if embeddedInPin || measuredWidth >= 265 {
                Text(typeLabel).font(.caption.weight(.semibold))
                    .foregroundStyle(embeddedInPin ? paper.accent : paper.secondaryInk)
                    .lineLimit(1)
                    .accessibilityIdentifier(embeddedInPin ? "diagram.pinned.title" : "diagram.title")
            }
            if displayed?.repaired == true {
                Text("兼容显示").font(.caption).foregroundStyle(.orange)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.orange.opacity(0.10), in: Capsule())
            }
            Spacer(minLength: 0)
            if !narrow || measuredWidth >= 265 {
                zoomButtons.disabled(viewingSource)
            }
            if narrow {
                Menu {
                    Button(state.automatic ? "作者方向" : "自动布局") { state.toggleAutomatic() }
                    Button("适宽") { state.fit() }.disabled(viewingSource)
                    Button("实际大小") { state.actualSize() }.disabled(viewingSource)
                    Button(state.showSource ? "图形" : "源码") { state.toggleSource() }.disabled(!hasGraphic)
                    if measuredWidth < 265 {
                        Button("放大") { state.zoom(0.25) }.disabled(viewingSource)
                        Button("缩小") { state.zoom(-0.25) }.disabled(viewingSource)
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuIndicator(.hidden).fixedSize().help("更多图形操作")
            } else {
                option(state.automatic ? "自动布局" : "作者方向", icon: "rectangle.3.group",
                       active: state.automatic, compact: compact, action: state.toggleAutomatic)
                    .accessibilityIdentifier("diagram.layout")
                option("适宽", icon: "arrow.left.and.right", active: state.fitting, compact: compact, action: state.fit)
                    .disabled(viewingSource).accessibilityIdentifier("diagram.fit")
                option(state.showSource ? "图形" : "源码", icon: "chevron.left.forwardslash.chevron.right",
                       active: state.showSource, compact: compact, action: state.toggleSource)
                    .disabled(!hasGraphic).accessibilityIdentifier("diagram.source")
            }
            CopyButton(text: source, title: compact ? "" : "复制源码", board: board)
            if let onPin {
                Button(action: onPin) {
                    HStack(spacing: 4) {
                        Image(systemName: isPinned ? "pin.fill" : "pin")
                        if embeddedInPin && !compact { Text("取消固定") }
                    }.foregroundStyle(isPinned ? paper.accent : paper.secondaryInk)
                }
                .accessibilityLabel(isPinned ? "取消固定" : "固定图形")
                .accessibilityIdentifier(embeddedInPin ? "diagram.unpin" : "diagram.pin")
                .help(isPinned ? "取消固定" : "固定图形")
            }
            if let closeDetail {
                Button("关闭", action: closeDetail).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("diagram.close").help("关闭 Esc")
            } else {
                Button { state.setExpanded(true) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .accessibilityIdentifier("diagram.expand").help("全屏查看")
            }
        }
        .font(.callout).buttonStyle(.borderless).controlSize(.small).lineLimit(1)
        .frame(minHeight: 24)
    }

    private func option(_ title: String, icon: String, active: Bool, compact: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if compact { Image(systemName: icon) }
                else { Text(title) }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .foregroundStyle(active ? paper.accent : paper.secondaryInk)
            .background(paper.accent.opacity(active ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    private var zoomButtons: some View {
        HStack(spacing: 4) {
            Button { state.zoom(-0.25) } label: { Image(systemName: "minus") }
                .accessibilityIdentifier("diagram.zoomOut").accessibilityLabel("缩小图形")
                .help("缩小").disabled(state.scale <= 0.15)
            Button("\(Int((state.scale * 100).rounded()))%") { state.actualSize() }
                .accessibilityIdentifier("diagram.actualSize")
                .font(.caption.monospacedDigit()).frame(width: 38).help("实际大小")
            Button { state.zoom(0.25) } label: { Image(systemName: "plus") }
                .accessibilityIdentifier("diagram.zoomIn").accessibilityLabel("放大图形")
                .help("放大").disabled(state.scale >= 4)
        }
    }

    private func tracking(_ nodes: [FlowNode]) -> some View {
        HStack(spacing: 6) {
            if state.selected != nil && measuredWidth >= 520 { Text("当前节点") }
            let menu = Menu {
                Button("取消选择") { state.select(nil) }
                Divider()
                ForEach(nodes) { node in
                    Button(node.label) { state.selectedNode = node.id }
                }
            } label: {
                Label(state.selected?.label ?? "追踪节点", systemImage: "scope").lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            ViewThatFits(in: .horizontal) {
                menu.fixedSize()
                menu
            }
            .frame(maxWidth: min(150, max(92, Double(measuredWidth) * 0.32)), alignment: .leading)
            .accessibilityLabel(state.selected.map { "当前节点 \($0.label)" } ?? "追踪节点")
            if state.selected != nil {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        chips("上游", direction: "up", nodes: state.upstream)
                        chips("下游", direction: "down", nodes: state.downstream)
                    }
                }.scrollIndicators(.hidden)
                Button { state.select(nil) } label: { Image(systemName: "xmark.circle.fill") }
                    .help("清除节点选择").accessibilityLabel("清除节点选择").accessibilityIdentifier("diagram.clear")
            }
        }
        .buttonStyle(.plain).font(.caption).foregroundStyle(paper.secondaryInk)
    }

    private func chips(_ title: String, direction: String, nodes: [FlowNode]) -> some View {
        HStack(spacing: 4) {
            Text(title)
            if nodes.isEmpty { Text("无") }
            ForEach(nodes) { node in
                Button { state.select(node.id) } label: {
                    Text(node.label).foregroundStyle(paper.accent)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(paper.accent.opacity(0.09), in: Capsule())
                }
                .help("追踪 \(node.label)")
                .accessibilityIdentifier("diagram.\(direction).\(node.id)")
            }
        }
    }
}

/// The AppKit view is flipped. PDF page coordinates below use the top left,
/// before the single flip performed when drawing the Core Graphics page.
struct DiagramGeometry {
    let transform: DiagramCanvasTransform
    let offset: CGPoint
    let scale: CGFloat

    func rect(_ frame: DiagramRect) -> CGRect {
        let factor = scale * transform.fitScale
        return CGRect(x: offset.x + scale * transform.originX + frame.x * factor,
                      y: offset.y + scale * transform.originY + frame.y * factor,
                      width: frame.width * factor, height: frame.height * factor)
    }
    func nodeID(at point: CGPoint, nodes: [FlowNode]) -> String? {
        guard scale > 0, transform.fitScale > 0 else { return nil }
        let x = ((point.x - offset.x) / scale - transform.originX) / transform.fitScale
        let y = ((point.y - offset.y) / scale - transform.originY) / transform.fitScale
        return nodes.first { $0.frame?.contains(x: x, y: y) == true }?.id
    }
}

@MainActor final class DiagramCanvasView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    private var page: CGPDFPage?
    private(set) var result: DiagramResult?
    private var scale: CGFloat = 1
    private var canvas: NSColor = .white
    private(set) var selected: String?
    private(set) var matches = Set<String>()
    private var related = Set<String>()
    private var query = ""
    private var reveal: DiagramRect?
    private var start: (point: CGPoint, scroll: CGPoint)?
    private var dragged = false
    private var tracking: NSTrackingArea?
    var onNode: ((String) -> Void)?
    var onDeselect: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var pageSize: CGSize {
        CGSize(width: (result?.pageWidth ?? 0) * scale, height: (result?.pageHeight ?? 0) * scale)
    }
    private var offset: CGPoint {
        CGPoint(x: max(0, (bounds.width - pageSize.width)/2), y: max(0, (bounds.height - pageSize.height)/2))
    }
    var geometry: DiagramGeometry? {
        result?.transform.map { DiagramGeometry(transform: $0, offset: offset, scale: scale) }
    }
    func configure(_ value: DiagramResult, scale: Double, canvas: NSColor, selected: String?, query: String) {
        let changedPage = value.data != result?.data
        if changedPage { page = value.data.flatMap(DiagramResult.page) }
        let nodes = value.nodes
        let node = nodes.first { $0.id == selected }
        if let node {
            related = node.upstream(in: nodes).union(node.downstream(in: nodes))
        } else { related = [] }
        if changedPage || query != self.query {
            let found = query.isEmpty ? [] : nodes.filter { $0.label.localizedStandardContains(query) }
            matches = Set(found.map(\.id))
            reveal = found.first?.frame ?? node?.frame
        } else if selected != self.selected {
            reveal = node?.frame
        }
        result = value
        self.scale = scale
        self.canvas = canvas
        self.selected = selected
        self.query = query
        needsDisplay = true
    }
    // Wait for the clip view to lay out. Repeated SwiftUI updates must not undo a manual pan.
    func revealPendingNode() {
        guard let reveal, let geometry, enclosingScrollView?.documentVisibleRect.isEmpty == false else { return }
        self.reveal = nil
        scrollToVisible(geometry.rect(reveal).insetBy(dx: -8, dy: -8).intersection(bounds))
    }
    func nodeID(at point: CGPoint) -> String? {
        geometry?.nodeID(at: point, nodes: result?.nodes ?? [])
    }
    override func draw(_ dirtyRect: NSRect) {
        canvas.setFill(); dirtyRect.fill()
        guard let page, let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.saveGState()
        cg.translateBy(x: offset.x, y: offset.y + pageSize.height)
        cg.scaleBy(x: scale, y: -scale)
        cg.drawPDFPage(page)
        cg.restoreGState()
        guard let geometry, let nodes = result?.nodes else { return }
        for node in nodes {
            guard let frame = node.frame else { continue }
            let rect = geometry.rect(frame)
            if matches.contains(node.id) {
                cg.setFillColor(NSColor.systemYellow.withAlphaComponent(0.32).cgColor)
                cg.fill(rect)
            }
            guard let selected else { continue }
            if node.id == selected || related.contains(node.id) {
                cg.setStrokeColor((node.id == selected ? NSColor.systemOrange : NSColor.systemTeal).cgColor)
                cg.setLineWidth(node.id == selected ? 3 : 2)
                cg.stroke(rect.insetBy(dx: -2, dy: -2))
            } else if !matches.contains(node.id) {
                cg.setFillColor(canvas.withAlphaComponent(0.64).cgColor)
                cg.fill(rect)
            }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved,
                                  .mouseEnteredAndExited, .cursorUpdate, .enabledDuringMouseDrag],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    private func updateCursor(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if start != nil { NSCursor.closedHand.set() }
        else if nodeID(at: point) != nil { NSCursor.pointingHand.set() }
        else if visibleRect.contains(point) { NSCursor.openHand.set() }
        else { NSCursor.arrow.set() }
    }
    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }
    override func mouseEntered(with event: NSEvent) { updateCursor(event) }
    override func mouseExited(with event: NSEvent) {
        if start == nil { NSCursor.arrow.set() }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        start = (event.locationInWindow, enclosingScrollView?.documentVisibleRect.origin ?? visibleRect.origin)
        dragged = false
        updateCursor(event)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let dx = event.locationInWindow.x - start.point.x, dy = event.locationInWindow.y - start.point.y
        if dragged || hypot(dx, dy) > 3 {
            dragged = true
            scroll(CGPoint(x: start.scroll.x - dx, y: start.scroll.y + dy))
        }
    }
    override func mouseUp(with event: NSEvent) {
        defer { start = nil; updateCursor(event) }
        guard start != nil, !dragged else { return }
        let id = nodeID(at: convert(event.locationInWindow, from: nil))
        switch (event.clickCount, id) {
        case (1, let id?): onNode?(id)
        case (1, nil): onDeselect?()
        case (2, nil): onDoubleClick?()
        default: break
        }
    }
}

@MainActor final class DiagramScrollView: NSScrollView {
    let canvas = DiagramCanvasView()
    var onZoom: ((Double) -> Void)?
    var onNode: ((String) -> Void)? {
        get { canvas.onNode }
        set { canvas.onNode = newValue }
    }
    var onDeselect: (() -> Void)? {
        get { canvas.onDeselect }
        set { canvas.onDeselect = newValue }
    }
    var onDoubleClick: (() -> Void)? {
        get { canvas.onDoubleClick }
        set { canvas.onDoubleClick = newValue }
    }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        hasVerticalScroller = true; hasHorizontalScroller = true
        autohidesScrollers = true
        documentView = canvas
    }
    required init?(coder: NSCoder) { nil }
    override func tile() {
        super.tile()
        resizeCanvas()
    }
    func resizeCanvas() {
        let size = CGSize(width: max(canvas.pageSize.width, contentSize.width),
                          height: max(canvas.pageSize.height, contentSize.height))
        if canvas.frame.size != size { canvas.setFrameSize(size); canvas.needsDisplay = true }
        canvas.revealPendingNode()
    }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            onZoom?(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.005 : 0.12))
        } else if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
                  canvas.pageSize.height <= contentSize.height + 0.5 {
            nextResponder?.scrollWheel(with: event)
        } else { super.scrollWheel(with: event) }
    }
    override func magnify(with event: NSEvent) { onZoom?(event.magnification) }
}

struct DiagramSurface: NSViewRepresentable {
    let result: DiagramResult
    let scale: Double
    let canvas: NSColor
    let selected: String?
    let query: String
    let onNode: (String) -> Void
    let onZoom: (Double) -> Void
    var onDeselect: (() -> Void)? = nil
    var onDoubleClick: (() -> Void)? = nil
    var embeddedInPin = false

    func makeNSView(context: Context) -> DiagramScrollView { DiagramScrollView(frame: .zero) }
    func updateNSView(_ view: DiagramScrollView, context: Context) {
        view.canvas.configure(result, scale: scale, canvas: canvas, selected: selected, query: query)
        view.setAccessibilityIdentifier(embeddedInPin ? "diagram.pinned.canvas" : "diagram.canvas")
        view.canvas.setAccessibilityIdentifier(embeddedInPin ? "diagram.pinned.canvas" : "diagram.canvas")
        view.onNode = onNode
        view.onZoom = onZoom
        view.onDeselect = onDeselect
        view.onDoubleClick = onDoubleClick
        view.resizeCanvas()
    }
}

#endif
