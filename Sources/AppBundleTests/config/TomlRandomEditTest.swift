@testable import AppBundle
import XCTest

/// Random sequences of the Apps pane's edits on the fixture. Every file in between must parse,
/// and every edit must change only its own block. A failure names the seed and the step to replay.
@MainActor
final class TomlRandomEditTest: XCTestCase {
    private let rulesPath = [windowRulesKey]

    func testRandomEditSequences() throws {
        let variants = [windowRulesFixture, windowRulesFixtureCrLf, windowRulesFixtureWithoutFinalNewline]
        for seed in 1 ... 20 {
            var random = SplitMix64(seed: UInt64(seed))
            let text = variants[seed % variants.count]
            let result = parseConfig(text)
            var file = ParsedFile(text: text, result: result, rules: WindowRules.read(text: text, config: result.config, errors: result.errors, appName: { _ in nil }))
            let usesCrLf = seed % variants.count == 1
            for step in 0 ..< 50 {
                file = try randomEdit(file, &random, context: "seed \(seed), step \(step)")
                if usesCrLf {
                    XCTAssertFalse(Array(file.text).contains("\n"), "seed \(seed), step \(step): a bare line feed in a CRLF file")
                }
            }
        }
    }

    private struct ParsedFile {
        let text: String
        let result: ParseConfigResult
        let rules: WindowRules
    }

    private func randomEdit(_ file: ParsedFile, _ random: inout SplitMix64, context: String) throws -> ParsedFile {
        let (old, oldResult, rules) = (file.text, file.result, file.rules)
        let editable = rules.apps.filter { $0.main?.editAction != nil }
        let actions = [RuleAction.floating, .workspace("R\(random.next() % 20)")] + rules.workspaceNames.map { RuleAction.workspace($0) }
        let action = actions[Int(random.next() % UInt64(actions.count))]
        var editor = TomlTextEditor(old)
        let appId: String
        let change: (inout OrderedJson.JsonDict) -> Void
        let expectedAction: RuleAction?

        switch editable.isEmpty ? 2 : random.next() % 3 {
            case 0:
                let main = editable[Int(random.next() % UInt64(editable.count))].main!
                appId = main.appId!
                try editor.rewriteString(arrayTable: rulesPath, index: main.index, key: ["run"], to: action.command, expecting: main.text.snapshot)
                assertChangeIsInside(old, editor.text, block: main.text.snapshot, index: main.index, context)
                change = { data in
                    data.updateArray(windowRulesKey) { rules in
                        var rule = rules[main.index].asDictOrNil!
                        rule["run"] = rule["run"]?.asArrayOrNil == nil ? .string(action.command) : .array([.string(action.command)])
                        rules[main.index] = .dict(rule)
                    }
                }
                expectedAction = action
            case 1:
                let main = editable[Int(random.next() % UInt64(editable.count))].main!
                appId = main.appId!
                try editor.deleteArrayTableBlock(rulesPath, index: main.index, expecting: main.text.snapshot)
                assertOnlyBlockRemoved(old, editor.text, block: main.text.snapshot, context)
                change = { data in data.updateArray(windowRulesKey) { $0.remove(at: main.index) } }
                expectedAction = nil
            default:
                let noRule = rules.apps.filter { $0.main == nil }
                appId = noRule.isEmpty || random.next() % 2 == 0 ? "com.example.random\(random.next() % 1000)" : noRule[0].appId
                guard rules.group(forAppId: appId)?.main == nil else { return file }
                try editor.appendArrayTableBlock(rulesPath, entries: [(["if", "app-id"], appId), (["run"], action.command)])
                XCTAssertTrue(Array(editor.text).starts(with: Array(old)), "\(context): append changed the existing text")
                change = { data in
                    data.updateArray(windowRulesKey) { $0.append(.dict(["if": .dict(["app-id": .string(appId)]), "run": .string(action.command)])) }
                }
                expectedAction = action
        }

        let new = editor.text
        let newResult = parseConfig(new)
        assertEquals(introducedConfigErrors(old: oldResult.errors, new: newResult.errors), [], additionalMsg: context)
        XCTAssertTrue(tomlEditKeepsEverythingElse(old: old, new: new, change: change), "\(context): the data changed beyond the edit")
        let reread = WindowRules.read(text: new, config: newResult.config, errors: newResult.errors, appName: { _ in nil })
        assertEquals(reread.state, .ok, additionalMsg: context)
        assertEquals(reread.group(forAppId: appId)?.action, expectedAction, additionalMsg: context)
        return ParsedFile(text: new, result: newResult, rules: reread)
    }

    /// The new text is the old one with the block's text replaced by its new text
    private func assertChangeIsInside(_ old: String, _ new: String, block: String, index: Int, _ context: String) {
        guard let range = old.range(of: block), let newBlock = try? TomlTextEditor(new).arrayTableBlocks(rulesPath)[index].snapshot else {
            return XCTFail("\(context): the edited block isn't found")
        }
        assertEquals(old.replacingCharacters(in: range, with: newBlock), new, additionalMsg: "\(context): the edit changed text outside its block")
    }

    /// The new text is the old one without the block and at most some blank space next to it
    private func assertOnlyBlockRemoved(_ old: String, _ new: String, block: String, _ context: String) {
        guard let range = old.range(of: block) else { return XCTFail("\(context): the block isn't found") }
        let blockStart = old.distance(from: old.startIndex, to: range.lowerBound)
        let (old, new) = (Array(old), Array(new))
        let blockEnd = blockStart + block.count
        let removedCount = old.count - new.count
        var start = blockStart
        while true {
            let end = start + removedCount
            if end >= blockEnd, end <= old.count, old[blockEnd ..< end].allSatisfy(\.isWhitespace), old[start ..< blockStart].allSatisfy(\.isWhitespace),
               Array(old[..<start] + old[end...]) == new
            {
                return
            }
            guard start > 0, old[start - 1].isWhitespace else { break }
            start -= 1
        }
        XCTFail("\(context): delete removed more than the block and blank space next to it")
    }
}

/// A small seeded random number generator, so a failing sequence can be replayed
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
