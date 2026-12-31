#if os(macOS)
import Testing
import Foundation
import AppKit
import SwiftUI
import PDFKit
@testable import PareoApp
import PareoCore
@MainActor @Suite(.serialized)
struct NativeTests {
    @Test(arguments: Paper.allCases)
    func themes(paper: Paper) throws {
        _ = NSApplication.shared
        let doc = Reader.parse("""
        # 中文 Title

        Paragraph **strong** and `code`.

        > A quote

        - Example

        | A | B |
        |---|---|
        | 1 | 2 |

        ---

        ```swift
        let x = 1
        ```
        """)
        let host = NSHostingView(rootView: VStack(alignment:.leading,spacing:18) {
            ForEach(doc.blocks) { BlockView(block:$0,document:doc,size:16,paper:paper) }
        }.frame(width:700).background(paper.background).foregroundStyle(paper.ink))
        host.frame = CGRect(x:0,y:0,width:700,height:800)
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:bitmap)
        #expect(bitmap.pixelsWide >= 700)
        #expect(bitmap.pixelsHigh >= 800)
        if let path=ProcessInfo.processInfo.environment["PAREO_RENDER_DIR"],let data=bitmap.representation(using:.png,properties:[:]) {
            let dir=URL(fileURLWithPath:path)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try data.write(to:dir.appendingPathComponent(paper.rawValue+".png"))
        }
        #expect(paper.scheme == nil || paper != .system)
    }
    @Test func reopenAndReload() async throws {
        let model = ReaderModel()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let a = root.appendingPathComponent("中文 a.md")
        let b = root.appendingPathComponent("b.md")
        try "# A\n\nAnchor".write(to:a,atomically:true,encoding:.utf8)
        try "# B".write(to:b,atomically:true,encoding:.utf8)
        model.open(a)
        try await wait(model)
        #expect(model.document?.headings.first?.text == "A")
        model.anchor = model.document?.blocks.last?.id
        let old = model.anchor
        try "New\n\n# A\n\nAnchor".write(to:a,atomically:true,encoding:.utf8)
        model.reload()
        try await wait(model)
        #expect(model.anchor == old)
        model.open(b); try await wait(model)
        #expect(model.document?.headings.first?.text == "B")
        model.back(); try await wait(model)
        #expect(model.document?.url == a)
        model.open(root.appendingPathComponent("missing.md"))
        try await wait(model)
        #expect(model.error != nil)
        #expect(model.openURL == a)
        #expect(model.document?.url == a)
        let revision=model.revision
        model.query="Anchor"
        try "# A\n\nAnchor moved".write(to:a,atomically:true,encoding:.utf8)
        model.reload();try await wait(model)
        #expect(model.revision != revision)
        #expect(model.query == "Anchor")
        #expect(model.document?.matches("Anchor") == model.document?.blocks.filter{$0.text.contains("Anchor")}.map(\.id))
        let large=root.appendingPathComponent("large.txt")
        try String(repeating:"x",count:10*1024*1024).write(to:large,atomically:true,encoding:.utf8)
        model.open(large)
        try await Task.sleep(for:.milliseconds(30))
        model.open(b);try await wait(model)
        #expect(model.openURL == b && model.document?.url == b)
        _ = NSApplication.shared
        let host=NSHostingView(rootView:ReaderWindow(model:model).frame(width:900,height:680))
        host.frame=CGRect(x:0,y:0,width:900,height:680)
        host.layoutSubtreeIfNeeded()
        let rep=try #require(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:rep)
        if let out=ProcessInfo.processInfo.environment["PAREO_RENDER_DIR"],let png=rep.representation(using:.png,properties:[:]) {
            let dir=URL(fileURLWithPath:out)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try png.write(to:dir.appendingPathComponent("ReaderWindow.png"))
        }
    }
    @Test func liveReaderStates() async throws {
        _ = NSApplication.shared
        let model=ReaderModel()
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let a=root.appendingPathComponent("guide.md"),b=root.appendingPathComponent("other.md")
        let source="""
        # Start

        needle first

        ## Section Two

        needle second

        ```mermaid
        flowchart TD
        A[Start] --> B[End]
        ```

        [relative](other.md) [section](#section-two)
        """
        try source.write(to:a,atomically:true,encoding:.utf8)
        try "# Other".write(to:b,atomically:true,encoding:.utf8)
        try await snapshot(ReaderSettings(),width:500,height:360,name:"settings")
        try await snapshot(ReaderWindow(model:model),width:900,height:680,name:"empty")
        model.choose(using:{nil});#expect(model.openURL==nil)
        model.choose(using:{a});try await wait(model)
        #expect(model.openURL==a)
        model.beginSearch();model.query="needle";await model.refreshSearch(debounce:false)
        #expect(model.matches.count==2)
        let first=model.anchor
        model.moveMatch(1);#expect(model.anchor != first)
        model.moveMatch(-1);#expect(model.anchor==first)
        try await snapshot(ReaderWindow(model:model),width:1120,height:780,name:"search")
        model.query = "e"; await model.refreshSearch(debounce: false)
        let total = source.lowercased().filter { $0 == "e" }.count
        let visibleHits = try #require(model.document).blocks.reduce(0) { $0 + $1.text.lowercased().filter { $0 == "e" }.count }
        #expect(visibleHits <= total && model.matchCount == "1 / \(visibleHits)")
        let firstHit = model.anchor
        model.moveMatch(1)
        #expect(model.anchor == firstHit && model.selection?.occurrence == 1)
        model.moveMatch(-1)
        model.moveMatch(-1)
        #expect(model.matchCount == "\(visibleHits) / \(visibleHits)")
        model.query="not found";await model.refreshSearch(debounce:false)
        #expect(model.matches.isEmpty)
        model.moveMatch(1);model.endSearch()
        #expect(!model.search && model.query.isEmpty)
        let url=try #require(URL(string:"#section-two",relativeTo:a)?.absoluteURL)
        #expect(model.follow(url) == .handled)
        #expect(model.anchor==model.document?.headings.last?.id)
        #expect(model.follow(URL(string:"https://example.com")!) == .external)
        #expect(model.follow(URL(string:"javascript:alert(1)")!) == .rejected)
        #expect(model.follow(URL(string:"#missing",relativeTo:a)!.absoluteURL) == .rejected)
        let diagram=try #require(model.document?.blocks.first(where:{$0.kind == .diagram}))
        model.pin(diagram)
        try await snapshot(ReaderWindow(model:model),width:1400,height:800,name:"pinned-wide")
        try await snapshot(ReaderWindow(model:model),width:920,height:660,name:"pinned-boundary")
        model.toggleOutline();#expect(!model.showOutline)
        try await snapshot(ReaderWindow(model:model),width:760,height:780,name:"pinned-narrow")
        model.pin(nil);model.toggleOutline()
        let watch=Task{await model.watch(a)}
        defer{watch.cancel()}
        try await Task.sleep(for:.milliseconds(100))
        try "# Refreshed\n\nnew needle".write(to:a,atomically:true,encoding:.utf8)
        for _ in 0..<120 {
            if model.document?.headings.first?.text=="Refreshed"{break}
            try await Task.sleep(for:.milliseconds(25))
        }
        #expect(model.document?.headings.first?.text=="Refreshed")
        model.open(root.appendingPathComponent("absent.md"));try await wait(model)
        try await snapshot(ReaderWindow(model:model),width:900,height:680,name:"error-with-document")
        #expect(model.openURL==a && model.error != nil)
        #expect(model.follow(b) == .handled);try await wait(model)
        #expect(model.document?.headings.first?.text=="Other")
        model.back();try await wait(model)
        #expect(model.document?.headings.first?.text=="Refreshed")
    }
    @Test func diagramPresentationAndDetails() async throws {
        let source="flowchart TD\nA[Start] --> B[End]"
        let state=DiagramPresentation(cache:DiagramCache())
        // Real component is mounted, and the very same presentation actions used
        // by its buttons/selection UI are exercised here.
        try await snapshot(DiagramCard(source:source,onPin:{},state:state),width:800,height:600,name:"diagram-normal")
        await state.load(source,dark:false)
        let value=try #require(state.result?.data)
        #expect(PDFDocument(data:value)?.pageCount==1)
        state.zoom(9);#expect(state.scale==4)
        state.zoom(-9);#expect(state.scale==0.15)
        state.resize(380);#expect(state.widthBucket==256)
        state.fit();#expect(state.scale<=1 && state.scale>=0.15)
        state.actualSize();#expect(state.scale==1)
        state.select("A");#expect(state.selected?.outgoing==["B"])
        try await snapshot(DiagramCard(source:source,onPin:{},state:state),width:700,height:500,name:"diagram-node")
        state.toggleSource();#expect(state.showSource)
        try await snapshot(DiagramCard(source:source,state:state),width:700,height:500,name:"diagram-source")
        state.toggleSource();state.toggleAutomatic();#expect(!state.automatic && state.selectedNode==nil)
        await state.load(source,dark:true)
        state.setExpanded(true);#expect(state.expanded)
        try await snapshot(DiagramDetail(source:source,state:state),width:760,height:600,name:"diagram-expanded")
        state.setExpanded(false)
        // AppKit can return nil despite its non-optional annotation in an isolated
        // process without a pasteboard server. CI requires the real round trip.
        let destination: NSPasteboard? = NSPasteboard(name: NSPasteboard.Name("pareo.test." + UUID().uuidString))
        let item = state.copy(source, to: destination)
        #expect(item.string(forType: .string) == source)
        if let board = destination {
            #expect(board.string(forType:.string)==source)
            board.clearContents()
            board.releaseGlobally()
        } else {
            #expect(ProcessInfo.processInfo.environment["CI"] == nil, "CI requires a named AppKit pasteboard")
        }
        let bad=DiagramPresentation(cache:DiagramCache())
        await bad.load("not a Mermaid diagram",dark:false)
        #expect(bad.result?.data==nil && bad.result?.diagnostics.isEmpty==false)
        try await snapshot(DiagramCard(source:"not a Mermaid diagram",state:bad),width:700,height:480,name:"diagram-diagnostic")
        try await snapshot(DiagramDetail(source:"not a Mermaid diagram",state:bad),width:760,height:600,name:"diagram-fallback-detail")
    }
    @Test func localImagesAndRichText() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let image=root.appendingPathComponent("thumbnail.png")
        let rep=try #require(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:8,pixelsHigh:8,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:NSColorSpaceName.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
        for x in 0..<8 {for y in 0..<8 {rep.setColor(NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1),atX:x,y:y)}}
        let png=try #require(rep.representation(using:NSBitmapImageRep.FileType.png,properties:[:]))
        try png.write(to:image)
        #expect(await LocalImage.thumbnail(image) != nil)
        let natural = try #require(await LocalImage.thumbnail(image))
        #expect(natural.size.width <= 8 && natural.size.height <= 8)
        let retina = root.appendingPathComponent("thumbnail@2x.png")
        try png.write(to: retina)
        #expect(await LocalImage.thumbnail(retina)?.size == CGSize(width: 4, height: 4))
        let shot = try await snapshot(LocalImage(url: image, alt: "sample", columnWidth: 280), width: 280, height: 100, name: "tiny-image")
        let blue = (0..<shot.pixelsWide).filter { x in
            guard let color = shot.colorAt(x: x, y: shot.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return false }
            return color.blueComponent > 0.8 && color.redComponent < 0.2
        }
        #expect(blue.count == shot.pixelsWide * 8 / 280)
        #expect(blue.first == (shot.pixelsWide - blue.count) / 2)
        #expect(await LocalImage.thumbnail(nil) == nil)
        #expect(await LocalImage.thumbnail(root.appendingPathComponent("missing.png")) == nil)
        let bad=root.appendingPathComponent("bad.png");try Data("not a png".utf8).write(to:bad)
        #expect(await LocalImage.thumbnail(bad)==nil)
        let oversized=root.appendingPathComponent("large.png")
        try Data([0]).write(to:oversized)
        let handle=try FileHandle(forWritingTo:oversized);try handle.truncate(atOffset:33*1024*1024);try handle.close()
        #expect(await LocalImage.thumbnail(oversized)==nil)
        let doc=Reader.parse("""
        # Heading

        **strong** *italic* ~~strike~~ `code` [link](https://example.com)

        ```swift
        let s = "text" // comment
        return 42
        ```

        ![sample](thumbnail.png)

        ![missing](bad.png)

        <div>literal</div>
        """,url:root.appendingPathComponent("guide.md"))
        try await snapshot(VStack{ForEach(doc.blocks){BlockView(block:$0,document:doc,size:17,paper:.solarizedLight)}},width:700,height:760,name:"rich-image")
        let plain=Reader.parse("plain text",kind:.plain)
        try await snapshot(BlockView(block:try #require(plain.blocks.first),document:plain,size:16,paper:.githubDark),width:700,height:320,name:"plain-block")
    }
    @Test func mappedPDFNode() async throws {
        _=NSApplication.shared
        let source="flowchart TD\nA[Start] --> B[End]"
        let result=await DiagramCache().render(source,dark:false)
        let bytes=try #require(result.data)
        let pdf=try #require(PDFDocument(data:bytes))
        let page=try #require(pdf.page(at:0))
        let bounds = page.bounds(for: .mediaBox)
        let transform = try #require(result.transform)
        #expect(abs(bounds.width - transform.canvasWidth) < 0.1)
        #expect(abs(bounds.height - transform.canvasHeight) < 0.1)
        let captioned = await DiagramCache().render("---\ntitle: A much wider caption for a short chart\n---\n" + source, dark: false)
        let shifted = try #require(captioned.transform)
        #expect(abs(shifted.canvasWidth - (captioned.pageWidth ?? 0)) < 0.1)
        #expect(abs(shifted.canvasHeight - (captioned.pageHeight ?? 0)) < 0.1)
        #expect(shifted.originY == transform.originY + 26 && shifted.originX > transform.originX)
        let view = DiagramCanvasView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
        let frame = try #require(result.nodes.first(where: { $0.id == "A" })?.frame)
        let point = CGPoint(x: (600 - bounds.width)/2 + transform.originX + (frame.x + frame.width/2)*transform.fitScale,
                            y: (400 - bounds.height)/2 + transform.originY + (frame.y + frame.height/2)*transform.fitScale)
        #expect(view.nodeID(at: point) == nil)
        view.configure(result, scale: 1, canvas: .white, selected: nil, query: "")
        #expect(view.nodeID(at: point) == "A")
        let offscreen = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: offscreen)
        #expect(inkBands(offscreen).count >= 2)
        #expect(view.nodeID(at: CGPoint(x: -100, y: -100)) == nil)
        var missing = result
        missing.transform = nil
        view.configure(missing, scale: 1, canvas: .white, selected: nil, query: "")
        #expect(view.nodeID(at: point) == nil)
    }
    @Test func mountedDiagramLayoutPreference() async throws {
        _ = NSApplication.shared
        let suite = "pareo.tests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = DiagramCache()
        let card = DiagramPresentation(cache: cache), pinned = DiagramPresentation(cache: cache)
        let explicit = DiagramPresentation(cache: cache, automatic: false)
        let source = "flowchart TD\nA[hello [1]] --> B"
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: HStack {
            DiagramCard(source: source, state: card)
            DiagramCard(source: source, state: pinned, fill: true)
            DiagramCard(source: source, state: explicit, options: DiagramOptions(layout: .author))
        }.defaultAppStorage(defaults))
        window.orderFrontRegardless()
        for mode in [DiagramLayoutMode.auto, .author, .auto] {
            defaults.set(mode.rawValue, forKey: "pareo.diagramLayout")
            let automatic = mode == .auto
            for state in [card, pinned] {
                for _ in 0..<100 {
                    if state.requested?.automatic == automatic && state.result?.repaired == automatic { break }
                    try await Task.sleep(for: .milliseconds(15))
                }
                #expect(state.automatic == automatic && state.selectedNode == nil)
                #expect(state.result?.repaired == automatic)
                if automatic { state.select("A") }
            }
            for _ in 0..<100 {
                if explicit.requested?.automatic == false && explicit.result?.repaired == false { break }
                try await Task.sleep(for: .milliseconds(15))
            }
            #expect(!explicit.automatic && explicit.requested?.automatic == false)
            #expect(explicit.result?.repaired == false)
        }
        let key = try #require(card.requested)
        let fresh = DiagramPresentation(cache: cache)
        #expect(fresh.result == nil && fresh.displayed(for: key)?.repaired == true)
    }

    @Test func symlinkTargetReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("real")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = folder.appendingPathComponent("document.md")
        let link = root.appendingPathComponent("link.md")
        try "# Start".write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let model = ReaderModel()
        model.open(link)
        try await wait(model)
        let watcher = Task { await model.watch(link) }
        defer { watcher.cancel() }
        try await Task.sleep(for: .milliseconds(150))
        for (i, atomic) in [false, true, false].enumerated() {
            try "# Edit \(i)".write(to: target, atomically: atomic, encoding: .utf8)
            for _ in 0..<100 {
                if model.document?.headings.first?.text == "Edit \(i)" { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(model.document?.headings.first?.text == "Edit \(i)")
            #expect(model.openURL == link && model.document?.url == link)
        }
    }

    @Test func tableSearchSelection() async throws {
        let doc = Reader.parse("| A | B |\n|---|---|\n| hit hit | x |\n| y | HIT **hit** |")
        let table = try #require(doc.blocks.first)
        let model = ReaderModel()
        model.document = doc
        model.query = " | "
        await model.refreshSearch(debounce: false)
        #expect(model.matches.isEmpty)
        model.query = "hit"
        await model.refreshSearch(debounce: false)
        #expect(model.matchCount == "1 / 4")
        model.moveMatch(-1)
        let paper = Paper.githubLight
        let view = BlockView(block: table, document: doc, size: 18, paper: paper,
                             columnWidth: 440, query: model.query, currentHit: model.selection?.occurrence)
        let active = try #require(view.tableSelection)
        #expect(active.row == 2 && active.column == 1 && active.occurrence == 1)
        let bitmap = try await snapshot(view.environment(\.colorScheme, .light).background(.white),
                                        width: 440, height: 170, name: "table-current-hit")
        // P3 and calibrated RGB shift the exact channels. Both hits are bright
        // yellow, but the current hit has much less blue than the normal hit.
        var currentPixels = 0, normalPixels = 0
        for x in (bitmap.pixelsWide / 2)..<bitmap.pixelsWide {
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                      c.redComponent > 0.85, c.greenComponent > 0.65,
                      c.greenComponent - c.blueComponent > 0.10 else { continue }
                if c.blueComponent < 0.50 { currentPixels += 1 }
                if c.blueComponent > 0.65 { normalPixels += 1 }
            }
        }
        #expect(currentPixels > 20 && normalPixels > 20)
    }

    @Test func reloadWithSelectionAndSearch() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("指南.md")
        let model = ReaderModel()
        let graph = "\n\n```mermaid\nflowchart TD\nA --> B\n```"
        let source = "# First\n\nneedle one\n\nneedle two\n\n## Location\n\nstay here" + graph
        try source.write(to: url, atomically: true, encoding: .utf8)
        model.open(url)
        try await wait(model)
        model.beginSearch()
        model.query = "needle"
        await model.refreshSearch(debounce: false)
        model.moveMatch(1)
        #expect(model.matchCount == "2 / 2")
        model.pin(model.document?.blocks.last)
        let pinned = try #require(model.pinned)
        let anchor = try #require(model.document?.blocks.first { $0.text == "stay here" }?.id)
        model.navigate(anchor)
        #expect(model.position.active == model.document?.headings.last?.id)
        try ("needle before\n\n" + source).write(to: url, atomically: true, encoding: .utf8)
        model.reload()
        try await wait(model)
        #expect(model.anchor == anchor && model.matchCount == "3 / 3")
        #expect(model.pinned?.id == pinned.id && model.pinned?.line == pinned.line + 2)
        var staleID = pinned
        staleID.id = "stale"
        model.pin(staleID)
        model.reload()
        try await wait(model)
        #expect(model.pinned?.id == pinned.id)

        let watcher = Task { await model.watch(url) }
        defer { watcher.cancel() }
        try await Task.sleep(for: .milliseconds(140))
        for (index, atomic) in [true, false, true, false].enumerated() {
            try "# Edit \(index)\n\nstay here".write(to: url, atomically: atomic, encoding: .utf8)
            for _ in 0..<100 {
                if model.document?.headings.first?.text == "Edit \(index)" { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            try await wait(model)
            #expect(model.document?.headings.first?.text == "Edit \(index)")
            #expect(model.anchor == anchor)
            #expect(model.pinned == nil)
            #expect(model.matchCount == "0 项")
        }
        let other = dir.appendingPathComponent("其他 文档.md")
        try "# 章节！\n\n# 章节！".write(to: other, atomically: true, encoding: .utf8)
        let target = try #require(Reader.resolveLink("其他 文档.md#章节-1", relativeTo: url))
        #expect(model.follow(target) == .handled)
        try await wait(model)
        #expect(model.openURL == other && model.anchor == model.document?.headings.last?.id)
    }

    @Test func concurrentPalettesAndScale() async throws {
        let cache = DiagramCache()
        let source = "flowchart LR\nA[Start] --> B[Middle]\nB --> C[End]\nD[Other] --> C"
        let rendered = await withTaskGroup(of: (DiagramPalette, DiagramResult).self) { group in
            for palette in DiagramPalette.allCases {
                for _ in 0..<3 {
                    group.addTask { (palette, await cache.render(source, dark: false, palette: palette)) }
                }
            }
            group.addTask { (.auto, await cache.render("flowchart TD\nX --> Y", dark: true)) }
            var values: [DiagramPalette: Set<Data>] = [:]
            for await (palette, result) in group {
                #expect(result.data != nil && result.nodes.allSatisfy { $0.frame != nil })
                if let data = result.data { values[palette, default: []].insert(data) }
            }
            return values
        }
        #expect(rendered.count == 5)
        #expect(rendered.values.allSatisfy { $0.count == 1 || $0.count == 2 })
        #expect(Set(rendered.values.flatMap { $0 }).count == 6)
        #expect(Set(DiagramPalette.allCases.map { $0.theme(dark: false).fingerprint }).count == 5)
        #expect(DiagramPalette.allCases.allSatisfy { !$0.title.isEmpty })
        let state = DiagramPresentation(cache: cache)
        await state.load(source, dark: false, palette: .jade)
        #expect(state.result?.data == rendered[.jade]?.first)
        state.select("C")
        #expect(state.trace == "上游 Start、Middle、Other  ·  下游 无")
        state.select("C")
        #expect(state.selected == nil)
        #expect(defaultReadingScale(availableWidth: 300, pageWidth: 100) == 1)
        #expect(defaultReadingScale(availableWidth: 900, pageWidth: 1000) == 0.9)
        #expect(defaultReadingScale(availableWidth: 100, pageWidth: 1000) == 0.875)
        #expect(defaultReadingScale(availableWidth: 100, pageWidth: 0) == 1)
        let chain = "flowchart LR\n" + (0..<35).map { "N\($0) --> N\($0+1)" }.joined(separator: "\n")
        state.toggleAutomatic()
        state.resize(800)
        await state.load(chain, dark: false)
        #expect(state.scale == 0.875)
        state.toggleFit()
        let fit = state.scale
        #expect(fit > 0.15 && fit < 0.875)
        state.zoom(-0.02)
        #expect(state.scale < fit)
        state.fit()
        state.toggleFit()
        #expect(state.scale == 0.875)
        let stale = Task { await state.load(chain + "\nN36 --> Last", dark: true, palette: .blue) }
        for _ in 0..<100 where state.requested?.palette != .blue { try await Task.sleep(for: .milliseconds(1)) }
        #expect(state.requested?.source.hasSuffix("Last") == true)
        await state.load(source, dark: false, palette: .ink)
        await stale.value
        #expect(state.result?.nodes.first?.label == "Start")
    }

    @Test func exactCanvasGeometry() async throws {
        let cache = DiagramCache()
        for count in [2, 55] {
            let source = "flowchart LR\n" + (0..<count).map { "N\($0) --> N\($0+1)" }.joined(separator: "\n")
            let result = await cache.render(source, dark: false, automatic: false)
            let transform = try #require(result.transform)
            #expect((count == 2) == (transform.fitScale == 1))
            #expect(abs((result.pageWidth ?? 0) - transform.canvasWidth) < 0.1)
            #expect(abs((result.pageHeight ?? 0) - transform.canvasHeight) < 0.1)
            let scroll = DiagramScrollView(frame: CGRect(x: 0, y: 0, width: 650, height: 300))
            for scale in [0.15, 1.0, 2.5] {
                scroll.canvas.configure(result, scale: scale, canvas: .white, selected: nil, query: "")
                scroll.resizeCanvas()
                let geometry = try #require(scroll.canvas.geometry)
                for node in result.nodes {
                    let frame = try #require(node.frame)
                    let box = geometry.rect(frame)
                    #expect(scroll.canvas.nodeID(at: CGPoint(x: box.midX, y: box.midY)) == node.id)
                    #expect(abs(box.width - frame.width * scale * transform.fitScale) < 0.0001)
                }
            }
            let invalid = DiagramGeometry(transform: transform, offset: .zero, scale: 0)
            #expect(invalid.nodeID(at: .zero, nodes: result.nodes) == nil)
        }
    }

    // Count bands containing actual glyphs rather than borders or backgrounds.
    private func inkBands(_ image: NSBitmapImageRep) -> [Range<Int>] {
        var bands: [Range<Int>] = []
        for y in 0..<image.pixelsHigh {
            var dark = 0
            for x in stride(from: 5, to: image.pixelsWide - 5, by: 2) {
                if let rgb = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                   rgb.alphaComponent > 0.8 && rgb.brightnessComponent < 0.55 {
                    dark += 1
                    if dark == 3 { break }
                }
            }
            if dark < 3 { continue }
            if let last = bands.last, y <= last.upperBound + 3 {
                bands[bands.count - 1] = last.lowerBound..<(y + 1)
            } else { bands.append(y..<(y + 1)) }
        }
        return bands
    }
    @Test func bodyRowsQuoteAndHighlight() async throws {
        let doc = Reader.parse("""
        | Column | Status |
        |---|---|
        | First body | Content |
        | Second body | Content | Additional column |
        | Third body | Content |
        | Last body | Content |

        > A short quotation
        """)
        let table = try #require(doc.blocks.first)
        let widths = BlockView.columnWidths(table.rows, width: 600, font: 15)
        #expect(widths.count == 3 && widths.last! > widths[1])
        #expect(abs(widths.reduce(0, +) - 600) < 0.01)
        let rows = BlockView(block: table, document: doc, size: 16, paper: .githubLight, columnWidth: 600, query: "body")
        let shot = try await snapshot(rows.foregroundStyle(.black).background(.white), width: 600, height: 340, name: "table-body")
        #expect(inkBands(shot).count == 5)
        let quote = BlockView(block: try #require(doc.blocks.last), document: doc, size: 16, paper: .githubLight)
        let host = NSHostingView(rootView: quote.frame(width: 600))
        #expect((30...70).contains(host.fittingSize.height))
        let bitmap = try await snapshot(quote.frame(width: 600, height: 500).background(.white),
                                        width: 600, height: 500, name: "quote-height")
        let bar = (0..<bitmap.pixelsHigh).filter { y in
            guard let rgb = bitmap.colorAt(x: 1, y: y)?.usingColorSpace(.sRGB) else { return false }
            return min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) < 0.8
        }
        let height = Double(bar.count) * 500 / Double(bitmap.pixelsHigh)
        #expect((30...70).contains(height))
        var rich = AttributedString("café CA")
        var end = AttributedString("FE")
        end.foregroundColor = .purple
        rich += end
        let highlightedText = highlighted(rich, query: "cafe")
        #expect(highlightedText.runs.filter { $0.backgroundColor != nil }.count == 3)
        let code = Reader.parse("```swift\n" + String(repeating: "let x = 42\n", count: 1250) + "```")
        let first = try #require(code.blocks.first)
        let codeView = BlockView(block: first, document: code, size: 16, paper: .githubLight)
        #expect(codeView.completeCode == String(repeating: "let x = 42\n", count: 1250))
    }

    @Test func styledVectorOnScreen() async throws {
        let example = """
        flowchart LR
            A["控制面地域与集群"] -->|确认来源和部署| B["账户"]
            B -->|account_id| C["Database"]
            C -->|database_id| D["Collection"]
            D -.->|完整 ID 在已知集合路由点查| E["分区及 replica_set"]
            E -.->|登记的 namespace 和 Pod 名| F["已核实的 Pod UID"]
            G["集群树 Pod 登记"] -->|确认逻辑集群成员| F
            H["Kubernetes Pod"] -->|UID 与调度节点名| F
            F -->|物理集群与 spec.nodeName| I["Kubernetes Node 及 InternalIP"]
            classDef source fill:#fff3cd,stroke:#b8860b,color:#222;
            classDef boundary fill:#ffe0b2,stroke:#ef6c00,color:#222;
            classDef terminal fill:#ffebee,stroke:#c62828,color:#222;
            class A,G,H source;
            class E,F boundary;
            class I terminal;
        """
        let doc = Reader.parse("```mermaid\n" + example + "\n```")
        let source = try #require(doc.blocks.first?.text)
        let state = DiagramPresentation(cache: DiagramCache())
        await state.load(source, dark: false)
        let result = try #require(state.result)
        #expect(result.data != nil && result.nodes.count == 9)
        #expect(result.diagnostics.count == 1 && result.nodes.allSatisfy { $0.frame != nil })
        let roots = try result.nodes.filter { $0.incoming.isEmpty }.map { try #require($0.frame).y }
        #expect(roots.count == 3 && roots.max()! - roots.min()! <= 2)
        let surface = DiagramSurface(result: result, scale: 1, canvas: .white, selected: nil, query: "",
                                     onNode: state.select, onZoom: state.zoom)
        let image = try await snapshot(surface, width: 980, height: 850, name: "resource-metadata")
        #expect(inkBands(image).count >= 6)
        state.select("E")
        #expect(state.trace?.contains("控制面地域与集群") == true && state.trace?.contains("Kubernetes Node") == true)
        try await snapshot(DiagramCard(source: source, state: state, query: "Pod").background(.white),
                           width: 980, height: 820, name: "resource-trace")
        let repaired = "flowchart TD\nA[hello [1]] --> B"
        await state.load(repaired, dark: false)
        #expect(state.result?.repaired == true && state.result?.data != nil)
        state.toggleAutomatic()
        await state.load(repaired, dark: false)
        #expect(state.result?.repaired == false && state.result?.data == nil)
    }

    @Test func canvasMouseAndPan() async throws {
        let state = DiagramPresentation(cache: DiagramCache(), automatic: false)
        let source = "flowchart LR\nA[Origin] --> B[Middle]\nB --> C[End]\nB --> A\nX[Alone]"
        await state.load(source, dark: false)
        let result = try #require(state.result)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 180),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let scroll = DiagramScrollView(frame: window.contentLayoutRect)
        window.contentView = scroll
        let canvas = scroll.canvas
        canvas.configure(result, scale: 2, canvas: .white, selected: "B", query: "Origin")
        canvas.onNode = state.select
        scroll.resizeCanvas()
        let geometry = try #require(canvas.geometry)
        let first = try #require(result.nodes.first?.frame)
        let box = geometry.rect(first)
        let center = canvas.convert(CGPoint(x: box.midX, y: box.midY), to: nil)
        func mouse(_ type: NSEvent.EventType, dx: CGFloat = 0) throws -> NSEvent {
            let event: NSEvent? = NSEvent.mouseEvent(with: type, location: CGPoint(x: center.x + dx, y: center.y),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)
            guard let event else { throw CocoaError(.coderInvalidValue) }
            return event
        }
        for expected in ["A", nil] {
            canvas.mouseDown(with: try mouse(.leftMouseDown))
            canvas.mouseUp(with: try mouse(.leftMouseUp))
            #expect(state.selectedNode == expected)
        }
        canvas.mouseDown(with: try mouse(.leftMouseDown))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, dx: -40))
        canvas.mouseUp(with: try mouse(.leftMouseUp, dx: -40))
        #expect(state.selectedNode == nil && canvas.visibleRect.minX > 0)

        final class OuterReader: NSResponder {
            var received = 0
            override func scrollWheel(with event: NSEvent) { received += 1 }
        }
        let reader = OuterReader()
        let parent = scroll.nextResponder
        scroll.nextResponder = reader
        defer { scroll.nextResponder = parent }
        canvas.configure(result, scale: 0.25, canvas: .white, selected: nil, query: "")
        scroll.resizeCanvas()
        scroll.onZoom = state.zoom
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                         wheel1: 5, wheel2: 0, wheel3: 0))
        wheel.flags = []
        scroll.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        #expect(reader.received == 1)
        let initial = state.scale
        wheel.flags = .maskCommand
        let precise = try #require(NSEvent(cgEvent: wheel))
        scroll.scrollWheel(with: precise)
        #expect(state.scale > initial && reader.received == 1)
        #expect(abs(state.scale - initial - precise.scrollingDeltaY * 0.005) < 0.0001)
        let mouseWheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                              wheel1: 1, wheel2: 0, wheel3: 0))
        mouseWheel.flags = .maskCommand
        let mouseEvent = try #require(NSEvent(cgEvent: mouseWheel))
        let before = state.scale
        scroll.scrollWheel(with: mouseEvent)
        #expect(abs(state.scale - before - mouseEvent.scrollingDeltaY * 0.12) < 0.0001)
    }

    @Test func cacheExpiryAndCapacity() async throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:dir)}
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let expired=dir.appendingPathComponent("expired.plist")
        try Data([0]).write(to:expired)
        try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-8*86400)],ofItemAtPath:expired.path)
        let oversized=dir.appendingPathComponent("too-big.plist")
        try Data([0]).write(to:oversized)
        let handle=try FileHandle(forWritingTo:oversized);try handle.truncate(atOffset:65*1024*1024);try handle.close()
        try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-3600)],ofItemAtPath:oversized.path)
        let cache=DiagramCache(directory:dir)
        #expect(await cache.render("flowchart TD\nA --> B",dark:false).data != nil)
        #expect(!FileManager.default.fileExists(atPath:expired.path))
        #expect(!FileManager.default.fileExists(atPath:oversized.path))
        for i in 0..<130 {let value=await cache.render("not a diagram \(i)",dark:false);#expect(value.data==nil)}
        await cache.clear()
        #expect(!FileManager.default.fileExists(atPath:dir.path))
    }
    @Test func compactQuote() throws {
        _=NSApplication.shared
        let doc=Reader.parse("> A single short quote.")
        let block=try #require(doc.blocks.first)
        let host=NSHostingView(rootView:BlockView(block:block,document:doc,size:16,paper:.githubLight).frame(width:700,alignment:.leading))
        let size=host.fittingSize
        #expect(size.height>0 && size.height<100)
    }
    // Reading a PDF page count or receiving a nonempty PDF is insufficient:
    // draw the actual native vector onto a white bitmap and assert visible
    // color variation. These images are not screenshots of a physical display.
    private func paintedPDF(_ bytes:Data,name:String) throws {
        let provider=try #require(CGDataProvider(data:bytes as CFData))
        let document=try #require(CGPDFDocument(provider))
        let page=try #require(document.page(at:1))
        let side=384
        let context=try #require(CGContext(data:nil,width:side,height:side,bitsPerComponent:8,bytesPerRow:side*4,
                                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        let bounds=CGRect(x:0,y:0,width:CGFloat(side),height:CGFloat(side))
        context.setFillColor(NSColor.white.cgColor);context.fill(bounds)
        context.saveGState()
        context.concatenate(page.getDrawingTransform(.mediaBox,rect:bounds.insetBy(dx:12,dy:12),rotate:0,preserveAspectRatio:true))
        context.drawPDFPage(page)
        context.restoreGState()
        let raw=try #require(context.data).assumingMemoryBound(to:UInt8.self)
        var colors=Set<UInt32>()
        for i in 0..<(side*side) {
            let index=i*4
            let color=UInt32(raw[index]/16)<<8 | UInt32(raw[index+1]/16)<<4 | UInt32(raw[index+2]/16)
            colors.insert(color)
        }
        #expect(colors.count>2)
        if let out=ProcessInfo.processInfo.environment["PAREO_RENDER_DIR"],let image=context.makeImage(),
           let png=NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) {
            let dir=URL(fileURLWithPath:out)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try png.write(to:dir.appendingPathComponent(name+".png"))
        }
    }
    @discardableResult private func snapshot<V:View>(_ view:V,width:CGFloat,height:CGFloat,name:String) async throws -> NSBitmapImageRep {
        _=NSApplication.shared
        let window=NSWindow(contentRect:CGRect(x:0,y:0,width:width,height:height),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let controller=NSHostingController(rootView:view.frame(width:width,height:height).background(Color(nsColor: .windowBackgroundColor)))
        window.contentViewController=controller
        window.setContentSize(NSSize(width:width,height:height))
        defer{window.orderOut(nil);window.close()}
        window.orderFrontRegardless()
        try await Task.sleep(for:.milliseconds(160))
        let host=controller.view
        host.layoutSubtreeIfNeeded()
        let bitmap=try #require(host.bitmapImageRepForCachingDisplay(in:host.bounds))
        host.cacheDisplay(in:host.bounds,to:bitmap)
        #expect(bitmap.pixelsWide>0 && bitmap.pixelsHigh>0)
        if let out=ProcessInfo.processInfo.environment["PAREO_RENDER_DIR"],let png=bitmap.representation(using:.png,properties:[:]){
            let dir=URL(fileURLWithPath:out)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try png.write(to:dir.appendingPathComponent(name+".png"))
        }
        return bitmap
    }
    private func wait(_ model:ReaderModel) async throws {
        for _ in 0..<200 where model.busy { try await Task.sleep(for:.milliseconds(20)) }
        #expect(!model.busy)
    }
    @Test(arguments:["architecture","block","c4","class","cynefin","er","eventmodeling","flowchart","gantt","gitgraph","ishikawa","journey","kanban","mindmap","packet","pie","quadrant","radar","requirement","sankey","sequence","state","swimlane","timeline","treemap","treeview","venn","wardley","xychart","zenuml"])
    func corpusVector(name:String) async throws {
        let root=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source=try String(contentsOf:root.appendingPathComponent("PareoCoreTests/Fixtures/"+name+".mmd"),encoding:.utf8)
        let review=Diagrams.review(source)
        let result=await DiagramCache().render(source,dark:false,automatic:false)
        if review.structuralLoss {
            #expect(result.data==nil && !result.diagnostics.isEmpty)
        } else {
            let data=try #require(result.data)
            let pdf=try #require(PDFDocument(data:data))
            #expect(pdf.pageCount==1)
            try paintedPDF(data,name:"vector-"+name)
        }
    }
    @Test(arguments: [false,true])
    func nativeVector(dark:Bool) async throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:dir)}
        let cache = DiagramCache(directory:dir)
        let source = "flowchart TD\nA[中文] --> B[End]"
        let cold = await cache.render(source,dark:dark)
        let bytes = try #require(cold.data)
        let pdf = try #require(PDFDocument(data:bytes))
        #expect(pdf.pageCount == 1)
        #expect((pdf.page(at:0)?.bounds(for:.mediaBox).width ?? 0) > 0)
        try paintedPDF(bytes,name:dark ? "vector-dark":"vector-light")
        let warm = await cache.render(source,dark:dark)
        #expect(warm.data == bytes)
        let restarted=DiagramCache(directory:dir)
        let persisted=await restarted.render(source,dark:dark)
        #expect(persisted.data == bytes)
        await restarted.clear()
        #expect(!FileManager.default.fileExists(atPath:dir.path))
        let broken = await cache.render("broken",dark:dark)
        #expect(broken.data == nil)
        #expect(!broken.diagnostics.isEmpty)
    }
}
#endif
