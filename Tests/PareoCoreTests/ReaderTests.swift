import Foundation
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
    @Test(.serialized) func tenMegabytePlain() {
        let raw = String(repeating:"x",count:10*1024*1024)
        let doc = Reader.parse(raw,kind:.plain)
        #expect(doc.byteCount == 10*1024*1024)
        #expect(doc.blocks.reduce(0) { $0+$1.text.utf8.count } == doc.byteCount)
    }
    @Test(.serialized) func tenMegabyteMarkdown() {
        let paragraph = "# Storage\n\n" + String(repeating:"0123456789",count:1000) + "\n\n"
        let input = String(repeating:paragraph,count:1047)
        let doc = Reader.parse(input)
        #expect(doc.byteCount > 10_000_000)
        #expect(doc.headings.count == 1047)
        #expect(doc.blocks.last?.text.hasSuffix("0123456789") == true)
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
    @Test(.serialized) func nearTenMiBChineseMixed() {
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
    static let names = ["architecture","block","c4","class","cynefin","er","eventmodeling","flowchart","gantt","gitgraph","ishikawa","journey","kanban","mindmap","packet","pie","quadrant","radar","requirement","sankey","sequence","state","swimlane","timeline","treemap","treeview","venn","wardley","xychart","zenuml"]
    @Test(arguments:names)
    func referenceType(name:String) throws {
        let url=try #require(Bundle.module.url(forResource:name,withExtension:"mmd",subdirectory:"Fixtures"))
        let source=try String(contentsOf:url,encoding:.utf8)
        let doc=Reader.parse(source,kind:.diagram)
        let review=Diagrams.review(source)
        #expect(review.description != nil)
        if review.structuralLoss { #expect(!review.messages.isEmpty) }
        #expect(doc.diagramCount == 1)
        #expect(TerminalRenderer.render(doc,width:100).contains(TerminalRenderer.safe(source)))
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
