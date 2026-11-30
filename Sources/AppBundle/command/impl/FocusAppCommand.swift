import AppKit
import Common

struct FocusAppCommand: Command {
    let args: FocusAppCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) -> BinaryExitCode {
        let appBundleId = args.appBundleId.val
        let workspace = focus.workspace
        let appWindows = workspace.tilingAndFloatingWindows
            .filter { $0.app.rawAppBundleId?.caseInsensitiveCompare(appBundleId) == .orderedSame }
        guard let windowId = focusAppTarget(
            appWindowIds: appWindows.map(\.windowId),
            focusedWindowId: focus.windowOrNil?.windowId,
            recentWindowIds: recentWindowIds,
        ), let window = Window.get(byId: windowId) else {
            return .fail(io.err("No window of '\(appBundleId)' on workspace '\(workspace.name)'"))
        }
        return .from(bool: window.focusWindow())
    }
}

/// The app's most recent window, or the next one in order when a window of the app is already focused
func focusAppTarget(appWindowIds: [UInt32], focusedWindowId: UInt32?, recentWindowIds: [UInt32]) -> UInt32? {
    if let focusedWindowId, let index = appWindowIds.firstIndex(of: focusedWindowId) {
        return appWindowIds[(index + 1) % appWindowIds.count]
    }
    return recentWindowIds.first(where: appWindowIds.contains) ?? appWindowIds.first
}
