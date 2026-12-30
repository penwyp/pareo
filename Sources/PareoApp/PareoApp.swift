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
            ReaderWindow(initialURL: CommandLine.arguments.dropFirst().first.flatMap { $0.hasPrefix("-") ? nil : URL(fileURLWithPath:$0) })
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
    @Published var showOutline = true
    @Published var search = false
    @Published private(set) var matches: [String] = []
    @Published private(set) var pinned: Block?
    private var matchRevision: UUID?
    private var matchIndex = -1
    private var job: Task<Void, Never>?
    private var generation = UUID()
    private var history: [URL] = []
    private let loader = DocumentLoader()
    func choose(using select: (() -> URL?)? = nil) {
        if let select { if let url=select() { open(url) };return }
        let picker = NSOpenPanel(); picker.allowsMultipleSelection = false; picker.canChooseDirectories = false
        if picker.runModal() == .OK, let url = picker.url { open(url) }
    }
    func toggleOutline() { showOutline.toggle() }
    func beginSearch() { search=true }
    func endSearch() { search=false;query="";matches=[];matchRevision=nil }
    func pin(_ block:Block?) { pinned=block }
    func navigate(_ id:String) { if document?.blocks.contains(where:{$0.id==id})==true {anchor=id} }
    func moveMatch(_ step:Int) {
        guard matchRevision==revision,!matches.isEmpty else{return}
        matchIndex=(matchIndex+step+matches.count)%matches.count
        navigate(matches[matchIndex])
    }
    func refreshSearch(debounce:Bool=true) async {
        let requested=query,doc=document,started=revision
        matches=[];matchRevision=nil;matchIndex = -1
        if requested.isEmpty{return}
        if debounce {try? await Task.sleep(for:.milliseconds(120))}
        if Task.isCancelled{return}
        let found=await Task.detached(priority:.userInitiated){doc?.matches(requested) ?? []}.value
        guard !Task.isCancelled,revision==started,query==requested else{return}
        matches=found;matchRevision=started;moveMatch(1)
    }
    enum LinkDisposition:Equatable { case handled, external, rejected }
    func follow(_ url:URL)->LinkDisposition {
        if url.isFileURL {
            var components=URLComponents(url:url,resolvingAgainstBaseURL:true)
            let fragment=components?.fragment;components?.fragment=nil
            guard let file=components?.url else{return .rejected}
            if file.standardizedFileURL==openURL?.standardizedFileURL,let fragment {
                guard let heading=document?.headings.first(where:{
                    $0.text.lowercased().split(whereSeparator:{$0.isWhitespace}).joined(separator:"-")==fragment
                }) else{return .rejected}
                navigate(heading.id);return .handled
            }
            open(file);return .handled
        }
        return ["https","http"].contains(url.scheme?.lowercased() ?? "") ? .external : .rejected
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
                if previous != url { query = "";pin(nil) }
                document = doc; openURL = url; revision = UUID()
                matches=[];matchRevision=nil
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
    private let initialURL:URL?
    init(model:ReaderModel = ReaderModel(),initialURL:URL?=nil) {
        _model = StateObject(wrappedValue:model);self.initialURL=initialURL
    }
    @AppStorage("pareo.paper") private var paper = Paper.system
    @AppStorage("pareo.font") private var font = 16.0
    @AppStorage("pareo.width") private var width = 1000.0
    @FocusState private var searching: Bool
    var body: some View {
        HStack(spacing: 0) {
            if model.showOutline, let document = model.document, !document.headings.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        Text("目录").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 5)
                        ForEach(document.headings) { heading in
                            Button { model.navigate(heading.id) } label: {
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
                if model.search {
                    HStack {
                        Image(systemName: "magnifyingglass")
                        TextField("查找文档", text: $model.query).textFieldStyle(.roundedBorder).focused($searching)
                            .onSubmit { model.moveMatch(1) }
                        Button(action: { model.moveMatch(-1) }) { Image(systemName: "chevron.up") }.help("上一个")
                        Button(action: { model.moveMatch(1) }) { Image(systemName: "chevron.down") }.help("下一个")
                        Button("完成") { model.endSearch() }
                    }.padding(12)
                    Divider()
                }
                if let doc = model.document {
                    GeometryReader { geometry in
                        if let pinned=model.pinned {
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
            switch model.follow(url) {
            case .handled: .handled
            case .external: .systemAction
            case .rejected: .discarded
            }
        })
        .preferredColorScheme(paper.scheme)
        .navigationTitle(model.openURL?.lastPathComponent ?? "Pareo")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { model.toggleOutline() } label: { Image(systemName: "sidebar.left") }
                    .help("目录 ⌘J").keyboardShortcut("j")
                Button { model.back() } label: { Image(systemName: "chevron.left") }.help("返回").keyboardShortcut("[")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.beginSearch(); searching = true } label: { Image(systemName: "magnifyingglass") }.keyboardShortcut("f")
                Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }.keyboardShortcut("r")
                Button { model.choose() } label: { Image(systemName: "folder") }.help("打开文档")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pareoOpen)) { _ in model.choose() }
        .onOpenURL { model.open($0) }
        .onAppear { if model.openURL==nil,let initialURL {model.open(initialURL)} }
        .task(id:model.query+model.revision.uuidString){await model.refreshSearch()}
        .task(id:model.openURL){if let url=model.openURL {await model.watch(url)}}
    }
    private func readerPane(_ doc: ReadingDocument) -> some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(doc.blocks) { block in
                        BlockView(block: block, document: doc, size: font, paper: paper, onPin: { model.pin(block) })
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
            HStack { Label("固定图形",systemImage:"pin.fill"); Spacer(); Button("取消固定") { model.pin(nil) } }
                .font(.caption).padding(.horizontal,12)
            ScrollView { DiagramCard(source:block.text).padding(10) }
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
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
            Text(attributed(block.runs)).font(.system(size: size)).lineSpacing(5)
                .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                .padding(.leading,12)
                .overlay(alignment:.leading) { Rectangle().fill(Color.accentColor.opacity(0.65)).frame(width:3) }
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
            if let path = run.link, let url = URL(string: path, relativeTo: path.hasPrefix("#") ? document.url : document.url?.deletingLastPathComponent()),
               ["https","http","file"].contains(url.scheme?.lowercased() ?? "") { text.link = url.absoluteURL }
            total += text
        }
        return total
    }
}

struct LocalImage: View {
    let url: URL?
    let alt: String
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image {
                Image(nsImage:image).resizable().scaledToFit()
                    .frame(maxWidth:min(1600,max(1,image.size.width)),maxHeight:800)
                    .frame(maxWidth:.infinity,alignment:.leading).accessibilityLabel(alt)
            }
            else { Label(alt+" · 图像不可用",systemImage:"photo").foregroundStyle(.secondary) }
        }.task(id:url) {
            image=await Self.thumbnail(url)
        }
    }
    @MainActor static func thumbnail(_ url:URL?) async -> NSImage? {
        guard let url else{return nil}
        let data=await Task.detached(priority:.utility){()->Data? in
            guard let n=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,n<=32*1024*1024,
                  let source=CGImageSourceCreateWithURL(url as CFURL,nil),
                  let thumb=CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:2048,
                    kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else{return nil}
            let output=NSMutableData()
            guard let writer=CGImageDestinationCreateWithData(output as CFMutableData,UTType.png.identifier as CFString,1,nil) else{return nil}
            CGImageDestinationAddImage(writer,thumb,nil)
            return CGImageDestinationFinalize(writer) ? output as Data:nil
        }.value
        if Task.isCancelled{return nil}
        return data.flatMap{NSImage(data:$0)}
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
@MainActor final class DiagramPresentation: ObservableObject {
    @Published var automatic=true
    @Published var widthBucket=1000
    @Published var selectedNode:String?
    @Published var result:DiagramResult?
    @Published var showSource=false
    @Published var expanded=false
    @Published var scale=1.0
    private let cache:DiagramCache
    init(cache:DiagramCache=DiagramCache.shared) { self.cache=cache }
    func zoom(_ delta:Double) {scale=max(0.875,min(4,scale+delta))}
    func fit() {if let w=result?.pageWidth,w>0 {scale=max(0.1,min(1,Double(widthBucket-30)/w))}}
    func actualSize() {scale=1}
    func toggleAutomatic() {automatic.toggle();selectedNode=nil}
    func toggleSource() {showSource.toggle()}
    func resize(_ width:Int) {widthBucket=max(256,width/128*128)}
    func select(_ id:String?) {selectedNode=id}
    func setExpanded(_ value:Bool) {expanded=value}
    func copy(_ source:String,to board:NSPasteboard = .general) {
        board.clearContents();board.setString(source,forType:.string)
    }
    func load(_ source:String,dark:Bool) async {
        let width=widthBucket,mode=automatic
        let value=await cache.render(source,dark:dark,width:width,automatic:mode)
        if !Task.isCancelled,width==widthBucket,mode==automatic {result=value}
    }
    var selected:FlowNode? {result?.nodes.first(where:{$0.id==selectedNode})}
}
struct DiagramCard: View {
    let source:String
    var onPin:(()->Void)?
    @StateObject private var state:DiagramPresentation
    @Environment(\.colorScheme) private var scheme
    init(source:String,onPin:(()->Void)?=nil,state:DiagramPresentation=DiagramPresentation()) {
        self.source=source;self.onPin=onPin;_state=StateObject(wrappedValue:state)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Label("Mermaid",systemImage:"point.3.connected.trianglepath.dotted").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button {state.zoom(-0.25)} label:{Image(systemName:"minus.magnifyingglass")}
                Button {state.zoom(0.25)} label:{Image(systemName:"plus.magnifyingglass")}
                Button(state.automatic ? "自动布局":"作者方向"){state.toggleAutomatic()}
                Button("适宽"){state.fit()}
                Button(state.showSource ? "图形":"源码"){state.toggleSource()}
                Menu {
                    Button("复制源码"){state.copy(source)}
                    Button("实际大小"){state.actualSize()}
                } label:{Image(systemName:"ellipsis.circle")}
                if let onPin {Button(action:onPin){Image(systemName:"pin")}.help("固定图形")}
                Button {state.setExpanded(true)} label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}
            }.buttonStyle(.borderless)
            if let result=state.result {
                if let data=result.data,!state.showSource {
                    NativePDF(data:data,scale:state.scale,selectedLabel:state.selected?.label,
                              nodes:result.nodes,geometryWidth:result.geometryWidth,geometryHeight:result.geometryHeight,
                              onNode:{state.select($0)}).frame(height:min(600,max(120,(result.pageHeight ?? 350)*state.scale+16)))
                } else {ScrollView(.horizontal){Text(source).font(.system(.body,design:.monospaced)).textSelection(.enabled)}}
                if !result.nodes.isEmpty {
                    HStack {
                        Picker("追踪节点",selection:$state.selectedNode){
                            Text("未选").tag(String?.none)
                            ForEach(result.nodes){n in Text(n.label).tag(Optional(n.id))}
                        }.frame(maxWidth:220)
                        if let node=state.selected {
                            Text("上游："+node.incoming.joined(separator:", ")+"  ·  下游："+node.outgoing.joined(separator:", "))
                                .font(.caption).textSelection(.enabled)
                        }
                    }
                }
                if !result.diagnostics.isEmpty {
                    Text(result.diagnostics.joined(separator:"\n")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } else {ProgressView().frame(maxWidth:.infinity,minHeight:100)}
        }.padding(12).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
        .onGeometryChange(for:Int.self,of:{Int($0.size.width)},action:{state.resize($0)})
        .task(id:"\(scheme == .dark):\(state.widthBucket):\(state.automatic):"+source){await state.load(source,dark:scheme == .dark)}
        .sheet(isPresented:$state.expanded){DiagramDetail(source:source,state:state)}
    }
}
struct DiagramDetail:View {
    let source:String
    @ObservedObject var state:DiagramPresentation
    var body:some View {
        VStack {
            HStack {Spacer();Button("关闭"){state.setExpanded(false)}.keyboardShortcut(.cancelAction)}
            if let data=state.result?.data {
                NativePDF(data:data,scale:state.scale,selectedLabel:state.selected?.label).frame(minWidth:650,minHeight:480)
            } else {ScrollView{Text(source).textSelection(.enabled)}}
        }.padding(16).frame(minWidth:700,minHeight:560)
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
            view.layoutDocumentView()
            view.needsLayout=true;view.needsDisplay=true
            view.documentView?.needsDisplay=true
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
    func nodeID(at point:CGPoint,pageBounds bounds:CGRect)->String? {
        guard let width=geometryWidth,let height=geometryHeight,width>0,height>0,bounds.width>0,bounds.height>0,
              abs(Double(bounds.width/bounds.height)-width/height)<0.03 else{return nil}
        let x=Double((point.x-bounds.minX)/bounds.width)*width
        let y=Double((bounds.maxY-point.y)/bounds.height)*height
        return nodes.first(where:{$0.frame?.contains(x:x,y:y)==true})?.id
    }
    override func mouseDown(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        if event.clickCount==1,let page=page(for:point,nearest:false),
           let id=nodeID(at:convert(point,to:page),pageBounds:page.bounds(for:.mediaBox)) {
            onNode?(id);return
        }
        super.mouseDown(with:event)
    }
}

#else
import Foundation
@main struct UnsupportedApp { static func main() { print("Pareo App requires macOS.") } }
#endif
