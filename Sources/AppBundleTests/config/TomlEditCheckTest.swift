@testable import AppBundle
import XCTest

final class TomlEditCheckTest: XCTestCase {
    private let old = "a = 1\n[gaps]\ninner.horizontal = 8\n"

    func testAcceptsExactlyTheIntendedChange() {
        assertTrue(tomlEditKeepsEverythingElse(old: old, new: "a = 1\n[gaps]\ninner.horizontal = 4\n") {
            $0.setValue(.int(4), at: ["gaps", "inner", "horizontal"])
        })
        assertTrue(tomlEditKeepsEverythingElse(old: old, new: "a = 1\n[gaps]\ninner = { vertical = 2, horizontal = 8 }\n\n[root]\nb = 'x'\n") {
            $0.setValue(.int(2), at: ["gaps", "inner", "vertical"])
            $0.setValue(.string("x"), at: ["root", "b"])
        })
    }

    func testRejectsUnrelatedChange() {
        assertFalse(tomlEditKeepsEverythingElse(old: old, new: "a = 2\n[gaps]\ninner.horizontal = 4\n") {
            $0.setValue(.int(4), at: ["gaps", "inner", "horizontal"])
        })
    }

    func testRejectsMissingChange() {
        assertFalse(tomlEditKeepsEverythingElse(old: old, new: old) {
            $0.setValue(.int(4), at: ["gaps", "inner", "horizontal"])
        })
    }

    func testRejectsUndecodableText() {
        assertFalse(tomlEditKeepsEverythingElse(old: old, new: "a = \n") { _ in })
        assertFalse(tomlEditKeepsEverythingElse(old: "[[x]\n", new: old) { _ in })
    }

    func testRemovingTheLastArrayElementRemovesTheKey() {
        assertTrue(tomlEditKeepsEverythingElse(old: "a = 1\n[[r]]\nb = 1\n", new: "a = 1\n") { data in
            data.updateArray("r") { $0.removeLast() }
        })
    }

    func testIntroducedErrorsIgnoreIndicesAndCountDuplicates() {
        let old = [ConfigParseDiagnostic(.rootKey("on-window-detected") + .index(3), "Unknown key")]
        assertEquals(introducedConfigErrors(old: old, new: [.init(.rootKey("on-window-detected") + .index(2), "Unknown key")]), [])
        assertEquals(
            introducedConfigErrors(old: old, new: [
                .init(.rootKey("on-window-detected") + .index(2), "Unknown key"),
                .init(.rootKey("on-window-detected") + .index(4), "Unknown key"),
            ]),
            ["[ERROR] on-window-detected[4]: Unknown key"],
        )
    }
}
