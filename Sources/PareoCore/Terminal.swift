import Foundation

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
    private static func cells(_ c: Character) -> Int {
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
    public static func wrap(_ text: String, width: Int) -> String {
        let width = max(2,width)
        if text.utf8.allSatisfy({ $0 < 128 }) {
            var bytes:[UInt8] = []; bytes.reserveCapacity(text.utf8.count + text.utf8.count/width + 1)
            var column=0
            for byte in text.utf8 {
                if byte == 10 || byte == 13 { bytes.append(byte); column=0; continue }
                let size=byte == 9 ? 4 : 1
                if column>0 && column+size>width { bytes.append(10); column=0 }
                bytes.append(byte); column+=size
            }
            return String(decoding:bytes,as:UTF8.self)
        }
        if let scalar = simpleScalarWrap(text,width:width) { return scalar }
        var result = ""; var column = 0
        for c in text {
            if c.isNewline { result.append(c); column = 0; continue }
            let size = cells(c)
            if column > 0 && column + size > width { result.append("\n"); column = 0 }
            result.append(c); column += size
        }
        return result
    }
    // Fast path for ASCII/CJK/precomposed Hangul and standalone emoji.
    // Anything that can form multi-scalar graphemes (combining marks, ZWJ,
    // variation selectors, regional indicators, skin tones) falls back to
    // Character-based wrapping; never cut a UTF-8 scalar or grapheme.
    private static func simpleScalarWrap(_ text:String,width:Int) -> String? {
        let input=Array(text.utf8)
        var output:[UInt8]=[];output.reserveCapacity(input.count+input.count/width+1)
        var i=0;var column=0
        while i<input.count {
            let byte=input[i]
            if byte<128 {
                if byte==10 || byte==13 {output.append(byte);column=0;i+=1;continue}
                let size=byte==9 ? 4:1
                if column>0 && column+size>width {output.append(10);column=0}
                output.append(byte);column+=size;i+=1;continue
            }
            let n = byte<224 ? 2 : byte<240 ? 3:4
            guard i+n<=input.count else{return nil}
            var cp=UInt32(byte & (n==2 ? 0x1F : n==3 ? 0x0F : 0x07))
            for j in 1..<n {cp=(cp<<6)|UInt32(input[i+j]&0x3F)}
            let wide=(0x3400...0x9FFF).contains(cp)||(0x3041...0x3096).contains(cp)||(0x30A1...0x30FA).contains(cp) ||
                (0x3000...0x3003).contains(cp)||(0x3008...0x3011).contains(cp)||(0x3014...0x301F).contains(cp)||(0xFF01...0xFF5E).contains(cp) ||
                (0xAC00...0xD7A3).contains(cp)||(0xF900...0xFAFF).contains(cp)||(0x20000...0x3FFFF).contains(cp) ||
                ((0x1F300...0x1FAFF).contains(cp) && !(0x1F3FB...0x1F3FF).contains(cp))
            guard wide else{return nil}
            if column>0 && column+2>width {output.append(10);column=0}
            for j in 0..<n {output.append(input[i+j])};column+=2;i+=n
        }
        return String(decoding:output,as:UTF8.self)
    }
    public static func render(_ doc: ReadingDocument, width: Int, color: Bool = false, theme: TerminalOptions.Theme = .auto, diagramRenderer: ((String) -> String?)? = nil) -> String {
        var output = ""
        output.reserveCapacity(min(doc.byteCount,16*1024*1024))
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
            case .diagram: rendered = diagramRenderer?(b.text) ?? safe(Diagrams.terminal(b.text))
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
