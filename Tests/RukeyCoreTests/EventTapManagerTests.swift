import CoreGraphics
import XCTest
@testable import RukeyCore

final class EventTapManagerTests: XCTestCase {
    private final class RecordingSender: SyntheticEventSender, @unchecked Sendable {
        private let lock = NSLock()
        private var _backspaces: [Int] = []
        private var _inserted: [String] = []

        var backspaces: [Int] { lock.withLock { _backspaces } }
        var inserted: [String] { lock.withLock { _inserted } }

        func sendBackspace(count: Int) { lock.withLock { _backspaces.append(count) } }
        func insertUnicodeString(_ string: String) { lock.withLock { _inserted.append(string) } }
    }

    private final class OptionEventRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _toggles: [(Language, Language)] = []
        private var _undos: [(Language, String)] = []
        private var _ignored: [String] = []

        var toggles: [(Language, Language)] { lock.withLock { _toggles } }
        var undos: [(Language, String)] { lock.withLock { _undos } }
        var ignored: [String] { lock.withLock { _ignored } }

        func recordToggle(from: Language, to: Language) {
            lock.withLock { _toggles.append((from, to)) }
        }

        func recordUndo(from: Language, restored: String) {
            lock.withLock { _undos.append((from, restored)) }
        }

        func recordIgnored(_ reason: String) { lock.withLock { _ignored.append(reason) } }
    }

    private func makeDetector() -> Detector {
        let enTrie = Trie()
        enTrie.insert(contentsOf: ["hello", "help", "hen"])
        let ruTrie = Trie()
        ruTrie.insert(contentsOf: ["привет"])
        return Detector(
            enTrie: enTrie,
            ruTrie: ruTrie,
            minPrefixLength: 3,
            minTargetCompletions: 1,
            customDictionary: CustomDictionary(
                fileURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("custom-\(UUID().uuidString).json")
            )
        )
    }

    private func makeManager(sender: RecordingSender) -> EventTapManager {
        let inputSources = InputSourceManager()
        let secureMonitor = SecureInputMonitor(
            secureInputCheck: { false },
            frontmostBundleID: { nil }
        )
        return EventTapManager(
            detector: makeDetector(),
            fixEngine: FixEngine(eventSender: sender, inputSourceManager: inputSources),
            secureMonitor: secureMonitor,
            inputSourceManager: inputSources
        )
    }

    private func makeEvent(_ text: String, virtualKey: UInt16 = 0) -> CGEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: virtualKey, keyDown: true)!
        let utf16 = Array(text.utf16)
        event.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
        return event
    }

    private func makeFlagsChangedEvent(
        _ flags: CGEventFlags, keyCode: Int64 = KeyCode.leftOption
    ) -> CGEvent {
        let event = CGEvent(
            keyboardEventSource: nil, virtualKey: UInt16(keyCode),
            keyDown: flags.contains(.maskAlternate))!
        event.flags = flags
        return event
    }

    private func handle(
        _ manager: EventTapManager, type: CGEventType, event: CGEvent,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        assertPassed(
            manager.handleEvent(proxy: OpaquePointer(bitPattern: 1)!, type: type, event: event),
            event: event, file: file, line: line)
    }

    private func recordUndo(on manager: EventTapManager) {
        // Arm undo so a broken tap cannot switch the live layout.
        manager.undoManager.recordCorrection(
            CorrectionDecision(
                originalText: "ghbdtn",
                convertedText: "привет",
                sourceLanguage: .english,
                targetLanguage: .russian,
                triggerRule: "test"
            )
        )
    }

    private func assertPassed(
        _ result: Unmanaged<CGEvent>?, event: CGEvent, file: StaticString = #filePath, line: UInt = #line
    ) {
        defer { result?.release() }
        XCTAssertTrue(result?.takeUnretainedValue() === event, file: file, line: line)
    }

    func testPunctuationPrefixedMultiGraphemeEventPassesThroughWithoutCorrection() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        let event = makeEvent("!руддщ")

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        assertPassed(result, event: event)
        XCTAssertEqual(manager.bufferManager.currentBuffer, "!руддщ")
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertTrue(sender.inserted.isEmpty)
        XCTAssertFalse(manager.undoManager.canUndo)
    }

    func testEmojiPrefixedMultiGraphemeEventPassesThroughWithoutCorrection() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        let event = makeEvent("🙂руддщ")

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        assertPassed(result, event: event)
        XCTAssertEqual(manager.bufferManager.currentBuffer, "🙂руддщ")
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertTrue(sender.inserted.isEmpty)
        XCTAssertFalse(manager.undoManager.canUndo)
    }

    func testMultiGraphemeUnicodeBoundaryPassesThroughWithoutCorrection() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        manager.bufferManager.replaceBuffer(with: "руддщ")
        let event = makeEvent("\nX")

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        assertPassed(result, event: event)
        XCTAssertEqual(manager.bufferManager.currentBuffer, "руддщ\nX")
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertTrue(sender.inserted.isEmpty)
        XCTAssertFalse(manager.undoManager.canUndo)
    }

    func testMultiGraphemeUnicodeBoundaryWithSpaceKeycodePassesThroughWithoutCorrection() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        manager.bufferManager.replaceBuffer(with: "руддщ")
        let event = makeEvent("\nX", virtualKey: 49)

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        assertPassed(result, event: event)
        XCTAssertEqual(manager.bufferManager.currentBuffer, "руддщ\nX")
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertTrue(sender.inserted.isEmpty)
        XCTAssertFalse(manager.undoManager.canUndo)
    }

    func testMultiGraphemeEventClearsPendingUndo() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        manager.undoManager.recordCorrection(
            CorrectionDecision(
                originalText: "ghbdtn",
                convertedText: "привет",
                sourceLanguage: .english,
                targetLanguage: .russian,
                triggerRule: "test"
            )
        )
        let event = makeEvent("!?")

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        assertPassed(result, event: event)
        XCTAssertEqual(manager.bufferManager.currentBuffer, "!?")
        XCTAssertFalse(manager.undoManager.canUndo)
    }

    func testMultiGraphemeEventBeginningWithCombiningMarkAtCapacityPassesThrough() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        manager.bufferManager.replaceBuffer(
            with: String(repeating: "a", count: BufferManager.maxLength - 1) + "e"
        )
        let event = makeEvent("\u{0301}X")

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        assertPassed(result, event: event)
        XCTAssertEqual(manager.bufferManager.currentBuffer.count, BufferManager.maxLength)
        XCTAssertEqual(
            manager.bufferManager.currentBuffer,
            String(repeating: "a", count: BufferManager.maxLength - 2) + "e\u{0301}X"
        )
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertTrue(sender.inserted.isEmpty)
        XCTAssertFalse(manager.undoManager.canUndo)
    }

    func testOptionWithModifiedMultiGraphemeEventIsIgnoredAsCombination() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        let recorder = OptionEventRecorder()
        manager.onOptionToggle = { recorder.recordToggle(from: $0, to: $1) }
        manager.onOptionUndo = { recorder.recordUndo(from: $0, restored: $1) }
        manager.onOptionIgnored = { recorder.recordIgnored($0) }

        handle(manager, type: .flagsChanged, event: makeFlagsChangedEvent(.maskAlternate))
        let event = makeEvent("e\u{0301}X")
        event.flags = .maskAlternate
        handle(manager, type: .keyDown, event: event)
        recordUndo(on: manager)
        handle(manager, type: .flagsChanged, event: makeFlagsChangedEvent([]))

        XCTAssertTrue(recorder.toggles.isEmpty)
        XCTAssertTrue(recorder.undos.isEmpty)
        XCTAssertEqual(recorder.ignored, ["option_used_in_combination"])
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertTrue(sender.inserted.isEmpty)
    }

    func testOptionTapWithoutInterveningKeyStillUndoes() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        let recorder = OptionEventRecorder()
        manager.onOptionToggle = { recorder.recordToggle(from: $0, to: $1) }
        manager.onOptionUndo = { recorder.recordUndo(from: $0, restored: $1) }
        manager.onOptionIgnored = { recorder.recordIgnored($0) }

        handle(manager, type: .flagsChanged, event: makeFlagsChangedEvent(.maskAlternate))
        recordUndo(on: manager)
        handle(manager, type: .flagsChanged, event: makeFlagsChangedEvent([]))

        XCTAssertTrue(recorder.toggles.isEmpty)
        XCTAssertEqual(recorder.undos.count, 1)
        XCTAssertEqual(recorder.undos.first?.0, .english)
        XCTAssertEqual(recorder.undos.first?.1, "ghbdtn")
        XCTAssertTrue(recorder.ignored.isEmpty)
        XCTAssertEqual(sender.backspaces, [6])
        XCTAssertEqual(sender.inserted, ["ghbdtn"])
    }

    func testSpaceKeycodeWithoutUnicodePayloadStillHandlesBoundary() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        manager.bufferManager.replaceBuffer(with: "руддщ")
        let event = makeEvent("", virtualKey: 49)

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        defer { result?.release() }
        XCTAssertNil(result)
        XCTAssertEqual(sender.backspaces, [5])
        XCTAssertEqual(sender.inserted, ["hello "])
        XCTAssertEqual(manager.bufferManager.currentBuffer, "")
        XCTAssertTrue(manager.undoManager.canUndo)
    }

    func testSingleGraphemeEventPassesThroughAndUpdatesBuffer() {
        let sender = RecordingSender()
        let manager = makeManager(sender: sender)
        let event = makeEvent("a")

        let result = manager.handleEvent(
            proxy: OpaquePointer(bitPattern: 1)!, type: .keyDown, event: event)

        assertPassed(result, event: event)
        XCTAssertEqual(manager.bufferManager.currentBuffer, "a")
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertTrue(sender.inserted.isEmpty)
        XCTAssertFalse(manager.undoManager.canUndo)
    }
}
