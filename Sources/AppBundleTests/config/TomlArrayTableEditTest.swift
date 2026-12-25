@testable import AppBundle
import XCTest

final class TomlArrayTableEditTest: XCTestCase {
    private let rules = ["on-window-detected"]

    private func rewritten(_ toml: String, index: Int = 0, to value: String = "move-node-to-workspace T") throws -> String {
        var editor = TomlTextEditor(toml)
        let snapshot = try editor.arrayTableBlocks(rules)[index].snapshot
        try editor.rewriteString(arrayTable: rules, index: index, key: ["run"], to: value, expecting: snapshot)
        return editor.text
    }

    private func deleted(_ toml: String, index: Int) throws -> String {
        var editor = TomlTextEditor(toml)
        let snapshot = try editor.arrayTableBlocks(rules)[index].snapshot
        try editor.deleteArrayTableBlock(rules, index: index, expecting: snapshot)
        return editor.text
    }

    private func appended(_ toml: String) throws -> String {
        var editor = TomlTextEditor(toml)
        try editor.appendArrayTableBlock(rules, entries: [(["if", "app-id"], "com.example.new"), (["run"], "move-node-to-workspace B")])
        return editor.text
    }

    private let newBlock = "[[on-window-detected]]\nif.app-id = 'com.example.new'\nrun = 'move-node-to-workspace B'\n"

    func testBlocksHaveLinesCommentsAndBody() throws {
        let toml = """
            a = 1

            # About the app
            #   indented too
            [[on-window-detected]]
            if.app-id = 'com.example.a' # trailing
            # inside
            run = '''
            # not a comment
            layout floating'''
            [on-window-detected.if]

            [[on-window-detected]]
            run = 'layout floating'
            """
        let blocks = try TomlTextEditor(toml).arrayTableBlocks(rules)
        assertEquals(blocks.map(\.line), [5, 13])
        assertEquals(blocks[0].commentLines, ["# About the app", "#   indented too"])
        assertEquals(blocks[0].bodyLines, [
            TomlBodyLine(text: "if.app-id = 'com.example.a' # trailing", kind: .key),
            TomlBodyLine(text: "# inside", kind: .comment),
            TomlBodyLine(text: "run = '''", kind: .key),
            TomlBodyLine(text: "# not a comment", kind: .key),
            TomlBodyLine(text: "layout floating'''", kind: .key),
            TomlBodyLine(text: "[on-window-detected.if]", kind: .tableHeader),
        ])
        assertTrue(blocks[0].snapshot.hasPrefix("# About the app\n"))
        assertTrue(blocks[0].snapshot.hasSuffix("[on-window-detected.if]"))
        assertEquals(blocks[1].commentLines, [])
    }

    func testCommentAfterBlankLineIsNotAttached() throws {
        let toml = "# File comment\n\n[[on-window-detected]]\nrun = 'x'\n"
        assertEquals(try TomlTextEditor(toml).arrayTableBlocks(rules)[0].commentLines, [])
    }

    func testInlineArrayElements() throws {
        let toml = """
            on-window-detected = [
                { if.app-id = 'a', run = 'layout floating' }, # one
                { if.app-id = 'b',
                  run = 'layout floating' },
            ]
            """
        let editor = TomlTextEditor(toml)
        assertEquals(try editor.inlineArrayElements(rules), [
            TomlInlineElement(line: 2, text: "{ if.app-id = 'a', run = 'layout floating' }"),
            TomlInlineElement(line: 3, text: "{ if.app-id = 'b',\n      run = 'layout floating' }"),
        ])
        assertEquals(try editor.arrayTableBlocks(rules), [])
        assertNil(try TomlTextEditor("[[on-window-detected]]\nrun = 'x'\n").inlineArrayElements(rules))
    }

    func testRewriteKeepsDoubleQuotes() throws {
        assertEquals(
            try rewritten("[[on-window-detected]]\nif.app-id = 'a'\nrun = \"move-node-to-workspace U\"\n"),
            "[[on-window-detected]]\nif.app-id = 'a'\nrun = \"move-node-to-workspace T\"\n",
        )
    }

    func testRewriteKeepsSingleQuotesAndTrailingComment() throws {
        assertEquals(
            try rewritten("[[on-window-detected]]\nrun = 'layout floating'   # small\n"),
            "[[on-window-detected]]\nrun = 'move-node-to-workspace T'   # small\n",
        )
    }

    func testRewriteKeepsOneElementArrayAndSpacing() throws {
        assertEquals(
            try rewritten("[[on-window-detected]]\nrun = [ \"layout floating\" , ] # c\n"),
            "[[on-window-detected]]\nrun = [ \"move-node-to-workspace T\" , ] # c\n",
        )
        assertEquals(
            try rewritten("[[on-window-detected]]\nrun = [\n  'layout floating', # why\n]\n"),
            "[[on-window-detected]]\nrun = [\n  'move-node-to-workspace T', # why\n]\n",
        )
    }

    func testRewriteKeepsMultilineDelimiters() throws {
        assertEquals(
            try rewritten("[[on-window-detected]]\nrun = '''\nlayout floating'''\n"),
            "[[on-window-detected]]\nrun = '''\nmove-node-to-workspace T'''\n",
        )
        assertEquals(
            try rewritten("[[on-window-detected]]\nrun = \"\"\"layout floating\"\"\"\n", to: "layout floating"),
            "[[on-window-detected]]\nrun = \"\"\"layout floating\"\"\"\n",
        )
    }

    func testRewriteTouchesOnlyItsBlock() throws {
        let toml = "[[on-window-detected]]\nrun = 'layout floating'\n\n[[on-window-detected]]\nrun = 'layout floating'\n"
        assertEquals(try rewritten(toml, index: 1), "[[on-window-detected]]\nrun = 'layout floating'\n\n[[on-window-detected]]\nrun = 'move-node-to-workspace T'\n")
    }

    func testRewriteRefusesArraysOfSeveralCommandsAndInlineLists() throws {
        var editor = TomlTextEditor("[[on-window-detected]]\nrun = ['a', 'b']\n")
        let snapshot = try editor.arrayTableBlocks(rules)[0].snapshot
        XCTAssertThrowsError(try editor.rewriteString(arrayTable: rules, index: 0, key: ["run"], to: "x", expecting: snapshot))
        var inline = TomlTextEditor("on-window-detected = [{ run = 'a' }]\n")
        XCTAssertThrowsError(try inline.rewriteString(arrayTable: rules, index: 0, key: ["run"], to: "x", expecting: "")) { error in
            assertTrue(error is TomlEditError && error as? TomlEditError != .stale)
        }
    }

    func testRewriteRefusesQuotesBackslashesAndNewlines() throws {
        let toml = "[[on-window-detected]]\nrun = 'layout floating'\n"
        var editor = TomlTextEditor(toml)
        let snapshot = try editor.arrayTableBlocks(rules)[0].snapshot
        for value in ["it's", "a\"b", "a\\b", "a\nb", "a\r\nb"] {
            XCTAssertThrowsError(try editor.rewriteString(arrayTable: rules, index: 0, key: ["run"], to: value, expecting: snapshot)) {
                assertEquals($0 as? TomlEditError, .unsupported("Only plain names can be written into any kind of TOML string"))
            }
        }
        assertEquals(editor.text, toml)
    }

    func testStaleSnapshotIsRefused() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'a'\nrun = 'layout floating'\n"
        var editor = TomlTextEditor(toml)
        let stale = "[[on-window-detected]]\nif.app-id = 'b'\nrun = 'layout floating'"
        XCTAssertThrowsError(try editor.rewriteString(arrayTable: rules, index: 0, key: ["run"], to: "x", expecting: stale)) { assertEquals($0 as? TomlEditError, .stale) }
        XCTAssertThrowsError(try editor.deleteArrayTableBlock(rules, index: 0, expecting: stale)) { assertEquals($0 as? TomlEditError, .stale) }
        XCTAssertThrowsError(try editor.deleteArrayTableBlock(rules, index: 3, expecting: stale)) { assertEquals($0 as? TomlEditError, .stale) }
        assertEquals(editor.text, toml)
    }

    func testDeleteRemovesAttachedCommentsAndOneBlankLine() throws {
        let toml = """
            [[on-window-detected]]
            run = 'a'

            # About b
            [[on-window-detected]]
            run = 'b'

            [[on-window-detected]]
            run = 'c'

            """
        assertEquals(try deleted(toml, index: 1), """
            [[on-window-detected]]
            run = 'a'

            [[on-window-detected]]
            run = 'c'

            """)
    }

    func testDeleteKeepsCommentSeparatedByBlankLine() throws {
        let toml = "a = 1\n# Rules\n\n[[on-window-detected]]\nrun = 'b'\n\n[b]\nc = 2\n"
        assertEquals(try deleted(toml, index: 0), "a = 1\n# Rules\n\n[b]\nc = 2\n")
    }

    func testDeleteFirstAndLastBlock() throws {
        let toml = "[[on-window-detected]]\nrun = 'a'\n\n[[on-window-detected]]\nrun = 'b'\n"
        assertEquals(try deleted(toml, index: 0), "[[on-window-detected]]\nrun = 'b'\n")
        assertEquals(try deleted(toml, index: 1), "[[on-window-detected]]\nrun = 'a'\n")
        assertEquals(try deleted("a = 1\n\n[[on-window-detected]]\nrun = 'b'", index: 0), "a = 1\n")
    }

    func testDeleteBetweenBlocksWithoutBlankLines() throws {
        let toml = "[[on-window-detected]]\nrun = 'a'\n[[on-window-detected]]\nrun = 'b'\n[[on-window-detected]]\nrun = 'c'\n"
        assertEquals(try deleted(toml, index: 1), "[[on-window-detected]]\nrun = 'a'\n[[on-window-detected]]\nrun = 'c'\n")
    }

    func testDeleteIncludesSubTables() throws {
        let toml = "[[on-window-detected]]\nrun = 'a'\n[on-window-detected.if]\napp-id = 'x'\n\n[gaps]\ninner.horizontal = 1\n"
        assertEquals(try deleted(toml, index: 0), "[gaps]\ninner.horizontal = 1\n")
    }

    func testDeleteKeepsCrLf() throws {
        let toml = "a = 1\r\n\r\n[[on-window-detected]]\r\nrun = 'b'\r\n\r\n[b]\r\nc = 2\r\n"
        assertEquals(try deleted(toml, index: 0), "a = 1\r\n\r\n[b]\r\nc = 2\r\n")
    }

    func testAppendAddsOneBlankLine() throws {
        assertEquals(try appended("a = 1\n"), "a = 1\n\n" + newBlock)
        assertEquals(try appended("a = 1\n\n"), "a = 1\n\n" + newBlock)
        assertEquals(try appended("a = 1\n  \n"), "a = 1\n  \n" + newBlock)
    }

    func testAppendWithoutFinalNewline() throws {
        assertEquals(try appended("a = 1"), "a = 1\n\n" + newBlock)
    }

    func testAppendToEmptyFile() throws {
        assertEquals(try appended(""), newBlock)
    }

    func testAppendUsesCrLfWhenTheFileDoes() throws {
        assertEquals(try appended("a = 1\r\n"), "a = 1\r\n\r\n" + newBlock.replacingOccurrences(of: "\n", with: "\r\n"))
    }

    func testAppendRefusesInlineList() throws {
        var editor = TomlTextEditor("on-window-detected = []\n")
        XCTAssertThrowsError(try editor.appendArrayTableBlock(rules, entries: []))
    }
}
