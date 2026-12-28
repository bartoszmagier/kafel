@testable import AppBundle
import Common
import XCTest

@MainActor
final class ApplyRulesTest: XCTestCase {
    private var file: URL!
    private var model: SettingsModel!
    private let alpha = TestApp.withBundleId("com.example.a")
    private let beta = TestApp.withBundleId("com.example.b")

    override func setUp() async throws {
        setUpWorkspacesForTests()
        file = FileManager.default.temporaryDirectory.appending(path: "kafel-apply-test-\(UUID().uuidString).toml")
        model = SettingsModel()
        model.configFileOverride = file
        model.reloadAfterSaving = nil
        model.appName = { $0 == "com.example.a" ? "Alpha" : nil }
        model.allWindows = { Workspace.all.flatMap(\.allLeafWindowsRecursive) }
        model.isKafelEnabled = { true }
        model.runCommandSession = { body in .ran(await body()) }
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: file)
    }

    private func useRules(_ toml: String) throws {
        try toml.write(to: file, atomically: true, encoding: .utf8)
        let parsed = parseConfig(toml)
        assertEquals(parsed.errors.map { $0.description(.error) }, [])
        config.onWindowDetected = parsed.config.onWindowDetected
        model.refresh()
    }

    private var group: AppRuleGroup { model.windowRules.group(forAppId: "com.example.a")! }

    private let moveToThree = "[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 3'\n"

    func testRunsRulesOnceOnEachWindowOfTheAppOnly() async throws {
        let first = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        let second = TestWindow.new(id: 2, parent: Workspace.get(byName: "2").rootTilingContainer, app: alpha)
        let other = TestWindow.new(id: 3, parent: Workspace.get(byName: "1").rootTilingContainer, app: beta)
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = ['move-node-to-workspace 3', 'layout floating tiling']\n")

        await model.applyRules(to: group)

        assertEquals(first.nodeWorkspace?.name, "3")
        assertEquals(second.nodeWorkspace?.name, "3")
        assertTrue(first.isFloating) // a second run would have toggled it back to tiling
        assertTrue(second.isFloating)
        assertEquals(other.nodeWorkspace?.name, "1")
        assertFalse(other.isFloating)
        assertEquals(model.applyStatus, ["com.example.a": "Applied to 2 open windows."])
        assertNil(model.errorMessage)
    }

    func testWaitsForThePendingReloadAndUsesTheNewRule() async throws {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        let reload = ControlledReload()
        model.reloadAfterSaving = { [file] in
            await reload.wait()
            config.onWindowDetected = parseConfig((try? String(contentsOf: file!, encoding: .utf8)) ?? "").config.onWindowDetected
            return .applied
        }

        model.setAppRule(group, to: .workspace("4"))
        let apply = Task { await model.applyRules(to: group) }
        while !reload.isWaiting { await Task.yield() }
        for _ in 0 ..< 10 { await Task.yield() }
        assertEquals(window.nodeWorkspace?.name, "1")
        assertNil(model.applyStatus["com.example.a"])

        reload.resume()
        await apply.value
        assertEquals(window.nodeWorkspace?.name, "4")
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
    }

    func testRefusedReloadRunsNothingAndShowsError() async throws {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        model.isKafelEnabled = { false }
        model.reloadAfterSaving = { .refused(.kafelDisabled) }
        model.setAppRule(group, to: .workspace("4"))
        config.onWindowDetected = parseConfig(try String(contentsOf: file, encoding: .utf8)).config.onWindowDetected

        await model.applyRules(to: group)

        assertEquals(window.nodeWorkspace?.name, "1")
        assertEquals(model.errorMessage, "Couldn't apply your rules to Alpha's open windows: \(aeroSpaceAppName) is disabled")
        assertEquals(model.applyStatus, [:])
    }

    func testReloadRefusedWhileDisabledIsRetriedOnceKafelIsEnabled() async throws {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        var isEnabled = false
        var reloads = 0
        model.isKafelEnabled = { isEnabled }
        model.reloadAfterSaving = { [file] in
            reloads += 1
            guard isEnabled else { return .refused(.kafelDisabled) }
            config.onWindowDetected = parseConfig((try? String(contentsOf: file!, encoding: .utf8)) ?? "").config.onWindowDetected
            return .applied
        }
        model.setAppRule(group, to: .workspace("4"))
        while reloads == 0 { await Task.yield() }
        isEnabled = true

        await model.applyRules(to: group)

        assertEquals(reloads, 2)
        assertEquals(window.nodeWorkspace?.name, "4")
        assertNil(model.errorMessage)
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
    }

    func testRepeatedApplyClearsTheStatusInBetween() async throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        await model.applyRules(to: group)
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
        var statusDuringSecondRun: String?? = .none
        model.runCommandSession = { [model] body in
            statusDuringSecondRun = .some(model?.applyStatus["com.example.a"])
            return .ran(await body())
        }
        await model.applyRules(to: group)
        assertEquals(statusDuringSecondRun, .some(nil))
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
    }

    func testKafelDisabledRunsNothing() async throws {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        model.runCommandSession = { _ in .refused("\(aeroSpaceAppName) is disabled") }

        await model.applyRules(to: group)

        assertEquals(window.nodeWorkspace?.name, "1")
        assertEquals(model.errorMessage, "Couldn't apply your rules to Alpha's open windows: \(aeroSpaceAppName) is disabled")
        assertEquals(model.applyStatus, [:])
    }

    func testStatusForOneWindow() async throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        await model.applyRules(to: group)
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
    }

    func testNoWindowsLeftWhenItRuns() async throws {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        assertTrue(model.applyAvailability(for: group).isEnabled)
        window.unbindFromParent()

        await model.applyRules(to: group)

        assertEquals(model.applyStatus["com.example.a"], "No open windows to apply to.")
        assertNil(model.errorMessage)
        assertFalse(model.applyAvailability(for: group).isEnabled)
    }

    func testStatusIsClearedByTheNextWrite() async throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        await model.applyRules(to: group)
        assertEquals(model.applyStatus.count, 1)
        model.refresh()
        assertEquals(model.applyStatus.count, 1)
        model.setAppRule(group, to: .floating)
        assertEquals(model.applyStatus, [:])
    }

    func testApplyDisabledWithoutOpenWindows() throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: beta)
        try useRules(moveToThree)
        assertEquals(model.applyAvailability(for: group).isEnabled, false)
        assertEquals(model.applyAvailability(for: group).help, "Alpha has no open windows")
    }

    func testApplyDisabledWhenAllWindowsAreMinimized() throws {
        let minimized = TestWindow.new(id: 1, parent: macosMinimizedWindowsContainer, app: alpha)
        defer { minimized.unbindFromParent() }
        model.allWindows = { Workspace.all.flatMap(\.allLeafWindowsRecursive) + [minimized] }
        try useRules(moveToThree + "\n[[on-window-detected]]\nif.app-id = 'com.example.b'\nrun = 'layout floating'\n")
        assertEquals(model.applyAvailability(for: group).isEnabled, false)
        assertEquals(model.applyAvailability(for: group).help, "Alpha's windows are all minimized")
        let other = model.windowRules.group(forAppId: "com.example.b")!
        assertEquals(model.applyAvailability(for: other).isEnabled, false)
        assertEquals(model.applyAvailability(for: other).help, "com.example.b has no open windows")
    }

    func testApplyDisabledWhenKafelIsDisabled() throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        model.isKafelEnabled = { false }
        try useRules(moveToThree)
        assertEquals(model.applyAvailability(for: group).isEnabled, false)
        assertEquals(model.applyAvailability(for: group).help, "\(aeroSpaceAppName) is disabled")
    }

    func testApplyEnabledHelpText() throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        assertEquals(model.applyAvailability(for: group).isEnabled, true)
        assertEquals(
            model.applyAvailability(for: group).help,
            "Run your rules on Alpha's open windows now, as if they had just opened. If a window lands on a workspace that has a preset, the preset rearranges every window there.",
        )
    }

    func testNoopMoveIsNotAnError() async throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "3").rootTilingContainer, app: alpha)
        try useRules(moveToThree)
        await model.applyRules(to: group)
        assertNil(model.errorMessage)
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
    }

    func testAppWithoutRulesIsNotAnError() async throws {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: beta)
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.b'\nif.window-title-regex-substring = 'never'\nrun = 'layout floating'\n")
        await model.applyRules(to: model.windowRules.group(forAppId: "com.example.b")!)
        assertFalse(window.isFloating)
        assertNil(model.errorMessage)
        assertEquals(model.applyStatus["com.example.b"], "Applied to 1 open window.")
    }

    func testFailedRunGoesToErrorSection() async throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: alpha)
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-monitor 9'\n")
        await model.applyRules(to: group)
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
        assertEquals(model.errorMessage, "Couldn't apply your rules to Alpha's open windows: None of the monitors match the pattern(s)")
    }
}

@MainActor
private final class ControlledReload {
    private var continuation: CheckedContinuation<Void, Never>? = nil
    var isWaiting: Bool { continuation != nil }

    func wait() async {
        await withCheckedContinuation { continuation = $0 }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
