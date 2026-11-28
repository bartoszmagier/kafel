@testable import AppBundle
import Common
import XCTest

@MainActor
final class TileCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    private func root(_ layout: Layout, windows: UInt32...) -> TilingContainer {
        Workspace.get(byName: name).rootTilingContainer.apply {
            $0.layout = layout
            for id in windows { TestWindow.new(id: id, parent: $0) }
        }
    }

    private func focus(_ id: UInt32) { assertEquals(Window.get(byId: id)?.focusWindow(), true) }

    func testTiles() async throws {
        let root = root(.tiles, windows: 1, 2, 3)
        focus(3)
        try await runCmd("tile left")
        assertEquals(root.layoutDescription, .h_tiles([.window(3), .window(1), .window(2)]))
        try await runCmd("tile right")
        assertEquals(root.layoutDescription, .h_tiles([.window(1), .window(2), .window(3)]))
    }

    func testMasterStack() async throws {
        let root = root(.masterStack, windows: 1, 2, 3)
        focus(3)
        try await runCmd("tile left") // Becomes the master
        assertEquals(root.layoutDescription, .computed(.masterStack, .h, [.window(3), .window(1), .window(2)]))
        try await runCmd("tile right") // Back into the stack, the next window becomes the master
        assertEquals(root.layoutDescription, .computed(.masterStack, .h, [.window(1), .window(3), .window(2)]))
    }

    func testCenteredMasterColumns() async throws {
        let root = root(.centeredMaster, windows: 1, 2, 3, 4)
        focus(4)
        try await runCmd("tile left") // Index 2 is the top of the left column
        assertEquals(root.layoutDescription, .computed(.centeredMaster, .h, [.window(1), .window(2), .window(4), .window(3)]))
        try await runCmd("tile center")
        assertEquals(root.layoutDescription, .computed(.centeredMaster, .h, [.window(4), .window(1), .window(2), .window(3)]))
        try await runCmd("tile right")
        assertEquals(root.layoutDescription, .computed(.centeredMaster, .h, [.window(1), .window(4), .window(2), .window(3)]))
    }

    func testCenterSwitchesToCenteredMaster() async throws {
        let root = root(.tiles, windows: 1, 2, 3)
        focus(3)
        try await runCmd("tile center")
        assertEquals(root.layoutDescription, .computed(.centeredMaster, .h, [.window(3), .window(1), .window(2)]))
    }

    func testFloatingWindowBecomesTiled() async throws {
        let root = root(.tiles, windows: 1, 2)
        let floating = TestWindow.new(id: 3, parent: Workspace.get(byName: name).floatingWindowsContainer)
        floating.placement = .named(.rightThird)
        floating.isSticky = true
        focus(3)
        try await runCmd("tile left")
        assertEquals(root.layoutDescription, .h_tiles([.window(3), .window(1), .window(2)]))
        assertNil(floating.placement)
        assertFalse(floating.isSticky)
    }

    func testWindowInNestedContainerMovesToTheTopLevel() async throws {
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        focus(3)
        try await runCmd("tile left")
        assertEquals(root.layoutDescription, .h_tiles([.window(3), .window(1), .v_tiles([.window(2)])]))
    }

    func testParse() {
        assertNil(parseCommand("tile center").errorOrNil)
        assertTrue(parseCommand("tile middle").errorOrNil?.contains("Possible values") == true)
        assertNotNil(parseCommand("tile").errorOrNil)
    }
}

@MainActor
private func runCmd(_ command: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    assertEquals(result.stderr, [], file: file, line: line)
    assertEquals(result.exitCode.rawValue, 0, file: file, line: line)
}
