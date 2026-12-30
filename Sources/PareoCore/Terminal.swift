import Foundation

public struct TerminalOptions: Sendable {
    public enum Theme: String, Sendable { case auto, light, dark }
    public var path: String?
    public var width: Int?
    public var theme: Theme = .auto
    public var printOnly = false
    public var noColor = false
    public var metrics = false
    public var app = false
    public var help = false
    public var version = false
    public var force: DocumentKind?
    public init() {}
    public static let usage = """
    pareo [--print] [--width N] [--theme auto|light|dark] [--no-color] [--plain|--markdown] FILE
    pareo --app FILE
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
        String(String.UnicodeScalarView(string.unicodeScalars.filter { s in
            s == "\n" || s == "\t" || (s.value >= 32 && !(127...159).contains(s.value))
        }))
    }
    public static func columns(_ string: String) -> Int {
        string.reduce(0) { sum, ch in sum + cells(ch) }
    }
    private static func cells(_ c: Character) -> Int {
        if c == "\t" { return 4 }
        if c.isNewline { return 0 }
        if c.unicodeScalars.contains(where: { s in
            let n = s.value
            return (0x1100...0x115F).contains(n) || (0x2E80...0xA4CF).contains(n) ||
                (0xAC00...0xD7A3).contains(n) || (0xF900...0xFAFF).contains(n) ||
                (0xFE10...0xFE6F).contains(n) || (0xFF00...0xFF60).contains(n) ||
                (0x1F000...0x1FAFF).contains(n) || (0x20000...0x3FFFF).contains(n)
        }) { return 2 }
        return 1
    }
    public static func wrap(_ text: String, width: Int) -> String {
        let width = max(2,width)
        var result = ""; var column = 0
        for c in text {
            if c.isNewline { result.append(c); column = 0; continue }
            let size = cells(c)
            if column > 0 && column + size > width { result.append("\n"); column = 0 }
            result.append(c); column += size
        }
        return result
    }
    public static func render(_ doc: ReadingDocument, width: Int, color: Bool = false, theme: TerminalOptions.Theme = .auto) -> String {
        var output = ""
        for b in doc.blocks {
            if !output.isEmpty && !b.continuesPrevious { output += "\n\n" }
            let t = safe(b.text); let prefix = String(repeating: " ", count: min(b.level * 2, 24))
            let rendered: String
            switch b.kind {
            case .heading: rendered = decorate(wrap(t, width: width), code: theme == .light ? "1;34" : "1;36", color: color)
            case .quote: rendered = wrap(t, width: max(width - 2, 2)).split(separator: "\n", omittingEmptySubsequences: false).map { "│ " + $0 }.joined(separator: "\n")
            case .list: rendered = prefix + wrap(t, width: max(2,width-prefix.count))
            case .rule: rendered = String(repeating: "─", count: max(2,min(width,1000)))
            case .image: rendered = "[Image: \(t)] \(safe(b.info))"
            case .diagram: rendered = safe(Diagrams.terminal(b.text))
            case .table: rendered = table(b.rows)
            case .code,.plain,.html: rendered = t
            case .prose: rendered = wrap(t, width: width)
            }
            output += rendered
        }
        return output
    }
    private static func decorate(_ s: String, code: String, color: Bool) -> String {
        color ? "\u{001B}[\(code)m" + s + "\u{001B}[0m" : s
    }
    private static func table(_ rows: [[[Run]]]) -> String {
        let strings = rows.map { $0.map { safe($0.map(\.text).joined()) } }
        let count = strings.map(\.count).max() ?? 0
        guard count > 0 else { return "" }
        var widths = Array(repeating: 1, count: count)
        for row in strings { for (i,cell) in row.enumerated() { widths[i] = max(widths[i],min(80,columns(cell))) } }
        func rowText(_ row: [String]) -> String {
            let lines = (0..<count).map { i in wrap(i < row.count ? row[i] : "", width: widths[i]).components(separatedBy: "\n") }
            return (0..<(lines.map(\.count).max() ?? 0)).map { n in
                "│ " + lines.enumerated().map { i, c in
                    let line = n < c.count ? c[n] : ""
                    return line + String(repeating: " ", count: max(0,widths[i]-columns(line)))
                }.joined(separator: " │ ") + " │"
            }.joined(separator: "\n")
        }
        var output = [rowText(strings[0]), "├─" + widths.map { String(repeating: "─", count: $0) }.joined(separator: "─┼─") + "─┤"]
        output += strings.dropFirst().map(rowText)
        return output.joined(separator: "\n")
    }
}
