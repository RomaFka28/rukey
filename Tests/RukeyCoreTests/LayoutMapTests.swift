import XCTest
@testable import RukeyCore

/// The keyboard map is the one piece of data a wrong character in it breaks
/// everything: every conversion in the app runs through it. These tests pin the
/// map against the canonical macOS ЙЦУКЕН table, row by row, instead of only
/// against the four probes the app happens to mention.
final class LayoutMapTests: XCTestCase {
    /// The canonical macOS Russian layout: an English key and the character the
    /// same physical key produces in the Russian layout. Read row by row, in
    /// the order the rows sit on the keyboard.
    private static let canonical: [Character: Character] = {
        var map: [Character: Character] = [:]
        let rows: [(String, String)] = [
            ("`qwertyuiop[]", "ёйцукенгшщзхъ"),
            ("asdfghjkl;'", "фывапролджэ"),
            ("zxcvbnm,./", "ячсмитьбю."),
            ("~QWERTYUIOP{}", "ЁЙЦУКЕНГШЩЗХЪ"),
            ("ASDFGHJKL:\"", "ФЫВАПРОЛДЖЭ"),
            ("ZXCVBNM<>?", "ЯЧСМИТЬБЮ,"),
        ]
        for (english, russian) in rows {
            precondition(english.count == russian.count, "row length")
            for (e, r) in zip(english, russian) { map[e] = r }
        }
        // The shifted digit keys of the Russian layout.
        map["@"] = "\""
        map["#"] = "№"
        map["$"] = ";"
        map["^"] = ":"
        map["&"] = "?"
        return map
    }()

    func testEveryKeyMapsToTheCanonicalRussianCharacter() {
        var wrong: [String] = []
        for (english, expected) in Self.canonical {
            let got = LayoutConverter.toRussian(String(english))
            if got != String(expected) {
                wrong.append("'\(english)' -> '\(got)', expected '\(expected)'")
            }
        }
        XCTAssertTrue(wrong.isEmpty, wrong.joined(separator: ", "))
    }

    func testEveryPrintableAsciiRoundTripsThroughRussian() {
        var failures: [String] = []
        for scalar in UInt32(32)...UInt32(126) {
            guard let value = Unicode.Scalar(scalar) else { continue }
            let character = String(value)
            let russian = LayoutConverter.toRussian(character)
            if LayoutConverter.toEnglish(russian) != character {
                failures.append("\(character) -> \(russian) -> \(LayoutConverter.toEnglish(russian))")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: ", "))
    }

    func testEveryMappedRussianCharacterRoundTripsThroughEnglish() {
        var failures: [String] = []
        for russian in Self.canonical.values {
            let character = String(russian)
            let english = LayoutConverter.toEnglish(character)
            if LayoutConverter.toRussian(english) != character {
                failures.append("\(character) -> \(english) -> \(LayoutConverter.toRussian(english))")
            }
        }
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: ", "))
    }

    func testTokenWithoutLettersHasNoCore() {
        let parts = LayoutConverter.splitEdgePunctuation("!!!")
        XCTAssertEqual(parts.core, "")
        XCTAssertEqual(LayoutConverter.stripSurroundingPunctuation("!!!"), "")
    }
}
