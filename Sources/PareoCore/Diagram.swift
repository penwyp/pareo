import Foundation
import MermaidLayout

public struct DiagramReview: Sendable {
    public let source: String
    public let messages: [String]
    public let structuralLoss: Bool
    public let description: String?
}
public enum Diagrams {
    public static func review(_ source: String) -> DiagramReview {
        if source.utf8.count > 512_000 {
            return .init(source: source, messages: ["Diagram exceeds the native layout budget; source preserved."], structuralLoss: true, description: nil)
        }
        let findings = MermaidParser.diagnose(source, includeIgnoredStyling: true)
        let parsed = MermaidParser.parse(source)
        return .init(source: source, messages: findings.map { d in
            "\(d.severity.rawValue): \(d.line.map { "line \($0): " } ?? "")\(d.message)"
        }, structuralLoss: parsed == nil || findings.contains { $0.severity != .info },
        description: parsed.map { MermaidAltText.narrate($0) })
    }
    public static func terminal(_ source: String) -> String {
        let r = review(source)
        guard !r.structuralLoss else { return source + "\n" + r.messages.joined(separator: "\n") }
        if case .flowchart(let flow)? = MermaidParser.parse(source),
           flow.nodes.count <= 100, flow.edges.count <= 150,
           let art = ASCIIRenderer.asciiRenderFlowchart(flow) {
            // Include the canonical source: the text renderer does not preserve every edge style.
            return art + "\n\n" + source + (r.messages.isEmpty ? "" : "\n" + r.messages.joined(separator: "\n"))
        }
        return (r.description.map { $0 + "\n\n" } ?? "") + source
    }
}

public struct DiagramRect: Hashable, Codable, Sendable {
    public let x:Double; public let y:Double; public let width:Double; public let height:Double
    public init(x:Double,y:Double,width:Double,height:Double) {self.x=x;self.y=y;self.width=width;self.height=height}
    public func contains(x:Double,y:Double)->Bool {x>=self.x && x<=self.x+width && y>=self.y && y<=self.y+height}
}
public struct FlowNode: Identifiable, Hashable, Sendable, Codable {
    public let id: String
    public let label: String
    public let incoming: [String]
    public let outgoing: [String]
    public var frame: DiagramRect? = nil
}
public struct LayoutChoice: Sendable {
    public let source: String
    public let automatic: Bool
    public let rootSpread: Double?
    public let width: Double?
    public var height: Double? = nil
    public let nodes: [FlowNode]
    public let diagnostics: [String]
}
extension Diagrams {
    /// Only transform proven, flat, single-sink acyclic flowcharts. The candidate
    /// is reparsed and checked against the original model before it can be used.
    public static func layout(_ source: String, width: Double, automatic: Bool = true,
                              measure: DiagramTextMeasurer = ASCIIMetrics.measurer) -> LayoutChoice {
        func fallback(_ messages: [String] = []) -> LayoutChoice {
            .init(source:source, automatic:false, rootSpread:nil,width:nil,nodes:[],diagnostics:messages)
        }
        guard source.utf8.count <= 512_000, let diagram = MermaidParser.parse(source),
              case .flowchart(let chart) = diagram else { return fallback() }
        let nodes = chart.nodes.map { n in
            FlowNode(id:n.id,label:n.label,incoming:chart.edges.filter{$0.to==n.id}.map(\.from),
                     outgoing:chart.edges.filter{$0.from==n.id}.map(\.to))
        }
        guard automatic, chart.nodes.count <= 80, chart.edges.count <= 140, chart.subgraphs.isEmpty,
              !chart.edges.contains(where: { $0.backArrow || $0.invisible || !$0.hasArrow }),
              MermaidParser.diagnose(source,includeIgnoredStyling:true).isEmpty else {
            return .init(source:source,automatic:false,rootSpread:nil,width:nil,nodes:nodes,diagnostics:[])
        }
        let roots = nodes.filter { $0.incoming.isEmpty }.map(\.id)
        let sinks = nodes.filter { $0.outgoing.isEmpty }
        var degrees = Dictionary(uniqueKeysWithValues:nodes.map { ($0.id,$0.incoming.count) })
        var queue = roots; var cursor = 0; var order:[String] = []
        while cursor < queue.count {
            let id = queue[cursor]; cursor += 1; order.append(id)
            for child in chart.edges.filter({$0.from==id}).map(\.to) {
                degrees[child,default:0] -= 1
                if degrees[child] == 0 { queue.append(child) }
            }
        }
        guard order.count == nodes.count, sinks.count == 1 else {
            return .init(source:source,automatic:false,rootSpread:nil,width:nil,nodes:nodes,diagnostics:[])
        }
        var distance:[String:Int] = [:]
        for id in order.reversed() {
            distance[id] = chart.edges.filter{$0.from==id}.map { $0.length + distance[$0.to,default:0] }.max() ?? 0
        }
        let maxRoot = roots.map { distance[$0,default:0] }.max() ?? 0
        let arrow = try! NSRegularExpression(pattern:"(?<![-.])(-->|-\\.->)(?![-])")
        var lines = source.components(separatedBy:"\n")
        var edgeLines:[(Int,NSRange)] = []
        for (i,line) in lines.enumerated() {
            let hits = arrow.matches(in:line,range:NSRange(line.startIndex...,in:line))
            if hits.count == 1 { edgeLines.append((i,hits[0].range)) }
            else if hits.count > 1 { edgeLines.removeAll(); break }
        }
        var expected = chart
        var adjusted = source
        if roots.count > 1 && edgeLines.count == chart.edges.count {
            for i in chart.edges.indices {
                let edge = chart.edges[i]
                guard roots.contains(edge.from), edge.length == 1 else { continue }
                let extra = maxRoot - distance[edge.from,default:0]
                guard (1...9).contains(extra) else { continue }
                let (lineIndex,range) = edgeLines[i]
                guard let r = Range(range,in:lines[lineIndex]) else { continue }
                let token = String(lines[lineIndex][r])
                let replacement = token == "-->" ? String(repeating:"-",count:2+extra)+">" : "-" + String(repeating:".",count:1+extra)+"->"
                lines[lineIndex].replaceSubrange(r,with:replacement)
                expected.edges[i].length += extra
            }
            let candidate = lines.joined(separator:"\n")
            if case .flowchart(let parsed)? = MermaidParser.parse(candidate), parsed == expected { adjusted = candidate }
        }
        let header = try! NSRegularExpression(pattern:"(?m)^([ \\t]*(?:flowchart|graph)[ \\t]+)(?:TD|TB|LR|RL|BT)\\b")
        var candidates = source == adjusted ? [source] : [source,adjusted]
        if chart.direction == .topDown || chart.direction == .leftRight {
            for base in [source,adjusted] {
                for orientation in ["TD","LR"] {
                    let candidate = header.stringByReplacingMatches(in:base,range:NSRange(base.startIndex...,in:base),withTemplate:"$1"+orientation)
                    if !candidates.contains(candidate), case .flowchart(let parsed)? = MermaidParser.parse(candidate),
                       case .flowchart(var prior)? = MermaidParser.parse(base) {
                        prior.direction = parsed.direction
                        if prior == parsed { candidates.append(candidate) }
                    }
                }
            }
        }
        struct Scored { let source:String; let spread:Double; let width:Double; let height:Double; let frames:[String:DiagramRect]; let score:Double; let errors:Int }
        var scores:[Scored] = []
        for value in candidates {
            guard case .flowchart(let model)? = MermaidParser.parse(value) else { continue }
            let layout = DiagramLayoutEngine.layout(model,measure:measure)
            let centers = layout.nodes.filter{roots.contains($0.id)}.map {
                Double(model.direction == .topDown || model.direction == .bottomTop ? $0.frame.midY : $0.frame.midX)
            }
            let spread = (centers.max() ?? 0)-(centers.min() ?? 0)
            let canvasWidth = Double(layout.size.width)
            let errors = DiagramLayoutLinter.lint(DiagramScene.lower(.flowchart(model),measure:measure)).filter{$0.severity == .error}.count
            let score = max(0,canvasWidth-max(width,1)/0.875)*2 + spread*8 + Double(layout.size.height)*0.08
            let frames=Dictionary(uniqueKeysWithValues:layout.nodes.map { n in
                (n.id, DiagramRect(x:Double(n.frame.minX),y:Double(n.frame.minY),width:Double(n.frame.width),height:Double(n.frame.height)))
            })
            scores.append(.init(source:value,spread:spread,width:canvasWidth,height:Double(layout.size.height),frames:frames,score:score,errors:errors))
        }
        guard let original = scores.first else { return fallback() }
        // A geometric error cannot be traded for a smaller diagram.
        let chosen = scores.filter{$0.errors <= original.errors}.min{$0.score < $1.score} ?? original
        let hints = chosen.spread > 2 && roots.count > 1 ? ["入口对齐未达 2 pt；保留最优可验证布局。"] : []
        let placed=nodes.map { n -> FlowNode in var copy=n;copy.frame=chosen.frames[n.id];return copy }
        return .init(source:chosen.source,automatic:chosen.source != source,rootSpread:chosen.spread,width:chosen.width,height:chosen.height,nodes:placed,diagnostics:hints)
    }
}
