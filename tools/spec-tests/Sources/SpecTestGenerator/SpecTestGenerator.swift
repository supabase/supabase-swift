//
//  SpecTestGenerator.swift
//
//
//  The generator of supabase-swift: what a spec test file and a stub look like in Swift. It only
//  returns text. The sync of supabase/sdk decides what is missing and writes the files.
//
//  A capability becomes a file, and a scenario or a row of a scenario template becomes a stub:
//
//    // <link to the scenario>
//    @Test(.spec("<id>"), .notImplemented)
//    func <name>() async throws {
//      specTestNotImplemented()
//    }
//
//  Nothing formats what it returns, so the text has to pass `swift format lint --strict` and
//  `swiftlint lint --strict` as it is.
//

import Foundation
import SwiftDiagnostics
import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax

/// One test of a capability spec: a scenario, or a row of a scenario template.
struct SpecTest: Decodable {
  /// The qualified id of the scenario, such as `auth.session.sign_out.local_no_session`.
  let id: String
  /// The last part of the id, such as `local_no_session`.
  let slug: String
  /// The link to the scenario in supabase/sdk, at the commit the sync read.
  let link: String
  /// `mock` for a scenario tagged `@mock` in the spec. Any other value is the local stack.
  let backend: String
}

/// A scenario or a scenario template of a spec. Both get the same stubs.
enum SpecEntry: Decodable {
  case scenario(SpecTest)
  case template([SpecTest])

  private enum CodingKeys: String, CodingKey {
    case kind
    case test
    case examples
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    switch try container.decode(String.self, forKey: .kind) {
    case "scenario": self = .scenario(try container.decode(SpecTest.self, forKey: .test))
    case "template": self = .template(try container.decode([SpecTest].self, forKey: .examples))
    case let kind:
      throw DecodingError.dataCorruptedError(
        forKey: .kind, in: container, debugDescription: "\"\(kind)\" is no kind of entry")
    }
  }

  /// The tests of the entry, in the order of the spec.
  var tests: [SpecTest] {
    switch self {
    case .scenario(let test): [test]
    case .template(let examples): examples
    }
  }
}

/// A capability whose spec has tests.
struct SpecCapability: Decodable {
  /// The id of the capability, such as `auth.session.sign_out`.
  let id: String
  /// The scenarios and the scenario templates of its spec.
  let entries: [SpecEntry]
}

/// What the sync writes to the standard input of the generator.
struct GeneratorRequest: Decodable {
  /// The text of the line that new stubs go above, without the comment sign.
  let insertMarker: String
  /// The capabilities that need spec tests.
  let capabilities: [SpecCapability]
}

/// The test file and the stubs of one capability.
struct GeneratedFile: Encodable {
  /// The id of the capability.
  let capability: String
  /// The path of the file, relative to the folder of its area in spec-tests.yaml.
  let path: String
  /// The text of a new file, with every stub.
  let text: String
  /// Scenario id to its stub, for the sync to add to a file that is there already.
  let stubs: [String: String]
  /// Scenario id to the name of its test, for the report of the sync.
  let testNames: [String: String]
}

/// What the generator prints.
struct GeneratorAnswer: Encodable {
  /// What the sync puts between two stubs, and between the last stub and the insertion line.
  let separator: String
  let files: [GeneratedFile]
}

/// Why a request of the sync cannot be answered.
public struct GeneratorFailure: Error, CustomStringConvertible, Equatable {
  /// What is wrong with the request, or with the text it would become.
  public let description: String
}

/// `lineLength` of .swift-format. Code may not be longer. A comment line, such as a link, may.
private let lineLength = 100

private func capitalized(_ word: some StringProtocol) -> String {
  word.prefix(1).uppercased() + word.dropFirst()
}

/// `auth.session.sign_out` is `AuthSessionSignOutSpecTests`. The type and its file hold the whole
/// capability id, because the tests of every area are in one module.
func typeName(of capabilityID: String) -> String {
  capabilityID.split(whereSeparator: { $0 == "." || $0 == "_" }).map(capitalized).joined()
    + "SpecTests"
}

/// `local_403_bad_jwt` is `local403BadJwt`. The prefix `spec` keeps a name legal: SwiftLint's
/// `no_test_prefix` forbids `testFoo` on a `@Test` function, and a name cannot start with a digit
/// or be a keyword. SwiftParser says what a legal name is, so no list of keywords is kept here.
func functionName(of slug: String) -> String {
  let parts = slug.split(separator: "_")
  let name = String(parts.first ?? "") + parts.dropFirst().map(capitalized).joined()
  let startsLikeATest = name.hasPrefix("test") && name.dropFirst(4).first?.isUppercase == true
  let isLegal = name.isValidSwiftIdentifier(for: .variableName)
  return startsLikeATest || !isLegal ? "spec" + capitalized(name) : name
}

/// The attribute of a stub: the id, `.mock` for a scenario tagged `@mock`, and the marker of a
/// test that is not implemented. On one line when that fits, and one trait per line when not.
private func attribute(of test: SpecTest) -> String {
  let traits =
    [".spec(\"\(test.id)\")"] + (test.backend == "mock" ? [".mock"] : []) + [".notImplemented"]
  let oneLine = "  @Test(\(traits.joined(separator: ", ")))"
  return oneLine.count <= lineLength
    ? oneLine : "  @Test(\n    \(traits.joined(separator: ",\n    "))\n  )"
}

private func stub(of test: SpecTest) -> String {
  """
    // \(test.link)
  \(attribute(of: test))
    func \(functionName(of: test.slug))() async throws {
      specTestNotImplemented()
    }

  """
}

private func file(of capability: SpecCapability, insertMarker: String) throws -> GeneratedFile {
  let tests = capability.entries.flatMap(\.tests)
  let stubs = tests.map { (id: $0.id, text: stub(of: $0)) }
  let type = typeName(of: capability.id)
  let text = """
    // Spec tests for \(capability.id), scaffolded from supabase/sdk.
    // `./scripts/spec-tests.sh` adds stubs and owns the link above each test.
    // Everything else is yours.

    import Foundation
    import Testing

    @Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
    struct \(type) {
    \(stubs.map(\.text).joined(separator: "\n"))
      // \(insertMarker)
    }

    """
  // The generator checks its own work with the Swift parser: text that is no Swift never reaches
  // a file.
  let tree = Parser.parse(source: text)
  let diagnostics = ParseDiagnosticsGenerator.diagnostics(for: tree)
  if let error = diagnostics.first(where: { $0.diagMessage.severity == .error }) {
    let line = error.location(converter: SourceLocationConverter(fileName: "", tree: tree)).line
    throw GeneratorFailure(
      description:
        "The file of \(capability.id) would not parse: line \(line), \(error.message)")
  }
  return GeneratedFile(
    capability: capability.id,
    path: "\(type).swift",
    text: text,
    stubs: Dictionary(stubs.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first }),
    testNames: Dictionary(
      tests.map { ($0.id, functionName(of: $0.slug)) }, uniquingKeysWith: { first, _ in first })
  )
}

/// Where in the request `path` is, as `capabilities[0].entries[1].kind`.
private func place(of path: [any CodingKey]) -> String {
  path.reduce(into: "") { place, key in
    if let index = key.intValue {
      place += "[\(index)]"
    } else {
      place += place.isEmpty ? key.stringValue : ".\(key.stringValue)"
    }
  }
}

/// What a decoding error says, in a sentence a person can read.
private func explanation(of error: any Error) -> String {
  guard let error = error as? DecodingError else { return "\(error)" }
  switch error {
  case .keyNotFound(let key, let context):
    return "\(place(of: context.codingPath + [key])) is missing"
  case .typeMismatch(_, let context), .valueNotFound(_, let context),
    .dataCorrupted(let context):
    let place = place(of: context.codingPath)
    return place.isEmpty ? context.debugDescription : "\(place): \(context.debugDescription)"
  @unknown default:
    return "\(error)"
  }
}

/// The answer to `request`, the JSON document of the sync, as the JSON document it expects back.
///
/// The README of `@supabase/sdk-spec-test-sync` in supabase/sdk has the contract of both.
///
/// - Throws: `GeneratorFailure` when `request` is not such a document, or when a file it asks for
///   would be no Swift.
public func generateSpecTests(for request: String) throws -> String {
  let decoded: GeneratorRequest
  do {
    decoded = try JSONDecoder().decode(GeneratorRequest.self, from: Data(request.utf8))
  } catch {
    throw GeneratorFailure(
      description: "The request of the sync cannot be read: \(explanation(of: error))")
  }
  let answer = GeneratorAnswer(
    separator: "\n",
    files: try decoded.capabilities.map { try file(of: $0, insertMarker: decoded.insertMarker) }
  )
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  return String(decoding: try encoder.encode(answer), as: UTF8.self)
}
