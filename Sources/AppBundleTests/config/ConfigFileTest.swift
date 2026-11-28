@testable import AppBundle
import XCTest

final class ConfigFileTest: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appending(path: "kafel-config-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: home)
    }

    private var xdg: URL { home.appending(path: ".config") }

    private func create(_ relativePath: String) throws -> URL {
        let url = home.appending(path: relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func found() -> ConfigFile { findCustomConfigUrl(home: home, xdgConfigHome: xdg) }

    func testNoConfig() {
        XCTAssertNil(found().urlOrNil)
    }

    func testFallsBackToAeroSpaceConfig() throws {
        let aerospace = try create(".config/aerospace/aerospace.toml")
        XCTAssertEqual(found().urlOrNil?.path, aerospace.path)
    }

    func testKafelConfigWinsOverAeroSpaceConfig() throws {
        _ = try create(".config/aerospace/aerospace.toml")
        _ = try create(".aerospace.toml")
        let kafel = try create(".config/kafel/kafel.toml")
        XCTAssertEqual(found().urlOrNil?.path, kafel.path)
    }

    func testTwoKafelConfigsAreAmbiguous() throws {
        _ = try create(".kafel.toml")
        _ = try create(".config/kafel/kafel.toml")
        guard case .ambiguousConfigError(let candidates) = found() else { return XCTFail("Expected ambiguous config") }
        XCTAssertEqual(candidates.count, 2)
    }
}
