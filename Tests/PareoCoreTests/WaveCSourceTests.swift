import Foundation
import Testing
@testable import PareoCore

struct WaveCSourceTests {
    private func withFile(_ data: Data, check: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("原文.md")
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
        try check(url)
    }

    @Test func blockLineRanges() throws {
        let section = """
        # Start

        Two lines
        of text.

        > quote
        > continued

        - first
          second

        ~~~swift
        one
        two
        three
        four
        ~~~

        | A | B |
        |---|---|
        | 1 | 2 |

        """
        let input = section + "\n" + String(repeating: "尾", count: 90_000)
        try #require(input.utf8.count > 256 * 1024)
        let document = Reader.parse(input)
        let reference = try #require(Reader.markdownBlocks(input, direct: false))
        #expect(Reader.markdownBlocks(input, direct: true) == reference)
        #expect(document.blocks == reference)
        #expect(reference.prefix(6).map { $0.line...$0.endLine } == [1...1, 3...4, 6...7, 9...10, 12...17, 19...21])
        #expect(document.restoreAnchor("changed-id", line: 17) == reference[4].id)
        #expect(Block(id: "old", kind: .code, line: 4).endLine == 4)
    }

    @Test func longChunksKeepPhysicalLineRanges() throws {
        let lines = String(repeating: String(repeating: "a", count: 5999) + "\n", count: 5)
        let source = lines + "\n~~~swift\n" + lines + "~~~"
        let direct = try #require(Reader.markdownBlocks(source, direct: true))
        #expect(direct == Reader.markdownBlocks(source, direct: false))
        #expect(direct.map { $0.line...$0.endLine } == [1...2, 3...4, 5...5, 7...9, 10...11, 12...13])
        #expect(Reader.parse("a\rb\r\nc", kind: .plain).blocks.first?.endLine == 3)
        #expect(Reader.parse("flowchart TD\nA-->B", kind: .diagram).blocks.first?.endLine == 2)
    }

    @Test(arguments: [LineEnding.lf, .crlf, .cr])
    func unicodeMetadataAndRoundTrip(eol: LineEnding) throws {
        let separator = eol == .crlf ? "\r\n" : eol == .cr ? "\r" : "\n"
        let text = "# 读取🧠" + separator + "e\u{301}" + separator
        let variants: [(SourceEncoding, String.Encoding, [UInt8])] = [
            (.utf8, .utf8, []), (.utf8, .utf8, [0xef, 0xbb, 0xbf]),
            (.utf16LE, .utf16LittleEndian, [0xff, 0xfe]), (.utf16BE, .utf16BigEndian, [0xfe, 0xff]),
            (.utf32LE, .utf32LittleEndian, [0xff, 0xfe, 0, 0]), (.utf32BE, .utf32BigEndian, [0, 0, 0xfe, 0xff])
        ]
        for (sourceEncoding, format, bom) in variants {
            let payload = try #require(text.data(using: format))
            let bytes = Data(bom) + payload
            try withFile(bytes) { file in
                let source = try Reader.readSource(file)
                #expect(source.encoding == sourceEncoding)
                #expect(source.hasBOM == !bom.isEmpty)
                #expect(source.text == text)
                #expect(source.eol == eol)
                #expect(!source.isLossy)
                #expect(source.byteCount == bytes.count)
                #expect(source.posixPermissions == 0o640)
                #expect(source.normalizedText == "# 读取🧠\ne\u{301}\n")
                #expect(Reader.encodeLossless(source.text, metadata: source) == bytes)
                #expect(Reader.encodeLossless(source.normalizedText, metadata: source) == bytes)
                let modified = try #require(Reader.encodeLossless(source.normalizedText + "改\n", metadata: source))
                let suffix = try #require(("改" + separator).data(using: format))
                #expect(modified == bytes + suffix)
            }
        }
    }

    @Test func noBOMAndMixedEndings() throws {
        let text = "abc\r\n123\r456\n"
        for format in [String.Encoding.utf16BigEndian, .utf16LittleEndian, .utf32BigEndian, .utf32LittleEndian] {
            let data = try #require(text.data(using: format))
            try withFile(data) { file in
                let source = try Reader.readSource(file)
                #expect(!source.hasBOM)
                #expect(source.text == text)
                #expect(source.eol == .mixed)
                #expect(Reader.encodeLossless(source.normalizedText, metadata: source) == data)
                #expect(Reader.encodeLossless("def\n123\n456\n", metadata: source) == "def\r\n123\r456\n".data(using: format))
                #expect(Reader.encodeLossless("added\n" + text, metadata: source) == nil)
            }
        }
    }

    #if os(macOS)
    @Test func gb18030() throws {
        let data = Data([0xc4, 0xe3, 0xba, 0xc3, 13, 10])
        try withFile(data) { file in
            let source = try Reader.readSource(file)
            #expect(source.encoding == .gb18030)
            #expect(source.eol == .crlf)
            #expect(!source.hasBOM && !source.isLossy)
            #expect(source.text == "你好\r\n")
            #expect(Reader.encodeLossless(source.normalizedText + "你", metadata: source) == data + Data([0xc4, 0xe3]))
        }
    }
    #endif

    @Test func invalidDataBlocksLosslessEncoding() throws {
        for data in [Data([65, 0xff, 66]), Data([0xef, 0xbb, 0xbf, 0xc4, 0xe3]), Data([0xff, 0xfe, 65, 0, 66])] {
            try withFile(data) { file in
                let source = try Reader.readSource(file)
                #expect(source.text.contains("\u{fffd}"))
                #expect(source.isLossy)
                #expect(Reader.encodeLossless("replaced", metadata: source) == nil)
                #expect(try Data(contentsOf: file) == data)
            }
        }
        try withFile(Data([0, 1, 0])) { file in
            #expect(throws: DocumentError.binary) { _ = try Reader.readSource(file) }
            #expect(throws: DocumentError.notRegularFile) { _ = try Reader.readSource(file.deletingLastPathComponent()) }
        }
    }

    @Test func atomicWritePreservesModeAndSymlink() throws {
        try withFile(Data("original".utf8)) { file in
            let alias = file.deletingLastPathComponent().appendingPathComponent("alias.md")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: file)
            let metadata = try Reader.readSource(alias)
            let data = try #require(Reader.encodeLossless("updated", metadata: metadata))
            #expect(throws: CancellationError.self) {
                try Reader.writeAtomically(data, to: alias, posixPermissions: metadata.posixPermissions) {
                    throw CancellationError()
                }
            }
            #expect(try Data(contentsOf: file) == Data("original".utf8))
            try Reader.writeAtomically(data, to: alias, posixPermissions: metadata.posixPermissions)
            #expect(try Reader.readSource(file).posixPermissions == 0o640)
            #expect(try Data(contentsOf: file) == data)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: alias.path) == file.path)
            #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path).count == 2)
        }
    }
}
