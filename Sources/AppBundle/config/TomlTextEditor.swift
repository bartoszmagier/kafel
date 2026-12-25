import Common

/// Changes values in TOML text in place, so comments, blank lines, key order and quoting of the rest of the file survive.
/// It understands enough TOML to locate `key = value` pairs and `[table]` headers. Values inside inline tables
/// can't be edited. Of array-of-tables (`[[...]]`) blocks, a string value can be rewritten, and whole blocks appended or deleted.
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

    func arrayTableBlocks(_ path: [String]) throws(TomlEditError) -> [TomlBlockText] {
        var scanner = TomlScanner(chars)
        let document = try scanner.scan()
        let blocks = document.arrayTableBlocks(path, chars)
        return zip(blocks, lineNumbers(of: blocks.map(\.headerLineStart))).map { block, line in
            TomlBlockText(
                line: line,
                commentLines: lines(in: block.attachedCommentStart ..< block.headerLineStart).map { String(chars[$0]) },
                bodyLines: bodyLines(of: block, document),
                snapshot: String(chars[block.attachedCommentStart ..< block.extentEnd]),
            )
        }
    }

    /// The elements of an inline array `key = [{ … }, { … }]`, or nil if the key isn't written that way
    func inlineArrayElements(_ path: [String]) throws(TomlEditError) -> [TomlInlineElement]? {
        var scanner = TomlScanner(chars)
        let document = try scanner.scan()
        guard let entry = document.entries.first(where: { $0.path == path && !$0.isInArrayTable }),
              chars[entry.valueRange.lowerBound] == "["
        else { return nil }
        let elements = try scanner.arrayElementRanges(entry.valueRange)
        return zip(elements, lineNumbers(of: elements.map(\.lowerBound))).map { TomlInlineElement(line: $1, text: String(chars[$0])) }
    }

    /// Replaces the content of a string value of the `index`-th `[[path]]` block, keeping its quotes.
    /// A one-element array keeps its brackets, and its element keeps its quotes.
    mutating func rewriteString(arrayTable path: [String], index: Int, key: [String], to newValue: String, expecting snapshot: String) throws(TomlEditError) {
        guard !newValue.contains(where: { "'\"\\".contains($0) || $0.isNewline }) else {
            throw .unsupported("Only plain names can be written into any kind of TOML string")
        }
        var scanner = TomlScanner(chars)
        let document = try scanner.scan()
        let block = try document.block(path, index: index, expecting: snapshot, chars)
        guard let entry = block.entries.first(where: { $0.path == path + key }) else {
            throw .unsupported("'\(key.joined(separator: "."))' isn't written in this block")
        }
        var stringRange = entry.valueRange
        if chars[stringRange.lowerBound] == "[" {
            guard let element = try scanner.arrayElementRanges(stringRange).singleOrNil() else {
                throw .unsupported("'\(key.joined(separator: "."))' isn't one string")
            }
            stringRange = element
        }
        let quote = chars[stringRange.lowerBound]
        guard quote == "'" || quote == "\"" else { throw .unsupported("'\(key.joined(separator: "."))' isn't a string") }
        let isMultiline = stringRange.count >= 6 && chars[stringRange.lowerBound + 1] == quote && chars[stringRange.lowerBound + 2] == quote
        let delimiterLength = isMultiline ? 3 : 1
        var contentStart = stringRange.lowerBound + delimiterLength
        if delimiterLength == 3 && chars[contentStart].isNewline {
            contentStart += 1 // TOML drops a line break right after the opening delimiter
        }
        chars.replaceSubrange(contentStart ..< stringRange.upperBound - delimiterLength, with: Array(newValue))
    }

    /// Appends `[[path]]` with string values at the end of the text, after one blank line
    mutating func appendArrayTableBlock(_ path: [String], entries: [(key: [String], value: String)]) throws(TomlEditError) {
        var scanner = TomlScanner(chars)
        try scanner.scan().checkNotInline(path)
        let newline: Character = chars.contains("\r\n") ? "\r\n" : "\n"
        if let last = chars.last, !last.isNewline {
            chars.append(newline)
        }
        if !chars.isEmpty && !lines(in: lineStart(of: chars.count - 1) ..< chars.count).allSatisfy(isBlank) {
            chars.append(newline)
        }
        let blockLines = ["[[\(tomlKeyLiteral(path))]]"] + entries.map { tomlKeyLiteral($0.key) + " = " + tomlStringLiteral($0.value) }
        for line in blockLines {
            chars.append(contentsOf: Array(line))
            chars.append(newline)
        }
    }

    /// Deletes the `index`-th `[[path]]` block with the comment lines directly above it.
    /// One blank line next to it goes too, so no doubled blank line, no blank first line and no blank last line is left.
    mutating func deleteArrayTableBlock(_ path: [String], index: Int, expecting snapshot: String) throws(TomlEditError) {
        var scanner = TomlScanner(chars)
        let document = try scanner.scan()
        let block = try document.block(path, index: index, expecting: snapshot, chars)
        let start = block.attachedCommentStart
        let end = block.extentEnd < chars.count ? block.extentEnd + 1 : chars.count
        chars.removeSubrange(start ..< end)
        let nextLine = start ..< (chars[start...].firstIndex(where: \.isNewline).map { $0 + 1 } ?? chars.count)
        let isNextLineBlank = !nextLine.isEmpty && isBlank(nextLine)
        if isNextLineBlank && (start == 0 || isBlank(lineStart(of: start - 1) ..< start)) {
            chars.removeSubrange(nextLine)
        } else if start == chars.count && start > 0 {
            let previousLine = lineStart(of: start - 1) ..< start
            if isBlank(previousLine) {
                chars.removeSubrange(previousLine)
            }
        }
    }

    private func isBlank(_ range: Range<Int>) -> Bool {
        chars[range].allSatisfy { $0 == " " || $0 == "\t" || $0.isNewline }
    }

    private func lineStart(of position: Int) -> Int {
        var start = position
        while start > 0, !chars[start - 1].isNewline { start -= 1 }
        return start
    }

    /// 1-based lines of positions in ascending order, counted in one pass
    private func lineNumbers(of positions: [Int]) -> [Int] {
        var line = 1
        var counted = 0
        return positions.map { position in
            line += chars[counted ..< position].count(where: \.isNewline)
            counted = position
            return line
        }
    }

    /// Ranges of the lines in `range`, without their line breaks
    private func lines(in range: Range<Int>) -> [Range<Int>] {
        var result: [Range<Int>] = []
        var start = range.lowerBound
        for position in range where chars[position].isNewline {
            result.append(start ..< position)
            start = position + 1
        }
        if start < range.upperBound {
            result.append(start ..< range.upperBound)
        }
        return result
    }

    private func bodyLines(of block: TomlDocument.ArrayTableBlock, _ document: TomlDocument) -> [TomlBodyLine] {
        let headerLineEnd = document.sections[block.sectionIndex].headerLineEnd
        guard headerLineEnd < block.extentEnd else { return [] }
        return lines(in: (headerLineEnd + 1) ..< block.extentEnd).compactMap { line in
            let text = String(chars[line])
            if block.entries.contains(where: { $0.valueRange.lowerBound < line.lowerBound && line.lowerBound < $0.valueRange.upperBound }) {
                return TomlBodyLine(text: text, kind: .key) // Continues a multi-line value
            }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return nil }
            if trimmed.hasPrefix("#") { return TomlBodyLine(text: text, kind: .comment) }
            if trimmed.hasPrefix("[") { return TomlBodyLine(text: text, kind: .tableHeader) }
            return TomlBodyLine(text: text, kind: .key)
        }
    }
}

/// The text of one `[[array-table]]` block
struct TomlBlockText: Equatable {
    /// 1-based line of the `[[…]]` header
    let line: Int
    /// Full-line comments directly above the header, with no blank line between
    let commentLines: [String]
    /// The lines after the header, as written, without blank lines between entries
    let bodyLines: [TomlBodyLine]
    /// The block's text with its comments, to refuse edits when the file changed meanwhile
    let snapshot: String
}

struct TomlBodyLine: Equatable {
    enum Kind { case key, comment, tableHeader }

    let text: String
    let kind: Kind
}

struct TomlInlineElement: Equatable {
    let line: Int
    let text: String
}

enum TomlEditError: Error, Equatable, CustomStringConvertible {
    case unsupported(String)
    case syntax(String)
    case stale

    var description: String {
        switch self {
            case .unsupported(let msg), .syntax(let msg): msg
            case .stale: "The text changed since it was read"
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
        /// Position of the line break (or end of text) after the header
        let headerLineEnd: Int
        /// Position of the line break (or end of text) after the header or after the section's last entry
        var lastLineEnd: Int
    }

    /// A `[[path]]` header with its entries and sub-tables (`[path.sub]`)
    struct ArrayTableBlock {
        let sectionIndex: Int
        let headerLineStart: Int
        let attachedCommentStart: Int
        /// Position of the line break (or end of text) after the block's last line
        let extentEnd: Int
        let entries: [Entry]
    }

    var entries: [Entry] = []
    var sections: [Section] = []
    var rootLastEntryLineEnd: Int? = nil

    func arrayTableBlocks(_ path: [String], _ chars: [Character]) -> [ArrayTableBlock] {
        sections.indices.filter { sections[$0].isArrayTable && sections[$0].path == path }.map { sectionIndex in
            let header = sections[sectionIndex]
            var lastSection = sectionIndex
            while sections.indices.contains(lastSection + 1),
                  sections[lastSection + 1].path.count > path.count && sections[lastSection + 1].path.starts(with: path)
            {
                lastSection += 1
            }
            let extentEnd = sections[lastSection].lastLineEnd
            return ArrayTableBlock(
                sectionIndex: sectionIndex,
                headerLineStart: header.headerLineStart,
                attachedCommentStart: attachedCommentStart(above: header.headerLineStart, chars),
                extentEnd: extentEnd,
                entries: entries.filter { (header.headerLineStart ..< extentEnd).contains($0.valueRange.lowerBound) },
            )
        }
    }

    func block(_ path: [String], index: Int, expecting snapshot: String, _ chars: [Character]) throws(TomlEditError) -> ArrayTableBlock {
        try checkNotInline(path)
        let blocks = arrayTableBlocks(path, chars)
        guard blocks.indices.contains(index), String(chars[blocks[index].attachedCommentStart ..< blocks[index].extentEnd]) == snapshot else {
            throw .stale
        }
        return blocks[index]
    }

    func checkNotInline(_ path: [String]) throws(TomlEditError) {
        if entries.contains(where: { $0.path == path && !$0.isInArrayTable }) {
            throw .unsupported("'\(path.joined(separator: "."))' is written as one list. Edit it in the config file")
        }
    }

    private func attachedCommentStart(above headerLineStart: Int, _ chars: [Character]) -> Int {
        var start = headerLineStart
        while start > 0 {
            var previousLineStart = start - 1
            while previousLineStart > 0, !chars[previousLineStart - 1].isNewline { previousLineStart -= 1 }
            let line = chars[previousLineStart ..< start - 1]
            let isComment = line.first { $0 != " " && $0 != "\t" } == "#" &&
                !entries.contains { $0.valueRange.lowerBound < previousLineStart && previousLineStart < $0.valueRange.upperBound }
            guard isComment else { break }
            start = previousLineStart
        }
        return start
    }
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
                let headerLineEnd = endOfLine()
                document.sections.append(.init(path: path, isArrayTable: isArrayTable, headerLineStart: headerLineStart, headerLineEnd: headerLineEnd, lastLineEnd: headerLineEnd))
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

    /// Ranges of the elements of the array value in `range`
    mutating func arrayElementRanges(_ range: Range<Int>) throws(TomlEditError) -> [Range<Int>] {
        var result: [Range<Int>] = []
        i = range.lowerBound + 1
        while true {
            skipWhitespaceAndComments(includingNewlines: true)
            guard i < range.upperBound - 1 else { return result }
            let start = i
            var end = try scanValue()
            if !"'\"[{".contains(chars[start]) {
                end = start
                while end < range.upperBound - 1, !",]#".contains(chars[end]), !chars[end].isNewline { end += 1 }
                while end > start, chars[end - 1] == " " || chars[end - 1] == "\t" { end -= 1 }
            }
            guard end > start else { throw .syntax("Can't parse the array at line \(lineNumber(of: range.lowerBound))") }
            result.append(start ..< end)
            i = end
            skipWhitespaceAndComments(includingNewlines: true)
            if i < chars.count, chars[i] == "," { i += 1 }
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
