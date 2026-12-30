#if os(macOS)
import SwiftUI
import AppKit
import Combine
import CryptoKit
import os
import PareoCore
import MermaidRender
import MermaidLayout

struct DiagramResult: Sendable, Codable {
    let data: Data?
    let diagnostics: [String]
    let nodes: [FlowNode]
    var pageWidth, pageHeight: Double?
    var transform: DiagramCanvasTransform?
    var repaired = false

    static let cancelled = DiagramResult(data: nil, diagnostics: [], nodes: [])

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
    let paper: Paper

    init(source: String, dark: Bool, width: Int, automatic: Bool, palette: DiagramPalette, paper: Paper = .system) {
        self.source = source
        self.width = width
        self.automatic = automatic
        self.palette = palette
        self.dark = dark
        self.paper = palette == .auto ? (paper == .system ? (dark ? .night : .white) : paper) : .system
    }

    var theme: DiagramTheme { palette.theme(dark: dark, paper: paper) }
    var filename: String {
        let version = "Pareo-1.1:MermaidKit-2.13.0:\(ProcessInfo.processInfo.operatingSystemVersionString)"
        let key = "\(version):\(dark):\(paper.rawValue):\(width):\(automatic):\(palette.rawValue):" + source
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".plist"
    }
    func render() -> DiagramResult {
        guard !Task.isCancelled else { return .cancelled }
        let choice = Diagrams.layout(source, width: Double(width), automatic: automatic,
                                     measure: MermaidRenderer.textMeasurer, captionMeasure: { title, size in
            let font = NSFont.systemFont(ofSize: size, weight: .semibold)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: title, attributes: [.font: font]))
            return CGSize(width: CTLineGetTypographicBounds(line, nil, nil, nil), height: 0)
        })
        guard !Task.isCancelled else { return .cancelled }
        let review = Diagrams.review(choice.source)
        guard !Task.isCancelled else { return .cancelled }
        let pdf = review.structuralLoss ? nil : MermaidRenderer.pdfData(source: choice.source, theme: theme)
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
    private let beforeRender: (@Sendable () async -> Void)?
    init(directory: URL? = nil, beforeRender: (@Sendable () async -> Void)? = nil) {
        self.directory = directory
        self.beforeRender = beforeRender
    }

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
    private struct Flight {
        let id = UUID()
        let task: Task<DiagramResult, Never>
        var clients: Set<UUID>
    }
    private var inFlight: [DiagramRequest: Flight] = [:]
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
        guard !Task.isCancelled else { return .cancelled }
        let client = UUID()
        if let flight = inFlight[key] {
            inFlight[key]?.clients.insert(client)
            return await wait(for: flight, key: key, client: client)
        }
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
        let task = Task.detached(priority: .userInitiated) { [beforeRender] in
            await beforeRender?()
            return key.render()
        }
        let flight = Flight(task: task, clients: [client])
        inFlight[key] = flight
        let result = await wait(for: flight, key: key, client: client)
        guard inFlight[key]?.id == flight.id, !task.isCancelled else { return result }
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

    // Inline, pinned and independent views can share the same in-flight render.
    // Discard the worker only after its last viewport has gone away.
    private func wait(for flight: Flight, key: DiagramRequest, client: UUID) async -> DiagramResult {
        await withTaskCancellationHandler {
            await flight.task.value
        } onCancel: {
            Task { await self.cancel(client, key: key) }
        }
    }

    private func cancel(_ client: UUID, key: DiagramRequest) {
        guard inFlight[key]?.clients.remove(client) != nil, inFlight[key]?.clients.isEmpty == true else { return }
        inFlight.removeValue(forKey: key)?.task.cancel()
    }

    func invalidate(_ key: DiagramRequest) {
        inFlight.removeValue(forKey: key)?.task.cancel()
        memory.withLock { $0.remove(key) }
        if let file = directory?.appendingPathComponent(key.filename) { try? FileManager.default.removeItem(at: file) }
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
        for flight in inFlight.values { flight.task.cancel() }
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
    // Unconstrained standalone rendering is also used by legacy PDF consumers.
    // All app viewports use the same interactive zoom limits.
    enum ZoomPolicy {
        case standalone, reader, detail
        var minimum: Double { self == .standalone ? 0.15 : 0.25 }
        var automaticMaximum: Double { self == .detail ? 1.8 : 1 }
    }
    let zoomPolicy: ZoomPolicy
    @Published private var detailSource = false
    @Published var showingNodes = false
    @Published private(set) var retryRequest: UUID?
    @Published private(set) var focusRequest = 0
    func requestFocus() { focusRequest += 1 }
    func retry() { retryRequest = UUID() }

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
        get { zoomPolicy == .detail ? detailSource : shared.showSource }
        set {
            if zoomPolicy == .detail { detailSource = newValue }
            else { shared.showSource = newValue }
        }
    }
    @Published private(set) var widthBucket = 1000
    @Published private(set) var result: DiagramResult?
    @Published private(set) var expanded = false
    @Published private(set) var expansionRequest = 0
    @Published private(set) var scale = 1.0
    private enum Zoom { case reading, fit, manual }
    @Published private var zoomMode = Zoom.reading
    private var availableWidth = 1000.0
    private var availableHeight = Double.infinity
    var fitPolicy: DiagramFit {
        didSet { if oldValue != fitPolicy { resize(Int(availableWidth), height: availableHeight) } }
    }
    private let cache: DiagramCache
    private(set) var requested: DiagramRequest?

    init(cache: DiagramCache = .shared, automatic: Bool = true, shared: DiagramSharedState? = nil,
         zoomPolicy: ZoomPolicy = .standalone) {
        self.zoomPolicy = zoomPolicy
        self.fitPolicy = zoomPolicy == .standalone ? .protectLabels : .fitContainer
        self.cache = cache
        self.defaultAutomatic = automatic
        self.shared = shared ?? DiagramSharedState()
        observation = self.shared.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    func detailPresentation() -> DiagramPresentation {
        DiagramPresentation(cache: cache, automatic: defaultAutomatic, shared: shared,
                            zoomPolicy: .detail)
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
        guard zoomMode != .manual, let width = result?.pageWidth, width > 0 else { return }
        var maximum = zoomPolicy.automaticMaximum
        if zoomPolicy == .detail, zoomMode == .reading, let height = result?.pageHeight, height > 0 {
            maximum = min(maximum, availableHeight / height)
        }
        // Manual zoom limits must not crop an exceptionally wide page in fit mode.
        let fit = min(maximum, availableWidth / width)
        let target: Double
        if fitPolicy == .protectLabels && zoomPolicy != .standalone && zoomMode == .reading {
            // MermaidKit caps the longer PDF side at 4000pt. Include that
            // transform and the measured node font when protecting 14pt labels.
            let factor = max(0.01, result?.transform?.fitScale ?? 1)
            target = min(4, max(fit, 14 / (DiagramLayoutEngine.nodeFontSize * factor)))
        } else if fitPolicy == .protectLabels && zoomMode == .reading {
            target = defaultReadingScale(availableWidth: availableWidth, pageWidth: width)
        } else { target = fit }
        if scale != target { scale = target }
    }

    func zoom(_ delta: Double) {
        zoomMode = .manual
        scale = max(min(scale, zoomPolicy.minimum), min(4, scale + delta))
    }
    var atActualSize: Bool { zoomMode == .manual && scale == 1 }
    func fit() { zoomMode = .fit; adjustScale() }
    func toggleFit() { zoomMode = fitting ? .reading : .fit; adjustScale() }
    func actualSize() { zoomMode = .manual; scale = 1 }
    func toggleActualSize() { if fitting { actualSize() } else { fit() } }
    func toggleAutomatic() { automatic.toggle(); selectedNode = nil }
    func toggleSource() { showSource.toggle() }
    func resize(_ width: Int, height: Double = .infinity) {
        availableWidth = Double(max(width, 1))
        availableHeight = height
        let logicalWidth = zoomPolicy != .standalone && fitPolicy == .protectLabels
            ? Int(availableWidth * DiagramLayoutEngine.nodeFontSize / 14) : width
        let bucket = max(256, logicalWidth / 128 * 128)
        if widthBucket != bucket { widthBucket = bucket }
        adjustScale()
    }
    func select(_ id: String?) { selectedNode = selectedNode == id ? nil : id }
    func setExpanded(_ value: Bool) {
        expanded = value
        if value { expansionRequest += 1 }
    }
    @discardableResult func copy(_ source: String, to board: NSPasteboard? = .general) -> NSPasteboardItem {
        CopyFeedback.write(source, to: board)
    }
    func displayed(for key: DiagramRequest?) -> DiagramResult? {
        guard let key else { return result }
        if requested == key, let result { return result }
        if let cached = cache.cached(key) { return cached }
        guard let requested, requested.source == key.source, requested.paper == key.paper,
              requested.palette == key.palette else { return nil }
        return result
    }

    func load(_ source: String, dark: Bool, palette: DiagramPalette = .auto) async {
        await load(DiagramRequest(source: source, dark: dark, width: widthBucket, automatic: automatic, palette: palette))
    }

    func load(_ key: DiagramRequest) async {
        guard !Task.isCancelled else { return }
        let retrying = retryRequest
        if let previous = requested, previous.source != key.source {
            selectedNode = nil
            result = nil
        }
        requested = key
        if retrying != nil {
            await cache.invalidate(key)
            guard !Task.isCancelled, key == requested else { return }
            result = nil
        }
        let rendered: DiagramResult
        if let hit = cache.cached(key) { rendered = hit }
        else { rendered = await cache.render(key) }
        guard !Task.isCancelled, key == requested, key.width == widthBucket,
              key.automatic == automatic, retrying == retryRequest else { return }
        result = rendered
        if retrying != nil { retryRequest = nil }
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

struct DiagramOptions: Equatable {
    var layout = DiagramLayoutMode.auto
    var palette = DiagramPalette.auto
    var fit = DiagramFit.fitContainer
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
    private(set) var scale: CGFloat = 1
    private var canvas: NSColor = .white
    private(set) var selected: String?
    private(set) var matches = Set<String>()
    private var related = Set<String>()
    private var query = ""
    private var searchOptions = SearchOptions()
    private var paper = Paper.system
    private var currentHit: Int?
    private(set) var currentNode: String?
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
    var offset: CGPoint {
        CGPoint(x: max(0, (bounds.width - pageSize.width)/2), y: max(0, (bounds.height - pageSize.height)/2))
    }
    var geometry: DiagramGeometry? {
        result?.transform.map { DiagramGeometry(transform: $0, offset: offset, scale: scale) }
    }
    func configure(_ value: DiagramResult, scale: Double, canvas: NSColor, selected: String?, query: String,
                   searchOptions: SearchOptions = .init(), currentHit: Int? = nil, paper: Paper = .system) {
        let changedPage = value.data != result?.data
        if changedPage { page = value.data.flatMap(DiagramResult.page) }
        let nodes = value.nodes
        let node = nodes.first { $0.id == selected }
        if changedPage || selected != self.selected {
            if let node {
                related = node.upstream(in: nodes).union(node.downstream(in: nodes))
            } else { related = [] }
        }
        if changedPage || query != self.query || searchOptions != self.searchOptions || currentHit != self.currentHit {
            var index = 0
            matches.removeAll()
            currentNode = nil
            if !query.isEmpty {
                for item in nodes {
                    let count = SearchGroup.occurrences(query, in: item.label, options: searchOptions)
                    guard count > 0 else { continue }
                    matches.insert(item.id)
                    if let currentHit, (index..<(index + count)).contains(currentHit) { currentNode = item.id }
                    index += count
                }
            }
            reveal = nodes.first { $0.id == currentNode }?.frame ?? nodes.first { matches.contains($0.id) }?.frame
            if changedPage && reveal == nil { reveal = node?.frame }
        } else if selected != self.selected {
            reveal = node?.frame
        }
        self.currentHit = currentHit
        self.paper = paper
        self.searchOptions = searchOptions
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
                let current = currentNode == node.id
                let color = NSColor(current ? paper.searchCurrent : paper.searchNormal)
                cg.setFillColor(color.withAlphaComponent(0.4).cgColor)
                cg.fill(rect)
                if current {
                    cg.setStrokeColor(NSColor(paper.ink).cgColor)
                    cg.setLineWidth(2)
                    cg.stroke(rect.insetBy(dx: 1, dy: 1))
                }
            }
            guard let selected else { continue }
            if node.id == selected || related.contains(node.id) {
                let current = node.id == selected
                let accent = NSColor.controlAccentColor
                let ring = CGPath(roundedRect: rect.insetBy(dx: -1.5, dy: -1.5),
                                  cornerWidth: 6, cornerHeight: 6, transform: nil)
                if current {
                    cg.setFillColor(accent.withAlphaComponent(0.12).cgColor)
                    cg.addPath(ring)
                    cg.fillPath()
                }
                cg.setStrokeColor(accent.withAlphaComponent(current ? 1 : 0.5).cgColor)
                cg.setLineWidth(current ? 2.5 : 1)
                cg.addPath(ring)
                cg.strokePath()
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
        case (2, _): onDoubleClick?()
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
    // A stacked inspector can temporarily fit the whole diagram horizontally.
    // AppKit then resets the scroll origin to zero. Remember each scrollable
    // axis in PDF coordinates for the return to the side-by-side arrangement.
    private var pan = CGPoint.zero
    private var resizing = false
    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size, !resizing, canvas.result != nil else {
            super.setFrameSize(newSize)
            return
        }
        resizing = true
        defer { resizing = false }
        let old = documentVisibleRect
        if !old.isEmpty {
            if canvas.pageSize.width > old.width + 0.5 { pan.x = old.minX / canvas.scale }
            if canvas.pageSize.height > old.height + 0.5 { pan.y = old.minY / canvas.scale }
        }
        super.setFrameSize(newSize)
        resizeCanvas()
        canvas.scroll(CGPoint(x: pan.x * canvas.scale, y: pan.y * canvas.scale))
    }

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
    // Keep the PDF point beneath the pointer at the same screen position.
    // Keyboard zoom instead uses the selected node or the viewport centre.
    private var pointer: CGPoint?
    func configure(_ surface: DiagramSurface) {
        let old = documentVisibleRect
        var zoom: (point: CGPoint, screen: CGPoint)?
        if surface.scale != canvas.scale, !old.isEmpty, canvas.result != nil {
            let selected = canvas.result?.nodes.first { $0.id == canvas.selected }?.frame
            let rect = selected.flatMap { canvas.geometry?.rect($0) }
            let center = rect.map { CGPoint(x: $0.midX, y: $0.midY) }.flatMap { old.contains($0) ? $0 : nil }
            let pivot = pointer ?? center ?? CGPoint(x: old.midX, y: old.midY)
            let point = CGPoint(x: (pivot.x - canvas.offset.x) / canvas.scale,
                                y: (pivot.y - canvas.offset.y) / canvas.scale)
            zoom = (point, CGPoint(x: pivot.x - old.minX, y: pivot.y - old.minY))
        }
        pointer = nil
        canvas.configure(surface.result, scale: surface.scale, canvas: surface.canvas,
                         selected: surface.selected, query: surface.query,
                         searchOptions: surface.searchOptions, currentHit: surface.currentHit, paper: surface.paper)
        resizeCanvas()
        if let zoom {
            let point = CGPoint(x: canvas.offset.x + zoom.point.x * surface.scale - zoom.screen.x,
                                y: canvas.offset.y + zoom.point.y * surface.scale - zoom.screen.y)
            canvas.scroll(point)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            pointer = canvas.convert(event.locationInWindow, from: nil)
            onZoom?(event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.005 : 0.12))
        } else if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
                  canvas.pageSize.height <= contentSize.height + 0.5 {
            nextResponder?.scrollWheel(with: event)
        } else { super.scrollWheel(with: event) }
    }
    override func magnify(with event: NSEvent) {
        pointer = canvas.convert(event.locationInWindow, from: nil)
        onZoom?(event.magnification)
    }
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
    var searchOptions = SearchOptions()
    var currentHit: Int?
    var paper = Paper.system

    func makeNSView(context: Context) -> DiagramScrollView { DiagramScrollView(frame: .zero) }
    func updateNSView(_ view: DiagramScrollView, context: Context) {
        view.configure(self)
        view.setAccessibilityIdentifier(embeddedInPin ? "diagram.pinned.canvas" : "diagram.canvas")
        view.canvas.setAccessibilityIdentifier(embeddedInPin ? "diagram.pinned.canvas" : "diagram.canvas")
        view.onNode = onNode
        view.onZoom = onZoom
        view.onDeselect = onDeselect
        view.onDoubleClick = onDoubleClick
    }
}

#endif
