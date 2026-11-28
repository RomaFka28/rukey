import XCTest
@testable import RukeyCore
@testable import RukeyGUI

@MainActor
final class AppListModelTests: XCTestCase {
    func testFailedBundleAdditionLeavesTheMonitorAndListUnchanged() {
        let monitor = SecureInputMonitor()
        var errors: [String] = []
        let model = AppListModel(
            monitor: monitor, excludeTerminals: false,
            writer: { _ in false }, terminalsWriter: { _ in },
            onPersistenceError: { errors.append($0) })

        model.add(bundleID: "com.example.app")

        XCTAssertTrue(monitor.customExcludedBundleIDs.isEmpty)
        XCTAssertEqual(model.excludedBundleIDs, [])
        XCTAssertEqual(errors.count, 1)
    }

    func testFailedBundleRemovalLeavesTheMonitorAndListUnchanged() {
        let monitor = SecureInputMonitor(customExcludedBundleIDs: ["com.example.app"])
        var errors: [String] = []
        let model = AppListModel(
            monitor: monitor, excludeTerminals: false,
            writer: { _ in false }, terminalsWriter: { _ in },
            onPersistenceError: { errors.append($0) })

        model.remove(bundleID: "com.example.app")

        XCTAssertEqual(monitor.customExcludedBundleIDs, ["com.example.app"])
        XCTAssertEqual(model.excludedBundleIDs, ["com.example.app"])
        XCTAssertEqual(errors.count, 1)
    }

    func testBundleIsPublishedToTheMonitorOnlyAfterTheWriteSucceeds() {
        let monitor = SecureInputMonitor()
        var liveDuringWrite: Set<String>?
        let model = AppListModel(
            monitor: monitor, excludeTerminals: false,
            writer: { _ in
                liveDuringWrite = monitor.customExcludedBundleIDs
                return true
            },
            terminalsWriter: { _ in })

        model.add(bundleID: "com.example.app")

        XCTAssertEqual(liveDuringWrite, [], "persistence must precede the live change")
        XCTAssertEqual(monitor.customExcludedBundleIDs, ["com.example.app"])
        XCTAssertEqual(model.excludedBundleIDs, ["com.example.app"])
    }
}
