import AppKit
import Common

/// Most recently focused windows first, for ranking the command bar's results
@MainActor private(set) var commandBarRecentWindowIds: [UInt32] = []

@MainActor
func recordFocusedWindowForCommandBar() {
    guard let focused = focus.windowOrNil?.windowId, commandBarRecentWindowIds.first != focused else { return }
    commandBarRecentWindowIds.removeAll { $0 == focused }
    commandBarRecentWindowIds.insert(focused, at: 0)
    if commandBarRecentWindowIds.count > 200 { commandBarRecentWindowIds.removeLast() }
}

@MainActor
final class CommandBarModel: ObservableObject {
    static let shared = CommandBarModel()

    @Published var query = "" {
        didSet { selection = 0 }
    }
    @Published var selection = 0
    @Published private(set) var candidates: [CommandBarCandidate] = []
    /// Bumped every time the bar opens, so the search field gets focus again
    @Published private(set) var openCount = 0
    private var focusedWindowIdWhenOpened: UInt32? = nil
    private var history = CommandBarHistory.load()

    var results: [CommandBarCandidate] {
        CommandBarRanking.rank(query, candidates, recentWindowIds: commandBarRecentWindowIds, focusedWindowId: focusedWindowIdWhenOpened, history: history)
    }

    func prepareForOpening() async {
        focusedWindowIdWhenOpened = focus.windowOrNil?.windowId
        candidates = await commandBarCandidates()
        query = ""
        openCount += 1
    }

    func moveSelection(by delta: Int) {
        let count = results.count
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
    }

    func acceptCompletion() {
        query += CommandBarRanking.completion(query, best: results.first)
    }

    func pickSelected() {
        let results = results
        guard results.indices.contains(selection) else { return }
        pick(results[selection])
    }

    func pick(_ candidate: CommandBarCandidate) {
        history.record(query: query, appKey: candidate.appKey)
        history.save()
        CommandBarPanel.shared.close()
        guard let token: RunSessionGuard = .isServerEnabled, let window = Window.get(byId: candidate.windowId) else { return }
        Task.startUnstructured {
            try await runLightSession(.menuBarButton, token) {
                _ = window.focusWindow()
            }
        }
    }
}

@MainActor
private func commandBarCandidates() async -> [CommandBarCandidate] {
    var result: [CommandBarCandidate] = []
    for workspace in Workspace.all {
        for window in workspace.rootTilingContainer.allLeafWindowsRecursive + workspace.floatingWindows {
            result.append(CommandBarCandidate(
                windowId: window.windowId,
                appName: window.app.name ?? window.app.rawAppBundleId ?? "",
                appBundleId: window.app.rawAppBundleId,
                appPid: window.app.pid,
                title: (try? await window.getTitle(.nonCancellable)) ?? "",
                workspace: workspace.name,
                monitor: workspace.workspaceMonitor.name,
            ))
        }
    }
    return result
}

extension CommandBarHistory {
    // Unlike the session snapshot, learned picks should survive reboots
    private static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/\(aeroSpaceAppId)/command-bar-history.json")
    }

    static func load() -> CommandBarHistory {
        guard let data = try? Data(contentsOf: url) else { return CommandBarHistory() }
        return (try? JSONDecoder().decode(CommandBarHistory.self, from: data)) ?? CommandBarHistory()
    }

    func save() {
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.url, options: .atomic)
    }
}
