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
        state.zoom(-9);#expect(state.scale==0.875)
        state.resize(380);#expect(state.widthBucket==256)
        state.fit();#expect(state.scale<=1 && state.scale>=0.1)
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
        let board=NSPasteboard(name:NSPasteboard.Name("pareo.test."+UUID().uuidString))
        state.copy(source,to:board);#expect(board.string(forType:.string)==source)
        board.clearContents()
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
        let rep=try #require(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:160,pixelsHigh:96,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:NSColorSpaceName.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
        for x in 0..<160 {for y in 0..<96 {rep.setColor(x<80 ? NSColor.systemBlue:NSColor.systemTeal,atX:x,y:y)}}
        let png=try #require(rep.representation(using:NSBitmapImageRep.FileType.png,properties:[:]))
        try png.write(to:image)
        #expect(await LocalImage.thumbnail(image) != nil)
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
        try await snapshot(VStack{ForEach(doc.blocks){BlockView(block:$0,document:doc,size:17,paper:.warm)}},width:700,height:760,name:"rich-image")
        let plain=Reader.parse("plain text",kind:.plain)
        try await snapshot(BlockView(block:try #require(plain.blocks.first),document:plain,size:16,paper:.night),width:700,height:320,name:"plain-block")
    }
    @Test func mappedPDFNode() async throws {
        _=NSApplication.shared
        let source="flowchart TD\nA[Start] --> B[End]"
        let result=await DiagramCache().render(source,dark:false)
        let bytes=try #require(result.data)
        let pdf=try #require(PDFDocument(data:bytes))
        let page=try #require(pdf.page(at:0))
        let view=ClickablePDF(frame:CGRect(x:0,y:0,width:600,height:400))
        view.document=pdf;view.nodes=result.nodes
        view.geometryWidth=result.geometryWidth;view.geometryHeight=result.geometryHeight
        let bounds=page.bounds(for:.mediaBox)
        let width=try #require(result.geometryWidth),height=try #require(result.geometryHeight)
        let frame=try #require(result.nodes.first(where:{$0.id=="A"})?.frame)
        // Verify the mapper on the actual generated PDF's coordinate system.
        let point=CGPoint(x:bounds.minX+(frame.x+frame.width/2)/width*bounds.width,
                          y:bounds.maxY-(frame.y+frame.height/2)/height*bounds.height)
        if abs(Double(bounds.width/bounds.height)-width/height)<0.03 {
            #expect(view.nodeID(at:point,pageBounds:bounds)=="A")
        } else {#expect(view.nodeID(at:point,pageBounds:bounds)==nil)}
        #expect(view.nodeID(at:CGPoint(x:-100,y:-100),pageBounds:bounds)==nil)
        view.geometryWidth=nil
        #expect(view.nodeID(at:point,pageBounds:bounds)==nil)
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
        let host=NSHostingView(rootView:BlockView(block:block,document:doc,size:16,paper:.white).frame(width:700,alignment:.leading))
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
    private func snapshot<V:View>(_ view:V,width:CGFloat,height:CGFloat,name:String) async throws {
        _=NSApplication.shared
        let window=NSWindow(contentRect:CGRect(x:0,y:0,width:width,height:height),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let controller=NSHostingController(rootView:view.frame(width:width,height:height))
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
