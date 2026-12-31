#if os(macOS)
import AppKit
import SwiftUI
import Testing
import PareoCore
@testable import PareoApp

@MainActor @Suite(.serialized)
struct WaveBBlockTests {
    @Test func sharedColumnInRealWindow() async throws {
        _ = NSApplication.shared
        let suite = "pareo.column." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = ReaderModel(defaults: defaults, cache: DiagramCache())
        let document = Reader.parse("""
        # 标题
        ## 二级标题
        ### 三级标题
        #### 四级标题
        ##### 五级标题
        ###### 六级标题

        正文 Mixed-language 👋

        - 列表
          - 第二层

        > 引用文字

        ~~~swift
        let value = "\(String(repeating: "LongIdentifier", count: 36)) target"
        ~~~

        |\(String(repeating: "Account|", count: 20))
        |\(String(repeating: "---|", count: 20))
        |\(String(repeating: "A|", count: 19))target|

        ![替代文本](https://example.invalid/remote.png)

        ~~~mermaid
        flowchart LR
        A --> B
        ~~~

        <div>HTML</div>

        ---
        """)
        try #require(Set(document.blocks.map(\.kind)).count == 10)
        model.document = document
        model.position.index(document)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1280, height: 1600),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.close() }
        // A tall viewport keeps every probe mounted at once in the real lazy column.
        let controller = NSHostingController(rootView: ReaderWindow(model: model).frame(height: 1600))
        window.contentViewController = controller
        window.orderFrontRegardless()
        let host = controller.view
        func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            let found = (view as? T).map { [$0] } ?? []
            return found + view.subviews.flatMap { descendants(type, in: $0) }
        }
        func check(width: CGFloat, left: CGFloat, column: CGFloat) async throws {
            window.setContentSize(CGSize(width: width, height: 1600))
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let outer = try #require(model.scrollView)
            let canvas = try #require(outer.documentView)
            #expect(canvas.frame.width <= outer.contentSize.width + 1)
            let probes = descendants(BlockMarker.Probe.self, in: canvas)
            #expect(Set(probes.map(\.blockID)) == Set(document.blocks.map(\.id)))
            let expectedX = left + (width - left - column) / 2
            for view in probes {
                let frame = view.convert(view.bounds, to: host)
                #expect(abs(frame.minX - expectedX) <= 1, "块 \(view.blockID), \(frame)")
                #expect(abs(frame.maxX - expectedX - column) <= 1, "块 \(view.blockID), \(frame)")
                #expect(abs(frame.width - column) <= 1)
            }
            // Verify the oversized content actually survives inside local scrollers.
            let oversized = descendants(NSScrollView.self, in: canvas).filter {
                ($0.documentView?.frame.width ?? 0) > column + 100
            }
            #expect(oversized.count >= 2)
            for view in oversized {
                let frame = view.convert(view.bounds, to: host)
                #expect(abs(frame.minX - expectedX) <= 1 && abs(frame.width - column) <= 1)
            }
        }
        try await check(width: 1280, left: 0, column: 820)
        model.columnWidthOverride = .technical
        model.showSidebar = true
        try await check(width: 1280, left: 236, column: 980)
        model.columnWidthOverride = .full
        try await check(width: 560, left: 0, column: 520)
        let outer = try #require(model.scrollView)
        let canvas = try #require(outer.documentView)
        let origin = outer.documentVisibleRect.origin
        model.beginSearch()
        model.query = "target"
        for i in 0..<2 {
            if i > 0 { model.moveMatch(1) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while ContinuousClock.now < deadline {
                let panned = descendants(NSScrollView.self, in: canvas).filter { $0.documentVisibleRect.minX > 0 }
                if panned.count == i + 1 { break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let panned = descendants(NSScrollView.self, in: canvas).filter { $0.documentVisibleRect.minX > 0 }
            #expect(panned.count == i + 1)
            #expect(outer.documentVisibleRect.origin == origin)
        }
        model.endSearch()
        try await Task.sleep(for: .milliseconds(80))
        #expect(outer.documentVisibleRect.origin == origin)
        #expect(descendants(NSScrollView.self, in: canvas).filter { $0.documentVisibleRect.minX > 0 }.count == 2)
    }

    @Test func lineHeightsHeadingScaleAndCodeWrap() throws {
        _ = NSApplication.shared
        let doc = Reader.parse("""
        # 一
        ## 二
        ### 三
        #### 四
        ##### 五
        ###### 六

        正文 Mixed 👋

        ~~~yaml
        account: \(String(repeating: "test-long-id", count: 50))
        ~~~
        """)
        func view(_ block: Block, _ size: Double = 16) -> BlockView {
            BlockView(block: block, document: doc, size: size, paper: .solarizedLight, columnWidth: 520)
        }
        func height(_ content: BlockView) -> CGFloat {
            NSHostingView(rootView: content.frame(width: 520)).fittingSize.height
        }
        for (block, points) in zip(doc.blocks, [38.0, 32, 27, 24, 24, 24, 25]) {
            #expect(abs(height(view(block)) - points) <= 1)
        }
        for size in [12.0, 16, 20, 30] {
            let headings = doc.headings.map { view($0, size).headingSize }
            #expect(headings.count == 6 && headings.allSatisfy { (size...48).contains($0) })
        }
        var h1 = view(try #require(doc.headings.first))
        h1.narrow = true
        #expect(h1.headingSize == 26)
        var code = view(try #require(doc.blocks.last))
        let unwrappedHeight = height(code)
        code.codeWrap = true
        #expect(height(code) > unwrappedHeight + 21)
    }

    @Test func codeColorsAndInlineSearch() throws {
        let paper = Paper.tokyoNight
        let swift = paper.highlightedCode("func load(_ model: ReaderModel)", language: "swift")
        let yaml = paper.highlightedCode("key: 42", language: "yaml")
        #expect(swift.runs.contains { swift[$0.range].characters.elementsEqual("load") && $0.foregroundColor == paper.syntaxFunction })
        #expect(swift.runs.contains { swift[$0.range].characters.elementsEqual("ReaderModel") && $0.foregroundColor == paper.syntaxType })
        #expect(yaml.runs.first?.foregroundColor == paper.syntaxProperty)

        let doc = Reader.parse("`ReaderModel`")
        let block = try #require(doc.blocks.first)
        var view = BlockView(block: block, document: doc, size: 16, paper: paper)
        let code = view.attributed(block.runs)
        #expect(code.foregroundColor == paper.inlineCodeInk && code.backgroundColor == paper.inlineCodeBackground)
        view.query = "ReaderModel"
        let match = view.attributed(block.runs, current: 0)
        #expect(match.foregroundColor == paper.ink && match.backgroundColor == paper.searchCurrent)
    }

    @Test func currentMatchUsesSharedBoundariesAndVisibleUnderline() throws {
        let options = SearchOptions(caseSensitive: true, wholeWord: true)
        let doc = Reader.parse("😀 Hit Hitter hit **Hi**t")
        let block = try #require(doc.blocks.first)
        let groups = SearchGroup.find("Hit", in: doc, options: options)
        #expect(groups.first?.hits == 0..<2)
        for paper in Paper.lightThemes + Paper.darkThemes {
            let view = BlockView(block: block, document: doc, size: 16, paper: paper,
                                 query: "Hit", searchOptions: options)
            let result = view.attributed(block.runs, current: 1)
            let ordinary = result.runs.filter { $0.backgroundColor == paper.searchNormal }
            let active = result.runs.filter { $0.backgroundColor == paper.searchCurrent }
            #expect(ordinary.count == 1 && ordinary.first?.underlineStyle == nil)
            #expect(active.count == 2)
            #expect(active.allSatisfy { $0.underlineStyle != nil && $0.foregroundColor == paper.ink })
            #expect(active.map { String(result[$0.range].characters) }.joined() == "Hit")
        }
        let grid = Reader.parse("| 一 | 二 |\n|---|---|\n| hitter Hit | hit Hit |")
        let table = BlockView(block: try #require(grid.blocks.first), document: grid, size: 16,
                              paper: .githubLight, query: "Hit", searchOptions: options, currentHit: 1)
        let hit = try #require(table.tableSelection)
        #expect(hit.row == 1 && hit.column == 1 && hit.occurrence == 0)
    }
}
#endif
