import XCTest
@testable import RukeyCore

final class CLIArgumentsTests: XCTestCase {
    func testEmptyArgumentsUseDefaults() throws {
        let parsed = try CLIArguments.parse([]).get()

        XCTAssertFalse(parsed.help)
        XCTAssertFalse(parsed.checkPermissions)
        XCTAssertFalse(parsed.testConversion)
        XCTAssertFalse(parsed.verbose)
        XCTAssertFalse(parsed.excludeTerminals)
        XCTAssertEqual(parsed.excludedBundleIDs, [])
    }

    func testLongFlagsParseTogether() throws {
        let parsed = try CLIArguments.parse([
            "--help",
            "--check-permissions",
            "--test-conversion",
            "--verbose",
            "--exclude-terminals",
            "--exclude-bundle", "com.example.app",
        ]).get()

        XCTAssertTrue(parsed.help)
        XCTAssertTrue(parsed.checkPermissions)
        XCTAssertTrue(parsed.testConversion)
        XCTAssertTrue(parsed.verbose)
        XCTAssertTrue(parsed.excludeTerminals)
        XCTAssertEqual(parsed.excludedBundleIDs, ["com.example.app"])
    }

    func testShortAliasesParse() throws {
        let parsed = try CLIArguments.parse(["-h", "-v"]).get()

        XCTAssertTrue(parsed.help)
        XCTAssertTrue(parsed.verbose)
    }

    func testRepeatedBundleExclusionsPreserveOrderAndValues() throws {
        let parsed = try CLIArguments.parse([
            "--exclude-bundle", "com.example.first",
            "--verbose",
            "--exclude-bundle", "com.example.second",
        ]).get()

        XCTAssertEqual(parsed.excludedBundleIDs, ["com.example.first", "com.example.second"])
    }

    func testMisspelledExcludeTerminalsFlagFails() {
        guard case .failure(.unknownArgument(let argument)) = CLIArguments.parse(["--exclude-terminal"]) else {
            return XCTFail("A misspelled flag must not be silently ignored")
        }

        XCTAssertEqual(argument, "--exclude-terminal")
    }

    func testUnknownFlagFailsEvenWhenHelpIsPresent() {
        guard case .failure(.unknownArgument(let argument)) = CLIArguments.parse(["--help", "--unknown"]) else {
            return XCTFail("Help must not bypass validation of the remaining arguments")
        }

        XCTAssertEqual(argument, "--unknown")
    }

    func testUnexpectedPositionalArgumentFails() {
        guard case .failure(.unknownArgument(let argument)) = CLIArguments.parse(["unexpected"]) else {
            return XCTFail("Unsupported arguments must fail closed")
        }

        XCTAssertEqual(argument, "unexpected")
    }

    func testExcludeBundleWithoutValueFails() {
        guard case .failure(.missingValue(let flag)) = CLIArguments.parse(["--exclude-bundle"]) else {
            return XCTFail("A bundle exclusion without a value must fail")
        }

        XCTAssertEqual(flag, "--exclude-bundle")
    }

    func testExcludeBundleWithEmptyValueFails() {
        guard case .failure(.missingValue(let flag)) = CLIArguments.parse(["--exclude-bundle", ""]) else {
            return XCTFail("An empty bundle exclusion must fail")
        }

        XCTAssertEqual(flag, "--exclude-bundle")
    }

    func testExcludeBundleWithWhitespaceOnlyValueFails() {
        guard case .failure(.missingValue(let flag)) =
            CLIArguments.parse(["--exclude-bundle", "   "])
        else {
            return XCTFail("A whitespace-only bundle exclusion must fail")
        }

        XCTAssertEqual(flag, "--exclude-bundle")
    }

    func testExcludeBundleFollowedByFlagFails() {
        guard case .failure(.flagUsedAsValue(let flag, let value)) =
            CLIArguments.parse(["--exclude-bundle", "--verbose"])
        else {
            return XCTFail("The next flag must not be consumed as a bundle ID")
        }

        XCTAssertEqual(flag, "--exclude-bundle")
        XCTAssertEqual(value, "--verbose")
    }
}
