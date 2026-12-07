@testable import AppBundle
import Common
import XCTest

@MainActor
final class ApplyPresetCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    private let editor = TestApp.withBundleId("dev.zed.Zed")
    private let terminal = TestApp.withBundleId("com.googlecode.iterm2")
    private let browser = TestApp.withBundleId("company.thebrowser.Browser")
    private let music = TestApp.withBundleId("com.spotify.client")

    private let presetsToml = """
        [layout-presets.coding]
        layout = 'master-stack'
        orientation = 'vertical'
        ratio = '65%'
        order = ['dev.zed.Zed', 'com.googlecode.iterm2']
        place = { 'com.spotify.client' = 'right-third' }

        [layout-presets.even]
        layout = 'grid'
        """

    func testParseConfig() {
        let parsed = parseConfig(presetsToml)
        assertEquals(parsed.errors, [])
        assertEquals(parsed.config.layoutPresets["coding"], LayoutPreset(
            layout: .masterStack,
            orientation: .v,
            ratio: 0.65,
            order: ["dev.zed.Zed", "com.googlecode.iterm2"],
            place: ["com.spotify.client": .named(.rightThird)],
        ))
        assertEquals(parsed.config.layoutPresets["even"], LayoutPreset(layout: .grid))
    }

    func testParseConfigErrors() {
        let parsed = parseConfig(
            """
            [layout-presets.broken]
            layout = 'spiral'
            orientation = 'diagonal'
            ratio = 95
            place = { 'com.spotify.client' = 'left-sixth' }
            """,
        )
        assertEquals(parsed.errors.count, 4)
        assertTrue(parsed.strErrors.contains { $0.contains("Can't parse layout 'spiral'") })
        assertTrue(parsed.strErrors.contains { $0.contains("Can't parse orientation 'diagonal'") })
        assertTrue(parsed.strErrors.contains { $0.contains("ratio must be between 10% and 90%") })
        assertTrue(parsed.strErrors.contains { $0.contains("Can't parse region 'left-sixth'") })
    }

    func testApplyPreset() async throws {
        config.layoutPresets = parseConfig(presetsToml).config.layoutPresets
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, app: browser)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                TestWindow.new(id: 2, parent: $0, app: terminal)
                TestWindow.new(id: 3, parent: $0, rect: Rect(topLeftX: 0, topLeftY: 0, width: 500, height: 500), app: music)
            }
        }
        TestWindow.new(id: 4, parent: workspace.floatingWindowsContainer, app: editor)
        assertEquals(Window.get(byId: 1)?.focusWindow(), true)

        try await runCmd("apply-preset coding")

        let root = workspace.rootTilingContainer
        assertEquals(root.layoutDescription, .computed(.masterStack, .v, [.window(4), .window(2), .window(1)]))
        XCTAssertEqual(root.effectiveRatio, 0.65, accuracy: 0.001)
        let spotify = try XCTUnwrap(Window.get(byId: 3))
        assertTrue(spotify.isFloating)
        assertEquals(spotify.placement, .named(.rightThird))
        assertEquals(try await spotify.getAxRect(.nonCancellable), Rect(topLeftX: 1280, topLeftY: 0, width: 640, height: 1080))
        assertEquals(focus.windowOrNil?.windowId, 1)
    }

    func testApplyPresetKeepsDialogsOfListedAppsFloating() async throws {
        config.layoutPresets = parseConfig(presetsToml).config.layoutPresets
        let workspace = Workspace.get(byName: name)
        workspace.rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0, app: terminal).focusWindow(), true)
        }
        TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer, app: editor)
        TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer, app: editor).isDialogForTest = true

        try await runCmd("apply-preset coding")

        assertEquals(workspace.rootTilingContainer.layoutDescription, .computed(.masterStack, .v, [.window(2), .window(1)]))
        assertTrue(try XCTUnwrap(Window.get(byId: 3)).isFloating)
    }

    func testNewDialogOnMappedWorkspaceStaysFloating() async {
        let parsed = parseConfig(presetsToml + "\n[workspace-presets]\n\(tomlQuotedKey(name)) = 'coding'\n")
        config.layoutPresets = parsed.config.layoutPresets
        config.workspacePresets = parsed.config.workspacePresets
        let workspace = Workspace.get(byName: name)
        let root = workspace.rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, app: editor)
        }
        let popup = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer, app: editor)
        popup.isDialogForTest = true
        _ = await onWindowDetected(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, popup)
        assertTrue(popup.isFloating)
        assertEquals(root.layoutDescription, .computed(.masterStack, .v, [.window(1)]))
    }

    func testPresetWithoutRatioResetsRatio() async throws {
        config.layoutPresets = parseConfig(presetsToml).config.layoutPresets
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            $0.layout = .masterStack
            $0.ratio = 0.8
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }
        try await runCmd("apply-preset even")
        assertEquals(root.layout, .grid)
        assertNil(root.ratio)
    }

    func testConfigCommandListsPresets() async {
        config.layoutPresets = parseConfig(presetsToml).config.layoutPresets
        let keys = await parseCommand("config --get layout-presets --keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(keys.stdout.joined(separator: "\n").split(separator: "\n").sorted(), ["coding", "even"])

        let ratio = await parseCommand("config --get layout-presets.coding.ratio").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(ratio.stdout, ["65%"])

        let majorKeys = await parseCommand("config --major-keys").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertTrue(majorKeys.stdout.joined().contains("layout-presets"))
    }

    func testWorkspacePresetsConfig() {
        let parsed = parseConfig(presetsToml + "\n[workspace-presets]\nU = 'coding'\nM = 'even'\n")
        assertEquals(parsed.errors, [])
        assertEquals(parsed.config.workspacePresets, ["U": "coding", "M": "even"])

        let broken = parseConfig(presetsToml + "\n[workspace-presets]\nU = 'codign'\n")
        assertEquals(broken.strErrors, ["[ERROR] workspace-presets.U: Unknown layout preset 'codign'. Define it in [layout-presets.codign]"])
    }

    func testApplyPresetWithoutNameUsesTheWorkspacesPreset() async throws {
        let parsed = parseConfig(presetsToml + "\n[workspace-presets]\n\(tomlQuotedKey(name)) = 'even'\n")
        config.layoutPresets = parsed.config.layoutPresets
        config.workspacePresets = parsed.config.workspacePresets
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }
        try await runCmd("apply-preset")
        assertEquals(root.layout, .grid)
    }

    func testApplyPresetWithoutNameOnUnmappedWorkspace() async {
        config.layoutPresets = parseConfig(presetsToml).config.layoutPresets
        Workspace.get(byName: name).rootTilingContainer.apply {
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
        }
        let result = await parseCommand("apply-preset").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertNotEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, ["Workspace '\(name)' has no preset. Pass a preset name, or map one in [workspace-presets]"])
    }

    func testNewWindowOnMappedWorkspaceIsArranged() async {
        let parsed = parseConfig(presetsToml + "\n[workspace-presets]\n\(tomlQuotedKey(name)) = 'coding'\n")
        config.layoutPresets = parsed.config.layoutPresets
        config.workspacePresets = parsed.config.workspacePresets
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, app: terminal)
        }
        let zed = TestWindow.new(id: 2, parent: root, app: editor)
        _ = await onWindowDetected(.defaultEnv, CmdIoImpl.emptyStdinIgnoringOut, zed)
        assertEquals(root.layoutDescription, .computed(.masterStack, .v, [.window(2), .window(1)]))
    }

    func testWindowMovedToMappedWorkspaceIsArranged() async throws {
        let parsed = parseConfig(presetsToml + "\n[workspace-presets]\nU = 'coding'\n")
        config.layoutPresets = parsed.config.layoutPresets
        config.workspacePresets = parsed.config.workspacePresets
        let root = Workspace.get(byName: "U").rootTilingContainer.apply {
            TestWindow.new(id: 1, parent: $0, app: terminal)
        }
        assertEquals(TestWindow.new(id: 2, parent: focus.workspace.rootTilingContainer, app: editor).focusWindow(), true)

        try await runCmd("move-node-to-workspace U")
        assertEquals(root.layoutDescription, .computed(.masterStack, .v, [.window(2), .window(1)]))
    }

    func testUnknownPreset() async {
        config.layoutPresets = parseConfig(presetsToml).config.layoutPresets
        let result = await parseCommand("apply-preset nope").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertNotEquals(result.exitCode.rawValue, 0)
        assertEquals(result.stderr, ["Unknown layout preset 'nope'. Available presets: coding, even"])
    }
}

@MainActor
private func runCmd(_ command: String, file: StaticString = #filePath, line: UInt = #line) async throws {
    let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
    assertEquals(result.stderr, [], file: file, line: line)
    assertEquals(result.exitCode.rawValue, 0, file: file, line: line)
}
