import Foundation

struct CommandBarCandidate: Equatable, Identifiable {
    let windowId: UInt32
    let appName: String
    let appBundleId: String?
    let appPid: Int32
    let title: String
    let workspace: String
    let monitor: String

    var id: UInt32 { windowId }
    var appKey: String { appBundleId ?? appName }
}

enum CommandBarRanking {
    /// Lowercased with diacritics removed, so "wiad" finds "Wiadomości"
    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    /// How well the query matches the window, or nil if it doesn't. Every word of the query has to match
    static func matchScore(_ query: String, _ candidate: CommandBarCandidate) -> Double? {
        let tokens = normalize(query).split(separator: " ").map(String.init)
        if tokens.isEmpty { return 0 }
        let appName = normalize(candidate.appName)
        let title = normalize(candidate.title)
        let workspace = normalize(candidate.workspace)
        var total = 0.0
        for token in tokens {
            let scores = [
                textScore(token, appName, weight: 1.0),
                textScore(token, title, weight: 0.6),
                token == workspace ? 55.0 : nil,
            ].compactMap { $0 }
            guard let best = scores.max() else { return nil }
            total += best
        }
        return total
    }

    private static func textScore(_ token: String, _ text: String, weight: Double) -> Double? {
        if text.isEmpty { return nil }
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let score: Double? = if text == token {
            100
        } else if text.hasPrefix(token) {
            80
        } else if words.contains(where: { $0.hasPrefix(token) }) {
            60
        } else if token.count >= 2 && String(words.compactMap(\.first)).hasPrefix(token) {
            55
        } else if text.contains(token) {
            40
        } else {
            fuzzyScore(token, text)
        }
        return score.map { $0 * weight }
    }

    /// The token's letters appear in order: the tighter they're packed, the better
    private static func fuzzyScore(_ token: String, _ text: String) -> Double? {
        var remaining = token[...]
        var firstMatch: String.Index? = nil
        var lastMatch: String.Index? = nil
        for index in text.indices where remaining.first == text[index] {
            if firstMatch == nil { firstMatch = index }
            lastMatch = index
            remaining = remaining.dropFirst()
            if remaining.isEmpty { break }
        }
        guard remaining.isEmpty, let firstMatch, let lastMatch else { return nil }
        let span = text.distance(from: firstMatch, to: lastMatch) + 1
        return 25 * Double(token.count) / Double(span)
    }

    /// Windows that match the query, best first. With an empty query: most recently used first and the focused window last,
    /// so Enter goes back to the previous window
    static func rank(
        _ query: String,
        _ candidates: [CommandBarCandidate],
        recentWindowIds: [UInt32],
        focusedWindowId: UInt32?,
        history: CommandBarHistory,
        now: Date = Date(),
    ) -> [CommandBarCandidate] {
        func recencyIndex(_ candidate: CommandBarCandidate) -> Int { recentWindowIds.firstIndex(of: candidate.windowId) ?? recentWindowIds.count }
        if normalize(query).trimmingCharacters(in: .whitespaces).isEmpty {
            return candidates
                .sorted { (recencyIndex($0), $0.appName, $0.title) < (recencyIndex($1), $1.appName, $1.title) }
                .sorted { ($0.windowId == focusedWindowId ? 1 : 0) < ($1.windowId == focusedWindowId ? 1 : 0) }
        }
        let scored: [(CommandBarCandidate, Double)] = candidates.compactMap { candidate in
            guard let match = matchScore(query, candidate) else { return nil }
            let recency = 15 / Double(1 + recencyIndex(candidate))
            let learned = history.boost(query: query, appKey: candidate.appKey, now: now)
            return (candidate, match + recency + learned)
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// The rest of the best match's name or title, shown after what was typed. Tab accepts it
    static func completion(_ query: String, best: CommandBarCandidate?) -> String {
        guard let best, !query.isEmpty else { return "" }
        for text in [best.appName, best.title] where normalize(text).hasPrefix(normalize(query)) && text.count > query.count {
            return String(text.dropFirst(query.count))
        }
        return ""
    }
}

/// Which app was picked for which query, so the same letters keep finding the same window
struct CommandBarHistory: Codable, Equatable {
    struct Pick: Codable, Equatable {
        var count: Int
        var lastPicked: Date
    }

    private(set) var picks: [String: [String: Pick]] = [:]

    mutating func record(query: String, appKey: String, now: Date = Date()) {
        let key = CommandBarRanking.normalize(query).trimmingCharacters(in: .whitespaces)
        if key.isEmpty { return }
        var pick = picks[key]?[appKey] ?? Pick(count: 0, lastPicked: now)
        pick.count += 1
        pick.lastPicked = now
        picks[key, default: [:]][appKey] = pick
    }

    /// Halves every two weeks without a pick
    func boost(query: String, appKey: String, now: Date) -> Double {
        let key = CommandBarRanking.normalize(query).trimmingCharacters(in: .whitespaces)
        guard let pick = picks[key]?[appKey] else { return 0 }
        let days = max(0, now.timeIntervalSince(pick.lastPicked) / 86400)
        return 30 * log2(1 + Double(pick.count)) * pow(0.5, days / 14)
    }
}
