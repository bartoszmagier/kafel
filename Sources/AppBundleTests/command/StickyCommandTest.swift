@testable import AppBundle
import Common
import XCTest

@MainActor
final class StickyCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testToggle() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 300, height: 200))
        assertEquals(window.focusWindow(), true)

        try await runCmd("sticky")
        assertTrue(window.isSticky)
        try await runCmd("sticky")
        assertFalse(window.isSticky)
        try await runCmd("sticky on")
        assertTrue(window.isSticky)

        let noop = await parseCommand("sticky --fail-if-noop on").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertNotEquals(noop.exitCode.rawValue, 0)
        assertNotNil(parseCommand("sticky --fail-if-noop").errorOrNil)
    }

    func testTilingWindowBecomesFloatingAndLayoutTilingTurnsStickyOff() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 300, height: 200))
        assertEquals(window.focusWindow(), true)

        try await runCmd("sticky on")
        assertTrue(window.isFloating)
        assertTrue(window.isSticky)

        try await runCmd("layout tiling")
        assertFalse(window.isSticky)
    }

    func testStickyWindowFollowsTheMonitorsWorkspaceWithoutTakingFocus() async throws {
        let first = Workspace.get(byName: name)
        let camera = TestWindow.new(id: 1, parent: first.floatingWindowsContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 300, height: 200))
        camera.isSticky = true
        let other = Workspace.get(byName: "other")
        let editor = TestWindow.new(id: 2, parent: other.rootTilingContainer)
        let notSticky = TestWindow.new(id: 3, parent: first.floatingWindowsContainer)

        assertTrue(other.focusWorkspace())
        moveStickyWindowsToVisibleWorkspaces()

        assertTrue(camera.parent === other.floatingWindowsContainer)
        assertTrue(notSticky.parent === first.floatingWindowsContainer)
        assertTrue(other.mostRecentWindowRecursive === editor)
    }

    func testRaisedOnlyWhenFocusMovesToAnotherWindow() {
        focusedWindowIdWhenStickyWindowsWereRaised = nil
        let workspace = Workspace.get(byName: name)
        let camera = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        camera.isSticky = true
        let editor = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let browser = TestWindow.new(id: 3, parent: workspace.rootTilingContainer)

        assertEquals(editor.focusWindow(), true)
        raiseStickyWindowsIfFocusMoved()
        assertEquals(camera.raiseCountForTest, 1)

        raiseStickyWindowsIfFocusMoved() // Focus didn't move, e.g. a refresh caused by the raise itself
        assertEquals(camera.raiseCountForTest, 1)

        assertEquals(browser.focusWindow(), true)
        raiseStickyWindowsIfFocusMoved()
        assertEquals(camera.raiseCountForTest, 2)

        assertEquals(camera.focusWindow(), true) // Already in front when it's focused
        raiseStickyWindowsIfFocusMoved()
        assertEquals(camera.raiseCountForTest, 2)
    }

    func testStickyWindowsOnInvisibleWorkspacesAreNotRaised() {
        focusedWindowIdWhenStickyWindowsWereRaised = nil
        let hidden = Workspace.get(byName: "hidden")
        let camera = TestWindow.new(id: 1, parent: hidden.floatingWindowsContainer)
        camera.isSticky = true
        assertEquals(TestWindow.new(id: 2, parent: Workspace.get(byName: name).rootTilingContainer).focusWindow(), true)

        raiseStickyWindowsIfFocusMoved()
        assertEquals(camera.raiseCountForTest, 0)
    }

    func testStickySurvivesRestore() throws {
        let workspace = Workspace.get(byName: name)
        let camera = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        camera.isSticky = true
        let snapshot = try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(SessionSnapshot(floatingFrames: [:])))
        camera.isSticky = false

        assertTrue(restoreSessionSnapshot(snapshot))
        assertTrue(camera.isSticky)
    }
}

@MainActor
private func runCmd(_ command: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    assertEquals(result.stderr, [], file: file, line: line)
    assertEquals(result.exitCode.rawValue, 0, file: file, line: line)
}
