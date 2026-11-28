import AppKit
import Common
import SwiftUI

public let settingsWindowId = "\(aeroSpaceAppName).settings"

@MainActor
public func getSettingsWindow() -> some Scene {
    // SwiftUI.Window, because Kafel has its own Window class
    SwiftUI.Window("\(aeroSpaceAppName) Settings", id: settingsWindowId) {
        SettingsView(model: .shared)
            .onAppear {
                // Without it, windows of a menu bar app can't receive keyboard input
                NSApp.setActivationPolicy(.accessory)
                NSApp.activate(ignoringOtherApps: true)
            }
    }
    .defaultSize(width: 820, height: 600)
}

struct SettingsButton: View {
    @Environment(\.openWindow) private var openWindow: OpenWindowAction

    var body: some View {
        Button("Settings…") {
            openWindow(id: settingsWindowId)
            NSApp.activate(ignoringOtherApps: true)
        }.keyboardShortcut(",", modifiers: .command)
    }
}

enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, gaps

    var id: String { rawValue }

    var title: String {
        switch self {
            case .general: "General"
            case .gaps: "Gaps"
        }
    }

    var icon: String {
        switch self {
            case .general: "gearshape"
            case .gaps: "square.split.2x2"
        }
    }

    var searchTerms: String {
        switch self {
            case .general: ""
            case .gaps: "gaps gap inner outer spacing margin padding monitor screen edge"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @State private var category: SettingsCategory? = .general
    @State private var query = ""

    var body: some View {
        NavigationSplitView {
            List(SettingsCategory.allCases, selection: $category) { category in
                Label(category.title, systemImage: category.icon).tag(category)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
        } detail: {
            VStack(spacing: 0) {
                if let errorMessage = model.errorMessage {
                    ErrorBanner(message: errorMessage) { model.errorMessage = nil }
                }
                Form {
                    if query.isEmpty {
                        switch category ?? .general {
                            case .general: generalSection(GeneralSetting.all)
                            case .gaps: GapsSection(model: model)
                        }
                    } else {
                        searchResults
                    }
                }
                .formStyle(.grouped)
                Divider()
                footer
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search settings")
        .onAppear { model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in model.refresh() }
    }

    @ViewBuilder
    private var searchResults: some View {
        let matchingGeneral = GeneralSetting.all.filter { $0.matches(query) }
        let gapsMatch = SettingsCategory.gaps.searchTerms.localizedCaseInsensitiveContains(query) ||
            GapField.allCases.contains { $0.title.localizedCaseInsensitiveContains(query) }
        if !matchingGeneral.isEmpty {
            generalSection(matchingGeneral)
        }
        if gapsMatch {
            GapsSection(model: model)
        }
        if matchingGeneral.isEmpty && !gapsMatch {
            Text("No settings match '\(query)'").foregroundStyle(.secondary)
        }
    }

    private func generalSection(_ settings: [GeneralSetting]) -> some View {
        Section("General") {
            ForEach(settings) { setting in
                SettingRow(setting: setting, model: model)
            }
        }
    }

    private var footer: some View {
        HStack {
            Text(model.configFileUrl.map { "Saved to \($0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))" } ?? "No config file yet. It's created on the first change.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button("Open config file") { model.openConfigFile() }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

struct GeneralSetting: Identifiable {
    enum Control {
        case toggle(KeyPath<Config, Bool>)
        case number(KeyPath<Config, Int>)
        case choice([String], (Config) -> String)
    }

    let key: String
    let title: String
    let description: String
    let control: Control

    var id: String { key }
    var path: [String] { [key] }

    func matches(_ query: String) -> Bool {
        [key, title, description].contains { $0.localizedCaseInsensitiveContains(query) }
    }

    @MainActor static let all: [GeneralSetting] = [
        GeneralSetting(
            key: "start-at-login",
            title: "Start at login",
            description: "Open \(aeroSpaceAppName) when you log in to your Mac.",
            control: .toggle(\.startAtLogin),
        ),
        GeneralSetting(
            key: "auto-reload-config",
            title: "Reload config automatically",
            description: "Apply changes as soon as the config file is saved in an editor.",
            control: .toggle(\.autoReloadConfig),
        ),
        GeneralSetting(
            key: "default-root-container-layout",
            title: "Default layout",
            description: "Layout of new workspaces.",
            control: .choice(Layout.allCases.map(\.rawValue), { $0.defaultRootContainerLayout.rawValue }),
        ),
        GeneralSetting(
            key: "default-root-container-orientation",
            title: "Default orientation",
            description: "'auto' tiles side by side on wide monitors and top to bottom on tall ones.",
            control: .choice(DefaultContainerOrientation.allCases.map(\.rawValue), { $0.defaultRootContainerOrientation.rawValue }),
        ),
        GeneralSetting(
            key: "accordion-padding",
            title: "Accordion padding",
            description: "How much of the hidden windows peeks out in the accordion layout, in points. 0 turns it off.",
            control: .number(\.accordionPadding),
        ),
        GeneralSetting(
            key: "enable-normalization-flatten-containers",
            title: "Flatten nested containers",
            description: "Remove containers that hold only one child.",
            control: .toggle(\.enableNormalizationFlattenContainers),
        ),
        GeneralSetting(
            key: "enable-normalization-opposite-orientation-for-nested-containers",
            title: "Alternate orientation of nested containers",
            description: "A container inside a horizontal one is vertical, and the other way around.",
            control: .toggle(\.enableNormalizationOppositeOrientationForNestedContainers),
        ),
        GeneralSetting(
            key: "automatically-unhide-macos-hidden-apps",
            title: "Unhide hidden apps",
            description: "Show apps again right after they're hidden with ⌘H.",
            control: .toggle(\.automaticallyUnhideMacosHiddenApps),
        ),
    ]
}

private struct SettingRow: View {
    let setting: GeneralSetting
    @ObservedObject var model: SettingsModel

    var body: some View {
        LabeledContent {
            control
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(setting.title)
                Text(setting.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(setting.key)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private var control: some View {
        switch setting.control {
            case .toggle(let keyPath):
                Toggle("", isOn: Binding(
                    get: { model.fileConfig[keyPath: keyPath] },
                    set: { model.set(setting.path, literal: $0 ? "true" : "false") },
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            case .number(let keyPath):
                TextField("", value: Binding(
                    get: { model.fileConfig[keyPath: keyPath] },
                    set: { model.set(setting.path, literal: String(max(0, $0))) },
                ), format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 70)
                .labelsHidden()
                .id(model.revision)
            case .choice(let options, let getter):
                Picker("", selection: Binding(
                    get: { getter(model.fileConfig) },
                    set: { model.set(setting.path, literal: tomlStringLiteral($0)) },
                )) {
                    ForEach(options, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
        }
    }
}

private struct GapsSection: View {
    @ObservedObject var model: SettingsModel
    @State private var addedMonitors: [String] = []
    @State private var newMonitor = ""

    private var monitors: [String] {
        var result: [String] = []
        for field in GapField.allCases {
            for rule in field.value(in: model.fileConfig.gaps).monitorRules where !result.contains(rule.description.configValue) {
                result.append(rule.description.configValue)
            }
        }
        return result + addedMonitors.filter { !result.contains($0) }
    }

    var body: some View {
        Section {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("")
                    Text("Default").font(.caption.bold())
                    ForEach(monitors, id: \.self) { monitor in
                        HStack(spacing: 4) {
                            Text(monitor).font(.caption.bold()).lineLimit(1)
                            Button { removeMonitor(monitor) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help("Use the default gaps on this monitor")
                        }
                    }
                }
                ForEach(GapField.allCases) { field in
                    let value = field.value(in: model.fileConfig.gaps)
                    GridRow {
                        Text(field.title)
                        gapCell(value: value.defaultValue, placeholder: "0") { newValue in
                            model.set([SettingEdit(path: field.path) { field.value(in: $0.gaps).withDefault(newValue ?? 0).tomlLiteral }])
                        }
                        ForEach(monitors, id: \.self) { monitor in
                            gapCell(value: value.value(forMonitor: monitor), placeholder: String(value.defaultValue)) { newValue in
                                model.set([SettingEdit(path: field.path) { field.value(in: $0.gaps).withValue(newValue, forMonitor: monitor).tomlLiteral }])
                            }
                        }
                    }
                }
            }
            HStack {
                TextField("Monitor name or pattern", text: $newMonitor)
                    .onSubmit(addMonitor)
                    .frame(maxWidth: 220)
                Menu("Connected monitors") {
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { name in
                        Button(name) {
                            newMonitor = NSRegularExpression.escapedPattern(for: name)
                            addMonitor()
                        }
                    }
                }
                .fixedSize()
                Button("Add monitor", action: addMonitor)
                    .disabled(newMonitor.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Gaps")
        } footer: {
            Text("Gaps are in points. A monitor column overrides the default on monitors whose name matches the pattern (case-insensitive). An empty cell uses the default.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func gapCell(value: Int?, placeholder: String, onCommit: @escaping (Int?) -> Void) -> some View {
        TextField(placeholder, value: Binding(get: { value }, set: { onCommit($0.map { max(0, $0) }) }), format: .number)
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 60)
            .id(model.revision)
    }

    private func addMonitor() {
        let monitor = newMonitor.trimmingCharacters(in: .whitespaces)
        guard !monitor.isEmpty else { return }
        guard (try? parseMonitorDescription(monitor).get()) != nil else {
            model.errorMessage = "'\(monitor)' isn't a valid monitor pattern"
            return
        }
        if !monitors.contains(monitor) {
            addedMonitors.append(monitor)
        }
        newMonitor = ""
    }

    private func removeMonitor(_ monitor: String) {
        addedMonitors.removeAll { $0 == monitor }
        model.set(GapField.allCases.map { field in
            SettingEdit(path: field.path) { config in
                let value = field.value(in: config.gaps)
                return value.value(forMonitor: monitor) == nil ? nil : value.withValue(nil, forMonitor: monitor).tomlLiteral
            }
        })
    }
}

private struct ErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text(message)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", action: onDismiss)
        }
        .padding(12)
        .background(.yellow.opacity(0.12))
    }
}
