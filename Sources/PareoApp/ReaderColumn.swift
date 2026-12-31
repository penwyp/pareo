#if os(macOS)
import AppKit
import SwiftUI
import PareoCore

// Unrelated publications (find field focus, HUD, notices) must not cause
// LazyVStack to recompute the estimated heights of offscreen rows.
struct ReaderColumn: View, Equatable {
    private struct Content: Equatable {
        let revision: UUID
        let width: ReadingColumnWidth
        let size: Double
        let family: ReadingFontFamily
        let lineHeight: Double
        let codeWrap: Bool
        let options: DiagramOptions
        let pinned, focused: String?
        let folderHit: FolderHit?
        let search: SearchRequest?
        let selected: String?
        let occurrence: Int?
    }
    private let content: Content
    let model: ReaderModel
    let doc: ReadingDocument
    @ObservedObject var position: ReadingPosition
    let paper: Paper

    init(model: ReaderModel, doc: ReadingDocument, position: ReadingPosition, paper: Paper) {
        self.model = model
        self.doc = doc
        self.position = position
        self.paper = paper
        let selection = model.search && model.viewMode == .reading ? model.selection : nil
        content = Content(revision: model.revision, width: model.effectiveColumnWidth,
                          size: model.effectiveFontSize, family: model.effectiveFontFamily,
                          lineHeight: model.preferences.lineHeight, codeWrap: model.preferences.codeWrap,
                          options: model.effectiveDiagramOptions, pinned: model.pinnedBlockID,
                          focused: model.focusedDiagram?.id, folderHit: model.search ? nil : model.folderHit,
                          search: selection == nil ? nil : model.searchRequest,
                          selected: selection?.id, occurrence: selection?.occurrence)
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.content == rhs.content && lhs.paper == rhs.paper && lhs.model === rhs.model
    }

    var body: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 640
            let available = geometry.size.width - (narrow ? 40 : 64)
            let width = content.width.rawValue
            let column = max(100, width == 0 ? available : min(width, available))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(doc.blocks) { block in
                        row(block, column: column, narrow: narrow)
                            .frame(width: column, alignment: .leading)
                            .background(BlockMarker(id: block.id, viewport: model.viewport))
                            .padding(.top, spacing(before: block))
                    }
                }.scrollTargetLayout().frame(width: column)
                    .padding(.bottom, 64).frame(maxWidth: .infinity)
                    .background(ScrollHost(model: model, paper: paper))
            }
            .scrollPosition(id: Binding(get: { position.anchor }, set: { id in
                if let id, id != position.anchor, position.contains(id), !model.viewport.isRestoring {
                    if model.viewport.isScrolling {
                        model.previewScrolled(to: id)
                    } else if model.viewMode == .reading {
                        position.anchor = id
                    }
                }
            }), anchor: .top)
            .onChange(of: geometry.size) { _, _ in model.viewport.reflow(position.anchor, measured: true) }
            .background(paper.background).foregroundStyle(paper.ink).tint(paper.link)
        }
    }

    private func spacing(before block: Block) -> CGFloat {
        guard let index = position.index(of: block.id), index > 0 else { return 36 }
        if block.continuesPrevious { return 0 }
        if block.kind == .heading {
            return switch block.level {
            case 1: 30
            case 2: 26
            case 3: 22
            case 4: 18
            default: 16
            }
        }
        let previous = doc.blocks[index - 1]
        if previous.kind == .heading { return previous.level == 1 ? 12 : previous.level == 2 ? 10 : 8 }
        return block.kind == .list && previous.kind == .list ? 4 : 12
    }

    @ViewBuilder private func row(_ block: Block, column: Double, narrow: Bool) -> some View {
        let hit = content.folderHit.flatMap { $0.id == block.id ? $0 : nil }
        let view = BlockView(block: block, document: doc, size: content.size, paper: paper,
                         columnWidth: column, query: content.search != nil ? model.searchQuery(for: block.id) : hit?.query ?? "",
                         searchOptions: content.search?.options ?? .init(), folderHit: hit,
                         currentHit: block.id == content.selected ? content.occurrence : nil,
                         revision: content.revision, onPin: { model.togglePin(block) },
                         shared: block.kind == .diagram ? model.diagramState(for: block) : nil,
                         cache: model.cache, isPinned: block.id == content.pinned,
                         family: content.family, lineHeight: content.lineHeight,
                         codeWrap: content.codeWrap, narrow: narrow, options: content.options,
                         onFocus: { model.focusDiagram(block, presentation: $0) })
            .equatable().frame(maxWidth: .infinity, alignment: .leading)
        if block.kind == .diagram { view.diagramContext(model: model, block: block) }
        else { view.simultaneousGesture(TapGesture().onEnded { model.clearDiagramFocus() }) }
    }
}

/// Row frames are measured in the native clip view. Saving the point offset
/// separately from the ID keeps a partially visible paragraph in place.
@MainActor final class ReaderViewport: NSObject {
    private let markers = NSMapTable<NSString, BlockMarker.Probe>.strongToWeakObjects()
    private weak var scroll: NSScrollView?
    weak var position: ReadingPosition?
    private var last: (id: String, y: CGFloat)?
    private var pending: (id: String, y: CGFloat)?
    private var restoration: Task<Void, Never>?
    private(set) var isScrolling = false
    var isRestoring: Bool { pending != nil }

    func attach(_ view: NSScrollView, position: ReadingPosition) {
        self.position = position
        guard scroll !== view else { return }
        scroll = view
        let center = NotificationCenter.default
        center.removeObserver(self)
        view.contentView.postsBoundsChangedNotifications = true
        center.addObserver(self, selector: #selector(record), name: NSView.boundsDidChangeNotification,
                           object: view.contentView)
        center.addObserver(self, selector: #selector(startScroll), name: NSScrollView.willStartLiveScrollNotification,
                           object: view)
        center.addObserver(self, selector: #selector(endScroll), name: NSScrollView.didEndLiveScrollNotification,
                           object: view)
    }

    func register(_ probe: BlockMarker.Probe) {
        markers.setObject(probe, forKey: probe.blockID as NSString)
    }

    func offset(_ id: String?) -> CGFloat? {
        guard let id, let marker = markers.object(forKey: id as NSString), marker.window != nil,
              let clip = scroll?.contentView, marker.enclosingScrollView === scroll else { return nil }
        return marker.convert(marker.bounds, to: clip).minY - clip.bounds.minY
    }

    @objc private func record() {
        guard pending == nil, let id = position?.anchor, let y = offset(id) else { return }
        last = (id, y)
    }
    @objc private func startScroll() { isScrolling = true; cancel() }
    @objc private func endScroll() { isScrolling = false; record() }

    func cancel() {
        restoration?.cancel()
        restoration = nil
        pending = nil
        last = nil
    }

    func reflow(_ id: String?, measured: Bool = false) {
        guard let id, !isScrolling, pending?.id != id else { return }
        let previous = last?.id == id ? last?.y : nil
        guard let y = measured ? previous ?? offset(id) : offset(id) ?? previous else { return }
        restore(id, y: y)
    }

    func restore(_ id: String, y: CGFloat) {
        guard !isScrolling else { return }
        restoration?.cancel()
        pending = (id, y)
        restoration = Task { [weak self] in
            // LazyVStack may first estimate the height of rows above the target.
            // Recheck after layout, but never chase an anchor after the user scrolls.
            for delay in [0, 16, 32, 64] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                if let scroll, let current = offset(id), let document = scroll.documentView {
                    let clip = scroll.contentView
                    let delta = current - y
                    if abs(delta) > 0.5 {
                        var origin = clip.bounds.origin
                        origin.y = min(max(0, document.bounds.height - clip.bounds.height), max(0, origin.y + delta))
                        clip.scroll(to: origin)
                        scroll.reflectScrolledClipView(clip)
                    }
                }
            }
            self?.pending = nil
            self?.record()
        }
    }

    func heightChanged(above id: String) {
        guard let position, let anchor = position.anchor,
              let changed = position.index(of: id), let current = position.offset, changed < current,
              last?.id == anchor else { return }
        reflow(anchor, measured: true)
    }
}

struct BlockMarker: NSViewRepresentable {
    let id: String
    let viewport: ReaderViewport
    final class Probe: NSView {
        var blockID = ""
        weak var viewport: ReaderViewport?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func setFrameSize(_ newSize: NSSize) {
            if window != nil, frame.height > 0, newSize.height > 0, abs(newSize.height - frame.height) > 0.5 {
                viewport?.heightChanged(above: blockID)
            }
            super.setFrameSize(newSize)
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {
        view.blockID = id
        view.viewport = viewport
        viewport.register(view)
    }
}
#endif
