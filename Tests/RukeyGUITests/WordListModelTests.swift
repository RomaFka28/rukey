import XCTest
@testable import RukeyCore
@testable import RukeyGUI

@MainActor
final class WordListModelTests: XCTestCase {
    func testAddingANonBlankWordReachesTheFilter() {
        let filter = WordFilter()
        let dictionary = CustomDictionary(fileURL: temporaryURL())
        let model = WordListModel(
            filter: filter, dictionary: dictionary,
            strikeStore: StrikeStore(fileURL: temporaryURL()), writer: { _ in true })
        model.addExcluded("ghbdtn")
        XCTAssertTrue(filter.isExcluded("ghbdtn"))
    }

    func testBlankInputIsIgnored() {
        let filter = WordFilter()
        var written: [Set<String>] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: temporaryURL()),
            writer: { written.append($0); return true })
        model.addExcluded("   ")
        XCTAssertTrue(filter.isEmpty)
        XCTAssertTrue(written.isEmpty)
    }

    func testDuplicatesAreRejected() {
        let filter = WordFilter(words: ["ghbdtn"])
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: temporaryURL()), writer: { _ in true })
        model.addExcluded("ghbdtn")
        XCTAssertEqual(filter.words, ["ghbdtn"])
    }

    func testRemovingAWrittenWord() {
        let filter = WordFilter(words: ["ghbdtn"])
        var written: [Set<String>] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: temporaryURL()),
            writer: { written.append($0); return true })
        model.removeExcluded("ghbdtn")
        XCTAssertTrue(filter.isEmpty)
        XCTAssertEqual(written, [Set()])
    }

    func testTwoWordsBothPersistAsAUnion() {
        let filter = WordFilter()
        var written: [Set<String>] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: temporaryURL()),
            writer: { written.append($0); return true })
        model.addExcluded("ghbdtn")
        model.addExcluded("hello")
        XCTAssertEqual(written.last, ["ghbdtn", "hello"])
    }

    func testLearnedWordIsRemovableAndStaysGone() {
        let filter = WordFilter(words: ["ghb"])
        var written: [Set<String>] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: temporaryURL()),
            writer: { written.append($0); return true })
        model.removeExcluded("ghb")
        XCTAssertTrue(filter.isEmpty)
        XCTAssertEqual(written.last, [])
    }

    func testRemovingALearnedWordClearsItsStrikes() {
        let strikes = StrikeStore(fileURL: temporaryURL())
        _ = strikes.registerUndo(key: "ghb")
        let filter = WordFilter(words: ["ghb"])
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: strikes, writer: { _ in true })
        model.removeExcluded("ghb")
        XCTAssertEqual(strikes.strikes(for: "ghb"), 0)
        XCTAssertEqual(strikes.registerUndo(key: "ghb"), 1,
                       "re-learning must start from a fresh count, not continue at the old one")
    }

    func testClearingExcludedWordsOnlyClearsStrikesForRemovedWords() {
        let strikeURL = temporaryURL()
        let strikes = StrikeStore(fileURL: strikeURL)
        _ = strikes.registerUndo(key: "hello")
        _ = strikes.registerUndo(key: "ghb")
        _ = strikes.registerUndo(key: "ghb")
        let filter = WordFilter(words: ["hello"])
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: strikes, writer: { _ in true })

        model.clearExcluded()

        XCTAssertTrue(filter.isEmpty)
        XCTAssertEqual(strikes.strikes(for: "hello"), 0)
        XCTAssertEqual(strikes.strikes(for: "ghb"), 2)
        let reopened = StrikeStore(fileURL: strikeURL)
        XCTAssertEqual(reopened.strikes(for: "hello"), 0)
        XCTAssertEqual(reopened.strikes(for: "ghb"), 2)
    }

    func testTaughtWordsGoToTheCustomDictionaryNotTheFilter() {
        let filter = WordFilter()
        let dictionary = CustomDictionary(fileURL: temporaryURL())
        let model = WordListModel(
            filter: filter, dictionary: dictionary,
            strikeStore: StrikeStore(fileURL: temporaryURL()), writer: { _ in true })
        model.addTaught("абракадабра")
        XCTAssertTrue(dictionary.contains("абракадабра"))
        XCTAssertTrue(filter.isEmpty)
    }

    func testSuccessfulWordWritesReportPersistenceSuccess() {
        var successCount = 0
        let model = WordListModel(
            filter: WordFilter(), dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: temporaryURL()), writer: { _ in true },
            onPersistenceSuccess: { successCount += 1 })

        model.addExcluded("ghbdtn")
        model.addTaught("абракадабра")
        model.removeExcluded("ghbdtn")
        model.removeTaught("абракадабра")
        model.addExcluded("hello")
        model.addTaught("слово")
        model.clearExcluded()
        model.clearTaught()

        XCTAssertEqual(successCount, 8, "every successful direct word write must report success")
    }

    func testFailedWordWriteLeavesTheFilterAndListUnchanged() {
        let filter = WordFilter()
        var errors: [String] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: temporaryURL()),
            writer: { _ in false },
            onPersistenceError: { errors.append($0) })

        model.addExcluded("ghbdtn")

        XCTAssertTrue(filter.isEmpty)
        XCTAssertEqual(model.excludedWords, [])
        XCTAssertEqual(errors.count, 1)
    }

    func testFailedRemovalWriteLeavesTheFilterListAndStrikesUnchanged() {
        let strikes = StrikeStore(fileURL: temporaryURL())
        _ = strikes.registerUndo(key: "ghb")
        let filter = WordFilter(words: ["ghb"])
        var errors: [String] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: strikes, writer: { _ in false },
            onPersistenceError: { errors.append($0) })

        model.removeExcluded("ghb")

        XCTAssertEqual(filter.words, ["ghb"])
        XCTAssertEqual(model.excludedWords, ["ghb"])
        XCTAssertEqual(strikes.strikes(for: "ghb"), 1)
        XCTAssertEqual(errors.count, 1)
    }

    func testFailedClearWriteLeavesTheFilterListAndStrikesUnchanged() {
        let strikes = StrikeStore(fileURL: temporaryURL())
        _ = strikes.registerUndo(key: "ghb")
        let filter = WordFilter(words: ["ghb"])
        var errors: [String] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: strikes, writer: { _ in false },
            onPersistenceError: { errors.append($0) })

        model.clearExcluded()

        XCTAssertEqual(filter.words, ["ghb"])
        XCTAssertEqual(model.excludedWords, ["ghb"])
        XCTAssertEqual(strikes.strikes(for: "ghb"), 1)
        XCTAssertEqual(errors.count, 1)
    }

    func testFailedStrikeRemovalRestoresTheWrittenFilterAndLeavesItUnchanged() throws {
        let strikeURL = temporaryURL()
        try Data("{".utf8).write(to: strikeURL)
        let filter = WordFilter(words: ["ghb"])
        var written: [Set<String>] = []
        var errors: [String] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: strikeURL),
            writer: { written.append($0); return true },
            onPersistenceError: { errors.append($0) })

        model.removeExcluded("ghb")

        XCTAssertEqual(filter.words, ["ghb"])
        XCTAssertEqual(model.excludedWords, ["ghb"])
        XCTAssertEqual(written.last, ["ghb"], "the persisted list must roll back too")
        XCTAssertEqual(errors.count, 1)
    }

    func testFailedStrikeClearRestoresTheWrittenFilterAndLeavesItUnchanged() throws {
        let strikeURL = temporaryURL()
        try Data("{".utf8).write(to: strikeURL)
        let filter = WordFilter(words: ["ghb"])
        var written: [Set<String>] = []
        var errors: [String] = []
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: strikeURL),
            writer: { written.append($0); return true },
            onPersistenceError: { errors.append($0) })

        model.clearExcluded()

        XCTAssertEqual(filter.words, ["ghb"])
        XCTAssertEqual(model.excludedWords, ["ghb"])
        XCTAssertEqual(written.last, ["ghb"], "the persisted list must roll back too")
        XCTAssertEqual(errors.count, 1)
    }

    func testFailedRollbackWriteWarnsAndLeavesTheFilterAndListUnchanged() throws {
        let strikeURL = temporaryURL()
        try Data("{".utf8).write(to: strikeURL)
        let filter = WordFilter(words: ["ghb"])
        var written: [Set<String>] = []
        var writeResults = [true, false]
        var errors: [String] = []
        let writer: @MainActor (Set<String>) -> Bool = { words in
            written.append(words)
            return writeResults.removeFirst()
        }
        let model = WordListModel(
            filter: filter, dictionary: CustomDictionary(fileURL: temporaryURL()),
            strikeStore: StrikeStore(fileURL: strikeURL), writer: writer,
            onPersistenceError: { errors.append($0) })

        model.clearExcluded()

        XCTAssertEqual(filter.words, ["ghb"])
        XCTAssertEqual(model.excludedWords, ["ghb"])
        XCTAssertEqual(written.map { $0.sorted() }, [[], ["ghb"]])
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors.first?.hasSuffix("Не удалось восстановить список слов.") ?? false)
    }

    func testFailedTaughtWordWriteLeavesTheDictionaryAndListUnchanged() throws {
        let url = temporaryURL()
        let dictionary = CustomDictionary(fileURL: url)
        try Data("{".utf8).write(to: url)
        var errors: [String] = []
        let model = WordListModel(
            filter: WordFilter(), dictionary: dictionary,
            strikeStore: StrikeStore(fileURL: temporaryURL()), writer: { _ in true },
            onPersistenceError: { errors.append($0) })

        model.addTaught("абракадабра")

        XCTAssertTrue(dictionary.words.isEmpty)
        XCTAssertEqual(model.taughtWords, [])
        XCTAssertEqual(errors.count, 1)
    }

    func testFailedTaughtWordRemovalLeavesTheDictionaryAndListUnchanged() throws {
        let url = temporaryURL()
        let dictionary = CustomDictionary(fileURL: url, words: ["абракадабра"])
        try Data("{".utf8).write(to: url)
        var errors: [String] = []
        let model = WordListModel(
            filter: WordFilter(), dictionary: dictionary,
            strikeStore: StrikeStore(fileURL: temporaryURL()), writer: { _ in true },
            onPersistenceError: { errors.append($0) })

        model.removeTaught("абракадабра")

        XCTAssertEqual(dictionary.words, ["абракадабра"])
        XCTAssertEqual(model.taughtWords, ["абракадабра"])
        XCTAssertEqual(errors.count, 1)
    }

    func testClearingTaughtWordsDoesNotHideThemWhenPersistenceFails() throws {
        let url = temporaryURL()
        let dictionary = CustomDictionary(fileURL: url, words: ["абракадабра"])
        try Data("{".utf8).write(to: url)
        var errors: [String] = []
        let model = WordListModel(
            filter: WordFilter(), dictionary: dictionary,
            strikeStore: StrikeStore(fileURL: temporaryURL()), writer: { _ in true },
            onPersistenceError: { errors.append($0) })

        model.clearTaught()

        XCTAssertEqual(model.taughtWords, ["абракадабра"])
        XCTAssertTrue(dictionary.contains("абракадабра"))
        XCTAssertEqual(errors.count, 1)
    }
}

/// A fresh path under the system temporary directory, so no test reads or
/// writes the real `~/.config/rukey`.
private func temporaryURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("rukey-wordlist-\(UUID().uuidString).json")
}
