@testable import AppBundle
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
}
