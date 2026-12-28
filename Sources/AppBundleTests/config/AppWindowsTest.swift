@testable import AppBundle
import Common
import XCTest

@MainActor
final class AppWindowsTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testFilterSkipsPopupAndUnboundWindows() {
        let app = TestApp.withBundleId("com.example.a")
        let tiled = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: app)
        let popup = TestWindow.new(id: 2, parent: macosPopupWindowsContainer, app: app)
        defer { popup.unbindFromParent() }
        let unbound = TestWindow.new(id: 3, parent: Workspace.get(byName: "1").rootTilingContainer, app: app)
        unbound.unbindFromParent()
        assertEquals(openWindows(of: "com.example.a", in: [tiled, popup, unbound]).map(\.windowId), [1])
        assertEquals(openWindowCounts([tiled, popup, unbound]), ["com.example.a": 1])
    }

    func testMinimizedWindowsCountForRunningAppsButNotForApply() {
        let minimized = TestWindow.new(id: 1, parent: macosMinimizedWindowsContainer, app: TestApp.withBundleId("com.example.a"))
        defer { minimized.unbindFromParent() }
        assertEquals(ruleManagedBundleIds([minimized]), ["com.example.a"])
        assertEquals(openWindowCounts([minimized]), [:])
        assertEquals(openWindows(of: "com.example.a", in: [minimized]).count, 0)
    }

    func testCountsByBundleId() {
        let workspace = Workspace.get(byName: "1")
        let alpha = TestApp.withBundleId("com.example.a")
        let windows = [
            TestWindow.new(id: 1, parent: workspace.rootTilingContainer, app: alpha),
            TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer, app: alpha),
            TestWindow.new(id: 3, parent: workspace.rootTilingContainer, app: TestApp.withBundleId("com.example.b")),
        ]
        assertEquals(openWindowCounts(windows), ["com.example.a": 2, "com.example.b": 1])
        assertEquals(openWindows(of: "com.example.b", in: windows).map(\.windowId), [3])
    }

    func testRunsTheRulesOfEachWindow() async {
        config.onWindowDetected = parseConfig("[[on-window-detected]]\nif.app-id = 'com.example.a'\nrun = 'layout floating'\n").config.onWindowDetected
        let workspace = Workspace.get(byName: "1")
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, app: TestApp.withBundleId("com.example.a"))
        let run = await runWindowRules(on: [window])
        assertEquals(run.windowCount, 1)
        assertEquals(run.errors, [])
        assertTrue(window.isFloating)
    }

    func testWindowWithoutMatchingRule() async {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: "1").rootTilingContainer, app: TestApp.withBundleId("com.example.norule"))
        let run = await runWindowRules(on: [window])
        assertEquals(run.windowCount, 1)
        assertEquals(run.errors, [])
    }
}
