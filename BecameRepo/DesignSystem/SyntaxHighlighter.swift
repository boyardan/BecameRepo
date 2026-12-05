import SwiftUI

enum SyntaxHighlighter {
    private static let keywords: Set<String> = [
        "func", "return", "if", "else", "for", "range", "switch", "case", "default",
        "break", "continue", "defer", "go", "select", "struct", "interface", "type",
        "package", "import", "var", "const", "let", "class", "enum", "protocol",
        "extension", "guard", "where", "async", "await", "try", "catch", "throw",
        "throws", "public", "private", "internal", "fileprivate", "static", "final",
        "nil", "null", "true", "false", "self", "Self", "in", "of", "from", "export",
        "function", "new", "this", "super", "def", "class", "with", "as", "pass",
        "SELECT", "FROM", "WHERE", "JOIN", "LEFT", "INNER", "ON", "AND", "OR",
        "ORDER", "BY", "GROUP", "LIMIT", "INSERT", "UPDATE", "DELETE", "SET"
    ]

    private static let builtinTypes: Set<String> = [
        "string", "int", "int64", "uint64", "float64", "bool", "error", "byte", "any",
        "String", "Int", "Double", "Bool", "Error", "Data", "URL", "UUID", "Date",
        "View", "State", "Binding", "Task", "Result", "Array", "Dictionary", "Set",
        "Promise", "Record", "Context", "http", "ResponseWriter", "Request"
    ]

    static func highlightLine(_ line: String, fileExtension: String) -> AttributedString {
        var result = AttributedString(line)
        result.foregroundColor = Theme.Syntax.plain

        let ext = fileExtension.lowercased()
        let trimmed = line.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("--") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") {
            if ext != "md" || trimmed.hasPrefix("//") {
                result.foregroundColor = Theme.Syntax.comment
                return result
            }
        }

        if ext == "md" {
            if trimmed.hasPrefix("#") {
                result.foregroundColor = Theme.Syntax.keyword
            }
            return result
        }

        var commentStart: String.Index?
        var inSingle = false
        var inDouble = false
        var inBacktick = false
        var idx = line.startIndex

        while idx < line.endIndex {
            let ch = line[idx]
            let next = line.index(after: idx)

            if ch == "\\" && (inSingle || inDouble) && next < line.endIndex {
                idx = line.index(after: next)
                continue
            }

            if !inDouble && !inBacktick && ch == "'" {
                inSingle.toggle()
            } else if !inSingle && !inBacktick && ch == "\"" {
                inDouble.toggle()
            } else if !inSingle && !inDouble && ch == "`" {
                inBacktick.toggle()
            } else if !inSingle && !inDouble && !inBacktick {
                if ch == "/" && next < line.endIndex && line[next] == "/" {
                    commentStart = idx
                    break
                }
                if ch == "#" && (ext == "py" || ext == "yml" || ext == "yaml" || ext == "sh") {
                    commentStart = idx
                    break
                }
            }
            idx = next
        }

        let codeEnd = commentStart ?? line.endIndex
        if let commentStart {
            applyColor(Theme.Syntax.comment, range: commentStart..<line.endIndex, in: line, target: &result)
        }

        let codeSlice = String(line[..<codeEnd])
        colorStrings(in: codeSlice, source: line, target: &result)
        colorIdentifiersAndNumbers(in: codeSlice, source: line, target: &result)

        return result
    }

    private static func colorStrings(in slice: String, source: String, target: inout AttributedString) {
        var idx = slice.startIndex
        while idx < slice.endIndex {
            let ch = slice[idx]
            if ch == "\"" || ch == "'" || ch == "`" {
                let quote = ch
                let start = idx
                idx = slice.index(after: idx)
                while idx < slice.endIndex {
                    let c = slice[idx]
                    if c == "\\" {
                        idx = slice.index(after: idx)
                        if idx < slice.endIndex { idx = slice.index(after: idx) }
                        continue
                    }
                    if c == quote {
                        idx = slice.index(after: idx)
                        break
                    }
                    idx = slice.index(after: idx)
                }
                applyColor(Theme.Syntax.string, range: start..<idx, in: source, target: &target)
            } else {
                idx = slice.index(after: idx)
            }
        }
    }

    private static func colorIdentifiersAndNumbers(in slice: String, source: String, target: inout AttributedString) {
        var inQuote: Character?
        var idx = slice.startIndex

        while idx < slice.endIndex {
            let ch = slice[idx]

            if let q = inQuote {
                if ch == "\\" {
                    idx = slice.index(after: idx)
                    if idx < slice.endIndex { idx = slice.index(after: idx) }
                    continue
                }
                if ch == q { inQuote = nil }
                idx = slice.index(after: idx)
                continue
            }

            if ch == "\"" || ch == "'" || ch == "`" {
                inQuote = ch
                idx = slice.index(after: idx)
                continue
            }

            if ch.isLetter || ch == "_" {
                let start = idx
                while idx < slice.endIndex && (slice[idx].isLetter || slice[idx].isNumber || slice[idx] == "_") {
                    idx = slice.index(after: idx)
                }
                let word = String(slice[start..<idx])
                if keywords.contains(word) {
                    applyColor(Theme.Syntax.keyword, range: start..<idx, in: source, target: &target)
                } else if builtinTypes.contains(word) || (word.first?.isUppercase == true && word.count > 1 && word.contains(where: \.isLowercase)) {
                    applyColor(Theme.Syntax.typeName, range: start..<idx, in: source, target: &target)
                }
            } else if ch.isNumber {
                let start = idx
                while idx < slice.endIndex && (slice[idx].isNumber || slice[idx] == "." || slice[idx] == "x" || slice[idx] == "_") {
                    idx = slice.index(after: idx)
                }
                applyColor(Theme.Syntax.number, range: start..<idx, in: source, target: &target)
            } else {
                idx = slice.index(after: idx)
            }
        }
    }

    private static func applyColor(
        _ color: Color,
        range: Range<String.Index>,
        in source: String,
        target: inout AttributedString
    ) {
        guard let lower = AttributedString.Index(range.lowerBound, within: target),
              let upper = AttributedString.Index(range.upperBound, within: target) else {
            return
        }
        target[lower..<upper].foregroundColor = color
    }
}
