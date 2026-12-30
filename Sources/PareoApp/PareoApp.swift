#if os(macOS)
import SwiftUI
import AppKit
import PDFKit
import ImageIO
import CryptoKit
import UniformTypeIdentifiers
import PareoCore
import MermaidRender

@main struct PareoApp: App {
    var body: some Scene {
        WindowGroup {
            ReaderWindow()
                .frame(minWidth: 560, minHeight: 420)
        }
        .defaultSize(width: 1120, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开文档…") { NotificationCenter.default.post(name: .pareoOpen, object: nil) }
                    .keyboardShortcut("o")
            }
        }
        Settings { ReaderSettings() }
    }
}
extension Notification.Name { static let pareoOpen = Notification.Name("Pareo.Open") }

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
struct ReaderSettings: View {
    @AppStorage("pareo.paper") private var paper = Paper.system
    @AppStorage("pareo.font") private var font = 16.0
    @AppStorage("pareo.width") private var width = 1000.0
    var body: some View {
        Form {
            Picker("页面", selection: $paper) { ForEach(Paper.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            Slider(value: $font, in: 12...26, step: 1) { Text("正文 \(Int(font)) pt") }
            Button("清除图形缓存") { Task { await DiagramCache.shared.clear() } }
            Picker("阅读栏", selection: $width) {
                Text("紧凑").tag(760.0); Text("标准").tag(1000.0); Text("全宽").tag(0.0)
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
@MainActor final class ReaderModel: ObservableObject {
    @Published var document: ReadingDocument?
    @Published var error: String?
    @Published var busy = false
    @Published var anchor: String?
    @Published var openURL: URL?
    @Published var query = ""
    @Published private(set) var revision = UUID()
    private var job: Task<Void, Never>?
    private var generation = UUID()
    private var history: [URL] = []
    private let loader = DocumentLoader()
    func choose() {
        let picker = NSOpenPanel(); picker.allowsMultipleSelection = false; picker.canChooseDirectories = false
        if picker.runModal() == .OK, let url = picker.url { open(url) }
    }
    func back() { if let url = history.popLast() { open(url, remember: false) } }
    func open(_ url: URL, remember: Bool = true, preserve: Bool = false) {
        let old = anchor, line = document?.blocks.first(where: { $0.id == old })?.line
        let previous = openURL
        busy = true; error = nil; job?.cancel()
        let token = UUID(); generation = token
        job = Task {
            let parsed = await loader.load(url)
            guard !Task.isCancelled, generation == token else { return }
            busy = false
            switch parsed {
            case .success(let doc):
                if remember, let previous, previous != url { history.append(previous) }
                if previous != url { query = "" }
                document = doc; openURL = url; revision = UUID()
                anchor = preserve ? doc.restoreAnchor(old, line: line) : doc.blocks.first?.id
            case .failure(let failure): error = url.lastPathComponent + " · " + failure.localizedDescription
            }
        }
    }
    func reload() { if let url = openURL { open(url, remember: false, preserve: true) } }
    func watch(_ url: URL) async {
        func stamp() -> String? {
            guard let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            return "\(a[.modificationDate] ?? "")|\(a[.size] ?? "")|\(a[.systemFileNumber] ?? "")"
        }
        var previous = stamp()
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, url == openURL else { return }
            let now = stamp()
            if now != previous, now != nil, !busy { reload(); previous = now }
        }
    }
}
struct ReaderWindow: View {
    @StateObject private var model: ReaderModel
    init(model:ReaderModel = ReaderModel()) { _model = StateObject(wrappedValue:model) }
    @AppStorage("pareo.paper") private var paper = Paper.system
    @AppStorage("pareo.font") private var font = 16.0
    @AppStorage("pareo.width") private var width = 1000.0
    @State private var showOutline = true
    @State private var search = false
    @State private var matchIndex = 0
    @State private var matches: [String] = []
    @State private var matchRevision: UUID?
    @State private var pinned: Block?
    @FocusState private var searching: Bool
    var body: some View {
        HStack(spacing: 0) {
            if showOutline, let document = model.document, !document.headings.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        Text("目录").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 5)
                        ForEach(document.headings) { heading in
                            Button { model.anchor = heading.id } label: {
                                Text(heading.text).font(.system(size: 12, weight: heading.level <= 2 ? .semibold : .regular))
                                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, CGFloat(min(heading.level-1,5))*8).padding(.vertical,6)
                            }.buttonStyle(.plain)
                        }
                    }.padding(14)
                }.frame(width: 228).background(.regularMaterial)
                Divider()
            }
            VStack(spacing: 0) {
                if search {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("查找文档", text: $model.query).textFieldStyle(.roundedBorder).focused($searching)
                            .onSubmit { next(1) }
                        Button(action: { next(-1) }) { Image(systemName: "chevron.up") }.help("上一个")
                        Button(action: { next(1) }) { Image(systemName: "chevron.down") }.help("下一个")
                        Button("完成") { search = false; model.query = "" }
                    }.padding(12)
                    Divider()
                }
                if let doc = model.document {
                    GeometryReader { geometry in
                        if let pinned {
                            if geometry.size.width >= 920 {
                                HSplitView { readerPane(doc).frame(minWidth: 350); pinnedPane(pinned).frame(minWidth: 320) }
                            } else {
                                VSplitView { readerPane(doc).frame(minHeight: 220); pinnedPane(pinned).frame(minHeight: 180) }
                            }
                        } else { readerPane(doc) }
                    }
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
            if url.isFileURL {
                if let fragment=url.fragment, url.deletingLastPathComponent() == model.openURL?.deletingLastPathComponent(),
                   url.lastPathComponent == model.openURL?.lastPathComponent,
                   let heading=model.document?.headings.first(where:{slug($0.text)==fragment}) {
                    model.anchor=heading.id; return .handled
                }
                var clean=URLComponents(url:url,resolvingAgainstBaseURL:true); clean?.fragment=nil
                if let file=clean?.url { model.open(file); return .handled }
                return .discarded
            }
            return ["https","http"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded
        })
        .preferredColorScheme(paper.scheme)
        .navigationTitle(model.openURL?.lastPathComponent ?? "Pareo")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { showOutline.toggle() } label: { Image(systemName: "sidebar.left") }
                    .help("目录 ⌘J").keyboardShortcut("j")
                Button { model.back() } label: { Image(systemName: "chevron.left") }.help("返回").keyboardShortcut("[")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { search = true; searching = true } label: { Image(systemName: "magnifyingglass") }.keyboardShortcut("f")
                Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }.keyboardShortcut("r")
                Button { model.choose() } label: { Image(systemName: "folder") }.help("打开文档")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pareoOpen)) { _ in model.choose() }
        .onOpenURL { model.open($0) }
        .onAppear {
            if model.openURL == nil, let path = CommandLine.arguments.dropFirst().first, !path.hasPrefix("-") {
                model.open(URL(fileURLWithPath: path))
            }
        }
         .task(id: model.query + model.revision.uuidString) {
            let query = model.query, doc = model.document, revision=model.revision
            matches = []; matchRevision=nil
            if query.isEmpty { return }
            try? await Task.sleep(for: .milliseconds(120))
            if Task.isCancelled { return }
            let found = await Task.detached(priority: .userInitiated) { doc?.matches(query) ?? [] }.value
            guard !Task.isCancelled, revision == model.revision, query == model.query else { return }
            matches = found; matchRevision=revision; matchIndex = -1; next(1)
        }
        .onChange(of:model.openURL) { _,_ in pinned=nil }
        .task(id: model.openURL) { if let url = model.openURL { await model.watch(url) } }
    }
    private func slug(_ heading:String) -> String {
        heading.lowercased().split(whereSeparator:{ $0.isWhitespace }).joined(separator:"-")
    }
    private func readerPane(_ doc: ReadingDocument) -> some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(doc.blocks) { block in
                        BlockView(block: block, document: doc, size: font, paper: paper, onPin: { pinned = block })
                            .frame(maxWidth: .infinity, alignment: .leading).id(block.id)
                    }
                }.scrollTargetLayout()
                .frame(width: max(100,width == 0 ? geometry.size.width-48 : min(width,geometry.size.width-48)))
                .padding(.vertical,42).frame(maxWidth:.infinity)
            }.scrollPosition(id:$model.anchor,anchor:.top)
        }
    }
    private func pinnedPane(_ block: Block) -> some View {
        VStack(alignment:.leading,spacing:8) {
            HStack { Label("固定图形",systemImage:"pin.fill"); Spacer(); Button("取消固定") { pinned = nil } }
                .font(.caption).padding(.horizontal,12)
            ScrollView { DiagramCard(source:block.text).padding(10) }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func next(_ step: Int) {
        guard matchRevision == model.revision, !matches.isEmpty else { return }
        matchIndex = (matchIndex + step + matches.count) % matches.count
        model.anchor = matches[matchIndex]
    }
}
struct BlockView: View {
    let block: Block
    let document: ReadingDocument
    let size: Double
    let paper: Paper
    var onPin: (() -> Void)? = nil
    var body: some View {
        switch block.kind {
        case .heading:
            Text(attributed(block.runs)).font(.system(size: size + Double(max(0, 6-block.level))*4, weight: .semibold))
                .padding(.top, block.level < 3 ? 12 : 3).textSelection(.enabled)
        case .rule: Divider()
        case .code,.plain,.html:
            ScrollView(.horizontal) {
                Text(block.kind == .code ? codeText(block.text, language: block.info) : AttributedString(block.text)).font(.system(size: max(11,size-2), design: .monospaced)).fixedSize(horizontal: true, vertical: false)
                    .textSelection(.enabled).padding(14)
            }.frame(maxWidth: .infinity, alignment: .leading).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8))
        case .quote:
            HStack(alignment: .top, spacing: 12) {
                Rectangle().fill(Color.accentColor.opacity(0.65)).frame(width: 3)
                Text(attributed(block.runs)).font(.system(size: size)).textSelection(.enabled)
            }
        case .list,.prose:
            Text(attributed(block.runs)).font(.system(size: size)).lineSpacing(5)
                .padding(.leading, block.kind == .list ? CGFloat(min(8,block.level))*18 : 0).textSelection(.enabled)
        case .table:
            let columns = Array(repeating: GridItem(.fixed(180), spacing: 0), count: max(1,block.rows.first?.count ?? 1))
            ScrollView(.horizontal) {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 0) {
                    ForEach(Array(block.rows.enumerated()), id: \.offset) { row in
                        ForEach(Array(row.element.enumerated()), id: \.offset) { cell in
                            Text(attributed(cell.element)).font(.system(size: size-1, weight: row.offset == 0 ? .semibold : .regular))
                                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).padding(8)
                                .background(row.offset.isMultiple(of: 2) ? Color.primary.opacity(0.05) : Color.clear)
                                .overlay(alignment: .bottom) { Divider() }
                        }
                    }
                }
            }.background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8)).textSelection(.enabled)
        case .image:
            LocalImage(url: Reader.localImage(block.info,relativeTo:document.url), alt:block.text)
        case .diagram:
            DiagramCard(source: block.text, onPin: onPin)
        }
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
    private func attributed(_ runs: [Run]) -> AttributedString {
        var total = AttributedString()
        for run in runs {
            var text = AttributedString(run.text)
            if run.style.contains(.bold) { text.font = .system(size: size, weight: .semibold) }
            if run.style.contains(.italic) { text.font = .system(size: size).italic() }
            if run.style.contains(.code) { text.font = .system(size: size-1, design: .monospaced) }
            if run.style.contains(.strike) { text.strikethroughStyle = .single }
            if let path = run.link, let url = URL(string: path, relativeTo: document.url?.deletingLastPathComponent()),
               ["https","http","file"].contains(url.scheme?.lowercased() ?? "") { text.link = url.absoluteURL }
            total += text
        }
        return total
    }
}

private struct LocalImage: View {
    let url: URL?
    let alt: String
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage:image).resizable().scaledToFit().frame(maxHeight:800).accessibilityLabel(alt) }
            else { Label(alt+" · 图像不可用",systemImage:"photo").foregroundStyle(.secondary) }
        }.task(id:url) {
            guard let url else { return }
            let data = await Task.detached(priority:.utility) { () -> Data? in
                guard let n=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, n <= 32*1024*1024,
                      let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                      let thumb=CGImageSourceCreateThumbnailAtIndex(source,0,[
                        kCGImageSourceCreateThumbnailFromImageAlways:true,
                        kCGImageSourceThumbnailMaxPixelSize:2048,
                        kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else { return nil }
                let output=NSMutableData()
                guard let writer=CGImageDestinationCreateWithData(output as CFMutableData,UTType.png.identifier as CFString,1,nil) else{return nil}
                CGImageDestinationAddImage(writer,thumb,nil)
                return CGImageDestinationFinalize(writer) ? output as Data : nil
            }.value
            if !Task.isCancelled { image=data.flatMap{NSImage(data:$0)} }
        }
    }
}
struct DiagramResult: Sendable, Codable {
    let data: Data?
    let diagnostics: [String]
    let nodes: [FlowNode]
    var pageWidth: Double? = nil
    var pageHeight: Double? = nil
    var geometryWidth: Double? = nil
    var geometryHeight: Double? = nil
}
actor DiagramCache {
    static let shared = DiagramCache(directory:FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask).first?.appendingPathComponent("Pareo/Diagrams",isDirectory:true))
    private let directory:URL?
    init(directory:URL? = nil) { self.directory=directory }
    private var entries: [String: DiagramResult] = [:]
    private var order: [String] = []
    private var bytes = 0
    func render(_ source: String, dark: Bool, width: Int = 1000, automatic: Bool = true) -> DiagramResult {
        let key = "MermaidKit-2.13.0:layout-3:\(ProcessInfo.processInfo.operatingSystemVersionString):\(dark):\(width):\(automatic):" + source
        if let cached = entries[key] { return cached }
        let name = SHA256.hash(data:Data(key.utf8)).map{String(format:"%02x",$0)}.joined()+".plist"
        if let file=directory?.appendingPathComponent(name),
           let values=try? file.resourceValues(forKeys:[.contentModificationDateKey,.fileSizeKey]),
           let date=values.contentModificationDate, Date().timeIntervalSince(date)<7*86400,
           let count=values.fileSize, count <= 5*1024*1024,
           let bytes=try? Data(contentsOf:file),let value=try? PropertyListDecoder().decode(DiagramResult.self,from:bytes) {
            insert(value,key:key);return value
        }
        if Task.isCancelled { return .init(data: nil, diagnostics: [], nodes: []) }
        let review = Diagrams.review(source)
        let choice = Diagrams.layout(source,width:Double(width),automatic:automatic,measure:MermaidRenderer.textMeasurer)
        let pdf = review.structuralLoss ? nil : MermaidRenderer.pdfData(source:choice.source, theme: DiagramTheme(prefersDark: dark))
        var result = DiagramResult(data:pdf, diagnostics:review.messages+choice.diagnostics, nodes:choice.nodes)
        result.geometryWidth=choice.width;result.geometryHeight=choice.height
        if let pdf,let provider=CGDataProvider(data:pdf as CFData),
           let document=CGPDFDocument(provider),let page=document.page(at:1) {
            let box=page.getBoxRect(.mediaBox)
            result.pageWidth=Double(box.width);result.pageHeight=Double(box.height)
        }
        insert(result,key:key)
        if pdf != nil,let directory,let encoded=try? PropertyListEncoder().encode(result),encoded.count<=4*1024*1024 {
            do {
                try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
                try encoded.write(to:directory.appendingPathComponent(name),options:.atomic)
                pruneDisk(directory)
            } catch { /* cache failure never blocks reading */ }
        }
        return result
    }
    func clear() {
        entries.removeAll();order.removeAll();bytes=0
        if let directory { try? FileManager.default.removeItem(at:directory) }
    }
    private func insert(_ result:DiagramResult,key:String) {
        let cost = (result.data?.count ?? 0) + key.utf8.count
        if cost <= 4 * 1024 * 1024 {
            while bytes + cost > 32*1024*1024 || order.count >= 128 {
                guard !order.isEmpty else { break }
                let k = order.removeFirst(); bytes -= (entries.removeValue(forKey:k)?.data?.count ?? 0) + k.utf8.count
            }
            entries[key] = result; order.append(key); bytes += cost
        }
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
struct DiagramCard: View {
    let source: String
    var onPin: (() -> Void)? = nil
    @State private var automatic = true
    @State private var widthBucket = 1000
    @State private var selectedNode: String? = nil
    @Environment(\.colorScheme) private var scheme
    @State private var result: DiagramResult?
    @State private var showSource = false
    @State private var expanded = false
    @State private var scale = 1.0
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Mermaid", systemImage: "point.3.connected.trianglepath.dotted").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { scale = max(0.875,scale-0.25) } label: { Image(systemName: "minus.magnifyingglass") }
                Button { scale = min(4,scale+0.25) } label: { Image(systemName: "plus.magnifyingglass") }
                Button(automatic ? "自动布局" : "作者方向") { automatic.toggle() }
                Button("适宽") {
                    if let w=result?.pageWidth,w>0 {scale=max(0.1,min(1,Double(widthBucket-30)/w))}
                }
                Button(showSource ? "图形" : "源码") { showSource.toggle() }
                Menu {
                    Button("复制源码") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(source,forType:.string) }
                    Button("实际大小") { scale=1 }
                } label: { Image(systemName:"ellipsis.circle") }
                if let onPin { Button(action:onPin) { Image(systemName:"pin") }.help("固定图形") }
                Button { expanded = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
            }.buttonStyle(.borderless)
            if let result {
                if let data = result.data, !showSource {
                    NativePDF(data:data,scale:scale,selectedLabel:result.nodes.first(where:{$0.id==selectedNode})?.label,
                              nodes:result.nodes,geometryWidth:result.geometryWidth,geometryHeight:result.geometryHeight,
                              onNode:{ selectedNode=$0 }).frame(height:min(600,max(120,(result.pageHeight ?? 350)*scale+16)))
                } else { ScrollView(.horizontal) { Text(source).font(.system(.body, design: .monospaced)).textSelection(.enabled) } }
                if !result.nodes.isEmpty {
                    HStack {
                        Picker("追踪节点", selection:$selectedNode) {
                            Text("未选").tag(String?.none)
                            ForEach(result.nodes) { n in Text(n.label).tag(Optional(n.id)) }
                        }.frame(maxWidth:220)
                        if let node = result.nodes.first(where:{$0.id == selectedNode}) {
                            Text("上游："+node.incoming.joined(separator:", ")+"  ·  下游："+node.outgoing.joined(separator:", "))
                                .font(.caption).textSelection(.enabled)
                        }
                    }
                }
                if !result.diagnostics.isEmpty {
                    Text(result.diagnostics.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } else { ProgressView().frame(maxWidth: .infinity, minHeight: 100) }
        }.padding(12).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        .onGeometryChange(for:Int.self,of:{ max(256,Int($0.size.width)/128*128) },action:{ widthBucket = $0 })
        .task(id: "\(scheme == .dark):\(widthBucket):\(automatic):" + source) {
            let value = await DiagramCache.shared.render(source, dark:scheme == .dark,width:widthBucket,automatic:automatic)
            if !Task.isCancelled { result = value }
        }
        .sheet(isPresented: $expanded) {
            VStack {
                HStack { Spacer(); Button("关闭") { expanded = false }.keyboardShortcut(.cancelAction) }
                if let data = result?.data {
                    NativePDF(data: data, scale: scale).frame(minWidth: 650, minHeight: 480)
                } else { ScrollView { Text(source).textSelection(.enabled) } }
            }.padding(16).frame(minWidth: 700, minHeight: 560)
        }
    }
}
struct NativePDF: NSViewRepresentable {
    let data: Data
    let scale: Double
    var selectedLabel: String? = nil
    var nodes:[FlowNode]=[]
    var geometryWidth:Double?=nil
    var geometryHeight:Double?=nil
    var onNode:((String)->Void)?=nil
    func makeNSView(context: Context) -> ClickablePDF {
        let view = ClickablePDF(); view.displayMode = .singlePageContinuous; view.displaysPageBreaks = false
        view.autoScales = false; view.backgroundColor = .clear
        return view
    }
    func updateNSView(_ view: ClickablePDF, context: Context) {
        view.nodes=nodes;view.geometryWidth=geometryWidth;view.geometryHeight=geometryHeight;view.onNode=onNode
        if context.coordinator.data != data {
            view.document = PDFDocument(data: data); context.coordinator.data = data
        }
        view.minScaleFactor = 0.1; view.maxScaleFactor = 4
        if abs(view.scaleFactor - CGFloat(scale)) > 0.001 { view.scaleFactor = CGFloat(scale) }
        if context.coordinator.selectedLabel != selectedLabel {
            context.coordinator.selectedLabel=selectedLabel
            if let label=selectedLabel,let found=view.document?.findString(label,withOptions:.literal).first {
                view.setCurrentSelection(found,animate:true)
                view.go(to:found)
            } else { view.clearSelection() }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var data: Data?; var selectedLabel:String? }
}
@MainActor final class ClickablePDF: PDFView {
    var nodes:[FlowNode]=[]
    var geometryWidth:Double?
    var geometryHeight:Double?
    var onNode:((String)->Void)?
    override func mouseDown(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        if event.clickCount==1,let page=page(for:point,nearest:false),
           let width=geometryWidth,let height=geometryHeight,width>0,height>0 {
            let bounds=page.bounds(for:.mediaBox)
            if bounds.width>0,bounds.height>0,abs(Double(bounds.width/bounds.height)-width/height)<0.03 {
                let p=convert(point,to:page)
                let x=Double((p.x-bounds.minX)/bounds.width)*width
                let y=Double((bounds.maxY-p.y)/bounds.height)*height
                if let node=nodes.first(where:{$0.frame?.contains(x:x,y:y)==true}) {
                    onNode?(node.id);return
                }
            }
        }
        super.mouseDown(with:event)
    }
}

#else
import Foundation
@main struct UnsupportedApp { static func main() { print("Pareo App requires macOS.") } }
#endif
