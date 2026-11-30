@testable import AppBundle
import Common
import XCTest

@MainActor
final class FocusAppCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    private let zed = TestApp.withBundleId("dev.zed.Zed")
    private let dia = TestApp.withBundleId("company.thebrowser.dia")

    func testParse() {
        assertEquals(parseCommand("focus-app").errorOrNil, "ERROR: Argument '<app-bundle-id>' is mandatory")
        assertNil(parseCommand("focus-app dev.zed.Zed").errorOrNil)
    }

    func testTargetPrefersTheMostRecentWindow() {
        assertEquals(focusAppTarget(appWindowIds: [1, 2, 3], focusedWindowId: 9, recentWindowIds: [9, 3, 2]), 3)
        assertEquals(focusAppTarget(appWindowIds: [1, 2, 3], focusedWindowId: nil, recentWindowIds: []), 1)
        assertEquals(focusAppTarget(appWindowIds: [], focusedWindowId: 9, recentWindowIds: [9]), nil)
    }

    func testTargetCyclesWhenTheAppIsFocused() {
        assertEquals(focusAppTarget(appWindowIds: [1, 2, 3], focusedWindowId: 2, recentWindowIds: [2, 3]), 3)
        assertEquals(focusAppTarget(appWindowIds: [1, 2, 3], focusedWindowId: 3, recentWindowIds: [3, 2]), 1)
        assertEquals(focusAppTarget(appWindowIds: [1], focusedWindowId: 1, recentWindowIds: [1]), 1)
    }

    func testFocusesAndCyclesThroughTheAppsWindows() async throws {
        let root = focus.workspace.rootTilingContainer
        TestWindow.new(id: 1, parent: root, app: zed)
        TestWindow.new(id: 2, parent: root, app: dia)
        TestWindow.new(id: 3, parent: focus.workspace.floatingWindowsContainer, app: zed)
        assertEquals(Window.get(byId: 2)?.focusWindow(), true)

        try await runCmd("focus-app DEV.ZED.ZED")
        assertEquals(focus.windowOrNil?.windowId, 1)
        try await runCmd("focus-app dev.zed.Zed")
        assertEquals(focus.windowOrNil?.windowId, 3)
        try await runCmd("focus-app dev.zed.Zed")
        assertEquals(focus.windowOrNil?.windowId, 1)
    }

    func testIgnoresOtherWorkspaces() async throws {
        TestWindow.new(id: 1, parent: Workspace.get(byName: "other").rootTilingContainer, app: zed)
        TestWindow.new(id: 2, parent: focus.workspace.rootTilingContainer, app: dia)
        assertEquals(Window.get(byId: 2)?.focusWindow(), true)

        let result = await parseCommand("focus-app dev.zed.Zed").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, 2)
        assertEquals(result.stderr, ["No window of 'dev.zed.Zed' on workspace '\(focus.workspace.name)'"])
        assertEquals(focus.windowOrNil?.windowId, 2)
    }
}

private func runCmd(_ command: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    assertEquals(result.stderr, [], file: file, line: line)
    assertEquals(result.exitCode.rawValue, 0, file: file, line: line)
}
