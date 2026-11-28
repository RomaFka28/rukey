import XCTest
@testable import RukeyCore

final class BufferManagerTests: XCTestCase {
    func testAppendAtCapacityRetainsNewestTail() {
        let buffer = BufferManager()
        buffer.append(contentsOf: String(repeating: "a", count: BufferManager.maxLength))

        buffer.append(contentsOf: "ghbdtn")

        XCTAssertEqual(buffer.currentBuffer.count, BufferManager.maxLength)
        XCTAssertEqual(
            buffer.currentBuffer,
            String(repeating: "a", count: 250) + "ghbdtn"
        )
    }

    func testAppendCombiningMarkAtCapacityRetainsAllExistingGraphemes() {
        let buffer = BufferManager()
        buffer.append(contentsOf: String(repeating: "a", count: BufferManager.maxLength - 1) + "e")

        buffer.append(contentsOf: "\u{0301}")

        XCTAssertEqual(buffer.currentBuffer.count, BufferManager.maxLength)
        XCTAssertEqual(
            buffer.currentBuffer,
            String(repeating: "a", count: BufferManager.maxLength - 1) + "e\u{0301}"
        )
    }

    func testLongPasteBeginningWithCombiningMarkKeepsExactNewestGraphemeTail() {
        let buffer = BufferManager()
        buffer.append(
            contentsOf: String(repeating: "a", count: BufferManager.maxLength - 1) + "e")
        let tail = "e\u{0301}👩🏽‍💻🇷🇺"
        let paste = "\u{0301}" + String(repeating: "x", count: BufferManager.maxLength * 100) + tail

        buffer.append(contentsOf: paste)

        XCTAssertEqual(buffer.currentBuffer.count, BufferManager.maxLength)
        XCTAssertEqual(
            buffer.currentBuffer,
            String(repeating: "x", count: BufferManager.maxLength - tail.count) + tail
        )
    }

    func testDropLastRemovesNewestRetainedGrapheme() {
        let buffer = BufferManager()
        buffer.append(contentsOf: String(repeating: "a", count: BufferManager.maxLength))
        buffer.append(contentsOf: "ghbdtn")

        buffer.dropLast()

        XCTAssertEqual(buffer.currentBuffer.count, BufferManager.maxLength - 1)
        XCTAssertEqual(
            buffer.currentBuffer,
            String(repeating: "a", count: 250) + "ghbdt"
        )
    }

    func testReplaceBufferKeepsNewestTail() {
        let buffer = BufferManager()

        buffer.replaceBuffer(with: String(repeating: "x", count: 260) + "tail")

        XCTAssertEqual(buffer.currentBuffer.count, BufferManager.maxLength)
        XCTAssertEqual(
            buffer.currentBuffer,
            String(repeating: "x", count: 252) + "tail"
        )
    }
}
