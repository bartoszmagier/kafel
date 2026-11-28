@testable import AppBundle
import Common
import XCTest

@MainActor
final class OnWindowDetectedTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testMatchesWindowAxIdentifier() async {
        let parsed = parseConfig(
            """
            [[on-window-detected]]
            if.app-id = 'org.videolan.vlc'
            if.window-ax-identifier = '_NS:9'
            run = 'layout floating'
            """,
        )
        assertEquals(parsed.errors, [])
        config.onWindowDetected = parsed.config.onWindowDetected

        let workspace = Workspace.get(byName: name)
        let vlc = TestApp.withBundleId("org.videolan.vlc")
        let player = TestWindow.new(id: 1, parent: workspace.rootTilingContainer, app: vlc)
        player.axIdentifierForTest = "_NS:9"
        let playlist = TestWindow.new(id: 2, parent: workspace.rootTilingContainer, app: vlc)
        playlist.axIdentifierForTest = "_NS:122"

        _ = await onWindowDetected(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, player)
        _ = await onWindowDetected(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, playlist)
        assertTrue(player.isFloating)
        assertFalse(playlist.isFloating)
    }

    func testMatcherCommandReceivesDetectedWindowId() async {
        let workspace = Workspace.get(byName: name)
        let focused = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let detected = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        assertEquals(focused.focusWindow(), true)
        assertEquals(focus.windowOrNil?.windowId, 1)

        let callback = WindowDetectedCallback(
            matcher: .command(parseCommand("test %{window-id} = 2").cmdOrDie),
            rawRun: .empty,
        )

        assertEquals(await callback.matches(detected), true)
        assertEquals(await callback.matches(focused), false)
    }

    func testRunCommandReceivesDetectedWindowIdInEnv() async {
        let workspaceA = Workspace.get(byName: "a")
        let focused = TestWindow.new(id: 1, parent: workspaceA.rootTilingContainer)
        let detected = TestWindow.new(id: 2, parent: workspaceA.rootTilingContainer)
        assertEquals(focused.focusWindow(), true)
        assertEquals(focus.windowOrNil?.windowId, 1)

        config.onWindowDetected = [
            WindowDetectedCallback(
                matcher: .command(.empty), // true
                rawRun: parseCommand("move-node-to-workspace b").cmdOrDie,
            ),
        ]

        await tryOnWindowDetected(detected) // todo: tryOnWindowDetected must not be called manually in tests

        assertEquals((Workspace.get(byName: "b").rootTilingContainer.children.singleOrNil() as? Window)?.windowId, 2)
        assertEquals((workspaceA.rootTilingContainer.children.singleOrNil() as? Window)?.windowId, 1)
    }
}
