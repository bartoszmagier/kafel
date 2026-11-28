import AppKit
import Common

/// Reads settings from the config file and writes changes back to it. The file is the source of truth,
/// so the window shows what's in the file even if the last config reload failed.
@MainActor
final class SettingsModel: ObservableObject {
    static let shared = SettingsModel()

    @Published private(set) var fileConfig: Config = defaultConfig
    @Published private(set) var configFileUrl: URL? = nil
    @Published var errorMessage: String? = nil
    var reloadsConfigAfterSaving = true
    /// Edits this file instead of the one Kafel finds on its own
    var configFileOverride: URL? = nil

    func refresh() {
        configFileUrl = configFileOverride ?? findCustomConfigUrl().urlOrNil
        guard let configFileUrl, let text = try? String(contentsOf: configFileUrl, encoding: .utf8) else {
            fileConfig = defaultConfig
            return
        }
        fileConfig = parseConfig(text).config
    }

    /// Bumped on every edit, so controls re-read the file even when an edit was rejected
    @Published private(set) var revision = 0

    func set(_ path: [String], literal: String) {
        set([SettingEdit(path: path, literal: { _ in literal })])
    }

    /// Applies all edits in one write, so the config is reloaded only once.
    /// Literals are computed from the file as it is right now, so edits made in an editor meanwhile aren't overwritten.
    func set(_ edits: [SettingEdit]) {
        revision += 1
        defer { refresh() }
        guard let url = (configFileOverride ?? customConfigUrlCreatingIfNeeded())?.resolvingSymlinksInPath() else {
            errorMessage = "There are several config files (~/.kafel.toml and ~/.config/kafel/kafel.toml). Keep only one of them."
            return
        }
        do {
            let oldText = try String(contentsOf: url, encoding: .utf8)
            let oldResult = parseConfig(oldText)
            // The parser drops values it can't read, so rewriting such a key from the parsed config would lose them
            if let error = oldResult.errors.first(where: { error in edits.contains { error.backtrace.isAtOrBelow($0.path) } }) {
                errorMessage = "Fix this in the config file first, otherwise the change would drop it:\n" + error.description(.error)
                return
            }
            var editor = TomlTextEditor(oldText)
            for edit in edits {
                if let literal = edit.literal(oldResult.config) {
                    try editor.set(edit.path, literal: literal)
                }
            }
            let oldErrors = Set(oldResult.errors.map { $0.description(.error) })
            let introducedErrors = parseConfig(editor.text).errors.map { $0.description(.error) }.filter { !oldErrors.contains($0) }
            if !introducedErrors.isEmpty {
                errorMessage = "The change wasn't saved, because it makes the config invalid:\n" + introducedErrors.joined(separator: "\n")
                return
            }
            try editor.text.write(to: url, atomically: true, encoding: .utf8)
            errorMessage = nil
            reloadConfig()
        } catch let error as TomlEditError {
            errorMessage = "Can't change this setting here: \(error.description)"
        } catch {
            errorMessage = "Can't write \(url.path): \(error.localizedDescription)"
        }
    }

    func openConfigFile() {
        guard let url = customConfigUrlCreatingIfNeeded() else { return }
        url.open(with: getTextEditorToOpenConfig())
    }

    private func reloadConfig() {
        guard reloadsConfigAfterSaving, let token: RunSessionGuard = .isServerEnabled else { return }
        Task.startUnstructured {
            try await runLightSession(.menuBarButton, token) {
                _ = await reloadConfig_nonCancellable()
            }
        }
    }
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
