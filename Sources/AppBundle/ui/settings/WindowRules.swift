import Common
import OrderedCollections

let windowRulesKey = "on-window-detected"

/// The `[[on-window-detected]]` entries of the config file, grouped by app for the settings window.
/// Built from the raw TOML, not from `Config`, because the parser drops entries with errors (A9).
struct WindowRules {
    enum State: Equatable {
        case ok, noFile, inlineList
        case syntaxError(String)
    }

    var state: State = .ok
    var apps: [AppRuleGroup] = []
    var others: [OtherRule] = []
    var workspaceNames: [String] = []
    private var candidates: [WindowRuleEntry] = []

    var canAddRules: Bool { state == .ok || state == .noFile }

    func group(forAppId appId: String) -> AppRuleGroup? { apps.first { $0.appId == appId } }

    /// The rows a settings search shows. A query that names the pane shows all of them
    func matching(_ query: String) -> (apps: [AppRuleGroup], others: [OtherRule]) {
        if SettingsCategory.apps.isNamed(by: query) {
            return (apps, others)
        }
        guard let search = RowSearch(query) else { return ([], []) }
        return (apps.filter { $0.matches(search) }, others.filter { $0.matches(search) })
    }

    @MainActor
    static func read(text: String?, config: Config, errors: [ConfigParseDiagnostic], appName: (String) -> String?) -> WindowRules {
        var rules = WindowRules()
        guard let text else {
            rules.state = .noFile
            rules.workspaceNames = workspaceNames(config: config, ruleTargets: [])
            return rules
        }
        let raw: OrderedJson.JsonArray
        let positions: [EntryText]
        switch readEntries(text) {
            case .success(let result): (raw, positions, rules.state) = result
            case .failure(let message):
                rules.state = .syntaxError(message)
                return rules
        }
        let errorsByIndex = entryErrors(errors)
        let entries = raw.indices.map { WindowRuleEntry(index: $0, raw: raw[$0], text: positions[$0], error: errorsByIndex[$0]) }
        rules.candidates = entries.filter { $0.error == nil && $0.appId == nil && !$0.checkFurther }

        var byApp: OrderedDictionary<String, [WindowRuleEntry]> = [:]
        for entry in entries {
            if let appId = entry.appId, entry.error == nil {
                byApp[appId, default: []].append(entry)
            } else {
                rules.others.append(OtherRule(entry: entry, appName: entry.appId.map { appName($0) ?? $0 }))
            }
        }
        rules.apps = byApp.map { appId, entries in
            let name = appName(appId)
            let main = entries.first { $0.isAppWide && !$0.checkFurther }
            let warning = main.flatMap { rules.earlierRuleWarning(before: $0.index, appName: name) }
            return AppRuleGroup(appId: appId, name: name, entries: entries, main: main, earlierRuleWarning: warning)
        }
        rules.workspaceNames = workspaceNames(config: config, ruleTargets: entries.flatMap(\.workspaceTargets))
        return rules
    }

    /// For a rule added now, which goes last
    @MainActor func earlierRuleWarning(forNewApp appName: String?) -> String? {
        earlierRuleWarning(before: nil, appName: appName)
    }

    @MainActor private func earlierRuleWarning(before index: Int?, appName: String?) -> String? {
        for candidate in candidates where index.map({ candidate.index < $0 }) ?? true {
            let willWin: Bool
            switch candidate.matcher {
                case .command:
                    willWin = false
                case .conditions(let conditions):
                    if let regex = conditions.appNameRegex {
                        guard let appName, let regex = try? CaseInsensitiveRegex.new(regex).get(), appName.contains(caseInsensitiveRegex: regex) else { continue }
                    }
                    willWin = !conditions.hasWindowConditions
                case .none:
                    continue
            }
            let title = OtherRule.title(of: candidate)
            return willWin
                ? "The rule “\(title)” on line \(candidate.line) comes first and handles these windows, so this rule doesn't apply."
                : "The rule “\(title)” on line \(candidate.line) comes first and may handle some of these windows."
        }
        return nil
    }

    private static func readEntries(_ text: String) -> ResOrStr<(OrderedJson.JsonArray, [EntryText], State)> {
        let decoded: OrderedJson.JsonDict
        switch decodedToml(text) {
            case .success(let dict): decoded = dict
            case .failure(let message): return .failure(message)
        }
        guard let value = decoded[windowRulesKey] else { return .success(([], [], .ok)) }
        guard let raw = value.asArrayOrNil else {
            return .failure("\(windowRulesKey): " + expectedActualTypeError(expected: .array, actual: value.tomlType))
        }
        let editor = TomlTextEditor(text)
        let positions: [EntryText]
        let state: State
        do {
            if let elements = try editor.inlineArrayElements([windowRulesKey]) {
                positions = elements.map { EntryText(inline: $0) }
                state = .inlineList
            } else {
                positions = try editor.arrayTableBlocks([windowRulesKey]).map { EntryText(block: $0) }
                state = .ok
            }
        } catch {
            return .failure(error.description)
        }
        guard positions.count == raw.count else {
            return .failure("\(aeroSpaceAppName) can't tell which lines of your config file hold the window rules.")
        }
        return .success((raw, positions, state))
    }

    /// The first parser error of each entry, mapped through the backtrace text `on-window-detected[k]…`
    private static func entryErrors(_ errors: [ConfigParseDiagnostic]) -> [Int: String] {
        var result: [Int: String] = [:]
        let prefix = windowRulesKey + "["
        for error in errors {
            let path = error.backtrace.description
            guard path.hasPrefix(prefix), let close = path.firstIndex(of: "]"),
                  let index = Int(path[path.index(path.startIndex, offsetBy: prefix.count) ..< close]),
                  result[index] == nil
            else { continue }
            let key = path[path.index(after: close)...].drop(while: { $0 == "." })
            result[index] = key.isEmpty ? error.message : "\(key): \(error.message)"
        }
        return result
    }

    static func workspaceNames(config: Config, ruleTargets: [String]) -> [String] {
        var result = OrderedSet(config.persistentWorkspaces)
        result.append(contentsOf: ruleTargets)
        let bindingTargets = config.modes.values.flatMap { $0.bindings.values }.flatMap { $0.commands.flatten() }.compactMap { command -> String? in
            let target = (command as? WorkspaceCommand)?.args.target.val ?? (command as? MoveNodeToWorkspaceCommand)?.args.target.val
            if case .direct(let name)? = target { return name.raw }
            return nil
        }
        let rest = Set(bindingTargets + config.workspaceToMonitorForceAssignment.keys + config.workspacePresets.keys).subtracting(result)
        result.append(contentsOf: rest.sorted { $0.toLogicalSegments() < $1.toLogicalSegments() })
        return result.filter { checkWorkspaceName($0) == .valid($0) }
    }
}

enum RuleAction: Hashable {
    case workspace(String)
    case floating

    var command: String {
        switch self {
            case .workspace(let name): "move-node-to-workspace \(name)"
            case .floating: "layout floating"
        }
    }

    var title: String {
        switch self {
            case .workspace(let name): "Workspace \(name)"
            case .floating: "Floating"
        }
    }
}

enum RuleRun: Equatable {
    case action(RuleAction)
    /// One command that the Apps pane can't write, as written
    case other(String)
    case several(Int)

    var workspace: String? {
        if case .action(.workspace(let name)) = self { name } else { nil }
    }

    var description: String {
        switch self {
            case .action(.workspace(let name)): "Go to Workspace \(name)."
            case .action(.floating): "Float."
            case .other(let command): "Runs “\(command)”."
            case .several(let count): "Runs \(count) commands."
        }
    }
}

/// A settings search in rows of config entries: a workspace name, or words that start the row's words
struct RowSearch {
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
    private let terms: [String]
    private let workspace: String?

    /// nil for a blank query
    init?(_ query: String) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        terms = Self.words(query)
        workspace = checkWorkspaceName(query) == .valid(query) ? query : nil
    }

    func matches(texts: [String], workspaces: [String]) -> Bool {
        if let workspace, workspaces.contains(where: { $0.compare(workspace, options: Self.options) == .orderedSame }) {
            return true
        }
        let words = texts.flatMap(Self.words)
        return !terms.isEmpty && terms.allSatisfy { term in
            words.contains { word in
                // Short terms are workspace names or single letters, which would match too many words by their start
                term.count <= 2
                    ? word.compare(term, options: Self.options) == .orderedSame
                    : word.range(of: term, options: Self.options.union(.anchored)) != nil
            }
        }
    }

    /// Runs of letters and digits. An apostrophe between two letters stays in the word ("VLC's"), unlike TOML quotes.
    /// Typographic apostrophes count as straight ones, so "VLC’s" finds "VLC's"
    private static func words(_ text: String) -> [String] {
        let chars = Array(text.replacingOccurrences(of: "’", with: "'"))
        let isWordChar = chars.indices.map { i in
            chars[i].isLetter || chars[i].isNumber ||
                (chars[i] == "'" && i > 0 && i < chars.count - 1 && chars[i - 1].isLetter && chars[i + 1].isLetter)
        }
        return chars.indices.split { !isWordChar[$0] }.map { String(chars[$0]) }
    }
}

struct RuleConditions: Equatable {
    var appNameRegex: String?
    var titleRegex: String?
    var axIdentifier: String?
    var workspace: String?
    var duringStartup: Bool?

    var hasWindowConditions: Bool { titleRegex != nil || axIdentifier != nil || workspace != nil || duringStartup != nil }
}

/// What a rule writes in the config file around its values
struct EntryText {
    let line: Int
    let isInlineElement: Bool
    let commentLinesAbove: [String]
    let bodyLines: [TomlBodyLine]
    let snapshot: String

    init(block: TomlBlockText) {
        line = block.line
        isInlineElement = false
        commentLinesAbove = block.commentLines
        bodyLines = block.bodyLines
        snapshot = block.snapshot
    }

    init(inline element: TomlInlineElement) {
        line = element.line
        isInlineElement = true
        commentLinesAbove = []
        bodyLines = element.text.split(whereSeparator: \.isNewline).map { TomlBodyLine(text: String($0), kind: .key) }
        snapshot = element.text
    }

    /// Comment lines above the entry first, then its lines as written
    var tomlLines: [TomlBodyLine] { commentLinesAbove.map { TomlBodyLine(text: $0, kind: .comment) } + bodyLines }

    var searchText: String { tomlLines.map(\.text).joined(separator: "\n") }
}

struct WindowRuleEntry {
    enum Matcher: Equatable {
        case none
        case command
        case conditions(RuleConditions)
    }

    let index: Int
    let appId: String?
    let matcher: Matcher
    let checkFurther: Bool
    let run: RuleRun?
    let workspaceTargets: [String]
    let error: String?
    let text: EntryText

    var line: Int { text.line }

    /// Only `if.app-id`, so it matches every window of the app
    var isAppWide: Bool { matcher == .conditions(RuleConditions()) && appId != nil }

    var editAction: RuleAction? {
        guard !text.isInlineElement, case .action(let action)? = run else { return nil }
        return action
    }

    fileprivate init(index: Int, raw: OrderedJson, text: EntryText, error: String?) {
        self.index = index
        self.text = text
        self.error = error
        let dict = raw.asDictOrNil ?? [:]
        checkFurther = dict["check-further-callbacks"]?.asBoolOrNil ?? false
        switch dict["if"] {
            case .dict(let conditions):
                appId = conditions["app-id"]?.asStringOrNil
                matcher = .conditions(RuleConditions(
                    appNameRegex: conditions["app-name-regex-substring"]?.asStringOrNil,
                    titleRegex: conditions["window-title-regex-substring"]?.asStringOrNil,
                    axIdentifier: conditions["window-ax-identifier"]?.asStringOrNil,
                    workspace: conditions["workspace"]?.asStringOrNil,
                    duringStartup: conditions["during-aerospace-startup"]?.asBoolOrNil,
                ))
            case nil:
                appId = nil
                matcher = .none
            default:
                appId = nil
                matcher = .command
        }
        (run, workspaceTargets) = Self.classify(dict["run"])
    }

    private static func classify(_ raw: OrderedJson?) -> (RuleRun?, [String]) {
        let commands: [String]
        switch raw {
            case .string(let command): commands = [command]
            case .array(let elements): commands = elements.compactMap(\.asStringOrNil)
            default: return (nil, [])
        }
        let parsed = commands.compactMap { try? $0.lexAndParseShell().get().flatten() }
        guard parsed.count == commands.count else { return (nil, []) }
        let all = parsed.flatMap(\.self)
        let targets = all.compactMap { args in args.count == 2 && args[0] == "move-node-to-workspace" ? args[1] : nil }
        guard let args = all.singleOrNil(), let written = commands.singleOrNil() else { return (.several(all.count), targets) }
        if args == ["layout", "floating"] {
            return (.action(.floating), targets)
        }
        if args.count == 2 && args[0] == "move-node-to-workspace", (try? WorkspaceName.parse(args[1]).get()) != nil {
            return (.action(.workspace(args[1])), targets)
        }
        return (.other(written.trimmingCharacters(in: .whitespacesAndNewlines)), targets)
    }
}

/// The rows of one app: its main rule, which the row's pop-up writes, and the other rules for the same app
struct AppRuleGroup: Identifiable {
    struct Exception {
        let entry: WindowRuleEntry
        let title: String
        let description: String
        let warning: String?
    }

    let appId: String
    /// The app's display name, or nil when it isn't installed
    let name: String?
    let main: WindowRuleEntry?
    let exceptions: [Exception]
    let earlierRuleWarning: String?

    var id: String { appId }
    var title: String { name ?? appId }
    /// The pop-up shows it, and nil means No Rule
    var action: RuleAction? { main?.editAction }
    var isEditable: Bool { main == nil || main?.editAction != nil }

    var description: String {
        guard let main else { return "\(appId) · Only the exceptions below have rules. Its other windows open on the focused workspace." }
        if main.text.isInlineElement {
            return "Written inside a list. Edit it in your config file, line \(main.line)."
        }
        switch main.run {
            case .several(let count): return "Runs \(count) commands. Edit it in your config file, line \(main.line)."
            case .other(let command): return "Runs “\(command)”. Edit it in your config file, line \(main.line)."
            case .action, nil: return name == nil ? "Not installed on this Mac." : appId
        }
    }

    var deleteHelp: String {
        exceptions.isEmpty ? "Delete this rule from your config file" : "Delete this rule from your config file. The exceptions stay."
    }

    /// nil when no comment line goes with the main rule, so it's deleted without asking
    var deleteConfirmation: (title: String, message: String)? {
        guard let main else { return nil }
        let above = main.text.commentLinesAbove
        let inside = main.text.bodyLines.filter { $0.kind == .comment }.map(\.text)
        let all = above + inside
        guard !all.isEmpty else { return nil }
        let intro = switch (above.isEmpty, inside.isEmpty) {
            case (false, true): "The comment lines directly above it are deleted too:"
            case (true, false): "The comment lines inside it are deleted too:"
            default: "The comment lines above and inside it are deleted too:"
        }
        var listed = all.prefix(5).joined(separator: "\n")
        let unlisted = all.count - 5
        if unlisted > 0 {
            listed += "\nand \(unlisted) more \(unlisted == 1 ? "line" : "lines")"
        }
        var message = intro + "\n\n" + listed
        if !above.isEmpty {
            message += "\n\nIf a comment also belongs to the rules below it, cancel and move it in your config file first."
        }
        return ("Delete the rule for \(title)?", message)
    }

    fileprivate init(appId: String, name: String?, entries: [WindowRuleEntry], main: WindowRuleEntry?, earlierRuleWarning: String?) {
        self.appId = appId
        self.name = name
        self.main = main
        self.earlierRuleWarning = earlierRuleWarning
        let title = name ?? appId
        exceptions = entries.filter { $0.index != main?.index }.map { entry in
            var description = entry.run?.description ?? ""
            if entry.checkFurther {
                description += " Later rules apply too."
            }
            description += " Edit it in your config file, line \(entry.line)."
            var warning: String? = nil
            if let main, entry.index > main.index {
                warning = "Never applies, because \(title)'s rule on line \(main.line) comes first. Move this rule above line \(main.line) in your config file."
            }
            return Exception(
                entry: entry,
                title: Self.exceptionTitle(entry),
                description: description.trimmingCharacters(in: .whitespaces),
                warning: warning,
            )
        }
    }

    private static func exceptionTitle(_ entry: WindowRuleEntry) -> String {
        guard case .conditions(let conditions) = entry.matcher else { return "All windows" }
        var parts: [String] = []
        if let regex = conditions.appNameRegex { parts.append(" whose app name matches “\(regex)”") }
        if let regex = conditions.titleRegex { parts.append(" whose title matches “\(regex)”") }
        if let identifier = conditions.axIdentifier { parts.append(" with identifier “\(identifier)”") }
        if let workspace = conditions.workspace { parts.append(" on workspace \(workspace)") }
        if let startup = conditions.duringStartup { parts.append(startup ? " found at startup" : " that open after startup") }
        return parts.isEmpty ? "All windows" : "Windows" + parts.joined(separator: ",")
    }

    func matches(_ search: RowSearch) -> Bool {
        let texts = [appId, title, description, earlierRuleWarning ?? "", main?.text.searchText ?? ""] +
            exceptions.flatMap { [$0.title, $0.description, $0.warning ?? "", $0.entry.text.searchText] }
        return search.matches(texts: texts, workspaces: ([main?.run] + exceptions.map(\.entry.run)).compactMap(\.?.workspace))
    }
}

/// A rule that doesn't match one app by its bundle ID, or that has an error
struct OtherRule: Identifiable {
    let entry: WindowRuleEntry
    let title: String
    let description: String
    /// The app's bundle ID, when the rule names one
    var appId: String? { entry.appId }

    var id: Int { entry.index }

    fileprivate init(entry: WindowRuleEntry, appName: String?) {
        self.entry = entry
        title = appName ?? Self.title(of: entry)
        let edit = "Edit it in your config file, line \(entry.line)."
        if let error = entry.error {
            description = "This rule has an error: \(error)\(error.hasSuffix(".") ? "" : ".") Fix it in your config file, line \(entry.line)."
        } else if entry.text.isInlineElement {
            description = "Written inside a list. " + edit
        } else {
            description = switch entry.matcher {
                case .command: "Matches with a command. " + edit
                case .none: "Runs for every window, then later rules apply too. " + edit
                case .conditions(let conditions) where conditions.appNameRegex != nil: "Matches apps by name, not by bundle ID. " + edit
                case .conditions: "Matches windows, not an app. " + edit
            }
        }
    }

    static func title(of entry: WindowRuleEntry) -> String {
        guard case .conditions(let conditions) = entry.matcher else {
            return entry.matcher == .command ? "Custom condition" : "All windows"
        }
        if let regex = conditions.appNameRegex { return "Apps whose name matches “\(regex)”" }
        if let regex = conditions.titleRegex { return "Windows whose title matches “\(regex)”" }
        if let workspace = conditions.workspace { return "Windows on workspace \(workspace)" }
        if let identifier = conditions.axIdentifier { return "Windows with identifier “\(identifier)”" }
        if let startup = conditions.duringStartup { return startup ? "Windows found at startup" : "Windows that open after startup" }
        return "All windows"
    }

    func matches(_ search: RowSearch) -> Bool {
        search.matches(texts: [title, description, entry.text.searchText], workspaces: [entry.run?.workspace].compactMap(\.self))
    }
}

enum WorkspaceNameCheck: Equatable {
    case empty
    case valid(String)
    case invalid(String)
}

let invalidWorkspaceNameMessage = "Workspace names can't contain spaces, commas, quotes or backslashes, or start with “-” or “_”."

func checkWorkspaceName(_ input: String) -> WorkspaceNameCheck {
    let name = input.trimmingCharacters(in: .whitespaces)
    if name.isEmpty { return .empty }
    let otherError = WorkspaceNameCheck.invalid(invalidWorkspaceNameMessage)
    switch WorkspaceName.parse(name) {
        case .failure(let message):
            return message.hasSuffix("is a reserved workspace name") ? .invalid("“\(name)” is a reserved name. Choose another.") : otherError
        case .success:
            guard !name.contains(where: { "'\"\\".contains($0) }),
                  (try? RuleAction.workspace(name).command.lexAndParseShell().get().flatten()) == [["move-node-to-workspace", name]]
            else { return otherError }
            return .valid(name)
    }
}

func isValidBundleId(_ input: String) -> Bool {
    let id = input.trimmingCharacters(in: .whitespaces)
    return id.contains(".") && !id.hasPrefix(".") && !id.hasSuffix(".") &&
        id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }
}

struct RunningAppInfo {
    let bundleId: String?
    let name: String
    let isRegular: Bool
}

/// Apps for the Add sheet's Running Apps menu: regular apps and apps with a managed window (menu bar apps),
/// without Kafel and apps that already have a row
func runningAppChoices(_ apps: [RunningAppInfo], managedBundleIds: Set<String>, ownBundleId: String?, existing: Set<String>) -> [(bundleId: String, name: String)] {
    var seen: Set<String> = []
    return apps.compactMap { app -> (bundleId: String, name: String)? in
        guard let id = app.bundleId, id != ownBundleId, !existing.contains(id), app.isRegular || managedBundleIds.contains(id), seen.insert(id).inserted else { return nil }
        return (id, app.name)
    }
    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
}
