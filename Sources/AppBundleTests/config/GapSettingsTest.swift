@testable import AppBundle
import Common
import XCTest

@MainActor
final class GapSettingsTest: XCTestCase {
    private func gapsFrom(_ literal: String) -> DynamicConfigValue<Int> {
        let result = parseConfig("[gaps]\ninner.horizontal = \(literal)")
        assertEquals(result.errors, [])
        return result.config.gaps.inner.horizontal
    }

    func testReadsPerMonitorValues() {
        let value = gapsFrom("[{ monitor.\"built-in\" = 8 }, { monitor.\"Y34wz-30\" = 16 }, 1]")
        assertEquals(value.defaultValue, 1)
        assertEquals(value.value(forMonitor: "built-in"), 8)
        assertEquals(value.value(forMonitor: "Y34wz-30"), 16)
        assertNil(value.value(forMonitor: "main"))
    }

    func testEditsRoundTripThroughToml() {
        let value = gapsFrom("[{ monitor.\"built-in\" = 8 }, 1]")
            .withValue(12, forMonitor: "built-in")
            .withValue(20, forMonitor: "main")
            .withDefault(2)
        assertEquals(value.tomlLiteral, "[{ monitor.\"built-in\" = 12 }, { monitor.\"main\" = 20 }, 2]")
        assertEquals(gapsFrom(value.tomlLiteral), value)
    }

    func testClearingTheLastMonitorValueGivesAConstant() {
        let value = gapsFrom("[{ monitor.\"built-in\" = 8 }, 1]").withValue(nil, forMonitor: "built-in")
        assertEquals(value, .constant(1))
        assertEquals(value.tomlLiteral, "1")
    }

    func testMonitorPatternsThatNeedQuoting() {
        let value = DynamicConfigValue<Int>.constant(0).withValue(4, forMonitor: "LG UltraFine")
        assertEquals(value.tomlLiteral, "[{ monitor.\"LG UltraFine\" = 4 }, 0]")
        assertEquals(gapsFrom(value.tomlLiteral).value(forMonitor: "LG UltraFine"), 4)
    }

    func testInvalidMonitorPatternIsIgnored() {
        assertEquals(DynamicConfigValue<Int>.constant(3).withValue(4, forMonitor: "0"), .constant(3))
    }
}
