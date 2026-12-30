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
        let host = NSHostingView(rootView: VStack {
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
