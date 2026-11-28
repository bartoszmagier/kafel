@testable import AppBundle
import Common
import XCTest

private let square = Rect(topLeftX: 0, topLeftY: 0, width: 1000, height: 1000)

private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Rect {
    Rect(topLeftX: x, topLeftY: y, width: w, height: h)
}

private func assertRects(_ actual: [Rect], _ expected: [Rect], file: StaticString = #filePath, line: UInt = #line) {
    assertEquals(actual.count, expected.count, file: file, line: line)
    for (a, e) in zip(actual, expected) {
        let matches = abs(a.minX - e.minX) < 0.01 && abs(a.minY - e.minY) < 0.01 && abs(a.width - e.width) < 0.01 && abs(a.height - e.height) < 0.01
        XCTAssertTrue(matches, "\(a) != \(e)", file: file, line: line)
    }
}

@MainActor
final class ComputedLayoutTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testMasterStackRects() {
        assertRects(computedLayoutRects(.masterStack, .h, count: 1, ratio: 0.6, in: square), [square])
        assertRects(
            computedLayoutRects(.masterStack, .h, count: 3, ratio: 0.6, in: square),
            [r(0, 0, 600, 1000), r(600, 0, 400, 500), r(600, 500, 400, 500)],
        )
        assertRects(
            computedLayoutRects(.masterStack, .v, count: 3, ratio: 0.6, in: square),
            [r(0, 0, 1000, 600), r(0, 600, 500, 400), r(500, 600, 500, 400)],
        )
    }

    func testCenteredMasterRects() {
        assertRects(
            computedLayoutRects(.centeredMaster, .h, count: 2, ratio: 0.5, in: square),
            [r(0, 0, 500, 1000), r(500, 0, 500, 1000)],
        )
        assertRects(
            computedLayoutRects(.centeredMaster, .h, count: 3, ratio: 0.5, in: square),
            [r(250, 0, 500, 1000), r(750, 0, 250, 1000), r(0, 0, 250, 1000)],
        )
        assertRects(
            computedLayoutRects(.centeredMaster, .h, count: 4, ratio: 0.5, in: square),
            [r(250, 0, 500, 1000), r(750, 0, 250, 500), r(0, 0, 250, 1000), r(750, 500, 250, 500)],
        )
    }

    func testDwindleRects() {
        assertRects(
            computedLayoutRects(.dwindle, .h, count: 4, ratio: 0.5, in: square),
            [r(0, 0, 500, 1000), r(500, 0, 500, 500), r(500, 500, 250, 500), r(750, 500, 250, 500)],
        )
        assertRects(
            computedLayoutRects(.dwindle, .h, count: 2, ratio: 0.7, in: square),
            [r(0, 0, 700, 1000), r(700, 0, 300, 1000)],
        )
    }

    func testGridRects() {
        assertRects(
            computedLayoutRects(.grid, .h, count: 4, ratio: 0.5, in: square),
            [r(0, 0, 500, 500), r(500, 0, 500, 500), r(0, 500, 500, 500), r(500, 500, 500, 500)],
        )
        let five = computedLayoutRects(.grid, .h, count: 5, ratio: 0.5, in: square)
        assertRects(five, [
            r(0, 0, 1000.0 / 3, 500), r(1000.0 / 3, 0, 1000.0 / 3, 500), r(2000.0 / 3, 0, 1000.0 / 3, 500),
            r(0, 500, 500, 500), r(500, 500, 500, 500),
        ])
        assertRects(
            computedLayoutRects(.grid, .v, count: 3, ratio: 0.5, in: square),
            [r(0, 0, 500, 500), r(0, 500, 500, 500), r(500, 0, 500, 1000)],
        )
    }

    func testInnerGapsSkipOuterEdges() {
        let rects = applyInnerGaps(
            computedLayoutRects(.masterStack, .h, count: 3, ratio: 0.5, in: square),
            container: square,
            horizontal: 10,
            vertical: 20,
        )
        assertRects(rects, [r(0, 0, 495, 1000), r(505, 0, 495, 490), r(505, 510, 495, 490)])
    }

    func testNeighbors() {
        let masterStack = computedLayoutRects(.masterStack, .h, count: 3, ratio: 0.6, in: square)
        assertEquals(computedLayoutNeighbors(of: 0, .right, rects: masterStack), [1, 2])
        assertEquals(computedLayoutNeighbors(of: 2, .left, rects: masterStack), [0])
        assertEquals(computedLayoutNeighbors(of: 1, .down, rects: masterStack), [2])
        assertEquals(computedLayoutNeighbors(of: 1, .up, rects: masterStack), [])
        assertEquals(computedLayoutNeighbors(of: 0, .left, rects: masterStack), [])

        let grid = computedLayoutRects(.grid, .h, count: 5, ratio: 0.5, in: square)
        assertEquals(computedLayoutNeighbors(of: 2, .down, rects: grid), [4])
        assertEquals(computedLayoutNeighbors(of: 3, .up, rects: grid), [0])
    }

    func testFocusInMasterStackUsesGeometryAndMru() async throws {
        Workspace.get(byName: name).rootTilingContainer.apply {
            $0.layout = .masterStack
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }
        assertEquals(Window.get(byId: 2)?.focusWindow(), true)
        try await runCmd("focus left")
        assertEquals(focus.windowOrNil?.windowId, 1)
        try await runCmd("focus right")
        assertEquals(focus.windowOrNil?.windowId, 2) // Most recent of the stack windows
        try await runCmd("focus down")
        assertEquals(focus.windowOrNil?.windowId, 3)
        try await runCmd("focus up")
        assertEquals(focus.windowOrNil?.windowId, 2)
    }

    func testMoveSwapsWithGeometricNeighbor() async throws {
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            $0.layout = .masterStack
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
            TestWindow.new(id: 3, parent: $0)
        }
        assertEquals(Window.get(byId: 3)?.focusWindow(), true)
        try await runCmd("move left")
        assertEquals(root.layoutDescription, .computed(.masterStack, .h, [.window(3), .window(2), .window(1)]))
        try await runCmd("move right")
        assertEquals(root.layoutDescription, .computed(.masterStack, .h, [.window(1), .window(2), .window(3)]))
    }

    func testResizeChangesRatio() async throws {
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            $0.layout = .masterStack
            $0.lastAppliedLayoutPhysicalRect = square
            TestWindow.new(id: 1, parent: $0)
            TestWindow.new(id: 2, parent: $0)
        }
        assertEquals(Window.get(byId: 1)?.focusWindow(), true)
        try await runCmd("resize width +100")
        XCTAssertEqual(root.effectiveRatio, 0.7, accuracy: 0.001)

        assertEquals(Window.get(byId: 2)?.focusWindow(), true)
        try await runCmd("resize smart +200")
        XCTAssertEqual(root.effectiveRatio, 0.5, accuracy: 0.001)

        try await runCmd("resize width 900")
        XCTAssertEqual(root.effectiveRatio, 0.1, accuracy: 0.001) // Clamped

        try await runCmd("balance-sizes")
        assertNil(root.ratio)
    }

    func testResizeCenteredMasterWithTwoWindowsBehavesLikeMasterStack() async throws {
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            $0.layout = .centeredMaster
            $0.lastAppliedLayoutPhysicalRect = square
            TestWindow.new(id: 1, parent: $0)
            assertEquals(TestWindow.new(id: 2, parent: $0).focusWindow(), true)
        }
        try await runCmd("resize width +100")
        XCTAssertEqual(root.effectiveRatio, 0.4, accuracy: 0.001)

        TestWindow.new(id: 3, parent: root)
        try await runCmd("resize width +50")
        XCTAssertEqual(root.effectiveRatio, 0.3, accuracy: 0.001) // Both side columns grow
    }

    func testFocusIntoComputedContainerLandsOnEntryEdge() async throws {
        Workspace.get(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0)
            TilingContainer(parent: $0, adaptiveWeight: 1, .h, .grid, index: INDEX_BIND_LAST).apply {
                for id: UInt32 in 2 ... 6 { TestWindow.new(id: id, parent: $0) }
            }
        }
        // Grid rows: [2, 3, 4], [5, 6]. Windows 2 and 5 touch the left edge
        assertEquals(Window.get(byId: 5)?.focusWindow(), true)
        assertEquals(Window.get(byId: 1)?.focusWindow(), true)
        try await runCmd("focus right")
        assertEquals(focus.windowOrNil?.windowId, 5)
    }

    func testResizeDoesNotSupportGrid() async throws {
        Workspace.get(byName: name).rootTilingContainer.apply {
            $0.layout = .grid
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }
        let result = await parseCommand("resize width +100").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertNotEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, ["No resizable container in this direction. Accordion and grid layouts can't be resized"])
    }

    func testLayoutCommand() async throws {
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }
        try await runCmd("layout master-stack tiles")
        assertEquals(root.layout, .masterStack)
        try await runCmd("layout master-stack tiles")
        assertEquals(root.layout, .tiles)
        try await runCmd("layout v_dwindle")
        assertEquals(root.layout, .dwindle)
        assertEquals(root.orientation, .v)
        try await runCmd("layout centered-master")
        assertEquals(root.layout, .centeredMaster)
        assertEquals(root.orientation, .v)
        try await runCmd("layout --root h_grid")
        assertEquals(root.layout, .grid)
        assertEquals(root.orientation, .h)
    }

    func testDefaultRootContainerLayoutConfig() {
        let result = parseConfig("default-root-container-layout = 'centered-master'")
        assertEquals(result.errors, [])
        assertEquals(result.config.defaultRootContainerLayout, .centeredMaster)
    }
}

@MainActor
private func runCmd(_ command: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    assertEquals(result.exitCode.rawValue, 0, file: file, line: line)
}
