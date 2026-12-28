import AppKit
import Common
import SwiftUI

/// The Apps pane: which workspace each app's windows open on. In search results, only the matching rows
struct AppsSections: View {
    @ObservedObject var model: SettingsModel
    let apps: [AppRuleGroup]
    let others: [OtherRule]
    let isSearch: Bool
    let onAddApp: () -> Void

    private var rules: WindowRules { model.windowRules }

    var body: some View {
        if case .syntaxError(let message) = rules.state {
            if !isSearch {
                Section {
                    WarningLine(message: "Your config file has an error, so its window rules can't be shown:\n" + message, font: .body)
                }
            }
        } else {
            if !isSearch {
                Section {
                    intro.foregroundStyle(.secondary)
                }
            }
            if !apps.isEmpty || !isSearch {
                Section {
                    if apps.isEmpty {
                        emptyRow
                    }
                    ForEach(apps) { group in
                        AppRuleRow(group: group, model: model).id(group.appId)
                    }
                } header: {
                    Text("Window rules")
                } footer: {
                    Text("Rules are checked from top to bottom, and the first one that matches a window wins. An app's exceptions have to come before its rule in your config file. New rules are added at the end.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if !others.isEmpty {
                Section {
                    ForEach(others) { OtherRuleRow(rule: $0) }
                } header: {
                    Text("Other rules")
                } footer: {
                    Text("These rules don't match one app by its bundle ID. They can catch windows of the apps above, so they're checked in the same order.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var intro: Text {
        let text = Text("Send an app's windows to a workspace or let them float. A change applies to windows that open after it. To move windows that are already open, use Apply to Open Windows \(Image(systemName: "arrow.clockwise")) in the app's row.")
        return rules.state == .inlineList
            ? text + Text(" Your rules are written as one list (on-window-detected = [ … ]), so add new ones in your config file.")
            : text
    }

    private var emptyRow: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("No window rules yet").fontWeight(.semibold)
                Text("Add an app to send its windows to a workspace or let them float.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Add App…", action: onAddApp)
                .disabled(!rules.canAddRules)
        }
    }
}

private struct AppRuleRow: View {
    let group: AppRuleGroup
    @ObservedObject var model: SettingsModel
    @State private var confirmsDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                AppIcon(appId: group.name == nil ? nil : group.appId)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if group.main?.editAction != nil {
                        Text(group.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Text(group.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if group.isEditable && (group.main != nil || model.windowRules.canAddRules) {
                    RuleActionPicker(
                        label: "New windows of \(group.title)",
                        isLabelHidden: true,
                        selection: group.action,
                        workspaceNames: model.windowRules.workspaceNames,
                    ) { model.setAppRule(group, to: $0) }
                }
                applyButton
                deleteButton
            }
            if let warning = group.earlierRuleWarning {
                WarningLine(message: warning)
            }
            if let status = model.applyStatus[group.appId] {
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let main = group.main {
                TomlBlock(lines: main.text.tomlLines)
            }
            if !group.exceptions.isEmpty {
                ExceptionsBlock(group: group)
            }
        }
    }

    private var applyButton: some View {
        let availability = model.applyAvailability(for: group)
        return Button {
            Task { await model.applyRules(to: group) }
        } label: {
            Image(systemName: "arrow.clockwise")
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(!availability.isEnabled)
        .help(availability.help)
        .accessibilityLabel("Apply to Open Windows")
        .accessibilityValue(group.title)
        .onChange(of: model.applyStatus[group.appId]) { status in
            guard let status else { return }
            // SwiftUI's AccessibilityNotification.Announcement needs macOS 14
            unsafe NSAccessibility.post(
                element: NSApp as Any,
                notification: .announcementRequested,
                userInfo: [.announcement: status, .priority: NSAccessibilityPriorityLevel.high.rawValue],
            )
        }
    }

    @ViewBuilder
    private var deleteButton: some View {
        if group.main?.editAction != nil {
            Button {
                if group.deleteConfirmation == nil {
                    model.deleteAppRule(group)
                } else {
                    confirmsDelete = true
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Delete rule for \(group.title)")
            .help(group.deleteHelp)
            .confirmationDialog(group.deleteConfirmation?.title ?? "", isPresented: $confirmsDelete, titleVisibility: .visible) {
                Button("Delete Rule and Comments", role: .destructive) { model.deleteAppRule(group) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(group.deleteConfirmation?.message ?? "")
            }
        } else {
            Color.clear.frame(width: 28, height: 28).hidden()
        }
    }
}

private struct OtherRuleRow: View {
    let rule: OtherRule

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
                AppIcon(appId: rule.appId)
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.title)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if rule.entry.error == nil {
                        Text(rule.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        WarningLine(message: rule.description)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            TomlBlock(lines: rule.entry.text.tomlLines)
        }
    }
}

private struct ExceptionsBlock: View {
    let group: AppRuleGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Exceptions")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(group.exceptions, id: \.entry.index) { exception in
                VStack(alignment: .leading, spacing: 2) {
                    Text(exception.title)
                    Text(exception.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let warning = exception.warning {
                        WarningLine(message: warning)
                    }
                    TomlBlock(lines: exception.entry.text.tomlLines)
                }
            }
        }
        .padding(.leading, AppIcon.size + 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Exceptions for \(group.title)")
    }
}

/// The entry's lines as written in the config file: comments and sub-table headers in secondary, keys in primary
private struct TomlBlock: View {
    let lines: [TomlBodyLine]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines.indices, id: \.self) { index in
                Text(lines[index].text)
                    .foregroundStyle(lines[index].kind == .key ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.subheadline.monospaced())
        .textSelection(.enabled)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Config file text")
        .accessibilityValue(lines.map(\.text).joined(separator: "\n"))
    }
}

struct WarningLine: View {
    let message: String
    var font: Font = .subheadline

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
            Text(message)
                .font(font)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Warning, \(message)")
    }
}

struct AppIcon: View {
    static let size: CGFloat = 32
    /// nil for a rule that isn't about one app
    let appId: String?

    var body: some View {
        Group {
            if let appId, let icon = AppCatalog.shared.icon(of: appId) {
                Image(nsImage: icon).resizable()
            } else {
                Image(systemName: "app.dashed").font(.title2)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .accessibilityHidden(true)
    }
}

/// Floating, the workspaces, then Other Workspace…, which asks for a name in a popover
struct RuleActionPicker: View {
    private enum Choice: Hashable {
        case noRule
        case action(RuleAction)
        case otherWorkspace
    }

    let label: String
    let isLabelHidden: Bool
    /// nil shows No Rule
    let selection: RuleAction?
    let workspaceNames: [String]
    let onPick: (RuleAction) -> Void
    @State private var asksForWorkspace = false

    var body: some View {
        let picker = Picker(label, selection: Binding<Choice>(
            get: { selection.map(Choice.action) ?? .noRule },
            set: { choice in
                switch choice {
                    case .action(let action): onPick(action)
                    case .otherWorkspace: asksForWorkspace = true
                    case .noRule: break
                }
            },
        )) {
            if selection == nil {
                Text("No Rule").tag(Choice.noRule)
                Divider()
            }
            Text(RuleAction.floating.title).tag(Choice.action(.floating))
            Divider()
            ForEach(names, id: \.self) { name in
                Text(RuleAction.workspace(name).title).tag(Choice.action(.workspace(name)))
            }
            Divider()
            Text("Other Workspace…").tag(Choice.otherWorkspace)
        }
        .pickerStyle(.menu)
        .popover(isPresented: $asksForWorkspace, arrowEdge: .bottom) {
            OtherWorkspacePopover(isPresented: $asksForWorkspace) { onPick(.workspace($0)) }
        }
        if isLabelHidden {
            picker.labelsHidden().fixedSize().accessibilityLabel(label)
        } else {
            picker
        }
    }

    /// The current workspace is always in the list, even when the list comes from elsewhere
    private var names: [String] {
        guard case .workspace(let current)? = selection, !workspaceNames.contains(current) else { return workspaceNames }
        return workspaceNames + [current]
    }
}

private struct OtherWorkspacePopover: View {
    @Binding var isPresented: Bool
    let onCommit: (String) -> Void
    @State private var name = ""
    @State private var isDone = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Workspace name", text: $name, prompt: Text("Workspace name"))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .frame(width: 240)
                .focused($isFocused)
                .onSubmit(commit)
            if case .invalid(let message) = checkWorkspaceName(name) {
                WarningLine(message: message)
            } else {
                Text("\(aeroSpaceAppName) creates the workspace when the first window moves to it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: 240)
        .padding()
        .onAppear { isFocused = true }
        .onExitCommand {
            isDone = true
            isPresented = false
        }
        // Closing a popover by clicking outside keeps a valid name (HIG: popovers save work when they close on their own)
        .onDisappear(perform: commit)
    }

    private func commit() {
        guard !isDone, case .valid(let validName) = checkWorkspaceName(name) else { return }
        isDone = true
        isPresented = false
        onCommit(validName)
    }
}
