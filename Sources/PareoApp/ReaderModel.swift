#if os(macOS)
import AppKit
import Combine
import SwiftUI
import PareoCore

struct DocumentStats: Sendable, Equatable {
    private(set) var wordCount = 0
    private(set) var characterCount = 0
    private(set) var headingCount = 0
    private(set) var diagramCount = 0
    var estimatedMinutes: Int { max(1, (wordCount + 349) / 350) }

    init(_ document: ReadingDocument? = nil) {
        guard let document else { return }
        headingCount = document.headings.count
        diagramCount = document.diagramCount
        count(document.blocks[...])
    }

    // Split large documents into a bounded number of independent ranges.
    // Each task needs at most the last scalar of the preceding text chunk.
    private mutating func count(_ blocks: ArraySlice<Block>, insideWord previous: Bool = false) {
        var insideWord = previous
        for block in blocks {
            if !block.continuesPrevious { insideWord = false }
            if block.kind == .table {
                for cell in block.rows.joined() {
                    insideWord = false
                    for run in cell { count(run.text, insideWord: &insideWord) }
                }
            } else {
                for run in block.runs { count(run.text, insideWord: &insideWord) }
            }
        }
    }

    static func measure(_ doc: ReadingDocument) async -> DocumentStats {
        let n = doc.blocks.count
        guard doc.byteCount >= 1_048_576, n > 16 else { return DocumentStats(doc) }
        return await withTaskGroup(of: DocumentStats.self) { group in
            let span = (n + 7) / 8
            for start in stride(from: 0, to: n, by: span) {
                group.addTask {
                    var result = DocumentStats()
                    let range = start..<min(n, start + span)
                    var insideWord = false
                    if start > 0, doc.blocks[start].continuesPrevious,
                       let last = doc.blocks[start - 1].runs.last?.text.unicodeScalars.last {
                        insideWord = !isHan(last) && (last.properties.isAlphabetic || last.properties.numericType != nil)
                    }
                    result.count(doc.blocks[range], insideWord: insideWord)
                    return result
                }
            }
            var total = DocumentStats()
            total.headingCount = doc.headings.count
            total.diagramCount = doc.diagramCount
            for await partial in group {
                total.wordCount += partial.wordCount
                total.characterCount += partial.characterCount
            }
            return total
        }
    }

    static func isHan(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4dbf, 0x4e00...0x9fff, 0xf900...0xfaff, 0x20000...0x323af: true
        default: false
        }
    }

    // Keep word boundaries across emphasis runs and the reader's 12k text chunks.
    private mutating func count(_ text: String, insideWord: inout Bool) {
        for scalar in text.unicodeScalars {
            characterCount += 1
            let isWord: Bool
            switch scalar.value {
            case 48...57, 65...90, 97...122: isWord = true
            case 0...127: isWord = false
            case _ where Self.isHan(scalar):
                wordCount += 1
                isWord = false
            default: isWord = scalar.properties.isAlphabetic || scalar.properties.numericType != nil
            }
            if isWord && !insideWord { wordCount += 1 }
            insideWord = isWord
        }
    }
}

enum SidebarSource: String, CaseIterable {
    case outline = "目录", files = "文件", history = "历史", folderSearch = "文件夹查找"
}

struct OpenErrorNotice {
    let fileName: String
    let reason: String
    let chooseAgain: @MainActor () -> Void
}

struct ReloadNotice: Identifiable {
    let id = UUID()
    let message = "外部修改已重新读取"
    let changedBlockID: String?
}

struct FolderHit: Equatable {
    let id: String
    let line: Int
    let query: String
    let request = UUID()
}

struct ToastNotice: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let icon: String
}

@MainActor final class DiagramSharedState: ObservableObject {
    @Published var automatic: Bool?
    @Published var showSource = false
    @Published var selectedNode: String?
}

private struct DocumentIndex: Sendable {
    struct Location: Sendable {
        let offset: Int
        let heading: String?
        let title: String
        let path: [String]
    }
    var locations: [String: Location] = [:]
    var diagrams: [Block] = []

    init(_ document: ReadingDocument) {
        locations.reserveCapacity(document.blocks.count)
        var heading: String?, title = "", stack: [(level: Int, name: String)] = [], path = [String]()
        for (offset, block) in document.blocks.enumerated() {
            if block.kind == .heading {
                heading = block.id
                title = block.text
                while let prior = stack.last, prior.level >= block.level { stack.removeLast() }
                stack.append((block.level, title))
                path = stack.map(\.name)
            }
            if block.kind == .diagram { diagrams.append(block) }
            locations[block.id] = Location(offset: offset, heading: heading, title: title, path: path)
        }
    }
}

@MainActor final class ReadingPosition: ObservableObject {
    @Published var anchor: String? { didSet { update() } }
    @Published private(set) var progress: Double = 0
    @Published private(set) var activeHeadingTitle = ""
    private var locations: [String: DocumentIndex.Location] = [:]
    private var current: DocumentIndex.Location? { anchor.flatMap { locations[$0] } }
    var headingPath: [String] { current?.path ?? [] }
    func headingPath(for id: String) -> [String]? { locations[id]?.path }
    var active: String? { current?.heading }
    var offset: Int? { current?.offset }
    func index(of id: String) -> Int? { locations[id]?.offset }
    func contains(_ id: String) -> Bool { locations[id] != nil }
    func index(_ document: ReadingDocument) { index(DocumentIndex(document)) }
    fileprivate func index(_ index: DocumentIndex) {
        locations = index.locations
        update()
    }
    private func update() {
        let item = current
        let fraction = Double(item?.offset ?? 0) / Double(max(1, locations.count - 1))
        if progress != fraction { progress = fraction }
        if activeHeadingTitle != item?.title ?? "" { activeHeadingTitle = item?.title ?? "" }
    }
}

private struct LoadedDocument: Sendable {
    let document: ReadingDocument
    let index: DocumentIndex
    let stats: DocumentStats
    let stamp: FileStamp?
    let plainText: PlainTextDocument?
    let metadata: SourceDocument
    let text: String
    let lines: SourceLineIndex?

    // swift-markdown's recursive fallback needs more stack than a normal
    // cooperative worker. Use the same bounded path for disk and live previews.
    init(url: URL?, preview: String?, encoding: String) async throws {
        let source: SourceDocument
        if let preview {
            stamp = nil
            source = SourceDocument(text: preview)
        } else if let url {
            let before = FileStamp(url)
            source = try Reader.readSource(url)
            guard before == FileStamp(url) else { throw CocoaError(.fileReadUnknown) }
            stamp = before
        } else {
            throw DocumentError.notRegularFile
        }
        let text = preview ?? source.normalizedText
        self.text = text
        metadata = source
        lines = preview == nil ? SourceLineIndex(text) : nil
        let kind = Reader.kind(for: url)
        let bytes = source.byteCount
        let doc: ReadingDocument
        if kind == .plain {
            let plain = try PlainTextDocument(source.text, encoding: preview == nil ? source.logEncoding : encoding,
                                              url: url, byteCount: bytes)
            plainText = plain
            doc = plain.document
        } else {
            plainText = nil
            doc = await withCheckedContinuation { continuation in
                let parser = Thread {
                    continuation.resume(returning: Reader.parse(text, url: url, kind: kind, byteCount: bytes))
                }
                parser.name = "Pareo Markdown"
                parser.qualityOfService = .userInitiated
                parser.stackSize = 8 * 1024 * 1024
                parser.start()
            }
        }
        try Task.checkCancellation()
        document = doc
        if doc.byteCount < 1_048_576 {
            index = DocumentIndex(doc)
            stats = DocumentStats(doc)
        } else {
            async let measured = DocumentStats.measure(doc)
            index = DocumentIndex(doc)
            stats = await measured
        }
    }
}

private actor DocumentLoader {
    private var active = 0
    func load(_ url: URL?, preview: String? = nil, encoding: String = "UTF-8") async -> Result<LoadedDocument, Error> {
        while active >= 2 {
            if Task.isCancelled { return .failure(CancellationError()) }
            try? await Task.sleep(for:.milliseconds(10))
        }
        if Task.isCancelled { return .failure(CancellationError()) }
        active += 1
        defer { active -= 1 }
        do { return .success(try await LoadedDocument(url: url, preview: preview, encoding: encoding)) }
        catch { return .failure(error) }
    }
}
struct FileStamp: Equatable {
    let modifiedSeconds, modifiedNanos, changedSeconds, changedNanos: Int
    let size: Int64
    let inode: UInt64
    init?(_ url: URL) {
        // An in-place writer can preserve both length and modification time.
        // stat follows symlinks and returns both timestamps in one snapshot.
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
        size = info.st_size
        inode = info.st_ino
    }
}

// The directory survives an editor's rename-over save. The file descriptor
// catches writes to the current inode that don't change directory entries.
@MainActor private final class FileWatch {
    let url: URL
    let events = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    private var directory, file: DispatchSourceFileSystemObject?
    private var inode: UInt64?
    init(_ url: URL) {
        self.url = url.resolvingSymlinksInPath()
        directory = monitor(self.url.deletingLastPathComponent())
        attach(FileStamp(self.url))
    }
    func attach(_ stamp: FileStamp?) {
        if stamp?.inode == inode, file != nil { return }
        file?.cancel()
        file = stamp == nil ? nil : monitor(url)
        inode = stamp?.inode
    }
    func stop() {
        directory?.cancel(); file?.cancel()
        events.continuation.finish()
    }
    private func monitor(_ url: URL) -> DispatchSourceFileSystemObject? {
        let fd = Darwin.open(url.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke], queue: .main)
        let continuation = events.continuation
        source.setEventHandler { continuation.yield(()) }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        return source
    }
}

@MainActor final class ReaderModel: ObservableObject, DocumentBuffer {
    enum ViewMode: String { case reading, source, split }
    @Published private(set) var viewMode = ViewMode.reading
    @Published var isEditing = false
    @Published var isDirty = false { didSet { window?.isDocumentEdited = isDirty } }
    @Published var externalConflict = false
    var pendingConflictPresentation = false
    @Published var editPrompt: EditPrompt? {
        didSet { if oldValue != editPrompt { windowGuard?.show(editPrompt) } }
    }
    @Published var previewPending = false
    @Published var sourceTarget: PlainTextTarget?
    @Published private(set) var caretLine = 1
    @Published private(set) var caretColumn = 1
    @Published var syncOverride: Bool?
    var syncScroll: Bool { syncOverride ?? preferences.syncScrolling }
    var sourceMetadata = SourceDocument(text: "")
    var sourceLines = SourceLineIndex("")
    var sourceID = UUID()
    lazy var sourcePane = SourceEditorPane()
    private(set) var sourceText = ""
    var savedText = ""
    private(set) var editRevision = UUID()
    private var previewTask: Task<Void, Never>?
    private var sourceTop = 1
    private var pendingSourceLine: (line: Int, caret: Bool)?
    private var sourceAnchor: String?
    var windowGuard: ReaderWindowDelegate?
    var pendingDecision: ((Bool) -> Void)?
    var selectDestination: ((String) -> URL?)?
    var documentTitle: String { openURL?.lastPathComponent ?? (document == nil ? "Pareo" : "未命名") }

    @Published var document: ReadingDocument?
    @Published var openError: OpenErrorNotice?
    @Published var reloadNotice: ReloadNotice?
    var error: String? { openError.map { "\($0.fileName) · \($0.reason)" } }
    @Published var busy = false {
        didSet { if !busy { presentPendingConflict() } }
    }
    let position = ReadingPosition()
    let viewport = ReaderViewport()
    let sidebarState = SidebarState()
    var anchor: String? {
        get { position.anchor }
        set { viewport.cancel(); position.anchor = newValue }
    }
    @Published var openURL: URL?
    @Published var query = ""
    @Published var searchOptions = SearchOptions()
    var searchRequest: SearchRequest {
        SearchRequest(query: query, options: searchOptions, source: viewMode != .reading)
    }
    private(set) var plainText: PlainTextDocument?
    @Published private(set) var plainTarget: PlainTextTarget?
    @Published var showGoToLine = false
    private var plainLine = 1
    private var plainHits = PlainMatches()
    private var savePlainPosition: Task<Void, Never>?
    var plainMatch: NSRange? { resultsCurrent ? plainHits[matchIndex] : nil }
    func plainMatches(in range: NSRange) -> [NSRange] {
        resultsCurrent ? plainHits.intersecting(range) : []
    }
    @Published private(set) var revision = UUID()
    @Published var showSidebar: Bool { willSet { if newValue != showSidebar { viewport.reflow(anchor) } } }
    @Published var sidebarSource: SidebarSource
    @Published var sidebarWidth: CGFloat = 236 {
        willSet { viewport.reflow(anchor) }
        didSet { if !(180...320).contains(sidebarWidth) { sidebarWidth = min(320, max(180, sidebarWidth)) } }
    }
    @Published private(set) var sidebarFocusRequest = 0
    @Published var narrowDrawer = false
    @Published private(set) var isFocusMode = false
    private enum PopoverAnchor { case appearanceMenu, appearanceToolbar, themeMenu, themeToolbar }
    private var dismissalEvent: NSEvent?
    @Published private var popoverAnchor: PopoverAnchor?
    private func present(_ anchor: PopoverAnchor, _ presented: Bool) {
        // A dismissed popover can write back after the next one has opened.
        if presented { popoverAnchor = anchor }
        else if popoverAnchor == anchor { dismissAppearance() }
    }
    var showAppearance: Bool {
        get { popoverAnchor == .appearanceMenu }
        set { present(.appearanceMenu, newValue) }
    }
    var toolbarAppearance: Bool {
        get { popoverAnchor == .appearanceToolbar }
        set { present(.appearanceToolbar, newValue) }
    }
    var showTheme: Bool {
        get { popoverAnchor == .themeMenu }
        set { present(.themeMenu, newValue) }
    }
    var toolbarTheme: Bool {
        get { popoverAnchor == .themeToolbar }
        set { present(.themeToolbar, newValue) }
    }
    var isAnyAppearancePopoverPresented: Bool { popoverAnchor != nil }
    var allowsReaderShortcuts: Bool {
        document != nil && !commandPalette && !isAnyAppearancePopoverPresented && !showGoToLine
    }
    func dismissAppearance() {
        guard popoverAnchor != nil else { return }
        if let event = NSApp?.currentEvent, event.type == .keyDown, event.keyCode == 53 {
            dismissalEvent = event
        }
        popoverAnchor = nil
    }
    @Published var dropCount = 0
    @Published var showEmptyOpen = false
    @Published private(set) var awaitingStartup = false
    @Published private(set) var pendingURL: URL?
    @Published var paperOverride: Paper? { willSet { if newValue != paperOverride { viewport.reflow(anchor) } } }
    @Published var fontSizeOverride: Double? {
        willSet { viewport.reflow(anchor) }
        didSet { if let size = fontSizeOverride, !(12...30).contains(size) { fontSizeOverride = min(30, max(12, size)) } }
    }
    @Published var columnWidthOverride: ReadingColumnWidth? { willSet { if newValue != columnWidthOverride { viewport.reflow(anchor) } } }
    @Published var fontFamilyOverride: ReadingFontFamily? { willSet { if newValue != fontFamilyOverride { viewport.reflow(anchor) } } }
    @Published private(set) var focusedDiagram: Block?
    private weak var diagramPresentation: DiagramPresentation?
    @Published private(set) var folderHit: FolderHit?
    private var savedSidebar: (visible: Bool, drawer: Bool, source: SidebarSource)?
    private var narrow = false
    var sidebarVisible: Bool { !isFocusMode && (narrow ? narrowDrawer : showSidebar) }
    var showOutline: Bool { sidebarVisible && sidebarSource == .outline && window?.isVisible == true }
    var effectivePaper: Paper { paperOverride ?? preferences.defaultPaper }
    var effectiveFontSize: Double { fontSizeOverride ?? preferences.defaultFontSize }
    var effectiveColumnWidth: ReadingColumnWidth { columnWidthOverride ?? preferences.defaultColumnWidth }
    var effectiveFontFamily: ReadingFontFamily { fontFamilyOverride ?? preferences.defaultFontFamily }
    var effectiveDiagramOptions: DiagramOptions {
        DiagramOptions(layout: preferences.diagramLayout, palette: preferences.diagramPalette, fit: preferences.diagramFit)
    }
    var hasTypographyOverride: Bool {
        fontSizeOverride != nil || columnWidthOverride != nil || fontFamilyOverride != nil
    }
    var hasAppearanceOverride: Bool { paperOverride != nil || hasTypographyOverride }
    func resetTypographyOverrides() {
        fontSizeOverride = nil
        columnWidthOverride = nil
        fontFamilyOverride = nil
    }
    func resetDocumentAppearance() {
        paperOverride = nil
        resetTypographyOverrides()
    }
    func applyCurrentThemeAsDefault() {
        preferences.defaultPaper = effectivePaper
        paperOverride = nil
        showToast("已设为默认主题")
    }
    @Published var search = false
    @Published private(set) var focusRequest = 0
    @Published private var groups: [SearchGroup] = []
    private var resultsCurrent: Bool { matchRevision == revision && matchedRequest == searchRequest }
    private var matchedIDs: Set<String> = []
    func searchQuery(for id: String) -> String {
        resultsCurrent && matchedIDs.contains(id) ? query : ""
    }
    var matches: [String] { resultsCurrent ? groups.map(\.id) : [] }
    var hitCount: Int { resultsCurrent ? groups.last?.hits.upperBound ?? 0 : 0 }
    var searchStatus: String {
        if query.isEmpty { return "" }
        if !resultsCurrent { return "查找中…" }
        return hasNoMatches ? "0 个匹配" : matchCount
    }
    var hasNoMatches: Bool {
        !query.isEmpty && resultsCurrent && hitCount == 0
    }
    var selection: (id: String, occurrence: Int)? { resultsCurrent ? selectedHit : nil }
    private var selectedHit: (id: String, occurrence: Int)? {
        var low = 0, high = groups.count
        while low < high {
            let mid = (low + high) / 2
            let group = groups[mid]
            if matchIndex < group.hits.lowerBound { high = mid }
            else if matchIndex >= group.hits.upperBound { low = mid + 1 }
            else { return (group.id, matchIndex - group.hits.lowerBound) }
        }
        return nil
    }
    @Published private(set) var pinned: Block? { willSet { if newValue != pinned { viewport.reflow(anchor) } } }
    private var matchRevision: UUID?
    private var matchedRequest: SearchRequest?
    @Published private var matchIndex = -1
    private var job: Task<Void, Never>?
    private var generation = UUID()

    private static let loader = DocumentLoader()
    var loadedStamp: FileStamp?
    let id = UUID()
    let coordinator: SessionCoordinator
    var preferences: PreferencesStore { coordinator.preferences }
    var defaults: UserDefaults { coordinator.defaults }
    var cache: DiagramCache { coordinator.cache }
    var recents: RecentDocumentsStore { coordinator.recents }
    var recentDocuments: [RecentDocument] { recents.documents }
    var canonicalDocument: CanonicalDocument?
    weak var window: NSWindow?
    weak var tabParent: NSWindow?
    var requestsSeparateWindow = false
    weak var scrollView: NSScrollView?
    private weak var previousResponder: NSResponder?
    private var observations = Set<AnyCancellable>()
    private var fade: Task<Void, Never>?
    private var history: [RecentDocument] = []
    private var forwardHistory: [RecentDocument] = []
    var canGoBack: Bool { !history.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }
    private(set) var diagramStates: [String: DiagramSharedState] = [:]
    private(set) var diagrams: [Block] = []
    var pinnedBlockID: String? { pinned?.id }
    @Published private(set) var stats = DocumentStats()
    @Published var fileFilter = ""
    @Published var commandPalette = false {
        didSet {
            guard oldValue != commandPalette else { return }
            if commandPalette {
                let responder = window?.firstResponder
                previousResponder = (responder as? NSTextView)?.delegate as? NSControl ?? responder
            } else {
                let responder = previousResponder
                DispatchQueue.main.async { [weak self, weak responder] in
                    guard let self, !self.commandPalette else { return }
                    self.window?.makeFirstResponder(responder)
                }
            }
        }
    }
    @Published private(set) var toast: ToastNotice?

    convenience init(defaults: UserDefaults = .standard, cache: DiagramCache = .shared) {
        self.init(coordinator: SessionCoordinator(defaults: defaults, cache: cache))
    }

    init(coordinator: SessionCoordinator) {
        self.coordinator = coordinator
        let initial = coordinator.preferences.defaultSidebar
        showSidebar = initial != .hidden
        sidebarSource = switch initial {
        case .hidden, .outline: .outline
        case .files: .files
        case .history: .history
        }
        coordinator.register(self)
        preferences.objectWillChange.sink { [weak self] in
            guard let self else { return }
            viewport.reflow(anchor)
            objectWillChange.send()
        }.store(in: &observations)
        for publisher in [recents.objectWillChange, coordinator.commands.objectWillChange] {
            publisher.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &observations)
        }
        position.$anchor.removeDuplicates().debounce(for: .milliseconds(350), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.savePosition() }.store(in: &observations)
    }

    deinit { previewTask?.cancel(); fade?.cancel(); job?.cancel(); savePlainPosition?.cancel() }

    func toggleSourcePreview() {
        guard document != nil, !busy, !isComposing else { return }
        if viewMode == .reading {
            setViewMode(.source)
        } else if isEditing {
            endEditing()
            return
        } else {
            setViewMode(.reading)
        }
    }

    // Keep source selection and undo in one TextKit view across mode changes.
    // Only explicit source gestures drive the reader. Only live reader scrolling
    // drives the source, so layout and programmatic reveals cannot feed back.
    func setViewMode(_ mode: ViewMode) {
        guard document != nil, !isComposing else { return }
        if isFocusMode { toggleFocusMode() }
        guard mode != viewMode else { return }
        if mode == .reading && isEditing { endEditing(); return }
        viewport.reflow(anchor)
        let previous = viewMode
        if previous == .reading && sourceAnchor != anchor {
            sourceTop = previewLine ?? 1
        } else if previous != .reading, let visible = sourcePane.visibleAnchor {
            // Arrow keys and insertion can scroll TextKit without a wheel event.
            sourceTop = visible
        }
        viewMode = mode
        clearDiagramFocus()
        showGoToLine = false
        if mode != .reading {
            revealSource(sourceTop)
        }
        if previous == .source && (mode == .reading || syncScroll) { alignPreview(to: sourceTop) }
        sourceAnchor = anchor
        if search {
            matchRevision = nil
            Task { [weak self] in await self?.refreshSearch(debounce: false) }
        }
    }

    var isComposing: Bool { isEditing && sourcePane.isComposing }

    private func revealSource(_ line: Int, range: NSRange? = nil, moveCaret: Bool = false) {
        sourceTop = min(max(1, line), sourceLines.count)
        sourceTarget = PlainTextTarget(line: sourceTop, range: range, moveCaret: moveCaret)
    }

    func sourceCaret(line: Int, column: Int) {
        guard !isComposing else { return }
        if caretLine != line { caretLine = line }
        if caretColumn != column { caretColumn = column }
        if viewMode == .split && syncScroll { alignPreview(to: line, fromCaret: true) }
    }

    func sourceScrolled(_ line: Int) {
        guard viewMode != .reading, !isComposing else { return }
        sourceTop = line
        if viewMode == .source || syncScroll { alignPreview(to: line) }
    }

    func previewScrolled(to id: String) {
        guard position.contains(id) else { return }
        position.anchor = id
        if let line = previewLine { previewScrolled(toLine: line) }
    }

    func previewScrolled(toLine line: Int) {
        guard viewMode == .split, syncScroll, !isComposing else { return }
        pendingSourceLine = nil
        sourceAnchor = anchor
        if sourceTop != line { revealSource(line) }
    }

    private func alignPreview(to line: Int, fromCaret: Bool = false) {
        guard let document else { return }
        if previewPending { pendingSourceLine = (line, fromCaret); return }
        if let plainText {
            let target = min(max(1, line), plainText.lineStarts.count)
            updatePlainPosition(target)
            plainTarget = PlainTextTarget(line: target)
        } else if let id = blockID(for: line, in: document.blocks), anchor != id {
            if fromCaret, let y = viewport.offset(id), y >= 0,
               y < (scrollView?.contentSize.height ?? 0) - 24 { return }
            anchor = id
        }
        sourceAnchor = anchor
    }

    // Blocks are emitted in source order. A scroll or caret event must not
    // scan every paragraph of a large document on the main thread.
    private func blockID(for line: Int, in blocks: [Block]) -> String? {
        var low = 0, high = blocks.count
        while low < high {
            let middle = (low + high) / 2
            if blocks[middle].endLine < line { low = middle + 1 }
            else { high = middle }
        }
        guard low < blocks.count else { return blocks.last?.id }
        if low > 0 && line - blocks[low - 1].endLine <= blocks[low].line - line {
            return blocks[low - 1].id
        }
        return blocks[low].id
    }

    func beginEditing() {
        guard preferences.allowEditing, document != nil, !busy, !isEditing else { return }
        if let openURL, canonicalDocumentURL(openURL) != canonicalDocument?.url {
            reload()
            showToast("文档位置已改变，请在重新读取后开始编辑", icon: "arrow.clockwise")
            return
        }
        if let owner = canonicalDocument?.buffer as? ReaderModel, owner !== self {
            owner.activate()
            owner.showToast("已在此窗口编辑")
            return
        }
        canonicalDocument?.buffer = self
        isEditing = true
        setViewMode(.split)
        if let openURL, !canWrite(openURL) {
            showToast("原文件只读，已进入草稿编辑。保存时请另存为新文件。", icon: "lock")
        } else if sourceMetadata.isLossy {
            showToast("原文含无法解码的字节，草稿只能另存为新文件。", icon: "exclamationmark.triangle")
        }
    }

    func makeUntitled() {
        guard document == nil, !busy, preferences.allowEditing else { return }
        awaitingStartup = false
        document = Reader.parse("")
        beginEditing()
    }

    func releaseEditor() {
        if canonicalDocument?.buffer === self { canonicalDocument?.buffer = nil }
        isEditing = false
    }

    func endEditing() {
        guard isEditing else { return }
        confirmChanges { [weak self] proceed in
            guard let self, proceed else { return }
            if self.isDirty, self.openURL != nil {
                self.reloadDiscardingChanges(returnTo: .reading)
            } else {
                if self.isDirty {
                    self.previewTask?.cancel()
                    self.sourceText = ""
                    self.sourceID = UUID()
                    self.sourceLines = SourceLineIndex("")
                    let empty = Reader.parse("")
                    self.document = empty
                    self.position.index(empty)
                    self.stats = DocumentStats()
                    self.diagrams = []
                    self.diagramStates = [:]
                    self.clearDiagramFocus()
                    self.pin(nil)
                    self.endSearch()
                    DiagramWindowController.closeAll(for: self)
                    self.caretLine = 1
                    self.caretColumn = 1
                    self.sourceTop = 1
                    self.pendingSourceLine = nil
                    self.anchor = nil
                    self.revision = UUID()
                    self.isDirty = false
                    self.previewPending = false
                }
                self.releaseEditor()
                self.setViewMode(.reading)
            }
        }
    }

    func sourceChanged(_ text: String, updateIndex: Bool = true) {
        guard isEditing, !isComposing else { return }
        if updateIndex { sourceLines = SourceLineIndex(text) }
        sourceText = text
        isDirty = text.utf8.count != savedText.utf8.count || !text.utf8.elementsEqual(savedText.utf8)
        matchRevision = nil
        schedulePreview()
    }

    func schedulePreview() {
        previewTask?.cancel()
        editRevision = UUID()
        let token = editRevision, url = openURL
        previewPending = true
        previewTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self else { return }
            while isComposing {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            let result = await Self.loader.load(url, preview: sourceText, encoding: sourceMetadata.logEncoding)
            guard !Task.isCancelled, token == editRevision, url == openURL else { return }
            while isComposing {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            guard !Task.isCancelled, token == editRevision else { return }
            previewPending = false
            guard case .success(let loaded) = result else { return }
            let oldID = anchor, line = previewLine, y = viewport.offset(oldID)
            let doc = loaded.document
            if diagrams != loaded.index.diagrams {
                diagrams = loaded.index.diagrams
                rebindDiagrams()
            }
            document = doc
            plainText = loaded.plainText
            stats = loaded.stats
            position.index(loaded.index)
            revision = UUID()
            let restored = doc.restoreAnchor(oldID, line: line)
            if anchor != restored { anchor = restored }
            if let restored, let y { viewport.restore(restored, y: y) }
            if let plainText {
                plainLine = min(plainLine, plainText.lineStarts.count)
                plainTarget = PlainTextTarget(line: plainLine)
            }
            if let pendingSourceLine, viewMode == .source || (syncScroll && viewMode == .split) {
                alignPreview(to: pendingSourceLine.line, fromCaret: pendingSourceLine.caret)
            }
            pendingSourceLine = nil
            if search { await refreshSearch(debounce: false, preserve: true) }
        }
    }

    func prepareStartup() {
        awaitingStartup = true
        if !coordinator.waitingForLaunchFiles { finishStartup() }
    }

    func finishStartup() {
        guard awaitingStartup else { return }
        awaitingStartup = false
        showEmptyOpen = preferences.startupBehavior == .emptyOpen
        guard preferences.startupBehavior == .restoreLast,
              !defaults.bool(forKey: "pareo.closedLastDocument"),
              let entry = recentDocuments.first,
              FileManager.default.isReadableFile(atPath: entry.url.path) else { return }
        openInPlace(entry.url, restore: entry)
    }

    var sourceLine: Int? {
        if viewMode == .source { return sourceTop }
        return previewLine
    }
    private var previewLine: Int? {
        if plainText != nil { return plainLine }
        guard let index = position.offset, let blocks = document?.blocks, blocks.indices.contains(index) else { return nil }
        return blocks[index].line
    }
    private var currentPlace: RecentDocument? {
        openURL.map { RecentDocument(url: $0, lastAnchorID: anchor, lastHeadingTitle: position.activeHeadingTitle,
                                    lastSourceLine: sourceLine, lastHeadingPath: position.headingPath,
                                    viewportOffset: viewport.offset(anchor)) }
    }
    func savePosition() {
        guard let url = openURL, let anchor else { return }
        recents.updatePosition(url, anchor: anchor, heading: position.activeHeadingTitle, line: sourceLine,
                               path: position.headingPath, offset: viewport.offset(anchor))
    }
    func finishReading() {
        pendingConflictPresentation = false
        editPrompt = nil
        let pending = pendingDecision
        pendingDecision = nil
        pending?(false)
        previewTask?.cancel()
        releaseEditor()
        DiagramWindowController.closeAll(for: self)
        savePlainPosition?.cancel()
        savePosition()
        awaitingStartup = false
        job?.cancel()
        pendingURL = nil
        busy = false
    }
    func activate() {
        if let window {
            window.tabGroup?.selectedWindow = window
            window.makeKeyAndOrderFront(nil)
        }
    }

    var subtitle: String {
        guard let url = openURL else { return "" }
        return (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    func setNarrow(_ value: Bool) {
        guard narrow != value else { return }
        narrow = value
        narrowDrawer = false
    }
    func toggleOutline() {
        if isFocusMode { toggleFocusMode() }
        if narrow { narrowDrawer.toggle() } else { showSidebar.toggle() }
    }
    func selectSidebar(_ source: SidebarSource) {
        if isFocusMode { toggleFocusMode() }
        sidebarSource = source
        if narrow { narrowDrawer = true } else { showSidebar = true }
        sidebarFocusRequest += 1
    }
    func toggleFocusMode() {
        if let savedSidebar {
            self.savedSidebar = nil
            showSidebar = savedSidebar.visible
            narrowDrawer = narrow && savedSidebar.drawer
            sidebarSource = savedSidebar.source
            isFocusMode = false
        } else {
            savedSidebar = (showSidebar, narrowDrawer, sidebarSource)
            showSidebar = false
            narrowDrawer = false
            dismissAppearance()
            isFocusMode = true
        }
    }

    func diagramState(for block: Block) -> DiagramSharedState {
        if let state = diagramStates[block.id] { return state }
        let state = DiagramSharedState()
        // A disappearing LazyVStack row can still render after a reload.
        if position.contains(block.id) { diagramStates[block.id] = state }
        return state
    }
    func pin(_ block: Block?) { pinned = block }
    func togglePin(_ block: Block) { pin(block.id == pinnedBlockID ? nil : block) }
    func navigate(_ id: String) {
        guard position.contains(id), anchor != id else { return }
        if let currentPlace { history.append(currentPlace) }
        forwardHistory.removeAll()
        objectWillChange.send()
        anchor = id
        if viewMode != .reading, let line = previewLine { revealSource(line) }
        clearDiagramFocus()
    }
    func goToBoundary(end: Bool) {
        if let plainText { goToLine(end ? plainText.lineStarts.count : 1); return }
        if let blocks = document?.blocks, let target = end ? blocks.last : blocks.first { navigate(target.id) }
    }
    func page(_ delta: Int) {
        if delta < 0 { scrollView?.pageUp(nil) } else { scrollView?.pageDown(nil) }
    }
    func updatePlainPosition(_ line: Int) {
        guard let plainText, plainLine != line, (1...plainText.lineStarts.count).contains(line) else { return }
        plainLine = line
        if let id = blockID(for: line, in: plainText.document.blocks), id != anchor { anchor = id }
        savePlainPosition?.cancel()
        savePlainPosition = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.savePosition()
        }
    }
    func goToLine(_ line: Int) {
        if viewMode != .reading {
            guard !isComposing, (1...sourceLines.count).contains(line) else { return }
            showGoToLine = false
            revealSource(line, moveCaret: isEditing)
            sourceScrolled(line)
            return
        }
        guard let plainText, (1...plainText.lineStarts.count).contains(line) else { return }
        showGoToLine = false
        updatePlainPosition(line)
        plainTarget = PlainTextTarget(line: line)
    }
    func goToLine() {
        if viewMode != .reading || plainText != nil { showGoToLine = true; return }
        let alert = NSAlert()
        alert.messageText = "跳至行"
        let number = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        number.placeholderString = "输入行号"
        alert.accessoryView = number
        alert.addButton(withTitle: "前往")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = number
        guard alert.runModal() == .alertFirstButtonReturn, let line = Int(number.stringValue), line > 0,
              let block = document?.blocks.last(where: { $0.line <= line }) else { return }
        navigate(block.id)
    }

    func focusDiagram(_ block: Block, presentation: DiagramPresentation) {
        focusedDiagram = block
        diagramPresentation = presentation
    }
    func clearDiagramFocus() {
        if focusedDiagram != nil { focusedDiagram = nil }
        diagramPresentation = nil
    }
    func performDiagramAction(_ action: ActionID) {
        guard let block = focusedDiagram, let presentation = diagramPresentation else { return }
        switch action {
        case .diagramPin: togglePin(block)
        case .diagramExpand: presentation.setExpanded(true)
        case .diagramFit: presentation.toggleActualSize()
        case .diagramSource: presentation.toggleSource()
        case .diagramCopy: presentation.copy(block.text)
        default: break
        }
    }
    func zoom(_ delta: Double) {
        guard allowsReaderShortcuts else { return }
        if delta == 0 { resetFont() } else { changeFont(delta) }
    }
    func handleEscape() {
        // AppKit can dismiss a transient popover before passing the very same
        // cancelOperation event down to its owner or the find field editor.
        if let dismissalEvent, dismissalEvent === NSApp?.currentEvent { return }
        if isAnyAppearancePopoverPresented { dismissAppearance() }
        else if showGoToLine { showGoToLine = false }
        else if commandPalette { commandPalette = false }
        else if search { endSearch() }
        else if narrowDrawer { narrowDrawer = false }
        else if isFocusMode { toggleFocusMode() }
        else {
            clearDiagramFocus()
            for state in diagramStates.values where state.selectedNode != nil { state.selectedNode = nil }
        }
    }
    @Published private(set) var zoomNoticeID: UUID?
    func changeFont(_ delta: Double) {
        fontSizeOverride = effectiveFontSize + delta
        zoomNoticeID = UUID()
    }
    func resetFont() {
        fontSizeOverride = 16
        zoomNoticeID = UUID()
    }

    func dismissError() { openError = nil }
    func friendlyError(_ failure: Error, url: URL) -> String {
        "\(url.lastPathComponent) · \(errorReason(failure))"
    }
    private func errorReason(_ failure: Error) -> String {
        let message: String
        let ns = failure as NSError
        switch failure {
        case DocumentError.binary: message = "这是二进制文件，请选择文本文件"
        case DocumentError.notRegularFile: message = "请选择普通文件，无法直接打开文件夹"
        case CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile: message = "文件不存在，可能已移动或删除"
        case CocoaError.fileReadNoPermission: message = "没有读取权限，请检查文件权限"
        default: message = ns.localizedDescription
        }
        return message
    }

    func showToast(_ message: String, icon: String = "checkmark.circle.fill") {
        fade?.cancel()
        toast = ToastNotice(message: message, icon: icon)
        fade = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(2400)) } catch { return }
            self?.toast = nil
        }
    }
    func revealInFinder() {
        if let openURL { NSWorkspace.shared.activateFileViewerSelecting([openURL]) }
    }
    func copyFilePath(to board: NSPasteboard? = .general) {
        guard let path = openURL?.path, let board else { return }
        board.clearContents()
        if board.setString(path, forType: .string) { showToast("已复制文件路径") }
    }
    func openRecent(_ entry: RecentDocument) { open(entry.url) }
    func removeRecent(_ entry: RecentDocument) { recents.remove(entry) }
    func clearRecents() { recents.clear() }
    func openInNewTab(_ url: URL, fragment: String? = nil) {
        coordinator.newTab(from: self).openInPlace(url, fragment: fragment)
    }
    func clickQuickResult(_ url: URL, modifiers: NSEvent.ModifierFlags = NSApp?.currentEvent?.modifierFlags ?? NSEvent.modifierFlags) {
        openQuickResult(url, newTab: modifiers.contains(.command))
    }
    func openQuickResult(_ url: URL, newTab: Bool) {
        if newTab && document == nil && preferences.sameFileBehavior == .reuse,
           let existing = coordinator.existingSession(for: url) {
            commandPalette = false
            existing.activate()
        } else if newTab {
            load(place(for: url), navigation: .visit, newTab: document != nil)
        } else {
            open(url)
        }
    }
    func clearFolderHit() { folderHit = nil }
    func openSearchResult(_ url: URL, line: Int, query: String) {
        if let existing = coordinator.existingSession(for: url),
           existing.pendingURL == nil, let block = existing.document?.blocks.last(where: { $0.line <= line }) {
            existing.activate()
            existing.anchor = block.id
            existing.goToLine(line)
            existing.folderHit = FolderHit(id: block.id, line: line, query: query)
        } else {
            load(RecentDocument(url: url, lastSourceLine: line), navigation: .visit, folderQuery: query)
        }
    }

    @discardableResult func handleDroppedURLs(_ urls: [URL]) -> Bool {
        let supported = urls.filter { $0.isFileURL && !$0.hasDirectoryPath && WorkspaceScanner.supports($0) }
        if supported.count < urls.count {
            showToast("已跳过 \(urls.count - supported.count) 项，仅支持本地 Markdown、文本、日志与 Mermaid 文件",
                      icon: "exclamationmark.triangle")
        }
        guard !supported.isEmpty else { return false }
        coordinator.open(supported, from: self, preserveCurrent: true)
        return true
    }
    func choose(using select: (() -> URL?)? = nil) {
        if let select { if let url = select() { open(url) }; return }
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        guard picker.runModal() == .OK else { return }
        if picker.urls.count == 1, let url = picker.url { open(url) }
        else { coordinator.open(picker.urls, from: self, preserveCurrent: true) }
    }
    func chooseFolder() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = true
        guard picker.runModal() == .OK else { return }
        for url in picker.urls where !coordinator.workspace.add(url) {
            showToast("无法添加 \(url.lastPathComponent)，请选择可读的普通文件夹", icon: "exclamationmark.triangle")
        }
        selectSidebar(.files)
    }
    func viewChanges() {
        if let id = reloadNotice?.changedBlockID { anchor = id }
        reloadNotice = nil
    }
    func beginSearch() { search = true; focusRequest += 1 }
    func endSearch() {
        search = false
        query = ""
        groups = []
        plainHits = PlainMatches()
        matchedIDs = []
        matchRevision = nil
        matchIndex = -1
    }
    var matchCount: String { hitCount == 0 ? "0 项" : "\(matchIndex + 1) / \(hitCount)" }
    func moveMatch(_ step: Int) {
        guard hitCount > 0 else { return }
        matchIndex = (matchIndex + step + hitCount) % hitCount
        if viewMode != .reading, let range = plainMatch {
            let line = sourceLines.line(at: range.location)
            revealSource(line, range: range)
            sourceScrolled(line)
        } else if let plainText, let range = plainMatch {
            let line = plainText.line(at: range.location)
            updatePlainPosition(line)
            plainTarget = PlainTextTarget(line: line, range: range)
        } else if let selection {
            anchor = selection.id
        }
    }
    func refreshSearch(debounce: Bool = true, preserve: Bool = false) async {
        let requested = searchRequest, doc = document, started = revision, edit = editRevision
        if requested.query.isEmpty && groups.isEmpty && matchRevision == nil { return }
        if resultsCurrent { return }
        let prior = selectedHit, index = matchIndex
        matchRevision = nil
        if !preserve || requested.query.isEmpty {
            groups = []
            plainHits = PlainMatches()
            matchIndex = -1
        }
        guard !requested.query.isEmpty else { return }
        if debounce { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        let raw = requested.source ? sourceText : plainText?.text
        let scan = Task.detached(priority: .userInitiated) {
            if let raw {
                let ranges = PlainMatches(requested, text: raw)
                // The whole plain document is one text storage, including matches
                // that straddle the old 12k Core chunk boundary.
                let hits = ranges.count == 0 ? [] : [SearchGroup(id: doc?.blocks.first?.id ?? "", hits: 0..<ranges.count)]
                return (hits, ranges, Set<String>())
            }
            let hits = SearchGroup.find(requested.query, in: doc, options: requested.options)
            return (hits, PlainMatches(), Set(hits.map(\.id)))
        }
        let (found, ranges, ids) = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        guard !Task.isCancelled, revision == started, edit == editRevision, searchRequest == requested else { return }
        plainHits = ranges
        matchedIDs = ids
        groups = found
        matchRevision = started
        matchedRequest = requested
        if preserve {
            if let prior, let group = found.first(where: { $0.id == prior.id }) {
                matchIndex = min(group.hits.lowerBound + prior.occurrence, group.hits.upperBound - 1)
            } else { matchIndex = min(max(0, index), hitCount - 1) }
        } else { moveMatch(1) }
    }
    enum LinkDisposition: Equatable { case handled, external, rejected }
    func follow(_ url: URL) -> LinkDisposition {
        guard url.isFileURL else {
            guard ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return .rejected }
            if preferences.linkBehavior == .confirm {
                let alert = NSAlert()
                alert.messageText = "在默认浏览器中打开链接？"
                alert.informativeText = url.absoluteString
                alert.addButton(withTitle: "打开")
                alert.addButton(withTitle: "取消")
                if alert.runModal() != .alertFirstButtonReturn { return .rejected }
            }
            return .external
        }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: true)
        let fragment = components?.percentEncodedFragment
        components?.fragment = nil
        guard let file = components?.url else { return .rejected }
        if file.standardizedFileURL == openURL?.standardizedFileURL, let fragment {
            guard let id = document?.headingID(forFragment: fragment) else { return .rejected }
            navigate(id)
        } else { open(file, fragment: fragment) }
        return .handled
    }

    private enum Navigation { case back, forward, visit, replace }
    func back() { travel(history.last, direction: .back) }
    func forward() { travel(forwardHistory.last, direction: .forward) }

    private func travel(_ target: RecentDocument?, direction: Navigation) {
        guard let target, !busy else { return }
        if target.url == openURL, let doc = document {
            record(direction)
            objectWillChange.send()
            restore(target, in: doc)
        } else {
            load(target, navigation: direction)
        }
    }

    private func record(_ navigation: Navigation) {
        guard let currentPlace else { return }
        switch navigation {
        case .back: _ = history.popLast(); forwardHistory.append(currentPlace)
        case .forward: _ = forwardHistory.popLast(); history.append(currentPlace)
        case .visit:
            history.append(currentPlace)
            forwardHistory.removeAll()
        case .replace: break
        }
    }

    func open(_ url: URL, remember: Bool = true, preserve: Bool = false, fragment: String? = nil,
              restoreAnchor: String? = nil) {
        awaitingStartup = false
        if remember && !preserve, preferences.sameFileBehavior == .reuse,
           let pendingURL, canonicalDocument?.url == canonicalDocumentURL(url),
           canonicalDocumentURL(pendingURL) != canonicalDocument?.url {
            // Re-selecting A while B loads must cancel the pending replacement.
            job?.cancel()
            self.pendingURL = nil
            busy = false
        }
        if remember && !preserve, let existing = coordinator.existingSession(for: url) {
            dismissError()
            if preferences.sameFileBehavior == .newTab {
                if commandPalette { load(place(for: url), navigation: .visit, fragment: fragment, newTab: true) }
                else { openInNewTab(url, fragment: fragment) }
                return
            }
            existing.activate()
            if let fragment, let id = existing.document?.headingID(forFragment: fragment) {
                existing.navigate(id)
            }
            commandPalette = false
            return
        }
        let target = restoreAnchor.map { RecentDocument(url: url, lastAnchorID: $0) }
            ?? place(for: url)
        load(target, navigation: remember ? .visit : .replace, preserve: preserve, fragment: fragment)
    }

    func openInPlace(_ url: URL, restore: RecentDocument? = nil, fragment: String? = nil) {
        load(restore ?? place(for: url), navigation: .visit, fragment: fragment)
    }

    private func place(for url: URL) -> RecentDocument {
        let saved = recents.entry(for: url)
        return RecentDocument(url: url, lastAnchorID: saved?.lastAnchorID, lastHeadingTitle: saved?.lastHeadingTitle,
                              lastSourceLine: saved?.lastSourceLine, lastHeadingPath: saved?.lastHeadingPath,
                              viewportOffset: saved?.viewportOffset)
    }

    private func restoredID(_ target: RecentDocument, in doc: ReadingDocument) -> String? {
        if let id = target.lastAnchorID, position.contains(id) { return id }
        let line = max(1, target.lastSourceLine ?? 1)
        if target.lastAnchorID != nil && doc.kind != .plain {
            showToast("原阅读位置已变化，已定位到附近内容", icon: "text.magnifyingglass")
        }
        if let heading = target.lastHeadingTitle, !heading.isEmpty {
            let candidates = doc.headings.filter { $0.text == heading }
            let samePath = candidates.filter { position.headingPath(for: $0.id) == target.lastHeadingPath }
            if let match = (samePath.isEmpty ? candidates : samePath).min(by: {
                abs($0.line - line) < abs($1.line - line)
            }), let start = position.index(of: match.id) {
                return doc.blocks[start...].prefix { $0.id == match.id || $0.kind != .heading }
                    .min { abs($0.line - line) < abs($1.line - line) }?.id
            }
        }
        return doc.restoreAnchor(nil, line: line)
    }

    private func restore(_ target: RecentDocument, in doc: ReadingDocument) {
        anchor = restoredID(target, in: doc)
        if let anchor, anchor == target.lastAnchorID, let y = target.viewportOffset {
            viewport.restore(anchor, y: y)
        }
    }

    private func load(_ target: RecentDocument, navigation: Navigation, preserve: Bool = false,
                      fragment: String? = nil, external: Bool = false, folderQuery: String? = nil,
                      newTab: Bool = false, discard: Bool = false, returnTo: ViewMode? = nil) {
        if external && (isDirty || isComposing) {
            markConflict()
            return
        }
        if !newTab && !discard && (isDirty || isComposing) {
            confirmChanges { [weak self] proceed in
                guard proceed, let self else { return }
                let place = preserve ? self.currentPlace ?? target : target
                self.load(place, navigation: navigation, preserve: preserve, fragment: fragment,
                          folderQuery: folderQuery, discard: true)
            }
            return
        }
        let startedEdit = editRevision
        let url = target.url.standardizedFileURL
        awaitingStartup = false
        busy = true
        pendingURL = url
        dismissError()
        job?.cancel()
        let token = UUID()
        generation = token
        job = Task { [weak self] in
            let parsed = await Self.loader.load(url)
            guard let self, !Task.isCancelled, generation == token else { return }
            defer {
                if generation == token {
                    busy = false
                    pendingURL = nil
                }
            }
            if !newTab && (startedEdit != editRevision || isComposing) {
                if external { markConflict() }
                else { showToast("编辑内容已变化，已保留当前草稿", icon: "pencil") }
                return
            }
            switch parsed {
            case .failure(let failure):
                openError = OpenErrorNotice(fileName: url.lastPathComponent,
                    reason: errorReason(failure),
                    chooseAgain: { [weak self] in self?.choose() })
            case .success(let loaded):
                // A failed Quick Open must not leave an empty tab or discard the query.
                let reader = newTab ? coordinator.newTab(from: self) : self
                reader.commit(loaded, target: target, navigation: navigation, preserve: preserve,
                              fragment: fragment, external: external, folderQuery: folderQuery)
                if let returnTo { reader.setViewMode(returnTo) }
                if commandPalette && !preserve { commandPalette = false }
                await reader.refreshSearch(debounce: false, preserve: preserve)
            }
        }
    }

    private func commit(_ loaded: LoadedDocument, target: RecentDocument, navigation: Navigation,
                        preserve: Bool, fragment: String?, external: Bool, folderQuery: String?) {
        let url = target.url.standardizedFileURL
        let doc = loaded.document
        loadedStamp = loaded.stamp
        let previous = currentPlace
        let changed = openURL != url
        let hadDocument = document != nil
        if external, let original = document {
            if sourceText.utf8.elementsEqual(loaded.text.utf8), sourceMetadata == loaded.metadata { return }
            let index = zip(original.blocks, doc.blocks).prefix { $0 == $1 }.count
            reloadNotice = ReloadNotice(changedBlockID: doc.blocks.isEmpty ? nil : doc.blocks[min(index, doc.blocks.count - 1)].id)
        } else { reloadNotice = nil }
        previewTask?.cancel()
        previewPending = false
        pendingSourceLine = nil
        editRevision = UUID()
        sourceID = UUID()
        let identity = coordinator.canonicalDocument(for: url)
        if changed || !external || identity !== canonicalDocument { releaseEditor() }
        isDirty = false
        externalConflict = false
        pendingConflictPresentation = false
        sourceMetadata = loaded.metadata
        sourceText = loaded.text
        savedText = loaded.text
        sourceLines = loaded.lines ?? SourceLineIndex(loaded.text)
        caretLine = 1
        caretColumn = 1
        sourceTarget = nil
        if changed {
            savePosition()
            viewMode = .reading
            sourceTop = 1
            sourceAnchor = nil
            syncOverride = nil
            record(navigation)
        }
        if changed || diagrams != loaded.index.diagrams { DiagramWindowController.closeAll(for: self) }
        clearDiagramFocus()
        diagrams = loaded.index.diagrams
        if changed && hadDocument {
            endSearch()
            pin(nil)
            diagramStates.removeAll()
            resetDocumentAppearance()
            toast = nil
        } else if !changed {
            rebindDiagrams()
        }
        showGoToLine = false
        savePlainPosition?.cancel()
        plainText = loaded.plainText
        plainTarget = nil
        plainLine = 1
        document = doc
        openURL = url
        canonicalDocument = identity
        window?.representedURL = url
        stats = loaded.stats
        revision = UUID()
        position.index(loaded.index)
        folderHit = nil
        if let folderQuery, let line = target.lastSourceLine,
           let block = doc.blocks.last(where: { $0.line <= line }) {
            anchor = block.id
            folderHit = FolderHit(id: block.id, line: line, query: folderQuery)
        } else {
            let place = preserve ? previous ?? target : target
            if let fragment, let id = doc.headingID(forFragment: fragment) { anchor = id }
            else { restore(place, in: doc) }
        }
        if let plainText {
            let line = (preserve ? previous : target)?.lastSourceLine ?? sourceLine ?? 1
            let targetLine = max(1, min(line, plainText.lineStarts.count))
            updatePlainPosition(targetLine)
            plainTarget = PlainTextTarget(line: targetLine)
        }
        if viewMode != .reading { revealSource(previous?.lastSourceLine ?? previewLine ?? 1) }
        if !preserve && navigation != .replace {
            recents.add(url, anchor: anchor, heading: position.activeHeadingTitle, line: sourceLine,
                               path: position.headingPath, offset: viewport.offset(anchor))
            defaults.removeObject(forKey: "pareo.closedLastDocument")
        } else if preserve && !external {
            showToast("已重新读取", icon: "arrow.triangle.2.circlepath")
        }
    }

    private func rebindDiagrams() {
        if let pinned {
            let same = diagrams.filter { $0.text == pinned.text }
            let rebound = diagrams.first { $0.id == pinned.id } ?? (same.count == 1 ? same.first : nil)
            if let rebound, rebound.id != pinned.id,
               let state = diagramStates.removeValue(forKey: pinned.id) {
                diagramStates[rebound.id] = state
            }
            pin(rebound)
        }
        let valid = Set(diagrams.map(\.id))
        diagramStates = diagramStates.filter { valid.contains($0.key) }
        if let focusedDiagram, !valid.contains(focusedDiagram.id) { clearDiagramFocus() }
    }

    func reloadDiscardingChanges(returnTo mode: ViewMode) {
        guard let openURL else { return }
        load(.init(url: openURL), navigation: .replace, preserve: true, discard: true, returnTo: mode)
    }

    func reload(external: Bool = false) {
        if let openURL { load(.init(url: openURL), navigation: .replace, preserve: true, external: external) }
    }
    func watch(_ url: URL) async {
        let watch = FileWatch(url)
        var pending: Task<Void, Never>?
        var candidate: FileStamp?
        defer { pending?.cancel(); watch.stop() }
        watch.events.continuation.yield(()) // A save may have raced the initial read.
        for await _ in watch.events.stream {
            let observed = FileStamp(watch.url)
            watch.attach(observed)
            guard url == openURL else { return }
            if observed != loadedStamp && (isDirty || isComposing) {
                pending?.cancel()
                if !externalConflict { markConflict() }
                continue
            }
            if observed == nil && loadedStamp != nil {
                showToast("原文件已移动或删除，正在显示上次读取的内容", icon: "exclamationmark.triangle")
            }
            guard observed != candidate else { continue }
            pending?.cancel()
            candidate = observed
            guard observed != nil, observed != loadedStamp else { continue }
            pending = Task {
                defer { if !Task.isCancelled { candidate = nil } }
                for delay in [100, 200, 400] {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    if busy { await job?.value }
                    guard !busy, !Task.isCancelled, url == openURL else { return }
                    let stamp = FileStamp(watch.url)
                    watch.attach(stamp)
                    guard stamp != nil, stamp != loadedStamp else { return }
                    if isDirty || isComposing {
                        if !externalConflict { markConflict() }
                        return
                    }
                    reload(external: true)
                    await job?.value
                    if stamp == loadedStamp { return }
                }
            }
        }
    }
}
#endif
