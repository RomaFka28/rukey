import XCTest
@testable import RukeyCore
@testable import RukeyGUI

@MainActor
final class AppDelegateTests: XCTestCase {
    func testLaunchFailureMessageClearlyReportsDuplicateInstance() {
        let message = AppDelegate.launchFailureMessage(
            SingleInstanceLockError.alreadyRunning)

        XCTAssertEqual(
            message,
            "Не удалось запустить Rukey: Rukey is already running.")
    }

    func testFailedFlushCancelsTerminationBeforeStoppingTheTap() {
        var events: [String] = []

        let reply = AppDelegate.terminationReply(
            flushPendingWrites: {
                events.append("flush")
                return false
            },
            stopTap: { events.append("stop") })

        XCTAssertEqual(reply, .terminateCancel)
        XCTAssertEqual(events, ["flush"])
    }

    func testSuccessfulFlushStopsTheTapBeforeTermination() {
        var events: [String] = []

        let reply = AppDelegate.terminationReply(
            flushPendingWrites: {
                events.append("flush")
                return true
            },
            stopTap: { events.append("stop") })

        XCTAssertEqual(reply, .terminateNow)
        XCTAssertEqual(events, ["flush", "stop"])
    }

    func testMenuWordRemovalWriteFailureLeavesTheFilterAndStrikesUnchanged() {
        let strikes = StrikeStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-menu-\(UUID().uuidString).json"))
        _ = strikes.registerUndo(key: "ghb")
        let filter = WordFilter(words: ["ghb"])
        var errors: [String] = []

        let removed = AppDelegate.removeLearnedWord(
            "ghb", filter: filter, strikeStore: strikes,
            writer: { _ in false }, reportError: { errors.append($0) })

        XCTAssertFalse(removed)
        XCTAssertEqual(filter.words, ["ghb"])
        XCTAssertEqual(strikes.strikes(for: "ghb"), 1)
        XCTAssertEqual(errors.count, 1)
    }

    func testMenuWordRemovalStrikeFailureRestoresTheConfigAndLeavesTheFilterUnchanged() throws {
        let strikeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-menu-\(UUID().uuidString).json")
        try Data("{".utf8).write(to: strikeURL)
        let filter = WordFilter(words: ["ghb"])
        var written: [Set<String>] = []
        var errors: [String] = []

        let removed = AppDelegate.removeLearnedWord(
            "ghb", filter: filter, strikeStore: StrikeStore(fileURL: strikeURL),
            writer: { written.append($0); return true },
            reportError: { errors.append($0) })

        XCTAssertFalse(removed)
        XCTAssertEqual(filter.words, ["ghb"])
        XCTAssertEqual(written.last, ["ghb"])
        XCTAssertEqual(errors.count, 1)
    }

    func testMenuWordRemovalPublishesOnlyAfterBothWritesSucceed() {
        let strikes = StrikeStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-menu-\(UUID().uuidString).json"))
        _ = strikes.registerUndo(key: "ghb")
        let filter = WordFilter(words: ["ghb"])
        var written: [Set<String>] = []

        let removed = AppDelegate.removeLearnedWord(
            "ghb", filter: filter, strikeStore: strikes,
            writer: { written.append($0); return true }, reportError: { _ in })

        XCTAssertTrue(removed)
        XCTAssertTrue(filter.words.isEmpty)
        XCTAssertEqual(strikes.strikes(for: "ghb"), 0)
        XCTAssertEqual(written, [[]])
    }
}
