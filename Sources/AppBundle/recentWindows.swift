/// Most recently focused windows first, across all workspaces and monitors
@MainActor private(set) var recentWindowIds: [UInt32] = []

@MainActor
func recordFocusedWindow() {
    guard let focused = focus.windowOrNil?.windowId, recentWindowIds.first != focused else { return }
    recentWindowIds.removeAll { $0 == focused }
    recentWindowIds.insert(focused, at: 0)
    if recentWindowIds.count > 200 { recentWindowIds.removeLast() }
}
