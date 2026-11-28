import Foundation
import XCTest
@testable import RukeyCore

final class RukeyCLILockTests: XCTestCase {
    private struct ProcessResult {
        let status: Int32
        let standardOutput: String
        let standardError: String
    }

    func testOfflineProcessIsRejectedWhileHolderRunsAndSucceedsAfterHolderExits() throws {
        let home = try makeTemporaryHome()
        let lockURL = Self.lockURL(in: home)
        let holderURL = try makeLockHolder(in: home)
        let holder = Process()
        let readyPipe = Pipe()
        let holderErrorPipe = Pipe()
        holder.executableURL = holderURL
        holder.arguments = [lockURL.path]
        holder.standardOutput = readyPipe
        holder.standardError = holderErrorPipe
        try holder.run()
        defer {
            if holder.isRunning {
                holder.terminate()
                holder.waitUntilExit()
            }
        }

        let ready = String(decoding: readyPipe.fileHandleForReading.availableData, as: UTF8.self)
        guard ready == "acquired\n" else {
            holder.terminate()
            holder.waitUntilExit()
            let error = String(
                decoding: holderErrorPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTFail("Lock holder did not acquire the temporary lock: \(ready)\(error)")
            return
        }

        let blocked = try runCLI(["--test-conversion"], home: home)
        XCTAssertEqual(blocked.status, 1, "stdout: \(blocked.standardOutput)\nstderr: \(blocked.standardError)")
        XCTAssertTrue(
            blocked.standardError.contains("Rukey is already running."),
            "The second process must report .alreadyRunning; got: \(blocked.standardError)")

        let exited = expectation(description: "Lock holder exits after SIGTERM")
        holder.terminationHandler = { _ in exited.fulfill() }
        holder.terminate()
        wait(for: [exited], timeout: 5)
        holder.waitUntilExit()

        let afterExit = try runCLI(["--test-conversion"], home: home)
        XCTAssertEqual(
            afterExit.status, 0,
            "stdout: \(afterExit.standardOutput)\nstderr: \(afterExit.standardError)")
        XCTAssertTrue(afterExit.standardOutput.contains("--- Testing Sample Conversions ---"))
        XCTAssertTrue(afterExit.standardError.isEmpty)
    }

    func testPermissionCheckRequiresTheLockBeforeRunning() throws {
        try assertOfflineModeRequiresLock("--check-permissions")
    }

    func testConversionCheckRequiresTheLockBeforeRunning() throws {
        try assertOfflineModeRequiresLock("--test-conversion")
    }

    func testHelpRemainsLockFree() throws {
        let home = try makeTemporaryHome()
        let lock = try SingleInstanceLock.acquire(fileURL: Self.lockURL(in: home))
        defer { lock.close() }

        let result = try runCLI(["--help"], home: home)

        XCTAssertEqual(result.status, 0, "stderr: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("Usage:"))
        XCTAssertFalse(result.standardError.contains("already running"))
    }

    private func assertOfflineModeRequiresLock(
        _ argument: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let home = try makeTemporaryHome()
        let lock = try SingleInstanceLock.acquire(fileURL: Self.lockURL(in: home))
        defer { lock.close() }

        let result = try runCLI([argument], home: home)

        XCTAssertEqual(
            result.status, 1,
            "stdout: \(result.standardOutput)\nstderr: \(result.standardError)",
            file: file, line: line)
        XCTAssertTrue(
            result.standardError.contains("Rukey is already running."),
            "The offline mode must acquire the lock before doing any work; got: \(result.standardError)",
            file: file, line: line)
    }

    private func makeTemporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-cli-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return home
    }

    private static func lockURL(in home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/com.roman.rukey/rukey.lock")
    }

    private func runCLI(_ arguments: [String], home: URL) throws -> ProcessResult {
        let cli = Bundle(for: type(of: self)).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("rukey")
        XCTAssertTrue(
            FileManager.default.isExecutableFile(atPath: cli.path),
            "Missing CLI executable at \(cli.path)")
        return try runProcess(cli, arguments: arguments, home: home)
    }

    private func makeLockHolder(in home: URL) throws -> URL {
        let testFile = URL(fileURLWithPath: #filePath)
        let repositoryRoot = testFile.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let fixture = testFile.deletingLastPathComponent()
            .appendingPathComponent("LockHolder.swift.txt")
        let source = home.appendingPathComponent("main.swift")
        try String(contentsOf: fixture, encoding: .utf8).write(to: source, atomically: true, encoding: .utf8)
        let binary = home.appendingPathComponent("lock-holder")
        let compiled = try runProcess(
            URL(fileURLWithPath: "/usr/bin/swiftc"),
            arguments: [
                repositoryRoot.appendingPathComponent("Sources/RukeyCore/SingleInstanceLock.swift").path,
                source.path,
                "-o", binary.path,
            ])
        XCTAssertEqual(
            compiled.status, 0,
            "Could not compile lock holder:\n\(compiled.standardError)")
        return binary
    }

    private func runProcess(
        _ executable: URL, arguments: [String], home: URL? = nil
    ) throws -> ProcessResult {
        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = standardOutput
        process.standardError = standardError
        if let home {
            process.environment = ProcessInfo.processInfo.environment
            // CoreFoundation honors this override; HOME does not redirect FileManager's home.
            process.environment?["CFFIXED_USER_HOME"] = home.path
        }
        try process.run()
        let output = standardOutput.fileHandleForReading.readDataToEndOfFile()
        let error = standardError.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ProcessResult(
            status: process.terminationStatus,
            standardOutput: String(decoding: output, as: UTF8.self),
            standardError: String(decoding: error, as: UTF8.self))
    }
}
