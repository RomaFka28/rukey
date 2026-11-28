import XCTest
@testable import RukeyCore

/// The cross-path invariants of the detector: the three decision sites — the
/// mid-word flip, the word-boundary path and the punctuated-token path — must
/// never disagree about the same typing. They used to: the boundary path asked
/// "is this an exact word?" while the mid-word flip asked "does this start a
/// word?", so a typing like "aby" (the start of the English word "abyss") was
/// protected mid-word and rewritten into "фин" at the word boundary.
final class DetectorCrossPathTests: XCTestCase {
    private func makeEmptyCustomDictionary() -> CustomDictionary {
        CustomDictionary(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("custom-\(UUID().uuidString).json"))
    }

    /// The shipped dictionaries, not the small test ones: the disagreements
    /// this file pins are about real words ("abyss", "cell", "vehicle").
    private func makeDetector(
        minPrefixLength: Int = 3,
        minTargetCompletions: Int = 3,
        excluding words: Set<String> = []
    ) -> Detector {
        let loader = DictionaryLoader.shared
        return Detector(
            enTrie: loader.loadTrie(fromResource: "words_en"),
            ruTrie: loader.loadTrie(fromResource: "words_ru"),
            minPrefixLength: minPrefixLength,
            minTargetCompletions: minTargetCompletions,
            wordFilter: WordFilter(words: words),
            customDictionary: makeEmptyCustomDictionary()
        )
    }

    /// The mid-word flip and the word-boundary path must not contradict each
    /// other. The mid-word flip deliberately converts an incomplete word
    /// (`ghbdt` → `приве`) while the boundary path only accepts complete ones,
    /// so the boundary may stay silent where the flip converted. What it may
    /// never do is rewrite a typing the flip protects, or convert the same
    /// typing into a different word.
    func testTheTwoPathsDoNotContradictEachOther() {
        let detector = makeDetector()
        let typings = [
            "ghbdtn", "ghb", "ghbdt", "привет", "hello", "тест", "ручка",
            "aby", "cel", "cer", "buk", "neg", "ult", "veh", "abys", "ntcn",
        ]
        for typing in typings {
            let onTheFly = detector.evaluate(buffer: typing, currentLanguage: .english)
            let boundary = detector.evaluateFullWord(buffer: typing, currentLanguage: .english)
            if let boundary {
                XCTAssertNotNil(
                    onTheFly,
                    "the boundary path rewrote '\(typing)' the mid-word flip protects")
                XCTAssertEqual(
                    boundary.convertedText, onTheFly?.convertedText,
                    "the two paths disagree about '\(typing)'")
            }
        }
    }

    /// A trailing run the mid-word flip cannot judge — a fragment after a
    /// punctuation key, or nothing after the punctuation — is deferred to the
    /// boundary path, which sees the whole token and converts it there.
    func testFragmentsAndPunctuatedTokensAreJudgedAtTheBoundary() {
        let detector = makeDetector()
        for typing in ["ghbdtn!", ",fu", "[jhjij", "hf,jnftn"] {
            XCTAssertNil(
                detector.evaluate(buffer: typing, currentLanguage: .english),
                "the mid-word flip must defer '\(typing)' to the boundary")
            XCTAssertNotNil(
                detector.evaluateFullWord(buffer: typing, currentLanguage: .english),
                "the boundary must convert '\(typing)'")
        }
    }

    /// "abys" is the start of the English word "abyss" and is not a word of
    /// its own. Rewriting it into "фины" would corrupt the user's text, so
    /// the boundary path must leave it alone exactly like the mid-word flip.
    func testAWordPrefixIsNotRewrittenAtTheBoundary() {
        let detector = makeDetector()
        XCTAssertNil(detector.evaluate(buffer: "abys", currentLanguage: .english))
        XCTAssertNil(detector.evaluateFullWord(buffer: "abys", currentLanguage: .english))
        XCTAssertNil(detector.evaluateFullWord(buffer: "aby", currentLanguage: .english))
    }

    /// The punctuated path must ask the same source-side question as the run
    /// path: "cel," starts the English word "cell", so it must not become
    /// "суд,".
    func testAPunctuatedWordPrefixIsNotRewritten() {
        let detector = makeDetector()
        XCTAssertNil(detector.evaluateFullWord(buffer: "cel,", currentLanguage: .english))
    }

    /// A mistyped word is still converted at the boundary: the source-side
    /// prefix test must not swallow the conversion the app exists for.
    func testAMistypedWordStillConvertsAtTheBoundary() {
        let detector = makeDetector()
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "ghbdtn", currentLanguage: .english)?.convertedText,
            "привет")
        XCTAssertEqual(
            detector.evaluateFullWord(buffer: "ntcn", currentLanguage: .english)?.convertedText,
            "тест")
    }

    /// The exclusion is defined on the typed word. For a token with interior
    /// punctuation the core is the whole token, so the typed word — the
    /// trailing run — is a different string: excluding "jnftn" must block
    /// "hf,jnftn" here too, the same way it blocks the bare "jnftn" on the
    /// run path.
    func testExclusionHoldsForATokenWithInteriorPunctuation() {
        let detector = makeDetector(excluding: ["jnftn"])
        XCTAssertNil(detector.evaluate(buffer: "jnftn", currentLanguage: .english))
        XCTAssertNil(detector.evaluateFullWord(buffer: "jnftn", currentLanguage: .english))
        XCTAssertNil(detector.evaluateFullWord(buffer: "hf,jnftn", currentLanguage: .english))
    }

    /// The exclusion of a whole token still works after the trailing-run gate
    /// was added: neither gate may weaken the other.
    func testExcludingTheWholeTokenStillBlocksIt() {
        let detector = makeDetector(excluding: ["hf,jnftn"])
        XCTAssertNil(detector.evaluateFullWord(buffer: "hf,jnftn", currentLanguage: .english))
    }
}
