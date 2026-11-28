import XCTest
@testable import RukeyCore

final class DetectorTests: XCTestCase {
    /// An always-empty custom dictionary on a private temporary file.
    ///
    /// `Detector.init` defaults `customDictionary` to `CustomDictionary()`, which
    /// reads `~/.config/rukey/custom.json`. Every construction in this suite passes
    /// one explicitly so no test depends on — or writes to — the real config
    /// directory of whoever runs it.
    private func makeEmptyCustomDictionary() -> CustomDictionary {
        CustomDictionary(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-\(UUID().uuidString).json"))
    }

    private func makeDetector(
        minTargetCompletions: Int = 3,
        minPrefixLength: Int = 3
    ) -> Detector {
        Detector(
            enTrie: TestDictionaries.enTrie,
            ruTrie: TestDictionaries.ruTrie,
            minPrefixLength: minPrefixLength,
            minTargetCompletions: minTargetCompletions,
            customDictionary: makeEmptyCustomDictionary()
        )
    }

    func testFullWordLatinTypingRussianLayoutConverts() {
        let decision = makeDetector().evaluateFullWord(
            buffer: "ghbdtn", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "привет")
        XCTAssertEqual(decision?.triggerRule, "full_word_en_to_ru")
    }

    func testFullWordRussianTypingLatinLayoutConverts() {
        let decision = makeDetector().evaluateFullWord(
            buffer: "руддщ", currentLanguage: .russian)
        XCTAssertEqual(decision?.convertedText, "hello")
        XCTAssertEqual(decision?.triggerRule, "full_word_ru_to_en")
    }

    func testValidWordIsLeftAlone() {
        XCTAssertNil(makeDetector().evaluateFullWord(buffer: "привет", currentLanguage: .russian))
    }

    func testCapitalisedWordBehavesLikeLowercase() {
        // Capitalisation is carried through the mapping table, not stripped:
        // "Ghbdtn" yields "Привет". Identical behaviour, capital P preserved.
        let decision = makeDetector().evaluateFullWord(
            buffer: "Ghbdtn", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "Привет")
        XCTAssertEqual(decision?.triggerRule, "full_word_en_to_ru")
    }

    func testJunkBackedPrefixDoesNotFlipOnTheFly() {
        // "ghb" -> "при" is backed by exactly two RU entries (привет, приветствие),
        // one below the bar of 3 — the mid-word flip must not fire.
        // (testWellBackedPrefixFlipsOnTheFly flips the very same buffer at a bar of 2.)
        XCTAssertNil(makeDetector(minTargetCompletions: 3).evaluate(
            buffer: "ghb", currentLanguage: .english))
    }

    func testWellBackedPrefixFlipsOnTheFly() {
        // "ghb" -> "при": two dictionary entries sit behind "при"
        // (привет, приветствие), which clears the junk-backed-prefix bar.
        let decision = makeDetector(minTargetCompletions: 2).evaluate(
            buffer: "ghb", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "при")
        XCTAssertEqual(decision?.triggerRule, "en_invalid_prefix_ru_valid")
    }

    func testShortBufferIsIgnored() {
        XCTAssertNil(makeDetector().evaluate(buffer: "be", currentLanguage: .english))
    }

    func testPunctuatedTokenConvertsVerbatimEdges() {
        let decision = makeDetector().evaluateFullWord(
            buffer: "ghbdtn,", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "привет,")
    }

    func testTrailingPunctuationOnlyRunIsIgnored() {
        XCTAssertNil(makeDetector().evaluateFullWord(buffer: "hello!", currentLanguage: .english))
    }

    // MARK: - Word filter

    private func makeFilteredDetector(
        excluding words: Set<String>
    ) -> (Detector, WordFilter) {
        let filter = WordFilter(words: words)
        let detector = Detector(
            enTrie: TestDictionaries.enTrie,
            ruTrie: TestDictionaries.ruTrie,
            minPrefixLength: 3,
            minTargetCompletions: 2,
            wordFilter: filter,
            customDictionary: makeEmptyCustomDictionary()
        )
        return (detector, filter)
    }

    func testExcludedFullWordIsNotConverted() {
        let (detector, _) = makeFilteredDetector(excluding: ["ghbdtn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english))
    }

    func testExcludedWordStopsTheMidWordFlip() {
        let (detector, _) = makeFilteredDetector(excluding: ["ghbdtn"])
        XCTAssertNil(detector.evaluate(buffer: "ghb", currentLanguage: .english))
    }

    func testCapitalisedExcludedWordIsStillExcluded() {
        let (detector, _) = makeFilteredDetector(excluding: ["ghbdtn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "Ghbdtn", currentLanguage: .english))
    }

    func testExclusionIsPerInputNotPerResult() {
        // "привет" is in the filter only as the Russian spelling, so the Latin
        // typing that produces it is unaffected.
        let (detector, _) = makeFilteredDetector(excluding: ["привет"])
        let decision = detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "привет")
    }

    func testUnrelatedWordsKeepConverting() {
        let (detector, _) = makeFilteredDetector(excluding: ["ghbdtn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english))
        // "ntcn" is the Latin typing of "тест"; excluding "ghbdtn" must not stop it.
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "ntcn", currentLanguage: .english)?.convertedText,
            "тест")
    }

    func testPunctuatedExcludedWordIsBlockedLikeTheBareWord() {
        let (detector, _) = makeFilteredDetector(excluding: ["ghbdtn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "ghbdtn,", currentLanguage: .english))
        XCTAssertNil(detector.evaluateFullWord(buffer: ",ghbdtn", currentLanguage: .english))
    }

    func testExcludedPrefixIsBlockedOnThePunctuatedPathToo() {
        // "ntcnbhjdfnm" is the Latin typing of "тестировать" and "ntcn" is a prefix
        // of it — the Latin typing of "тест", which IS in the dictionary. Excluding
        // the longer word must not let its prefix convert on the punctuated path,
        // where the check has to be a prefix test, not an exact one.
        let (detector, _) = makeFilteredDetector(excluding: ["ntcnbhjdfnm"])
        XCTAssertNil(detector.evaluate(buffer: "ntcn", currentLanguage: .english))
        XCTAssertNil(detector.evaluateFullWord(buffer: "ntcn,", currentLanguage: .english))
        XCTAssertNil(detector.evaluateFullWord(buffer: ",ntcn", currentLanguage: .english))
    }

    func testEmptyFilterLeavesEveryBehaviourUnchanged() {
        let (detector, _) = makeFilteredDetector(excluding: [])
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english)?.convertedText,
            "привет")
    }

    func testFilterSwappedAtRuntimeTakesEffectImmediately() {
        let (detector, filter) = makeFilteredDetector(excluding: [])
        XCTAssertNotNil(detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english))
        filter.replaceAll(with: ["ghbdtn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english))
    }

    // MARK: - Custom dictionary

    private func makeTaughtDetector(words: Set<String>) -> (Detector, CustomDictionary) {
        // A per-test temporary file: `replaceAll` writes to disk, and tests must
        // never touch the real ~/.config/rukey/custom.json.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-\(UUID().uuidString).json")
        let dictionary = CustomDictionary(fileURL: url, words: words)
        let detector = Detector(
            enTrie: TestDictionaries.enTrie,
            ruTrie: TestDictionaries.ruTrie,
            minPrefixLength: 3,
            minTargetCompletions: 2,
            customDictionary: dictionary
        )
        return (detector, dictionary)
    }

    func testTaughtWordConvertsAtWordBoundary() {
        // "заозкздзаоз" is exactly what "pfjprplpfjp" spells. The word is kept
        // comma-free so this stays a run-path test: `б` sits on the comma key,
        // so a word containing it types with an interior comma and is handled
        // by the punctuated path instead (see the interior-punctuation tests).
        let (detector, _) = makeTaughtDetector(words: ["заозкздзаоз"])
        let decision = detector.evaluateFullWord(
            buffer: "pfjprplpfjp", currentLanguage: .russian)
        XCTAssertEqual(decision?.convertedText, "заозкздзаоз")
    }

    func testTaughtWordAlsoEnablesTheMidWordFlip() {
        let (detector, _) = makeTaughtDetector(words: ["заозкздзаоз"])
        // Flipping at "pfj" is better UX than waiting for the boundary: the
        // remaining keys then spell "зкздзаоз" in the target layout and the
        // whole word lands correctly either way.
        XCTAssertEqual(detector.evaluate(buffer: "pfj", currentLanguage: .russian)?.convertedText, "зао")
    }

    func testTaughtWordIsNotConvertedBack() {
        // A word the user taught in Russian must survive being read as English.
        let (detector, _) = makeTaughtDetector(words: ["заозкздзаоз"])
        XCTAssertNil(detector.evaluateFullWord(
            buffer: "заозкздзаоз", currentLanguage: .russian))
    }

    func testTaughtWordIsNotConvertedBackEvenWhenItsLatinFormIsReal() {
        // The discriminating fixture for the *current*-side widening: "руддщ"
        // spells "hello", a real English dictionary word, so without
        // `isCurrentValid` widening the classic flip fires and returns hello.
        // With it, the taught word wins. The заозкздзаоз pair cannot show this —
        // there the converted side is not a word at all, so the branch is
        // unreachable either way and the mutation survives.
        let (detector, _) = makeTaughtDetector(words: ["руддщ"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "руддщ", currentLanguage: .russian))
        // Positive control: without the taught word the very same pair converts,
        // so the nil above cannot be a dead path.
        let (control, _) = makeTaughtDetector(words: [])
        XCTAssertEqual(
            control.evaluateFullWord(buffer: "руддщ", currentLanguage: .russian)?.convertedText,
            "hello")
    }

    func testTaughtWordDoesNotLicenseReverseConversion() {
        // Teaching a word teaches what may be typed, not what it may become:
        // the taught Russian word is never itself flipped into Latin.
        let (detector, _) = makeTaughtDetector(words: ["заозкздзаоз"])
        XCTAssertFalse(
            detector.customDictionary.contains("pfjprplpfjp"),
            "the Latin form must not be taught implicitly")
    }

    func testCustomDictionarySwappedAtRuntimeTakesEffectImmediately() {
        let (detector, dictionary) = makeTaughtDetector(words: [])
        XCTAssertNil(detector.evaluateFullWord(
            buffer: "pfjprplpfjp", currentLanguage: .russian))
        XCTAssertTrue(dictionary.replaceAll(with: ["заозкздзаоз"]))
        XCTAssertNotNil(detector.evaluateFullWord(
            buffer: "pfjprplpfjp", currentLanguage: .russian))
    }

    func testCustomDictionaryPersistsToCustomJSON() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-\(UUID().uuidString).json")
        let dictionary = CustomDictionary(fileURL: url)
        XCTAssertTrue(dictionary.replaceAll(with: ["заозкздзаоз"]))
        let reloaded = CustomDictionary(fileURL: url)
        XCTAssertTrue(reloaded.contains("заозкздзаоз"))
    }

    func testCorruptCustomFileStartsEmptyAndReports() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-\(UUID().uuidString).json")
        try? "{ broken".write(to: url, atomically: true, encoding: .utf8)
        let buffer = LogBuffer()
        let dictionary = CustomDictionary(fileURL: url, logBuffer: buffer)
        XCTAssertFalse(dictionary.contains("заозкздзаоз"))
        XCTAssertTrue(buffer.lines().contains { $0.level == .warn })
    }

    func testEmptyCustomDictionaryPreservesBaselineDecision() {
        let baseline = makeDetector().evaluateFullWord(
            buffer: "ghbdtn", currentLanguage: .english)
        let (detector, _) = makeTaughtDetector(words: [])
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english),
            baseline)
    }

    // MARK: - The custom dictionary on the punctuated path

    func testTaughtWordWithEdgePunctuationIsNotFlipped() {
        // The punctuated path is the third decision site and must consult the
        // custom dictionary exactly as the other two do. Without the widening this
        // exact case returned `привет!` while `ghbdtn` alone returned nil.
        let (detector, _) = makeTaughtDetector(words: ["ghbdtn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "ghbdtn!", currentLanguage: .english))
        // Control: with nothing taught the very same token really does convert, so
        // the nil above cannot be a dead path.
        let (control, _) = makeTaughtDetector(words: [])
        XCTAssertEqual(
            control.evaluateFullWord(buffer: "ghbdtn!", currentLanguage: .english)?.convertedText,
            "привет!")
    }

    func testTaughtWordConvertsWithEdgePunctuation() {
        // The converse direction: teaching `заозкздзаоз` lets its Latin typing
        // convert, and that must keep working when the token carries punctuation —
        // otherwise the taught word would land only sometimes.
        let (detector, _) = makeTaughtDetector(words: ["заозкздзаоз"])
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "pfjprplpfjp,", currentLanguage: .english)?
                .convertedText,
            "заозкздзаоз,")
    }

    func testTaughtWordPrefixIsNotProtectedOnEitherPath() {
        // A longer taught word does not promote its own prefix to a word of its
        // own. The boundary path and the punctuated path must agree, exactly as
        // they do for the bare form; protecting a prefix on one path but not the
        // other is exactly the cross-path disagreement the detector must avoid.
        // This is why the punctuated path takes `contains`, not `isPrefixOfKnown`.
        let (detector, _) = makeTaughtDetector(words: ["ghbdtnabc"])
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english)?.convertedText,
            "привет")
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "ghbdtn!", currentLanguage: .english)?.convertedText,
            "привет!")
    }

    // MARK: - Pinning the widened arms

    func testTaughtRussianPrefixIsNotFlippedIntoLatinMidWord() {
        // Pins the Russian branch's `isCurrentValid` widening. The Latin form is
        // taught too, so the flip branch is reachable: only that widening stands
        // between the taught word's prefix and a mid-word flip into Latin.
        let (detector, _) = makeTaughtDetector(words: ["заозкздзаоз", "pfjhello"])
        XCTAssertNil(detector.evaluate(buffer: "зао", currentLanguage: .russian))
    }

    func testTaughtLatinWordConvertsFromItsCyrillicKeystrokesMidWord() {
        // Pins the Russian branch's `isConvertedValid` widening *and* its junk-gate
        // waiver at once: `чндщзр` spells `xyloph`, which starts no `enTrie` word
        // (`countCompletions == 0`), so the gate would block a flip the waiver must
        // let through.
        let (detector, _) = makeTaughtDetector(words: ["xylophone"])
        XCTAssertEqual(
            detector.evaluate(buffer: "чндщзр", currentLanguage: .russian)?.convertedText,
            "xyloph")
    }

    func testTaughtLatinWordIsNotFlippedBackMidWord() {
        // Pins the English branch's on-the-fly `isCurrentValid` widening. `привет`
        // clears the junk bar and `ghbdtn` starts no `enTrie` word, so nothing but
        // the widening can make the taught word valid here.
        let (detector, _) = makeTaughtDetector(words: ["ghbdtnabc"])
        XCTAssertNil(detector.evaluate(buffer: "ghbdtn", currentLanguage: .english))
    }

    func testTaughtLatinWordSurvivesAtTheWordBoundary() {
        // Pins the English branch's `fullWord` `isCurrentValid` widening, the
        // mirror of the Russian `руддщ` boundary case: `ghbdtn` is not in
        // `enTrie`, so nothing but the widening makes the taught word valid at the
        // boundary — without it the flip fires and returns `привет`.
        let (detector, _) = makeTaughtDetector(words: ["ghbdtn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english))
    }

    // MARK: - Persistence behaviours worth a pin

    func testPersistCreatesTheConfigDirectory() {
        // A fresh install has no `~/.config/rukey` yet; the first taught word must
        // still reach the disk rather than fail inside the caught write error.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rukey-\(UUID().uuidString)")  // does not exist
        let url = directory.appendingPathComponent("custom.json")
        let dictionary = CustomDictionary(fileURL: url)
        XCTAssertTrue(dictionary.replaceAll(with: ["заозкздзаоз"]))
        XCTAssertTrue(CustomDictionary(fileURL: url).contains("заозкздзаоз"))
    }

    func testFailedCustomDictionarySaveLeavesWordsUnchangedWhenFileIsCorrupt() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-\(UUID().uuidString).json")
        try "{ broken".write(to: url, atomically: true, encoding: .utf8)
        let dictionary = CustomDictionary(fileURL: url, words: ["старое"])
        XCTAssertFalse(dictionary.replaceAll(with: ["новое"]))
        XCTAssertEqual(dictionary.words, ["старое"])
        XCTAssertTrue(dictionary.contains("старое"), "the live trie must keep the old word")
        XCTAssertTrue(dictionary.isPrefixOfKnown("старое"), "the old prefix must remain live")
        XCTAssertFalse(dictionary.contains("новое"), "the failed save must not teach the new word")
        XCTAssertFalse(dictionary.isPrefixOfKnown("новое"), "the failed prefix must not become live")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "{ broken")
    }

    func testFailedCustomDictionarySaveLeavesWordsUnchangedWhenPathIsBlocked() {
        let blocker = FileManager.default.temporaryDirectory
            .appendingPathComponent("blocker-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: blocker.path, contents: Data()))
        let dictionary = CustomDictionary(
            fileURL: blocker.appendingPathComponent("custom.json"), words: ["старое"])
        XCTAssertFalse(dictionary.replaceAll(with: ["новое"]))
        XCTAssertEqual(dictionary.words, ["старое"])
        XCTAssertTrue(dictionary.contains("старое"), "the live trie must keep the old word")
        XCTAssertTrue(dictionary.isPrefixOfKnown("старое"), "the old prefix must remain live")
        XCTAssertFalse(dictionary.contains("новое"), "the failed save must not teach the new word")
        XCTAssertFalse(dictionary.isPrefixOfKnown("новое"), "the failed prefix must not become live")
    }

    func testUnwritableSaveIsReportedNotSwallowed() {
        // A silently lost taught word is exactly what spec anti-goal 2 forbids. Put
        // a *file* where the directory must be created, so the save throws.
        let blocker = FileManager.default.temporaryDirectory
            .appendingPathComponent("blocker-\(UUID().uuidString)")
        // The blocker must exist, or the scenario silently changes: a failed write
        // would leave no file, `createDirectory` would then succeed and the save
        // would land, failing the test for the wrong reason.
        XCTAssertTrue(FileManager.default.createFile(atPath: blocker.path, contents: Data()))
        let buffer = LogBuffer()
        let dictionary = CustomDictionary(
            fileURL: blocker.appendingPathComponent("custom.json"), logBuffer: buffer)
        XCTAssertFalse(dictionary.replaceAll(with: ["заозкздзаоз"]))
        XCTAssertTrue(buffer.lines().contains { $0.level == .warn })
    }

    func testSecondCorrectionInOneWordSupersedesTheFirst() {
        // An on-the-fly flip, then a boundary correction: the manager keeps only
        // the latest, so one Option tap undoes "тест", never both.
        let detector = makeDetector(minTargetCompletions: 2)
        let first = detector.evaluate(buffer: "ghb", currentLanguage: .english)
        let second = detector.evaluateFullWord(buffer: "ntcn", currentLanguage: .english)
        XCTAssertEqual(first?.convertedText, "при")
        XCTAssertEqual(second?.convertedText, "тест")
        // The two assertions above only pin the detector's two decisions. The
        // review focus is about the consequence: the manager ends up holding
        // the second, so one Option tap undoes "тест" and cannot also undo
        // "при". If either decision were nil the loop would record fewer and
        // the assertion below would fail too.
        let manager = RukeyUndoManager()
        for decision in [first, second].compactMap({ $0 }) {
            manager.recordCorrection(decision)
        }
        XCTAssertEqual(manager.calculateUndo()?.textToRestore, "ntcn")
    }

    func testMinPrefixLengthIsSettableAndTakesEffectImmediately() {
        // Spec §5: the settings window changes this without rebuilding the
        // detector, because a rebuild means re-arming the tap and dropping input
        // while it is down. "gh" -> "пр" is a real prefix of привет/приветствие,
        // so at a bar of 2 the only thing keeping it from flipping is its length.
        let detector = makeDetector(minTargetCompletions: 2, minPrefixLength: 3)
        XCTAssertNil(detector.evaluate(buffer: "gh", currentLanguage: .english))
        detector.minPrefixLength = 2
        XCTAssertEqual(
            detector.evaluate(buffer: "gh", currentLanguage: .english)?.convertedText, "пр")
    }

    // MARK: - Words with interior punctuation

    func testInteriorPunctuationWordsConvertAtTheBoundary() {
        // `б`, `ю`, `х`, `ъ`, `ё` sit on punctuation keys, so these words type
        // with punctuation strictly inside the token (`hf,jnftn` spells
        // `работает`). The run path splits on that punctuation and can only
        // ever see a fragment — before the fix these stayed Latin at the
        // boundary; the fragment was sometimes converted instead of the word.
        let detector = makeDetector()
        let cases = [
            ("hf,jnftn", "работает"),
            ("k.,bn", "любит"),
            ("e[j", "ухо"),
            ("j,]zcybnm", "объяснить"),
            ("j,]`v", "объём"),
        ]
        for (typing, word) in cases {
            let decision = detector.evaluateFullWord(buffer: typing, currentLanguage: .english)
            XCTAssertEqual(decision?.convertedText, word, "typing: \(typing)")
            XCTAssertEqual(decision?.originalText, typing, "typing: \(typing)")
            XCTAssertEqual(
                decision?.triggerRule, "full_word_punct_faithful", "typing: \(typing)")
        }
    }

    func testInteriorPunctuationWithTrailingCommaKeepsTheComma() {
        // Interior punctuation plus a real trailing edge: H1 fails
        // (`работаетб` is not a word), so H2 converts the core and re-attaches
        // the comma verbatim. This arm already worked before the fix — pinned
        // so the guard widening cannot regress it.
        let decision = makeDetector().evaluateFullWord(
            buffer: "hf,jnftn,", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "работает,")
        XCTAssertEqual(decision?.originalText, "hf,jnftn,")
    }

    func testWholeTokenBeatsATailFragmentThatIsItselfAWord() {
        // Pre-fix the run path fired first and converted only the tail: with
        // the run path ahead of the punctuated path, `,tkrf` became `,елка`
        // and `,tlf` became `,еда`. The token path must win when it can read
        // the whole token faithfully.
        let detector = makeDetector()
        let belka = detector.evaluateFullWord(buffer: ",tkrf", currentLanguage: .english)
        XCTAssertEqual(belka?.convertedText, "белка")
        XCTAssertEqual(belka?.originalText, ",tkrf")
        XCTAssertEqual(belka?.triggerRule, "full_word_punct_faithful")
        let beda = detector.evaluateFullWord(buffer: ",tlf", currentLanguage: .english)
        XCTAssertEqual(beda?.convertedText, "беда")
        XCTAssertEqual(beda?.originalText, ",tlf")
    }

    func testWholeTokenBeatsATailFragmentThatHitsTheShippedJunkEntry() {
        // Mirrors the shipped `[jhjij` → `[орошо` corruption: the tail `jhjij`
        // matched the truncated dictionary entry `орошо` and the run path
        // converted just that fragment, stranding the bracket. The fixture
        // dictionary keeps that entry on purpose — the outcome must not depend
        // on it having been deleted.
        let decision = makeDetector().evaluateFullWord(
            buffer: "[jhjij", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "хорошо")
        XCTAssertEqual(decision?.originalText, "[jhjij")
        XCTAssertEqual(decision?.triggerRule, "full_word_punct_faithful")
    }

    func testRunPathStillFiresWhenTheTokenHasNoFaithfulReading() {
        // The reorder keeps the run path as the fallback: `hello,ghbdtn` has no
        // faithful whole-token reading, so the trailing run must still convert
        // — and only it, leaving the text before the comma alone.
        let decision = makeDetector().evaluateFullWord(
            buffer: "hello,ghbdtn", currentLanguage: .english)
        XCTAssertEqual(decision?.convertedText, "привет")
        XCTAssertEqual(decision?.originalText, "ghbdtn")
    }

    // MARK: - Fragment runs after punctuation keys

    func testFragmentAfterLetterTypingPunctuationDoesNotFlipMidWord() {
        // `,` types `б`, so `j,]zcy` is a fragment of `j,]zcybnm`
        // (`объяснить`). Flipping the fragment (`zcy` → `ясн`) would strand
        // the earlier characters — the same mechanism as the shipped
        // `[jhji` → `[оро…`. The whole token is judged at the boundary.
        let detector = makeDetector()
        XCTAssertNil(detector.evaluate(buffer: "j,]zcy", currentLanguage: .english))
    }

    func testRunAfterPlainPunctuationStillFlipsMidWord() {
        // A parenthesis is not a letter key: `(ghb` still flips on the fly.
        let detector = makeDetector(minTargetCompletions: 2)
        XCTAssertEqual(
            detector.evaluate(buffer: "(ghb", currentLanguage: .english)?.convertedText,
            "при")
    }
}
