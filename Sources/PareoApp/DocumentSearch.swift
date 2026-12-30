#if os(macOS)
import Foundation
import PareoCore

struct SearchOptions: Equatable, Sendable {
    var caseSensitive = false
    var wholeWord = false
}

struct SearchRequest: Equatable, Sendable {
    var query: String
    var options: SearchOptions
    var source = false
}

struct SearchGroup: Sendable {
    let id: String
    let hits: Range<Int>

    // Foundation and TextKit both use UTF-16. Keep the boundary test on the original
    // string, including text split across styled runs or the parser's plain chunks.
    static func enumerate(_ query: String, in value: String, options: SearchOptions,
                          visit: (NSRange) -> Void) {
        guard !query.isEmpty else { return }
        let text = value as NSString
        let flags: NSString.CompareOptions = options.caseSensitive ? [] : [.caseInsensitive, .diacriticInsensitive]
        let locale = Locale.current
        func word(_ index: Int) -> Bool {
            guard index >= 0 && index < text.length else { return false }
            let unit = text.character(at: index)
            if unit < 128 {
                return unit == 95 || (48...57).contains(unit) || (65...90).contains(unit) || (97...122).contains(unit)
            }
            let range = text.rangeOfComposedCharacterSequence(at: index)
            return text.substring(with: range).unicodeScalars.contains { !DocumentStats.isHan($0) && CharacterSet.alphanumerics.contains($0) }
        }
        var start = 0
        while start < text.length, !Task.isCancelled {
            let range = text.range(of: query, options: flags,
                                   range: NSRange(location: start, length: text.length - start), locale: locale)
            guard range.location != NSNotFound, range.length > 0 else { break }
            if !options.wholeWord || (!word(range.location - 1) && !word(NSMaxRange(range))) {
                visit(range)
            }
            start = NSMaxRange(range)
        }
    }

    static func ranges(_ query: String, in value: String, options: SearchOptions = .init()) -> [NSRange] {
        var ranges = [NSRange]()
        enumerate(query, in: value, options: options) { ranges.append($0) }
        return ranges
    }

    static func occurrences(_ query: String, in value: String, options: SearchOptions = .init()) -> Int {
        var count = 0
        enumerate(query, in: value, options: options) { _ in count += 1 }
        return count
    }

    static func find(_ query: String, in document: ReadingDocument?, options: SearchOptions = .init()) -> [SearchGroup] {
        guard let document, !query.isEmpty else { return [] }
        var results: [SearchGroup] = []
        var total = 0
        for block in document.blocks {
            if Task.isCancelled { return [] }
            let count: Int
            if block.kind == .table {
                count = block.rows.joined().reduce(0) {
                    $0 + occurrences(query, in: $1.map(\.text).joined(), options: options)
                }
            } else {
                count = occurrences(query, in: block.text, options: options)
            }
            if count > 0 {
                results.append(SearchGroup(id: block.id, hits: total..<(total + count)))
                total += count
            }
        }
        return results
    }
}

// The native log view paints only its viewport. Coalesce consecutive matches
// so a 10 MiB line of identical characters does not allocate 10 million NSRanges.
struct PlainMatches: Sendable {
    private struct Run: Sendable {
        let first: Int
        let range: NSRange
        var count = 1
        var end: Int { range.location + range.length * count }
        func hit(_ index: Int) -> NSRange {
            NSRange(location: range.location + index * range.length, length: range.length)
        }
    }
    private var runs: [Run] = []
    private(set) var count = 0

    init() {}
    init(_ request: SearchRequest, text: String) {
        SearchGroup.enumerate(request.query, in: text, options: request.options) { range in
            if let last = runs.last, last.end == range.location, last.range.length == range.length {
                runs[runs.count - 1].count += 1
            } else {
                runs.append(Run(first: count, range: range))
            }
            count += 1
        }
    }

    private func lowerBound(_ before: (Run) -> Bool) -> Int {
        var low = 0, high = runs.count
        while low < high {
            let mid = (low + high) / 2
            if before(runs[mid]) { low = mid + 1 } else { high = mid }
        }
        return low
    }

    subscript(index: Int) -> NSRange? {
        guard index >= 0 && index < count else { return nil }
        let run = runs[lowerBound { $0.first + $0.count <= index }]
        return run.hit(index - run.first)
    }

    func intersecting(_ range: NSRange) -> [NSRange] {
        guard range.length > 0 else { return [] }
        var result: [NSRange] = []
        let start = lowerBound { $0.end <= range.location }
        for run in runs[start...] {
            if run.range.location >= NSMaxRange(range) { break }
            var i = max(0, (range.location - run.range.location) / run.range.length)
            while i < run.count && run.hit(i).location < NSMaxRange(range) {
                result.append(run.hit(i))
                i += 1
            }
        }
        return result
    }
}
#endif
