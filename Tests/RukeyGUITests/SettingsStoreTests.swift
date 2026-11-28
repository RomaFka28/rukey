import Combine
import XCTest
@testable import RukeyCore
@testable import RukeyGUI

@MainActor
final class SettingsStoreTests: XCTestCase {
    private func makeStore(
        logBuffer: LogBuffer = LogBuffer()
    ) throws -> (SettingsStore, launchAgent: URL, config: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-settings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let url = base.appendingPathComponent("com.roman.rukey.plist")
        let configURL = base.appendingPathComponent("exclude.json")
        let config = RukeyConfig.load(
            excludeTerminalsFlag: false, extraBundleIDs: [], verbose: false,
            configFileURL: configURL)
        let engine = try RukeyEngine(
            config: config,
            verbose: false,
            customDictionaryFileURL: base.appendingPathComponent("custom.json"),
            strikeStoreFileURL: base.appendingPathComponent("learned.json")
        )
        let store = SettingsStore(
            engine: engine, state: SettingsState(config: config),
            configFileURL: configURL,
            launchAgentFileURL: url, logBuffer: logBuffer)
        return (store, url, configURL)
    }

    func testEnablingLaunchAtLoginWritesALaunchAgent() throws {
        let (store, url, _) = try makeStore()
        store.launchAtLogin = true
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let plist = try PropertyListSerialization.propertyList(
            from: Data(contentsOf: url), format: nil) as? [String: Any]
        XCTAssertEqual(plist?["Label"] as? String, "com.roman.rukey")
        XCTAssertNotNil((plist?["ProgramArguments"] as? [String])?.first)
        store.launchAtLogin = false
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testFailingRegistrationReportsRatherThanLying() throws {
        let (store, _, _) = try makeStore()
        store.launchAgentFileURLOverride = URL(fileURLWithPath: "/nonexistent-dir/x.plist")
        store.launchAtLogin = true
        XCTAssertFalse(store.launchAtLogin, "a failed write must not leave the checkbox on")
        XCTAssertTrue(store.lastError != nil)
    }

    func testLogFilterShowsOnlyErrors() throws {
        let buffer = LogBuffer()
        let (store, _, _) = try makeStore(logBuffer: buffer)
        buffer.log("noise", level: .debug)
        buffer.log("boom", level: .error)
        store.showOnlyErrors = true
        XCTAssertEqual(store.logLines.map(\.text), ["boom"])
    }

    func testMinPrefixLengthChangeReachesTheDetector() throws {
        let (store, _, _) = try makeStore()
        store.minPrefixLength = 4
        XCTAssertEqual(store.engine.detector.minPrefixLength, 4)
    }

    func testQueuedChangeDoesNotDropAnotherEditorsWrite() throws {
        let (store, _, configURL) = try makeStore()
        // The learning controller writes the word list straight to the file.
        RukeyConfig.update(atFileURL: configURL) { $0.excludedWords = ["ghbdtn"] }
        // The store has a change queued that has not been flushed yet.
        store.minPrefixLength = 5
        store.flushPendingWrites()
        // The flush must land on the file as it is now, not on the copy the
        // store read before the other writer ran.
        let written = RukeyConfig.load(
            excludeTerminalsFlag: false, extraBundleIDs: [], verbose: false,
            configFileURL: configURL)
        XCTAssertEqual(written.excludedWords, ["ghbdtn"])
        XCTAssertEqual(written.minPrefixLength, 5)
    }

    func testSuccessfulRetryClearsTheFlushError() throws {
        let (store, _, configURL) = try makeStore()
        try Data("{".utf8).write(to: configURL)
        store.minPrefixLength = 4
        XCTAssertFalse(store.flushPendingWrites())
        XCTAssertNotNil(store.lastError)

        RukeyConfig.write(RukeyConfig(), to: configURL)

        XCTAssertTrue(store.flushPendingWrites(), "the failed change must remain queued")
        XCTAssertNil(store.lastError)
        let written = RukeyConfig.load(
            excludeTerminalsFlag: false, extraBundleIDs: [], verbose: false,
            configFileURL: configURL)
        XCTAssertEqual(written.minPrefixLength, 4)
    }

    func testQueuedChangeDoesNotHideAnErrorBeforeItIsPersisted() throws {
        let (store, _, configURL) = try makeStore()
        try Data("{".utf8).write(to: configURL)
        store.minPrefixLength = 4
        XCTAssertFalse(store.flushPendingWrites())
        let failure = store.lastError

        store.minPrefixLength = 5

        XCTAssertEqual(store.lastError, failure, "queueing is not a successful save")
        RukeyConfig.write(RukeyConfig(), to: configURL)
        XCTAssertTrue(store.flushPendingWrites())
        XCTAssertNil(store.lastError)
    }

    func testDirectWriterErrorIsShownAndLogged() throws {
        let buffer = LogBuffer()
        let (store, _, _) = try makeStore(logBuffer: buffer)

        store.reportPersistenceError("Не удалось сохранить список слов.")

        XCTAssertEqual(store.lastError, "Не удалось сохранить список слов.")
        XCTAssertEqual(buffer.lines().last?.text, store.lastError)
        XCTAssertEqual(buffer.lines().last?.level, .error)
    }

    func testDirectWriterErrorPublishesForTheSharedBanner() throws {
        let (store, _, _) = try makeStore()
        var changeCount = 0
        let cancellable = store.objectWillChange.sink { _ in changeCount += 1 }
        defer { cancellable.cancel() }

        store.reportPersistenceError("Не удалось сохранить список приложений.")

        XCTAssertEqual(changeCount, 1, "the root settings view must refresh immediately")
    }

    func testFailedGuiLearningWriteSurfacesErrorWithoutPublishingLearnedWord() throws {
        let buffer = LogBuffer()
        let (store, _, configURL) = try makeStore(logBuffer: buffer)
        try Data("{".utf8).write(to: configURL)
        var writeResults: [Bool] = []
        var notices: [LearningNotice] = []
        let controller = UndoLearningController(
            strikeStore: store.engine.strikeStore,
            wordFilter: store.engine.wordFilter,
            thresholdProvider: { 2 },
            notifyProvider: { false },
            configWriter: { words in
                MainActor.assumeIsolated {
                    AppDelegate.persistLearnedWords(words, store: store)
                }
            },
            logBuffer: buffer)
        controller.onNotice = { notices.append($0) }

        controller.handleUndo((original: "ghb", converted: "при"))
        controller.handleUndo((original: "ghb", converted: "при"))
        writeResults.append(AppDelegate.persistLearnedWords(["ghb"], store: store))

        XCTAssertEqual(writeResults, [false], "the GUI writer must return the failed save result")
        XCTAssertEqual(
            store.lastError,
            "Не удалось сохранить слово при автообучении в exclude.json.")
        XCTAssertEqual(buffer.lines().last?.text, store.lastError)
        XCTAssertEqual(buffer.lines().last?.level, .error)
        XCTAssertTrue(store.engine.wordFilter.isEmpty, "a failed write must not publish .learned")
        XCTAssertTrue(notices.isEmpty)
    }

    func testSuccessfulDirectWordWriteClearsItsPriorError() throws {
        let (store, _, configURL) = try makeStore()
        try Data("{".utf8).write(to: configURL)
        XCTAssertFalse(store.persistExcludedWords(["ghb"]))
        store.reportPersistenceError("Не удалось сохранить список слов в exclude.json.")
        var changeCount = 0
        let cancellable = store.objectWillChange.sink { _ in changeCount += 1 }
        defer { cancellable.cancel() }

        RukeyConfig.write(RukeyConfig(), to: configURL)
        XCTAssertTrue(store.persistExcludedWords(["ghb"]))

        XCTAssertNil(store.lastError, "a successful direct write must clear its stale banner")
        XCTAssertEqual(changeCount, 1, "clearing the banner must refresh the root settings view")
    }

    func testSuccessfulDirectBundleWriteClearsItsPriorError() throws {
        let (store, _, configURL) = try makeStore()
        try Data("{".utf8).write(to: configURL)
        XCTAssertFalse(store.persistExcludedBundleIDs(["com.example.app"]))
        store.reportPersistenceError("Не удалось сохранить список приложений в exclude.json.")

        RukeyConfig.write(RukeyConfig(), to: configURL)
        XCTAssertTrue(store.persistExcludedBundleIDs(["com.example.app"]))

        XCTAssertNil(store.lastError, "a successful bundle write must clear its stale banner")
        let written = RukeyConfig.load(
            excludeTerminalsFlag: false, extraBundleIDs: [], verbose: false,
            configFileURL: configURL)
        XCTAssertEqual(written.excludedBundleIDs, ["com.example.app"])
    }

    func testSuccessfulDirectWriteKeepsAnUnrelatedQueuedFlushError() throws {
        let (store, _, configURL) = try makeStore()
        try Data("{".utf8).write(to: configURL)
        store.minPrefixLength = 4
        XCTAssertFalse(store.flushPendingWrites())
        let queuedError = store.lastError
        store.reportPersistenceError("Не удалось сохранить список слов в exclude.json.")

        RukeyConfig.write(RukeyConfig(), to: configURL)
        XCTAssertTrue(store.persistExcludedWords(["ghb"]))

        XCTAssertEqual(
            store.lastError, queuedError,
            "a direct-write success must not hide a settings change that still failed to flush")
    }
}
