#if os(macOS)
import AppKit
import Combine
import PareoCore

// Keep the original display path, including the user's symlink, separate from identity.
func canonicalDocumentURL(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath()
}

struct RecentDocument: Identifiable, Codable, Hashable, Sendable {
    let url: URL
    let lastOpenedAt: Date
    var lastAnchorID: String?
    var lastHeadingTitle: String?
    var lastSourceLine: Int?
    var id: URL { url }
    var lastHeadingPath: [String]?
    var viewportOffset: CGFloat?
    var parentDisplayPath: String { (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath }

    init(url: URL, lastOpenedAt: Date = .now, lastAnchorID: String? = nil, lastHeadingTitle: String? = nil,
         lastSourceLine: Int? = nil, lastHeadingPath: [String]? = nil, viewportOffset: CGFloat? = nil) {
        self.url = url.standardizedFileURL
        self.lastOpenedAt = lastOpenedAt
        self.lastAnchorID = lastAnchorID
        self.lastHeadingTitle = lastHeadingTitle
        self.lastSourceLine = lastSourceLine
        self.lastHeadingPath = lastHeadingPath
        self.viewportOffset = viewportOffset
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(url: try c.decode(URL.self, forKey: .url),
                  lastOpenedAt: try c.decodeIfPresent(Date.self, forKey: .lastOpenedAt) ?? .distantPast,
                  lastAnchorID: try c.decodeIfPresent(String.self, forKey: .lastAnchorID),
                  lastHeadingTitle: try c.decodeIfPresent(String.self, forKey: .lastHeadingTitle),
                  lastSourceLine: try c.decodeIfPresent(Int.self, forKey: .lastSourceLine),
                  lastHeadingPath: try c.decodeIfPresent([String].self, forKey: .lastHeadingPath),
                  viewportOffset: try c.decodeIfPresent(CGFloat.self, forKey: .viewportOffset))
    }

    enum Group: String, CaseIterable {
        case today = "今天", yesterday = "昨天", earlier = "更早"
    }

    var group: Group {
        if Calendar.current.isDateInToday(lastOpenedAt) { return .today }
        if Calendar.current.isDateInYesterday(lastOpenedAt) { return .yesterday }
        return .earlier
    }

    var relativeTime: String {
        if lastOpenedAt == .distantPast { return Group.earlier.rawValue }
        if group == .yesterday { return Group.yesterday.rawValue }
        let minutes = Int(-lastOpenedAt.timeIntervalSinceNow / 60)
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes) 分钟前" }
        if minutes < 1440 { return "\(minutes / 60) 小时前" }
        return "\(minutes / 1440) 天前"
    }
}

@MainActor final class RecentDocumentsStore: ObservableObject {
    private let key = "pareo.recents"
    private let defaults: UserDefaults
    @Published private(set) var documents: [RecentDocument]
    @Published private(set) var missingURLs = Set<URL>()
    private var refreshID = UUID()
    var limit: Int {
        didSet {
            if documents.count > limit { save(Array(documents.prefix(max(0, limit)))) }
        }
    }

    init(defaults: UserDefaults = .standard, limit: Int = 100) {
        self.defaults = defaults
        self.limit = limit
        let data = defaults.data(forKey: key) ?? Data()
        let saved = (try? JSONDecoder().decode([RecentDocument].self, from: data)) ?? []
        var seen = Set<URL>()
        let unique = saved.filter { $0.url.isFileURL && seen.insert(canonicalDocumentURL($0.url)).inserted }
        documents = Array(unique.prefix(max(0, limit)))
        if documents.count != saved.count { save(documents) }
    }

    // A view reads one immutable snapshot. Do not touch the file system while drawing rows.
    func refreshMissing() async {
        let token = UUID()
        refreshID = token
        let urls = documents.map(\.url)
        let missing = await Self.missingFiles(urls)
        guard refreshID == token, !Task.isCancelled, missingURLs != missing else { return }
        missingURLs = missing
    }

    @concurrent private static func missingFiles(_ urls: [URL]) async -> Set<URL> {
        var missing = Set<URL>()
        for url in urls {
            if Task.isCancelled { break }
            if !FileManager.default.fileExists(atPath: url.path) { missing.insert(url) }
        }
        return missing
    }

    func entry(for url: URL) -> RecentDocument? {
        let path = url.standardizedFileURL
        if let exact = documents.first(where: { $0.url == path }) { return exact }
        let target = canonicalDocumentURL(url)
        return documents.first { canonicalDocumentURL($0.url) == target }
    }

    private func save(_ entries: [RecentDocument]) {
        if documents.map(\.url) != entries.map(\.url) {
            refreshID = UUID()
            if !missingURLs.isEmpty { missingURLs.formIntersection(entries.map(\.url)) }
        }
        documents = entries
        if entries.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
        }
    }

    // Injected suites are private sessions (including tests). Do not leak their paths to the OS.
    private var systemRecents: NSDocumentController? {
        defaults === UserDefaults.standard && Bundle.main.bundleURL.pathExtension == "app" ? .shared : nil
    }

    func add(_ url: URL, anchor: String? = nil, heading: String? = nil, line: Int? = nil,
             path: [String]? = nil, offset: CGFloat? = nil) {
        guard url.isFileURL, limit > 0 else { return }
        let previous = entry(for: url)
        let item = RecentDocument(url: url, lastAnchorID: anchor ?? previous?.lastAnchorID,
                                  lastHeadingTitle: heading ?? previous?.lastHeadingTitle,
                                  lastSourceLine: line ?? previous?.lastSourceLine,
                                  lastHeadingPath: path ?? previous?.lastHeadingPath,
                                  viewportOffset: offset ?? previous?.viewportOffset)
        if missingURLs.contains(item.url) { missingURLs.remove(item.url) }
        save([item] + documents.filter { $0.url != previous?.url }.prefix(limit - 1))
        systemRecents?.noteNewRecentDocumentURL(item.url)
    }

    func updatePosition(_ url: URL, anchor: String?, heading: String?, line: Int? = nil,
                        path: [String]? = nil, offset: CGFloat? = nil) {
        guard let old = entry(for: url), let index = documents.firstIndex(of: old) else { return }
        var updated = documents
        updated[index].lastAnchorID = anchor
        updated[index].lastHeadingTitle = heading
        updated[index].lastSourceLine = line
        updated[index].lastHeadingPath = path
        updated[index].viewportOffset = offset
        if old != updated[index] { save(updated) }
    }

    func remove(_ entry: RecentDocument) {
        save(documents.filter { $0.url != entry.url })
        syncSystemList()
    }

    func relocate(_ item: RecentDocument, to url: URL) {
        guard url.isFileURL, let entry = documents.first(where: { $0.url == item.url }) else { return }
        let replacement = RecentDocument(url: url, lastOpenedAt: entry.lastOpenedAt, lastAnchorID: entry.lastAnchorID,
                                         lastHeadingTitle: entry.lastHeadingTitle, lastSourceLine: entry.lastSourceLine,
                                         lastHeadingPath: entry.lastHeadingPath, viewportOffset: entry.viewportOffset)
        if missingURLs.contains(replacement.url) { missingURLs.remove(replacement.url) }
        let duplicate = self.entry(for: url)
        save(documents.compactMap {
            if $0.url == entry.url { return replacement }
            return $0.url == duplicate?.url ? nil : $0
        })
        syncSystemList()
    }

    func clear() {
        save([])
        systemRecents?.clearRecentDocuments(nil)
    }

    private func syncSystemList() {
        guard let controller = systemRecents else { return }
        controller.clearRecentDocuments(nil)
        for item in documents.reversed() where !missingURLs.contains(item.url) {
            controller.noteNewRecentDocumentURL(item.url)
        }
    }
}

@MainActor final class ClosedTabsStore: ObservableObject {
    @Published private var stack: [RecentDocument] = []
    var isEmpty: Bool { stack.isEmpty }
    func push(_ url: URL, anchor: String? = nil, heading: String? = nil, line: Int? = nil) {
        stack.append(.init(url: url, lastAnchorID: anchor, lastHeadingTitle: heading, lastSourceLine: line))
    }
    func pop() -> RecentDocument? { stack.popLast() }
}

struct WorkspaceFile: Identifiable, Hashable, Sendable {
    let url: URL
    let relativePath: String
    var isDirectory = false
    var modified = Date.distantPast
    var id: URL { url }
    var icon: String {
        if isDirectory { return "folder" }
        switch Reader.kind(for: url) {
        case .markdown: return "doc.richtext"
        case .plain: return "doc.plaintext"
        case .diagram: return "point.3.connected.trianglepath.dotted"
        }
    }
}

@MainActor final class WorkspaceFolderStore: ObservableObject {
    @Published private(set) var roots: [URL] = []

    @discardableResult func add(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let resolved = canonicalDocumentURL(url)
        guard resolved.path != "/", !resolved.lastPathComponent.hasPrefix("."), resolved.lastPathComponent != "node_modules",
              let attributes = try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isVolumeKey, .isReadableKey, .isHiddenKey]),
              attributes.isDirectory == true, attributes.isVolume != true, attributes.isReadable != false,
              attributes.isHidden != true else { return false }
        if !roots.contains(resolved) { roots.append(resolved) }
        return true
    }

    func remove(_ url: URL) {
        let target = canonicalDocumentURL(url)
        roots.removeAll { $0 == target || $0 == url }
    }
}

enum WorkspaceScanner {
    static let extensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mdx", "qmd", "rmd", "mmd", "mermaid", "txt", "log"
    ]
    static func supports(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased()) || Reader.kind(for: url) == .markdown
    }

    // One iterator for lazy tree expansion, file-name indexing and full-text search.
    // Recursive enumeration never follows links or enters packages.
    private static func entries(root: URL, childrenOf parent: URL? = nil) -> AnySequence<WorkspaceFile> {
        let base = canonicalDocumentURL(root)
        let directory = parent.map(canonicalDocumentURL) ?? base
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
                                         .isPackageKey, .contentModificationDateKey]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if parent != nil { options.insert(.skipsSubdirectoryDescendants) }
        let prefix = base.path + "/"
        return AnySequence {
            guard base.isFileURL, base.path != "/", directory == base || directory.path.hasPrefix(prefix),
                  let paths = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys),
                                                              options: options) else { return AnyIterator<WorkspaceFile> { nil } }
            return AnyIterator<WorkspaceFile> {
                while !Task.isCancelled, let url = paths.nextObject() as? URL {
                    guard !url.lastPathComponent.hasPrefix("."),
                          url.lastPathComponent != "node_modules", let info = try? url.resourceValues(forKeys: keys),
                          info.isSymbolicLink != true, info.isPackage != true else {
                        paths.skipDescendants()
                        continue
                    }
                    let folder = info.isDirectory == true
                    if folder && parent == nil { continue }
                    if !folder && !(info.isRegularFile == true && supports(url)) { continue }
                    // DirectoryEnumerator may return /private/var for an authorized /var URL.
                    let path = canonicalDocumentURL(url).path
                    guard path.hasPrefix(prefix) else { continue }
                    let relative = String(path.dropFirst(prefix.count))
                    return WorkspaceFile(url: root.appendingPathComponent(relative, isDirectory: folder),
                                         relativePath: relative, isDirectory: folder,
                                         modified: info.contentModificationDate ?? .distantPast)
                }
                return nil
            }
        }
    }

    @concurrent static func children(of directory: URL, in root: URL) async -> [WorkspaceFile] {
        Array(entries(root: root, childrenOf: directory))
    }

    @concurrent static func scan(_ directory: URL) async -> [WorkspaceFile] {
        Array(entries(root: directory))
    }

    @concurrent static func scan(_ roots: [URL], matching name: String = "",
                                 emit: @MainActor @Sendable ([WorkspaceFile]) -> Void) async {
        var seen = Set<URL>(), batch: [WorkspaceFile] = []
        for root in roots {
            for file in entries(root: root) {
                guard name.isEmpty || file.url.lastPathComponent.localizedStandardContains(name),
                      seen.insert(canonicalDocumentURL(file.url)).inserted else { continue }
                batch.append(file)
                if batch.count == 128 {
                    await emit(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }
        }
        if !Task.isCancelled && !batch.isEmpty { await emit(batch) }
    }

    static func files(in root: URL) -> AnySequence<WorkspaceFile> { entries(root: root) }
}

struct QuickOpenResult: Identifiable, Sendable {
    let url: URL
    let isOpen: Bool
    var id: URL { url }
}

@MainActor final class QuickOpenIndex: ObservableObject {
    @Published private(set) var results: [QuickOpenResult] = []
    @Published private(set) var isIndexing = false
    @Published private(set) var isMatching = false
    private var files: [WorkspaceFile] = []
    private var recent: [RecentDocument] = []
    private var opened = Set<URL>()
    private var query = ""
    private var matching: Task<Void, Never>?

    func index(roots: [URL], recents: [RecentDocument], openURLs: Set<URL>) async {
        files = []
        isIndexing = !roots.isEmpty
        updateRecents(recents, openURLs: openURLs)
        await WorkspaceScanner.scan(roots) { [weak self] batch in
            guard let self, !Task.isCancelled else { return }
            files.append(contentsOf: batch)
            if !query.isEmpty && !isMatching { match() }
        }
        if !Task.isCancelled { isIndexing = false }
    }

    func updateRecents(_ recents: [RecentDocument], openURLs: Set<URL>) {
        recent = recents
        opened = Set(openURLs.map(canonicalDocumentURL))
        search(query)
    }

    func search(_ input: String) {
        matching?.cancel()
        query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            results = recent.prefix(15).map { QuickOpenResult(url: $0.url, isOpen: opened.contains(canonicalDocumentURL($0.url))) }
            isMatching = false
        } else {
            results = []
            match()
        }
    }

    func cancel() { matching?.cancel() }

    private func match() {
        isMatching = true
        matching = Task { [weak self, files, recent, opened, query] in
            let found = await Self.matches(query, files: files, recent: recent, opened: opened)
            guard let self, !Task.isCancelled else { return }
            results = found
            // Do not starve the first results by cancelling a running match on every indexed batch.
            if files.count != self.files.count { match() }
            else { isMatching = false }
        }
    }

    @concurrent static func matches(_ input: String, files: [WorkspaceFile], recent: [RecentDocument],
                                    opened: Set<URL> = []) async -> [QuickOpenResult] {
        let needle = input.lowercased()
        var top: [(score: Int, item: QuickOpenResult)] = []
        var seen = Set<URL>()
        func insert(_ url: URL, path: String) {
            let name = url.lastPathComponent.lowercased()
            let rank: Int
            if needle.isEmpty || name == needle { rank = 0 }
            else if name.hasPrefix(needle) { rank = 1 }
            else if name.contains(needle) { rank = 2 }
            else if path.lowercased().contains(needle) { rank = 3 }
            else if fuzzy(needle, in: name) { rank = 4 }
            else if fuzzy(needle, in: path.lowercased()) { rank = 5 }
            else { return }
            let index = top.firstIndex { rank < $0.score } ?? top.count
            guard index < 15 else { return }
            let id = canonicalDocumentURL(url)
            guard seen.insert(id).inserted else { return }
            top.insert((rank, QuickOpenResult(url: url, isOpen: opened.contains(id))), at: index)
            if top.count > 15 { top.removeLast() }
        }
        for row in recent { insert(row.url, path: row.url.path) }
        if !needle.isEmpty {
            for file in files {
                if Task.isCancelled { return [] }
                insert(file.url, path: file.relativePath)
            }
        }
        return top.map(\.item)
    }

    nonisolated private static func fuzzy(_ needle: String, in path: String) -> Bool {
        var remaining = path[...]
        for char in needle {
            guard let index = remaining.firstIndex(of: char) else { return false }
            remaining = remaining[remaining.index(after: index)...]
        }
        return true
    }
}

struct FolderMatch: Identifiable, Sendable {
    let url: URL
    let line: Int
    let heading: String?
    let excerpt: String
    let count: Int
    var id: String { "\(url.path)#\(line)" }
    var subtitle: String { "\(heading.map { $0 + " / " } ?? "")\(line) · \(excerpt)" }
}

enum FolderSearchEngine {
    static let maximumFileBytes = 32 * 1024 * 1024
    @concurrent static func search(_ query: String, roots: [URL], caseSensitive: Bool,
                                   progress: (@MainActor @Sendable ([FolderMatch]) -> Void)? = nil) async -> [FolderMatch] {
        guard !query.isEmpty else { return [] }
        var seen = Set<URL>(), results: [FolderMatch] = []
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive, .diacriticInsensitive]
        var published = 0
        for root in roots {
            for file in WorkspaceScanner.files(in: root) {
                guard seen.insert(canonicalDocumentURL(file.url)).inserted,
                      let bytes = try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      bytes <= maximumFileBytes, !Task.isCancelled,
                      let data = try? Data(contentsOf: file.url, options: .mappedIfSafe),
                      data.count <= maximumFileBytes, !Task.isCancelled,
                      let text = try? Reader.decode(data) else { continue }
                if Task.isCancelled { return [] }
                let markdown = Reader.kind(for: file.url) == .markdown
                var line = 0, heading: String?
                text.enumerateLines { value, stop in
                    if Task.isCancelled { stop = true; return }
                    line += 1
                    if markdown, value.hasPrefix("#") {
                        let title = value.drop(while: { $0 == "#" })
                        if title.first == " " { heading = String(title.dropFirst().prefix(32)) }
                    }
                    guard let first = value.range(of: query, options: options, locale: .current), !first.isEmpty else { return }
                    var count = 1, end = first.upperBound
                    while !Task.isCancelled, end < value.endIndex,
                          let match = value.range(of: query, options: options, range: end..<value.endIndex, locale: .current), !match.isEmpty {
                        count += 1
                        end = match.upperBound
                    }
                    let prefix = value[..<first.lowerBound].suffix(12)
                    let snippet = String(prefix) + String(value[first.lowerBound...].prefix(70))
                    results.append(.init(url: file.url, line: line, heading: heading,
                                         excerpt: snippet.trimmingCharacters(in: .whitespaces), count: count))
                }
                if results.count - published >= 20, let progress, !Task.isCancelled {
                    await progress(Array(results[published...]))
                    published = results.count
                }
            }
        }
        if Task.isCancelled { return [] }
        if let progress, published < results.count { await progress(Array(results[published...])) }
        return results
    }
}
#endif
