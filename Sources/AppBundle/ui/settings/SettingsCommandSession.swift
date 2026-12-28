import AppKit
import Common

enum CommandSessionOutcome {
    case ran(RulesRun)
    case refused(String)
}

/// Runs commands in one session and makes the settings window key again afterwards, if it was key (A10)
@MainActor
func runCommandsKeepingSettingsKey(_ body: @MainActor () async -> RulesRun) async -> CommandSessionOutcome {
    guard let token: RunSessionGuard = .isServerEnabled else { return .refused("\(aeroSpaceAppName) is disabled") }
    let keyWindow = NSApp.keyWindow
    do {
        let result = try await runLightSession(.menuBarButton, token) { await body() }
        if let keyWindow { SettingsKeyKeeper.keepKey(keyWindow) }
        return .ran(result)
    } catch {
        return .refused(error.localizedDescription)
    }
}

@MainActor
func reloadConfigFromSettings(forceConfigUrl: URL?) async -> ReloadOutcome {
    guard let token: RunSessionGuard = .isServerEnabled else { return .refused(.kafelDisabled) }
    do {
        _ = try await runLightSession(.menuBarButton, token) { await reloadConfig_nonCancellable(forceConfigUrl: forceConfigUrl) }
        return .applied
    } catch {
        return .refused(.failed(error.localizedDescription))
    }
}

@MainActor
private enum SettingsKeyKeeper {
    private static var observer: NSObjectProtocol? = nil
    private static var generation = 0

    /// The session gives native focus to the moved window, and `nativeFocus` activates its app later, on the app's AX thread.
    /// So the window is made key now, and once more if another app activates within 1 s. Later activations are left alone,
    /// so a Cmd-Tab soon after isn't undone.
    static func keepKey(_ window: NSWindow) {
        makeKey(window)
        stopObserving()
        generation += 1
        let current = generation
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main,
        ) { notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != myPid else { return }
            MainActor.assumeIsolated {
                makeKey(window)
                stopObserving()
            }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            if generation == current { stopObserving() }
        }
    }

    private static func makeKey(_ window: NSWindow) {
        guard NSApp.keyWindow !== window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private static func stopObserving() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }
}
