import AppKit
import Common

/// Restarting Kafel (quitting, updating, a crash) would otherwise lose the window arrangement.
/// Window ids belong to the macOS window server and stay the same while apps keep running,
/// so a snapshot keyed by window id can put every window back.
struct SessionSnapshot: Codable, Equatable {
    struct WindowInfo: Codable, Equatable {
        let appBundleId: String?
        let floatingFrame: Rect?
        let placement: PlacementRegion?
        // Optional, so snapshots saved before sticky windows existed still load
        let isSticky: Bool?
    }

    let workspaces: [FrozenWorkspace]
    let monitors: [FrozenMonitor]
    let windows: [UInt32: WindowInfo]
    let focusedWindowId: UInt32?

    @MainActor init(floatingFrames: [UInt32: Rect]) {
        let allWorkspaces = Workspace.all
        workspaces = allWorkspaces.map(FrozenWorkspace.init)
        monitors = AppBundle.monitors.map(FrozenMonitor.init)
        var windows: [UInt32: WindowInfo] = [:]
        for window in allWorkspaces.flatMap({ $0.rootTilingContainer.allLeafWindowsRecursive + $0.floatingWindows }) {
            windows[window.windowId] = WindowInfo(
                appBundleId: window.app.rawAppBundleId,
                floatingFrame: floatingFrames[window.windowId],
                placement: window.placement,
                isSticky: window.isSticky,
            )
        }
        self.windows = windows
        focusedWindowId = focus.windowOrNil?.windowId
    }
}

// /tmp is cleared on reboot, when all window ids change anyway
private let sessionSnapshotUrl = URL(filePath: "/tmp/\(aeroSpaceAppId)-\(unixUserName)-session.json")
@MainActor private var lastSavedSnapshot: SessionSnapshot? = nil
@MainActor private var scheduledSave: Task<(), any Error>? = nil
// Until the startup restore is done, saving would overwrite the snapshot with the unrestored arrangement
@MainActor private var isSavingEnabled = false

@MainActor
func scheduleSessionSnapshotSave() {
    if isUnitTest || !isSavingEnabled { return }
    scheduledSave?.cancel()
    scheduledSave = Task.startUnstructured { @MainActor in
        try await Task.sleep(for: .seconds(2))
        var floatingFrames: [UInt32: Rect] = [:]
        for window in Workspace.all.flatMap(\.floatingWindows) {
            floatingFrames[window.windowId] = try await window.getAxRect(.cancellable)
        }
        saveSessionSnapshot(SessionSnapshot(floatingFrames: floatingFrames))
    }
}

/// Runs right before Kafel quits and moves all windows to the middle of their monitors
@MainActor
func saveSessionSnapshotBeforeTermination() {
    if isUnitTest || !isSavingEnabled { return }
    scheduledSave?.cancel()
    var floatingFrames: [UInt32: Rect] = [:]
    for window in Workspace.all.flatMap(\.floatingWindows) {
        floatingFrames[window.windowId] = (window as? MacWindow)?.macApp.getAxRectForTermination(window.windowId)
    }
    saveSessionSnapshot(SessionSnapshot(floatingFrames: floatingFrames))
}

@MainActor
private func saveSessionSnapshot(_ snapshot: SessionSnapshot) {
    if snapshot == lastSavedSnapshot { return }
    guard let data = try? JSONEncoder().encode(snapshot) else { return }
    if (try? data.write(to: sessionSnapshotUrl, options: .atomic)) != nil {
        lastSavedSnapshot = snapshot
    }
}

/// Returns true if the saved snapshot was applied
@MainActor
func restoreSavedSessionSnapshot() -> Bool {
    defer { isSavingEnabled = true }
    guard !isUnitTest,
          let data = try? Data(contentsOf: sessionSnapshotUrl),
          let snapshot = try? JSONDecoder().decode(SessionSnapshot.self, from: data)
    else { return false }
    return restoreSessionSnapshot(snapshot)
}

@MainActor
func restoreSessionSnapshot(_ snapshot: SessionSnapshot) -> Bool {
    // Window ids are reused after logging out, so a window only takes its old place if it still belongs to the same app
    func liveWindow(_ id: UInt32) -> Window? {
        guard let info = snapshot.windows[id], let window = Window.get(byId: id), window.app.rawAppBundleId == info.appBundleId else { return nil }
        return window
    }
    guard snapshot.windows.keys.contains(where: { liveWindow($0) != nil }) else { return false }

    let topLeftCornerToMonitor = monitors.grouped { $0.rect.topLeftCorner }
    for frozenWorkspace in snapshot.workspaces {
        let workspace = Workspace.get(byName: frozenWorkspace.name)
        _ = topLeftCornerToMonitor[frozenWorkspace.monitor.topLeftCorner]?.singleOrNil()?.setActiveWorkspace(workspace)

        let prevRoot = workspace.rootTilingContainer
        let potentialOrphans = prevRoot.allLeafWindowsRecursive
        prevRoot.unbindFromParent()
        restoreTree(frozenWorkspace.rootTilingNode, parent: workspace, liveWindow)

        for frozenWindow in frozenWorkspace.floatingWindows {
            guard let window = liveWindow(frozenWindow.id) else { continue }
            let info = snapshot.windows[frozenWindow.id]
            window.bindAsFloatingWindow(to: workspace)
            window.placement = info?.placement
            window.isSticky = info?.isSticky == true
            if let frame = info?.floatingFrame {
                window.setAxFrame(frame.topLeftCorner, frame.size)
            }
        }
        // Windows that weren't in this part of the snapshot (e.g. opened since) stay on the workspace
        for window in potentialOrphans where window.nodeWorkspace == nil {
            window.bind(to: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        workspace.normalizeContainers()
    }
    for frozenMonitor in snapshot.monitors {
        _ = topLeftCornerToMonitor[frozenMonitor.topLeftCorner]?.singleOrNil()?
            .setActiveWorkspace(Workspace.get(byName: frozenMonitor.visibleWorkspace))
    }
    if let focusedWindow = snapshot.focusedWindowId.flatMap(liveWindow) {
        _ = focusedWindow.focusWindow()
    }
    return true
}

@MainActor
private func restoreTree(_ frozenContainer: FrozenContainer, parent: NonLeafTreeNodeObject, _ liveWindow: (UInt32) -> Window?) {
    let container = TilingContainer(
        parent: parent,
        adaptiveWeight: frozenContainer.weight,
        frozenContainer.orientation,
        frozenContainer.layout,
        index: INDEX_BIND_LAST,
    )
    container.ratio = frozenContainer.ratio
    for child in frozenContainer.children {
        switch child {
            case .window(let frozenWindow):
                liveWindow(frozenWindow.id)?.bind(to: container, adaptiveWeight: frozenWindow.weight, index: INDEX_BIND_LAST)
            case .container(let frozenChild):
                restoreTree(frozenChild, parent: container, liveWindow)
        }
    }
}
