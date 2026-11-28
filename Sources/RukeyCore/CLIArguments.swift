public struct CLIArguments: Sendable {
  public private(set) var help = false
  public private(set) var checkPermissions = false
  public private(set) var testConversion = false
  public private(set) var verbose = false
  public private(set) var excludeTerminals = false
  public private(set) var excludedBundleIDs: [String] = []

  /// Parses command-line arguments, excluding the executable path.
  public static func parse(_ arguments: [String]) -> Result<CLIArguments, CLIArgumentError> {
    var parsed = CLIArguments()
    var index = 0

    while index < arguments.count {
      let argument = arguments[index]
      switch argument {
      case "--help", "-h":
        parsed.help = true
      case "--check-permissions":
        parsed.checkPermissions = true
      case "--test-conversion":
        parsed.testConversion = true
      case "--verbose", "-v":
        parsed.verbose = true
      case "--exclude-terminals":
        parsed.excludeTerminals = true
      case "--exclude-bundle":
        guard index + 1 < arguments.count else {
          return .failure(.missingValue(flag: argument))
        }
        let value = arguments[index + 1]
        guard !value.allSatisfy(\.isWhitespace) else {
          return .failure(.missingValue(flag: argument))
        }
        guard !value.hasPrefix("-") else {
          return .failure(.flagUsedAsValue(flag: argument, value: value))
        }
        parsed.excludedBundleIDs.append(value)
        index += 1
      default:
        return .failure(.unknownArgument(argument))
      }
      index += 1
    }

    return .success(parsed)
  }
}

public enum CLIArgumentError: Error, CustomStringConvertible, Sendable {
  case unknownArgument(String)
  case missingValue(flag: String)
  case flagUsedAsValue(flag: String, value: String)

  public var description: String {
    switch self {
    case .unknownArgument(let argument):
      return "Unknown argument '\(argument)'."
    case .missingValue(let flag):
      return "Flag \(flag) requires a value."
    case .flagUsedAsValue(let flag, let value):
      return "Flag \(flag) requires a value; got flag \(value)."
    }
  }
}
