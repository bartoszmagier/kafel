@testable import AppBundle
import Common
import XCTest

@MainActor
final class PlaceCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testParse() {
        assertNil(parseCommand("place left-half").errorOrNil)
        assertNil(parseCommand("place --window-id 1 left-half left-third left-two-thirds").errorOrNil)
        testParseSingleCommandSucc(
            "place 25%,0,0.5,100%",
            PlaceCmdArgs(rawArgs: ["25%,0,0.5,100%"], regions: [.fraction(x: 0.25, y: 0, width: 0.5, height: 1)]),
        )
        assertTrue(parseCommand("place middle").errorOrNil?.contains("Possible values") == true)
        assertTrue(parseCommand("place 50%,0%,60%,100%").errorOrNil?.contains("doesn't fit on the monitor") == true)
        assertTrue(parseCommand("place 10%,abc,60%,100%").errorOrNil?.contains("percentage (25%) or a fraction") == true)
        assertNotNil(parseCommand("place").errorOrNil)
    }

    func testRegionDescriptionRoundTrips() throws {
        let region = PlacementRegion.fraction(x: 0.2, y: 0, width: 0.6, height: 1)
        assertEquals(region.description, "20%,0%,60%,100%")
        assertEquals(try PlacementRegion.parse(region.description).get(), region)
    }

    func testTilingWindowBecomesFloating() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: rect(0, 0, 1920, 1080))
        assertEquals(window.focusWindow(), true)

        try await runCmd("place left-half")
        assertTrue(window.isFloating)
        assertEquals(window.placement, .named(.leftHalf))
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 960, 1080))
    }

    func testTilingWindowStartsCycleFromFirstRegion() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: rect(0, 0, 960, 1080))
        assertEquals(window.focusWindow(), true)

        try await runCmd("place left-half right-half")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 960, 1080))
    }

    func testCycleThroughRegions() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)

        try await runCmd("place left-half left-third left-two-thirds")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 960, 1080))
        try await runCmd("place left-half left-third left-two-thirds")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 640, 1080))
        try await runCmd("place left-half left-third left-two-thirds")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 1280, 1080))
        try await runCmd("place left-half left-third left-two-thirds")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 960, 1080))
    }

    func testCenterKeepsSize() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)

        try await runCmd("place center")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(760, 390, 400, 300))
    }

    func testInnerGapsOnlyOnInnerEdges() async throws {
        config.gaps = Gaps(inner: .init(vertical: 20, horizontal: 10), outer: .init(left: 5, bottom: 5, top: 5, right: 5))
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)

        try await runCmd("place right-half")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(965, 5, 950, 1070))
        try await runCmd("place top-left")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(5, 5, 950, 525))
    }

    func testWindowIdFlag() async throws {
        let workspace = Workspace.get(byName: name)
        assertEquals(TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: rect(0, 0, 960, 1080)).focusWindow(), true)
        let other = TestWindow.new(id: 2, parent: workspace.rootTilingContainer, rect: rect(960, 0, 960, 1080))

        try await runCmd("place --window-id 2 maximize")
        assertTrue(other.isFloating)
        assertEquals(try await other.getAxRect(.nonCancellable), rect(0, 0, 1920, 1080))
        assertEquals(focus.windowOrNil?.windowId, 1)
    }

    func testFixedSizeGoesToTheCornerTheRegionTouches() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)

        try await runCmd("place --size 363x363 top-right")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(1557, 0, 363, 363))
        assertEquals(window.placement, .sized(.named(.topRight), width: 363, height: 363))

        try await runCmd("place --size 363x363 left-half")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 358.5, 363, 363))

        try await runCmd("place --size 363x363 center")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(778.5, 358.5, 363, 363))
    }

    func testFixedSizeRespectsOuterGapsAndIsCappedAtTheMonitor() async throws {
        config.gaps = Gaps(inner: .init(vertical: 20, horizontal: 10), outer: .init(left: 5, bottom: 5, top: 5, right: 5))
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)

        try await runCmd("place --size 363x363 top-right")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(1552, 5, 363, 363))

        try await runCmd("place --size 5000x200 bottom-left")
        assertEquals(try await window.getAxRect(.nonCancellable), rect(5, 875, 1910, 200))
    }

    func testPlacementIsReappliedWhenTheAppResizesTheWindow() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)
        try await runCmd("place --size 363x363 top-right")

        // Like VLC when the stream starts: the app grows its window to the video's size
        window.setAxFrame(nil, CGSize(width: 1280, height: 720))
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable), rect(1557, 0, 363, 363))
    }

    func testAppThatRefusesThePlacementIsNotFought() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)
        try await runCmd("place --size 363x363 top-right")

        window.setAxFrame(CGPoint(x: 0, y: 0), CGSize(width: 1280, height: 720))
        try await workspace.layoutWorkspace() // Kafel corrects it once
        window.setAxFrame(CGPoint(x: 0, y: 0), CGSize(width: 1280, height: 720)) // The app insists
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 1280, 720))
    }

    func testPlacedWindowCanGoFullscreenAndBack() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)
        try await runCmd("place --size 363x363 top-right")

        try await runCmd("fullscreen on")
        try await workspace.layoutWorkspace()
        try await workspace.layoutWorkspace() // Stays fullscreen on the next refresh instead of snapping back
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 1920, 1080))

        try await runCmd("fullscreen off")
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable), rect(1557, 0, 363, 363))
    }

    func testFloatingWindowGoesBackToItsFrameAfterFullscreen() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)

        try await runCmd("fullscreen on")
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable), rect(0, 0, 1920, 1080))

        try await runCmd("fullscreen off")
        try await workspace.layoutWorkspace()
        assertEquals(try await window.getAxRect(.nonCancellable), rect(100, 100, 400, 300))
    }

    func testParseSize() {
        assertNil(parseCommand("place --size 363x363 top-right").errorOrNil)
        assertNil(parseCommand("place --size 363X200.5 center").errorOrNil)
        assertTrue(parseCommand("place --size 363 top-right").errorOrNil?.contains("Use <width>x<height>") == true)
        assertTrue(parseCommand("place --size 0x10 top-right").errorOrNil?.contains("Use <width>x<height>") == true)
        assertEquals(PlacementRegion.sized(.named(.topRight), width: 363, height: 363).description, "top-right (363x363)")
    }

    func testLayoutTilingForgetsPlacement() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: rect(100, 100, 400, 300))
        assertEquals(window.focusWindow(), true)
        try await runCmd("place right-third")
        assertEquals(window.placement, .named(.rightThird))

        try await runCmd("layout tiling")
        assertNil(window.placement)
    }

    func testOnWindowDetectedRunsPlace() async throws {
        let parsed = parseConfig(
            """
            [[on-window-detected]]
            if = 'true'
            run = 'place 35%,25%,30%,50%'
            """,
        )
        assertEquals(parsed.errors, [])
        config.onWindowDetected = parsed.config.onWindowDetected

        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, rect: rect(0, 0, 1920, 1080))
        _ = await onWindowDetected(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, window)
        assertTrue(window.isFloating)
        assertEquals(try await window.getAxRect(.nonCancellable), rect(672, 270, 576, 540))
    }
}

private func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Rect {
    Rect(topLeftX: x, topLeftY: y, width: w, height: h)
}

@MainActor
private func runCmd(_ command: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    assertEquals(result.stderr, [], file: file, line: line)
    assertEquals(result.exitCode.rawValue, 0, file: file, line: line)
}
