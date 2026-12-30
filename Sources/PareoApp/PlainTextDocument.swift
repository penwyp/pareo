#if os(macOS)
import Foundation
import PareoCore

extension SourceDocument {
    var logEncoding: String {
        switch encoding {
        case .utf16LE, .utf16BE: "UTF-16"
        case .utf32LE, .utf32BE: "UTF-32"
        default: isLossy ? "UTF-8（含替代字符）" : encoding.rawValue
        }
    }
}

struct PlainTextTarget: Identifiable, Equatable {
    let id = UUID()
    let line: Int
    var range: NSRange? = nil
    var moveCaret = false
}

/// TextKit and the find index both use UTF-16 offsets. Keep physical lines
/// independent of the core parser's block boundaries, including CRLF and EOF.
struct PlainTextDocument: Sendable {
    let document: ReadingDocument
    let text, encoding: String
    let lineStarts: [Int]
    let displayText: String
    let columns: Int
    private let continuations: [Int]

    static func read(_ url: URL) throws -> Self {
        let source = try Reader.readSource(url)
        return try Self(source.text, encoding: source.logEncoding, url: url, byteCount: source.byteCount)
    }

    init(_ text: String, encoding: String = "UTF-8", url: URL? = nil, byteCount: Int? = nil) throws {
        self.text = text
        self.encoding = encoding
        let value = text as NSString
        let ascii = value.length == text.utf8.count
        let tabs = value.range(of: "\t", options: .literal).location != NSNotFound
        var lines = [0], breaks = [Int]()
        var cursor = 0, end = 0, contentEnd = 0, width = 0
        while cursor < value.length {
            if lines.count.isMultiple(of: 4096) { try Task.checkCancellation() }
            value.getLineStart(nil, end: &end, contentsEnd: &contentEnd, for: NSRange(location: cursor, length: 0))
            // TextKit lays out one paragraph atomically. Bound pathological
            // single-line dumps without introducing source lines or copy edits.
            while cursor < contentEnd {
                let limit = cursor + 16_384
                var next = contentEnd
                if contentEnd > limit {
                    let cluster = value.rangeOfComposedCharacterSequence(at: limit)
                    next = cluster.location > cursor ? cluster.location : NSMaxRange(cluster)
                    if next < contentEnd { breaks.append(next) }
                }
                if ascii && !tabs {
                    width = max(width, next - cursor)
                } else if (next - cursor) * (tabs ? 4 : 2) > width {
                    var cells = 0
                    for i in cursor..<next {
                        let unit = value.character(at: i)
                        cells += unit == 9 ? 4 - cells % 4 : unit < 128 ? 1 : 2
                    }
                    width = max(width, cells)
                }
                cursor = next
            }
            if contentEnd < end { lines.append(end) }
            cursor = end
        }
        columns = width
        lineStarts = lines
        continuations = breaks
        if breaks.isEmpty { displayText = text }
        else {
            var result = ""
            result.reserveCapacity(text.utf8.count + breaks.count)
            var start = 0
            for offset in breaks {
                result += value.substring(with: NSRange(location: start, length: offset - start))
                result += "\n"
                start = offset
            }
            result += value.substring(from: start)
            displayText = result
        }
        try Task.checkCancellation()
        document = Reader.parse(text, url: url, kind: .plain, byteCount: byteCount)
    }

    var byteCountLabel: String {
        let units = ["B", "KiB", "MiB", "GiB", "TiB"]
        var value = Double(document.byteCount), index = 0
        while value >= 1024, index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return value.formatted(.number.precision(.fractionLength(0...1))) + " " + units[index]
    }

    var hasContinuations: Bool { !continuations.isEmpty }

    private func count(_ starts: [Int], through offset: Int, display: Bool = false) -> Int {
        var low = 0, high = starts.count
        while low < high {
            let mid = (low + high) / 2
            if starts[mid] + (display ? mid + 1 : 0) <= offset { low = mid + 1 }
            else { high = mid }
        }
        return low
    }

    func line(at offset: Int) -> Int { max(1, count(lineStarts, through: offset)) }
    func displayOffset(_ offset: Int) -> Int { offset + count(continuations, through: offset) }
    func sourceOffset(_ offset: Int) -> Int { offset - count(continuations, through: offset, display: true) }

    func sourceRange(_ range: NSRange) -> NSRange {
        let start = sourceOffset(range.location)
        return NSRange(location: start, length: sourceOffset(NSMaxRange(range)) - start)
    }
}
#endif
