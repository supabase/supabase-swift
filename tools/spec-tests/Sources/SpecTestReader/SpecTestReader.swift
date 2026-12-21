//
//  SpecTestReader.swift
//
//
//  The reader of supabase-swift: finds the spec tests in the text of a Swift test file, by the
//  traits of Tests/IntegrationTests/Spec/SpecTest.swift. The sync and the check of supabase/sdk
//  see the spec tests of this repository only through it, so a test it misses does not exist for
//  them.
//
//  It knows these forms:
//
//    @Test(.spec("<id>"))                                implemented
//    @Test(.spec("<id>"), .notImplemented)               not_implemented
//    @Test(.spec("<id>"), .notApplicable("<reason>"))    not_applicable
//    @Test(.spec("<id>"), .pending("<issue>"))           pending
//    @Test(.spec("<id>"), .mock, ...)                    backend mock; stack without it
//    @Suite(..., <one of the three state markers>)       for each test in it with no state marker
//
//  The text is parsed with SwiftSyntax and nothing is resolved, so a file reads the same
//  wherever it is.
//

import SwiftDiagnostics
import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax

/// A spec test as the sync of supabase/sdk sees it: a `FoundTest` of
/// `@supabase/sdk-spec-test-sync`.
public struct FoundTest: Encodable, Equatable, Sendable {
  /// Whether a test runs, and why not when it does not.
  public enum State: String, Encodable, Sendable {
    /// The test has no state marker: it runs.
    case implemented
    /// The body is not written yet.
    case notImplemented = "not_implemented"
    /// The SDK cannot express the scenario.
    case notApplicable = "not_applicable"
    /// The SDK fails the scenario today.
    case pending
  }

  /// Where the answer of the server comes from in a test.
  public enum Backend: String, Encodable, Sendable {
    /// The local stack.
    case stack
    /// The test itself: its scenario is tagged `@mock` in the spec.
    case mock
  }

  /// The qualified id of the scenario, from `.spec("<id>")`.
  public let id: String
  /// The state the markers of the test, or of a suite around it, give it.
  public let state: State
  /// The reason of a test that is not applicable, or the issue of a pending one.
  public let detail: String?
  /// `mock` for a test with the `.mock` trait.
  public let backend: Backend
  /// The line of `.spec("<id>")`, counted from 1.
  public let line: Int

  /// A spec test, for the tests of the reader.
  public init(id: String, state: State, detail: String? = nil, backend: Backend, line: Int) {
    self.id = id
    self.state = state
    self.detail = detail
    self.backend = backend
    self.line = line
  }
}

/// Why the spec tests of a file cannot be read: its text does not parse.
public struct UnreadableSource: Error, CustomStringConvertible, Equatable {
  /// What does not parse, with its line.
  public let description: String
}

/// The spec tests in `source`, the text of a Swift test file, in the order of the file.
///
/// - Throws: `UnreadableSource` when `source` does not parse. A test that cannot be read must not
///   go missing without a word: the sync would add a second stub for it.
public func readSpecTests(in source: String) throws -> [FoundTest] {
  let tree = Parser.parse(source: source)
  let converter = SourceLocationConverter(fileName: "", tree: tree)
  let diagnostics = ParseDiagnosticsGenerator.diagnostics(for: tree)
  if let error = diagnostics.first(where: { $0.diagMessage.severity == .error }) {
    let line = error.location(converter: converter).line
    throw UnreadableSource(description: "Line \(line) does not parse: \(error.message)")
  }
  let visitor = SpecTestVisitor(converter: converter)
  visitor.walk(tree)
  return visitor.tests
}

/// A trait of `SpecTest.swift`, as it is written in a `@Test` or a `@Suite` attribute.
private enum Marker {
  /// `.spec("<id>")`. The id is `nil` when it is no plain string.
  case spec(id: String?, position: AbsolutePosition)
  case mock
  case notImplemented
  /// `.notApplicable("<reason>")`. The reason is `nil` when it is no plain string.
  case notApplicable(String?)
  /// `.pending("<issue>")`. The issue is `nil` when it is no plain string.
  case pending(String?)

  /// The marker that `expression` is, when it is one: `.name` or `.name("<text>")`.
  init?(_ expression: ExprSyntax) {
    if let member = expression.as(MemberAccessExprSyntax.self), member.base == nil {
      switch member.declName.baseName.text {
      case "mock": self = .mock
      case "notImplemented": self = .notImplemented
      default: return nil
      }
      return
    }
    guard
      let call = expression.as(FunctionCallExprSyntax.self),
      let member = call.calledExpression.as(MemberAccessExprSyntax.self),
      member.base == nil
    else { return nil }
    // The value of the literal, so an escape reads as the character it stands for. `nil` for a
    // string with an interpolation, and for anything that is no string.
    let text = call.arguments.first?.expression
      .as(StringLiteralExprSyntax.self)?.representedLiteralValue
    switch member.declName.baseName.text {
    case "spec":
      self = .spec(id: text, position: expression.positionAfterSkippingLeadingTrivia)
    case "notApplicable": self = .notApplicable(text)
    case "pending": self = .pending(text)
    default: return nil
    }
  }
}

/// The state that `markers` give a test, with the reason or the issue: not applicable before
/// pending, and pending before not implemented. `nil` when none of them is a state marker.
private func markedState(in markers: [Marker]) -> (state: FoundTest.State, detail: String?)? {
  var isNotImplemented = false
  var notApplicable: String??
  var pending: String??
  for marker in markers {
    switch marker {
    case .notImplemented: isNotImplemented = true
    case .notApplicable(let reason): notApplicable = notApplicable ?? .some(reason)
    case .pending(let issue): pending = pending ?? .some(issue)
    case .spec, .mock: break
    }
  }
  if let notApplicable { return (.notApplicable, notApplicable) }
  if let pending { return (.pending, pending) }
  return isNotImplemented ? (.notImplemented, nil) : nil
}

/// The markers in the `@<name>(...)` attributes of a declaration.
private func markers(in attributes: AttributeListSyntax, of name: String) -> [Marker] {
  attributes.flatMap { element -> [Marker] in
    guard
      case .attribute(let attribute) = element,
      attribute.attributeName.as(IdentifierTypeSyntax.self)?.name.text == name,
      case .argumentList(let arguments) = attribute.arguments
    else { return [] }
    return arguments.compactMap { Marker($0.expression) }
  }
}

/// Collects the spec tests of a file: the functions with a `@Test(.spec("<id>"), ...)`.
private final class SpecTestVisitor: SyntaxVisitor {
  private let converter: SourceLocationConverter
  private(set) var tests: [FoundTest] = []

  init(converter: SourceLocationConverter) {
    self.converter = converter
    super.init(viewMode: .sourceAccurate)
  }

  override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
    let markers = markers(in: node.attributes, of: "Test")
    var spec: (id: String, position: AbsolutePosition)?
    var isMock = false
    for marker in markers {
      switch marker {
      case .spec(let id?, let position): spec = spec ?? (id, position)
      case .mock: isMock = true
      case .spec(nil, _), .notImplemented, .notApplicable, .pending: break
      }
    }
    // An id that is no plain string is not one the sync could have written.
    if let spec {
      // The markers of the test itself count before those of a suite around it.
      let marked = markedState(in: markers) ?? markedStateOfTheSuites(around: node)
      tests.append(
        FoundTest(
          id: spec.id,
          state: marked?.state ?? .implemented,
          detail: marked?.detail,
          backend: isMock ? .mock : .stack,
          line: converter.location(for: spec.position).line
        )
      )
    }
    // A function holds no tests.
    return .skipChildren
  }

  /// The state that the suites around `node` give it: that of the nearest one with a state
  /// marker. A trait of a suite counts for every test in it, so it is the state of each test
  /// there that has no state marker of its own.
  private func markedStateOfTheSuites(
    around node: FunctionDeclSyntax
  ) -> (state: FoundTest.State, detail: String?)? {
    var parent = node.parent
    while let current = parent {
      if let declaration = current.asProtocol((any WithAttributesSyntax).self),
        let marked = markedState(in: markers(in: declaration.attributes, of: "Suite"))
      {
        return marked
      }
      parent = current.parent
    }
    return nil
  }
}
