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
    case general, gaps, apps

    var id: String { rawValue }

    var title: String {
        switch self {
            case .general: "General"
            case .gaps: "Gaps"
            case .apps: "Apps"
        }
    }

    var icon: String {
        switch self {
            case .general: "gearshape"
            case .gaps: "square.split.2x2"
            case .apps: "macwindow.on.rectangle"
        }
    }

    var searchTerms: String {
        switch self {
            case .general: ""
            case .gaps: "gaps gap inner outer spacing margin padding monitor screen edge"
            case .apps: "apps window rules on-window-detected"
        }
    }

    /// A query names the category when one of its terms starts with it. Shorter queries are names of workspaces or keys
    func isNamed(by query: String) -> Bool {
        query.count >= 3 && searchTerms.split(separator: " ").contains { $0.lowercased().hasPrefix(query.lowercased()) }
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
            SettingsDetail(model: model, category: category ?? .general, query: query)
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search settings")
        .onAppear { model.refresh() }
        .onDisappear { model.clearApplyStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in model.refresh() }
    }
}

private struct SettingsDetail: View {
    @ObservedObject var model: SettingsModel
    let category: SettingsCategory
    let query: String
    @State private var addsApp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion: Bool

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                if let errorMessage = model.errorMessage {
                    Section {
                        ErrorRow(message: errorMessage) { model.errorMessage = nil }
                    }
                }
                if query.isEmpty {
                    switch category {
                        case .general: generalSections(GeneralSetting.all)
                        case .gaps: GapsSection(model: model)
                        case .apps: AppsSections(model: model, apps: model.windowRules.apps, others: model.windowRules.others, isSearch: false) { addsApp = true }
                    }
                } else {
                    searchResults
                }
            }
            .formStyle(.grouped)
            .sheet(isPresented: $addsApp) {
                AddAppSheet(model: model, isPresented: $addsApp) { appId in
                    DispatchQueue.main.async {
                        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(appId, anchor: .center) }
                    }
                }
            }
        }
        .onChange(of: category) { _ in model.clearApplyStatus() }
        .navigationTitle(query.isEmpty ? category.title : "Search")
        .navigationSubtitle(configFileDescription)
        .toolbar {
            if category == .apps {
                ToolbarItem(placement: .primaryAction) {
                    Button { addsApp = true } label: {
                        Label("Add App…", systemImage: "plus")
                    }
                    .keyboardShortcut("n", modifiers: .command)
                    .help("Add a rule for an app")
                    .disabled(!model.windowRules.canAddRules)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { model.openConfigFile() } label: {
                    Label("Open Config File…", systemImage: "doc.text")
                }
                .help("Open the config file in your text editor")
            }
        }
    }

    private var configFileDescription: String {
        model.configFileUrl.map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
            ?? "No config file yet. It's created on the first change."
    }

    @ViewBuilder
    private var searchResults: some View {
        let matchingGeneral = GeneralSetting.all.filter { $0.matches(query) }
        let gapsMatch = SettingsCategory.gaps.searchTerms.localizedCaseInsensitiveContains(query) ||
            GapField.allCases.contains { $0.title.localizedCaseInsensitiveContains(query) }
        let (matchingApps, matchingOthers) = model.windowRules.matching(query)
        generalSections(matchingGeneral)
        if gapsMatch {
            GapsSection(model: model)
        }
        if !matchingApps.isEmpty || !matchingOthers.isEmpty {
            AppsSections(model: model, apps: matchingApps, others: matchingOthers, isSearch: true) { addsApp = true }
        }
        if matchingGeneral.isEmpty && !gapsMatch && matchingApps.isEmpty && matchingOthers.isEmpty {
            Text("No settings match “\(query)”").foregroundStyle(.secondary)
        }
    }

    private func generalSections(_ settings: [GeneralSetting]) -> some View {
        ForEach(GeneralSetting.Group.allCases) { group in
            let settingsInGroup = settings.filter { $0.group == group }
            if !settingsInGroup.isEmpty {
                Section(group.title) {
                    ForEach(settingsInGroup) { setting in
                        SettingRow(setting: setting, model: model)
                    }
                }
            }
        }
    }
}

struct GeneralSetting: Identifiable {
    enum Group: CaseIterable, Identifiable {
        case app, layout, normalization

        var id: Self { self }

        var title: String {
            switch self {
                case .app: aeroSpaceAppName
                case .layout: "Layout"
                case .normalization: "Normalization"
            }
        }
    }

    enum Control {
        case toggle(KeyPath<Config, Bool>)
        case number(KeyPath<Config, Int>)
        case choice([(value: String, title: String)], (Config) -> String)
    }

    let key: String
    let title: String
    let description: String
    let group: Group
    let control: Control

    var id: String { key }
    var path: [String] { [key] }

    func matches(_ query: String) -> Bool {
        [key, title, description].contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func tomlLiteral(in config: Config) -> String {
        switch control {
            case .toggle(let keyPath): config[keyPath: keyPath] ? "true" : "false"
            case .number(let keyPath): String(config[keyPath: keyPath])
            case .choice(_, let getter): tomlStringLiteral(getter(config))
        }
    }

    @MainActor static let all: [GeneralSetting] = [
        GeneralSetting(
            key: "start-at-login",
            title: "Start at login",
            description: "Open \(aeroSpaceAppName) when you log in to your Mac.",
            group: .app,
            control: .toggle(\.startAtLogin),
        ),
        GeneralSetting(
            key: "auto-reload-config",
            title: "Reload config automatically",
            description: "Apply changes as soon as the config file is saved in an editor.",
            group: .app,
            control: .toggle(\.autoReloadConfig),
        ),
        GeneralSetting(
            key: "automatically-unhide-macos-hidden-apps",
            title: "Unhide hidden apps",
            description: "Show apps again right after they're hidden with ⌘H.",
            group: .app,
            control: .toggle(\.automaticallyUnhideMacosHiddenApps),
        ),
        GeneralSetting(
            key: "default-root-container-layout",
            title: "Default layout",
            description: "Layout of new workspaces.",
            group: .layout,
            control: .choice(Layout.allCases.map { ($0.rawValue, $0.title) }, { $0.defaultRootContainerLayout.rawValue }),
        ),
        GeneralSetting(
            key: "default-root-container-orientation",
            title: "Default orientation",
            description: "Automatic tiles side by side on wide monitors and top to bottom on tall ones.",
            group: .layout,
            control: .choice(DefaultContainerOrientation.allCases.map { ($0.rawValue, $0.title) }, { $0.defaultRootContainerOrientation.rawValue }),
        ),
        GeneralSetting(
            key: "accordion-padding",
            title: "Accordion padding",
            description: "How much of the hidden windows peeks out in the accordion layout, in points. 0 turns it off.",
            group: .layout,
            control: .number(\.accordionPadding),
        ),
        GeneralSetting(
            key: "enable-normalization-flatten-containers",
            title: "Flatten nested containers",
            description: "Remove containers that hold only one child.",
            group: .normalization,
            control: .toggle(\.enableNormalizationFlattenContainers),
        ),
        GeneralSetting(
            key: "enable-normalization-opposite-orientation-for-nested-containers",
            title: "Alternate orientation of nested containers",
            description: "A container inside a horizontal one is vertical, and the other way around.",
            group: .normalization,
            control: .toggle(\.enableNormalizationOppositeOrientationForNestedContainers),
        ),
    ]
}

extension Layout {
    var title: String {
        switch self {
            case .tiles: "Tiles"
            case .accordion: "Accordion"
            case .masterStack: "Master and stack"
            case .centeredMaster: "Centered master"
            case .dwindle: "Dwindle"
            case .grid: "Grid"
        }
    }
}

extension DefaultContainerOrientation {
    var title: String {
        switch self {
            case .horizontal: "Horizontal"
            case .vertical: "Vertical"
            case .auto: "Automatic"
        }
    }
}

/// The setting's line in the config file, so people learn what the control writes
private struct TomlLine: View {
    let path: [String]
    let literal: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(path.joined(separator: "."))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(literal)
                .lineLimit(1)
                .truncationMode(.head)
                .layoutPriority(1)
        }
        .font(.subheadline.monospaced())
        .textSelection(.enabled)
    }
}

private struct SettingRow: View {
    let setting: GeneralSetting
    @ObservedObject var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(setting.title).fontWeight(.semibold)
                    Text(setting.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                control
            }
            TomlLine(path: setting.path, literal: setting.tomlLiteral(in: model.fileConfig))
        }
    }

    @ViewBuilder
    private var control: some View {
        switch setting.control {
            case .toggle(let keyPath):
                Toggle(setting.title, isOn: Binding(
                    get: { model.fileConfig[keyPath: keyPath] },
                    set: { model.set(setting.path, literal: $0 ? "true" : "false") },
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            case .number(let keyPath):
                TextField(setting.title, value: Binding(
                    get: { model.fileConfig[keyPath: keyPath] },
                    set: { model.set(setting.path, literal: String(max(0, $0))) },
                ), format: .number)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .labelsHidden()
                    .id(model.revision)
            case .choice(let options, let getter):
                Picker(setting.title, selection: Binding(
                    get: { getter(model.fileConfig) },
                    set: { model.set(setting.path, literal: tomlStringLiteral($0)) },
                )) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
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
    private static let columnWidth: CGFloat = 88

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
            columnHeaders
            ForEach(GapField.allCases) { field in
                gapRow(field)
            }
        } header: {
            Text("Gaps")
        } footer: {
            Text("Gaps are in points. A monitor column overrides the default on monitors whose name matches the pattern (case-insensitive). An empty field uses the default.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        Section("Monitors") {
            HStack {
                TextField("Monitor name or pattern", text: $newMonitor, prompt: Text("Monitor name or pattern"))
                    .textFieldStyle(.roundedBorder)
                    .labelsHidden()
                    .onSubmit(addMonitor)
                Menu("Connected") {
                    ForEach(NSScreen.screens.map(\.localizedName), id: \.self) { name in
                        Button(name) {
                            newMonitor = NSRegularExpression.escapedPattern(for: name)
                            addMonitor()
                        }
                    }
                }
                .fixedSize()
                Button("Add Column", action: addMonitor)
                    .disabled(newMonitor.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var columnHeaders: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            Text("Default").frame(width: Self.columnWidth, alignment: .trailing)
            ForEach(monitors, id: \.self) { monitor in
                HStack(spacing: 2) {
                    Text(monitor).lineLimit(1).truncationMode(.middle).help(monitor)
                    Button { removeMonitor(monitor) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Remove \(monitor)")
                    .help("Use the default gaps on \(monitor)")
                }
                .frame(width: Self.columnWidth, alignment: .trailing)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
    }

    private func gapRow(_ field: GapField) -> some View {
        let value = field.value(in: model.fileConfig.gaps)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(field.title)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                gapField("\(field.title), default", value: value.defaultValue, placeholder: "0") { newValue in
                    model.set([SettingEdit(path: field.path) { field.value(in: $0.gaps).withDefault(newValue ?? 0).tomlLiteral }])
                }
                ForEach(monitors, id: \.self) { monitor in
                    gapField("\(field.title), \(monitor)", value: value.value(forMonitor: monitor), placeholder: String(value.defaultValue)) { newValue in
                        model.set([SettingEdit(path: field.path) { field.value(in: $0.gaps).withValue(newValue, forMonitor: monitor).tomlLiteral }])
                    }
                }
            }
            TomlLine(path: field.path, literal: value.tomlLiteral)
        }
    }

    private func gapField(_ label: String, value: Int?, placeholder: String, onCommit: @escaping (Int?) -> Void) -> some View {
        TextField(label, value: Binding(get: { value }, set: { onCommit($0.map { max(0, $0) }) }), format: .number, prompt: Text(placeholder))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .labelsHidden()
            .frame(width: 56)
            .frame(width: Self.columnWidth, alignment: .trailing)
            .id(model.revision)
    }

    private func addMonitor() {
        let monitor = newMonitor.trimmingCharacters(in: .whitespaces)
        guard !monitor.isEmpty else { return }
        guard (try? parseMonitorDescription(monitor).get()) != nil else {
            model.errorMessage = "“\(monitor)” isn't a valid monitor pattern"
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

struct ErrorRow: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
            Text(message)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", action: onDismiss)
        }
    }
}
