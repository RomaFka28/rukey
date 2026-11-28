import XCTest
@testable import RukeyCore

final class SingleInstanceLockTests: XCTestCase {
    private func makeLockURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-lock-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory.appendingPathComponent("rukey.lock")
    }

    func testDefaultLockLivesUnderApplicationSupport() {
        XCTAssertEqual(
            SingleInstanceLock.defaultFileURL.path,
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(
                    "Library/Application Support/com.roman.rukey/rukey.lock").path)
    }

    func testFirstAcquisitionCreatesTheDirectoryAndSucceeds() throws {
        let lockURL = makeLockURL()

        let lock = try SingleInstanceLock.acquire(fileURL: lockURL)

        XCTAssertTrue(FileManager.default.fileExists(atPath: lockURL.path))
        lock.close()
    }

    func testSecondAcquisitionWhileTheFirstIsHeldFails() throws {
        let lockURL = makeLockURL()
        let first = try SingleInstanceLock.acquire(fileURL: lockURL)

        XCTAssertThrowsError(try SingleInstanceLock.acquire(fileURL: lockURL)) { error in
            XCTAssertEqual(error as? SingleInstanceLockError, .alreadyRunning)
        }

        first.close()
    }

    func testAlreadyRunningErrorIsClear() {
        XCTAssertEqual(
            SingleInstanceLockError.alreadyRunning.localizedDescription,
            "Rukey is already running.")
    }

    func testSystemFailureIdentifiesTheOperationAndPath() {
        let error = SingleInstanceLockError.systemFailed(
            operation: "open", path: "/tmp/rukey.lock", code: EIO)

        XCTAssertEqual(
            error.localizedDescription,
            "Could not open /tmp/rukey.lock: Input/output error.")
    }

    func testAcquisitionReportsWhenTheLockPathCannotBeOpened() throws {
        let lockURL = makeLockURL()
        try FileManager.default.createDirectory(
            at: lockURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(try SingleInstanceLock.acquire(fileURL: lockURL)) { error in
            guard let lockError = error as? SingleInstanceLockError,
                case .systemFailed(let operation, _, _) = lockError
            else {
                return XCTFail("Expected a lock system failure, got \(error)")
            }
            XCTAssertEqual(operation, "open")
        }
    }

    func testAcquisitionSucceedsAfterCloseWithoutDeletingTheLockFile() throws {
        let lockURL = makeLockURL()
        let first = try SingleInstanceLock.acquire(fileURL: lockURL)
        first.close()
        first.close()

        XCTAssertTrue(FileManager.default.fileExists(atPath: lockURL.path))
        let second = try SingleInstanceLock.acquire(fileURL: lockURL)
        second.close()
    }

    func testDeinitReleasesTheLock() throws {
        let lockURL = makeLockURL()
        var first: SingleInstanceLock? = try SingleInstanceLock.acquire(fileURL: lockURL)
        XCTAssertNotNil(first)
        first = nil

        let second = try SingleInstanceLock.acquire(fileURL: lockURL)
        second.close()
    }

    func testAcquisitionTruncatesStaleContentsAndWritesThePID() throws {
        let lockURL = makeLockURL()
        try FileManager.default.createDirectory(
            at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("stale pid from a previous process\n".utf8).write(to: lockURL)

        let lock = try SingleInstanceLock.acquire(fileURL: lockURL)

        XCTAssertEqual(
            try String(contentsOf: lockURL, encoding: .utf8),
            "\(getpid())\n")
        lock.close()
    }
}
