import AppKit
import Common

struct LayoutCommand: Command {
    let args: LayoutCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }

        let node: ConventionalWindowParentCases
        switch args.root ? nil : target.windowOrNil {
            case let window?:
                switch window.windowParentCases {
                    case .floatingWindowsContainer(let it):
                        node = .floatingWindowsContainer(it)
                    case .tilingContainer(let it):
                        node = .tilingContainer(it)
                    case .macosFullscreenWindowsContainer,
                         .macosHiddenAppsWindowsContainer,
                         .macosMinimizedWindowsContainer:
                        let msg = "Can't change layout for macOS minimized, fullscreen windows or windows or hidden apps. " +
                            "This behavior is subject to change"
                        return .fail(io.err(msg))
                    case .unbound, .macosPopupWindowsContainer:
                        return .fail(io.err(bugPrompt()))
                }
            case nil:
                node = .tilingContainer(target.workspace.rootTilingContainer)
        }

        let targetDescription = args.toggleBetween.val.first(where: { !node.matchesDescription($0) })
            ?? args.toggleBetween.val.first.orDie()
        if node.matchesDescription(targetDescription) {
            switch args.failIfNoop {
                case true: return .fail
                case false:
                    let msg = "Already in the requested \(targetDescription.rawValue) mode. " +
                        "Tip: use --fail-if-noop to exit with non-zero exit code"
                    return .succ(io.err(msg))
            }
        }
        if let (layout, orientation) = targetDescription.tilingTarget {
            return changeTilingLayout(io, targetLayout: layout, targetOrientation: orientation, node: node)
        }
        switch targetDescription {
            case .tiling:
                guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
                window.placement = nil
                window.isSticky = false
                switch node {
                    case .tilingContainer:
                        return .succ // Nothing to do
                    case .floatingWindowsContainer(let container):
                        window.lastFloatingSize = (try? await window.getAxSize(.nonCancellable)) ?? window.lastFloatingSize
                        guard let workspace = container.nodeWorkspace else { return .fail(io.err(bugPrompt())) }
                        do {
                            try await window.relayoutWindow(on: workspace, .nonCancellable, forceTile: true)
                        } catch {
                            return .fail(io.err(bugPrompt()))
                        }
                        return .succ
                }
            case .floating:
                guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
                window.placement = nil
                let workspace = target.workspace
                window.bindAsFloatingWindow(to: workspace)
                if let size = window.lastFloatingSize { window.setAxFrame(nil, size) }
                return .succ
            default:
                return .fail(io.err(bugPrompt("Tiling layouts must be handled by tilingTarget")))
        }
    }
}

@MainActor private func changeTilingLayout(
    _ io: CmdIo,
    targetLayout: Layout?,
    targetOrientation: Orientation?,
    node: ConventionalWindowParentCases,
) -> BinaryExitCode {
    switch node {
        case .floatingWindowsContainer:
            return .fail(io.err("The window is non-tiling"))
        case .tilingContainer(let parent):
            let targetOrientation = targetOrientation ?? parent.orientation
            let targetLayout = targetLayout ?? parent.layout
            parent.layout = targetLayout
            parent.changeOrientation(targetOrientation)
            return .succ
    }
}

extension LayoutCmdArgs.LayoutDescription {
    fileprivate var tilingTarget: (layout: Layout?, orientation: Orientation?)? {
        switch self {
            case .tiles: (.tiles, nil)
            case .accordion: (.accordion, nil)
            case .masterStack: (.masterStack, nil)
            case .centeredMaster: (.centeredMaster, nil)
            case .dwindle: (.dwindle, nil)
            case .grid: (.grid, nil)
            case .horizontal: (nil, .h)
            case .vertical: (nil, .v)
            case .h_tiles: (.tiles, .h)
            case .v_tiles: (.tiles, .v)
            case .h_accordion: (.accordion, .h)
            case .v_accordion: (.accordion, .v)
            case .h_master_stack: (.masterStack, .h)
            case .v_master_stack: (.masterStack, .v)
            case .h_centered_master: (.centeredMaster, .h)
            case .v_centered_master: (.centeredMaster, .v)
            case .h_dwindle: (.dwindle, .h)
            case .v_dwindle: (.dwindle, .v)
            case .h_grid: (.grid, .h)
            case .v_grid: (.grid, .v)
            case .tiling, .floating: nil
        }
    }
}

extension ConventionalWindowParentCases {
    fileprivate func matchesDescription(_ layout: LayoutCmdArgs.LayoutDescription) -> Bool {
        if let (targetLayout, targetOrientation) = layout.tilingTarget {
            return tilingContainerOrNil.map {
                (targetLayout == nil || $0.layout == targetLayout) && (targetOrientation == nil || $0.orientation == targetOrientation)
            } == true
        }
        return switch layout {
            case .floating: floatingWindowsContainerOrNil != nil
            default: tilingContainerOrNil != nil
        }
    }
}
