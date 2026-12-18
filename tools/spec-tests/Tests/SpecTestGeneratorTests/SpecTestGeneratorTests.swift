//
//  SpecTestGeneratorTests.swift
//

import Foundation
import SpecTestGenerator
import SpecTestReader
import Testing

private let marker = "spec-tests-insert: new stubs go above this line"

private let ids = [
  "auth.session.sign_out.local_no_session",
  "auth.session.sign_out.local_404",
  "auth.session.sign_out.local_500",
]

private func link(_ line: Int) -> String {
  "https://github.com/supabase/sdk/blob/abc/packages/capability-matrix/specs/auth/session/"
    + "sign_out.md?plain=1#L\(line)"
}

private func test(_ slug: String, _ line: Int, mock: Bool = false) -> [String: Any] {
  [
    "id": "auth.session.sign_out.\(slug)",
    "slug": slug,
    "link": link(line),
    "backend": mock ? "mock" : "stack",
  ]
}

private func scenario(_ slug: String, _ line: Int, mock: Bool = false) -> [String: Any] {
  ["kind": "scenario", "test": test(slug, line, mock: mock)]
}

/// The request of the sync for `auth.session.sign_out`, with `entries` as the entries of its spec.
private func request(_ entries: [[String: Any]]) throws -> String {
  let document: [String: Any] = [
    "insertMarker": marker,
    "capabilities": [
      [
        "id": "auth.session.sign_out",
        "area": "auth",
        "group": "session",
        "method": "sign_out",
        "entries": entries,
      ]
    ],
  ]
  return String(decoding: try JSONSerialization.data(withJSONObject: document), as: UTF8.self)
}

/// A request with one capability, given as JSON.
private func request(capability: String) -> String {
  #"{"insertMarker":"\#(marker)","capabilities":[\#(capability)]}"#
}

private struct Answer: Decodable {
  struct File: Decodable {
    let capability: String
    let path: String
    let text: String
    let stubs: [String: String]
    let testNames: [String: String]
  }
  let separator: String
  let files: [File]
}

private func answer(to request: String) throws -> Answer {
  try JSONDecoder().decode(Answer.self, from: Data(try generateSpecTests(for: request).utf8))
}

/// The file of a spec with one scenario and one scenario template of two rows.
private func signOutFile() throws -> Answer.File {
  let entries: [[String: Any]] = [
    scenario("local_no_session", 11),
    [
      "kind": "template",
      "examples": [test("local_404", 25, mock: true), test("local_500", 26, mock: true)],
    ],
  ]
  return try #require(try answer(to: request(entries)).files.first)
}

@Suite struct SpecTestGeneratorTests {
  @Test func aCapabilityIsOneFileNamedAfterItsID() throws {
    let answer = try answer(to: request([scenario("local_no_session", 11)]))

    #expect(answer.separator == "\n")
    #expect(answer.files.map(\.capability) == ["auth.session.sign_out"])
    #expect(answer.files.map(\.path) == ["AuthSessionSignOutSpecTests.swift"])
  }

  @Test func aStubHoldsTheLinkTheIDAndABodyThatFails() throws {
    let stubs = try signOutFile().stubs

    #expect(stubs.keys.sorted() == ids.sorted())
    #expect(
      stubs["auth.session.sign_out.local_no_session"] == """
          // \(link(11))
          @Test(.spec("auth.session.sign_out.local_no_session"), .notImplemented)
          func localNoSession() async throws {
            specTestNotImplemented()
          }

        """
    )
    #expect(
      stubs["auth.session.sign_out.local_404"] == """
          // \(link(25))
          @Test(.spec("auth.session.sign_out.local_404"), .mock, .notImplemented)
          func local404() async throws {
            specTestNotImplemented()
          }

        """
    )
  }

  @Test func aNewFileHoldsEveryStubAndTheMarkerBelowTheLastOne() throws {
    let file = try signOutFile()
    let stubs = try ids.map { try #require(file.stubs[$0]) }

    #expect(
      file.text.hasPrefix(
        """
        // Spec tests for auth.session.sign_out, scaffolded from supabase/sdk.
        // `./scripts/spec-tests.sh` adds stubs and owns the link above each test.
        // Everything else is yours.

        import Foundation
        import Testing

        @Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
        struct AuthSessionSignOutSpecTests {
          // \(link(11))

        """
      )
    )
    #expect(file.text.contains(stubs.joined(separator: "\n")))
    #expect(file.text.hasSuffix("  }\n\n  // \(marker)\n}\n"))
  }

  @Test func everyStubOfANewFileReadsBackAsNotImplemented() throws {
    let found = try readSpecTests(in: try signOutFile().text)

    #expect(found.map(\.id) == ids)
    #expect(found.map(\.state) == [.notImplemented, .notImplemented, .notImplemented])
    #expect(found.map(\.backend) == [.stack, .mock, .mock])
  }

  @Test func aStubThatIsAddedToAFileReadsBackAsNotImplemented() throws {
    let added = try #require(try signOutFile().stubs["auth.session.sign_out.local_500"])
    let text = "struct Tests {\n\(added)\n  // \(marker)\n}\n"

    #expect(
      try readSpecTests(in: text) == [
        FoundTest(
          id: "auth.session.sign_out.local_500", state: .notImplemented, backend: .mock, line: 3)
      ]
    )
  }

  @Test func noCapabilityIsNoFile() throws {
    let answer = try answer(to: #"{"insertMarker":"\#(marker)","capabilities":[]}"#)

    #expect(answer.files.isEmpty)
  }

  @Test(arguments: [
    ("local_403_bad_jwt", "local403BadJwt"),
    ("testing", "testing"),
    // `no_test_prefix` of SwiftLint forbids `testDefault` on a `@Test` function.
    ("test_default", "specTestDefault"),
    // A keyword.
    ("default", "specDefault"),
    // A name cannot start with a digit.
    ("404_not_found", "spec404NotFound"),
  ])
  func aTestIsNamedAfterItsSlugWithAPrefixWhenTheNameIsNotLegal(
    slug: String, name: String
  ) throws {
    let file = try #require(try answer(to: request([scenario(slug, 11)])).files.first)

    #expect(file.testNames == ["auth.session.sign_out.\(slug)": name])
    #expect(file.text.contains("  func \(name)() async throws {\n"))
    #expect(try readSpecTests(in: file.text).map(\.state) == [.notImplemented])
  }

  @Test func anAttributeThatIsTooLongForOneLineHasOneTraitOnEachLine() throws {
    let slug = "local_session_is_removed_when_the_server_is_unreachable"
    let file = try #require(try answer(to: request([scenario(slug, 11, mock: true)])).files.first)
    let stub = try #require(file.stubs["auth.session.sign_out.\(slug)"])

    #expect(
      stub == """
          // \(link(11))
          @Test(
            .spec("auth.session.sign_out.\(slug)"),
            .mock,
            .notImplemented
          )
          func localSessionIsRemovedWhenTheServerIsUnreachable() async throws {
            specTestNotImplemented()
          }

        """
    )
    // A link may be longer than the formatter allows, and code may not.
    let code = file.text.split(separator: "\n").filter { !$0.hasPrefix("  // https://") }
    #expect(code.allSatisfy { $0.count <= 100 })
    #expect(
      try readSpecTests(in: file.text) == [
        FoundTest(
          id: "auth.session.sign_out.\(slug)", state: .notImplemented, backend: .mock, line: 12)
      ]
    )
  }

  @Test(arguments: [
    (#"{"capabilities":[]}"#, "insertMarker is missing"),
    (#"{"insertMarker":"\#(marker)"}"#, "capabilities is missing"),
    (request(capability: #"{"id":"a.b.c"}"#), "capabilities[0].entries is missing"),
    (
      request(capability: #"{"id":"a.b.c","entries":[{"kind":"background"}]}"#),
      #"capabilities[0].entries[0].kind: "background" is no kind of entry"#
    ),
    (
      request(
        capability: """
          {"id":"a.b.c","entries":[
            {"kind":"scenario","test":{"id":"a.b.c.d","slug":"d","backend":"stack"}}
          ]}
          """
      ),
      "capabilities[0].entries[0].test.link is missing"
    ),
  ])
  func aRequestThatTheContractDoesNotAllowIsRefused(request: String, problem: String) {
    let error = #expect(throws: GeneratorFailure.self) {
      try generateSpecTests(for: request)
    }
    #expect(error?.description == "The request of the sync cannot be read: \(problem)")
  }

  @Test func aRequestThatIsNoJSONIsRefused() {
    let error = #expect(throws: GeneratorFailure.self) {
      try generateSpecTests(for: "insertMarker")
    }
    #expect(error?.description.hasPrefix("The request of the sync cannot be read: ") == true)
  }

  @Test func aFileThatWouldBeNoSwiftIsRefused() throws {
    // The specs allow no such id. The generator parses its own text, so one that slips through
    // stops the run and never becomes a file that does not compile.
    let request = try request([scenario("local-404", 11)])

    let error = #expect(throws: GeneratorFailure.self) {
      try generateSpecTests(for: request)
    }
    #expect(
      error?.description.hasPrefix(
        "The file of auth.session.sign_out would not parse: line 12, ") == true
    )
  }
}
