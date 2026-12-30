#if os(macOS)
import SwiftUI
import AppKit
import ImageIO
import CryptoKit
import os
import PareoCore
import MermaidRender

@main struct PareoApp: App {
    var body: some Scene {
        WindowGroup {
            ReaderWindow(initialURL: CommandLine.arguments.dropFirst().first.flatMap { $0.hasPrefix("-") ? nil : URL(fileURLWithPath:$0) })
                .frame(minWidth: 560, minHeight: 420)
        }
        .defaultSize(width: 1120, height: 820)
        .commands { ReaderCommands() }
        Settings { ReaderSettings() }
    }
}

struct ReaderCommands: Commands {
    @FocusedObject private var model: ReaderModel?
    @AppStorage("pareo.font") private var font = 16.0
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("打开文档…") { model?.choose() }.keyboardShortcut("o")
        }
        CommandGroup(after: .textEditing) {
            Button("查找…") { model?.beginSearch() }.keyboardShortcut("f")
            Button("下一个匹配") { model?.moveMatch(1) }.keyboardShortcut("g")
            Button("上一个匹配") { model?.moveMatch(-1) }.keyboardShortcut("g", modifiers: [.command, .shift])
        }
        CommandGroup(after: .toolbar) {
            Button("放大正文") { font = min(26, font + 1) }.keyboardShortcut("=")
            Button("缩小正文") { font = max(12, font - 1) }.keyboardShortcut("-")
        }
    }
}

enum Paper: String, CaseIterable, Sendable {
    case system = "跟随系统", white = "素白", warm = "暖纸", night = "夜读"
    var background: Color {
        switch self {
        case .system: Color(nsColor: .textBackgroundColor)
        case .white: .white
        case .warm: Color(red: 0.97, green: 0.94, blue: 0.88)
        case .night: Color(red: 0.09, green: 0.11, blue: 0.14)
        }
    }
    var ink: Color {
        switch self {
        case .system: Color(nsColor: .labelColor)
        case .white,.warm: Color(red: 0.13, green: 0.15, blue: 0.18)
        case .night: Color(red: 0.91, green: 0.92, blue: 0.95)
        }
    }
    var scheme: ColorScheme? {
        switch self { case .system: nil; case .night: .dark; case .white,.warm: .light }
    }
}

enum DiagramPalette: String, CaseIterable, Sendable {
    case auto, jade, ink, blue, original
    var title: String {
        switch self {
        case .auto: "跟随页面"
        case .jade: "青瓷"
        case .ink: "墨色"
        case .blue: "蓝图"
        case .original: "Mermaid 原色"
        }
    }
    func theme(dark: Bool) -> DiagramTheme {
        func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16)/255, green: CGFloat(hex >> 8 & 255)/255,
                    blue: CGFloat(hex & 255)/255, alpha: 1)
        }
        let colors: [Int], canvas: Int, ink: Int, night: Bool
        switch self {
        case .auto: return DiagramTheme(prefersDark: dark)
        case .jade:
            (canvas, ink, night) = (0xF1F8F4, 0x183F3B, false)
            colors = [0x168373, 0x5887AA, 0xAD823A, 0x9876AB, 0xC86448]
        case .ink:
            (canvas, ink, night) = (0x1C2228, 0xF1EEE6, true)
            colors = [0xA6C8D0, 0xDAB881, 0x93C5A5, 0xB4ACCE, 0xEB9D91]
        case .blue:
            (canvas, ink, night) = (0x102F54, 0xE0F3FF, true)
            colors = [0x61CFFF, 0xB8D6FF, 0x67E2D6, 0xFBD18D, 0xB9B4FF]
        case .original:
            (canvas, ink, night) = (0xFFFFFF, 0x333333, false)
            colors = [0x9370DB, 0xC8BB40, 0x80AD96, 0xE08E82, 0x76ACDB]
        }
        let foreground = color(ink)
        return DiagramTheme(ink: foreground, secondaryTextColor: foreground.withAlphaComponent(0.76),
                            tertiaryTextColor: foreground.withAlphaComponent(0.61), canvas: color(canvas),
                            accent: color(colors[0]), hairline: foreground.withAlphaComponent(0.20),
                            prefersDark: night, palette: colors.map(color))
    }
}
enum DiagramLayoutMode: String { case auto, author }

struct ReaderSettings: View {
    @AppStorage("pareo.paper") private var paper = Paper.system
    @AppStorage("pareo.font") private var font = 16.0
    @AppStorage("pareo.width") private var width = 1000.0
    @AppStorage("pareo.diagramPalette") private var palette = DiagramPalette.auto
    @AppStorage("pareo.diagramLayout") private var layout = DiagramLayoutMode.auto
    @State private var cleared = false

    var body: some View {
        VStack(spacing: 18) {
            Form {
                Picker("页面", selection: $paper) { ForEach(Paper.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("图形配色", selection: $palette) { ForEach(DiagramPalette.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("图形布局", selection: $layout) {
                    Text("自动阅读").tag(DiagramLayoutMode.auto)
                    Text("作者方向").tag(DiagramLayoutMode.author)
                }
                Picker("阅读栏", selection: $width) {
                    Text("紧凑").tag(760.0); Text("标准").tag(1000.0); Text("全宽").tag(0.0)
                }.pickerStyle(.segmented)
                Slider(value: $font, in: 12...26, step: 1) { Text("正文 \(Int(font)) pt") }
            }
            Divider()
            HStack {
                if cleared { Text("已清除图形缓存").foregroundStyle(.secondary) }
                Spacer()
                Button("清除图形缓存") {
                    Task { await DiagramCache.shared.clear(); cleared = true }
                }
            }
        }.padding(24).frame(width: 420)
    }
}

private actor DocumentLoader {
    private var active = 0
    func load(_ url: URL) async -> Result<ReadingDocument, Error> {
        while active >= 2 {
            if Task.isCancelled { return .failure(CancellationError()) }
            try? await Task.sleep(for:.milliseconds(10))
        }
        if Task.isCancelled { return .failure(CancellationError()) }
        active += 1
        defer { active -= 1 }
        return await Task.detached(priority:.userInitiated) { Result { try Reader.read(url) } }.value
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

@MainActor final class ReadingPosition: ObservableObject {
    @Published var anchor: String?
    private var sections: [String: String] = [:]
    var active: String? { anchor.flatMap { sections[$0] } }
    func index(_ document: ReadingDocument) {
        sections.removeAll(keepingCapacity: true)
        var heading: String?
        for block in document.blocks {
            if block.kind == .heading { heading = block.id }
            sections[block.id] = heading
        }
    }
}

// Store one range per matching block, even when a long document contains
// millions of occurrences of the same character.
private struct SearchGroup: Sendable {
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
    @Published var showOutline = true
    @Published var search = false
    @Published private(set) var focusRequest = 0
    @Published private var groups: [SearchGroup] = []
    var matches: [String] { groups.map(\.id) }
    private var hitCount: Int { groups.last?.hits.upperBound ?? 0 }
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
    private var history: [URL] = []
    private let loader = DocumentLoader()
    private var loadedStamp: FileStamp?

    func choose(using select: (() -> URL?)? = nil) {
        if let select { if let url=select() { open(url) };return }
        let picker = NSOpenPanel(); picker.allowsMultipleSelection = false; picker.canChooseDirectories = false
        if picker.runModal() == .OK, let url = picker.url { open(url) }
    }
    func toggleOutline() { showOutline.toggle() }
    func beginSearch() { search = true; focusRequest += 1 }
    func endSearch() { search = false; query = ""; groups = []; matchRevision = nil; matchIndex = -1 }
    func pin(_ block:Block?) { pinned=block }
    func navigate(_ id:String) { if document?.blocks.contains(where:{$0.id==id})==true {anchor=id} }
    var matchCount: String { hitCount == 0 ? "0 项" : "\(matchIndex + 1) / \(hitCount)" }
    func moveMatch(_ step: Int) {
        guard matchRevision == revision, matchedQuery == query, hitCount > 0 else { return }
        matchIndex = (matchIndex + step + hitCount) % hitCount
        if let selection { anchor = selection.id }
    }
    func refreshSearch(debounce: Bool = true, preserve: Bool = false) async {
        let requested = query, doc = document, started = revision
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
    func back() { if let url = history.popLast() { open(url, remember: false) } }
    func open(_ url: URL, remember: Bool = true, preserve: Bool = false, fragment: String? = nil) {
        let previous = openURL
        busy = true; error = nil; job?.cancel()
        let token = UUID(); generation = token
        job = Task {
            let stamp = FileStamp(url)
            let parsed = await loader.load(url)
            guard !Task.isCancelled, generation == token else { return }
            defer { if generation == token { busy = false } }
            switch parsed {
            case .success(let doc):
                if remember, let previous, previous != url { history.append(previous) }
                let old = anchor, line = document?.blocks.first(where: { $0.id == old })?.line
                if previous != url { query = ""; pin(nil) }
                else if let pinned {
                    let diagrams = doc.blocks.filter { $0.kind == .diagram }
                    let same = diagrams.filter { $0.text == pinned.text }
                    pin(diagrams.first { $0.id == pinned.id } ?? (same.count == 1 ? same.first : nil))
                }
                loadedStamp = stamp
                document = doc; openURL = url; revision = UUID()
                position.index(doc)
                anchor = fragment.flatMap { doc.headingID(forFragment: $0) }
                    ?? (preserve ? doc.restoreAnchor(old, line: line) : doc.blocks.first?.id)
                await refreshSearch(debounce: false, preserve: preserve)
            case .failure(let failure): error = url.lastPathComponent + " · " + failure.localizedDescription
            }
        }
    }
    func reload() { if let url = openURL { open(url, remember: false, preserve: true) } }
    func watch(_ url: URL) async {
        let watch = FileWatch(url)
        var pending: Task<Void, Never>?
        var candidate: FileStamp?
        defer { pending?.cancel(); watch.stop() }
        watch.events.continuation.yield(()) // A save may have raced the initial read.
        for await _ in watch.events.stream {
            let observed = FileStamp(watch.url)
            watch.attach(observed)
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
                    reload()
                    await job?.value
                    if stamp == loadedStamp { return }
                }
            }
        }
    }
}

private struct Outline: View {
    let headings: [Block]
    @ObservedObject var position: ReadingPosition
    let navigate: (String) -> Void
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                Text("目录").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 5)
                ForEach(headings) { heading in
                    let active = heading.id == position.active
                    Button { navigate(heading.id) } label: {
                        Text(heading.text).font(.system(size: 12, weight: heading.level <= 2 ? .semibold : .regular))
                            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, CGFloat(min(heading.level-1,5))*8 + 6).padding(.vertical, 6)
                            .foregroundStyle(active ? Color.accentColor : Color.primary)
                            .background(Color.accentColor.opacity(active ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                }
            }.padding(14)
        }.frame(width: 228).background(.regularMaterial)
    }
}
struct ReaderWindow: View {
    @StateObject private var model: ReaderModel
    private let initialURL:URL?
    init(model:ReaderModel = ReaderModel(),initialURL:URL?=nil) {
        _model = StateObject(wrappedValue:model);self.initialURL=initialURL
    }
    @AppStorage("pareo.paper") private var paper = Paper.system
    @AppStorage("pareo.font") private var font = 16.0
    @AppStorage("pareo.width") private var width = 1000.0
    @FocusState private var searching: Bool
    @State private var wideWindow = false
    var body: some View {
        HStack(spacing: 0) {
            if model.showOutline, let document = model.document, !document.headings.isEmpty {
                Outline(headings: document.headings, position: model.position, navigate: model.navigate)
                Divider()
            }
            VStack(spacing: 0) {
                if model.search {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("查找文档", text: $model.query).textFieldStyle(.roundedBorder).focused($searching)
                            .onSubmit { model.moveMatch(1) }
                            .onExitCommand { model.endSearch() }
                        Text(model.matchCount).monospacedDigit().foregroundStyle(.secondary)
                        Button(action: { model.moveMatch(-1) }) { Image(systemName: "chevron.up") }.help("上一个")
                        Button(action: { model.moveMatch(1) }) { Image(systemName: "chevron.down") }.help("下一个")
                        Button("完成") { model.endSearch() }
                    }.padding(12)
                    Divider()
                }
                if let doc = model.document {
                    if let pinned = model.pinned {
                        if wideWindow {
                            HSplitView { readerPane(doc).frame(minWidth: 350); pinnedPane(pinned).frame(minWidth: 320) }
                        } else {
                            VSplitView { readerPane(doc).frame(minHeight: 180); pinnedPane(pinned).frame(minHeight: 160) }
                        }
                    } else { readerPane(doc) }
                } else {
                    ContentUnavailableView("Pareo", systemImage: "book.pages", description: Text("从 Finder 或终端打开技术文档。"))
                    Button("打开文档…") { model.choose() }.controlSize(.large)
                    Spacer()
                }
                if model.busy || model.error != nil {
                    HStack {
                        if model.busy { ProgressView().controlSize(.small); Text("正在读取") }
                        if let error = model.error { Text(error).foregroundStyle(.red) }
                        Spacer()
                    }.font(.caption).padding(8).background(.regularMaterial)
                }
            }.background(paper.background).foregroundStyle(paper.ink)
        }
        .environment(\.openURL, OpenURLAction { url in
            switch model.follow(url) {
            case .handled: .handled
            case .external: .systemAction
            case .rejected: .discarded
            }
        })
        .onGeometryChange(for: Bool.self, of: { $0.size.width >= 920 }) { wideWindow = $0 }
        .preferredColorScheme(paper.scheme)
        .navigationTitle(model.openURL?.lastPathComponent ?? "Pareo")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { model.toggleOutline() } label: { Image(systemName: "sidebar.left") }
                    .help("目录 ⌘J").keyboardShortcut("j")
                Button { model.back() } label: { Image(systemName: "chevron.left") }.help("返回").keyboardShortcut("[")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.beginSearch() } label: { Image(systemName: "magnifyingglass") }.help("查找 ⌘F")
                Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }.keyboardShortcut("r").help("重读 ⌘R")
                Button { model.choose() } label: { Image(systemName: "folder") }.help("打开文档")
                SettingsLink { Image(systemName: "gearshape") }.help("阅读设置")
            }
        }
        .focusedSceneObject(model)
        .onChange(of: model.search) { _, open in searching = open }
        .onChange(of: model.focusRequest) { _, _ in searching = true }
        .onOpenURL { model.open($0) }
        .onAppear { if model.openURL==nil,let initialURL {model.open(initialURL)} }
        .task(id: model.query) { await model.refreshSearch() }
        .task(id:model.openURL){if let url=model.openURL {await model.watch(url)}}
    }
    private func readerPane(_ doc: ReadingDocument) -> some View {
        ReaderPane(doc: doc, position: model.position, width: width, font: font, paper: paper,
                   query: model.query, selection: model.selection, revision: model.revision, pin: model.pin)
    }
    private func pinnedPane(_ block: Block) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack { Label("固定图形",systemImage:"pin.fill"); Spacer(); Button("取消固定") { model.pin(nil) } }
                .font(.caption).padding(.horizontal,12)
            DiagramCard(source: block.text, query: model.query, fill: true).padding(.horizontal, 8)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
}

private struct ReaderPane: View {
    let doc: ReadingDocument
    @ObservedObject var position: ReadingPosition
    let width, font: Double
    let paper: Paper
    let query: String
    let selection: (id: String, occurrence: Int)?
    let revision: UUID
    let pin: (Block) -> Void

    var body: some View {
        GeometryReader { geometry in
            let available = geometry.size.width - 48
            let column = max(100, width == 0 ? available : min(width, available))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(doc.blocks) { block in
                        BlockView(block: block, document: doc, size: font, paper: paper, columnWidth: column,
                                  query: query, currentHit: block.id == selection?.id ? selection?.occurrence : nil,
                                  revision: revision, onPin: { pin(block) }).equatable()
                            .frame(maxWidth: .infinity, alignment: .leading).id(block.id)
                    }
                }.scrollTargetLayout().frame(width: column)
                .padding(.vertical,42).frame(maxWidth:.infinity)
            }.scrollPosition(id: $position.anchor, anchor: .top)
        }
    }
}

func highlighted(_ text: AttributedString, query: String, current: Int? = nil) -> AttributedString {
    guard !query.isEmpty else { return text }
    var result = text, start = text.startIndex, index = 0
    while start < result.endIndex,
          let range = result[start...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive], locale: .current),
          !range.isEmpty {
        result[range].backgroundColor = current == index ? Color.orange.opacity(0.46) : Color.yellow.opacity(0.42)
        index += 1
        start = range.upperBound
    }
    return result
}

struct BlockView: View, Equatable {
    let block: Block
    let document: ReadingDocument
    let size: Double
    let paper: Paper
    var columnWidth: Double = 700
    var query: String = ""
    var currentHit: Int?
    var revision: UUID?
    var onPin: (() -> Void)? = nil

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision && lhs.currentHit == rhs.currentHit &&
            lhs.block == rhs.block && lhs.document.url == rhs.document.url && lhs.size == rhs.size &&
            lhs.paper == rhs.paper && lhs.query == rhs.query && lhs.columnWidth == rhs.columnWidth
    }
    var body: some View {
        switch block.kind {
        case .heading:
            Text(attributed(block.runs)).font(.system(size: size + Double(max(0, 6-block.level))*4, weight: .semibold))
                .padding(.top, block.level < 3 ? 12 : 3).textSelection(.enabled)
        case .rule: Divider()
        case .code,.plain,.html:
            VStack(alignment: .leading, spacing: 0) {
                if block.kind == .code && !block.continuesPrevious {
                    HStack {
                        Text(block.info.isEmpty ? "代码" : block.info)
                        Spacer()
                        Button("复制代码", systemImage: "doc.on.doc") {
                            let board = NSPasteboard.general
                            board.clearContents()
                            board.setString(completeCode, forType: .string)
                        }.buttonStyle(.borderless).help("复制代码")
                    }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,14).padding(.top,10)
                }
                ScrollView(.horizontal) {
                    let text = block.kind == .code ? codeText(block.text, language: block.info) : AttributedString(block.text)
                    Text(highlighted(text, query: query, current: currentHit)).font(.system(size: max(11,size-2), design: .monospaced))
                        .fixedSize(horizontal: true, vertical: false).textSelection(.enabled).padding(14)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        case .quote:
            Text(attributed(block.runs)).font(.system(size: size)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 15).padding(.vertical, 10).background(Color.accentColor.opacity(0.055))
                .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor.opacity(0.6)).frame(width: 3) }
        case .list,.prose:
            Text(attributed(block.runs)).font(.system(size: size)).lineSpacing(5)
                .padding(.leading, block.kind == .list ? CGFloat(min(8,block.level))*18 : 0).textSelection(.enabled)
        case .table:
            let widths = Self.columnWidths(block.rows, width: columnWidth, font: size - 1)
            let active = tableSelection
            ScrollView(.horizontal) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(block.rows.indices, id: \.self) { row in
                        tableRow(row, widths: widths, active: active)
                    }
                }.frame(width: widths.reduce(0,+))
            }.background(Color.primary.opacity(0.02), in: RoundedRectangle(cornerRadius: 8)).textSelection(.enabled)
        case .image:
            LocalImage(url: Reader.localImage(block.info,relativeTo:document.url), alt:block.text, columnWidth: columnWidth)
        case .diagram:
            DiagramCard(source: block.text, onPin: onPin, query: query)
        }
    }

    var completeCode: String {
        guard let i = document.blocks.firstIndex(where: { $0.id == block.id }) else { return block.text }
        return block.text + document.blocks[(i+1)...].prefix(while: \.continuesPrevious).map(\.text).joined()
    }
    static func columnWidths(_ rows: [[[Run]]], width: CGFloat, font: CGFloat) -> [CGFloat] {
        let count = max(1, rows.map(\.count).max() ?? 1)
        var weights = Array(repeating: CGFloat(0), count: count)
        for row in rows {
            for (column, cell) in row.enumerated() {
                let units = TerminalRenderer.columns(cell.map(\.text).joined())
                weights[column] = max(weights[column], min(56, CGFloat(units)) * font * 0.56)
            }
        }
        let minimum = weights.map { max(68, min(280, 24 + $0 * 0.55)) }
        let extra = max(0, width - minimum.reduce(0,+))
        let total = max(1, weights.map { $0 + 24 }.reduce(0,+))
        return weights.indices.map { minimum[$0] + extra * ((weights[$0] + 24) / total) }
    }
    // Resolve the block-relative hit once, in the same row-major order as the search.
    typealias TableHit = (row: Int, column: Int, occurrence: Int)
    var tableSelection: TableHit? {
        guard var remaining = currentHit, !query.isEmpty else { return nil }
        for (row, cells) in block.rows.enumerated() {
            for (column, runs) in cells.enumerated() {
                let count = SearchGroup.occurrences(query, in: runs.map(\.text).joined())
                if remaining < count { return (row, column, remaining) }
                remaining -= count
            }
        }
        return nil
    }
    private func tableRow(_ row: Int, widths: [CGFloat], active: TableHit?) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(widths.indices, id: \.self) { column in
                let cells = block.rows[row]
                let current = active?.row == row && active?.column == column ? active?.occurrence : nil
                Text(attributed(column < cells.count ? cells[column] : [], current: current))
                    .font(.system(size: size - 1, weight: row == 0 ? .semibold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(width: widths[column], alignment: .leading)
            }
        }
        .background(Color.primary.opacity(row == 0 ? 0.085 : (row.isMultiple(of: 2) ? 0.035 : 0)))
        .overlay(alignment: .bottom) { Divider() }
    }
    private func codeText(_ source: String, language: String) -> AttributedString {
        var output = AttributedString()
        for token in Syntax.tokens(source, language: language) {
            var fragment = AttributedString(token.text)
            switch token.kind {
            case .keyword: fragment.foregroundColor = .purple
            case .string: fragment.foregroundColor = .green
            case .comment: fragment.foregroundColor = Color(nsColor: .secondaryLabelColor)
            case .number: fragment.foregroundColor = .orange
            case .plain: break
            }
            output += fragment
        }
        return output
    }
    private func attributed(_ runs: [Run], current: Int? = nil) -> AttributedString {
        var total = AttributedString()
        for run in runs {
            var text = AttributedString(run.text)
            if run.style.contains(.bold) { text.font = .system(size: size, weight: .semibold) }
            if run.style.contains(.italic) { text.font = .system(size: size).italic() }
            if run.style.contains(.code) {
                text.font = .system(size: size-1, design: .monospaced)
                text.backgroundColor = Color.primary.opacity(0.075)
            }
            if run.style.contains(.strike) { text.strikethroughStyle = .single }
            if let path = run.link { text.link = Reader.resolveLink(path, relativeTo: document.url) }
            total += text
        }
        return highlighted(total, query: query, current: block.kind == .table ? current : currentHit)
    }
}

struct LocalImage: View {
    let url: URL?
    let alt: String
    var columnWidth: CGFloat = 1000
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image {
                Image(nsImage:image).resizable().scaledToFit()
                    .frame(maxWidth: min(image.size.width, columnWidth), maxHeight: min(image.size.height, 800))
                    .frame(maxWidth: .infinity, alignment: .center).accessibilityLabel(alt)
            } else { Label(alt+" · 图像不可用",systemImage:"photo").foregroundStyle(.secondary) }
        }.task(id:url) { image = await Self.thumbnail(url) }
    }
    @MainActor static func thumbnail(_ url:URL?) async -> NSImage? {
        guard let url else{return nil}
        let loaded = await Task.detached(priority: .utility) { () -> (CGImage, CGSize)? in
            guard let n = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, n <= 32*1024*1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = info[kCGImagePropertyPixelWidth] as? CGFloat,
                  let height = info[kCGImagePropertyPixelHeight] as? CGFloat,
                  let thumb = CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:2048,
                    kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else { return nil }
            let retina = url.deletingPathExtension().lastPathComponent.hasSuffix("@2x")
            let dpi = info[kCGImagePropertyDPIWidth] as? CGFloat ?? 72
            let factor = max(retina ? 2 : 1, dpi / 72)
            let rotated = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
            return (thumb, CGSize(width: (rotated ? height : width) / factor, height: (rotated ? width : height) / factor))
        }.value
        guard !Task.isCancelled, let (thumb, size) = loaded else { return nil }
        return NSImage(cgImage: thumb, size: size)
    }
}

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
    func clear() {
        generation += 1
        inFlight.removeAll()
        memory.withLock { $0 = Memory() }
        written = 0
        if let directory { try? FileManager.default.removeItem(at:directory) }
    }
    private func pruneDisk(_ directory:URL) {
        guard let files=try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey,.fileSizeKey],options:[.skipsHiddenFiles]) else{return}
        var inventory:[(URL,Date,Int)]=[]
        for file in files where file.pathExtension == "plist" {
            if let v=try? file.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey]),
               let d=v.contentModificationDate,let n=v.fileSize {
                if Date().timeIntervalSince(d)>=7*86400 { try? FileManager.default.removeItem(at:file) }
                else { inventory.append((file,d,n)) }
            }
        }
        var total=inventory.reduce(0){$0+$1.2}
        for file in inventory.sorted(by:{$0.1<$1.1}) where total>64*1024*1024 {
            if (try? FileManager.default.removeItem(at:file.0)) != nil {total-=file.2}
        }
    }
}
func defaultReadingScale(availableWidth: Double, pageWidth: Double) -> Double {
    guard pageWidth > 0 else { return 1 }
    return max(0.875, min(1, availableWidth / pageWidth))
}

@MainActor final class DiagramPresentation: ObservableObject {
    @Published var automatic: Bool
    @Published private(set) var widthBucket = 1000
    @Published var selectedNode: String?
    @Published private(set) var result: DiagramResult?
    @Published var showSource = false
    @Published var expanded = false
    @Published private(set) var scale = 1.0
    private enum Zoom { case reading, fit, manual }
    private var zoomMode = Zoom.reading
    private var availableWidth = 1000.0
    private let cache: DiagramCache
    private(set) var requested: DiagramRequest?

    init(cache: DiagramCache = .shared, automatic: Bool = true) {
        self.cache = cache; self.automatic = automatic
    }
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
    func toggleFit() { zoomMode = zoomMode == .fit ? .reading : .fit; adjustScale() }
    func actualSize() { zoomMode = .manual; scale = 1 }
    func toggleAutomatic() { automatic.toggle(); selectedNode = nil }
    func toggleSource() { showSource.toggle() }
    func resize(_ width: Int) {
        availableWidth = Double(max(width, 1))
        let bucket = max(256, width/128*128)
        if widthBucket != bucket { widthBucket = bucket }
        adjustScale()
    }
    func select(_ id: String?) { selectedNode = selectedNode == id ? nil : id }
    func setExpanded(_ value: Bool) { expanded = value }
    @discardableResult func copy(_ source: String, to board: NSPasteboard? = .general) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(source, forType: .string)
        board?.clearContents()
        board?.writeObjects([item])
        return item
    }
    func displayed(for key: DiagramRequest?) -> DiagramResult? {
        guard let key else { return result }
        if requested == key, let result { return result }
        return cache.cached(key) ?? (requested?.source == key.source ? result : nil)
    }
    func load(_ source: String, dark: Bool, palette: DiagramPalette = .auto) async {
        guard !Task.isCancelled else { return }
        let key = DiagramRequest(source: source, dark: dark, width: widthBucket, automatic: automatic, palette: palette)
        let changed = requested?.source != source
        requested = key
        if changed { selectedNode = nil }
        if let hit = cache.cached(key) {
            result = hit
        } else {
            if changed { result = nil }
            let rendered = await cache.render(key)
            guard !Task.isCancelled, key == requested, key.width == widthBucket, key.automatic == automatic else { return }
            result = rendered
        }
        adjustScale()
    }
    var selected: FlowNode? { result?.nodes.first { $0.id == selectedNode } }
    var trace: String? {
        guard let node = selected, let nodes = result?.nodes else { return nil }
        func names(_ ids: Set<String>) -> String {
            let labels = nodes.filter { ids.contains($0.id) }.map(\.label)
            return labels.isEmpty ? "无" : labels.joined(separator: "、")
        }
        return "上游 \(names(node.upstream(in: nodes)))  ·  下游 \(names(node.downstream(in: nodes)))"
    }
}

struct DiagramCard: View {
    let source: String
    var onPin: (() -> Void)?
    let query: String
    let fill: Bool
    @StateObject private var state: DiagramPresentation
    init(source: String, onPin: (() -> Void)? = nil, state: DiagramPresentation? = nil, query: String = "", fill: Bool = false) {
        self.source = source; self.onPin = onPin; self.query = query; self.fill = fill
        _state = StateObject(wrappedValue: state ?? DiagramPresentation(
            automatic: UserDefaults.standard.string(forKey: "pareo.diagramLayout") != DiagramLayoutMode.author.rawValue))
    }
    var body: some View {
        DiagramContent(source: source, state: state, query: query, fill: fill, detail: false, onPin: onPin)
            .padding(12).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            .sheet(isPresented: $state.expanded) { DiagramDetail(source: source, state: state, query: query) }
    }
}
struct DiagramDetail: View {
    let source: String
    @ObservedObject var state: DiagramPresentation
    var query = ""
    var body: some View {
        DiagramContent(source: source, state: state, query: query, fill: true, detail: true)
            .padding(16).frame(minWidth: 700, idealWidth: 1080, minHeight: 560, idealHeight: 780)
    }
}

private struct DiagramContent: View {
    let source: String
    @ObservedObject var state: DiagramPresentation
    let query: String
    let fill, detail: Bool
    var onPin: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @AppStorage("pareo.diagramPalette") private var palette = DiagramPalette.auto
    @AppStorage("pareo.diagramLayout") private var defaultLayout = DiagramLayoutMode.auto
    @State private var measuredWidth = 0
    private var active: Bool { detail || !state.expanded }
    private var key: DiagramRequest? {
        guard active, measuredWidth > 0 else { return nil }
        return DiagramRequest(source: source, dark: scheme == .dark, width: state.widthBucket,
                              automatic: state.automatic, palette: palette)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let displayed = state.displayed(for: key)
            toolbar(displayed)
            if let result = displayed {
                if result.data != nil, !state.showSource {
                    DiagramSurface(result: result, scale: state.scale, canvas: palette.theme(dark: scheme == .dark).canvas,
                                   selected: state.selectedNode, query: query, onNode: state.select, onZoom: state.zoom)
                        .frame(height: fill ? nil : min(600, max(120, (result.pageHeight ?? 350) * state.scale + 16)))
                        .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    if !result.nodes.isEmpty { tracking(result.nodes) }
                } else {
                    ScrollView(fill ? [.vertical, .horizontal] : .horizontal) {
                        Text(highlighted(AttributedString(source), query: query))
                            .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    }.frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
                }
                if !result.diagnostics.isEmpty {
                    Text(result.diagnostics.joined(separator: "\n")).font(.caption)
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }
            } else {
                Color.clear.frame(maxWidth: .infinity, minHeight: 100, maxHeight: fill ? .infinity : 100)
                    .overlay { if measuredWidth > 0 { ProgressView() } }
            }
        }
        .onGeometryChange(for: Int.self, of: { Int($0.size.width) }) { width in
            measuredWidth = width
            if active { state.resize(width) }
        }
        .onChange(of: defaultLayout) { _, mode in
            state.automatic = mode != .author
            state.selectedNode = nil
        }
        .onChange(of: active) { _, active in if active { state.resize(measuredWidth) } }
        .task(id: key) { if let key { await state.load(key.source, dark: key.dark, palette: key.palette) } }
    }
    private func toolbar(_ displayed: DiagramResult?) -> some View {
        HStack(spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Label("Mermaid", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    if displayed?.repaired == true { Text("兼容显示").font(.caption).foregroundStyle(.orange) }
                    Spacer()
                    zoomButtons
                    Button(state.automatic ? "自动布局" : "作者方向") { state.toggleAutomatic() }.help("切换布局方向")
                    Button("适宽") { state.fit() }.help("适应宽度")
                    if detail { Button("实际大小") { state.actualSize() } }
                    Button(state.showSource ? "图形" : "源码") { state.toggleSource() }.help("切换图形与源码")
                }.fixedSize(horizontal: false, vertical: true)
                HStack {
                    if displayed?.repaired == true { Text("兼容显示").font(.caption).foregroundStyle(.orange) }
                    Spacer()
                    zoomButtons
                }
            }
            if detail {
                Button { state.copy(source) } label: { Image(systemName: "doc.on.doc") }.help("复制源码")
            } else {
                Menu {
                    Button("实际大小") { state.actualSize() }
                    Button("复制源码") { state.copy(source) }
                    Divider()
                    Button(state.automatic ? "作者方向" : "自动布局") { state.toggleAutomatic() }
                    Button(state.showSource ? "显示图形" : "查看源码") { state.toggleSource() }
                } label: { Image(systemName: "ellipsis.circle") }.menuIndicator(.hidden).help("更多图形操作")
            }
            if let onPin { Button(action: onPin) { Image(systemName: "pin") }.help("固定图形") }
            if detail {
                Button("关闭") { state.setExpanded(false) }.keyboardShortcut(.cancelAction).help("关闭 Esc")
            } else {
                Button { state.setExpanded(true) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("放大查看")
            }
        }.buttonStyle(.borderless)
    }
    private var zoomButtons: some View {
        Group {
            Button { state.zoom(-0.25) } label: { Image(systemName: "minus.magnifyingglass") }.help("缩小")
            Button("\(Int((state.scale * 100).rounded()))%") { state.toggleFit() }
                .monospacedDigit().help("切换适宽与默认阅读比例")
            Button { state.zoom(0.25) } label: { Image(systemName: "plus.magnifyingglass") }.help("放大")
        }
    }
    private func tracking(_ nodes: [FlowNode]) -> some View {
        HStack {
            Picker("追踪节点", selection: $state.selectedNode) {
                Text("未选").tag(String?.none)
                ForEach(nodes) { node in Text(node.label).tag(Optional(node.id)) }
            }.frame(maxWidth: 220)
            if let trace = state.trace {
                ScrollView(.horizontal) { Text(trace).font(.caption).textSelection(.enabled) }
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
    private var result: DiagramResult?
    private var scale: CGFloat = 1
    private var canvas: NSColor = .white
    private var selected: String?
    private var related = Set<String>(), matches = Set<String>()
    private var start: (point: CGPoint, scroll: CGPoint)?
    private var dragged = false
    var onNode: ((String) -> Void)?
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
        if value.data != result?.data { page = value.data.flatMap(DiagramResult.page) }
        result = value; self.scale = scale; self.canvas = canvas; self.selected = selected
        let nodes = value.nodes
        if let node = nodes.first(where: { $0.id == selected }) {
            related = node.upstream(in: nodes).union(node.downstream(in: nodes))
        } else { related = [] }
        matches = query.isEmpty ? [] : Set(nodes.filter { $0.label.localizedStandardContains(query) }.map(\.id))
        needsDisplay = true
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
    override func mouseDown(with event: NSEvent) {
        start = (event.locationInWindow, visibleRect.origin)
        dragged = false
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
        defer { start = nil }
        if start != nil, !dragged, let id = nodeID(at: convert(event.locationInWindow, from: nil)) { onNode?(id) }
    }
}

@MainActor final class DiagramScrollView: NSScrollView {
    let canvas = DiagramCanvasView()
    var onZoom: ((Double) -> Void)?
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

    func makeNSView(context: Context) -> DiagramScrollView { DiagramScrollView(frame: .zero) }
    func updateNSView(_ view: DiagramScrollView, context: Context) {
        view.canvas.configure(result, scale: scale, canvas: canvas, selected: selected, query: query)
        view.canvas.onNode = onNode
        view.onZoom = onZoom
        view.resizeCanvas()
    }
}

#else
import Foundation
@main struct UnsupportedApp { static func main() { print("Pareo App requires macOS.") } }
#endif
