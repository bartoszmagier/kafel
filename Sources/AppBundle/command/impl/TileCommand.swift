import AppKit
import Common

struct TileCommand: Command {
    let args: TileCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        switch window.windowParentCases {
            case .tilingContainer, .floatingWindowsContainer: break
            case .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer, .macosMinimizedWindowsContainer:
                return .fail(io.err("Can't tile macOS fullscreen, minimized windows or windows of hidden apps"))
            case .macosPopupWindowsContainer, .unbound:
                return .fail(io.err(bugPrompt()))
        }
        let workspace = target.workspace
        let position = args.position.val
        window.forgetPlacementAndFullscreen()
        window.isSticky = false
        window.unbindFromParent()
        // Windows in nested containers move to the top level: "left" means the left of the whole workspace
        workspace.normalizeContainers()
        let root = workspace.rootTilingContainer
        if position == .center {
            root.layout = .centeredMaster // The only layout with a center
        }
        let index = tileIndex(position, layout: root.layout, siblingCount: root.children.count)
        window.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: index)
        return .succ
    }
}

/// Where a window goes among `siblingCount` other children of the workspace's root container
func tileIndex(_ position: TileCmdArgs.Position, layout: Layout, siblingCount: Int) -> Int {
    switch (position, layout) {
        case (.center, _):
            return 0
        case (.left, .centeredMaster), (.top, .centeredMaster):
            // The left column holds the children at even indices from 2 on. With only two windows, the master is on the left
            return siblingCount >= 2 ? 2 : 0
        case (.left, _), (.top, _):
            return 0
        case (.right, .masterStack), (.bottom, .masterStack), (.right, .centeredMaster), (.bottom, .centeredMaster):
            return min(1, siblingCount)
        case (.right, _), (.bottom, _):
            return siblingCount
    }
}
