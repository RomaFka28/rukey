import XCTest
@testable import RukeyCore

/// The erase arithmetic and the correction engine. Nothing else in the app
/// decides how many characters to delete, so a wrong number here deletes the
/// user's text.
final class EraseAndFixEngineTests: XCTestCase {
    /// A `SyntheticEventSender` that records what the engine asked for.
    private final class RecordingSender: SyntheticEventSender, @unchecked Sendable {
        private let lock = NSLock()
        private var _backspaces: [Int] = []
        private var _inserted: [String] = []
        var backspaces: [Int] { lock.withLock { _backspaces } }
        var inserted: [String] { lock.withLock { _inserted } }

        func sendBackspace(count: Int) { lock.withLock { _backspaces.append(count) } }
        func insertUnicodeString(_ string: String) { lock.withLock { _inserted.append(string) } }
    }

    /// The erase count is Backspace presses: one press deletes one grapheme
    /// cluster (verified against `NSTextView.deleteBackward`), so a family
    /// emoji needs one press even though it is eight UTF-16 units.
    func testEraseLengthCountsGraphemeClusters() {
        XCTAssertEqual("hello".erasePressCount, 5)
        XCTAssertEqual("привет".erasePressCount, 6)
        XCTAssertEqual("👨‍👩‍👧".erasePressCount, 1)
        XCTAssertEqual("👨‍👩‍👧".utf16.count, 8)
    }

    /// The engine erases exactly the number of characters it replaces and
    /// inserts the converted text.
    func testCorrectionErasesAndInserts() {
        let sender = RecordingSender()
        let engine = FixEngine(
            eventSender: sender,
            inputSourceManager: InputSourceManager()
        )
        engine.executeCorrection(
            backspacesToErase: 6, convertedText: "привет", targetLanguage: .russian)
        XCTAssertEqual(sender.backspaces, [6])
        XCTAssertEqual(sender.inserted, ["привет"])
    }

    /// A correction that replaces nothing must not send a backspace.
    func testCorrectionWithoutBackspacesSendsNone() {
        let sender = RecordingSender()
        let engine = FixEngine(
            eventSender: sender,
            inputSourceManager: InputSourceManager()
        )
        engine.executeCorrection(
            backspacesToErase: 0, convertedText: "привет", targetLanguage: .russian)
        XCTAssertTrue(sender.backspaces.isEmpty)
        XCTAssertEqual(sender.inserted, ["привет"])
    }

    /// The shipped dictionaries must load — a resource that fails to load
    /// leaves the detector with an empty trie, and every keystroke then looks
    /// like a detector bug.
    func testShippedDictionariesLoad() {
        let loader = DictionaryLoader.shared
        XCTAssertGreaterThan(loader.loadTrie(fromResource: "words_en").wordCount, 1000)
        XCTAssertGreaterThan(loader.loadTrie(fromResource: "words_ru").wordCount, 1000)
    }
}
