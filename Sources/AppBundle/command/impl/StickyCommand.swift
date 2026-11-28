import AppKit
import Common

struct StickyCommand: Command {
    let args: StickyCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        guard let target = args.resolveTargetOrReportError(env, io) else { return .fail }
        guard let window = target.windowOrNil else { return .fail(io.err(noWindowIsFocused)) }
        let newState: Bool = switch args.toggle {
            case .on: true
            case .off: false
            case .toggle: !window.isSticky
        }
        if newState == window.isSticky {
            switch args.failIfNoop {
                case true: return .fail
                case false: return .succ(io.err(newState ? "Already sticky" : "Already not sticky"))
            }
        }
        if newState {
            switch window.windowParentCases {
                case .floatingWindowsContainer: break
                case .tilingContainer:
                    window.bindAsFloatingWindow(to: target.workspace)
                    if let size = window.lastFloatingSize { window.setAxFrame(nil, size) }
                case .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer, .macosMinimizedWindowsContainer:
                    return .fail(io.err("Can't make macOS fullscreen, minimized windows or windows of hidden apps sticky"))
                case .macosPopupWindowsContainer, .unbound:
                    return .fail(io.err(bugPrompt()))
            }
        }
        window.isSticky = newState
        focusedWindowIdWhenStickyWindowsWereRaised = nil // Bring it to the front on the next layout pass, even though focus didn't move
        return .succ
    }
}

/// A sticky window belongs to a monitor rather than a workspace: it follows whatever workspace its monitor shows.
/// Runs before windows of invisible workspaces are hidden, so sticky windows never get hidden.
@MainActor
func moveStickyWindowsToVisibleWorkspaces() {
    for workspace in Workspace.all where !workspace.isVisible {
        for window in workspace.floatingWindows where window.isSticky {
            let target = workspace.workspaceMonitor.activeWorkspace
            // Binding marks the window as the most recent one, which would move focus to it on every workspace switch
            let mostRecent = target.mostRecentWindowRecursive
            window.bindAsFloatingWindow(to: target)
            mostRecent?.markAsMostRecentChild()
        }
    }
}

@MainActor var focusedWindowIdWhenStickyWindowsWereRaised: UInt32? = nil

/// Sticky windows stay in front of other windows. macOS doesn't let a window manager change another app's window level,
/// so they're raised again, without focusing them, whenever focus moves to another window. Only on focus changes:
/// raising doesn't move focus, so it can't set off another raise.
@MainActor
func raiseStickyWindowsIfFocusMoved() {
    let focused = focus.windowOrNil?.windowId
    if focused == focusedWindowIdWhenStickyWindowsWereRaised { return }
    focusedWindowIdWhenStickyWindowsWereRaised = focused
    for workspace in Workspace.all where workspace.isVisible {
        for window in workspace.floatingWindows where window.isSticky && window.windowId != focused {
            window.raiseWithoutFocus()
        }
    }
}
