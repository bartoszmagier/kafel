import AppKit
import Common

struct ApplyPresetCommand: Command {
    let args: ApplyPresetCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        let workspace = target.workspace
        guard let name = args.presetName ?? config.workspacePresets[workspace.name] else {
            return .fail(io.err("Workspace '\(workspace.name)' has no preset. Pass a preset name, or map one in [workspace-presets]"))
        }
        guard let preset = config.layoutPresets[name] else {
            let available = config.layoutPresets.keys.sorted()
            let hint = available.isEmpty
                ? "No presets are defined in [layout-presets]"
                : "Available presets: \(available.joined(separator: ", "))"
            return .fail(io.err("Unknown layout preset '\(name)'. \(hint)"))
        }
        await applyPreset(preset, to: workspace)
        return .succ
    }
}

/// Applies the preset that `[workspace-presets]` maps to the window's workspace, if there is one
@MainActor
func applyWorkspacePreset(containing window: Window) async {
    guard let workspace = window.nodeWorkspace,
          let preset = config.workspacePresets[workspace.name].flatMap({ config.layoutPresets[$0] })
    else { return }
    await applyPreset(preset, to: workspace)
}

@MainActor
func applyPreset(_ preset: LayoutPreset, to workspace: Workspace) async {
    let root = workspace.rootTilingContainer
    let tilingWindows = root.allLeafWindowsRecursive
    let floatingWindows = workspace.floatingWindows

    func region(_ window: Window) -> PlacementRegion? { window.app.rawAppBundleId.flatMap { preset.place[$0] } }
    func rank(_ window: Window) -> Int { window.app.rawAppBundleId.flatMap { preset.order.firstIndex(of: $0) } ?? preset.order.count }

    var floatingToTile: [Window] = []
    // Dialogs and popups of listed apps, e.g. browser extension windows, stay floating.
    // So does a window that fails the check: a wrongly tiled popup reshuffles the whole workspace
    for window in floatingWindows where rank(window) < preset.order.count {
        if (try? await window.isDialog(.nonCancellable)) == false { floatingToTile.append(window) }
    }
    let toTile = (tilingWindows + floatingToTile)
        .filter { region($0) == nil }
        .enumerated()
        .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
        .map(\.element)
    for window in toTile {
        window.placement = nil
        window.bind(to: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }
    let monitor = workspace.workspaceMonitor
    for window in tilingWindows + floatingWindows {
        guard let region = region(window) else { continue }
        guard let rect = region.rect(on: monitor, windowSize: await window.sizeForPlacement()) else { continue }
        window.place(region, rect, on: workspace)
    }
    workspace.normalizeContainers()
    // Normalization may replace the root container
    let newRoot = workspace.rootTilingContainer
    if let layout = preset.layout {
        newRoot.layout = layout
    }
    if let orientation = preset.orientation {
        newRoot.changeOrientation(orientation)
    }
    newRoot.ratio = preset.ratio
}
