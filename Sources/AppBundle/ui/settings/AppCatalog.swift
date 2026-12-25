import AppKit
import Common
import UniformTypeIdentifiers

/// Names, icons and running apps for the Apps pane: thin AppKit lookups around `WindowRules`' pure functions
@MainActor
final class AppCatalog {
    static let shared = AppCatalog()

    private var urls: [String: URL] = [:]
    private var icons: [String: NSImage] = [:]

    func url(of bundleId: String) -> URL? {
        if let cached = urls[bundleId] { return cached }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
        urls[bundleId] = url
        return url
    }

    /// The name Finder shows, or nil when the app is neither installed nor running
    func name(of bundleId: String) -> String? {
        if let url = url(of: bundleId) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.localizedName
    }

    func icon(of bundleId: String) -> NSImage? {
        if let cached = icons[bundleId] { return cached }
        let icon = url(of: bundleId).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.icon
        icons[bundleId] = icon
        return icon
    }

    /// A copy sized for menu items, which show images at their own size
    func menuIcon(of bundleId: String) -> NSImage? {
        guard let icon = icon(of: bundleId)?.copy() as? NSImage else { return nil }
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    func runningAppChoices(excluding existing: Set<String>) -> [(bundleId: String, name: String)] {
        let apps = NSWorkspace.shared.runningApplications.map {
            RunningAppInfo(bundleId: $0.bundleIdentifier, name: $0.localizedName ?? $0.bundleIdentifier ?? "", isRegular: $0.activationPolicy == .regular)
        }
        return AppBundle.runningAppChoices(apps, managedBundleIds: managedBundleIds(), ownBundleId: aeroSpaceAppId, existing: existing)
    }

    /// Apps with a window that Kafel manages, which includes menu bar apps such as CleanShot
    private func managedBundleIds() -> Set<String> {
        Set(MacWindow.allWindows.filter { window in
            switch window.windowParentCases {
                case .tilingContainer, .floatingWindowsContainer, .macosMinimizedWindowsContainer,
                     .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer: true
                case .macosPopupWindowsContainer, .unbound: false
            }
        }.compactMap(\.app.rawAppBundleId))
    }

    /// Where the app's most recently focused window is, as a rule would put it
    func currentAction(of bundleId: String) -> RuleAction? {
        guard let window = recentWindowIds.lazy.compactMap({ Window.get(byId: $0) }).first(where: { $0.app.rawAppBundleId == bundleId }) else { return nil }
        if window.isFloating { return .floating }
        guard let name = window.nodeWorkspace?.name, checkWorkspaceName(name) == .valid(name) else { return nil }
        return .workspace(name)
    }

    enum ChosenApp {
        case cancelled, noBundleId
        case bundleId(String)
    }

    func chooseApplication() -> ChosenApp {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return .cancelled }
        guard let bundleId = Bundle(url: url)?.bundleIdentifier else { return .noBundleId }
        return .bundleId(bundleId)
    }
}
