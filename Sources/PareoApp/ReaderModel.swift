#if os(macOS)
import AppKit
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

    private static func isHan(_ scalar: Unicode.Scalar) -> Bool {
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

struct WorkspaceFile: Identifiable, Hashable, Sendable {
    let url: URL
    let relativePath: String
    var id: URL { url }
    var icon: String {
        switch Reader.kind(for: url) {
        case .markdown: "doc.richtext"
        case .plain: "doc.plaintext"
        case .diagram: "point.3.connected.trianglepath.dotted"
        }
    }
}

enum WorkspaceScanner {
    static let extensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mmd", "mermaid", "txt", "log"]

    // Enumerate siblings before children so subdirectories can't crowd them out.
    @concurrent static func scan(_ directory: URL) async -> [WorkspaceFile] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var folders = [directory]
        var files: [WorkspaceFile] = []
        var index = 0
        while index < folders.count && files.count < 200 {
            let folder = folders[index]
            index += 1
            guard let entries = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants]) else { continue }
            while let url = entries.nextObject() as? URL {
                if Task.isCancelled { return [] }
                let name = url.lastPathComponent
                guard !name.hasPrefix("."), name != "node_modules",
                      let info = try? url.resourceValues(forKeys: keys), info.isSymbolicLink != true else { continue }
                if info.isDirectory == true {
                    if index == 1 { folders.append(url) }
                } else if info.isRegularFile == true && extensions.contains(url.pathExtension.lowercased()) {
                    // DirectoryEnumerator can canonicalize /var or a symlink. Keep
                    // the same URL spelling as the open document for history.
                    let relative = index == 1 ? name : folder.lastPathComponent + "/" + name
                    files.append(.init(url: directory.appendingPathComponent(relative, isDirectory: false),
                                       relativePath: relative))
                    if files.count == 200 { break }
                }
            }
        }
        return files.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }
}

struct RecentDocument: Codable, Hashable, Identifiable, Sendable {
    let url: URL
    var id: URL { url }
}

@MainActor struct RecentDocumentsStore {
    let defaults: UserDefaults
    private let key = "pareo.recents"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    var documents: [RecentDocument] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([RecentDocument].self, from: data)) ?? []
    }
    private func save(_ items: [RecentDocument]) {
        if let data = try? JSONEncoder().encode(Array(items.prefix(12))) { defaults.set(data, forKey: key) }
    }
    func add(_ url: URL) {
        let entry = RecentDocument(url: url.standardizedFileURL)
        let old = documents
        if old.first != entry { save([entry] + old.filter { $0 != entry }) }
    }
    func remove(_ entry: RecentDocument) { save(documents.filter { $0 != entry }) }
    func clear() { defaults.removeObject(forKey: key) }
}

struct ToastNotice: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let icon: String
}

enum SidebarTab: String, CaseIterable { case outline = "大纲", files = "文件" }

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
    }
    var locations: [String: Location] = [:]
    var diagrams: [Block] = []

    init(_ document: ReadingDocument) {
        locations.reserveCapacity(document.blocks.count)
        var heading: String?, title = ""
        for (offset, block) in document.blocks.enumerated() {
            if block.kind == .heading { heading = block.id; title = block.text }
            if block.kind == .diagram { diagrams.append(block) }
            locations[block.id] = Location(offset: offset, heading: heading, title: title)
        }
    }
}

@MainActor final class ReadingPosition: ObservableObject {
    @Published var anchor: String? { didSet { update() } }
    @Published private(set) var progress: Double = 0
    @Published private(set) var activeHeadingTitle = ""
    private var locations: [String: DocumentIndex.Location] = [:]
    private var current: DocumentIndex.Location? { anchor.flatMap { locations[$0] } }
    var active: String? { current?.heading }
    var offset: Int? { current?.offset }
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

    init(_ url: URL) async throws {
        stamp = FileStamp(url)
        let doc = try Reader.read(url)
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
    func load(_ url: URL) async -> Result<LoadedDocument, Error> {
        while active >= 2 {
            if Task.isCancelled { return .failure(CancellationError()) }
            try? await Task.sleep(for:.milliseconds(10))
        }
        if Task.isCancelled { return .failure(CancellationError()) }
        active += 1
        defer { active -= 1 }
        do { return .success(try await LoadedDocument(url)) }
        catch { return .failure(error) }
    }
}
private struct FileStamp: Equatable {
    let modified: Date
    let size, inode: UInt64
    init?(_ url: URL) {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
              let date = a[.modificationDate] as? Date, let length = a[.size] as? NSNumber,
              let number = a[.systemFileNumber] as? NSNumber else { return nil }
        modified = date; size = length.uint64Value; inode = number.uint64Value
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

// Store one range per matching block, even when a long document contains
// millions of occurrences of the same character.
struct SearchGroup: Sendable {
    let id: String
    let hits: Range<Int>

    static func occurrences(_ query: String, in value: String) -> Int {
        let text = value as NSString
        var count = 0, start = 0
        while start < text.length {
            let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                   range: NSRange(location: start, length: text.length - start), locale: .current)
            guard range.location != NSNotFound, range.length > 0 else { break }
            count += 1
            start = NSMaxRange(range)
        }
        return count
    }

    static func find(_ query: String, in document: ReadingDocument?) -> [SearchGroup] {
        guard let document, !query.isEmpty else { return [] }
        var results: [SearchGroup] = []
        var total = 0
        for block in document.blocks {
            if Task.isCancelled { return [] }
            let count: Int
            if block.kind == .table {
                count = block.rows.joined().reduce(0) { $0 + occurrences(query, in: $1.map(\.text).joined()) }
            } else {
                count = occurrences(query, in: block.text)
            }
            if count > 0 {
                results.append(SearchGroup(id: block.id, hits: total..<(total + count)))
                total += count
            }
        }
        return results
    }
}

@MainActor final class ReaderModel: ObservableObject {
    @Published var document: ReadingDocument?
    @Published var error: String?
    @Published var busy = false
    let position = ReadingPosition()
    var anchor: String? {
        get { position.anchor }
        set { position.anchor = newValue }
    }
    @Published var openURL: URL?
    @Published var query = ""
    @Published private(set) var revision = UUID()
    // Persist the desktop app's sidebar or an explicitly supplied suite.
    // An embedded reader must not inherit or change its command-line host's window preferences.
    private let sidebarDefaults: UserDefaults?
    @Published var showOutline = true { didSet { sidebarDefaults?.set(showOutline, forKey: "pareo.outline") } }
    @Published var search = false
    @Published private(set) var focusRequest = 0
    @Published private var groups: [SearchGroup] = []
    var matches: [String] { groups.map(\.id) }
    var hitCount: Int { groups.last?.hits.upperBound ?? 0 }
    var hasNoMatches: Bool {
        !query.isEmpty && matchRevision == revision && matchedQuery == query && hitCount == 0
    }
    var selection: (id: String, occurrence: Int)? {
        guard let group = groups.first(where: { $0.hits.contains(matchIndex) }) else { return nil }
        return (group.id, matchIndex - group.hits.lowerBound)
    }
    @Published private(set) var pinned: Block?
    private var matchRevision: UUID?
    private var matchedQuery = ""
    @Published private var matchIndex = -1
    private var job: Task<Void, Never>?
    private var generation = UUID()

    private let loader = DocumentLoader()
    private var loadedStamp: FileStamp?

    let defaults: UserDefaults
    let cache: DiagramCache
    private let recents: RecentDocumentsStore
    private var scan: Task<Void, Never>?
    private var fade: Task<Void, Never>?
    private typealias Place = (url: URL, anchor: String?)
    private var history: [Place] = []
    private var forwardHistory: [Place] = []
    var canGoBack: Bool { !history.isEmpty }
    var canGoForward: Bool { !forwardHistory.isEmpty }
    private(set) var diagramStates: [String: DiagramSharedState] = [:]
    private(set) var diagrams: [Block] = []
    var pinnedBlockID: String? { pinned?.id }
    @Published private(set) var stats = DocumentStats()
    @Published private(set) var siblingFiles: [WorkspaceFile] = []
    @Published private(set) var recentDocuments: [RecentDocument]
    @Published var sidebarTab = SidebarTab.outline
    @Published var outlineFilter = ""
    @Published var fileFilter = ""
    @Published var commandPalette = false
    @Published private(set) var toast: ToastNotice?
    private var narrow = false
    @Published private(set) var drawerRequest = 0
    private(set) var requestToggle = false

    init(defaults: UserDefaults = .standard, cache: DiagramCache = .shared) {
        self.defaults = defaults
        self.cache = cache
        recents = RecentDocumentsStore(defaults: defaults)
        recentDocuments = recents.documents
        sidebarDefaults = defaults !== UserDefaults.standard || Bundle.main.bundleURL.pathExtension == "app" ? defaults : nil
        showOutline = sidebarDefaults?.object(forKey: "pareo.outline") as? Bool ?? true
    }

    deinit { scan?.cancel(); fade?.cancel(); job?.cancel() }

    var subtitle: String {
        guard let url = openURL else { return "" }
        return (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    func setNarrow(_ value: Bool) { narrow = value }
    func toggleOutline() {
        if narrow { requestToggle = true; drawerRequest += 1 }
        else { showOutline.toggle() }
    }
    func selectSidebar(_ tab: SidebarTab) {
        sidebarTab = tab
        if narrow { requestToggle = false; drawerRequest += 1 }
        else { showOutline = true }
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
    func navigate(_ id: String) { if position.contains(id) { anchor = id } }

    func handleEscape() {
        if commandPalette { commandPalette = false }
        else if search { endSearch() }
        else {
            for state in diagramStates.values where state.selectedNode != nil { state.selectedNode = nil }
        }
    }
    var fontSize: Double { defaults.object(forKey: "pareo.font") as? Double ?? 16 }
    func changeFont(_ delta: Double) {
        defaults.set(min(26, max(12, fontSize + delta)), forKey: "pareo.font")
    }
    func resetFont() { defaults.set(16.0, forKey: "pareo.font") }

    func dismissError() { error = nil }
    func friendlyError(_ failure: Error, url: URL) -> String {
        let message: String
        let ns = failure as NSError
        switch failure {
        case DocumentError.binary: message = "这是二进制文件，请选择文本文件"
        case DocumentError.notRegularFile: message = "请选择普通文件，无法直接打开文件夹"
        case CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile: message = "文件不存在，可能已移动或删除"
        case CocoaError.fileReadNoPermission: message = "没有读取权限，请检查文件权限"
        default: message = ns.localizedDescription
        }
        return "\(url.lastPathComponent) · \(message)"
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
    func removeRecent(_ entry: RecentDocument) {
        recents.remove(entry)
        recentDocuments = recents.documents
    }
    func clearRecents() {
        recents.clear()
        recentDocuments = []
    }
    @discardableResult func handleDroppedURLs(_ urls: [URL]) -> Bool {
        guard let url = urls.first(where: { $0.isFileURL }) else { return false }
        open(url)
        return true
    }
    func choose(using select: (() -> URL?)? = nil) {
        if let select { if let url=select() { open(url) };return }
        let picker = NSOpenPanel(); picker.allowsMultipleSelection = false; picker.canChooseDirectories = false
        if picker.runModal() == .OK, let url = picker.url { open(url) }
    }
    func beginSearch() { search = true; focusRequest += 1 }
    func endSearch() { search = false; query = ""; groups = []; matchRevision = nil; matchIndex = -1 }
    var matchCount: String { hitCount == 0 ? "0 项" : "\(matchIndex + 1) / \(hitCount)" }
    func moveMatch(_ step: Int) {
        guard matchRevision == revision, matchedQuery == query, hitCount > 0 else { return }
        matchIndex = (matchIndex + step + hitCount) % hitCount
        if let selection { anchor = selection.id }
    }
    func refreshSearch(debounce: Bool = true, preserve: Bool = false) async {
        let requested = query, doc = document, started = revision
        if requested.isEmpty && groups.isEmpty && matchRevision == nil { return }
        if matchRevision == started, matchedQuery == requested { return }
        let prior = selection, index = matchIndex
        matchRevision = nil
        if !preserve || requested.isEmpty { groups = []; matchIndex = -1 }
        guard !requested.isEmpty else { return }
        if debounce { try? await Task.sleep(for: .milliseconds(120)) }
        guard !Task.isCancelled else { return }
        let scan = Task.detached(priority: .userInitiated) { SearchGroup.find(requested, in: doc) }
        let found = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        guard !Task.isCancelled, revision == started, query == requested else { return }
        groups = found; matchRevision = started; matchedQuery = requested
        if preserve {
            if let prior, let group = found.first(where: { $0.id == prior.id }) {
                matchIndex = min(group.hits.lowerBound + prior.occurrence, group.hits.upperBound - 1)
            } else { matchIndex = min(max(0, index), hitCount - 1) }
        } else { moveMatch(1) }
    }
    enum LinkDisposition: Equatable { case handled, external, rejected }
    func follow(_ url: URL) -> LinkDisposition {
        guard url.isFileURL else { return ["https","http"].contains(url.scheme?.lowercased() ?? "") ? .external : .rejected }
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
    func back() {
        guard let target = history.last else { return }
        load(target, navigation: .back)
    }
    func forward() {
        guard let target = forwardHistory.last else { return }
        load(target, navigation: .forward)
    }
    func open(_ url: URL, remember: Bool = true, preserve: Bool = false, fragment: String? = nil,
              restoreAnchor: String? = nil) {
        load((url, restoreAnchor), navigation: remember ? .visit : .replace, preserve: preserve, fragment: fragment)
    }

    private func load(_ target: Place, navigation: Navigation, preserve: Bool = false,
                      fragment: String? = nil, external: Bool = true) {
        let url = target.url.standardizedFileURL
        let previous = openURL.map { ($0, anchor) }
        busy = true
        error = nil
        job?.cancel()
        let token = UUID()
        generation = token
        job = Task { [weak self, loader] in
            let parsed = await loader.load(url)
            guard let self, !Task.isCancelled, generation == token else { return }
            defer { if generation == token { busy = false } }
            switch parsed {
            case .failure(let failure): error = friendlyError(failure, url: url)
            case .success(let loaded):
                let doc = loaded.document
                let old = anchor, line = position.offset.flatMap { document?.blocks[$0].line }
                if let previous {
                    switch navigation {
                    case .back: history.removeLast(); forwardHistory.append(previous)
                    case .forward: forwardHistory.removeLast(); history.append(previous)
                    case .visit where previous.0.standardizedFileURL != url: history.append(previous); forwardHistory.removeAll()
                    default: break
                    }
                }
                diagrams = loaded.index.diagrams
                let changed = openURL?.standardizedFileURL != url
                if changed && previous != nil {
                    if search || !query.isEmpty { endSearch() }
                    if pinned != nil { pin(nil) }
                    diagramStates.removeAll()
                    if !outlineFilter.isEmpty { outlineFilter = "" }
                    if !fileFilter.isEmpty { fileFilter = "" }
                    if toast != nil { toast = nil }
                } else if !changed {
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
                }
                loadedStamp = loaded.stamp
                document = doc
                openURL = url
                stats = loaded.stats
                revision = UUID()
                position.index(loaded.index)
                anchor = fragment.flatMap { doc.headingID(forFragment: $0) }
                    ?? target.anchor.flatMap { position.contains($0) ? $0 : nil }
                    ?? (preserve ? doc.restoreAnchor(old, line: line) : doc.blocks.first?.id)
                if !preserve && navigation != .replace {
                    recents.add(url)
                    recentDocuments = recents.documents
                } else if preserve && !changed {
                    showToast(external ? "文件已更新" : "已重新读取", icon: "arrow.triangle.2.circlepath")
                }
                scan?.cancel()
                if previous?.0.deletingLastPathComponent() != url.deletingLastPathComponent() { siblingFiles = [] }
                scan = Task { [weak self] in
                    let files = await WorkspaceScanner.scan(url.deletingLastPathComponent())
                    if !Task.isCancelled && self?.openURL == url && self?.siblingFiles != files {
                        self?.siblingFiles = files
                    }
                }
                await refreshSearch(debounce: false, preserve: preserve)
            }
        }
    }
    func reload(external: Bool = false) {
        if let url = openURL { load((url, nil), navigation: .replace, preserve: true, external: external) }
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
            if observed == nil { loadedStamp = nil }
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
                    reload(external: true)
                    await job?.value
                    if stamp == loadedStamp { return }
                }
            }
        }
    }
}
#endif
