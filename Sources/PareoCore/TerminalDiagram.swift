import Foundation
import MermaidLayout

struct TerminalDiagram: Sendable {
    let available: Int

    static func render(_ source: String, width: Int, color: Bool, theme: TerminalOptions.Theme) -> String {
        let renderer = Self(available: max(20, width) - 2)
        let art = TerminalRenderer.safe(renderer.draw(source))
        guard color else { return art }
        // Add only our own SGR after layout and sanitization. Keep labels in the
        // terminal's foreground color, including on light backgrounds.
        let accent = theme == .light ? "34" : "36"
        return structure.stringByReplacingMatches(in: art, range: NSRange(art.startIndex..., in: art),
                                                   withTemplate: "\u{1B}[\(accent)m$0\u{1B}[0m")
    }

    private static let structure = try! NSRegularExpression(pattern: #"[─-╿▀-▟◀▶▲▼●◉◆◇✕]+"#)

    private func draw(_ source: String) -> String {
        func fallback(_ messages: [String]) -> String {
            source + "\n" + TerminalRenderer.wrap(messages.joined(separator: "\n"), width: available)
        }
        guard source.utf8.count <= Diagrams.byteLimit else { return fallback(Diagrams.review(source).messages) }

        // analyzePreview shares parse()'s AST and diagnose()'s structural
        // findings in a single pass. A withheld tail is never safe to drop.
        var input = source.contains("\t") ? source.replacingOccurrences(of: "\t", with: "    ") : source
        var seriesNames: [String] = []
        if input.contains("erDiagram") || input.contains("xychart") {
            let header = input.split(whereSeparator: \.isNewline).lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty && !$0.hasPrefix("%%") && $0 != "---" && !$0.contains(":") }
            if header?.hasPrefix("erDiagram") == true { input = normalizedER(input) }
            if header?.hasPrefix("xychart") == true {
                input = normalizedXY(input, names: &seriesNames)
            }
        }
        var analysis = MermaidParser.analyzePreview(input)
        if analysis.verdict != .complete, source.count <= MermaidParser.maxTextSize {
            let retry = Diagrams.retrySource(input)
            if retry != input {
                let next = MermaidParser.analyzePreview(retry)
                if next.verdict == .complete, next.diagnostics.isEmpty { analysis = next }
            }
        }
        guard analysis.verdict == .complete, analysis.diagnostics.isEmpty, let parsed = analysis.diagram else {
            var messages = analysis.diagnostics.map { d in
                "\(d.severity.rawValue): \(d.line.map { "line \($0): " } ?? "")\(d.message)"
            }
            if let tail = analysis.pending { messages.append("第 \(tail.startLine) 行的语句未完成") }
            return fallback(messages)
        }
        switch parsed {
        case .flowchart(let flow): return flowchart(flow)
        case .sequence(let seq): return sequence(seq)
        case .state(let state): return states(state)
        case .er(let er): return entities(er, source: input)
        case .classDiagram(let model): return classes(model)
        default:
            if let result = chart(parsed, seriesNames: seriesNames) { return result }
            let description = TerminalRenderer.wrap(MermaidAltText.narrate(parsed), width: available)
            return description + "\n\n" + TerminalRenderer.wrap(source, width: available)
        }
    }

    func cols(_ text: String) -> Int { TerminalRenderer.columns(text) }

    func lines(_ text: String) -> [String] {
        let clean = TerminalRenderer.safe(text)
        if clean.utf8.allSatisfy({ (32...126).contains($0) && $0 != 60 && $0 != 92 }) {
            let value = clean.trimmingCharacters(in: .whitespaces)
            return value.isEmpty ? [] : [value]
        }
        let parts = DiagramLayoutEngine.brLines(clean)
        return clean.contains("\t") ? parts.map { $0.replacingOccurrences(of: "\t", with: "    ") } : parts
    }

    func flat(_ text: String) -> String { lines(text).joined(separator: " · ") }

    func wrapped(_ text: String, to limit: Int) -> [String] {
        let width = max(2, limit)
        return lines(text).flatMap { line -> [String] in
            guard cols(line) > width else { return [line] }
            var prepared = ""
            var cursor = line.startIndex
            for token in line.split(whereSeparator: \.isWhitespace) where token.utf8.count > width {
                var rest = token
                while !rest.isEmpty {
                    var used = 0, end = rest.startIndex
                    var separator: String.Index?, camel: String.Index?
                    while end < rest.endIndex {
                        let c = rest[end]
                        if used * 100 >= width * 35, c.isUppercase, rest[rest.index(before: end)].isLowercase {
                            camel = end
                        }
                        let size = TerminalRenderer.cells(c)
                        if used + size > width { break }
                        used += size
                        rest.formIndex(after: &end)
                        if used * 100 >= width * 35, "_./(,".contains(c) { separator = end }
                    }
                    guard end < rest.endIndex else { break }
                    let split = separator ?? camel ?? end
                    prepared += line[cursor..<split] + "\n"
                    cursor = split
                    rest = rest[split...]
                }
            }
            if !prepared.isEmpty { prepared += line[cursor...] }
            return TerminalRenderer.wrap(prepared.isEmpty ? line : prepared, width: width).split(separator: "\n").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
        }
    }

    // Return the first unescaped closing quote, skipping escaped backslashes.
    private func closingQuote(in line: String, after start: String.Index) -> String.Index? {
        var escaped = false
        for i in line[line.index(after: start)...].indices {
            if escaped { escaped = false }
            else if line[i] == "\\" { escaped = true }
            else if line[i] == line[start] { return i }
        }
        return nil
    }

    func indented(_ rows: [String]) -> String {
        rows.map { row in
            var end = row.endIndex
            while end > row.startIndex && row[row.index(before: end)] == " " { row.formIndex(before: &end) }
            return end == row.startIndex ? "" : "  " + row[..<end]
        }.joined(separator: "\n")
    }
}

// MARK: - Display-column raster

struct TerminalCanvas: Sendable {
    private enum Cell: Sendable {
        case line(solid: UInt8, dashed: UInt8)
        case glyph(Character, wide: Bool)
        case continuation
        static let blank = Self.line(solid: 0, dashed: 0)

        // Four direction bits: left 1, right 2, up 4, down 8.
        static let rails = Array(" ───│┘└┴│┐┌┬│┤├┼")

        var character: Character? {
            switch self {
            case .continuation: return nil
            case .glyph(let c, _): return c
            case .line(let solid, let dashed):
                let rail = Self.rails[Int(solid | dashed)]
                if solid == 0 && rail == "─" { return "┄" }
                if solid == 0 && rail == "│" { return "┆" }
                return rail
            }
        }
    }

    let cols, rows: Int
    private var cells: [Cell]

    init?(cols: Int, rows: Int) {
        guard (1...1200).contains(cols), (1...1200).contains(rows), cols * rows <= 400_000 else { return nil }
        self.cols = cols
        self.rows = rows
        cells = Array(repeating: .blank, count: cols * rows)
    }

    // A continuation always has a leading glyph in the same row. All writers,
    // including border strokes and erasers, detach the other half first.
    private mutating func detach(_ i: Int) {
        switch cells[i] {
        case .continuation: cells[i - 1] = .blank
        case .glyph(_, true): cells[i + 1] = .blank
        default: break
        }
    }

    mutating func clearMask(_ row: Int, _ col: Int) {
        guard row >= 0, row < rows, col >= 0, col < cols else { return }
        let i = row * cols + col
        detach(i)
        cells[i] = .blank
    }

    private mutating func stroke(_ i: Int, bits: UInt8, dashed: Bool) {
        if case .line(let solid, let dash) = cells[i] {
            cells[i] = dashed ? .line(solid: solid, dashed: dash | bits) : .line(solid: solid | bits, dashed: dash)
        } else {
            detach(i)
            cells[i] = dashed ? .line(solid: 0, dashed: bits) : .line(solid: bits, dashed: 0)
        }
    }

    mutating func h(_ start: Int, _ end: Int, row: Int, dashed: Bool = false) {
        let a = min(start, end), b = max(start, end)
        guard row >= 0, row < rows, b >= 0, a < cols else { return }
        for c in max(0, a)...min(cols - 1, b) {
            stroke(row * cols + c, bits: a == b ? 3 : (c == a ? 2 : c == b ? 1 : 3), dashed: dashed)
        }
    }

    mutating func v(_ start: Int, _ end: Int, col: Int, dashed: Bool = false) {
        let a = min(start, end), b = max(start, end)
        guard col >= 0, col < cols, b >= 0, a < rows else { return }
        for r in max(0, a)...min(rows - 1, b) {
            stroke(r * cols + col, bits: a == b ? 12 : (r == a ? 8 : r == b ? 4 : 12), dashed: dashed)
        }
    }

    mutating func box(_ left: Int, _ top: Int, _ right: Int, _ bottom: Int) {
        h(left, right, row: top)
        h(left, right, row: bottom)
        v(top, bottom, col: left)
        v(top, bottom, col: right)
    }

    mutating func text(_ string: String, row: Int, col: Int, limit: Int? = nil) {
        guard row >= 0, row < rows, col >= 0, col < cols else { return }
        let end = col + min(cols - col, limit ?? cols)
        var x = col
        let value = string.contains("\t") ? string.replacingOccurrences(of: "\t", with: "    ") : string
        for c in value {
            if x >= end { break }
            let width = TerminalRenderer.cells(c)
            if width == 0 { continue }
            if x + width > end { clearMask(row, x); break }
            let i = row * cols + x
            detach(i)
            if width == 2 {
                detach(i + 1)
                cells[i + 1] = .continuation
            }
            cells[i] = .glyph(c, wide: width == 2)
            x += width
        }
    }

    func render() -> String {
        var spans: [Range<Int>] = []
        var inset = cols
        for r in 0..<rows {
            let start = r * cols
            var left = 0, right = cols
            while left < right && cells[start + left].character == " " { left += 1 }
            while right > left && cells[start + right - 1].character == " " { right -= 1 }
            if left < right { inset = min(inset, left) }
            spans.append(left..<right)
        }
        while spans.last?.isEmpty == true { spans.removeLast() }
        var output = ""
        for (r, span) in spans.enumerated() {
            if r > 0 { output.append("\n") }
            guard !span.isEmpty else { continue }
            output += String(repeating: " ", count: 2 + span.lowerBound - inset)
            for col in span {
                if let glyph = cells[r * cols + col].character { output.append(glyph) }
            }
        }
        return output
    }
}

// MARK: - Charts and structured views

extension TerminalDiagram {
    // MermaidKit starts the data array at the first '[' and drops series
    // names. Separate the two before parsing, including names like "a[1]".
    private func normalizedXY(_ input: String, names: inout [String]) -> String {
        input.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { raw in
            let row = raw.trimmingCharacters(in: .whitespaces)
            guard row.hasPrefix("bar ") || row.hasPrefix("line "),
                  let space = row.firstIndex(of: " ") else { return String(raw) }
            var cursor = space
            while cursor < row.endIndex && row[cursor] != "[" {
                if row[cursor] == "\"" || row[cursor] == "'" {
                    guard let end = closingQuote(in: row, after: cursor) else { return String(raw) }
                    cursor = end
                }
                row.formIndex(after: &cursor)
            }
            guard cursor < row.endIndex else { return String(raw) }
            names.append(row[space..<cursor].trimmingCharacters(in: CharacterSet(charactersIn: " \"'")))
            return String(row[..<space]) + " " + row[cursor...]
        }.joined(separator: "\n")
    }

    func chart(_ diagram: MermaidDiagram, seriesNames: [String] = []) -> String? {
        let limit = max(18, available - 2)
        // Bound the fraction before conversion to Int, including overflow
        // of a division whose operands were both finite.
        func fraction(_ value: Double, of total: Double) -> Double {
            guard total.isFinite, total > 0, value.isFinite else { return 0 }
            let ratio = value / total
            return ratio.isFinite ? min(1, max(0, ratio)) : 0
        }
        var rows: [String] = []
        // Keep the chart's marks in a fixed gutter. Only labels wrap.
        func item(_ text: String, _ prefix: String = "") {
            let gutter = cols(prefix)
            let parts = wrapped(text, to: limit - gutter)
            for (i, part) in parts.enumerated() {
                rows.append((i == 0 ? prefix : String(repeating: " ", count: gutter)) + part)
            }
        }
        func fields(_ values: String?...) -> String {
            values.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        func number(_ value: Double) -> String {
            Int(exactly: value).map(String.init) ?? String(value)
        }
        var currentSection = ""
        func section(_ name: String) {
            if currentSection != name, !name.isEmpty { item(name, "▸ ") }
            currentSection = name
        }
        func link(_ from: String, _ to: String, _ label: String? = nil, arrow: Bool = true) {
            let middle = label.map { "── \($0) " } ?? ""
            item("\(from) \(middle)\(arrow ? "──▶" : "───") \(to)", "  ")
        }

        let span = min(36, limit / 3)
        if let title = diagram.titleText { item(title, "◆ ") }
        switch diagram {
        case .xychart(let d):
            item(fields(d.xAxisTitle, d.categories.joined(separator: ", ")), "x → ")
            let bounds = [d.yMin, d.yMax].compactMap { $0 }.map(number).joined(separator: " … ")
            if d.yAxisTitle != nil || !bounds.isEmpty { item(fields(d.yAxisTitle, bounds), "y ↑ ") }
            let values = d.series.flatMap(\.values)
            let low = min(d.yMin ?? 0, values.min() ?? 0)
            let high = max(d.yMax ?? 0, values.max() ?? 0)
            let levels = Array("▁▂▃▄▅▆▇█")
            for (i, series) in d.series.enumerated() {
                let name = seriesNames.count == d.series.count && !seriesNames[i].isEmpty ? seriesNames[i] : "系列 \(i + 1)"
                item(fields(name, series.kind == .bar ? "bar" : "line"), "┌─ ")
                let spark = series.values.map { value in
                    let ratio = fraction(value - low, of: high - low)
                    return levels[Int((ratio * Double(levels.count - 1)).rounded())]
                }
                item(String(spark), "│  ")
                item(series.values.map(number).joined(separator: ", "), "└─ ")
            }
        case .pie(let d):
            let total = d.slices.reduce(0) { $0 + $1.value }
            for slice in d.slices {
                let share = fraction(slice.value, of: total)
                let length = min(span, max(share > 0 ? 1 : 0, Int((Double(span) * share).rounded())))
                let bar = String(repeating: "█", count: length) + String(repeating: " ", count: span - length)
                let mark = bar + String(format: " %5.1f%%", share * 100)
                let label = "\(slice.label) (\(number(slice.value)))"
                if limit < 28 {
                    rows.append(mark)
                    item(label, "  ")
                } else {
                    item(label, mark + "  ")
                }
            }
        case .gantt(let d):
            let days = d.tasks.map(\.end).filter(\.isFinite).max() ?? 0
            for task in d.tasks {
                section(task.section)
                let start = min(span - 1, Int(fraction(task.start, of: days) * Double(span)))
                let finish = Int((fraction(task.end, of: days) * Double(span)).rounded())
                let end = task.isMilestone ? start + 1 : min(span, max(start + 1, finish))
                let fill = task.isMilestone ? "◆" : String(repeating: "█", count: end - start)
                let bar = String(repeating: "─", count: start) + fill + String(repeating: "─", count: span - end)
                let status = task.status == .normal ? nil : task.status.rawValue
                item(fields(task.label, task.isMilestone ? nil : number(task.length) + "d", status), "├\(bar)┤ ")
            }
        case .timeline(let d):
            for period in d.periods {
                section(period.section)
                item(period.label, "● ")
                for (i, event) in period.events.enumerated() {
                    item(event, i == period.events.count - 1 ? "│  └─ " : "│  ├─ ")
                }
            }
        case .mindmap(let d):
            item(d.root.label, "● ")
            func children(_ node: MindmapNode, _ path: String) {
                for (i, child) in node.children.enumerated() {
                    let last = i == node.children.count - 1
                    item(child.label, path + (last ? "└─ " : "├─ "))
                    let next = path + (last ? "   " : "│  ")
                    children(child, String(next.suffix(limit / 6 * 3)))
                }
            }
            children(d.root, "")
        case .gitGraph(let d):
            let showLanes = d.branches.count * 2 <= limit / 3
            for commit in d.commits {
                section(commit.branch)
                let dot = commit.isMerge ? "◆ " : "● "
                let lanes = showLanes ? d.branches.map { $0 == commit.branch ? dot : "│ " }.joined() : dot
                let merged = commit.isMerge ? commit.parents.last.map { "← " + d.commits[$0].branch } : nil
                item(fields(commit.id, merged, commit.tag.map { "(\($0))" }), lanes)
            }
        case .kanban(let d):
            for column in d.columns {
                item(column.title, "▸ ")
                for card in column.cards {
                    item(fields(card.ticket, card.text, card.priority), "  □ ")
                }
            }
        case .journey(let d):
            for task in d.tasks {
                section(task.section)
                let score = max(0, min(5, task.score))
                let rating = String(repeating: "●", count: score) + String(repeating: "○", count: 5 - score)
                item(fields(task.label, task.actors.joined(separator: ", ")), rating + " ")
            }
        case .block(let d):
            let columns = max(1, d.columns)
            var cells: [String] = []
            for (i, block) in d.blocks.enumerated() {
                if block.shape != .space {
                    cells.append(block.id == block.label ? block.label : "\(block.label) [\(block.id)]")
                }
                if (i + 1) % columns == 0 || i + 1 == d.blocks.count {
                    if !cells.isEmpty { item(cells.joined(separator: " │ "), "▣ ") }
                    cells.removeAll(keepingCapacity: true)
                }
            }
            for edge in d.edges { link(edge.from, edge.to, edge.label) }
        case .architecture(let d):
            var groups = Dictionary(grouping: d.services, by: { $0.group ?? "" })
            for group in d.groups {
                item(group.label, "▸ ")
                for node in groups.removeValue(forKey: group.id) ?? [] {
                    item(fields(node.label == node.id ? nil : node.label, node.id, node.icon), "  └─ ")
                }
            }
            for node in d.services where groups[node.group ?? ""] != nil {
                item(fields(node.label == node.id ? nil : node.label, node.id, node.icon), node.isJunction ? "● " : "□ ")
            }
            for edge in d.edges { link(edge.from, edge.to, arrow: edge.arrow) }
        case .c4(let d):
            for node in d.elements {
                item(fields("\(node.label) [\(node.alias)]", node.technology, node.descr), node.external ? "◇ " : "□ ")
            }
            for rel in d.relations { link(rel.from, rel.to, fields(rel.label, rel.technology)) }
        case .quadrant(let d):
            if d.xAxisLeft != nil || d.xAxisRight != nil { item(fields(d.xAxisLeft, d.xAxisRight), "x → ") }
            if d.yAxisBottom != nil || d.yAxisTop != nil { item(fields(d.yAxisBottom, d.yAxisTop), "y ↑ ") }
            let groups = Dictionary(grouping: d.points) { p in
                p.y >= 0.5 ? (p.x >= 0.5 ? 0 : 1) : (p.x >= 0.5 ? 3 : 2)
            }
            for (i, arrow) in ["↗", "↖", "↙", "↘"].enumerated() {
                let name = d.quadrants.indices.contains(i) ? d.quadrants[i] : nil
                item(fields("Q\(i + 1)", name), arrow + " ")
                for point in groups[i] ?? [] {
                    item("\(point.label) (\(number(point.x)), \(number(point.y)))", "  • ")
                }
            }
        case .packet(let d):
            let ranges = d.fields.map { $0.startBit == $0.endBit ? "\($0.startBit)" : "\($0.startBit)–\($0.endBit)" }
            let width = ranges.map(cols).max() ?? 0
            for (field, bits) in zip(d.fields, ranges) {
                let padding = String(repeating: " ", count: width - cols(bits))
                item(field.label, "│ \(padding)\(bits) │ ")
            }
        default: return nil
        }
        return indented(rows)
    }
}

// MARK: - Sequence diagrams

extension TerminalDiagram {
    func sequence(_ seq: SequenceDiagram) -> String {
        let people = seq.participants
        guard !people.isEmpty else { return "" }
        let ids = people.indices
        let index = Dictionary(ids.map { (people[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        var events = seq.events
        if events.isEmpty {
            let notes = Dictionary(grouping: seq.notes.indices) { seq.notes[$0].afterMessage }
            for i in 0...seq.messages.count {
                for j in notes[i] ?? [] { events.append(.note(j)) }
                if i < seq.messages.count { events.append(.message(i)) }
            }
        }

        func arrow(_ m: SequenceDiagram.Message, right: Bool, length: Int) -> String {
            let stroke = m.dashed ? "┄" : "─"
            let body = String(repeating: stroke, count: max(0, length - 1))
            let head: String
            switch m.head {
            case .both: return length < 2 ? "◀" : "◀" + String(body.dropFirst()) + "▶"
            case .filled: head = right ? "▶" : "◀"
            case .open: head = right ? ">" : "<"
            case .cross: head = "✕"
            case .none: head = stroke
            }
            return right ? body + head : head + body
        }
        func divider(_ i: Int) -> String {
            switch seq.fragments[i].kind {
            case .par: "and"
            case .critical: "option"
            default: "else"
            }
        }
        func caption(_ m: SequenceDiagram.Message) -> String {
            (m.number.map { "\($0). " } ?? "") + m.text
        }

        // Four cells hold two borders and one wide glyph. If even this won't
        // fit, keep source order and use numbered participants on each arrow.
        let minimum = people.count * 5 - 1
        if minimum + (seq.fragments.isEmpty ? 0 : 2) > available {
            func ref(_ id: String) -> String { index[id].map { "[\($0 + 1)]" } ?? flat(id) }
            var rows = people.map { ref($0.id) + " " + flat($0.label) }
            for box in seq.boxes {
                rows.append("╰─ " + flat(box.label ?? "") + " " + box.memberIDs.map(ref).joined(separator: " "))
            }
            var depth = 0
            for event in events {
                switch event {
                case .message(let i):
                    let m = seq.messages[i]
                    rows.append("\(ref(m.from)) \(arrow(m, right: true, length: 4)) \(ref(m.to))  \(caption(m))")
                case .note(let i):
                    let note = seq.notes[i]
                    rows.append("◇ " + note.ids.map(ref).joined(separator: " ") + " " + note.text)
                case .open(let i):
                    guard seq.fragments.indices.contains(i) else { continue }
                    depth += 1
                    let f = seq.fragments[i]
                    rows.append("┌─ " + f.kind.rawValue + " " + (f.label ?? ""))
                case .divider(let i, let label):
                    guard depth > 0, seq.fragments.indices.contains(i) else { continue }
                    rows.append("├┄ " + divider(i) + " " + (label ?? ""))
                case .close:
                    guard depth > 0 else { continue }
                    depth -= 1
                    rows.append("└─")
                case .activate(let id): rows.append("┃ " + ref(id))
                case .deactivate(let id): rows.append("│ " + ref(id))
                case .create(let id): rows.append("＋ " + ref(id))
                case .destroy(let id): rows.append("✕ " + ref(id))
                }
            }
            return indented(rows.flatMap { wrapped($0, to: available) })
        }

        // Reserve the short names first, then share the rest between long
        // names. Message length never widens the diagram.
        let names = people.map { lines($0.label).map(cols).max() ?? 0 }
        var widths = names.map { max(6, $0 + 4) }
        let gaps = people.count - 1
        let span = min(available, max(people.count * 34, widths.reduce(0, +) + gaps))
        let inset = min(4, seq.fragments.count, (span - minimum) / 2)
        var space = span - 2 * inset - gaps
        if widths.reduce(0, +) > space { widths = names.map { max(4, $0 + 2) } }
        for (rank, i) in ids.sorted(by: { widths[$0] < widths[$1] }).enumerated() {
            let remaining = people.count - rank
            let share = space / remaining
            let avoidOrphan = share > 4 && widths[i] == share + 1 && remaining > 1
            widths[i] = min(widths[i], share + (avoidOrphan ? 1 : 0))
            space -= widths[i]
        }
        var next = inset
        let left = ids.map { i in
            defer { next += widths[i] + 1 }
            return next + (2 * i + 1) * space / (2 * people.count)
        }
        let x = ids.map { left[$0] + (widths[$0] - 1) / 2 }
        let labels = ids.map { wrapped(people[$0].label, to: widths[$0] - 2) }
        func repeatGlyph(_ glyph: String, _ n: Int) -> String { String(repeating: glyph, count: n) }
        func centered(_ text: String, _ width: Int, fill: String = " ") -> String {
            let pad = max(0, width - cols(text))
            return repeatGlyph(fill, pad / 2) + text + repeatGlyph(fill, pad - pad / 2)
        }

        // Only single-column rails live in this reusable row. Overlaying a
        // label replaces a whole display-column span, never part of a glyph.
        var rails = Array(repeating: Character(" "), count: span)
        var rows: [String] = []
        func row(_ text: String, at start: Int) {
            let width = cols(text)
            guard width <= rails.count else { return }
            let start = min(max(0, start), rails.count - width)
            let end = start + width
            rows.append(String(rails[..<start]) + text + String(rails[end...]))
        }
        func heads(_ indices: [Int]) {
            guard let height = indices.map({ labels[$0].count }).max() else { return }
            for line in -1...height {
                var head = "", cursor = 0
                for i in indices {
                    head += repeatGlyph(" ", left[i] - cursor)
                    let size = widths[i] - 2
                    switch line {
                    case -1: head += "┌" + repeatGlyph("─", size) + "┐"
                    case height: head += "└" + repeatGlyph("─", size) + "┘"
                    default:
                        let j = line - (height - labels[i].count) / 2
                        let label = labels[i].indices.contains(j) ? labels[i][j] : ""
                        head += "│" + centered(label, size) + "│"
                    }
                    cursor = left[i] + widths[i]
                }
                rows.append(head)
            }
        }
        for box in seq.boxes {
            let members = box.memberIDs.compactMap { index[$0] }
            guard let a = members.min(), let b = members.max() else { continue }
            let size = left[b] + widths[b] - left[a] - 2
            let title = wrapped(box.label ?? "", to: size)
            for line in title.dropLast() { row(centered(line, size), at: left[a] + 1) }
            row("╭" + centered(title.last ?? "", size, fill: "─") + "╮", at: left[a])
        }
        let created = Set(events.compactMap { event -> String? in
            if case .create(let id) = event { return id }
            return nil
        })
        let initial = ids.filter { !created.contains(people[$0].id) }
        heads(initial)
        for i in initial { rails[x[i]] = "│" }
        var activation = Array(repeating: 0, count: people.count)
        func activate(_ id: String, _ delta: Int) {
            guard let i = index[id] else { return }
            activation[i] = max(0, activation[i] + delta)
            if rails[x[i]] != " " { rails[x[i]] = activation[i] > 0 ? "┃" : "│" }
        }

        var depth = 0
        func frame(_ text: String, divider: Bool) {
            let edge = min(depth, inset) - 1
            let right = span - edge - 1
            let parts = wrapped(text, to: right - edge - 4)
            let bar = divider ? "┄" : "─"
            let tab = bar + " " + (parts.first ?? "") + " "
            row((divider ? "├" : "┌") + tab + repeatGlyph(bar, right - edge - 1 - cols(tab)) + (divider ? "┤" : "┐"), at: edge)
            rails[edge] = "│"
            rails[right] = "│"
            for part in parts.dropFirst() { row(part, at: edge + 2) }
        }
        for event in events {
            let margin = min(depth, inset)
            let room = span - 2 * margin
            switch event {
            case .message(let i):
                let m = seq.messages[i]
                guard let a = index[m.from], let b = index[m.to] else { continue }
                let start = min(x[a], x[b]), gap = abs(x[a] - x[b]) - 1
                let loopRoom = (a + 1 < x.count ? x[a + 1] : span - margin) - x[a] - 1
                let beside = a == b && loopRoom >= 8
                let limit = beside ? min(28, loopRoom) : (gap >= 8 ? gap : min(room, 16))
                var parts = wrapped(caption(m), to: limit)
                // Keep a number with its message even before a long CJK run.
                if let n = m.number, parts.count > 1, parts.first == "\(n).", limit >= cols("\(n). ") + 4 {
                    let prefix = "\(n). "
                    parts = wrapped(m.text, to: limit - cols(prefix))
                    if !parts.isEmpty { parts[0] = prefix + parts[0] }
                }
                for line in parts {
                    let center = (x[a] + x[b] - cols(line) + 1) / 2
                    row(line, at: beside ? start + 1 : min(span - margin - cols(line), max(margin, center)))
                }
                if a == b {
                    let length = max(1, min(4, span - margin - start - 2))
                    let stroke = m.dashed ? "┄" : "─"
                    let first = m.head == .both ? "◀" : stroke
                    row(first + repeatGlyph(stroke, length - 1) + "┐", at: start + 1)
                    row(arrow(m, right: false, length: length) + "┘", at: start + 1)
                } else {
                    row(arrow(m, right: x[a] < x[b], length: gap), at: start + 1)
                }
                if m.activatesTarget { activate(m.to, 1) }
                if m.deactivatesSender { activate(m.from, -1) }
            case .note(let i):
                let note = seq.notes[i], anchors = note.ids.compactMap { index[$0].map { x[$0] } }
                guard let a = anchors.min(), let b = anchors.max() else { continue }
                let side = note.position == .leftOf ? a - margin : span - margin - b - 1
                let limit = note.position == .over || side < 8 ? room : side
                let parts = wrapped(note.text, to: limit - 4)
                let size = (parts.map(cols).max() ?? 0) + 4
                let origin: Int
                switch note.position {
                case .leftOf: origin = a - size
                case .rightOf: origin = b + 1
                case .over: origin = (a + b - size + 1) / 2
                }
                let pos = max(margin, min(origin, span - margin - size))
                row("╭" + repeatGlyph("─", size - 2) + "╮", at: pos)
                for line in parts { row("│ " + centered(line, size - 4) + " │", at: pos) }
                row("╰" + repeatGlyph("─", size - 2) + "╯", at: pos)
            case .open(let i):
                guard inset > 0, seq.fragments.indices.contains(i) else { continue }
                depth += 1
                let f = seq.fragments[i]
                frame(f.kind.rawValue + " " + (f.label ?? ""), divider: false)
            case .divider(let i, let label):
                guard depth > 0, inset > 0, seq.fragments.indices.contains(i) else { continue }
                frame(divider(i) + " " + (label ?? ""), divider: true)
            case .close:
                guard depth > 0, inset > 0 else { continue }
                let edge = min(depth, inset) - 1
                depth -= 1
                row("└" + repeatGlyph("─", span - 2 * edge - 2) + "┘", at: edge)
                if depth < inset { rails[edge] = " "; rails[span - edge - 1] = " " }
            case .activate(let id): activate(id, 1)
            case .deactivate(let id): activate(id, -1)
            case .create(let id):
                guard let i = index[id] else { continue }
                let style = repeatGlyph("─", widths[i] - 2)
                row("┌" + style + "┐", at: left[i])
                for line in labels[i] { row("│" + centered(line, widths[i] - 2) + "│", at: left[i]) }
                row("└" + style + "┘", at: left[i])
                rails[x[i]] = "│"
            case .destroy(let id):
                guard let i = index[id] else { continue }
                row("✕", at: x[i])
                rails[x[i]] = " "
                activation[i] = 0
            }
        }
        if rows.count > 20 { heads(ids.filter { rails[x[$0]] != " " }) }
        return indented(rows)
    }
}

// MARK: - Flowcharts

extension TerminalDiagram {
    private static let cw: CGFloat = 7, ch: CGFloat = 14

    private func measure(_ text: String, _ fontSize: Double) -> CGSize {
        let parts = lines(text)
        return CGSize(width: CGFloat(max(1, parts.map(cols).max() ?? 0)) * Self.cw,
                      height: CGFloat(max(1, parts.count)) * Self.ch)
    }

    // A vertical layout can still have several verbose siblings in one row.
    // Budget for box padding and gaps before layout, leaving short labels intact.
    private func verticalLabels(_ flow: Flowchart) -> Flowchart {
        var result = flow
        let children = Dictionary(grouping: flow.edges, by: \.from)
        var incoming = Dictionary(grouping: flow.edges, by: \.to).mapValues(\.count)
        var queue = flow.nodes.map(\.id).filter { incoming[$0] == nil }
        var rank: [String: Int] = [:]
        var cursor = 0
        while cursor < queue.count {
            let id = queue[cursor]
            cursor += 1
            for edge in children[id] ?? [] {
                rank[edge.to] = max(rank[edge.to, default: 0], rank[id, default: 0] + edge.length)
                incoming[edge.to, default: 0] -= 1
                if incoming[edge.to] == 0 { queue.append(edge.to) }
            }
        }
        // Cyclic or cross-scope links may have no topological rank. Do not
        // squeeze them all into the first row.
        let placed = Set(queue)
        let layers = Dictionary(grouping: flow.nodes.indices.filter { placed.contains(flow.nodes[$0].id) }) {
            rank[flow.nodes[$0].id] ?? 0
        }
        for layer in layers.values {
            var room = available - (flow.subgraphs.isEmpty ? 0 : 10) + 2 - 8 * layer.count
            let widths = layer.map { i in (i, lines(flow.nodes[i].label).map(cols).max() ?? 0) }
            for (n, pair) in widths.sorted(by: { $0.1 < $1.1 }).enumerated() {
                let (i, width) = pair
                let budget = max(12, room / (layer.count - n))
                if width > budget {
                    result.nodes[i].label = wrapped(flow.nodes[i].label, to: budget).joined(separator: "\n")
                }
                room -= max(4, min(budget, width))
            }
        }
        return result
    }

    private func flowchart(_ parsed: Flowchart, bars: Set<String> = []) -> String {
        var flow = parsed
        guard flow.nodes.count <= 80, flow.edges.count <= 100 else { return adjacency(flow) }
        for i in flow.subgraphs.indices { flow.subgraphs[i].label = flat(flow.subgraphs[i].label) }
        let horizontal = flow.direction == .leftRight || flow.direction == .rightLeft
        func plan(_ chart: Flowchart) -> FlowPlan {
            let layout = DiagramLayoutEngine.layout(chart, measure: measure)
            return FlowPlan(chart: chart, layout: layout)
        }
        let original = plan(horizontal ? flow : verticalLabels(flow))
        var best = original
        if horizontal && original.width > max(20, available) {
            var alt = flow
            alt.direction = .topDown
            for i in alt.subgraphs.indices {
                if alt.subgraphs[i].direction == .leftRight || alt.subgraphs[i].direction == .rightLeft {
                    alt.subgraphs[i].direction = .topDown
                }
            }
            let vertical = plan(verticalLabels(alt))
            if vertical.width < original.width { best = vertical }
        }
        guard var result = drawFlow(best, bars: bars) else { return adjacency(flow) }
        if !result.missing.isEmpty, best.width < original.width,
           let other = drawFlow(original, bars: bars), other.missing.count < result.missing.count { result = other }
        if result.missing.isEmpty { return result.art }
        let note = ["以下文字可能显示不全，可用 pareo --app 查看原图"] + result.missing.map { "• " + $0 }
        return result.art + "\n\n" + indented(note.flatMap { wrapped($0, to: available) })
    }

    private func adjacency(_ flow: Flowchart) -> String {
        let header = "按起点分组 · \(flow.nodes.count) 个节点 · \(flow.edges.count) 条边 · pareo --app 可查看整图"
        var rows = wrapped(header, to: available)
        let ids = flow.subgraphs.map(\.id) + flow.nodes.map(\.id)
        var names: [String: String] = [:]
        for group in flow.subgraphs { names[group.id] = flat(group.label) }
        for node in flow.nodes { names[node.id] = flat(node.label) }
        let visible = flow.edges.filter { !$0.invisible }
        let groups = Dictionary(grouping: visible, by: \.from)
        let targets = Set(visible.map(\.to))
        for id in ids {
            let edges = groups[id] ?? []
            if edges.isEmpty && targets.contains(id) { continue }
            rows += wrapped(names[id] ?? id, to: available)
            for (i, edge) in edges.enumerated() {
                let rail = edge.dashed ? "┄" : "─"
                let label = edge.label.map { " " + flat($0) + " " + rail } ?? ""
                let tip = edge.head == .circle ? "○" : edge.head == .cross ? "✕" : "▶"
                let prefix = i == edges.count - 1 ? "└" : "├"
                let link = (edge.backArrow ? "◀" : "") + rail + label + (edge.hasArrow ? tip : "")
                let text = link + " " + (names[edge.to] ?? edge.to)
                let parts = wrapped(text, to: available - 3)
                for (j, part) in parts.enumerated() {
                    rows.append("  " + (j == 0 ? prefix : " ") + part)
                }
            }
        }
        return indented(rows)
    }

    private struct FlowPlan {
        let chart: Flowchart
        let layout: FlowchartLayout
        let x0, y0, width, height: Int

        init(chart: Flowchart, layout: FlowchartLayout) {
            self.chart = chart
            self.layout = layout
            // Include negative waypoints and the full extent of centered
            // captions. Layout.size alone can omit a leftward return route.
            var bounds = CGRect.null
            for frame in layout.nodes.map(\.frame) + layout.containers.map(\.frame) {
                bounds = bounds.union(frame)
            }
            for edge in layout.edges where !edge.invisible {
                for p in edge.points { bounds = bounds.union(CGRect(origin: p, size: .zero)) }
                if let p = edge.labelPoint, let label = edge.label {
                    let lines = DiagramLayoutEngine.brLines(label)
                    let w = CGFloat((lines.map(TerminalRenderer.columns).max() ?? 0) + 2) * cw
                    let h = CGFloat(lines.count) * ch
                    bounds = bounds.union(CGRect(x: p.x - w/2, y: p.y - h/2, width: w, height: h))
                }
            }
            if bounds.isNull { bounds = CGRect(origin: .zero, size: layout.size) }
            x0 = Int((bounds.minX / cw).rounded())
            y0 = Int((bounds.minY / ch).rounded())
            width = Int((bounds.maxX / cw).rounded()) - x0 + 1
            height = Int((bounds.maxY / ch).rounded()) - y0 + 1
        }

        func x(_ n: CGFloat) -> Int { Int((n / cw).rounded()) - x0 }
        func y(_ n: CGFloat) -> Int { Int((n / ch).rounded()) - y0 }
    }

    private struct Bounds {
        let l, t, r, b: Int

        func overlaps(_ other: Bounds) -> Bool {
            l <= other.r && r >= other.l && t <= other.b && b >= other.t
        }

        func shifted(_ dx: Int) -> Bounds { Bounds(l: l + dx, t: t, r: r + dx, b: b) }

        func onBorder(_ x: Int, _ y: Int) -> Bool {
            ((x == l || x == r) && t <= y && y <= b) || ((y == t || y == b) && l <= x && x <= r)
        }
    }

    // Some branching layouts align two siblings to the same parent port,
    // leaving intersecting frames. Separate them only when there is spare
    // space on the row and all wire endpoints can stay exactly where they are.
    private func separate(_ frames: [Bounds], in plan: FlowPlan) -> [Bounds]? {
        var boxes = frames
        let order = boxes.indices.sorted { boxes[$0].l < boxes[$1].l }
        var moved = false
        for (n, right) in order.enumerated() {
            for left in order.prefix(n) where boxes[left].overlaps(boxes[right]) {
                let a = boxes[left], b = boxes[right]
                let delta = a.r + 2 - b.l
                let shift = min(a.l, max(delta / 2, b.r + delta - plan.width + 1))
                guard shift * 2 < a.r - a.l, (delta - shift) * 2 < b.r - b.l,
                      b.r + delta - shift < plan.width else { return nil }
                boxes[left] = a.shifted(-shift)
                boxes[right] = b.shifted(delta - shift)
                moved = true
            }
        }
        if moved {
            for edge in plan.layout.edges where !edge.invisible {
                for p in [edge.start, edge.end] {
                    let x = plan.x(p.x), y = plan.y(p.y)
                    if frames.contains(where: { $0.onBorder(x, y) }) &&
                        !boxes.contains(where: { $0.onBorder(x, y) }) { return nil }
                }
            }
        }
        return boxes
    }

    private struct Point: Hashable {
        var x, y: Int
    }

    // Rounding can collapse the last straight run to just the elbow. Move
    // the crossbar one cell away from the box when the previous leg allows.
    private func route(_ edge: FlowchartLayout.PlacedEdge, in plan: FlowPlan, boxes: [Bounds]) -> [Point] {
        var path: [Point] = []
        for p in edge.points {
            let point = Point(x: plan.x(p.x), y: plan.y(p.y))
            if point != path.last { path.append(point) }
        }
        guard path.count >= 4 else { return path }
        func extend(from i: Int, step: Int) {
            let p = path[i], a = path[i + step], b = path[i + 2 * step], c = path[i + 3 * step]
            let dx = a.x - p.x, dy = a.y - p.y
            guard abs(dx) + abs(dy) == 1,
                  dx * (b.x - a.x) + dy * (b.y - a.y) == 0,
                  dx * (c.x - b.x) + dy * (c.y - b.y) >= 2 else { return }
            let area = Bounds(l: min(a.x, b.x) + dx, t: min(a.y, b.y) + dy,
                              r: max(a.x, b.x) + dx, b: max(a.y, b.y) + dy)
            guard !boxes.contains(where: area.overlaps) else { return }
            path[i + step] = Point(x: a.x + dx, y: a.y + dy)
            path[i + 2 * step] = Point(x: b.x + dx, y: b.y + dy)
        }
        if edge.hasArrow { extend(from: path.count - 1, step: -1) }
        if edge.backArrow { extend(from: 0, step: 1) }
        return path
    }

    private func drawFlow(_ plan: FlowPlan, bars: Set<String>) -> (art: String, missing: [String])? {
        guard plan.width <= max(min(available, 1200) * 4, 480),
              var canvas = TerminalCanvas(cols: plan.width, rows: plan.height) else { return nil }
        let layout = plan.layout
        var reserved: [Bounds] = []
        func bounds(_ frame: CGRect) -> Bounds {
            Bounds(l: plan.x(frame.minX), t: plan.y(frame.minY), r: plan.x(frame.maxX), b: plan.y(frame.maxY))
        }
        func free(_ area: Bounds) -> Bool {
            area.l >= 0 && area.r < plan.width && area.t >= 0 && area.b < plan.height &&
                !reserved.contains(where: area.overlaps)
        }
        let edges = layout.edges.filter { !$0.invisible }
        let frames = layout.nodes.map { node in
            if node.shape == .stateStart || node.shape == .stateEnd {
                let x = plan.x(node.frame.midX), y = plan.y(node.frame.midY)
                return Bounds(l: x, t: y, r: x, b: y)
            }
            return bounds(node.frame)
        }
        guard let boxes = separate(frames, in: plan) else { return nil }
        let paths = edges.map { route($0, in: plan, boxes: boxes) }
        let ports = Set(paths.compactMap(\.first) + paths.compactMap(\.last))
        var terminals: [Point] = []
        for (edge, path) in zip(edges, paths) {
            for (a, b) in zip(path, path.dropFirst()) {
                if a.x != b.x { canvas.h(a.x, b.x, row: a.y, dashed: edge.dashed) }
                if a.y != b.y { canvas.v(a.y, b.y, col: b.x, dashed: edge.dashed) }
            }
        }
        for group in layout.containers {
            let a = bounds(group.frame)
            canvas.box(a.l, a.t, a.r, a.b)
            let title = group.label
            let start = max(a.l + 1, (a.l + a.r + 1 - cols(title)) / 2)
            canvas.text(title, row: a.t + 1, col: start, limit: a.r - start)
            reserved += [Bounds(l: a.l, t: a.t, r: a.r, b: a.t + 1),
                         Bounds(l: a.l, t: a.b, r: a.r, b: a.b),
                         Bounds(l: a.l, t: a.t, r: a.l, b: a.b),
                         Bounds(l: a.r, t: a.t, r: a.r, b: a.b)]
        }
        for (node, box) in zip(layout.nodes, boxes) {
            let label = lines(node.label)
            var a = box
            // Keep side ports off the new corners. An existing vertical
            // stroke at the old bottom naturally extends to the new border.
            if a.b - a.t == label.count + 2, !label.isEmpty,
               !ports.contains(Point(x: a.l, y: a.b - 1)), !ports.contains(Point(x: a.r, y: a.b - 1)),
               !ports.contains(Point(x: a.l, y: a.b)), !ports.contains(Point(x: a.r, y: a.b)) {
                a = Bounds(l: a.l, t: a.t, r: a.r, b: a.b - 1)
            }
            guard free(a) else { return nil }
            reserved.append(a)
            if node.shape == .stateStart || node.shape == .stateEnd {
                terminals.append(Point(x: a.l, y: a.t))
                canvas.text(node.label, row: a.t, col: a.l)
                continue
            }
            guard a.b - a.t - 1 >= label.count, a.r - a.l - 1 >= (label.map(cols).max() ?? 0) else { return nil }
            for y in a.t...a.b {
                for x in a.l...a.r { canvas.clearMask(y, x) }
            }
            if bars.contains(node.id) {
                let rail = String(repeating: "━", count: a.r - a.l + 1)
                canvas.text(rail, row: a.t, col: a.l)
                canvas.text(rail, row: a.b, col: a.l)
            } else {
                canvas.box(a.l, a.t, a.r, a.b)
                canvas.style(node.shape, left: a.l, top: a.t, right: a.r, bottom: a.b)
            }
            var inList = false
            for (i, line) in label.enumerated() {
                let bullet = line.hasPrefix("- ") || line.hasPrefix("• ")
                if i > 0 && bullet { inList = true }
                let width = cols(line)
                let x = inList ? max(a.l + 1, min(a.l + (bullet ? 2 : 4), a.r - width - 1))
                               : (a.l + a.r + 1 - width) / 2
                canvas.text(line, row: (a.t + a.b + 1 - label.count) / 2 + i, col: x)
            }
        }

        // Draw heads after every stroke so a crossing or shared route cannot
        // erase them. Step back from a rounded outline to the first free cell.
        func head(_ edge: FlowchartLayout.PlacedEdge, _ route: [Point]) {
            guard let p = route.first else { return }
            var x = p.x, y = p.y
            for next in route.dropFirst() {
                let dx = (next.x - x).signum(), dy = (next.y - y).signum()
                while x != next.x || y != next.y {
                    let point = Bounds(l: x, t: y, r: x, b: y)
                    if free(point) {
                        let glyph: String
                        switch edge.head {
                        case .circle: glyph = "○"
                        case .cross: glyph = "✕"
                        case .arrow:
                            // State ports lie on a circle in the layout, but
                            // the terminal symbol occupies just one cell.
                            if let dot = terminals.first(where: { abs($0.x - x) + abs($0.y - y) == 1 }) {
                                glyph = dot.x > x ? "▶" : dot.x < x ? "◀" : dot.y > y ? "▼" : "▲"
                            } else {
                                glyph = dx > 0 ? "◀" : dx < 0 ? "▶" : dy > 0 ? "▲" : "▼"
                            }
                        }
                        canvas.text(glyph, row: y, col: x)
                        reserved.append(point)
                        return
                    }
                    if x != next.x { x += dx }
                    if y != next.y { y += dy }
                }
            }
        }
        for (edge, path) in zip(edges, paths) {
            if edge.hasArrow { head(edge, path.reversed()) }
            if edge.backArrow { head(edge, path) }
        }
        for edge in edges {
            guard let text = edge.label else { continue }
            let label = lines(text)
            guard let w = label.map(cols).max() else { continue }
            let p = edge.labelPoint ?? CGPoint(x: (edge.start.x + edge.end.x)/2, y: (edge.start.y + edge.end.y)/2)
            let left = max(0, min(plan.width - w - 2, plan.x(p.x) - w/2 - 1))
            let top = plan.y(p.y) - label.count/2
            // Quantization can bring the ideal caption within one row of a
            // border. Prefer a nearby clear span over overwriting a node.
            for (dx, dy) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1), (-2, 0), (2, 0), (0, -2), (0, 2)] {
                let a = Bounds(l: left + dx, t: top + dy, r: left + dx + w + 1, b: top + dy + label.count - 1)
                guard free(a) else { continue }
                reserved.append(a)
                for (i, line) in label.enumerated() {
                    let x = a.l + (w - cols(line))/2
                    canvas.text(" " + line + " ", row: a.t + i, col: x)
                }
                break
            }
        }

        let art = canvas.render()
        // A fan-out can leave its root outside the viewport even with zero
        // common margin. Keep the graph readable without panning in less -S.
        if plan.width > available {
            let rows = art.split(separator: "\n")
            let offscreen = String(repeating: " ", count: min(100, available))
            if rows.first?.hasPrefix(String(repeating: " ", count: min(60, available))) == true ||
                rows.contains(where: { $0.hasPrefix(offscreen) }) {
                return nil
            }
        }
        func normalized(_ text: String) -> String {
            String(String.UnicodeScalarView(text.unicodeScalars.filter {
                !(0x2500...0x257F).contains($0.value) && !$0.properties.isWhitespace
            }))
        }
        let drawn = Data(normalized(art).utf8)
        let labels = plan.chart.nodes.map(\.label) + plan.chart.edges.filter { !$0.invisible }.compactMap(\.label)
            + plan.chart.subgraphs.map(\.label)
        var missing: [String] = []
        for line in labels.flatMap(lines) {
            let key = normalized(line)
            if !key.isEmpty && drawn.range(of: Data(key.utf8)) == nil && !missing.contains(line) { missing.append(line) }
        }
        return (art, missing)
    }
}

extension TerminalCanvas {
    fileprivate mutating func style(_ shape: Flowchart.NodeShape, left: Int, top: Int, right: Int, bottom: Int) {
        let corners: [String]
        switch shape {
        case .rounded, .stadium: corners = ["╭", "╮", "╰", "╯"]
        case .circle, .doubleCircle: corners = ["◜", "◝", "◟", "◞"]
        case .cylinder: corners = ["╒", "╕", "╘", "╛"]
        case .diamond: corners = ["╱", "╲", "╲", "╱"]
        case .hexagon: corners = ["╲", "╱", "╱", "╲"]
        case .parallelogram: corners = ["╱", "╱", "╱", "╱"]
        case .parallelogramAlt: corners = ["╲", "╲", "╲", "╲"]
        case .trapezoid: corners = ["╱", "╲", "╱", "╲"]
        case .trapezoidAlt: corners = ["╲", "╱", "╲", "╱"]
        default: corners = []
        }
        if !corners.isEmpty {
            text(corners[0], row: top, col: left)
            text(corners[1], row: top, col: right)
            text(corners[2], row: bottom, col: left)
            text(corners[3], row: bottom, col: right)
        }
        if shape == .cylinder || shape == .doubleCircle {
            let cap = String(repeating: "═", count: right - left - 1)
            text(cap, row: top, col: left + 1)
            text(cap, row: bottom, col: left + 1)
        }
        for row in (top + 1)..<bottom {
            switch shape {
            case .subroutine:
                text("║", row: row, col: left)
                text("║", row: row, col: right)
            case .circle, .doubleCircle, .stadium:
                text("(", row: row, col: left)
                text(")", row: row, col: right)
            case .asymmetric: text(">", row: row, col: left)
            default: return
            }
        }
    }
}

// MARK: - Composite states

extension TerminalDiagram {
    private func states(_ state: StateDiagram) -> String {
        // Flowchart.Node and Edge have no public initializers in MermaidKit
        // 2.13. Build only the scoped topology with the parser. No user text
        // goes through the flowchart grammar; labels stay on their ASTs.
        var topology = "flowchart \(state.direction.rawValue)\n"
        var nodes: [String: (String, Flowchart.NodeShape)] = [:]
        var groups: [Flowchart.Subgraph] = []
        var captions: [String?] = []
        var bars: Set<String> = []
        var scope = 0
        func lower(_ diagram: StateDiagram, group: Int?) {
            let prefix = "s\(scope)_"
            scope += 1
            let ids = Dictionary(diagram.nodes.enumerated().map { ($1.id, prefix + String($0)) },
                                 uniquingKeysWith: { first, _ in first })
            for (i, node) in diagram.nodes.enumerated() {
                guard let id = ids[node.id], id == prefix + String(i) else { continue }
                if case .composite(let inner) = node.kind {
                    if let group { groups[group].childIDs.append(id) }
                    groups.append(.init(id: id, label: node.label, direction: inner.direction))
                    lower(inner, group: groups.count - 1)
                    continue
                }
                if let group { groups[group].nodeIDs.append(id) }
                topology += id + "\n"
                switch node.kind {
                case .start: nodes[id] = ("●", .stateStart)
                case .end: nodes[id] = ("◉", .stateEnd)
                case .choice: nodes[id] = (node.label, .diamond)
                case .fork, .join:
                    bars.insert(id)
                    nodes[id] = (node.label, .rectangle)
                default: nodes[id] = (node.label, .rounded)
                }
            }
            for edge in diagram.edges {
                guard let from = ids[edge.from], let to = ids[edge.to] else { continue }
                topology += "\(from) --> \(to)\n"
                captions.append(edge.label)
            }
        }
        lower(state, group: nil)
        guard case .flowchart(var model) = MermaidParser.parse(topology),
              model.edges.count == captions.count else {
            return indented(wrapped(MermaidAltText.narrate(.state(state)), to: available))
        }
        model.subgraphs = groups
        model.nodes.removeAll { nodes[$0.id] == nil }
        for i in model.nodes.indices {
            if let (label, shape) = nodes[model.nodes[i].id] {
                model.nodes[i].label = label
                model.nodes[i].shape = shape
            }
        }
        for i in model.edges.indices { model.edges[i].label = captions[i] }
        return flowchart(model, bars: bars)
    }
}

// MARK: - Entity and class boxes

extension TerminalDiagram {
    private func titledBox(_ title: String, width: Int) -> [String] {
        let name = flat(title)
        if cols(name) + 8 <= width {
            return ["┌── " + name + " " + String(repeating: "─", count: width - 6 - cols(name)) + "┐"]
        }
        return ["┌" + String(repeating: "─", count: width - 2) + "┐"]
            + wrapped(name, to: width - 4).map { "│ " + padded($0, width - 4) + " │" }
    }

    private func padded(_ text: String, _ size: Int) -> String {
        text + String(repeating: " ", count: max(0, size - cols(text)))
    }

    // ER's parser retains the first two fields. Match the remaining key
    // badges and quoted comment by entity and field, never by global order.
    private struct FieldInfo {
        let keys: [ERDiagram.Attribute.Key]
        let comment: String
    }

    // The ER parser needs opening and closing braces on separate lines.
    // Keep the crow's-foot tokens on relationship rows and quoted text intact.
    private func normalizedER(_ source: String) -> String {
        var rows: [String] = []
        var inEntity = false
        for raw in source.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.contains("%%") {
                var i = line.startIndex
                while i < line.endIndex {
                    if line[i] == "\"" {
                        guard let end = closingQuote(in: line, after: i) else { break }
                        i = end
                    } else if line[i] == "%", line[i...].hasPrefix("%%") {
                        line = line[..<i].trimmingCharacters(in: .whitespaces)
                        break
                    }
                    line.formIndex(after: &i)
                }
            }
            if !inEntity, let open = line.firstIndex(of: "{"),
               !line[..<open].contains("--"), !line[..<open].contains("..") {
                rows.append(String(line[...open]))
                line = line[line.index(after: open)...].trimmingCharacters(in: .whitespaces)
                inEntity = true
            }
            if inEntity, line.hasSuffix("}") {
                rows.append(String(line.dropLast()))
                rows.append("}")
                inEntity = false
            } else if !line.isEmpty {
                rows.append(line)
            }
        }
        return rows.joined(separator: "\n")
    }

    private func fieldInfo(_ source: String) -> [String: [String: FieldInfo]] {
        var result: [String: [String: FieldInfo]] = [:]
        var entity: String?
        for raw in source.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("%%") { continue }
            if line == "}" { entity = nil; continue }
            guard let entity else {
                if line.hasSuffix("{"), !line.contains("--"), !line.contains("..") {
                    entity = line.dropLast().trimmingCharacters(in: .whitespaces)
                }
                continue
            }
            let start = line.firstIndex(of: "\"") ?? line.endIndex
            let fields = line[..<start].split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard fields.count >= 2 else { continue }
            let keys = fields.dropFirst(2).flatMap { $0.split { $0 == "," || $0.isWhitespace } }
                .compactMap { ERDiagram.Attribute.Key(rawValue: $0.uppercased()) }
            var comment = ""
            if start < line.endIndex, let end = closingQuote(in: line, after: start) {
                comment = String(line[line.index(after: start)..<end])
            }
            result[entity, default: [:]][String(fields[1])] = FieldInfo(keys: keys, comment: comment)
        }
        return result
    }

    private func entities(_ er: ERDiagram, source: String) -> String {
        let info = fieldInfo(source)
        var output: [String] = []
        for entity in er.entities {
            let rows = entity.attributes.map { field -> [String] in
                let extra = info[entity.name]?[field.name]
                let keys = extra?.keys ?? field.keys
                return [field.type, field.name, keys.map(\.rawValue).joined(separator: ", "), extra?.comment ?? ""]
            }
            if !output.isEmpty { output.append("") }
            let pad = available < 23 ? "" : " "
            let gap = pad.count * 2
            let chrome = 5 + 4 * gap
            var widths = [2, 2, 2, 2]
            for row in rows {
                for i in widths.indices { widths[i] = max(widths[i], lines(row[i]).map(cols).max() ?? 0) }
            }
            var room = available - chrome
            for (k, i) in widths.indices.sorted(by: { widths[$0] < widths[$1] }).enumerated() {
                widths[i] = min(widths[i], room / (4 - k))
                room -= widths[i]
            }
            let width = min(available, max(cols(flat(entity.name)) + 8, widths.reduce(0, +) + chrome))
            output += titledBox(entity.name, width: width)
            if rows.isEmpty {
                output.append("└" + String(repeating: "─", count: width - 2) + "┘")
                continue
            }
            widths[3] += width - chrome - widths.reduce(0, +)
            let rails = widths.map { String(repeating: "─", count: $0 + gap) }
            output.append("├" + rails.joined(separator: "┬") + "┤")
            for row in rows {
                let parts = zip(row, widths).map { wrapped($0, to: $1) }
                for line in 0..<(parts.map(\.count).max() ?? 0) {
                    let cells = widths.indices.map { i in
                        pad + padded(parts[i].indices.contains(line) ? parts[i][line] : "", widths[i]) + pad
                    }
                    output.append("│" + cells.joined(separator: "│") + "│")
                }
            }
            output.append("└" + rails.joined(separator: "┴") + "┘")
        }
        func card(_ value: ERDiagram.Cardinality) -> String {
            switch value {
            case .one: "1"
            case .zeroOrOne: "0..1"
            case .oneOrMore: "1..*"
            case .zeroOrMore: "0..*"
            }
        }
        if !er.relations.isEmpty { output.append("") }
        for r in er.relations {
            let rail = r.identifying ? "──" : "┄┄"
            let label = r.label.isEmpty ? "" : rail + " " + flat(r.label) + " "
            let link = "\(r.from)  \(card(r.fromCard)) \(label)\(rail)▶ \(card(r.toCard))  \(r.to)"
            output += wrapped(link, to: available)
        }
        return indented(output)
    }

    private func classes(_ model: ClassDiagram) -> String {
        var rows: [String] = []
        for item in model.classes {
            let body = (item.attributes + item.methods).flatMap(lines)
            let width = min(available, max(cols(flat(item.label)) + 8, (body.map(cols).max() ?? 0) + 4))
            if !rows.isEmpty { rows.append("") }
            rows += titledBox(item.label, width: width)
            let rail = String(repeating: "─", count: width - 2)
            for members in [item.attributes, item.methods] where !members.isEmpty {
                rows.append("├" + rail + "┤")
                for member in members {
                    rows += wrapped(member, to: width - 4).map { "│ " + padded($0, width - 4) + " │" }
                }
            }
            rows.append("└" + rail + "┘")
        }
        if !model.relations.isEmpty { rows.append("") }
        for r in model.relations {
            // The AST always puts the marker at 'to', including reversed links.
            let link: String
            switch r.kind {
            case .inheritance: link = "\(r.to) ◁── \(r.from)"
            case .realization: link = "\(r.to) ◁┄┄ \(r.from)"
            case .composition: link = "\(r.to) ◆── \(r.from)"
            case .aggregation: link = "\(r.to) ◇── \(r.from)"
            case .association: link = "\(r.from) ──▶ \(r.to)"
            case .dependency: link = "\(r.from) ┄┄▶ \(r.to)"
            case .link: link = "\(r.from) ─── \(r.to)"
            }
            rows += wrapped(link + (r.label.map { "  " + flat($0) } ?? ""), to: available)
        }
        return indented(rows)
    }
}
