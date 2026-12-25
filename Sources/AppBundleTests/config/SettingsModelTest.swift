@testable import AppBundle
import Common
import XCTest

@MainActor
final class SettingsModelTest: XCTestCase {
    private var file: URL!
    private var model: SettingsModel!

    override func setUp() async throws {
        setUpWorkspacesForTests()
        file = FileManager.default.temporaryDirectory.appending(path: "kafel-settings-test-\(UUID().uuidString).toml")
        model = SettingsModel()
        model.reloadsConfigAfterSaving = false
        model.configFileOverride = file
        model.appName = { $0 == "com.example.a" ? "Alpha" : nil }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file)
    }

    private func write(_ toml: String) throws {
        try toml.write(to: file, atomically: true, encoding: .utf8)
        model.refresh()
    }

    private func read() throws -> String { try String(contentsOf: file, encoding: .utf8) }

    func testWritesChangeAndKeepsTheRestOfTheFile() throws {
        try write("# my comment\naccordion-padding = 30 # padding\n\n[gaps]\ninner.horizontal = 8\n")
        model.set(["accordion-padding"], literal: "50")
        assertEquals(try read(), "# my comment\naccordion-padding = 50 # padding\n\n[gaps]\ninner.horizontal = 8\n")
        assertEquals(model.fileConfig.accordionPadding, 50)
        assertNil(model.errorMessage)
    }

    func testRefusesToRewriteAKeyWithAnUnreadableValue() throws {
        let toml = "[gaps]\nouter.left = [{ monitor.main = 8 }, { monitor.\"(\" = 3 }, 4]\n"
        try write(toml)
        model.set([SettingEdit(path: GapField.outerLeft.path) { GapField.outerLeft.value(in: $0.gaps).withDefault(5).tomlLiteral }])
        assertEquals(try read(), toml)
        assertTrue(model.errorMessage?.contains("Fix this in the config file first") == true)
    }

    func testOtherKeysCanBeEditedWhileOneIsBroken() throws {
        try write("accordion-padding = 30\n[gaps]\nouter.left = [{ monitor.\"(\" = 3 }, 4]\n")
        model.set(["accordion-padding"], literal: "40")
        assertTrue(try read().contains("accordion-padding = 40"))
    }

    func testEditUsesTheFileAsItIsNowNotAsItWasWhenTheWindowOpened() throws {
        try write("[gaps]\ninner.horizontal = [{ monitor.main = 8 }, 4]\n")
        // Edited in an editor while the settings window shows the old value
        try "[gaps]\ninner.horizontal = [{ monitor.main = 8 }, { monitor.secondary = 6 }, 4]\n".write(to: file, atomically: true, encoding: .utf8)
        model.set([SettingEdit(path: GapField.innerHorizontal.path) { GapField.innerHorizontal.value(in: $0.gaps).withValue(10, forMonitor: "main").tomlLiteral }])
        assertEquals(try read(), "[gaps]\ninner.horizontal = [{ monitor.\"main\" = 10 }, { monitor.\"secondary\" = 6 }, 4]\n")
    }

    func testRejectedEditLeavesFileAndShowsError() throws {
        try write("default-root-container-layout = 'tiles'\n")
        model.set(["default-root-container-layout"], literal: "'spiral'")
        assertEquals(try read(), "default-root-container-layout = 'tiles'\n")
        assertTrue(model.errorMessage?.contains("makes the config invalid") == true)
    }

    func testNoOpEditLeavesLineUntouched() throws {
        let toml = "[gaps]\ninner.horizontal = [\n  { monitor.\"built-in\" = 8 },\n  1,\n]\n"
        try write(toml)
        model.set([SettingEdit(path: GapField.innerHorizontal.path) { _ in nil }])
        assertEquals(try read(), toml)
    }

    private func group(_ appId: String) -> AppRuleGroup { model.windowRules.group(forAppId: appId)! }

    /// The one stretch where the texts differ, as it reads in each of them
    private func difference(_ old: String, _ new: String) -> (old: String, new: String) {
        let old = Array(old), new = Array(new)
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let suffix = zip(old[prefix...].reversed(), new[prefix...].reversed()).prefix { $0 == $1 }.count
        return (String(old[prefix ..< old.count - suffix]), String(new[prefix ..< new.count - suffix]))
    }

    func testWorkspaceChangeRewritesOnlyTheRunValueInItsQuotes() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = \"move-node-to-workspace U\"\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = ['move-node-to-workspace U'] # one\n"
        try write(toml)
        model.setAppRule(group("com.example.a"), to: .workspace("T"))
        assertEquals(difference(toml, try read()).new, "T")
        assertTrue(try read().contains("run = \"move-node-to-workspace T\"\n"))
        model.setAppRule(group("com.example.b"), to: .workspace("T"))
        assertTrue(try read().hasSuffix("run = ['move-node-to-workspace T'] # one\n"))
        assertEquals(group("com.example.b").action, .workspace("T"))
        assertNil(model.errorMessage)
    }

    func testFloatingChangesOnlyTheRunValue() throws {
        let toml = "# Editor\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = \"move-node-to-workspace U\"\n"
        try write(toml)
        model.setAppRule(group("com.example.a"), to: .floating)
        assertEquals(try read(), "# Editor\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = \"layout floating\"\n")
    }

    func testPickingARuleForAnAppWithOnlyExceptionsAppendsAtTheEnd() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nif.window-title-regex-substring = 'Picture'\nrun = 'move-node-to-workspace B'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating'\n"
        try write(toml)
        assertNil(group("com.example.a").main)
        model.setAppRule(group("com.example.a"), to: .floating)
        assertEquals(try read(), toml + "\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'\n")
        assertEquals(group("com.example.a").action, .floating)
        assertEquals(group("com.example.a").exceptions.count, 1)
    }

    func testDeleteRemovesTheBlockWithItsCommentsAndKeepsExceptions() throws {
        try write("""
            a = 1

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.workspace = 'B'
            run = 'layout floating'

            # Alpha goes to U
            # (for now)
            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace U'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'layout floating'

            """)
        model.deleteAppRule(group("com.example.a"))
        assertEquals(try read(), """
            a = 1

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.workspace = 'B'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'layout floating'

            """)
        assertNil(group("com.example.a").main)
        assertEquals(group("com.example.a").exceptions.count, 1)
        assertNil(model.errorMessage)
    }

    func testDeleteIsNotRefusedWhenItShiftsTheIndicesOfLaterErrors() throws {
        try write("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'\n\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nif.unknown = 1\nrun = 'layout floating'\n")
        model.deleteAppRule(group("com.example.a"))
        assertNil(model.errorMessage)
        assertEquals(try read(), "[[on-window-detected]]\nif.app-id = 'com.example.b'\nif.unknown = 1\nrun = 'layout floating'\n")
    }

    func testAddAppendsABlockAfterOneBlankLine() throws {
        let toml = "start-at-login = true\n"
        try write(toml)
        assertTrue(model.addAppRule(appId: " com.example.new ", action: .workspace("B")))
        assertEquals(try read(), toml + "\n[[on-window-detected]]\nif.app-id = 'com.example.new'\nrun = 'move-node-to-workspace B'\n")
        assertEquals(parseConfig(try read()).errors.map { $0.description(.error) }, [])
        assertEquals(model.windowRules.apps.map(\.appId), ["com.example.new"])
    }

    func testEditLandsOnItsBlockWhenAnEarlierRuleIsInvalid() throws {
        try write("""
            [[on-window-detected]]
            if.app-id = 'com.example.broken'
            run = 'move-node-to-workspace'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace U'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'move-node-to-workspace U'
            """)
        model.setAppRule(group("com.example.a"), to: .workspace("T"))
        assertEquals(try read(), """
            [[on-window-detected]]
            if.app-id = 'com.example.broken'
            run = 'move-node-to-workspace'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace T'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'move-node-to-workspace U'
            """)
    }

    func testEditOfARuleChangedOutsideTheWindowIsRefused() throws {
        try write("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace U'\n")
        let shown = group("com.example.a")
        let changed = "[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'move-node-to-workspace U'\n"
        try changed.write(to: file, atomically: true, encoding: .utf8)
        model.setAppRule(shown, to: .floating)
        assertEquals(try read(), changed)
        assertEquals(model.errorMessage, "The rule for Alpha changed in your config file since this window showed it, so nothing was saved. Check it and try again.")
        model.deleteAppRule(shown)
        assertEquals(try read(), changed)
    }

    func testAddIsRefusedWhenTheAppGotARuleMeanwhile() throws {
        try write("a = 1\n")
        let changed = "a = 1\n\n[[on-window-detected]]\nif.app-id = 'com.example.a'\nif.workspace = 'B'\nrun = 'layout floating'\n"
        try changed.write(to: file, atomically: true, encoding: .utf8)
        assertFalse(model.addAppRule(appId: "com.example.a", action: .floating))
        assertEquals(try read(), changed)
        assertEquals(model.errorMessage, "The rule for Alpha changed in your config file since this window showed it, so nothing was saved. Check it and try again.")
    }

    func testWriteThatDoesNotReadBackAsIntendedIsRefused() throws {
        let toml = "[gaps]\ninner.horizontal = 8\n"
        try write(toml)
        model.set(["gaps", "inner", "horizontal"], literal: "4\nouter.left = 7")
        assertEquals(try read(), toml)
        assertEquals(model.errorMessage, "The change wasn't saved, because your config file didn't read back as expected. The file is unchanged.")
    }

    func testInvalidInputIsNotWritten() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'\n"
        try write(toml)
        assertFalse(model.addAppRule(appId: "not a bundle id", action: .floating))
        assertEquals(model.errorMessage, "A bundle ID uses letters, numbers, hyphens and dots, like com.apple.Safari.")
        assertFalse(model.addAppRule(appId: "com.example.b", action: .workspace("a b")))
        assertEquals(model.errorMessage, invalidWorkspaceNameMessage)
        assertFalse(model.addAppRule(appId: "com.example.b", action: .workspace("next")))
        assertEquals(model.errorMessage, "“next” is a reserved name. Choose another.")
        model.setAppRule(group("com.example.a"), to: .workspace("next"))
        model.setAppRule(group("com.example.a"), to: .workspace("it's"))
        assertEquals(try read(), toml)
    }

    func testReadOnlyMainRuleIsNeitherChangedNorDeleted() throws {
        let toml = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'place 20%,15%,60%,70%'\n"
        try write(toml)
        model.setAppRule(group("com.example.a"), to: .floating)
        model.deleteAppRule(group("com.example.a"))
        assertEquals(try read(), toml)
    }

    func testGeneralAppSectionIsTitledWithTheProductName() {
        assertEquals(GeneralSetting.Group.app.title, aeroSpaceAppName)
    }
}
