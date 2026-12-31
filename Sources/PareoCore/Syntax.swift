import Foundation

public struct CodeToken: Equatable, Sendable {
    public enum Kind: String, Sendable { case plain, keyword, string, comment, number, type, function, property }
    public let kind: Kind
    public let text: String
}
/// Deliberately lexical: a display aid, not a language parser or formatter.
public enum Syntax {
    private static let keywords: Set<String> = [
        "let","var","func","class","struct","enum","import","public","private","return","if","else","switch","case","for","while","guard","async","await","throw","try","catch","nil","true","false",
        "def","from","in","None","True","False","lambda","yield","pass","package","go","defer","select","type","const","interface","fn","impl","match","use","mut","export","function","new","null","undefined","SELECT","FROM","WHERE","JOIN","INSERT","UPDATE","DELETE","CREATE","TABLE","GROUP","ORDER","LIMIT","WITH"
    ]
    public static func tokens(_ input: String, language: String) -> [CodeToken] {
        guard !input.isEmpty else { return [] }
        let language = language.lowercased()
        if language.isEmpty || language == "text" { return [.init(kind: .plain, text: input)] }
        let properties = ["json", "yaml", "yml", "toml"].contains(language)
        let hashComments = ["python", "py", "bash", "sh", "yaml", "yml", "toml", "ruby"].contains(language)
        enum LinePrefix { case indentation, listMarker, content }
        var prefix = LinePrefix.indentation
        var result: [CodeToken] = []
        var i = input.startIndex
        func at(_ c: Character) -> Bool { i < input.endIndex && input[i] == c }
        func followedByColon() -> Bool {
            var next = i
            if language == "json" {
                while next < input.endIndex && (input[next] == " " || input[next] == "\t") {
                    next = input.index(after: next)
                }
            }
            return next < input.endIndex && input[next] == ":"
        }
        func identifierStart(_ c: Character) -> Bool { c.isLetter || c == "_" }
        while i < input.endIndex {
            let start = i, c = input[i]
            i = input.index(after: i)
            let canBeBareKey = properties && (language == "json" || prefix != .content)
            if c.isNewline { prefix = .indentation }
            else if c == "-" && prefix == .indentation && (at(" ") || at("\t")) { prefix = .listMarker }
            else if c != " " && c != "\t" { prefix = .content }
            let kind: CodeToken.Kind
            if c == "\"" || c == "'" || c == "`" {
                while i < input.endIndex {
                    let item = input[i]
                    i = input.index(after: i)
                    if item == "\\" && i < input.endIndex { i = input.index(after: i) }
                    else if item == c { break }
                }
                kind = properties && followedByColon() ? .property : .string
            } else if c == "/" && at("*") {
                i = input.index(after: i)
                while i < input.endIndex {
                    let star = at("*")
                    i = input.index(after: i)
                    if star && at("/") {
                        i = input.index(after: i)
                        break
                    }
                }
                kind = .comment
            } else if (!hashComments && c == "/" && at("/")) || (hashComments && c == "#") {
                while i < input.endIndex && !input[i].isNewline { i = input.index(after: i) }
                kind = .comment
            } else if c.isNumber {
                while i < input.endIndex && (input[i].isNumber || input[i] == ".") { i = input.index(after: i) }
                kind = canBeBareKey && followedByColon() ? .property : .number
            } else if identifierStart(c) || (c == "@" && i < input.endIndex && identifierStart(input[i])) {
                var hasLower = false
                while i < input.endIndex {
                    let item = input[i]
                    guard identifierStart(item) || item.isNumber || (properties && item == "-") else { break }
                    if item.isASCII && item.isLowercase { hasLower = true }
                    i = input.index(after: i)
                }
                let token = String(input[start..<i])
                if c == "@" { kind = .type }
                else if canBeBareKey && followedByColon() { kind = .property }
                else if keywords.contains(token) { kind = .keyword }
                else if at("(") { kind = .function }
                else if c.isASCII && c.isUppercase && hasLower { kind = .type }
                else { kind = .plain }
                result.append(.init(kind: kind, text: token))
                continue
            } else {
                kind = .plain
            }
            result.append(.init(kind: kind, text: String(input[start..<i])))
        }
        return result
    }
}
