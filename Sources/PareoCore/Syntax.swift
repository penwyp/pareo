import Foundation

public struct CodeToken: Equatable, Sendable {
    public enum Kind: String, Sendable { case plain, keyword, string, comment, number }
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
        if language.isEmpty || language == "text" { return [.init(kind:.plain,text:input)] }
        var result: [CodeToken] = []
        var i = input.startIndex
        func push(_ kind: CodeToken.Kind, _ start: String.Index, _ end: String.Index) {
            result.append(.init(kind:kind,text:String(input[start..<end])))
        }
        while i < input.endIndex {
            let start = i, c = input[i]
            let next = input.index(after:i)
            if c == "\"" || c == "'" || c == "`" {
                i = next
                while i < input.endIndex {
                    let item = input[i]; i = input.index(after:i)
                    if item == "\\" && i < input.endIndex { i = input.index(after:i) }
                    else if item == c { break }
                }
                push(.string,start,i)
            } else if (c == "/" && next < input.endIndex && input[next] == "/") ||
                        (c == "#" && ["python","py","bash","sh","yaml","yml","ruby"].contains(language)) {
                i = next
                while i < input.endIndex && !input[i].isNewline { i = input.index(after:i) }
                push(.comment,start,i)
            } else if c.isNumber {
                i = next
                while i < input.endIndex && (input[i].isNumber || input[i] == ".") { i = input.index(after:i) }
                push(.number,start,i)
            } else if c.isLetter || c == "_" {
                i = next
                while i < input.endIndex && (input[i].isLetter || input[i].isNumber || input[i] == "_") { i = input.index(after:i) }
                let token = String(input[start..<i])
                push(keywords.contains(token) ? .keyword : .plain,start,i)
            } else {
                i = next; push(.plain,start,i)
            }
        }
        return result
    }
}
