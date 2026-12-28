import AppKit
import Common
import SwiftUI

struct AddAppSheet: View {
    @ObservedObject var model: SettingsModel
    @Binding var isPresented: Bool
    let onAdded: (String) -> Void

    @State private var bundleIdInput = ""
    @State private var chosenAction: RuleAction? = nil
    @State private var customWorkspaces: [String] = []
    @State private var chosenAppHasNoBundleId = false
    @State private var errorMessage: String? = nil
    @FocusState private var isFieldFocused: Bool

    private var bundleId: String { bundleIdInput.trimmingCharacters(in: .whitespaces) }
    private var isValid: Bool { isValidBundleId(bundleId) }
    private var appName: String? { isValid ? AppCatalog.shared.name(of: bundleId) : nil }
    private var existingGroup: AppRuleGroup? { isValid ? model.windowRules.group(forAppId: bundleId) : nil }
    private var canAdd: Bool { isValid && existingGroup == nil && model.windowRules.canAddRules }

    /// Until the pop-up is touched, it follows the app: where its last focused window is, or the first workspace
    private var action: RuleAction {
        chosenAction
            ?? (isValid ? AppCatalog.shared.currentAction(of: bundleId) : nil)
            ?? model.windowRules.workspaceNames.first.map(RuleAction.workspace)
            ?? .floating
    }

    private var warning: String? {
        guard isValid else { return nil }
        if let existingGroup {
            return "\(existingGroup.title) is already in the list. Choose its rule there."
        }
        return model.windowRules.earlierRuleWarning(forNewApp: appName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Add an app")
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            Form {
                if let errorMessage {
                    Section {
                        ErrorRow(message: errorMessage) { self.errorMessage = nil }
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        LabeledContent("Bundle ID") {
                            HStack {
                                TextField("Bundle ID", text: $bundleIdInput, prompt: Text("com.example.app"))
                                    .textFieldStyle(.roundedBorder)
                                    .labelsHidden()
                                    .multilineTextAlignment(.leading)
                                    .focused($isFieldFocused)
                                    .onSubmit(add)
                                runningAppsMenu
                            }
                        }
                        if chosenAppHasNoBundleId && bundleIdInput.isEmpty {
                            WarningLine(message: "This app has no bundle ID, so a rule can't match it.")
                        } else if !bundleId.isEmpty && !isValid {
                            WarningLine(message: "A bundle ID uses letters, numbers, hyphens and dots, like com.apple.Safari.")
                        }
                    }
                    if isValid {
                        preview
                    }
                    RuleActionPicker(
                        label: "New windows",
                        isLabelHidden: false,
                        selection: action,
                        workspaceNames: model.windowRules.workspaceNames + customWorkspaces.filter { !model.windowRules.workspaceNames.contains($0) },
                    ) { picked in
                        chosenAction = picked
                        if case .workspace(let name) = picked, !customWorkspaces.contains(name) {
                            customWorkspaces.append(name)
                        }
                    }
                    if let warning {
                        WarningLine(message: warning)
                    }
                } footer: {
                    Text("The rule applies to windows that open after you add it. To move open windows too, use Apply to Open Windows in its row.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 440)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { isPresented = false }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add", action: add).disabled(!canAdd)
            }
        }
        .onAppear { isFieldFocused = true }
    }

    private var runningAppsMenu: some View {
        Menu("Running Apps") {
            let choices = AppCatalog.shared.runningAppChoices(excluding: Set(model.windowRules.apps.map(\.appId)))
            if choices.isEmpty {
                Button("Every running app has a rule") {}.disabled(true)
            }
            ForEach(choices, id: \.bundleId) { choice in
                Button {
                    fill(choice.bundleId)
                } label: {
                    Label {
                        Text(choice.name)
                    } icon: {
                        if let icon = AppCatalog.shared.menuIcon(of: choice.bundleId) {
                            Image(nsImage: icon)
                        }
                    }
                }
            }
            Divider()
            Button("Choose from Applications…") {
                switch AppCatalog.shared.chooseApplication() {
                    case .bundleId(let id): fill(id)
                    case .noBundleId:
                        bundleIdInput = ""
                        chosenAppHasNoBundleId = true
                    case .cancelled: break
                }
            }
        }
        .fixedSize()
    }

    private var preview: some View {
        HStack(spacing: 16) {
            AppIcon(appId: appName == nil ? nil : bundleId)
            VStack(alignment: .leading, spacing: 2) {
                Text(appName ?? bundleId)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(AppCatalog.shared.url(of: bundleId).map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
                    ?? "No app with this bundle ID is installed. The rule works once it is.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func fill(_ id: String) {
        bundleIdInput = id
        chosenAppHasNoBundleId = false
    }

    private func add() {
        guard canAdd else { return }
        let id = bundleId
        if model.addAppRule(appId: id, action: action) {
            isPresented = false
            onAdded(id)
        } else {
            errorMessage = model.errorMessage
            model.errorMessage = nil
        }
    }
}
