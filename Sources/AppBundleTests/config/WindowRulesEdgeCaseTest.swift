@testable import AppBundle
import Common
import XCTest

/// Edge cases of the Apps pane's writes: file shapes, symlinks and stale or odd rules
@MainActor
final class WindowRulesEdgeCaseTest: XCTestCase {
    private var directory: URL!
    private var file: URL!
    private var model: SettingsModel!

    override func setUp() async throws {
        setUpWorkspacesForTests()
        directory = FileManager.default.temporaryDirectory.appending(path: "kafel-rules-edge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appending(path: "kafel.toml")
        model = SettingsModel()
        model.reloadsConfigAfterSaving = false
        model.configFileOverride = file
        model.appName = { _ in nil }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ toml: String) throws {
        try toml.write(to: file, atomically: true, encoding: .utf8)
        model.refresh()
    }

    private func read() throws -> String { try String(contentsOf: file, encoding: .utf8) }

    private func group(_ appId: String) -> AppRuleGroup { model.windowRules.group(forAppId: appId)! }

    func testWriteThroughASymlinkChangesTheTargetAndKeepsTheLink() throws {
        let target = directory.appending(path: "dotfiles-kafel.toml")
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace U'\n"
        try toml.write(to: target, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        model.refresh()

        model.setAppRule(group("com.example.a"), to: .workspace("T"))
        model.addAppRule(appId: "com.example.b", action: .floating)
        model.set(["accordion-padding"], literal: "40")

        assertNil(model.errorMessage)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        assertEquals(attributes[.type] as? FileAttributeType, .typeSymbolicLink)
        assertEquals(try FileManager.default.destinationOfSymbolicLink(atPath: file.path), target.path)
        assertEquals(try String(contentsOf: target, encoding: .utf8), """
            accordion-padding = 40

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace T'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'layout floating'

            """)
    }

    func testCrLfFileKeepsCrLfThroughEveryRuleEdit() throws {
        let toml = "# Rules\r\n[[on-window-detected]]\r\nif.app-id = 'com.example.a'\r\nrun = \"move-node-to-workspace U\"\r\n\r\n# B\r\n[[on-window-detected]]\r\nif.app-id = 'com.example.b'\r\nrun = 'layout floating'\r\n"
        try write(toml)
        model.setAppRule(group("com.example.a"), to: .floating)
        model.deleteAppRule(group("com.example.b"))
        model.addAppRule(appId: "com.example.c", action: .workspace("C"))
        assertNil(model.errorMessage)
        assertEquals(try read(), "# Rules\r\n[[on-window-detected]]\r\nif.app-id = 'com.example.a'\r\nrun = \"layout floating\"\r\n\r\n[[on-window-detected]]\r\nif.app-id = 'com.example.c'\r\nrun = 'move-node-to-workspace C'\r\n")
    }

    func testNoFinalNewline() throws {
        try write("a = 1\n\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'")
        model.setAppRule(group("com.example.a"), to: .workspace("B"))
        assertEquals(try read(), "a = 1\n\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace B'")
        model.addAppRule(appId: "com.example.b", action: .floating)
        assertEquals(try read(), "a = 1\n\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace B'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating'\n")
        try write("a = 1\n\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'")
        model.deleteAppRule(group("com.example.a"))
        assertEquals(try read(), "a = 1\n")
        assertNil(model.errorMessage)
    }

    func testEmptyFile() throws {
        try write("")
        assertEquals(model.windowRules.state, .ok)
        assertTrue(model.windowRules.apps.isEmpty)
        assertTrue(model.addAppRule(appId: "com.example.a", action: .workspace("1")))
        assertEquals(try read(), "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 1'\n")
        model.deleteAppRule(group("com.example.a"))
        assertEquals(try read(), "")
        assertNil(model.errorMessage)
    }

    func testMissingOverrideFileIsNotCreatedAndShowsAnError() {
        model.refresh()
        assertEquals(model.windowRules.state, .noFile)
        assertFalse(model.addAppRule(appId: "com.example.a", action: .floating))
        assertFalse(FileManager.default.fileExists(atPath: file.path))
        assertTrue(model.errorMessage?.hasPrefix("Can't write ") == true)
    }

    func testInlineListIsNeverWritten() throws {
        let toml = "on-window-detected = [\n  { if.app-id = 'com.example.a', if.workspace = 'B', run = 'layout floating' },\n  { if.app-id = 'com.example.b', run = 'layout floating' },\n]\n"
        try write(toml)
        model.setAppRule(group("com.example.a"), to: .floating)
        model.setAppRule(group("com.example.b"), to: .workspace("T"))
        model.deleteAppRule(group("com.example.b"))
        assertFalse(model.addAppRule(appId: "com.example.c", action: .floating))
        assertEquals(try read(), toml)
    }

    func testHeaderTextInsideMultilineStringsIsNotABlock() throws {
        let toml = #"""
        [mode.main.binding]
        alt-x = """exec-and-forget echo '
        [[on-window-detected]]
        run = "layout floating"'"""

        [[on-window-detected]]
        if = '''true &&
        [[on-window-detected]]'''
        run = 'layout floating'

        [[on-window-detected]]
        if.app-id = 'com.example.a'
        run = """move-node-to-workspace U"""

        [[on-window-detected]]
        if.app-id = 'com.example.b'
        run = 'move-node-to-workspace U'
        """#
        try write(toml)
        assertEquals(model.windowRules.state, .ok)
        assertEquals(model.windowRules.apps.map(\.appId), ["com.example.a", "com.example.b"])
        assertEquals(model.windowRules.others.count, 1)
        assertNotNil(model.windowRules.others[0].entry.error)
        model.setAppRule(group("com.example.b"), to: .workspace("T"))
        model.setAppRule(group("com.example.a"), to: .floating)
        assertNil(model.errorMessage)
        assertEquals(try read(), toml
            .replacingOccurrences(of: "run = 'move-node-to-workspace U'", with: "run = 'move-node-to-workspace T'")
            .replacingOccurrences(of: #"run = """move-node-to-workspace U""""#, with: #"run = """layout floating""""#))
    }

    func testTrailingCommentsOnHeaderAndRunAndOneElementArrayWithTrailingComma() throws {
        let toml = "[[on-window-detected]] # Alpha\nif.app-id = 'com.example.a' # id\nrun = [ \"move-node-to-workspace U\", ] # where\n"
        try write(toml)
        assertEquals(group("com.example.a").action, .workspace("U"))
        model.setAppRule(group("com.example.a"), to: .floating)
        assertEquals(try read(), "[[on-window-detected]] # Alpha\nif.app-id = 'com.example.a' # id\nrun = [ \"layout floating\", ] # where\n")
        assertNil(model.errorMessage)
    }

    func testNonAsciiWorkspaceNamesAndText() throws {
        let toml = "# Zoë's rules — ünïcödé 🎵\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace Ü'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating' # 日本\n"
        try write(toml)
        assertEquals(group("com.example.a").action, .workspace("Ü"))
        assertTrue(model.windowRules.workspaceNames.contains("Ü"))
        model.setAppRule(group("com.example.b"), to: .workspace("🎵"))
        model.setAppRule(group("com.example.a"), to: .workspace("日本"))
        assertNil(model.errorMessage)
        assertEquals(try read(), "# Zoë's rules — ünïcödé 🎵\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 日本'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'move-node-to-workspace 🎵' # 日本\n")
    }

    func testNonAsciiAppNameMatchesAnEarlierNameRule() {
        let toml = "[[on-window-detected]]\nif.app-name-regex-substring = 'zoë'\nrun = 'layout floating'\n"
        let result = parseConfig(toml)
        let rules = WindowRules.read(text: toml, config: result.config, errors: result.errors, appName: { _ in nil })
        assertEquals(rules.earlierRuleWarning(forNewApp: "ZOË Notes"), "The rule “Apps whose name matches “zoë”” on line 1 comes first and handles these windows, so this rule doesn't apply.")
    }

    func testDeleteOfOneOfTwoIdenticalBlocksDeletesTheMainOne() throws {
        let block = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'\n"
        try write("# first\n" + block + "\n" + block)
        assertEquals(group("com.example.a").exceptions.map(\.title), ["All windows"])
        assertNotNil(group("com.example.a").exceptions[0].warning)
        model.deleteAppRule(group("com.example.a"))
        assertEquals(try read(), block)
        assertEquals(group("com.example.a").main?.line, 1)
        assertTrue(group("com.example.a").exceptions.isEmpty)
        assertNil(model.errorMessage)
    }

    func testAnInvalidEarlierRuleOfTheSameAppIsSkipped() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace'\n\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace U'\n"
        try write(toml)
        assertEquals(group("com.example.a").main?.index, 1)
        assertEquals(model.windowRules.others.map(\.entry.index), [0])
        model.setAppRule(group("com.example.a"), to: .workspace("T"))
        assertEquals(try read(), toml.replacingOccurrences(of: "workspace U", with: "workspace T"))
        model.deleteAppRule(group("com.example.a"))
        assertEquals(try read(), "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace'\n")
        assertNil(model.errorMessage)
    }

    func testRuleInsertedAboveMeanwhileMakesTheEditStale() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating'\n"
        try write(toml)
        let shown = group("com.example.b")
        let changed = "[[on-window-detected]]\nif.app-id = 'com.example.x'\nrun = 'layout floating'\n\n" + toml
        try changed.write(to: file, atomically: true, encoding: .utf8)
        model.deleteAppRule(shown)
        model.setAppRule(shown, to: .workspace("T"))
        assertEquals(try read(), changed)
        assertTrue(model.errorMessage?.contains("changed in your config file") == true)
    }

    func testSubTableBlockIsEditedAndDeletedWhole() throws {
        let toml = "[[on-window-detected]]\nrun = 'move-node-to-workspace U'\n[on-window-detected.if]\napp-id = 'com.example.a'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating'\n"
        try write(toml)
        model.setAppRule(group("com.example.a"), to: .floating)
        assertEquals(try read(), toml.replacingOccurrences(of: "'move-node-to-workspace U'", with: "'layout floating'"))
        model.deleteAppRule(group("com.example.a"))
        assertEquals(try read(), "[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating'\n")
        assertNil(model.errorMessage)
    }

    func testExplicitCheckFurtherFalseIsStillTheMainRule() throws {
        try write("[[on-window-detected]]\nif.app-id = 'com.example.a'\ncheck-further-callbacks = false\nrun = 'layout floating'\n")
        assertEquals(group("com.example.a").action, .floating)
        assertTrue(group("com.example.a").exceptions.isEmpty)
    }

    func testGeneralAndGapsWritesStillWorkWithBrokenRulesAndCrLf() throws {
        let toml = "accordion-padding = 30\r\n\r\n[gaps]\r\ninner.horizontal = 8\r\n\r\n[[on-window-detected]]\r\nif.app-id = 'com.example.a'\r\nif.unknown = 1\r\nrun = 'layout floating'\r\n"
        try write(toml)
        model.set(["accordion-padding"], literal: "50")
        model.set([SettingEdit(path: GapField.innerHorizontal.path) { GapField.innerHorizontal.value(in: $0.gaps).withValue(10, forMonitor: "main").tomlLiteral }])
        assertNil(model.errorMessage)
        assertEquals(try read(), toml
            .replacingOccurrences(of: "accordion-padding = 30", with: "accordion-padding = 50")
            .replacingOccurrences(of: "inner.horizontal = 8", with: "inner.horizontal = [{ monitor.\"main\" = 10 }, 8]"))
    }

    /// Bug: rule targets go into the pop-up's workspace list without validation, so it offers names
    /// such as `next` (a valid relative target) or `"my ws"` (from a broken rule) that it then silently refuses to write
    func testPopUpOffersOnlyWorkspaceNamesItCanWrite() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace next'\n\n[[on-window-detected]]\nif.app-id = 'com.example.c'\nrun = 'move-node-to-workspace \"my ws\"'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating'\n"
        try write(toml)
        assertNil(group("com.example.a").action)
        for name in model.windowRules.workspaceNames {
            assertEquals(checkWorkspaceName(name), .valid(name), additionalMsg: "the pop-up offers a name it can't write")
        }
        model.setAppRule(group("com.example.b"), to: .workspace("next"))
        assertEquals(try read(), toml)
    }
}
