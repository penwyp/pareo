import Foundation
import Dispatch

public struct TerminalOptions: Sendable {
    public enum Theme: String, Sendable { case auto, light, dark }
    public var path: String?
    public var width: Int?
    public var theme: Theme = .auto
    public var printOnly = false
    public var noColor = false
    public var metrics = false
    public var graphics = false
    public var app = false
    public var help = false
    public var version = false
    public var force: DocumentKind?
    public init() {}
    public static let usage = """
    pareo [--print] [--width N] [--theme auto|light|dark] [--no-color] [--plain|--markdown] FILE
    pareo --app FILE
    pareo --graphics FILE  (macOS, Kitty/Ghostty terminal)
    cat README.md | pareo -
    """
    public enum ArgumentError: Error, LocalizedError {
        case invalid(String)
        public var errorDescription: String? { switch self { case .invalid(let value): "Invalid argument: \(value)" } }
    }
    public static func parse(_ args: [String]) throws -> Self {
        var result = Self(); var i = 0; var literal = false
        while i < args.count {
            let arg = args[i]; i += 1
            if !literal {
                switch arg {
                case "--": literal = true; continue
                case "--print", "-p": result.printOnly = true; continue
                case "--graphics": result.graphics = true; continue
                case "--metrics": result.metrics = true; continue
                case "--no-color": result.noColor = true; continue
                case "--app": result.app = true; continue
                case "--plain": result.force = .plain; continue
                case "--markdown": result.force = .markdown; continue
                case "--help", "-h": result.help = true; continue
                case "--version", "-v": result.version = true; continue
                case "--width":
                    guard i < args.count, let width = Int(args[i]), (20...1000).contains(width) else { throw ArgumentError.invalid(arg) }
                    result.width = width; i += 1; continue
                case "--theme":
                    guard i < args.count, let theme = Theme(rawValue: args[i]) else { throw ArgumentError.invalid(arg) }
                    result.theme = theme; i += 1; continue
                default:
                    if arg.hasPrefix("-") && arg != "-" { throw ArgumentError.invalid(arg) }
                }
            }
            guard result.path == nil else { throw ArgumentError.invalid(arg) }
            result.path = arg
        }
        return result
    }
}
public enum TerminalRenderer {
    // Do not emit control sequences supplied by a document (including OSC hyperlinks).
    public static func safe(_ string: String) -> String {
        // Valid Swift UTF-8 encodes C1 control scalars only as C2 80..9F.
        // Scan bytes first; the scalar filter remains the exact fall-back.
        var prior:UInt8=0
        var valid=true
        for byte in string.utf8 {
            if (byte<32 && byte != 9 && byte != 10) || byte==127 || (prior==0xC2 && (0x80...0x9F).contains(byte)) {
                valid=false;break
            }
            prior=byte
        }
        if valid { return string }
        return String(String.UnicodeScalarView(string.unicodeScalars.filter { s in
            s == "\n" || s == "\t" || (s.value >= 32 && !(127...159).contains(s.value))
        }))
    }
    public static func columns(_ string: String) -> Int {
        if string.utf8.allSatisfy({ (32...126).contains($0) }) { return string.utf8.count }
        return string.reduce(0) { sum, ch in sum + cells(ch) }
    }
    static func cells(_ c: Character) -> Int {
        if c == "\t" { return 4 }
        if c.isNewline { return 0 }
        if c.unicodeScalars.contains(where: { s in
            let n = s.value
            return (0x1100...0x115F).contains(n) || (0x2E80...0xA4CF).contains(n)  ||
                (0xAC00...0xD7A3).contains(n) || (0xF900...0xFAFF).contains(n)  ||
                (0xFE10...0xFE6F).contains(n) || (0xFF00...0xFF60).contains(n)  ||
                (0x1F000...0x1FAFF).contains(n) || (0x20000...0x3FFFF).contains(n)
        }) { return 2 }
        return 1
    }
    // Store only inserted breaks in UTF-8 offsets. Moving a partially read word
    // onto the next line only changes the column counter, never rescans the word.
    private struct WrapState {
        let width: Int
        var breaks: [Int] = []
        var column = 0
        var afterSpace = 0
        var spaceColumn = 0

        mutating func add(at start: Int, end: Int, cells: Int, space: Bool) {
            if cells == 0 {
                column = 0
                afterSpace = 0
                return
            }
            if column > 0 && column + cells > width {
                if afterSpace > 0 && column - spaceColumn + cells <= width {
                    breaks.append(afterSpace)
                    column -= spaceColumn
                } else {
                    breaks.append(start)
                    column = 0
                }
                afterSpace = 0
            }
            column += cells
            if space {
                afterSpace = end
                spaceColumn = column
            }
        }
    }

    private static func lineBreaks(_ text: String, width: Int) -> [Int] {
        let width = max(2, width)
        if text.utf8.count <= width / 4 { return [] }
        var state = WrapState(width: width)
        var offset = 0
        // ASCII, CJK, Hangul syllables and standalone emoji are common in
        // technical documents. Recheck by grapheme only for complex clusters.
        for scalar in text.unicodeScalars {
            let cp = scalar.value
            let end = offset + scalar.utf8.count
            if cp < 128 {
                state.add(at: offset, end: end, cells: cp == 9 ? 4 : (cp == 10 || cp == 13 ? 0 : 1),
                          space: cp == 32 || cp == 9)
            } else if (0xA0...0x2FF).contains(cp) || (0x2010...0x2027).contains(cp) {
                state.add(at: offset, end: end, cells: 1, space: cp == 0xA0)
            } else if (0x3400...0x9FFF).contains(cp) || (0x3000...0x3029).contains(cp) ||
                (0x3030...0x3096).contains(cp) ||
                (0x30A1...0x30FA).contains(cp) || (0xFF01...0xFF60).contains(cp) ||
                (0xAC00...0xD7A3).contains(cp) || (0xF900...0xFAFF).contains(cp) ||
                (0x20000...0x3FFFF).contains(cp) ||
                ((0x1F300...0x1FAFF).contains(cp) && !(0x1F3FB...0x1F3FF).contains(cp)) {
                state.add(at: offset, end: end, cells: 2, space: cp == 0x3000)
            } else {
                var clusters = WrapState(width: width)
                var index = 0
                for ch in text {
                    let next = index + ch.utf8.count
                    clusters.add(at: index, end: next, cells: cells(ch), space: ch.isWhitespace)
                    index = next
                }
                return clusters.breaks
            }
            offset = end
        }
        return state.breaks
    }

    public static func wrap(_ text: String, width: Int) -> String {
        let breaks = lineBreaks(text, width: width)
        guard !breaks.isEmpty else { return text }
        let bytes = text.utf8
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count + breaks.count)
        var start = bytes.startIndex
        for offset in breaks {
            let end = bytes.index(bytes.startIndex, offsetBy: offset)
            result.append(contentsOf: bytes[start..<end])
            result.append(10)
            start = end
        }
        result.append(contentsOf: bytes[start...])
        return String(decoding: result, as: UTF8.self)
    }

    // Layout is independent per diagram. Keep only one bounded batch in memory,
    // and emit the results in document order. Custom renderers stay on the caller.
    private final class DiagramBatch: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int: String] = [:]

        func render(_ blocks: [Block], indices: ArraySlice<Int>, width: Int,
                    color: Bool, theme: TerminalOptions.Theme) -> [Int: String] {
            DispatchQueue.concurrentPerform(iterations: indices.count) { offset in
                let i = indices[indices.startIndex + offset]
                let text = Diagrams.terminal(blocks[i].text, width: width, color: color, theme: theme)
                lock.withLock { values[i] = text }
            }
            return lock.withLock { values }
        }
    }

    public static func render(_ doc: ReadingDocument, width: Int, color: Bool = false, theme: TerminalOptions.Theme = .auto, diagramRenderer: ((String) -> String?)? = nil) -> String {
        var output = ""
        output.reserveCapacity(min(doc.byteCount, 16 * 1024 * 1024))
        let width = max(width, 2)
        let accent = theme == .light ? "34" : "36"
        var pending = (doc.diagramCount >= 4 && diagramRenderer == nil
            ? doc.blocks.indices.filter { doc.blocks[$0].kind == .diagram } : [])[...]
        var batch: [Int: String] = [:]
        var index = 0
        while index < doc.blocks.count {
            var b = doc.blocks[index]
            index += 1
            // Storage chunks do not mark word boundaries or reset the column.
            if b.kind == .prose || b.kind == .quote || b.kind == .list {
                while index < doc.blocks.count, doc.blocks[index].continuesPrevious {
                    b.runs += doc.blocks[index].runs
                    index += 1
                }
            }
            if !output.isEmpty && !b.continuesPrevious { output += "\n\n" }
            let rendered: String
            switch b.kind {
            case .heading:
                rendered = inline(b.runs, width: width, color: color, base: b.level <= 2 ? "1;" + accent : "1")
            case .quote:
                let bar = decorate("│", code: accent, color: color) + " "
                rendered = inline(b.runs, width: width - 2, color: color)
                    .split(separator: "\n", omittingEmptySubsequences: false).map { bar + $0 }.joined(separator: "\n")
            case .list:
                // Reader keeps the marker (including any checkbox) in its own run.
                let marker = safe(b.runs.first?.text ?? "")
                let hang = columns(marker)
                let depth = min(b.level * 2, 24, max(0, width - hang - 2))
                let prefix = String(repeating: " ", count: depth)
                let body = inline(Array(b.runs.dropFirst()), width: max(2, width - depth - hang), color: color)
                let continuation = "\n" + String(repeating: " ", count: depth + hang)
                rendered = prefix + marker + body.replacingOccurrences(of: "\n", with: continuation)
            case .rule:
                rendered = decorate(String(repeating: "─", count: max(2, min(width, 1000))), code: "2", color: color)
            case .image: rendered = "[Image: \(safe(b.text))] \(safe(b.info))"
            case .diagram:
                let current = index - 1
                if pending.first == current {
                    let indices = pending.prefix(8)
                    batch = DiagramBatch().render(doc.blocks, indices: indices, width: width, color: color, theme: theme)
                    pending = pending.dropFirst(indices.count)
                }
                if let art = diagramRenderer?(b.text) { rendered = color ? art : safe(art) }
                else {
                    // Native renderers sanitize document content before adding their own ANSI.
                    rendered = batch.removeValue(forKey: current)
                        ?? Diagrams.terminal(b.text, width: width, color: color, theme: theme)
                }
            case .table: rendered = table(b.rows, maxWidth: width, color: color)
            case .code:
                let header = color && !b.info.isEmpty && !b.continuesPrevious
                    ? decorate(safe(b.info), code: "2;" + accent, color: true) + "\n" : ""
                rendered = header + safe(b.text)
            case .plain, .html: rendered = safe(b.text)
            case .prose: rendered = inline(b.runs, width: width, color: color)
            }
            output += rendered
        }
        return output
    }

    private static func decorate(_ s: String, code: String, color: Bool) -> String {
        guard color, !code.isEmpty else { return s }
        let start = "\u{001B}[\(code)m", end = "\u{001B}[0m"
        // Explicit breaks can split a styled run across physical table rows.
        let text = s.utf8.contains(10) ? s.replacingOccurrences(of: "\n", with: end + "\n" + start) : s
        return start + text + end
    }

    // Insert ANSI only after wrapping. A style can cross a line break and
    // several adjacent runs may together form a single unbreakable word.
    private static func inline(_ runs: [Run], width: Int, color: Bool, base: String = "") -> String {
        let text = safe(runs.map(\.text).joined())
        guard color, runs.contains(where: { !$0.style.isEmpty }) else {
            return decorate(wrap(text, width: width), code: base, color: color)
        }
        var breaks = lineBreaks(text, width: width)[...]
        var result = ""
        var start = 0
        for run in runs {
            var codes = base.isEmpty ? [] : [base]
            if run.style.contains(.bold) && base.isEmpty { codes.append("1") }
            if run.style.contains(.italic) { codes.append("3") }
            if run.style.contains(.code) { codes.append("35") }
            if run.style.contains(.strike) { codes.append("9") }
            let code = codes.joined(separator: ";")
            let bytes = safe(run.text).utf8
            let end = start + bytes.count
            var cursor = bytes.startIndex
            while let next = breaks.first, next <= end {
                let split = bytes.index(bytes.startIndex, offsetBy: next - start)
                result += decorate(String(decoding: bytes[cursor..<split], as: UTF8.self), code: code, color: true) + "\n"
                cursor = split
                breaks.removeFirst()
            }
            if cursor < bytes.endIndex {
                result += decorate(String(decoding: bytes[cursor...], as: UTF8.self), code: code, color: true)
            }
            start = end
        }
        return result
    }

    private static func tableRun(_ run: Run) -> Run {
        var run = run
        if run.text.utf8.contains(9) {
            run.text = run.text.replacingOccurrences(of: "\t", with: "    ")
        }
        guard !run.style.contains(.code), run.text.contains("<") else { return run }
        run.text = run.text.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        return run
    }

    private static func table(_ source: [[[Run]]], maxWidth: Int, color: Bool) -> String {
        // Normalize once before measuring and producing either version of each cell.
        let rows = source.map { row in row.map { $0.map(tableRun) } }
        let strings = rows.map { $0.map { safe($0.map(\.text).joined()) } }
        let count = strings.map(\.count).max() ?? 0
        guard count > 0 else { return "" }
        var widths = Array(repeating: 1, count: count)
        for row in strings {
            for (i, cell) in row.enumerated() {
                let size = cell.utf8.contains(10)
                    ? cell.split(separator: "\n").map { columns(String($0)) }.max() ?? 0 : columns(cell)
                widths[i] = max(widths[i], min(80, size))
            }
        }
        // Keep one right padding space for wide glyphs even on the narrowest screens.
        let separator = maxWidth >= 4 * count + 1 ? "│ " : "│"
        let separatorWidth = columns(separator)
        let available = max(0, maxWidth - (separatorWidth + 1) * count - 1)
        var total = widths.reduce(0, +)
        if total > available {
            let natural = widths
            let minima = widths.map { min($0, max(1, min(12, available / count))) }
            let reserved = minima.reduce(0, +)
            var remaining = max(0, available - reserved)
            total -= reserved
            for i in widths.indices where widths[i] > minima[i] {
                let excess = widths[i] - minima[i]
                let share = remaining * excess / total
                widths[i] = minima[i] + share
                remaining -= share
                total -= excess
            }
            // Rescue short identifiers that would otherwise wrap by just a
            // few letters. Take space only from a substantially wider column.
            for i in widths.indices where natural[i] < 22 {
                let deficit = natural[i] - widths[i]
                guard (1...3).contains(deficit),
                      let donor = widths.indices.max(by: { widths[$0] < widths[$1] }),
                      widths[donor] >= 22, widths[donor] > natural[i] else { continue }
                widths[donor] -= deficit
                widths[i] += deficit
            }
        }

        func rowText(_ index: Int) -> [String] {
            let lines = (0..<count).map { i -> [String] in
                let value = i < strings[index].count ? strings[index][i] : ""
                let plain = wrap(value, width: widths[i]).components(separatedBy: "\n")
                let rich = color && i < rows[index].count && rows[index][i].contains(where: { !$0.style.isEmpty })
                    ? inline(rows[index][i], width: widths[i], color: true).components(separatedBy: "\n") : plain
                return zip(plain, rich).map { raw, display in
                    // A one-column cell can borrow its right padding for a wide grapheme.
                    display + String(repeating: " ", count: max(0, widths[i] + 1 - columns(raw)))
                }
            }
            let height = lines.map(\.count).max() ?? 0
            var rendered: [String] = []
            rendered.reserveCapacity(height)
            for n in 0..<height {
                var cells: [String] = []
                cells.reserveCapacity(count)
                for (i, cell) in lines.enumerated() {
                    let content = n < cell.count
                        ? cell[n]
                        : String(repeating: " ", count: widths[i] + 1)
                    cells.append(content)
                }
                let body = cells.joined(separator: separator)
                rendered.append(separator + body + "│")
            }
            return rendered
        }
        let rules = widths.map { String(repeating: "─", count: $0 + separatorWidth) }
        var output = ["┌" + rules.joined(separator: "┬") + "┐"]
        output += rowText(0)
        output.append("├" + rules.joined(separator: "┼") + "┤")
        let body = strings.indices.dropFirst().map(rowText)
        let divide = body.count >= 2 && body.contains { $0.count >= 3 }
        let divider = divide ? "├" + widths.map { String(repeating: "┄", count: $0 + separatorWidth) }.joined(separator: "┼") + "┤" : ""
        for (i, lines) in body.enumerated() {
            if divide && i > 0 { output.append(divider) }
            output += lines
        }
        output.append("└" + rules.joined(separator: "┴") + "┘")
        return output.joined(separator: "\n")
    }
}
