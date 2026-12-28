@testable import AppBundle
import Common
import XCTest

/// Apply to Open Windows beyond the acceptance criteria: exceptions, earlier Other rules, read-only rows,
/// quick successive writes and overlapping clicks
@MainActor
final class ApplyRulesEdgeCaseTest: XCTestCase {
    private var file: URL!
    private var model: SettingsModel!
    private let alpha = TestApp.withBundleId("com.example.a")

    override func setUp() async throws {
        setUpWorkspacesForTests()
        file = FileManager.default.temporaryDirectory.appending(path: "kafel-apply-edge-\(UUID().uuidString).toml")
        model = SettingsModel()
        model.configFileOverride = file
        model.reloadAfterSaving = nil
        model.appName = { _ in nil }
        model.allWindows = { Workspace.all.flatMap(\.allLeafWindowsRecursive) + macosMinimizedWindowsContainer.children.filterIsInstance(of: Window.self) }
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

    private func loadFileIntoConfig() {
        config.onWindowDetected = parseConfig((try? String(contentsOf: file, encoding: .utf8)) ?? "").config.onWindowDetected
    }

    private var group: AppRuleGroup { model.windowRules.group(forAppId: "com.example.a")! }

    @discardableResult
    private func window(_ id: UInt32, on workspace: String) -> TestWindow {
        TestWindow.new(id: id, parent: Workspace.get(byName: workspace).rootTilingContainer, app: alpha)
    }

    func testExceptionBeforeTheMainRuleAppliesToItsWindow() async throws {
        let camera = window(1, on: "1")
        camera.axIdentifierForTest = "_NS:9"
        let playlist = window(2, on: "1")
        try useRules("""
            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.window-ax-identifier = '_NS:9'
            run = ['layout floating', 'move-node-to-workspace 2']

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace 3'
            """)
        await model.applyRules(to: group)
        assertEquals(camera.nodeWorkspace?.name, "2")
        assertTrue(camera.isFloating)
        assertEquals(playlist.nodeWorkspace?.name, "3")
        assertFalse(playlist.isFloating)
        assertEquals(model.applyStatus["com.example.a"], "Applied to 2 open windows.")
        assertNil(model.errorMessage)
    }

    func testEarlierOtherRuleWinsAsForANewWindow() async throws {
        let first = window(1, on: "1")
        try useRules("""
            [[on-window-detected]]
            if.app-name-regex-substring = 'example\\.a'
            run = 'move-node-to-workspace 5'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace 3'
            """)
        await model.applyRules(to: group)
        assertEquals(first.nodeWorkspace?.name, "5")
    }

    func testReadOnlyMainRuleRowStillApplies() async throws {
        let first = window(1, on: "1")
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = ['move-node-to-workspace 4', 'layout floating']\n")
        assertNil(group.action)
        assertTrue(model.applyAvailability(for: group).isEnabled)
        await model.applyRules(to: group)
        assertEquals(first.nodeWorkspace?.name, "4")
        assertTrue(first.isFloating)
    }

    /// A minimized window has no monitor, so `run-callback --window-id` would refuse it: Apply skips it
    func testMinimizedWindowIsNotAnError() async throws {
        let tiled = window(1, on: "1")
        let minimized = TestWindow.new(id: 2, parent: macosMinimizedWindowsContainer, app: alpha)
        let popup = TestWindow.new(id: 3, parent: macosPopupWindowsContainer, app: alpha)
        defer {
            minimized.unbindFromParent()
            popup.unbindFromParent()
        }
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 3'\n")
        await model.applyRules(to: group)
        assertEquals(tiled.nodeWorkspace?.name, "3")
        assertNil(model.errorMessage)
        assertEquals(model.applyStatus["com.example.a"], "Applied to 1 open window.")
    }

    func testTwoQuickWritesThenApplyUsesTheLastRule() async throws {
        let first = window(1, on: "1")
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 3'\n")
        var reloads = 0
        model.reloadAfterSaving = { [weak self] in
            for _ in 0 ..< 5 { await Task.yield() }
            self?.loadFileIntoConfig()
            reloads += 1
            return .applied
        }
        model.setAppRule(group, to: .workspace("4"))
        model.setAppRule(group, to: .workspace("5"))
        await model.applyRules(to: group)
        assertEquals(reloads, 2)
        assertEquals(first.nodeWorkspace?.name, "5")
    }

    func testSecondClickWhileApplyingIsIgnored() async throws {
        window(1, on: "1")
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 3'\n")
        var sessions = 0
        var release: CheckedContinuation<Void, Never>? = nil
        model.runCommandSession = { body in
            sessions += 1
            await withCheckedContinuation { release = $0 }
            return .ran(await body())
        }
        let firstClick = Task { await model.applyRules(to: group) }
        while release == nil { await Task.yield() }
        assertTrue(model.isApplying)
        assertFalse(model.applyAvailability(for: group).isEnabled)
        await model.applyRules(to: group)
        assertEquals(sessions, 1)
        release?.resume()
        await firstClick.value
        assertFalse(model.isApplying)
        assertEquals(sessions, 1)
    }

    func testAReloadThatSucceedsAfterARefusedOneLetsApplyRun() async throws {
        let first = window(1, on: "1")
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 3'\n")
        model.reloadAfterSaving = { .refused(.kafelDisabled) }
        model.setAppRule(group, to: .workspace("4"))
        await model.applyRules(to: group)
        assertEquals(first.nodeWorkspace?.name, "1")
        assertNotNil(model.errorMessage)

        model.reloadAfterSaving = { [weak self] in
            self?.loadFileIntoConfig()
            return .applied
        }
        model.setAppRule(group, to: .workspace("5"))
        await model.applyRules(to: group)
        assertNil(model.errorMessage)
        assertEquals(first.nodeWorkspace?.name, "5")
    }

    func testRefusalWhileDisabledIsRetriedOnlyOnce() async throws {
        let first = window(1, on: "1")
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-workspace 3'\n")
        var enabled = false
        var reloads = 0
        model.isKafelEnabled = { enabled }
        model.reloadAfterSaving = { [weak self] in
            reloads += 1
            guard enabled else { return .refused(.kafelDisabled) }
            self?.loadFileIntoConfig()
            return .applied
        }
        model.setAppRule(group, to: .workspace("4"))
        await model.applyRules(to: group)
        assertEquals(reloads, 1)
        assertEquals(model.errorMessage, "Couldn't apply your rules to com.example.a's open windows: \(aeroSpaceAppName) is disabled")

        enabled = true
        model.errorMessage = nil
        await model.applyRules(to: group)
        await model.applyRules(to: group)
        assertEquals(reloads, 2)
        assertNil(model.errorMessage)
        assertEquals(first.nodeWorkspace?.name, "4")
    }

    func testFailuresOfSeveralWindowsAreListedOnce() async throws {
        window(1, on: "1")
        window(2, on: "2")
        try useRules("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'move-node-to-monitor 9'\n")
        await model.applyRules(to: group)
        assertEquals(model.errorMessage, "Couldn't apply your rules to com.example.a's open windows: None of the monitors match the pattern(s)")
    }
}
