import Foundation
import MermaidLayout
import Testing
@testable import PareoCore

struct ReaderTests {
    static let words = ["Storage", "中文技术文档", "日本語", "한글", "café", "👩🏽‍💻", "A-B.C", "e\u{301}"]
    @Test(arguments: Array(1...6), words)
    func headings(level: Int, word: String) {
        let doc = Reader.parse(String(repeating: "#", count: level) + " " + word + "\n\nBody")
        #expect(doc.headings.count == 1)
        #expect(doc.headings.first?.level == level)
        #expect(doc.headings.first?.text == word)
        #expect(doc.blocks.last?.text == "Body")
    }
    @Test(arguments: ["swift","json","bash","go","text",""], words)
    func fenced(language: String, word: String) {
        let literal = "let x = \"" + word + "\""
        let doc = Reader.parse("~~~" + language + "\n" + literal + "\n~~~\n\n# End")
        #expect(doc.blocks.first?.kind == .code)
        #expect(doc.blocks.first?.text.trimmingCharacters(in: .newlines) == literal)
        #expect(doc.blocks.first?.info == language)
        #expect(doc.headings.last?.text == "End")
    }
    @Test(arguments: ["**","*","~~","`"], words)
    func styles(mark: String, word: String) {
        let doc = Reader.parse(mark + word + mark)
        let style = doc.blocks.first?.runs.first?.style
        #expect(doc.blocks.first?.text == word)
        switch mark {
        case "**": #expect(style?.contains(.bold) == true)
        case "*": #expect(style?.contains(.italic) == true)
        case "~~": #expect(style?.contains(.strike) == true)
        default: #expect(style?.contains(.code) == true)
        }
    }
    @Test(arguments: ["- ","* ","+ ","7. ","- [x] ","- [ ] "], words)
    func list(marker:String, word:String) {
        let doc = Reader.parse(marker + word + "\n  continuation")
        #expect(doc.blocks.first?.kind == .list)
        #expect(doc.blocks.first?.text.contains(word) == true)
        #expect(doc.blocks.first?.text.contains("continuation") == true)
        if marker == "7. " { #expect(doc.blocks.first?.text.hasPrefix("7. ") == true) }
        if marker == "- [x] " { #expect(doc.blocks.first?.text.contains("☑") == true) }
        if marker == "- [ ] " { #expect(doc.blocks.first?.text.contains("☐") == true) }
    }
    @Test(arguments: words, [20, 21, 32, 48, 80, 101, 150, 240])
    func wrapUnicode(word:String, width:Int) {
        let input = String(repeating: word + " ",count: 100)
        let output = TerminalRenderer.wrap(input,width:width)
        #expect(output.replacingOccurrences(of:"\n",with:"") == input)
        for line in output.split(separator:"\n") { #expect(TerminalRenderer.columns(String(line)) <= width) }
    }
    @Test(arguments: [0, 1, 11999, 12000, 12001, 24001, 64000], ["a","文","🧠","\n"])
    func chunking(length:Int, fill:String) {
        let raw = String(repeating:fill,count:length)
        let doc = Reader.parse(raw,kind:.plain)
        #expect(doc.blocks.map(\.text).joined() == raw)
        #expect(doc.blocks.allSatisfy { $0.text.count <= 12000 })
        #expect(Set(doc.blocks.map(\.id)).count == doc.blocks.count)
    }
    @Test(arguments: words, [String.Encoding.utf8,.utf16,.utf16LittleEndian,.utf16BigEndian,.utf32])
    func encodings(word:String, encoding:String.Encoding) throws {
        var data = try #require(word.data(using:encoding))
        if encoding == .utf16LittleEndian { data = Data([255,254]) + data }
        if encoding == .utf16BigEndian { data = Data([254,255]) + data }
        #expect(try Reader.decode(data) == word)
    }
    @Test(arguments: words)
    func linksTablesImagesAndQuotes(word:String) {
        let doc = Reader.parse("""
        > \(word)

        [\(word)](https://example.com/a)

        | \(word) | B |
        |---|---|
        | 1 | 2 |

        ![\(word)](pic.png)

        ---
        """)
        #expect(doc.blocks.map(\.kind) == [.quote,.prose,.table,.image,.rule])
        #expect(doc.blocks[1].runs.first?.link == "https://example.com/a")
        #expect(doc.blocks[2].rows.count == 2)
        #expect(doc.blocks[3].info == "pic.png")
        let output = TerminalRenderer.render(doc,width:80)
        #expect(output.contains(word))
        #expect(output.contains("│"))
        #expect(output.contains("pic.png"))
    }
    @Test(arguments: ["TD","TB","LR","RL","BT"], words)
    func flowchart(direction:String, word:String) {
        let source = "flowchart " + direction + "\nA[\"" + word + "\"] --> B[End]"
        let doc = Reader.parse("```mermaid\n" + source + "\n```\n\n# Continue")
        #expect(doc.diagramCount == 1)
        let result = Diagrams.terminal(doc.blocks[0].text)
        #expect(result.contains(word))
        #expect(result.contains("End"))
        #expect(doc.headings.first?.text == "Continue")
    }
    @Test(arguments: ["md","markdown","MDOWN","mkd","mkdn","qmd","rmd","mdx"])
    func markdownKind(ext:String) { #expect(Reader.kind(for: URL(fileURLWithPath:"a."+ext)) == .markdown) }
    @Test(arguments: ["txt","go","swift","py","log","json","csv","xml",""])
    func plainKind(ext:String) { #expect(Reader.kind(for: URL(fileURLWithPath:"a."+ext)) == .plain) }
    @Test(arguments: ["mmd","mermaid","MMD"])
    func diagramKind(ext:String) { #expect(Reader.kind(for:URL(fileURLWithPath:"a."+ext)) == .diagram) }
    @Test func anchor() {
        let a = Reader.parse("# A\n\nHello\n\n# A")
        let b = Reader.parse("New\n\n# A\n\nHello\n\n# A")
        #expect(a.blocks[1].id == b.blocks[2].id)
        #expect(b.restoreAnchor(a.blocks[1].id,line:3) == b.blocks[2].id)
        #expect(a.headings[0].id != a.headings[1].id)
        #expect(b.matches("hello") == [b.blocks[2].id])
        #expect(b.matches("").isEmpty)
        #expect(b.restoreAnchor("missing",line:1) == b.blocks[0].id)
        #expect(b.restoreAnchor(nil,line:nil) == b.blocks[0].id)
        #expect(Reader.parse("").restoreAnchor(nil,line:1) == nil)
    }
    @Test func headingFragments() {
        #expect(Reader.headingSlug("  第一章：API_v2.0！  A-B\tCafé 🧭 ") == "第一章api_v20-a-b-café")
        let doc = Reader.parse("# 章节：API!\n\n## 章节API\n\n### 章节API\n\n# Title\n\n# Title-1\n\n# Title")
        #expect(doc.headingID(forFragment: "#%E7%AB%A0%E8%8A%82api") == doc.headings[0].id)
        #expect(doc.headingID(forFragment: "章节API-1") == doc.headings[1].id)
        #expect(doc.headingID(forFragment: "章节api-2") == doc.headings[2].id)
        #expect(doc.headingID(forFragment: "title-2") == doc.headings[5].id)
        #expect(doc.headingID(forFragment: "") == nil)
        #expect(doc.headingID(forFragment: "missing") == nil)
    }
    @Test func relativeLinks() throws {
        let file = URL(fileURLWithPath: "/tmp/本地 目录/README.md")
        #expect(Reader.resolveLink("中文 文档.md", relativeTo: file)?.path == "/tmp/本地 目录/中文 文档.md")
        let ipv6 = "http://[::1]:8080/a%20b"
        #expect(Reader.resolveLink(ipv6, relativeTo: file)?.absoluteString == ipv6)
        #expect(Reader.resolveLink("文 档.md#第 一章", relativeTo: file)?.fragment(percentEncoded: false) == "第 一章")
        #expect(Reader.localImage("图 片.png", relativeTo: URL(fileURLWithPath: "/README.md"))?.path == "/图 片.png")
        let link = try #require(Reader.resolveLink("子目录/a b.md#章节", relativeTo: file))
        #expect(link.path == "/tmp/本地 目录/子目录/a b.md")
        #expect(link.fragment(percentEncoded: false) == "章节")
        #expect(Reader.resolveLink("../外部%20文档.md", relativeTo: file)?.path == "/tmp/外部 文档.md")
        #expect(Reader.resolveLink("#标题", relativeTo: file)?.path == file.path)
        #expect(Reader.resolveLink("https://example.com/说明", relativeTo: nil)?.host == "example.com")
        #expect(Reader.resolveLink("file:///tmp/example.md", relativeTo: nil)?.isFileURL == true)
        for unsafe in ["", "JavaScript:alert(1)", "data:text/html,abc", "mailto:user@example.com"] {
            #expect(Reader.resolveLink(unsafe, relativeTo: file) == nil)
        }
        #expect(Reader.resolveLink("local.md", relativeTo: nil) == nil)
    }
    @Test func tableBodyCanExceedHeader() throws {
        let doc = Reader.parse("""
        | 资源 | ID |
        |---|---|
        | A\\|B | 2 | **额外列** | [文档](doc.md) |
        | C | 3 |
        """)
        let table = try #require(doc.blocks.first)
        try #require(table.rows.map(\.count) == [2, 4, 2])
        #expect(table.rows[1][0].first?.text == "A|B")
        #expect(table.rows[1][2].first?.style.contains(.bold) == true)
        #expect(table.rows[1][3].first?.link == "doc.md")
        #expect(doc.matches("额外列") == [table.id])
        #expect(doc.matches(" | ").isEmpty)
        #expect(doc.matches("2 | 额外列").isEmpty)
        #expect(doc.matches("|") == [table.id]) // The literal pipe in A|B remains searchable.
    }
    @Test func tableEscapesAndLimits() throws {
        let markdown = [
            "| A | B |", "|---|---|",
            #"| 中 | slash \\| **extra** |"#,
            #"| one \| two | three \\\| four | last |"#,
            #"no | outer | slash \\| next"#,
            "| normal | row |   ",
            "|" + String(repeating: "value|", count: 257)
        ].joined(separator: "\r\n")
        let table = try #require(Reader.parse(markdown).blocks.first)
        try #require(table.rows.map(\.count) == [2, 3, 3, 4, 2, 2])
        #expect(table.rows[1][1].first?.text == "slash \\")
        #expect(table.rows[1][2].first == Run("extra", style: .bold))
        #expect(table.rows[2][1].first?.text == #"three \| four"#)
        #expect(table.rows[3][2].first?.text == "slash \\")
        #expect(table.rows[3][3].first?.text == "next")
    }
    @Test func rawAndBinary() throws {
        #expect(throws: DocumentError.self) { try Reader.decode(Data([65,0,66])) }
        #expect(try Reader.decode(Data([0xEF,0xBB,0xBF,65])) == "A")
        #expect(try Reader.decode(Data([0xFF])) == "�")
        #expect(Reader.parse("<script>no</script>").blocks.first?.kind == .html)
        #expect(TerminalRenderer.safe("x\u{1B}]52;c;Y\u{7}z") == "x]52;c;Yz")
    }
    @Test(arguments: ["../private.png","/etc/foo.png","https://example.com/p.png","//host/a.png","%2e%2e/private.png","a.svg","", "file:///tmp/foo.png"])
    func blockedImages(path:String) {
        #expect(Reader.localImage(path,relativeTo:URL(fileURLWithPath:"/tmp/doc/README.md")) == nil)
    }
    @Test func fileAndImage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let file = dir.appendingPathComponent("中文 空格.md")
        try Data("# Title".utf8).write(to:file)
        #expect(try Reader.read(file).headings.first?.text == "Title")
        #expect(try Reader.read(file,force:.plain).blocks.first?.text == "# Title")
        #expect(throws: DocumentError.self) { try Reader.read(dir) }
        #expect(Reader.localImage("a%20b.png",relativeTo:file)?.lastPathComponent == "a b.png")
        #expect(Reader.localImage("a.png",relativeTo:nil) == nil)
        #expect(Reader.kind(for:nil) == .markdown)
    }
    @Test func options() throws {
        let o = try TerminalOptions.parse(["--graphics","--app","--print","--theme","dark","--no-color","--width","120","--plain","--","-file"])
        #expect(o.graphics && o.app && o.printOnly && o.noColor && o.theme == .dark && o.width == 120 && o.path == "-file" && o.force == .plain)
        #expect(try TerminalOptions.parse(["--markdown","-"]).force == .markdown)
        #expect(try TerminalOptions.parse(["--help","--version"]).help)
        for bad in [["--theme"],["--width","2"],["--bad"],["a","b"]] {
            #expect(throws: TerminalOptions.ArgumentError.self) { try TerminalOptions.parse(bad) }
        }
    }
    @Test func fallback() {
        let bad = "unsupported\nX --> Y"
        #expect(Diagrams.review(bad).structuralLoss)
        #expect(Diagrams.terminal(bad).contains(bad))
        #expect(Diagrams.review(String(repeating:"x", count:512001)).structuralLoss)
        let doc = Reader.parse("sequenceDiagram\nA->>B: Hello",kind:.diagram)
        #expect(doc.diagramCount == 1)
        #expect(TerminalRenderer.render(doc,width:90).contains("Hello"))
    }
}

@Suite(.serialized)
struct LargeDocumentTests {
    @Test func tenMegabytePlain() {
        let raw = String(repeating:"x",count:10*1024*1024)
        let doc = Reader.parse(raw,kind:.plain)
        #expect(doc.byteCount == 10*1024*1024)
        #expect(doc.blocks.reduce(0) { $0+$1.text.utf8.count } == doc.byteCount)
    }
    @Test func tenMegabyteMarkdown() {
        let paragraph = "# Storage\n\n" + String(repeating:"0123456789",count:1000) + "\n\n"
        let input = String(repeating:paragraph,count:1047)
        let doc = Reader.parse(input)
        #expect(doc.byteCount > 10_000_000)
        #expect(doc.headings.count == 1047)
        #expect(doc.blocks.last?.text.hasSuffix("0123456789") == true)
    }
    @Test func nearTenMiBChineseMixed() {
        let section = "# 中文技术文档\n\n" + String(repeating:"数据写入延迟与资源管理 mixed emoji 🧠",count:260) + "\n\n"
        let n = (10*1024*1024)/section.utf8.count
        let source = String(repeating:section,count:n)
        let doc = Reader.parse(source)
        #expect(doc.byteCount <= 10*1024*1024)
        #expect(doc.byteCount > 10_000_000)
        #expect(doc.headings.count == n)
        let output = TerminalRenderer.render(doc,width:120)
        #expect(output.contains("中文技术文档"))
        #expect(output.contains("mixed emoji"))
        #expect(output.components(separatedBy:"🧠").count-1 == n*260)
    }
}

struct SyntaxTests {
    @Test(arguments: ["swift","go","python","py","sh","json","bash","sql"],["let x = 42 // comment","'中文'","\"escaped\\\" string\"","if x > 10","SELECT * FROM A","# comment","const _x = 1.2",""])
    func lexicalCoverage(lang:String,source:String) {
        let tokens = Syntax.tokens(source,language:lang)
        #expect(tokens.map(\.text).joined() == source)
        #expect(tokens.allSatisfy { !$0.text.isEmpty })
    }
    @Test func significantTokens() {
        let tokens = Syntax.tokens("let x = 42 // comment",language:"swift")
        #expect(tokens.contains(.init(kind:.keyword,text:"let")))
        #expect(tokens.contains(.init(kind:.number,text:"42")))
        #expect(tokens.contains(.init(kind:.comment,text:"// comment")))
        #expect(Syntax.tokens("let x",language:"").first?.kind == .plain)
    }
    @Test func identifiersAndBlockComments() {
        let source = "@MainActor func run(_ x: ReaderModel) -> NSView /* 文\n*/ { String HTTP SELECT if(x) } /* end*"
        let tokens = Syntax.tokens(source, language: "swift")
        #expect(tokens.map(\.text).joined() == source)
        #expect(tokens.allSatisfy { !$0.text.isEmpty })
        #expect(tokens.filter { $0.kind == .type }.map(\.text) == ["@MainActor", "ReaderModel", "NSView", "String"])
        #expect(tokens.filter { $0.kind == .function }.map(\.text) == ["run"])
        #expect(tokens.contains(.init(kind: .plain, text: "HTTP")))
        #expect(tokens.contains(.init(kind: .keyword, text: "SELECT")))
        #expect(tokens.filter { $0.kind == .comment }.map(\.text) == ["/* 文\n*/", "/* end*"])
        #expect(Syntax.tokens("", language: "text").isEmpty)
        #expect(Syntax.tokens("", language: "").isEmpty)
    }
    @Test(arguments: ["json", "yaml", "yml", "toml"])
    func propertyKeys(_ language: String) {
        let source = #"{"🦊": "value", user-id: 42, true: 'data', "literal" : 0}"#
        let tokens = Syntax.tokens(source, language: language)
        #expect(tokens.map(\.text).joined() == source)
        #expect(tokens.allSatisfy { !$0.text.isEmpty })
        let expected = language == "json" ? [#""🦊""#, "user-id", "true", #""literal""#] : [#""🦊""#]
        #expect(tokens.filter { $0.kind == .property }.map(\.text) == expected)
        #expect(tokens.filter { $0.kind == .plain && $0.text == ":" }.count == 4)
    }
    @Test(arguments: ["yaml", "yml", "toml"])
    func bareKeysAndURLValues(_ language: String) {
        let source = "evidence: https://example.invalid/path\n  - user-id: 42\n\tactive: true"
        let tokens = Syntax.tokens(source, language: language)
        #expect(tokens.map(\.text).joined() == source)
        #expect(tokens.filter { $0.kind == .property }.map(\.text) == ["evidence", "user-id", "active"])
        #expect(tokens.contains(.init(kind: .plain, text: "https")))
        #expect(!tokens.contains { $0.kind == .comment })
    }
    @Test(arguments: ["python", "py", "bash", "sh", "ruby"])
    func doubleSlashIsNotAHashComment(_ language: String) {
        let source = "x = a // b # result"
        let tokens = Syntax.tokens(source, language: language)
        #expect(tokens.map(\.text).joined() == source)
        #expect(tokens.filter { $0.kind == .comment }.map(\.text) == ["# result"])
    }
    @Test func plainPrintExact() {
        let raw = String(repeating:"中文\n",count:13000)
        #expect(TerminalRenderer.render(Reader.parse(raw,kind:.plain),width:80) == raw)
        #expect(TerminalRenderer.render(Reader.parse("# Bold"),width:80,color:true).contains("\u{1B}["))
    }
}
struct LayoutTests {
    @Test(arguments: ["TD","LR"], [320.0,760.0,1000.0,1440.0])
    func respectsFlow(direction:String,width:Double) {
        let source = "flowchart "+direction+"\nA[Source] --> B[Middle]\nB --> D[End]\nC[Other] --> D"
        let choice = Diagrams.layout(source,width:width)
        #expect(choice.nodes.count == 4)
        #expect(choice.nodes.first{$0.id=="D"}?.incoming == ["B","C"])
        #expect(choice.source.contains("Source"))
        #expect(choice.width != nil && choice.height != nil)
        let frame=choice.nodes.first{$0.id=="A"}?.frame
        #expect(frame != nil)
        #expect(frame?.contains(x:(frame?.x ?? 0)+1,y:(frame?.y ?? 0)+1)==true)
        #expect(frame?.contains(x:-1,y:-1)==false)
        let original = Diagrams.layout(source,width:width,automatic:false)
        #expect(original.source == source)
        #expect(!original.automatic)
    }
    @Test(arguments:["flowchart TD\nA --> B\nB --> A", "flowchart TD\nsubgraph x\nA --> B\nend", "flowchart TD\nA --> B\nA --> C", "broken"])
    func noSpeculativeTransform(source:String) {
        #expect(Diagrams.layout(source,width:400).source == source)
    }
}

struct ExtremeTests {
    @Test(arguments:["e\u{301}","👩🏽‍💻","🇨🇳","❤️","文\u{FE0F}","한글","\u{1100}\u{1161}"],[7,20,40])
    func noGraphemeLoss(s:String,width:Int) {
        let text=String(repeating:s+" ",count:30)
        let wrapped=TerminalRenderer.wrap(text,width:width)
        #expect(wrapped.replacingOccurrences(of:"\n",with:"")==text)
        #expect(wrapped.split(separator:"\n").allSatisfy{TerminalRenderer.columns(String($0))<=width})
    }
    @Test func nestingAndMalformedFence() {
        let nested = Reader.parse("> Quote\n>\n> - A\n>   - B\n\n~~~mermaid\nnot a diagram\n~~~\n\n# End")
        #expect(nested.headings.last?.text=="End")
        #expect(nested.diagramCount==1)
        #expect(TerminalRenderer.render(nested,width:80).contains("not a diagram"))
    }
}

@Test func graphicOverrideOnlyForDiagrams() {
    let doc=Reader.parse("flowchart TD\nA --> B",kind:.diagram)
    #expect(TerminalRenderer.render(doc,width:80,diagramRenderer:{_ in "rendered"}) == "rendered")
    #expect(TerminalRenderer.render(doc,width:80,diagramRenderer:{_ in nil}).contains("A"))
}

struct DiagramCorpusTests {
    static let labels = [
        "architecture": "Per-type parsers", "block": "Fenced source", "c4": "Document Author",
        "class": "MermaidParser", "cynefin": "Fixed grids", "er": "typeName",
        "eventmodeling": "MermaidView", "flowchart": "Typed model", "gantt": "Extract engine",
        "gitgraph": "engine extracted", "ishikawa": "Parsing", "journey": "Discovery",
        "kanban": "MK-101", "mindmap": "Input caps", "packet": "Source Port",
        "pie": "Layout engines", "quadrant": "Plan carefully", "radar": "Type Coverage",
        "requirement": "engine_quality", "sankey": "Flowchart sources", "sequence": "cache hit",
        "state": "SourceEdited", "swimlane": "Fenced block", "timeline": "2026 Q1",
        "treemap": "MermaidLayout", "treeview": "Package.swift", "venn": "Lint corpus",
        "wardley": "MermaidView", "xychart": "22.4", "zenuml": "EditorView"
    ]
    @Test(arguments: labels.keys.sorted())
    func referenceType(name:String) throws {
        let url=try #require(Bundle.module.url(forResource:name,withExtension:"mmd",subdirectory:"Fixtures"))
        let source=try String(contentsOf:url,encoding:.utf8)
        let doc=Reader.parse(source,kind:.diagram)
        let review=Diagrams.review(source)
        #expect(review.description != nil)
        if review.structuralLoss { #expect(!review.messages.isEmpty) }
        #expect(doc.diagramCount == 1)
        let output = TerminalRenderer.render(doc, width: 100)
        let label = try #require(Self.labels[name])
        #expect(output.contains(label))
        #expect(maxColumns(output) <= 100)
        if ["flowchart", "sequence", "state", "er", "class"].contains(name) {
            #expect(!output.contains(String(source.prefix(while: { !$0.isNewline }))))
            #expect(!output.contains("已忽略"))
        }
        #expect(maxColumns(TerminalRenderer.render(doc, width: 32)) <= 32)
    }
}

struct TerminalLayoutTests {
    @Test func multiDiagramOrder() {
        let parts = (0..<11).map { "## Test \($0)\n\n```mermaid\nflowchart LR\nA[Test \($0)] --> B\n```\n" }
        let doc = Reader.parse(parts.joined(separator: "\n"))
        let expected = parts.map { TerminalRenderer.render(Reader.parse($0), width: 80) }.joined(separator: "\n\n")
        #expect(TerminalRenderer.render(doc, width: 80) == expected)
    }
    @Test(arguments: ["Storage service Backend RID path/to/file", "中文 说明 Backend RID 与路径 api/v1",
                      "👩🏽‍💻 说明 Backend RID  a\tb", "Backend\u{3000}RID    后台"])
    func keepWords(_ text: String) {
        let wrapped = TerminalRenderer.wrap(text, width: 12)
        #expect(wrapped.replacingOccurrences(of: "\n", with: "") == text)
        #expect(wrapped.contains("Backend") && wrapped.contains("RID"))
        #expect(wrapped.split(separator: "\n").allSatisfy { TerminalRenderer.columns(String($0)) <= 12 })
    }

    @Test func hardBreaksAndLongTokens() {
        #expect(TerminalRenderer.wrap("ab cd\n0123456789", width: 5) == "ab cd\n01234\n56789")
        #expect(TerminalRenderer.wrap("abc defghi", width: 7) == "abc \ndefghi")
        #expect(TerminalRenderer.wrap("x \t中文 日本語", width: 6) == "x \t\n中文 \n日本語")
        let paragraph = String(repeating: "one two three Backend RID ", count: 510) + "end"
        #expect(TerminalRenderer.render(Reader.parse(paragraph), width: 31) == TerminalRenderer.wrap(paragraph, width: 31))
    }

    @Test func widthAndColor() {
        let doc = Reader.parse("""
        # **Title**

        > **Backend** *RID* `code` ~~gone~~ **abcdefghijklmnopqrstuvw**

        - **one** two

        ---

        ```swift
        let x = 1
        ```

        | Service | Status |
        |---|---|
        | **Backend** | pending pending pending pending |
        | RID | active |
        """)
        let plain = TerminalRenderer.render(doc, width: 24)
        let rich = TerminalRenderer.render(doc, width: 24, color: true, theme: .light)
        #expect(!plain.contains("\u{1B}"))
        #expect(rich.contains("\u{1B}[1;34mTitle"))
        #expect(rich.contains("\u{1B}[2;34mswift"))
        let stripped = rich.replacingOccurrences(of: "\u{1B}\\[[0-9;]+m", with: "", options: .regularExpression)
        #expect(stripped.replacingOccurrences(of: "swift\n", with: "") == plain)
        #expect(plain.split(separator: "\n").allSatisfy { TerminalRenderer.columns(String($0)) <= 24 })
        let table = Reader.parse("| 短 | Message |\n|---|---|\n| A | " + String(repeating: "word ", count: 50) + "|")
        let narrow = TerminalRenderer.render(table, width: 27)
        let wide = TerminalRenderer.render(table, width: 120)
        #expect(narrow.split(separator: "\n").allSatisfy { TerminalRenderer.columns(String($0)) == 27 })
        #expect(narrow.components(separatedBy: "word").count == 51)
        #expect(narrow.split(separator: "\n").count > wide.split(separator: "\n").count)
    }
}

struct DiagramReadingTests {
    @Test func styledResourceMetadata() throws {
        let source = """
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
        let review = Diagrams.review(source)
        #expect(!review.structuralLoss)
        #expect(review.messages.count == 1 && review.messages[0].contains("6 条样式声明"))
        let choice = Diagrams.layout(source, width: 1000)
        #expect(choice.automatic && !choice.repaired)
        #expect(choice.source.hasPrefix("flowchart TD"))
        #expect(choice.source.contains("------>|确认逻辑集群成员| F"))
        #expect(choice.source.contains("------>|UID 与调度节点名| F"))
        #expect(try #require(choice.rootSpread) <= 2)
        #expect(choice.nodes.count == 9 && choice.nodes.allSatisfy { $0.frame != nil })
        let centers = choice.nodes.filter { ["A", "G", "H"].contains($0.id) }.compactMap(\.frame).map { $0.y + $0.height / 2 }
        #expect(centers.count == 3)
        #expect(centers.max()! - centers.min()! <= 2)
        let original = Diagrams.layout(source, width: 1000, automatic: false)
        #expect(original.source == source && !original.automatic)
        #expect(original.transform != nil && original.nodes.allSatisfy { $0.frame != nil })
    }

    @Test func multipleSinks() throws {
        let source = "flowchart TD\nA --> B\nB --> C\nD -.->|test| C\nB --> F\nstyle B fill:#fff\nlinkStyle 0 stroke:#888"
        let choice = Diagrams.layout(source, width: 400)
        #expect(choice.automatic)
        #expect(choice.source.contains("D -..->|test| C"))
        #expect(try #require(choice.rootSpread) <= 2)
        let invalid = source + "\nlinkStyle 8 stroke:#000"
        #expect(Diagrams.review(invalid).structuralLoss)
        #expect(Diagrams.review(invalid).messages.contains { $0.hasPrefix("note:") })
        let preserved = Diagrams.layout(invalid, width: 400)
        #expect(preserved.source == invalid && preserved.nodes.allSatisfy { $0.frame != nil })
        let duplicate = Diagrams.layout("flowchart TD\nA --> B\nB --> C\nD --> C\nD --> C", width: 400)
        #expect(!duplicate.source.contains("--->"))
        #expect(duplicate.diagnostics.contains { $0.contains("2 pt") })
    }

    @Test func cycleAndSubgraph() throws {
        let source = "flowchart TD\nA --> B\nB --> C\nC --> A\nC --> D\nE --> A"
        let choice = Diagrams.layout(source, width: 400)
        #expect(choice.source == source && choice.nodes.allSatisfy { $0.frame != nil })
        let a = try #require(choice.nodes.first { $0.id == "A" })
        #expect(a.upstream(in: choice.nodes) == ["B", "C", "E"])
        #expect(a.downstream(in: choice.nodes) == ["B", "C", "D"])
        let subgraph = Diagrams.layout("flowchart TD\nsubgraph X\nA --> B\nend\nC --> B", width: 400)
        #expect(subgraph.transform != nil && subgraph.nodes.allSatisfy { $0.frame != nil })
    }

    @Test func paddedCanvasAndBudgets() throws {
        let mapping = DiagramCanvasTransform(size: CGSize(width: 7980, height: 100), routes: [[CGPoint(x: -10, y: -4)]])
        #expect(mapping.fitScale == 0.5)
        #expect(mapping.canvasWidth == 4012 && mapping.canvasHeight == 69)
        #expect(mapping.originX == 16 && mapping.originY == 13)
        let source = "flowchart LR\n" + (0..<80).map { "N\($0) --> N\($0+1)" }.joined(separator: "\n")
        let chart = Diagrams.layout(source, width: 300)
        #expect(!chart.automatic && chart.nodes.count == 81)
        #expect(chart.nodes.allSatisfy { $0.frame != nil })
        #expect(try #require(chart.transform).fitScale < 1)
        let overBudget = Diagrams.layout("flowchart TD\n" + (0...200).map { "N\($0)" }.joined(separator: "\n"), width: 500)
        #expect(overBudget.nodes.count == 201 && overBudget.transform == nil)
    }

    @Test func compatibilityRules() {
        let messages = "sequenceDiagram\nA->>B: Foo; 中文\nB-->>A: bar; 中文 C->>D\nB->>C: ok; ascii"
        #expect(Diagrams.retrySource(messages) == messages.replacingOccurrences(of: "Foo;", with: "Foo#59;"))
        // This parser already accepts these messages. A retry must never override that result.
        #expect(Diagrams.layout(messages, width: 500).source == messages)
        let source = "flowchart TD\nA[hello [1]]:::graph -->|read(x)| B{ready(y)}\nclassDef graph fill:red\nclass A,B graph"
        let plan = Diagrams.layout(source, width: 800)
        #expect(plan.repaired)
        #expect(plan.source == "flowchart TD\nA[\"hello [1]\"]:::prGraphStyle -->|\"read(x)\"| B{\"ready(y)\"}\nclassDef prGraphStyle fill:red\nclass A,B prGraphStyle")
        #expect(!Diagrams.review(plan.source).structuralLoss)
        let original = Diagrams.layout(source, width: 800, automatic: false)
        #expect(!original.repaired && original.source == source && Diagrams.review(source).structuralLoss)
        let trailing = "flowchart TD\nA[hello [1]]\nclass A graph\n}"
        #expect(Diagrams.layout(trailing, width: 400).repaired)
        #expect(!Diagrams.retrySource(trailing).contains("}"))
        #expect(Diagrams.retrySource(trailing + "\nB").contains("}"))
        #expect(Diagrams.retrySource(source + "\n}").hasSuffix("}"))
        #expect(!Diagrams.layout("flowchart TD\nclass A graph\n}", width: 400).repaired)
        #expect(Diagrams.layout("flowchart TD\nA[value(a,b]]", width: 400).repaired)
        let noChange = "graph TD\n%% A[x(y)]\nA[\"x(y)\"] --> B[(db)]\nstyle A fill:rgb(0,0,0)"
        #expect(Diagrams.retrySource(noChange) == noChange)
    }

    @Test func terminalReorientsOnlyWhenNeeded() {
        let chain = "flowchart LR\nA[接收请求] --> B[检查权限] --> C[写入队列] --> D[提交事务] --> E[返回结果]"
        let compact = Diagrams.terminal(chain, width: 80)
        #expect(maxColumns(compact) <= 80 && compact.filter { $0 == "▶" }.count == 4)
        #expect(compact.split(separator: "\n").count == 3)
        let source = "flowchart LR\n" + (0..<10).map { "N\($0)[Some Text \($0)] --> N\($0+1)" }.joined(separator: "\n")
        let narrow = Diagrams.terminal(source)
        let wide = Diagrams.terminal(source, width: 500)
        #expect(maxColumns(narrow) < maxColumns(wide))
        #expect(narrow.contains("▼") && wide.contains("▶"))
        for output in [narrow, wide] {
            #expect(!output.contains("flowchart") && !output.contains("显示不全"))
            for n in 0..<10 { #expect(output.contains("Some Text \(n)")) }
            #expect(output.contains("N10"))
        }
        #expect(narrow.split(separator: "\n").count > wide.split(separator: "\n").count)
    }
}

private func maxColumns(_ output: String) -> Int {
    output.split(separator: "\n").map { TerminalRenderer.columns(String($0)) }.max() ?? 0
}

private func stripANSI(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{1B}\\[[0-9;]+m", with: "", options: .regularExpression)
}

struct TerminalDiagramTests {
    @Test func strayFragmentsAndSelfReplies() throws {
        // The parser discards stray dividers. Exercise the renderer directly.
        let source = "sequenceDiagram\nalt ok\nA<<->>A: solid\nA<<-->>A: dashed\nend"
        guard case .sequence(var seq) = try #require(MermaidParser.parse(source)) else {
            Issue.record("Expected a sequence diagram")
            return
        }
        seq.events.insert(contentsOf: [.divider(fragment: 0, label: "stray"), .close(0)], at: 0)
        seq.events.append(.close(0))
        let art = TerminalDiagram(available: 40).sequence(seq)
        #expect(!art.contains("stray") && art.contains("alt ok"))
        #expect(art.contains("◀──▶┘") && art.contains("◀┄┄▶┘"))
        #expect(maxColumns(art) <= 42)
    }

    @Test func chartBoundaries() throws {
        let renderer = TerminalDiagram(available: 46)
        let scores = [-1, 9].map { UserJourney.Task(label: "score", score: $0, actors: [], section: "") }
        let journey = UserJourney(title: nil, tasks: scores, sections: [])
        let ratings = try #require(renderer.chart(.journey(journey)))
        #expect(ratings.contains("○○○○○") && ratings.contains("●●●●●"))
        let block = BlockDiagram(columns: 0, blocks: [.init(id: "A", label: "Start", shape: .rectangle)], edges: [])
        #expect(renderer.chart(.block(block))?.contains("Start") == true)
        let xy = Diagrams.terminal("xychart-beta\nbar \"a[1]\" [1, 2]\nline \"b[2]\" [3, 4]")
        #expect(xy.contains("a[1]") && xy.contains("1, 2") && xy.contains("b[2]") && xy.contains("3, 4"))
        let extreme = XYChart(title: nil, xAxisTitle: nil, categories: [], yAxisTitle: nil,
                              yMin: nil, yMax: nil, series: [.init(kind: .line, values: [.infinity, .nan, -1])])
        #expect(renderer.chart(.xychart(extreme))?.contains("▁") == true)
        #expect(Diagrams.terminal("pie\n\"none\" : 0").contains("0.0%"))
        let negative = "pie\n\"invalid\" : -1\n\"ok\" : 2"
        #expect(Diagrams.terminal(negative).contains(negative))
        guard case .gantt(var gantt) = try #require(MermaidParser.parse("gantt\nTask :a, 2026-01-01, 0d")) else {
            Issue.record("Expected a Gantt chart")
            return
        }
        for (start, length) in [(0.0, 0.0), (-2, -1), (-1, 2), (.infinity, 1), (0, .nan)] {
            gantt.tasks[0].start = start
            gantt.tasks[0].length = length
            let art = try #require(renderer.chart(.gantt(gantt)))
            #expect(art.contains("Task") && maxColumns(art) <= 48)
        }
    }

    @Test func repeatedIDs() throws {
        let source = "flowchart LR\nA[Start] --> B\nA --> B"
        let nodes = Diagrams.layout(source, width: 400).nodes
        let start = try #require(nodes.first { $0.id == "A" })
        let duplicate = FlowNode(id: "A", label: "other", incoming: [], outgoing: [])
        #expect(start.downstream(in: nodes + [duplicate]) == ["B"])
        #expect(Diagrams.terminal(source).contains("Start"))
        let state = "stateDiagram-v2\n[*] --> A\nstate A\nstate A\nA --> [*]"
        let art = Diagrams.terminal(state)
        #expect(art.contains("●") && art.contains("A") && art.contains("◉"))
    }

    @Test func diagramIdentifiersAndBullets() {
        let renderer = TerminalDiagram(available: 80)
        #expect(renderer.wrapped("customer_mapping", to: 14) == ["customer_", "mapping"])
        #expect(renderer.wrapped("object(forKey:)", to: 12) == ["object(", "forKey:)"])
        #expect(renderer.wrapped("DiagramLayoutEngine", to: 16) == ["DiagramLayout", "Engine"])
        #expect(renderer.wrapped("customer_mapping", to: 16) == ["customer_mapping"])
        #expect(TerminalRenderer.wrap("customer_mapping", width: 14) == "customer_mappi\nng")
        let art = Diagrams.terminal("flowchart TD\nA[\"标题<br/>- 简短<br/>• 更长的一条说明\"]")
        #expect(art.contains("│ - 简短") && art.contains("│ • 更长的一条说明"))
        #expect(art.split(separator: "\n").count == 5)
    }

    @Test func inlineERComments() {
        let art = Diagrams.terminal("""
        erDiagram
          CUSTOMER { int id } %% hidden
          ORDER { %% hidden
            bigint customer_id FK "保留 %% 和 }" %% hidden
            varchar description "说明" %% "hidden"
          } %% hidden
          CUSTOMER ||--o{ ORDER : "owns" %% hidden
        """)
        for token in ["CUSTOMER", "int", "id", "customer_id", "FK", "保留 %% 和 }", "说明", "owns"] {
            #expect(art.contains(token))
        }
        #expect(!art.contains("hidden") && !art.contains("erDiagram") && !art.contains("\""))
    }

    @Test func wideGlyphOverwrite() throws {
        #expect(TerminalCanvas(cols: 1201, rows: 2) == nil)
        #expect(TerminalCanvas(cols: 800, rows: 800) == nil)
        var grid = try #require(TerminalCanvas(cols: 12, rows: 5))
        for y in 0..<4 { grid.text("a中日b", row: y, col: 3) }
        grid.text("▶", row: 0, col: 5)
        grid.h(4, 4, row: 1)
        grid.clearMask(2, 5)
        grid.text("字", row: 3, col: 5)
        grid.text("中", row: 3, col: 11)
        let rows = grid.render().components(separatedBy: "\n")
        #expect(rows == ["  a ▶日b", "  a─ 日b", "  a  日b", "  a 字 b"])
        #expect(rows.allSatisfy { TerminalRenderer.columns($0) == 8 })
    }

    @Test func multilineBox() {
        let source = "flowchart TD\nA[\"中文标题<br/>资料库<br>列👩🏽‍💻\\nAB\tCD\"]\nstyle A fill:#abc"
        let art = Diagrams.terminal(source)
        let rows = art.components(separatedBy: "\n")
        #expect(rows.first?.hasPrefix("  ┌") == true && rows.first?.last == "┐")
        #expect(rows.last?.last == "┘")
        #expect(rows.dropFirst().dropLast().allSatisfy { $0.hasSuffix("│") })
        #expect(Set(rows.map(TerminalRenderer.columns)).count == 1)
        for label in ["中文标题", "资料库", "列👩🏽‍💻", "AB    CD"] { #expect(art.contains(label)) }
        #expect(!art.contains("<br") && !art.contains("flowchart") && !art.contains("已忽略"))
    }

    @Test func groupedDirectionAndEdges() {
        let source = """
        flowchart LR
          subgraph G[读写链路<br/>数据管理]
            direction LR
            A[生产应用] --> B[数据同步] --> C[索引归档]
          end
          C -.->|告警<br/>汇总| D[离线检查]
        """
        let art = Diagrams.terminal(source, width: 40)
        #expect(maxColumns(art) <= 40 && maxColumns(art) < maxColumns(Diagrams.terminal(source, width: 300)))
        #expect(art.contains("┆") && art.contains("▼"))
        for label in ["读写链路", "数据管理", "生产应用", "数据同步", "索引归档", "告警", "汇总", "离线检查"] {
            #expect(art.contains(label))
        }
        #expect(!art.contains("显示不全") && !art.contains("flowchart"))
        let invisible = Diagrams.terminal("flowchart LR\nA[左侧] ~~~ B[右侧]")
        #expect(invisible.contains("左侧") && invisible.contains("右侧") && !invisible.contains("▶"))
        let both = Diagrams.terminal("flowchart LR\nA <--> B")
        #expect(both.contains("▶") && both.contains("◀"))
    }

    @Test func wideFanOutFitsWithoutHorizontalPaging() {
        let source = "flowchart TD\nA[请求] --> B[鉴权] & C[缓存] & D[日志] & E[监控]"
        let wide = Diagrams.terminal(source, width: 80)
        #expect(wide.contains("▼") && !wide.contains("▶"))
        let narrow = Diagrams.terminal(source, width: 32)
        #expect(narrow.contains("┌") && narrow.contains("▶") && maxColumns(narrow) <= 32)
        for width in [20, 32, 80] {
            let art = Diagrams.terminal(source, width: width)
            #expect(maxColumns(art) <= width && !art.contains("--app"))
            for text in ["请求", "鉴权", "缓存", "日志", "监控"] { #expect(art.contains(text)) }
        }
    }

    @Test func groupedAdjacency() {
        let edges = (0..<101).map { "A -.->|读写| N\($0)[客户<br/>实例\($0)]" }
        let art = Diagrams.terminal("flowchart TD\n" + edges.joined(separator: "\n"), width: 44)
        #expect(!art.contains("按起点分组") && !art.contains("--app"))
        #expect(art.contains("├┄ 读写 ┄▶") && art.contains("└┄ 读写 ┄▶ 客户 · 实例100"))
        #expect(!art.contains("<br") && !art.contains("flowchart") && maxColumns(art) <= 44)
        let fan = (1...20).map { "N\($0)" }.joined(separator: " & ")
        let root = Diagrams.terminal("flowchart TD\nA[Root] --> " + fan, width: 120)
        #expect(!root.hasPrefix(String(repeating: " ", count: 60)))
        #expect(root.contains("Root") && root.contains("N20"))
    }

    @Test func branchingBoxesKeepBothBorders() throws {
        let art = Diagrams.terminal("""
        flowchart TD
          A[入口调度 Dispatch] --> B{SwitchToSecondaryEndpoint?}
          B -->|Yes active route| C[写入 SecondaryEndpoint]
          B -->|No| D[RegisterAndForwardToDestination]
          D --> E{IsAvailable?<br/>health/service/node/active}
          E -->|yes| F[Active service]
          E -->|no| G{AnotherCallRequired?}
          G -->|y & sync| H[Synchronous]
          G -->|y & async| I[Asynchronous]
          G -->|n & fallback| J[Fallback]
          G -->|n & default| K[Default]
        """)
        let row = try #require(art.split(separator: "\n").first { $0.contains("写入 SecondaryEndpoint") })
        #expect(row.contains("RegisterAndForwardToDestination"))
        #expect(row.filter { $0 == "│" }.count == 4)
        #expect(!art.contains("显示不全"))
    }

    @Test func sequenceEvents() {
        let art = Diagrams.terminal("""
        sequenceDiagram
          autonumber
          box 业务
            participant A as 客户
            participant B as 服务
          end
          A->>+B: 查询订单<br/>需要跨越多行的请求参数，直到读完最后一项
          Note over A,B: 中文备注
          alt 已找到
            B->>B: 记录日志
            B-->>A: 成功
          else 失败
            B-->>-A: 未找到
          end
        """, width: 46)
        for label in ["业务", "客户", "服务", "1. 查询订单", "中文备注", "alt 已找到", "else 失败",
                      "记录日志", "成功", "未找到", "◀┄", "┃", "┘"] { #expect(art.contains(label)) }
        #expect(maxColumns(art) <= 46 && !art.contains("<br") && !art.contains("sequenceDiagram"))
    }

    @Test func sequenceLifetimeAndNestedFragments() {
        let art = Diagrams.terminal("""
        sequenceDiagram
          loop 操作
            par 读取
              A-)B: 发送
            and 写入
              B--xA: 拒绝
            end
            create participant C as 工作者
            A<<->>C: 启动
            destroy C
          end
        """, width: 70)
        for token in ["loop 操作", "par 读取", "and 写入", "─>", "✕┄", "工作者", "◀─", "─▶"] {
            #expect(art.contains(token))
        }
        #expect(art.filter { $0 == "✕" }.count == 2)
        #expect(maxColumns(art) <= 70)
    }

    @Test func erFieldsAndRelationships() {
        let source = """
        erDiagram
            metadata_customer ||..o{ resource : "tracks (scope_id)"
            metadata_customer {
                bigint id PK, FK "客户标识"
                varchar name UK "中文业务名称，按数据源归一化为客户名称"
            }
        """
        let art = Diagrams.terminal(source, width: 78)
        for label in ["metadata_customer", "PK, FK", "UK", "客户标识", "中文业务名称", "1 ┄┄ tracks (scope_id) ┄┄▶ 0..*"] {
            #expect(art.contains(label))
        }
        #expect(!art.contains("erDiagram"))
        for width in [20, 28, 52, 78] {
            let output = Diagrams.terminal(source, width: width)
            let entity = output.components(separatedBy: "\n\n")[0]
            #expect(Set(entity.components(separatedBy: "\n").map(TerminalRenderer.columns)).count == 1)
            #expect(maxColumns(output) <= width)
        }
    }

    @Test func nestedStateScopes() {
        let art = Diagrams.terminal("""
        stateDiagram-v2
          [*] --> Running
          state Running {
            [*] --> Check
            state Check <<choice>>
            Check --> Done : 完成
            Done --> [*]
          }
          Running --> [*]
        """)
        #expect(art.contains("Running") && art.contains("Check") && art.contains("完成") && art.contains("╱"))
        #expect(art.filter { $0 == "●" }.count == 2 && art.filter { $0 == "◉" }.count == 2)
        #expect(!art.contains("stateDiagram") && !art.contains("显示不全"))
    }

    @Test func classAndCharts() {
        let model = Diagrams.terminal("classDiagram\nclass Child {\n+String id\n+read()\n}\nParent <|-- Child : extends")
        #expect(model.contains("Parent ◁── Child") && model.contains("+read()") && model.contains("+String id"))
        let xy = Diagrams.terminal("xychart-beta\nbar \"基线\" [1, 2.5]\nline \"目标\" [2, 3]")
        #expect(xy.contains("基线") && xy.contains("目标") && xy.contains("1, 2.5") && xy.contains("2, 3"))
        let pie = Diagrams.terminal("pie\n\"已完成\" : 42\n\"待处理\" : 58")
        #expect(pie.contains("42.0%") && pie.contains("█") && pie.contains("待处理"))
        let gantt = Diagrams.terminal("gantt\nsection 进度\n规划 :a, 2026-01-01, 3d\n执行 :after a, 4d")
        #expect(gantt.contains("规划") && gantt.contains("执行") && gantt.contains("├█") && gantt.contains("─┤"))
    }

    @Test func retryLossAndSafeColor() {
        let fixed = Diagrams.terminal("flowchart TD\nA[hello [1]]:::graph --> B\nclassDef graph fill:red")
        #expect(fixed.contains("hello [1]") && !fixed.contains("classDef"))
        let broken = "flowchart TD\nA --> B\nlinkStyle 8 stroke:#000"
        #expect(Diagrams.terminal(broken).contains(broken))
        let source = "flowchart TD\nA[\"标题\u{1B}[31m\"] --> B"
        let doc = Reader.parse(String(repeating: "~~~mermaid\n" + source + "\n~~~\n\n", count: 5))
        let plain = TerminalRenderer.render(doc, width: 80)
        let colored = TerminalRenderer.render(doc, width: 80, color: true, theme: .light)
        #expect(!plain.contains("\u{1B}") && !colored.contains("\u{1B}[31m"))
        #expect(colored.contains("\u{1B}[34m") && stripANSI(colored) == plain)
    }
}

extension TerminalLayoutTests {
    @Test func tableBreaksAndTightWidths() {
        let doc = Reader.parse("| 中文 | B | C | D | E |\n|---|---|---|---|---|\n| **首<br/>尾** | 甲<br>乙 | 丙 | xy | ab |")
        for width in [21, 26, 80] {
            let plain = TerminalRenderer.render(doc, width: width)
            let rich = TerminalRenderer.render(doc, width: width, color: true)
            #expect(stripANSI(rich) == plain && !plain.contains("<br"))
            #expect(plain.contains("首") && plain.contains("尾") && plain.contains("甲") && plain.contains("乙"))
            #expect(plain.hasPrefix("┌") && plain.hasSuffix("┘") && plain.contains("┼"))
            #expect(Set(plain.components(separatedBy: "\n").map(TerminalRenderer.columns)).count == 1)
            #expect(maxColumns(plain) <= width)
        }
    }

    @Test(arguments: ["- ", "- [x] ", "- [ ] ", "1. ", "12. "])
    func hangingIndent(_ marker: String) {
        let doc = Reader.parse(marker + "**中文段落** mixed words **and more text**")
        let plain = TerminalRenderer.render(doc, width: 16)
        let rows = plain.components(separatedBy: "\n")
        let expected = marker == "- " ? 2 : marker == "1. " ? 3 : 4
        #expect(rows.count > 1 && maxColumns(plain) <= 16)
        #expect(rows.dropFirst().allSatisfy { $0.prefix(while: { $0 == " " }).count == expected })
        #expect(stripANSI(TerminalRenderer.render(doc, width: 16, color: true)) == plain)
    }
}

extension TerminalLayoutTests {
    @Test func inlineCodeAndTallTableRows() {
        let doc = Reader.parse("""
        | Field | Description |
        |---|---|
        | xstor_monitor | `<br>` means a line break<br/>second<br/>third |
        | other | \(String(repeating: "word ", count: 20)) |
        """)
        let plain = TerminalRenderer.render(doc, width: 48)
        let rich = TerminalRenderer.render(doc, width: 48, color: true)
        #expect(stripANSI(rich) == plain)
        #expect(plain.contains("xstor_monitor") && plain.contains("<br>") && !plain.contains("<br/>"))
        let rows = plain.components(separatedBy: "\n")
        #expect(rows.filter { $0.hasPrefix("├┄") && $0.contains("┄┼┄") }.count == 1)
        #expect(rows.allSatisfy { TerminalRenderer.columns($0) == 48 })
    }
}

struct DirectMarkdownTests {
    static let fragments = [
        "# Heading\n\nParagraph **bold** and *italics*, ~~struck~~ with `inline`.\n",
        "## Heading &amp; \"smart\"\n\n[ref][id] ![alt](foo.png)\n\n[id]: https://example.com \"title\"\n",
        "> quoted\n>\n> 1. **first**\n>    - nested\n> 2. second\n",
        "- [x] done\n- [ ] pending\n\n7. item\n8. next\n",
        "| A | B |\n|---|---:|\n| **1** | `2` |\n| short |\n",
        "~~~swift extra\nlet x = 1\n~~~\n\n----\n\n<div>literal</div>\n",
        "```mermaid\nflowchart TD\nA --> B\n```\n\n![single](image.png)\n",
        "First line  \nSecond line\nthird line\n\n[empty]() <https://example.com> <i>html</i>\n",
        "Setext\n======\n\nA -- B -- \"quote\" &copy; \\*not emphasis\\*\n",
        "## malformed\n\n```text\nunclosed fence\n"
    ]
    @Test(arguments:fragments, ReaderTests.words)
    func directParity(fragment:String,word:String) throws {
        let input="# \(word)\n\n"+fragment+"\n\n"+word
        let direct=try #require(Reader.markdownBlocks(input,direct:true))
        let reference=try #require(Reader.markdownBlocks(input,direct:false))
        #expect(direct==reference)
    }
    @Test(arguments:["a","文","👩🏽‍💻","e\u{301}"])
    func chunkParity(grapheme:String) throws {
        let input="# Large\n\n**"+String(repeating:grapheme,count:24_001)+"** end"
        let direct=try #require(Reader.markdownBlocks(input,direct:true))
        #expect(direct==Reader.markdownBlocks(input,direct:false))
        #expect(direct.dropFirst().map(\.text).joined()==String(repeating:grapheme,count:24_001)+" end")
    }
    @Test func thresholdParity() throws {
        let section="# Section\n\n中文 *em* **bold** and `code`.\n\n- [x] task\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\n"
        let source=String(repeating:section,count:4000)
        let reference=try #require(Reader.markdownBlocks(source,direct:false))
        #expect(source.utf8.count>256*1024)
        #expect(Reader.parse(source).blocks==reference)
    }
    @Test func tenMiBManyShortRichParagraphs() throws {
        let paragraph="中文与 ASCII 文本，阅读体验。 This is a paragraph of ordinary text with **bold** and `code`.\n\n"
        let header="# Long document\n\n"
        let n=(10*1024*1024-header.utf8.count)/paragraph.utf8.count
        let source=header+String(repeating:paragraph,count:n)
        let actual=Reader.parse(source)
        #expect(actual.byteCount==source.utf8.count)
        #expect(actual.blocks.count==n+1)
        #expect(Set(actual.blocks.map(\.id)).count==n+1)
        let expected=try #require(Reader.markdownBlocks(header+paragraph,direct:false)?.last)
        for i in [1,n/2,n] {
            #expect(actual.blocks[i].runs==expected.runs)
            #expect(actual.blocks[i].line==3+2*(i-1))
        }
    }
}

struct TerminalFastPathTests {
    @Test func allControlScalars() {
        let source=String(String.UnicodeScalarView((0...255).compactMap(UnicodeScalar.init)))
        let expected=String(String.UnicodeScalarView(source.unicodeScalars.filter{
            $0=="\n" || $0=="\t" || ($0.value>=32 && !(127...159).contains($0.value))
        }))
        #expect(TerminalRenderer.safe(source)==expected)
        #expect(TerminalRenderer.safe("中文，。Ａ café 🧠")==("中文，。Ａ café 🧠"))
    }
    @Test(arguments:["，","。","！","（","）","《","》","Ａ","　","文"])
    func widePunctuation(word:String) {
        let source=String(repeating:word,count:17)
        let rendered=TerminalRenderer.wrap(source,width:10)
        #expect(rendered.split(separator:"\n").map(\.count)==[5,5,5,2])
        #expect(rendered.replacingOccurrences(of:"\n",with:"")==source)
    }
}

extension DirectMarkdownTests {
    @Test func lateDeepQuoteFallsBackAtomically() throws {
        let prefix=String(repeating:"Ordinary **bold** paragraph with 中文 and `code`.\n\n",count:7000)
        let deep=String(repeating:"> ",count:66)+"Deep quote preserves the content.\n\n"
        let source=prefix+deep+"# After deep block\n\nTail."
        try #require(source.utf8.count>=256*1024)
        #expect(Reader.markdownBlocks(source,direct:true)==nil)
        let reference=try #require(Reader.markdownBlocks(source,direct:false))
        let result=Reader.parse(source)
        #expect(result.blocks==reference)
        #expect(result.headings.last?.text=="After deep block")
        #expect(result.blocks.last?.text=="Tail.")
        #expect(result.blocks.last?.line==14005)
        #expect(Set(result.blocks.map(\.id)).count==result.blocks.count)
    }
}
