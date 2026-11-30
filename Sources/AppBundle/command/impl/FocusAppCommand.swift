import AppKit
import Common

struct FocusAppCommand: Command {
    let args: FocusAppCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        let appBundleId = args.appBundleId.val
        func appWindowIds(_ workspaces: [Workspace]) -> [UInt32] {
            workspaces.flatMap(\.tilingAndFloatingWindows)
                .filter { $0.app.rawAppBundleId?.caseInsensitiveCompare(appBundleId) == .orderedSame }
                .map(\.windowId)
        }
        let focusedWorkspace = focus.workspace
        guard let windowId = focusAppTarget(
            focusedWorkspaceIds: appWindowIds([focusedWorkspace]),
            otherScreensIds: appWindowIds(Workspace.all.filter { $0.isVisible && $0 != focusedWorkspace }),
            focusedWindowId: focus.windowOrNil?.windowId,
            recentWindowIds: recentWindowIds,
        ), let window = Window.get(byId: windowId) else {
            return .fail(io.err("No window of '\(appBundleId)' on a visible workspace"))
        }
        return .from(bool: window.focusWindow())
    }
}

/// The app's most recent window, on the focused workspace if it has one there, else on the other screens.
/// When a window of the app is already focused, the next one: the focused workspace's first, then the other screens'
func focusAppTarget(focusedWorkspaceIds: [UInt32], otherScreensIds: [UInt32], focusedWindowId: UInt32?, recentWindowIds: [UInt32]) -> UInt32? {
    let all = focusedWorkspaceIds + otherScreensIds
    if let focusedWindowId, let index = all.firstIndex(of: focusedWindowId) {
        return all[(index + 1) % all.count]
    }
    let preferred = focusedWorkspaceIds.isEmpty ? otherScreensIds : focusedWorkspaceIds
    return recentWindowIds.first(where: preferred.contains) ?? preferred.first
}
