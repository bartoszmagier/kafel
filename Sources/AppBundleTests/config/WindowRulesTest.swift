@testable import AppBundle
import XCTest

@MainActor
final class WindowRulesTest: XCTestCase {
    private func read(_ toml: String, appName: (String) -> String? = { _ in nil }) -> WindowRules {
        let result = parseConfig(toml)
        return .read(text: toml, config: result.config, errors: result.errors, appName: appName)
    }

    /// 1-based line of the first line that contains `needle`
    private func line(of needle: String, in toml: String) -> Int {
        (toml.split(separator: "\n", omittingEmptySubsequences: false).firstIndex { $0.contains(needle) } ?? -1) + 1
    }

    func testFixtureBecomesRowsLikeAHandKeptConfig() {
        assertEquals(parseConfig(windowRulesFixture).errors.map { $0.description(.error) }, [])
        let rules = read(windowRulesFixture)
        assertEquals(rules.state, .ok)
        assertEquals(rules.apps.count, 27)
        assertEquals(rules.apps.count { $0.main?.editAction != nil }, 24)
        assertEquals(rules.apps.filter { $0.main != nil && $0.main?.editAction == nil }.map(\.appId), ["com.example.files", "com.example.viewer", "com.example.meetings"])
        assertNil(rules.group(forAppId: "com.example.trap"))
        assertEquals(rules.others.map(\.title), ["Apps whose name matches “Cursorish”"])
        assertEquals(rules.others.map(\.description), ["Matches apps by name, not by bundle ID. Edit it in your config file, line \(line(of: "Cursorish", in: windowRulesFixture) - 1)."])

        let player = rules.group(forAppId: "com.example.player")!
        let exceptionLine = line(of: "if.window-ax-identifier", in: windowRulesFixture) - 2
        assertEquals(player.action, .floating)
        assertEquals(player.exceptions.map(\.title), ["Windows with identifier “_NS:9”"])
        assertEquals(player.exceptions.map(\.description), ["Runs 4 commands. Edit it in your config file, line \(exceptionLine)."])
        assertEquals(player.exceptions.map(\.warning), [nil])
        assertEquals(player.exceptions[0].entry.text.tomlLines.count(where: { $0.kind == .comment }), 2)
    }

    func testFixtureVariantsReadTheSame() {
        let rules = read(windowRulesFixture)
        for variant in [windowRulesFixtureCrLf, windowRulesFixtureWithoutFinalNewline] {
            let other = read(variant)
            assertEquals(other.apps.map(\.appId), rules.apps.map(\.appId))
            assertEquals(other.apps.map(\.action), rules.apps.map(\.action))
            assertEquals(other.apps.map(\.description), rules.apps.map(\.description))
        }
    }

    func testNarrowRuleBeforeAppWideRuleIsAnException() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.window-ax-identifier = 'camera'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace B'
            """)
        assertEquals(rules.apps.count, 1)
        assertEquals(rules.apps[0].main?.line, 6)
        assertEquals(rules.apps[0].action, .workspace("B"))
        assertEquals(rules.apps[0].exceptions.map(\.title), ["Windows with identifier “camera”"])
        assertEquals(rules.apps[0].exceptions.map(\.description), ["Float. Edit it in your config file, line 1."])
        assertEquals(rules.apps[0].exceptions.map(\.entry.line), [1])
    }

    func testAppWithOnlyExceptionsHasNoRule() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.window-title-regex-substring = 'Preferences'
            if.during-aerospace-startup = true
            run = 'move-node-to-workspace B'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            check-further-callbacks = true
            run = ['layout floating', 'move-node-to-workspace C']
            """)
        let app = rules.apps[0]
        assertNil(app.main)
        assertNil(app.action)
        assertTrue(app.isEditable)
        assertEquals(app.description, "com.example.a · Only the exceptions below have rules. Its other windows open on the focused workspace.")
        assertEquals(app.exceptions.map(\.title), ["Windows whose title matches “Preferences”, found at startup", "All windows"])
        assertEquals(app.exceptions.map(\.description), [
            "Go to Workspace B. Edit it in your config file, line 1.",
            "Runs 2 commands. Later rules apply too. Edit it in your config file, line 7.",
        ])
        assertNil(app.earlierRuleWarning)
        assertNil(app.deleteConfirmation)
    }

    func testOtherRulesInFileOrder() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.broken'
            run = 'move-node-to-workspace'

            [[on-window-detected]]
            if = 'true'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-name-regex-substring = 'Notes'
            run = 'layout floating'

            [[on-window-detected]]
            if.window-title-regex-substring = 'Picture'
            if.workspace = 'B'
            run = 'layout floating'

            [[on-window-detected]]
            if.workspace = 'B'
            run = 'layout floating'

            [[on-window-detected]]
            if.window-ax-identifier = 'x'
            run = 'layout floating'

            [[on-window-detected]]
            if.during-aerospace-startup = false
            run = 'layout floating'

            [[on-window-detected]]
            check-further-callbacks = true
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.ok'
            run = 'layout floating'
            """, appName: { $0 == "com.example.broken" ? "Broken" : nil })
        assertEquals(rules.apps.map(\.appId), ["com.example.ok"])
        assertEquals(rules.others.map(\.title), [
            "Broken",
            "Custom condition",
            "Apps whose name matches “Notes”",
            "Windows whose title matches “Picture”",
            "Windows on workspace B",
            "Windows with identifier “x”",
            "Windows that open after startup",
            "All windows",
        ])
        assertTrue(rules.others[0].description.hasPrefix("This rule has an error: run: "))
        assertTrue(rules.others[0].description.hasSuffix(". Fix it in your config file, line 1."))
        assertEquals(rules.others[0].appId, "com.example.broken")
        assertEquals(Array(rules.others.map(\.description).dropFirst()), [
            "Matches with a command. Edit it in your config file, line 5.",
            "Matches apps by name, not by bundle ID. Edit it in your config file, line 9.",
            "Matches windows, not an app. Edit it in your config file, line 13.",
            "Matches windows, not an app. Edit it in your config file, line 18.",
            "Matches windows, not an app. Edit it in your config file, line 22.",
            "Matches windows, not an app. Edit it in your config file, line 26.",
            "Runs for every window, then later rules apply too. Edit it in your config file, line 30.",
        ])
    }

    func testAppRowsAreSortedByTheirFirstEntry() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.b'
            if.workspace = 'X'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'layout floating'
            """)
        assertEquals(rules.apps.map(\.appId), ["com.example.b", "com.example.a"])
    }

    func testRuleAfterAnInvalidRuleKeepsItsBlockIndex() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.unknown = 1
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'layout floating'
            """)
        assertEquals(rules.others.map(\.description), ["This rule has an error: if.unknown: Unknown key. Fix it in your config file, line 1."])
        assertEquals(rules.apps.map(\.appId), ["com.example.b"])
        assertEquals(rules.apps[0].main?.index, 1)
        assertEquals(rules.apps[0].main?.line, 6)
    }

    func testReadOnlyMainRules() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.several'
            run = ['layout floating', 'move-node-to-workspace B']

            [[on-window-detected]]
            if.app-id = 'com.example.place'
            run = 'place 20%,15%,60%,70%'

            [[on-window-detected]]
            if.app-id = 'com.example.monitor'
            run = ['move-node-to-monitor built-in']

            [[on-window-detected]]
            if.app-id = 'com.example.flag'
            run = 'move-node-to-workspace --focus-follows-window B'
            """)
        assertEquals(rules.apps.map(\.description), [
            "Runs 2 commands. Edit it in your config file, line 1.",
            "Runs “place 20%,15%,60%,70%”. Edit it in your config file, line 5.",
            "Runs “move-node-to-monitor built-in”. Edit it in your config file, line 9.",
            "Runs “move-node-to-workspace --focus-follows-window B”. Edit it in your config file, line 13.",
        ])
        assertTrue(rules.apps.allSatisfy { !$0.isEditable && $0.action == nil })
    }

    func testEditableShapes() {
        let rules = read("""
            [[on-window-detected]]
            if = { app-id = 'com.example.a' }
            run = [ "move-node-to-workspace B" ]

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = '''
            layout floating'''

            [[on-window-detected]]
            run = 'move-node-to-workspace C'
            [on-window-detected.if]
            app-id = 'com.example.c'
            """, appName: { _ in "Some App" })
        assertEquals(rules.apps.map(\.action), [.workspace("B"), .floating, .workspace("C")])
        assertEquals(rules.apps.map(\.description), ["com.example.a", "com.example.b", "com.example.c"])
        assertEquals(rules.apps[2].main?.text.tomlLines.map(\.kind), [.key, .tableHeader, .key])
    }

    func testNotInstalledAppIsStillEditable() {
        let rules = read("[[on-window-detected]]\nif.app-id = 'com.example.gone'\nrun = 'layout floating'\n")
        assertEquals(rules.apps[0].title, "com.example.gone")
        assertEquals(rules.apps[0].description, "Not installed on this Mac.")
        assertTrue(rules.apps[0].isEditable)
    }

    func testInlineListIsReadOnly() {
        let rules = read("""
            on-window-detected = [
                { if.app-id = 'com.example.a', run = 'layout floating' },
                { if.workspace = 'B', run = 'layout floating' },
            ]
            """)
        assertEquals(rules.state, .inlineList)
        assertFalse(rules.canAddRules)
        assertEquals(rules.apps.map(\.description), ["Written inside a list. Edit it in your config file, line 2."])
        assertFalse(rules.apps[0].isEditable)
        assertEquals(rules.apps[0].main?.text.tomlLines.map(\.text), ["{ if.app-id = 'com.example.a', run = 'layout floating' }"])
        assertEquals(rules.others.map(\.description), ["Written inside a list. Edit it in your config file, line 3."])
    }

    func testSyntaxErrorShowsNoRules() {
        let rules = read("[[on-window-detected]\nrun = 'x'\n")
        guard case .syntaxError = rules.state else { return XCTFail("\(rules.state)") }
        assertTrue(rules.apps.isEmpty && rules.others.isEmpty)
        assertFalse(rules.canAddRules)
    }

    func testNoFile() {
        let rules = WindowRules.read(text: nil, config: defaultConfig, errors: [], appName: { _ in nil })
        assertEquals(rules.state, .noFile)
        assertTrue(rules.canAddRules)
        assertEquals(rules.workspaceNames, Array(defaultConfig.persistentWorkspaces))
    }

    func testEarlierNameRuleWins() {
        let toml = """
            [[on-window-detected]]
            if.app-name-regex-substring = 'cursor'
            run = 'move-node-to-workspace E'

            [[on-window-detected]]
            if.app-id = 'com.example.cursor'
            run = 'move-node-to-workspace B'
            """
        let warning = "The rule “Apps whose name matches “cursor”” on line 1 comes first and handles these windows, so this rule doesn't apply."
        let rules = read(toml, appName: { $0 == "com.example.cursor" ? "Cursor" : nil })
        assertEquals(rules.apps[0].earlierRuleWarning, warning)
        assertEquals(rules.earlierRuleWarning(forNewApp: "Cursor"), warning)
        assertNil(rules.earlierRuleWarning(forNewApp: "Zed"))
        assertNil(rules.earlierRuleWarning(forNewApp: nil))
        assertNil(read(toml).apps[0].earlierRuleWarning)
    }

    func testEarlierWindowRuleMayWin() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'layout floating'

            [[on-window-detected]]
            check-further-callbacks = true
            run = 'layout floating'

            [[on-window-detected]]
            if.window-title-regex-substring = 'Picture'
            run = 'layout floating'

            [[on-window-detected]]
            if = 'true'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = 'layout floating'
            """)
        assertNil(rules.apps[0].earlierRuleWarning)
        assertEquals(rules.apps[1].earlierRuleWarning, "The rule “Windows whose title matches “Picture”” on line 9 comes first and may handle some of these windows.")
        assertEquals(rules.earlierRuleWarning(forNewApp: nil), rules.apps[1].earlierRuleWarning)
    }

    func testNameRuleWithWindowConditionMayWin() {
        let rules = read("""
            [[on-window-detected]]
            if.app-name-regex-substring = 'Notes'
            if.workspace = 'B'
            run = 'layout floating'
            """)
        assertEquals(rules.earlierRuleWarning(forNewApp: "Notes"), "The rule “Apps whose name matches “Notes”” on line 1 comes first and may handle some of these windows.")
        assertNil(rules.earlierRuleWarning(forNewApp: "Mail"))
    }

    func testNoEarlierRuleWarningWithoutAMainRule() {
        let rules = read("""
            [[on-window-detected]]
            if.window-title-regex-substring = 'Picture'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.workspace = 'B'
            run = 'layout floating'
            """)
        assertNil(rules.apps[0].earlierRuleWarning)
    }

    func testRulesAfterTheMainRuleNeverApply() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            if.window-title-regex-substring = 'Picture'
            run = 'move-node-to-workspace B'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace C'
            """, appName: { _ in "Alpha" })
        let warning = "Never applies, because Alpha's rule on line 1 comes first. Move this rule above line 1 in your config file."
        assertEquals(rules.apps[0].exceptions.map(\.title), ["Windows whose title matches “Picture”", "All windows"])
        assertEquals(rules.apps[0].exceptions.map(\.warning), [warning, warning])
    }

    func testWorkspaceListOrder() {
        let rules = read("""
            persistent-workspaces = ['3', '1', 'M']

            [mode.main.binding]
            alt-z = 'workspace Z'
            alt-shift-b = 'move-node-to-workspace B'
            alt-n = 'workspace next'
            alt-1 = 'workspace 1'

            [workspace-to-monitor-force-assignment]
            10 = 'main'
            2 = 'main'

            [[on-window-detected]]
            if.app-id = 'com.example.a'
            run = 'move-node-to-workspace T'

            [[on-window-detected]]
            if.app-id = 'com.example.b'
            run = ['layout floating', 'move-node-to-workspace M']

            [[on-window-detected]]
            if.app-id = 'com.example.c'
            run = 'move-node-to-workspace R'

            [[on-window-detected]]
            if.app-id = 'com.example.d'
            run = 'move-node-to-workspace T'
            """)
        assertEquals(rules.workspaceNames, ["3", "1", "M", "T", "R", "2", "10", "B", "Z"])
    }

    func testWorkspaceNameValidation() {
        assertEquals(checkWorkspaceName(""), .empty)
        assertEquals(checkWorkspaceName("  "), .empty)
        assertEquals(checkWorkspaceName("Q"), .valid("Q"))
        assertEquals(checkWorkspaceName(" dev "), .valid("dev"))
        assertEquals(checkWorkspaceName("next"), .invalid("“next” is a reserved name. Choose another."))
        let other = WorkspaceNameCheck.invalid("Workspace names can't contain spaces, commas, quotes or backslashes, or start with “-” or “_”.")
        for name in ["a b", "a,b", "a'b", "a\"b", "a\\b", "-a", "_a"] {
            assertEquals(checkWorkspaceName(name), other)
        }
    }

    func testBundleIdValidation() {
        for valid in ["com.apple.Safari", " com.example.my-app_2 ", "a.b"] {
            XCTAssertTrue(isValidBundleId(valid), valid)
        }
        for invalid in ["", "safari", ".com.apple", "com.apple.", "com apple.x", "com.apple'x", "com.äpple.x"] {
            XCTAssertFalse(isValidBundleId(invalid), invalid)
        }
    }

    func testSearchInTheFixtureShowsWholeRows() {
        let rules = read(windowRulesFixture)
        func matching(_ query: String) -> [String] { rules.matching(query).apps.map(\.appId) }
        assertEquals(matching("com.example.terminal"), ["com.example.terminal"])
        assertEquals(matching("next to the editor"), ["com.example.terminal"])
        assertEquals(matching("camera window"), ["com.example.player"])
        assertEquals(matching("363x363"), ["com.example.player"])
        assertEquals(matching("S"), ["com.example.music"])
        assertEquals(matching("player's"), ["com.example.player"])
        assertEquals(rules.matching("Cursorish").others.count, 1)
        assertEquals(matching("nothing like this"), [])
    }

    private let searchToml = """
        [[on-window-detected]]
        if.app-id = 'com.microsoft.VSCode'
        run = "move-node-to-workspace U"

        [[on-window-detected]]
        if.app-id = 'com.googlecode.iterm2'
        run = "move-node-to-workspace T"

        [[on-window-detected]]
        if.app-name-regex-substring = 'Cursor'
        run = "move-node-to-workspace U"

        [[on-window-detected]]
        if.app-id = 'com.apple.MobileSMS'
        run = 'move-node-to-workspace M'

        # VLC's camera player floats in a corner
        [[on-window-detected]]
        if.app-id = 'org.videolan.vlc'
        if.window-ax-identifier = '_NS:9'
        run = ['layout floating', 'place --size 363x363 top-right']

        [[on-window-detected]]
        if.app-id = 'org.videolan.vlc'
        run = 'layout floating'

        [[on-window-detected]]
        if.app-id = 'com.google.Chrome'
        run = "move-node-to-workspace 5"

        [[on-window-detected]]
        if.app-id = 'com.google.chrome.for.testing'
        run = "move-node-to-workspace 5"

        [[on-window-detected]]
        if.app-id = 'com.apple.finder'
        run = 'place 20%,15%,60%,70%'

        [[on-window-detected]]
        if.app-id = 'com.apple.Preview'
        run = 'move-node-to-monitor Example-Display'

        [[on-window-detected]]
        if.app-id = 'us.zoom.xos'
        run = 'move-node-to-monitor Example-Display'

        [[on-window-detected]]
        if.app-id = 'com.example.music'
        if.window-title-regex-substring = 'Mini'
        run = 'move-node-to-workspace U'
        """

    func testSearchMatchesWorkspacesAndTheStartOfWords() {
        let rules = read(searchToml, appName: { $0 == "com.apple.Preview" ? "Podgląd" : nil })
        func apps(_ query: String) -> [String] { rules.matching(query).apps.map(\.appId) }
        func others(_ query: String) -> [String] { rules.matching(query).others.map(\.title) }
        let all = rules.apps.map(\.appId)

        assertEquals(apps("U"), ["com.microsoft.VSCode", "com.example.music"])
        assertEquals(others("U"), ["Apps whose name matches “Cursor”"])
        assertEquals(apps("u"), apps("U"))
        assertEquals(others("u"), others("U"))
        assertEquals(apps(" U "), apps("U"))
        assertEquals(apps("5"), ["com.google.Chrome", "com.google.chrome.for.testing"])
        assertEquals(apps("float"), ["org.videolan.vlc"])
        assertEquals(apps("floating"), ["org.videolan.vlc"])
        // "google" starts the word "googlecode" too
        assertEquals(apps("com.google"), ["com.googlecode.iterm2", "com.google.Chrome", "com.google.chrome.for.testing"])
        assertEquals(apps("chrome"), ["com.google.Chrome", "com.google.chrome.for.testing"])
        assertEquals(apps("corner"), ["org.videolan.vlc"])
        assertEquals(apps("podglad"), ["com.apple.Preview"])
        assertEquals(apps("s"), [])
        assertEquals(apps("vlc"), ["org.videolan.vlc"])
        assertEquals(apps("vlc's"), ["org.videolan.vlc"])
        assertEquals(apps("VLC’s camera"), ["org.videolan.vlc"])
        assertEquals(apps("safari"), [])
        assertEquals(apps("apple mobilesms"), ["com.apple.MobileSMS"])
        assertEquals(others("s"), [])
        assertEquals(apps("app"), all)
        assertEquals(apps("rules"), all)
        assertEquals(others("rules"), others("Cursor"))
        assertEquals(apps("zzz"), [])
        assertEquals(others("zzz"), [])
        assertEquals(apps("   "), [])
    }

    func testShortQueriesDoNotNameThePane() {
        assertFalse(SettingsCategory.apps.isNamed(by: "U"))
        assertFalse(SettingsCategory.apps.isNamed(by: "ap"))
        assertFalse(SettingsCategory.apps.isNamed(by: "ules"))
        assertFalse(SettingsCategory.apps.isNamed(by: "float"))
        assertTrue(SettingsCategory.apps.isNamed(by: "App"))
        assertTrue(SettingsCategory.apps.isNamed(by: "rule"))
        assertTrue(SettingsCategory.apps.isNamed(by: "window"))
    }

    func testDeleteConfirmationListsTheCommentsThatGo() {
        let rules = read("""
            [[on-window-detected]]
            if.app-id = 'com.example.none'
            run = 'layout floating'

            # Above
            [[on-window-detected]]
            if.app-id = 'com.example.above'
            run = 'layout floating'

            [[on-window-detected]]
            if.app-id = 'com.example.inside'
            # Inside
            run = 'layout floating'

            # 1
            # 2
            # 3
            # 4
            [[on-window-detected]]
            if.app-id = 'com.example.both'
            # 5
            # 6
            run = 'layout floating'
            """, appName: { $0 == "com.example.both" ? "Both" : nil })
        let tail = "\n\nIf a comment also belongs to the rules below it, cancel and move it in your config file first."
        assertNil(rules.apps[0].deleteConfirmation)
        assertEquals(rules.apps[1].deleteConfirmation?.message, "The comment lines directly above it are deleted too:\n\n# Above" + tail)
        assertEquals(rules.apps[2].deleteConfirmation?.message, "The comment lines inside it are deleted too:\n\n# Inside")
        assertEquals(rules.apps[3].deleteConfirmation?.title, "Delete the rule for Both?")
        assertEquals(rules.apps[3].deleteConfirmation?.message, "The comment lines above and inside it are deleted too:\n\n# 1\n# 2\n# 3\n# 4\n# 5\nand 1 more line" + tail)
    }

    func testRunningAppChoices() {
        let apps = [
            RunningAppInfo(bundleId: "com.example.zed", name: "Zed", isRegular: true),
            RunningAppInfo(bundleId: "com.example.menubar", name: "menu Bar", isRegular: false),
            RunningAppInfo(bundleId: "com.example.agent", name: "Agent", isRegular: false),
            RunningAppInfo(bundleId: nil, name: "No ID", isRegular: true),
            RunningAppInfo(bundleId: "com.example.kafel", name: "Kafel", isRegular: true),
            RunningAppInfo(bundleId: "com.example.ruled", name: "Ruled", isRegular: true),
            RunningAppInfo(bundleId: "com.example.zed", name: "Zed", isRegular: true),
            RunningAppInfo(bundleId: "com.example.app10", name: "App 10", isRegular: true),
            RunningAppInfo(bundleId: "com.example.app9", name: "App 9", isRegular: true),
        ]
        let choices = runningAppChoices(apps, managedBundleIds: ["com.example.menubar"], ownBundleId: "com.example.kafel", existing: ["com.example.ruled"])
        assertEquals(choices.map(\.name), ["App 9", "App 10", "menu Bar", "Zed"])
    }
}
