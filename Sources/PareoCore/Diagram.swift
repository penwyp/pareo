import Foundation
import MermaidLayout

public struct DiagramReview: Sendable {
    public let source: String
    public let messages: [String]
    public let structuralLoss: Bool
    public let description: String?
}

public enum Diagrams {
    static let byteLimit = 512_000

    public static func review(_ source: String) -> DiagramReview {
        review(source, parsed: source.utf8.count <= byteLimit ? MermaidParser.parse(source) : nil)
    }

    private static func review(_ source: String, parsed: MermaidDiagram?) -> DiagramReview {
        if source.utf8.count > byteLimit {
            return .init(source: source, messages: ["Diagram exceeds the native layout budget; source preserved."], structuralLoss: true, description: nil)
        }
        let findings = MermaidParser.diagnose(source, includeIgnoredStyling: true)
        let structural = findings.filter { $0.severity != .info }
        var messages = structural.map { d in
            "\(d.severity.rawValue): \(d.line.map { "line \($0): " } ?? "")\(d.message)"
        }
        let ignored = findings.count - structural.count
        if ignored > 0 { messages.append("info: 已忽略 \(ignored) 条样式声明，按当前主题配色显示") }
        return .init(source: source, messages: messages, structuralLoss: parsed == nil || !structural.isEmpty,
                     description: parsed.map { MermaidAltText.narrate($0) })
    }

    public static func terminal(_ source: String, width: Int = 120) -> String {
        TerminalDiagram.render(source, width: width, color: false, theme: .auto)
    }

    public static func terminal(_ source: String, width: Int = 120, color: Bool,
                                theme: TerminalOptions.Theme = .auto) -> String {
        TerminalDiagram.render(source, width: width, color: color, theme: theme)
    }
}

public struct DiagramRect: Hashable, Codable, Sendable {
    public let x:Double; public let y:Double; public let width:Double; public let height:Double
    public init(x:Double,y:Double,width:Double,height:Double) {self.x=x;self.y=y;self.width=width;self.height=height}
    public func contains(x:Double,y:Double)->Bool {x>=self.x && x<=self.x+width && y>=self.y && y<=self.y+height}
}

/// Layout coordinates map to top-left PDF coordinates as origin + fitScale * point.
public struct DiagramCanvasTransform: Hashable, Codable, Sendable {
    public let originX, originY, fitScale, canvasWidth, canvasHeight: Double

    public init(originX: Double, originY: Double, fitScale: Double, canvasWidth: Double, canvasHeight: Double) {
        self.originX = originX
        self.originY = originY
        self.fitScale = fitScale
        self.canvasWidth = canvasWidth
        self.canvasHeight = canvasHeight
    }

    // Mirror MermaidKit 2.13.0 contentBounds and paddedCanvas, including off-box edge markers.
    init(size: CGSize, routes: [[CGPoint]], captionWidth: CGFloat? = nil) {
        // MermaidKit wraps a front-matter title in a 26pt band before padding.
        let dx = max(0, ((captionWidth ?? 0) - size.width) / 2)
        let dy: CGFloat = captionWidth == nil ? 0 : 26
        var box = CGRect(x: 0, y: 0, width: size.width + 2 * dx, height: size.height + dy)
        for route in routes {
            for p in route {
                box = box.union(CGRect(x: p.x + dx - 10, y: p.y + dy - 10, width: 20, height: 20))
            }
        }
        let scale = min(1, 4000 / max(box.width, box.height))
        self.init(originX: 6 + (dx - box.minX) * scale, originY: 6 + (dy - box.minY) * scale, fitScale: scale,
                  canvasWidth: box.width * scale + 12, canvasHeight: box.height * scale + 12)
    }
}

public struct FlowNode: Identifiable, Hashable, Sendable, Codable {
    public let id: String
    public let label: String
    public let incoming: [String]
    public let outgoing: [String]
    public var frame: DiagramRect? = nil

    public func upstream(in nodes: [FlowNode]) -> Set<String> { reachable(in: nodes, via: \.incoming) }
    public func downstream(in nodes: [FlowNode]) -> Set<String> { reachable(in: nodes, via: \.outgoing) }

    private func reachable(in nodes: [FlowNode], via direction: KeyPath<FlowNode, [String]>) -> Set<String> {
        let links = Dictionary(nodes.map { ($0.id, $0[keyPath: direction]) }, uniquingKeysWith: { first, _ in first })
        var visited: Set<String> = [id]
        var queue = [id], cursor = 0
        while cursor < queue.count {
            for next in links[queue[cursor]] ?? [] where links[next] != nil && visited.insert(next).inserted {
                queue.append(next)
            }
            cursor += 1
        }
        visited.remove(id)
        return visited
    }
}

public struct LayoutChoice: Sendable {
    public let source: String
    public let automatic: Bool
    public let rootSpread: Double?
    public let width, height: Double?
    public let nodes: [FlowNode]
    public let diagnostics: [String]
    public let transform: DiagramCanvasTransform?
    public let repaired: Bool
}

extension Diagrams {
    public static func layout(_ source: String, width: Double, automatic: Bool = true,
                              measure: DiagramTextMeasurer = ASCIIMetrics.measurer,
                              captionMeasure: DiagramTextMeasurer? = nil) -> LayoutChoice {
        var text = source
        var parsed = source.utf8.count <= byteLimit ? MermaidParser.parseWithMetadata(source) : nil
        if automatic, parsed == nil, source.utf8.count <= byteLimit {
            let retry = retrySource(source)
            if retry != source, let replacement = MermaidParser.parseWithMetadata(retry),
               MermaidParser.diagnose(retry, includeIgnoredStyling: false).isEmpty {
                text = retry
                parsed = replacement
            }
        }
        func unplaced(_ nodes: [FlowNode] = []) -> LayoutChoice {
            .init(source: text, automatic: false, rootSpread: nil, width: nil, height: nil,
                  nodes: nodes, diagnostics: [], transform: nil, repaired: text != source)
        }
        guard case .flowchart(let chart)? = parsed?.diagram else { return unplaced() }
        let incoming = Dictionary(grouping: chart.edges, by: \.to)
        let outgoing = Dictionary(grouping: chart.edges, by: \.from)
        var nodes = chart.nodes.map { node in
            FlowNode(id: node.id, label: node.label, incoming: incoming[node.id]?.map(\.from) ?? [],
                     outgoing: outgoing[node.id]?.map(\.to) ?? [])
        }
        guard nodes.count <= 200, chart.edges.count <= 300 else { return unplaced(nodes) }

        let size: CGSize, frames: [String: CGRect], routes: [[CGPoint]]
        let plan = automatic && MermaidParser.diagnose(text, includeIgnoredStyling: false).isEmpty
            ? layout(text, chart: chart, width: width, measure: measure) : nil
        if let scene = plan?.scene {
            size = scene.size
            frames = Dictionary(scene.nodes.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
            routes = scene.edges.map(\.polyline)
        } else {
            // Author direction, cycles, subgraphs and invisible links still need exact hit geometry.
            let placed = DiagramLayoutEngine.layout(chart, measure: measure)
            size = placed.size
            frames = Dictionary(placed.nodes.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
            routes = placed.edges.map(\.points)
        }
        for i in nodes.indices {
            if let box = frames[nodes[i].id] {
                nodes[i].frame = DiagramRect(x: box.minX, y: box.minY, width: box.width, height: box.height)
            }
        }
        let hints = (plan?.spread ?? 0) > 2 ? ["入口对齐未达 2 pt；保留最优可验证布局。"] : []
        let chosen = plan?.source ?? text
        let captionWidth = parsed?.metadata.title.map { title in
            let widths = DiagramLayoutEngine.brLines(title).map { (captionMeasure?($0, 12.5) ?? measure($0, 12.5)).width }
            return (widths.max() ?? 0) + 16
        }
        return .init(source: chosen, automatic: chosen != text, rootSpread: plan?.spread,
                     width: size.width, height: size.height, nodes: nodes, diagnostics: hints,
                     transform: .init(size: size, routes: routes, captionWidth: captionWidth), repaired: text != source)
    }

    private struct Ranks {
        var depth: [String: Int] = [:]
        let groups: Set<Set<String>>

        init?(_ chart: Flowchart) {
            let outgoing = Dictionary(grouping: chart.edges, by: \.from)
            var degree = Dictionary(grouping: chart.edges, by: \.to).mapValues(\.count)
            var queue = chart.nodes.map(\.id).filter { degree[$0] == nil }
            var sources: [String: Set<String>] = [:]
            for root in queue where outgoing[root] != nil { sources[root] = [root] }
            var cursor = 0
            while cursor < queue.count {
                let id = queue[cursor]
                cursor += 1
                for edge in outgoing[id] ?? [] {
                    sources[edge.to, default: []].formUnion(sources[id] ?? [])
                    depth[edge.to] = max(depth[edge.to] ?? 0, (depth[id] ?? 0) + edge.length)
                    degree[edge.to, default: 0] -= 1
                    if degree[edge.to] == 0 { queue.append(edge.to) }
                }
            }
            guard queue.count == chart.nodes.count else { return nil }
            groups = Set(sources.values.filter { $0.count > 1 })
        }
    }

    private struct Plan {
        let source: String
        let chart: Flowchart
        let scene: DiagramScene
        let spread: Double
        let score: Double
        var errors: Int { DiagramLayoutLinter.lint(scene).filter { $0.severity == .error }.count }

        func preferred(to other: Plan) -> Bool {
            if (spread <= 2) != (other.spread <= 2) { return spread <= 2 }
            return score < other.score
        }
    }

    // Called only for structurally valid sources. Scene.lower runs DiagramLayoutEngine.layout
    // once per candidate. Reuse the winning geometry for node hits and PDF placement.
    private static func layout(_ source: String, chart: Flowchart, width: Double, measure: DiagramTextMeasurer) -> Plan? {
        guard chart.nodes.count <= 80, chart.edges.count <= 140, chart.subgraphs.isEmpty,
              !chart.edges.contains(where: { $0.backArrow || $0.invisible || !$0.hasArrow }),
              let ranks = Ranks(chart) else { return nil }
        let limit = max(width, 1) / 0.875
        func evaluate(_ text: String, _ model: Flowchart) -> Plan {
            let scene = DiagramScene.lower(.flowchart(model), measure: measure)
            let vertical = model.direction == .topDown || model.direction == .bottomTop
            let centers = Dictionary(scene.nodes.map { ($0.id, vertical ? $0.frame.midY : $0.frame.midX) }, uniquingKeysWith: { first, _ in first })
            let spread = ranks.groups.map { group in
                let positions = group.compactMap { centers[$0] }
                return (positions.max() ?? 0) - (positions.min() ?? 0)
            }.max() ?? 0
            let score = max(0, scene.size.width - limit) * 2 + spread * 8 + scene.size.height * 0.08
            return Plan(source: text, chart: model, scene: scene, spread: spread, score: score)
        }
        let original = evaluate(source, chart)
        guard !ranks.groups.isEmpty || original.scene.size.width > limit else { return original }
        var bases = [(source, chart)]
        if !ranks.groups.isEmpty, let aligned = align(source, chart: chart, ranks: ranks) { bases.append(aligned) }
        var candidates: [Plan] = []
        let maxErrors = original.errors
        for (text, model) in bases {
            if model != chart { candidates.append(evaluate(text, model)) }
            for direction in [Flowchart.Direction.topDown, .leftRight] where direction != model.direction {
                var expected = model
                expected.direction = direction
                let candidate = header.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                               withTemplate: "$1" + direction.rawValue)
                if candidate != text { candidates.append(evaluate(candidate, expected)) }
            }
        }
        // Rank models first; never spend another parse on a losing orientation.
        for plan in candidates.sorted(by: { $0.preferred(to: $1) }) {
            guard plan.preferred(to: original), plan.errors <= maxErrors,
                  case .flowchart(let parsed)? = MermaidParser.parse(plan.source), parsed == plan.chart else { continue }
            return plan
        }
        return original
    }

    private static let header = try! NSRegularExpression(pattern: #"(?m)^([ \t]*(?:flowchart|graph)[ \t]+)(?:TD|TB|LR|RL|BT)\b"#)
    private static let ordinaryEdge = try! NSRegularExpression(pattern:
        #"(?m)^[ \t]*(\w+)(?:\[.*?\]|\(.*?\)|\{.*?\})?(?:::\w+)?[ \t]*(-->|-\.->)[ \t]*(?:\|[^|\r\n]*\|[ \t]*)?(\w+)(?:\[.*\]|\(.*\)|\{.*\})?(?:::\w+)?[ \t]*;?[ \t]*$"#)

    private static func align(_ source: String, chart: Flowchart, ranks: Ranks) -> (String, Flowchart)? {
        let matches = ordinaryEdge.matches(in: source, range: NSRange(source.startIndex..., in: source))
        let original = source as NSString
        let lines = Dictionary(grouping: matches) {
            [original.substring(with: $0.range(at: 1)), original.substring(with: $0.range(at: 3))]
        }
        let indices = Dictionary(grouping: chart.edges.indices) { [chart.edges[$0].from, chart.edges[$0].to] }
        var expected = chart
        var edits: [(NSRange, String)] = []
        for (key, hits) in lines {
            guard hits.count == 1, let unique = indices[key], unique.count == 1 else { continue }
            let edge = chart.edges[unique[0]]
            let span = (ranks.depth[edge.to] ?? 0) - (ranks.depth[edge.from] ?? 0)
            guard edge.length == 1, (2...10).contains(span) else { continue }
            let token = edge.dashed ? "-" + String(repeating: ".", count: span) + "->" : String(repeating: "-", count: span + 1) + ">"
            edits.append((hits[0].range(at: 2), token))
            expected.edges[unique[0]].length = span
        }
        guard !edits.isEmpty else { return nil }
        let candidate = NSMutableString(string: source)
        for (range, replacement) in edits.sorted(by: { $0.0.location > $1.0.location }) {
            candidate.replaceCharacters(in: range, with: replacement)
        }
        return (candidate as String, expected)
    }
}

extension Diagrams {
    // Generate only the four preview repairs. Acceptance requires a failed original parse
    // and a successfully re-parsed candidate with no loss of structure (see layout above).
    static func retrySource(_ source: String) -> String {
        if source.range(of: #"^\s*sequenceDiagram\b"#, options: .regularExpression) != nil {
            return source.replacingOccurrences(
                of: #"(?m)^([ \t]*[^:;\r\n]+-+>>?[^:;\r\n]+:.*?);(?=[ \t]+[^;\r\n]*[^\x00-\x7f])(?![^;\r\n]*->)"#,
                with: "$1#59;", options: .regularExpression)
        }
        guard source.range(of: #"^\s*(?:graph|flowchart)[ \t]+(?:TB|TD|BT|LR|RL)\b"#, options: .regularExpression) != nil else {
            return source
        }
        var text = source
        if !text.contains("{") {
            text = text.replacingOccurrences(of: #"(\n[ \t]*class [^\r\n]+)\r?\n[ \t]*\}\s*\z"#,
                                             with: "$1", options: .regularExpression)
        }
        if !text.contains("prGraphStyle"),
           text.range(of: #"(?m)^[ \t]*classDef graph\s"#, options: .regularExpression) != nil {
            text = text.replacingOccurrences(of: #"(?m)^([ \t]*classDef )graph\b"#, with: "$1prGraphStyle", options: .regularExpression)
                .replacingOccurrences(of: #":::graph\b"#, with: ":::prGraphStyle", options: .regularExpression)
                .replacingOccurrences(of: #"(?m)^([ \t]*class [\w,]+ )graph\b"#, with: "$1prGraphStyle", options: .regularExpression)
        }
        return text.components(separatedBy: "\n").map(quoteLabels).joined(separator: "\n")
    }

    private static let labels = try! NSRegularExpression(pattern:
        #"\b[\w-]+[ \t]*\[([^\[\]"]*\([^()\[\]"]+,[^()\[\]"]+\]|(?![\[(\\/])(?:[^\[\]]|\[[^\[\]]*\])+)\]|\b[\w-]+\{([^{}]+)\}|(?:-->|==>|-\.->)[ \t]*\|([^|]+)\|"#)

    private static func quoteLabels(_ line: String) -> String {
        guard line.range(of: #"^\s*(%%|class|style|click|linkStyle)"#, options: .regularExpression) == nil else { return line }
        let matches = labels.matches(in: line, range: NSRange(line.startIndex..., in: line))
        let result = NSMutableString(string: line)
        for hit in matches.reversed() {
            guard let range = (1..<hit.numberOfRanges).map({ hit.range(at: $0) }).first(where: { $0.location != NSNotFound }) else { continue }
            let value = result.substring(with: range)
            guard value.contains(where: { "()[]|".contains($0) }),
                  !["-->", "==>", "-.->", "\""].contains(where: value.contains) else { continue }
            result.replaceCharacters(in: range, with: "\"\(value)\"")
        }
        return result as String
    }
}
