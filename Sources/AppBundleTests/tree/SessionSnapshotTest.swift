@testable import AppBundle
import Common
import XCTest

@MainActor
final class SessionSnapshotTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    private func roundTripThroughJson(_ snapshot: SessionSnapshot) throws -> SessionSnapshot {
        try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(snapshot))
    }

    /// What a fresh start does: every window lands on the focused workspace, side by side
    private func scrambleLikeStartup(_ windows: [Window]) {
        let workspace = Workspace.get(byName: "startup")
        for window in windows {
            window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
    }

    func testRestoresWorkspacesLayoutsAndFloatingWindows() async throws {
        let code = Workspace.get(byName: "code")
        code.rootTilingContainer.apply {
            $0.layout = .masterStack
            $0.ratio = 0.7
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        let floating = TestWindow.new(id: 4, parent: code.floatingWindowsContainer, rect: Rect(topLeftX: 1280, topLeftY: 0, width: 640, height: 1080))
        floating.placement = .named(.rightThird)
        let mail = Workspace.get(byName: "mail")
        TestWindow.new(id: 5, parent: mail.rootTilingContainer)
        let expectedCode = code.rootTilingContainer.layoutDescription
        assertEquals(Window.get(byId: 2)?.focusWindow(), true)

        let snapshot = try roundTripThroughJson(SessionSnapshot(floatingFrames: [4: Rect(topLeftX: 1280, topLeftY: 0, width: 640, height: 1080)]))
        scrambleLikeStartup((1 ... 5).compactMap { Window.get(byId: $0) })
        floating.placement = nil
        floating.setAxFrame(CGPoint(x: 100, y: 100), CGSize(width: 400, height: 300))
        assertEquals(Window.get(byId: 5)?.focusWindow(), true)

        assertTrue(restoreSessionSnapshot(snapshot))

        assertEquals(code.rootTilingContainer.layoutDescription, expectedCode)
        XCTAssertEqual(code.rootTilingContainer.effectiveRatio, 0.7, accuracy: 0.001)
        assertEquals(mail.rootTilingContainer.layoutDescription, .h_tiles([.window(5)]))
        assertTrue(floating.parent === code.floatingWindowsContainer)
        assertEquals(floating.placement, .named(.rightThird))
        assertEquals(try await floating.getAxRect(.nonCancellable), Rect(topLeftX: 1280, topLeftY: 0, width: 640, height: 1080))
        assertEquals(focus.windowOrNil?.windowId, 2)
    }

    func testWindowsOpenedSinceTheSnapshotStayOnTheirWorkspace() throws {
        let code = Workspace.get(byName: "code")
        TestWindow.new(id: 1, parent: code.rootTilingContainer)
        let snapshot = try roundTripThroughJson(SessionSnapshot(floatingFrames: [:]))

        TestWindow.new(id: 2, parent: code.rootTilingContainer)
        assertTrue(restoreSessionSnapshot(snapshot))

        assertEquals(code.rootTilingContainer.layoutDescription, .h_tiles([.window(1), .window(2)]))
    }

    func testWindowOfAnotherAppDoesNotTakeAnOldWindowsPlace() throws {
        let code = Workspace.get(byName: "code")
        TestWindow.new(id: 1, parent: code.rootTilingContainer)
        let snapshot = try roundTripThroughJson(SessionSnapshot(floatingFrames: [:]))

        // After logging out, id 1 now belongs to a window of a different app
        Window.get(byId: 1)?.unbindFromParent()
        let other = Workspace.get(byName: "other")
        TestWindow.new(id: 1, parent: other.rootTilingContainer, app: TestApp.withBundleId("com.example.other"))

        assertFalse(restoreSessionSnapshot(snapshot))
        assertEquals(other.rootTilingContainer.layoutDescription, .h_tiles([.window(1)]))
    }
}
