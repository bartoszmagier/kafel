@testable import AppBundle
import XCTest

final class CommandBarRankingTest: XCTestCase {
    private func window(_ id: UInt32, _ app: String, _ title: String, workspace: String = "1", bundleId: String? = nil) -> CommandBarCandidate {
        CommandBarCandidate(windowId: id, appName: app, appBundleId: bundleId ?? "id.\(app)", appPid: 1, title: title, workspace: workspace, monitor: "Built-in")
    }

    private lazy var windows = [
        window(1, "Zed", "kafel — SettingsView.swift", workspace: "U"),
        window(2, "Dia", "Linear — KAF-14", workspace: "U"),
        window(3, "Rex", "claude", workspace: "1"),
        window(4, "Wiadomości", "Wiadomości", workspace: "M"),
        window(5, "Visual Studio Code", "README.md", workspace: "U"),
        window(6, "Finder", "Ostatnie", workspace: "2"),
        window(7, "Finder", "Projects", workspace: "2"),
    ]

    private func top(_ query: String, recent: [UInt32] = [], focused: UInt32? = nil, history: CommandBarHistory = .init()) -> [UInt32] {
        CommandBarRanking.rank(query, windows, recentWindowIds: recent, focusedWindowId: focused, history: history).map(\.windowId)
    }

    func testPrefixAndFuzzyAndAcronym() {
        assertEquals(top("zed").first, 1)
        assertEquals(top("zd").first, 1)
        assertEquals(top("vsc").first, 5)
        assertEquals(top("rex").first, 3)
    }

    func testDiacriticsAreIgnored() {
        assertEquals(top("wiad").first, 4)
        assertEquals(top("wiadomosci").first, 4)
        assertEquals(top("ostat").first, 6)
    }

    func testWorkspaceAndMultipleWords() {
        assertEquals(Set(top("finder 2")), [6, 7])
        assertEquals(top("finder proj"), [7])
        assertEquals(top("m").first, 4)
    }

    func testNoMatch() {
        assertEquals(top("xyzzy"), [])
    }

    func testRecencyBreaksTies() {
        assertEquals(top("finder", recent: [7, 6]), [7, 6])
        assertEquals(top("finder", recent: [6, 7]), [6, 7])
    }

    func testEmptyQueryIsMostRecentFirstAndFocusedLast() {
        assertEquals(Array(top("", recent: [3, 1, 2], focused: 3).prefix(2)), [1, 2])
        assertEquals(top("", recent: [3, 1, 2], focused: 3).last, 3)
    }

    func testLearnedPicksWin() {
        assertEquals(top("d").first, 2) // Dia's name starts with d
        var history = CommandBarHistory()
        for _ in 0 ..< 3 { history.record(query: "d", appKey: "id.Finder") }
        assertEquals([6, 7].contains(top("d", history: history).first ?? 0), true)
    }

    func testLearnedPicksFade() {
        var history = CommandBarHistory()
        let then = Date(timeIntervalSince1970: 0)
        history.record(query: "d", appKey: "id.Finder", now: then)
        let fresh = history.boost(query: "d", appKey: "id.Finder", now: then)
        let weeksLater = history.boost(query: "d", appKey: "id.Finder", now: then.addingTimeInterval(28 * 86400))
        XCTAssertEqual(weeksLater, fresh / 4, accuracy: 0.001)
    }

    func testCompletion() {
        assertEquals(CommandBarRanking.completion("sp", best: window(9, "Spark Desktop", "Inbox")), "ark Desktop")
        assertEquals(CommandBarRanking.completion("in", best: window(9, "Spark Desktop", "Inbox")), "box")
        assertEquals(CommandBarRanking.completion("zd", best: window(1, "Zed", "x")), "")
        assertEquals(CommandBarRanking.completion("", best: window(1, "Zed", "x")), "")
    }
}
