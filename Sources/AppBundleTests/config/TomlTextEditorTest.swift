@testable import AppBundle
import XCTest

final class TomlTextEditorTest: XCTestCase {
    private func edited(_ toml: String, _ path: [String], _ literal: String) throws -> String {
        var editor = TomlTextEditor(toml)
        try editor.set(path, literal: literal)
        return editor.text
    }

    func testReplacesValueKeepingCommentsAndFormatting() throws {
        let toml = """
            # Start at login
            start-at-login   =   true   # keep this comment
            accordion-padding = 30
            """
        assertEquals(try edited(toml, ["start-at-login"], "false"), """
            # Start at login
            start-at-login   =   false   # keep this comment
            accordion-padding = 30
            """)
    }

    func testReplacesDottedKeyInTableWithMultilineArray() throws {
        let toml = """
            [gaps]
            inner.horizontal = [
                { monitor."built-in" = 8 }, # laptop
                1,
            ]
            inner.vertical = 8
            """
        assertEquals(try edited(toml, ["gaps", "inner", "horizontal"], "4"), """
            [gaps]
            inner.horizontal = 4
            inner.vertical = 8
            """)
    }

    func testValueContainingHashIsNotTreatedAsComment() throws {
        let toml = "default-root-container-layout = 'a # b' # comment\n"
        assertEquals(try edited(toml, ["default-root-container-layout"], "'tiles'"), "default-root-container-layout = 'tiles' # comment\n")
    }

    func testInsertsMissingKeyAfterLastEntryOfItsTable() throws {
        let toml = """
            [gaps]
            inner.horizontal = 8
            # Comment that belongs to the next table

            [mode.main.binding]
            alt-1 = 'workspace 1'
            """
        assertEquals(try edited(toml, ["gaps", "outer", "left"], "16"), """
            [gaps]
            inner.horizontal = 8
            outer.left = 16
            # Comment that belongs to the next table

            [mode.main.binding]
            alt-1 = 'workspace 1'
            """)
    }

    func testInsertsTopLevelKeyBeforeFirstTable() throws {
        let toml = """
            # File comment
            start-at-login = true

            [gaps]
            inner.horizontal = 8
            """
        assertEquals(try edited(toml, ["accordion-padding"], "50"), """
            # File comment
            start-at-login = true
            accordion-padding = 50

            [gaps]
            inner.horizontal = 8
            """)
    }

    func testTopLevelKeyIsNotTakenFromArrayOfTables() throws {
        let toml = """
            [[on-window-detected]]
            if.app-id = 'com.apple.Music'
            run = 'layout floating'
            """
        assertEquals(try edited(toml, ["run"], "'x'"), """
            run = 'x'

            [[on-window-detected]]
            if.app-id = 'com.apple.Music'
            run = 'layout floating'
            """)
    }

    func testInsertsIntoEmptyFile() throws {
        assertEquals(try edited("", ["start-at-login"], "true"), "start-at-login = true\n")
        assertEquals(try edited("# only a comment", ["start-at-login"], "true"), "# only a comment\nstart-at-login = true\n")
    }

    func testQuotesKeysThatAreNotBare() throws {
        assertEquals(try edited("", ["gaps", "monitor name"], "1"), "gaps.\"monitor name\" = 1\n")
    }

    func testRefusesToEditInsideInlineTable() {
        XCTAssertThrowsError(try edited("gaps = { inner.horizontal = 8 }\n", ["gaps", "inner", "vertical"], "8")) { error in
            assertEquals((error as? TomlEditError)?.description.contains("defined as part of 'gaps'"), true)
        }
    }

    func testMultilineStringsAreSkipped() throws {
        let toml = """
            exec.env-vars = { PATH = '''
            [not-a-table]
            ''' }
            start-at-login = true
            """
        assertEquals(try edited(toml, ["start-at-login"], "false"), """
            exec.env-vars = { PATH = '''
            [not-a-table]
            ''' }
            start-at-login = false
            """)
    }

    func testStringLiterals() {
        assertEquals(tomlStringLiteral("tiles"), "'tiles'")
        assertEquals(tomlStringLiteral("it's"), "\"it's\"")
        assertEquals(tomlStringLiteral("a\"b\\c'"), "\"a\\\"b\\\\c'\"")
    }

    func testEditsTheUsersStyleOfConfigAndParsesBack() throws {
        let toml = try String(contentsOf: projectRoot.appending(component: "docs/config-examples/default-config.toml"), encoding: .utf8)
        var editor = TomlTextEditor(toml)
        try editor.set(["accordion-padding"], literal: "42")
        try editor.set(["gaps", "outer", "left"], literal: "[{ monitor.\"built-in\" = 8 }, 1]")
        try editor.set(["default-root-container-layout"], literal: "'centered-master'")
        let result = MainActor.assumeIsolated { parseConfig(editor.text) }
        assertEquals(result.errors, [])
        assertEquals(result.config.accordionPadding, 42)
        assertEquals(result.config.defaultRootContainerLayout, .centeredMaster)
        assertEquals(editor.text.split(separator: "\n").count, toml.split(separator: "\n").count)
    }
}
