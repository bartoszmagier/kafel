import AppKit
import Common

/// Reads settings from the config file and writes changes back to it. The file is the source of truth,
/// so the window shows what's in the file even if the last config reload failed.
@MainActor
final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()

    @Published private(set) var fileConfig: Config = defaultConfig
    @Published private(set) var windowRules = WindowRules()
    @Published private(set) var configFileUrl: URL? = nil
    @Published var errorMessage: String? = nil
    /// Windows Apply can reach, by bundle ID
    @Published private(set) var openWindowCounts: [String: Int] = [:]
    /// Apps with a window Kafel manages, minimized ones included
    @Published private(set) var managedBundleIds: Set<String> = []
    @Published private(set) var isKafelEnabledNow = true
    /// One Apply to Open Windows at a time
    @Published private(set) var isApplying = false
    /// The result line of the last Apply, by bundle ID
    @Published private(set) var applyStatus: [String: String] = [:]
    /// nil doesn't reload the config after a write
    lazy var reloadAfterSaving: (@MainActor () async -> ReloadOutcome)? = { [weak self] in
        await reloadConfigFromSettings(forceConfigUrl: self?.configFileOverride)
    }
    var allWindows: @MainActor () -> [Window] = { MacWindow.allWindows }
    var isKafelEnabled: @MainActor () -> Bool = { TrayMenuModel.shared.isEnabled }
    var runCommandSession: @MainActor (_ body: @MainActor () async -> RulesRun) async -> CommandSessionOutcome = runCommandsKeepingSettingsKey
    /// Edits this file instead of the one Kafel finds on its own
    var configFileOverride: URL? = nil
    /// The display name of an installed or running app
    var appName: (String) -> String? = { AppCatalog.shared.name(of: $0) }

    /// The last reload a write started. Each one waits for the one before, so their outcomes arrive in order
    private var pendingReload: Task<ReloadOutcome, Never>? = nil

    func refresh() {
        countWindows()
        isKafelEnabledNow = isKafelEnabled()
        configFileUrl = configFileOverride ?? findCustomConfigUrl().urlOrNil
        guard let configFileUrl, let text = try? String(contentsOf: configFileUrl, encoding: .utf8) else {
            fileConfig = defaultConfig
            windowRules = .read(text: nil, config: defaultConfig, errors: [], appName: appName)
            return
        }
        let result = parseConfig(text)
        fileConfig = result.config
        windowRules = .read(text: text, config: result.config, errors: result.errors, appName: appName)
    }

    /// Bumped on every edit, so controls re-read the file even when an edit was rejected
    @Published private(set) var revision = 0

    func set(_ path: [String], literal: String) {
        set([SettingEdit(path: path, literal: { _ in literal })])
    }

    /// Applies all edits in one write, so the config is reloaded only once.
    /// Literals are computed from the file as it is right now, so edits made in an editor meanwhile aren't overwritten.
    func set(_ edits: [SettingEdit]) {
        write { oldText, oldResult in
            // The parser drops values it can't read, so rewriting such a key from the parsed config would lose them
            if let error = oldResult.errors.first(where: { error in edits.contains { error.backtrace.isAtOrBelow($0.path) } }) {
                throw SettingsWriteError("Fix this in the config file first, otherwise the change would drop it:\n" + error.description(.error))
            }
            var editor = TomlTextEditor(oldText)
            var changes: [(path: [String], value: OrderedJson?)] = []
            for edit in edits {
                if let literal = edit.literal(oldResult.config) {
                    try editor.set(edit.path, literal: literal)
                    changes.append((edit.path, decodedTomlLiteral(literal)))
                }
            }
            return CheckedEdit(text: editor.text) { data in
                for change in changes {
                    data.setValue(change.value ?? .null, at: change.path) // TOML has no null, so an unreadable literal fails the check
                }
            }
        }
    }

    /// Rewrites the app's main rule, or appends one when the app has none
    func setAppRule(_ group: AppRuleGroup, to action: RuleAction) {
        guard writeRefusal(action) == nil else { return }
        guard let main = group.main else {
            appendMainRule(appId: group.appId, action: action, title: group.title, refusingAnyRule: false)
            return
        }
        guard main.editAction != nil else { return }
        write(staleMessage: changedMessage(group.title)) { oldText, _ in
            var editor = TomlTextEditor(oldText)
            try editor.rewriteString(arrayTable: [windowRulesKey], index: main.index, key: ["run"], to: action.command, expecting: main.text.snapshot)
            return CheckedEdit(text: editor.text) { data in
                data.updateArray(windowRulesKey) { rules in
                    guard rules.indices.contains(main.index), var rule = rules[main.index].asDictOrNil else { return }
                    rule["run"] = rule["run"]?.asArrayOrNil == nil ? .string(action.command) : .array([.string(action.command)])
                    rules[main.index] = .dict(rule)
                }
            }
        }
    }

    /// Appends a main rule for an app that has no rules yet. Returns whether it was written
    @discardableResult
    func addAppRule(appId: String, action: RuleAction) -> Bool {
        let appId = appId.trimmingCharacters(in: .whitespaces)
        guard isValidBundleId(appId) else {
            errorMessage = "A bundle ID uses letters, numbers, hyphens and dots, like com.apple.Safari."
            return false
        }
        if let refusal = writeRefusal(action) {
            errorMessage = refusal
            return false
        }
        return appendMainRule(appId: appId, action: action, title: appName(appId) ?? appId, refusingAnyRule: true)
    }

    func deleteAppRule(_ group: AppRuleGroup) {
        guard let main = group.main, main.editAction != nil else { return }
        write(staleMessage: changedMessage(group.title)) { oldText, _ in
            var editor = TomlTextEditor(oldText)
            try editor.deleteArrayTableBlock([windowRulesKey], index: main.index, expecting: main.text.snapshot)
            return CheckedEdit(text: editor.text) { data in
                data.updateArray(windowRulesKey) { rules in
                    if rules.indices.contains(main.index) { rules.remove(at: main.index) }
                }
            }
        }
    }

    @discardableResult
    private func appendMainRule(appId: String, action: RuleAction, title: String, refusingAnyRule: Bool) -> Bool {
        write(staleMessage: changedMessage(title)) { oldText, oldResult in
            let existing = WindowRules.read(text: oldText, config: oldResult.config, errors: oldResult.errors, appName: { _ in nil }).group(forAppId: appId)
            if refusingAnyRule ? existing != nil : existing?.main != nil {
                throw TomlEditError.stale
            }
            var editor = TomlTextEditor(oldText)
            try editor.appendArrayTableBlock([windowRulesKey], entries: [(["if", "app-id"], appId), (["run"], action.command)])
            return CheckedEdit(text: editor.text) { data in
                data.updateArray(windowRulesKey) { rules in
                    rules.append(.dict(["if": .dict(["app-id": .string(appId)]), "run": .string(action.command)]))
                }
            }
        }
    }

    private func writeRefusal(_ action: RuleAction) -> String? {
        guard case .workspace(let name) = action else { return nil }
        switch checkWorkspaceName(name) {
            case .valid(name): return nil
            case .invalid(let message): return message
            case .valid, .empty: return invalidWorkspaceNameMessage
        }
    }

    private func changedMessage(_ title: String) -> String {
        "The rule for \(title) changed in your config file since this window showed it, so nothing was saved. Check it and try again."
    }

    /// Writes only when the edit adds no parser errors and changes exactly the data it means to (A9)
    @discardableResult
    private func write(staleMessage: String = "", _ makeEdit: (String, ParseConfigResult) throws -> CheckedEdit) -> Bool {
        revision += 1
        defer { refresh() }
        guard let url = (configFileOverride ?? customConfigUrlCreatingIfNeeded())?.resolvingSymlinksInPath() else {
            errorMessage = "There are several config files (~/.kafel.toml and ~/.config/kafel/kafel.toml). Keep only one of them."
            return false
        }
        do {
            let oldText = try String(contentsOf: url, encoding: .utf8)
            let oldResult = parseConfig(oldText)
            let edit = try makeEdit(oldText, oldResult)
            let newResult = parseConfig(edit.text)
            let introducedErrors = introducedConfigErrors(old: oldResult.errors, new: newResult.errors)
            if !introducedErrors.isEmpty {
                errorMessage = "The change wasn't saved, because it makes the config invalid:\n" + introducedErrors.joined(separator: "\n")
                return false
            }
            guard tomlEditKeepsEverythingElse(old: oldText, new: edit.text, change: edit.change) else {
                errorMessage = "The change wasn't saved, because your config file didn't read back as expected. The file is unchanged."
                return false
            }
            try edit.text.write(to: url, atomically: true, encoding: .utf8)
            errorMessage = nil
            applyStatus = [:]
            reloadConfig(after: newResult)
            return true
        } catch let error as SettingsWriteError {
            errorMessage = error.message
        } catch TomlEditError.stale {
            errorMessage = staleMessage
        } catch let error as TomlEditError {
            errorMessage = "Can't change this setting here: \(error.description)"
        } catch {
            errorMessage = "Can't write \(url.path): \(error.localizedDescription)"
        }
        return false
    }

    func openConfigFile() {
        guard let url = customConfigUrlCreatingIfNeeded() else { return }
        url.open(with: getTextEditorToOpenConfig())
    }

    private func reloadConfig(after result: ParseConfigResult) {
        guard let reload = reloadAfterSaving else { return }
        if result.allowReloadConfig {
            enqueueReload(reload)
        } else {
            let refusal = ReloadOutcome.refused(.blockingErrors(result.errors.filter(\.preventConfigReload).map { $0.description(.error) }.joined(separator: "\n")))
            enqueueReload { refusal }
        }
    }

    private func enqueueReload(_ reload: @escaping @MainActor () async -> ReloadOutcome) {
        let previous = pendingReload
        pendingReload = Task {
            _ = await previous?.value
            return await reload()
        }
    }

    /// The outcome of the last reload. One refused while Kafel was disabled is retried once Kafel is enabled again
    private func currentReloadOutcome() async -> ReloadOutcome {
        let outcome = await pendingReload?.value ?? .applied
        guard case .refused(.kafelDisabled) = outcome, isKafelEnabled(), let reload = reloadAfterSaving else { return outcome }
        enqueueReload(reload)
        return await pendingReload?.value ?? .applied
    }

    func applyAvailability(for group: AppRuleGroup) -> (isEnabled: Bool, help: String) {
        if !isKafelEnabledNow { return (false, "\(aeroSpaceAppName) is disabled") }
        if openWindowCounts[group.appId, default: 0] == 0 {
            return (false, managedBundleIds.contains(group.appId) ? "\(group.title)'s windows are all minimized" : "\(group.title) has no open windows")
        }
        return (!isApplying, Self.applyHelp(group.title))
    }

    private static let applyHelp = { (title: String) in
        "Run your rules on \(title)'s open windows now, as if they had just opened. If a window lands on a workspace that has a preset, the preset rearranges every window there."
    }

    /// Runs all window rules on the app's open windows, as if they had just opened (A10)
    func applyRules(to group: AppRuleGroup) async {
        guard !isApplying else { return }
        isApplying = true
        defer { isApplying = false }
        applyStatus[group.appId] = nil
        let failure = { (message: String) in "Couldn't apply your rules to \(group.title)'s open windows: \(message)" }
        if case .refused(let reason) = await currentReloadOutcome() {
            errorMessage = failure(reason.message)
            return
        }
        let outcome = await runCommandSession { [allWindows] in
            await runWindowRules(on: openWindows(of: group.appId, in: allWindows()))
        }
        switch outcome {
            case .refused(let message):
                errorMessage = failure(message)
            case .ran(let run):
                applyStatus[group.appId] = switch run.windowCount {
                    case 0: "No open windows to apply to."
                    case 1: "Applied to 1 open window."
                    default: "Applied to \(run.windowCount) open windows."
                }
                if !run.errors.isEmpty { errorMessage = failure(run.errors.joined(separator: "\n")) }
        }
        countWindows()
    }

    private func countWindows() {
        let windows = allWindows()
        openWindowCounts = AppBundle.openWindowCounts(windows)
        managedBundleIds = ruleManagedBundleIds(windows)
    }

    func clearApplyStatus() {
        applyStatus = [:]
    }
}

enum ReloadOutcome {
    case applied
    case refused(RefusalReason)
}

enum RefusalReason {
    case kafelDisabled
    case blockingErrors(String)
    case failed(String)

    var message: String {
        switch self {
            case .kafelDisabled: "\(aeroSpaceAppName) is disabled"
            case .blockingErrors(let message), .failed(let message): message
        }
    }
}

private struct CheckedEdit {
    let text: String
    /// Applies the intended change to the decoded old file
    let change: (inout OrderedJson.JsonDict) -> Void
}

private struct SettingsWriteError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

struct SettingEdit {
    let path: [String]
    /// nil leaves the key as it is
    let literal: (Config) -> String?
}

extension ConfigBacktrace {
    func isAtOrBelow(_ path: [String]) -> Bool {
        let key = path.joined(separator: ".")
        return description == key || description.hasPrefix(key + ".") || description.hasPrefix(key + "[")
    }
}

enum GapField: String, CaseIterable, Identifiable {
    case innerHorizontal, innerVertical, outerLeft, outerRight, outerTop, outerBottom

    var id: String { rawValue }

    var path: [String] {
        switch self {
            case .innerHorizontal: ["gaps", "inner", "horizontal"]
            case .innerVertical: ["gaps", "inner", "vertical"]
            case .outerLeft: ["gaps", "outer", "left"]
            case .outerRight: ["gaps", "outer", "right"]
            case .outerTop: ["gaps", "outer", "top"]
            case .outerBottom: ["gaps", "outer", "bottom"]
        }
    }

    var title: String {
        switch self {
            case .innerHorizontal: "Between windows, horizontally"
            case .innerVertical: "Between windows, vertically"
            case .outerLeft: "Screen edge, left"
            case .outerRight: "Screen edge, right"
            case .outerTop: "Screen edge, top"
            case .outerBottom: "Screen edge, bottom"
        }
    }

    func value(in gaps: Gaps) -> DynamicConfigValue<Int> {
        switch self {
            case .innerHorizontal: gaps.inner.horizontal
            case .innerVertical: gaps.inner.vertical
            case .outerLeft: gaps.outer.left
            case .outerRight: gaps.outer.right
            case .outerTop: gaps.outer.top
            case .outerBottom: gaps.outer.bottom
        }
    }
}

extension DynamicConfigValue<Int> {
    var defaultValue: Int {
        switch self {
            case .constant(let value): value
            case .perMonitor(_, let defaultValue): defaultValue
        }
    }

    var monitorRules: [PerMonitorValue<Int>] {
        switch self {
            case .constant: []
            case .perMonitor(let rules, _): rules
        }
    }

    func value(forMonitor monitor: String) -> Int? {
        monitorRules.first { $0.description.configValue == monitor }?.value
    }

    func withDefault(_ value: Int) -> Self {
        Self.from(rules: monitorRules, default: value)
    }

    /// nil removes the monitor's own value, so the default applies to it
    func withValue(_ value: Int?, forMonitor monitor: String) -> Self {
        var rules = monitorRules
        let existingIndex = rules.firstIndex { $0.description.configValue == monitor }
        switch (value, existingIndex) {
            case (nil, let index?):
                rules.remove(at: index)
            case (let value?, let index?):
                rules[index] = PerMonitorValue(description: rules[index].description, value: value)
            case (let value?, nil):
                guard let description = try? parseMonitorDescription(monitor).get() else { return self }
                rules.append(PerMonitorValue(description: description, value: value))
            case (nil, nil):
                break
        }
        return Self.from(rules: rules, default: defaultValue)
    }

    var tomlLiteral: String {
        switch self {
            case .constant(let value):
                return String(value)
            case .perMonitor(let rules, let defaultValue):
                let ruleLiterals = rules.map { "{ monitor.\(tomlQuotedKey($0.description.configValue)) = \($0.value) }" }
                return "[" + (ruleLiterals + [String(defaultValue)]).joined(separator: ", ") + "]"
        }
    }

    private static func from(rules: [PerMonitorValue<Int>], default defaultValue: Int) -> Self {
        rules.isEmpty ? .constant(defaultValue) : .perMonitor(rules, default: defaultValue)
    }
}

extension MonitorDescription {
    /// The monitor as written in the config, e.g. `main` or `built-in`
    var configValue: String {
        switch self {
            case .sequenceNumber(let number): String(number)
            case .main: "main"
            case .secondary: "secondary"
            case .pattern(let regex): regex.origin
        }
    }
}
