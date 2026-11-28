import Foundation
import XCTest
@testable import RukeyApp
@testable import RukeyCore

final class RukeyCLIPersistenceTests: XCTestCase {
    func testFailedLearningSaveReportsAnErrorAndReturnsFalse() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-cli-\(UUID().uuidString).json")
        let corrupt = Data("{".utf8)
        try corrupt.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        var errors: [String] = []

        let saved = RukeyMain.saveLearnedWords(
            ["ghb"], excludeTerminalsFlag: false, extraBundleIDs: [],
            atFileURL: url, reportError: { errors.append($0) })

        XCTAssertFalse(saved)
        XCTAssertEqual(errors.count, 1)
        guard errors.count == 1 else { return }
        XCTAssertTrue(errors[0].contains("save"), "the CLI must clearly report a failed save")
        XCTAssertTrue(errors[0].contains(url.path))
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    func testLearningSaveForwardsLaunchFlagsToTheConfigUpdate() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-cli-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var errors: [String] = []

        let saved = RukeyMain.saveLearnedWords(
            ["ghb"], excludeTerminalsFlag: true, extraBundleIDs: ["com.example.cli"],
            atFileURL: url, reportError: { errors.append($0) })

        XCTAssertTrue(saved)
        XCTAssertTrue(errors.isEmpty)
        let written = RukeyConfig.load(
            excludeTerminalsFlag: false, extraBundleIDs: [], verbose: false,
            configFileURL: url)
        XCTAssertEqual(written.excludedWords, ["ghb"])
        XCTAssertTrue(written.excludeTerminals)
        XCTAssertEqual(written.excludedBundleIDs, ["com.example.cli"])
    }
}
