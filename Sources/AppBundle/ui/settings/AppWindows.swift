import Common

/// The windows Kafel runs window rules on when they open.
/// Mirrors the parent cases of upstream `tryOnWindowDetected`, which is left untouched (A1).
func isRuleManagedWindow(_ window: Window) -> Bool {
    switch window.windowParentCases {
        case .tilingContainer, .floatingWindowsContainer, .macosMinimizedWindowsContainer,
             .macosFullscreenWindowsContainer, .macosHiddenAppsWindowsContainer: true
        case .macosPopupWindowsContainer, .unbound: false
    }
}

func ruleManagedBundleIds(_ windows: [Window]) -> Set<String> {
    Set(windows.filter(isRuleManagedWindow).compactMap(\.app.rawAppBundleId))
}

/// The windows Apply to Open Windows runs the rules on. Unlike `tryOnWindowDetected`, it skips minimized windows:
/// they have no monitor, so `run-callback --window-id` refuses them.
private func isApplyTarget(_ window: Window) -> Bool {
    if case .macosMinimizedWindowsContainer = window.windowParentCases { return false }
    return isRuleManagedWindow(window)
}

func openWindowCounts(_ windows: [Window]) -> [String: Int] {
    windows.filter(isApplyTarget).reduce(into: [:]) { counts, window in
        if let appId = window.app.rawAppBundleId { counts[appId, default: 0] += 1 }
    }
}

func openWindows(of appId: String, in windows: [Window]) -> [Window] {
    windows.filter { isApplyTarget($0) && $0.app.rawAppBundleId == appId }
}

struct RulesRun {
    let windowCount: Int
    let errors: [String]
}

/// Runs `run-callback --window-id <id> on-window-detected` on each window, as a window that just opened (A3)
@MainActor
func runWindowRules(on windows: [Window]) async -> RulesRun {
    var errors: [String] = []
    for window in windows {
        guard case .cmd(let command) = parseCommand(["run-callback", "--window-id", String(window.windowId), "on-window-detected"]) else {
            let message = "Couldn't start the rules for one of its windows."
            if !errors.contains(message) { errors.append(message) }
            continue
        }
        let result = await command.run(.defaultEnv, .emptyStdin)
        // Upstream's `Int32ExitCode.succ` is 2, so a window that no rule matches also exits with 2, without a message.
        // Only failures that say why are reported
        if result.exitCode.rawValue != 0 {
            for line in result.stderr where !errors.contains(line) {
                errors.append(line)
            }
        }
    }
    return RulesRun(windowCount: windows.count, errors: errors)
}
