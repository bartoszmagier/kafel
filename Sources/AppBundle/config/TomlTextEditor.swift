/// Changes values in TOML text in place, so comments, blank lines, key order and quoting of the rest of the file survive.
/// It understands enough TOML to locate `key = value` pairs and `[table]` headers. Values inside inline tables
/// and array-of-tables (`[[...]]`) can't be edited.
struct TomlTextEditor {
    private var chars: [Character]
    var text: String { String(chars) }

    init(_ text: String) {
        chars = Array(text)
    }

    /// `literal` must already be valid TOML, e.g. `true`, `8`, `'tiles'` or `[{ monitor.main = 8 }, 1]`
    mutating func set(_ path: [String], literal: String) throws(TomlEditError) {
        var scanner = TomlScanner(chars)
        let document = try scanner.scan()
        if let entry = document.entries.first(where: { $0.path == path && !$0.isInArrayTable }) {
            chars.replaceSubrange(entry.valueRange, with: Array(literal))
            return
        }
        if let conflicting = document.entries.first(where: { !$0.isInArrayTable && ($0.path.starts(with: path) || path.starts(with: $0.path)) }) {
            throw .unsupported("'\(path.joined(separator: "."))' is defined as part of '\(conflicting.path.joined(separator: "."))'. Edit it in the config file")
        }
        let section = document.sections
            .filter { !$0.isArrayTable && path.starts(with: $0.path) && $0.path.count < path.count }
            .max(by: { $0.path.count < $1.path.count })
        let keyLine = tomlKeyLiteral(path.dropFirst(section?.path.count ?? 0)) + " = " + literal
        if let section {
            chars.insert(contentsOf: Array("\n" + keyLine), at: section.lastLineEnd)
        } else if let rootEnd = document.rootLastEntryLineEnd {
            chars.insert(contentsOf: Array("\n" + keyLine), at: rootEnd)
        } else if let firstSection = document.sections.first {
            chars.insert(contentsOf: Array(keyLine + "\n\n"), at: firstSection.headerLineStart)
        } else {
            let separator = chars.isEmpty || chars.last == "\n" ? "" : "\n"
            chars.append(contentsOf: Array(separator + keyLine + "\n"))
        }
    }
}

enum TomlEditError: Error, Equatable, CustomStringConvertible {
    case unsupported(String)
    case syntax(String)

    var description: String {
        switch self {
            case .unsupported(let msg), .syntax(let msg): msg
        }
    }
}

func tomlStringLiteral(_ string: String) -> String {
    if !string.contains("'") && !string.contains("\n") {
        return "'\(string)'"
    }
    let escaped = string
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
        .replacingOccurrences(of: "\n", with: "\\n")
    return "\"\(escaped)\""
}

func tomlKeyLiteral(_ path: some Sequence<String>) -> String {
    path.map { key in
        key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } && !key.isEmpty
            ? key
            : tomlQuotedKey(key)
    }.joined(separator: ".")
}

func tomlQuotedKey(_ key: String) -> String {
    "\"" + key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

private struct TomlDocument {
    struct Entry {
        let path: [String]
        let valueRange: Range<Int>
        let isInArrayTable: Bool
    }

    struct Section {
        let path: [String]
        let isArrayTable: Bool
        let headerLineStart: Int
        /// Position of the line break (or end of text) after the header or after the section's last entry
        var lastLineEnd: Int
    }

    var entries: [Entry] = []
    var sections: [Section] = []
    var rootLastEntryLineEnd: Int? = nil
}

private struct TomlScanner {
    let chars: [Character]
    var i = 0

    init(_ chars: [Character]) {
        self.chars = chars
    }

    mutating func scan() throws(TomlEditError) -> TomlDocument {
        var document = TomlDocument()
        while true {
            skipWhitespaceAndComments(includingNewlines: true)
            guard i < chars.count else { return document }
            if chars[i] == "[" {
                let headerLineStart = lineStart(of: i)
                let isArrayTable = peek(1) == "["
                i += isArrayTable ? 2 : 1
                let path = try scanKeyPath()
                skipSpaces()
                guard i < chars.count, chars[i] == "]", !isArrayTable || peek(1) == "]" else {
                    throw .syntax("Can't parse the table header at line \(lineNumber(of: headerLineStart))")
                }
                i += isArrayTable ? 2 : 1
                document.sections.append(.init(path: path, isArrayTable: isArrayTable, headerLineStart: headerLineStart, lastLineEnd: endOfLine()))
            } else {
                let keyStart = i
                let keyPath = try scanKeyPath()
                skipSpaces()
                guard i < chars.count, chars[i] == "=" else {
                    throw .syntax("Expected '=' after the key at line \(lineNumber(of: keyStart))")
                }
                i += 1
                skipSpaces()
                let valueStart = i
                let valueEnd = try scanValue()
                i = valueEnd
                let lineEnd = endOfLine()
                let section = document.sections.last
                document.entries.append(.init(
                    path: (section?.path ?? []) + keyPath,
                    valueRange: valueStart ..< valueEnd,
                    isInArrayTable: section?.isArrayTable ?? false,
                ))
                if document.sections.isEmpty {
                    document.rootLastEntryLineEnd = lineEnd
                } else {
                    document.sections[document.sections.count - 1].lastLineEnd = lineEnd
                }
            }
        }
    }

    private func peek(_ offset: Int) -> Character? { chars.indices.contains(i + offset) ? chars[i + offset] : nil }

    private mutating func skipSpaces() {
        while i < chars.count, chars[i] == " " || chars[i] == "\t" { i += 1 }
    }

    private mutating func skipWhitespaceAndComments(includingNewlines: Bool) {
        while i < chars.count {
            let c = chars[i]
            if c == " " || c == "\t" || (includingNewlines && c.isNewline) {
                i += 1
            } else if c == "#" {
                while i < chars.count, !chars[i].isNewline { i += 1 }
            } else {
                return
            }
        }
    }

    /// Skips the rest of the line (spaces and a comment) and returns the position of the line break or end of text
    private mutating func endOfLine() -> Int {
        skipWhitespaceAndComments(includingNewlines: false)
        return i
    }

    private func lineStart(of position: Int) -> Int {
        var start = position
        while start > 0, !chars[start - 1].isNewline { start -= 1 }
        return start
    }

    private func lineNumber(of position: Int) -> Int {
        chars[..<position].count(where: \.isNewline) + 1
    }

    private mutating func scanKeyPath() throws(TomlEditError) -> [String] {
        var path: [String] = []
        while true {
            skipSpaces()
            guard i < chars.count else { throw .syntax("Unexpected end of file in a key") }
            switch chars[i] {
                case "\"", "'":
                    let quote = chars[i]
                    let start = i
                    i = try scanSingleLineString(from: i)
                    var key = String(chars[(start + 1) ..< (i - 1)])
                    if quote == "\"" {
                        key = key.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\")
                    }
                    path.append(key)
                default:
                    let start = i
                    while i < chars.count, chars[i].isASCII && (chars[i].isLetter || chars[i].isNumber || chars[i] == "-" || chars[i] == "_") { i += 1 }
                    guard i > start else { throw .syntax("Can't parse a key at line \(lineNumber(of: start))") }
                    path.append(String(chars[start ..< i]))
            }
            skipSpaces()
            guard i < chars.count, chars[i] == "." else { return path }
            i += 1
        }
    }

    private func scanSingleLineString(from start: Int) throws(TomlEditError) -> Int {
        let quote = chars[start]
        var j = start + 1
        while j < chars.count {
            if chars[j].isNewline { break }
            if quote == "\"" && chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == quote { return j + 1 }
            j += 1
        }
        throw .syntax("Unterminated string at line \(lineNumber(of: start))")
    }

    private func scanString(from start: Int) throws(TomlEditError) -> Int {
        let quote = chars[start]
        let isMultiline = chars.indices.contains(start + 2) && chars[start + 1] == quote && chars[start + 2] == quote
        guard isMultiline else { return try scanSingleLineString(from: start) }
        var j = start + 3
        while j + 2 < chars.count {
            if quote == "\"" && chars[j] == "\\" {
                j += 2
                continue
            }
            if chars[j] == quote && chars[j + 1] == quote && chars[j + 2] == quote {
                var end = j + 3
                while end < chars.count, chars[end] == quote { end += 1 } // Up to two quotes may belong to the content
                return end
            }
            j += 1
        }
        throw .syntax("Unterminated multi-line string at line \(lineNumber(of: start))")
    }

    private func scanValue() throws(TomlEditError) -> Int {
        guard i < chars.count, !chars[i].isNewline else { throw .syntax("Missing value at line \(lineNumber(of: i))") }
        switch chars[i] {
            case "\"", "'":
                return try scanString(from: i)
            case "[", "{":
                var depth = 0
                var j = i
                while j < chars.count {
                    switch chars[j] {
                        case "\"", "'":
                            j = try scanString(from: j)
                            continue
                        case "#":
                            while j < chars.count, !chars[j].isNewline { j += 1 }
                            continue
                        case "[", "{": depth += 1
                        case "]", "}":
                            depth -= 1
                            if depth == 0 { return j + 1 }
                        default: break
                    }
                    j += 1
                }
                throw .syntax("Unterminated array or inline table at line \(lineNumber(of: i))")
            default:
                var end = i
                while end < chars.count, !chars[end].isNewline, chars[end] != "#" { end += 1 }
                while end > i, chars[end - 1] == " " || chars[end - 1] == "\t" { end -= 1 }
                return end
        }
    }
}
