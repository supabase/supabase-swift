//
//  SpecTestReaderTests.swift
//

import SpecTestReader
import Testing

private let file = #"""
  import Testing

  @Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
  struct AuthSessionSignOutSpecTests {
    // https://github.com/supabase/sdk/blob/0123/specs/auth/session/sign_out.md?plain=1#L348
    @Test(.spec("auth.session.sign_out.stub"), .notImplemented)
    func stub() async throws {
      specTestNotImplemented()
    }

    @Test(.spec("auth.session.sign_out.written"))
    func written() async throws {
      #expect(Bool(true))
    }

    @Test(.spec("auth.session.sign_out.mocked"), .mock, .notImplemented)
    func mocked() async throws {
      specTestNotImplemented()
    }

    @Test(.spec("auth.session.sign_out.pending"), .pending("SDK-1234"))
    func pending() async throws {
      specTestNotImplemented()
    }

    @Test(
      .spec("auth.session.sign_out.not_applicable"),
      .notApplicable("A scope is an enum (it has three cases), not .mock or .notImplemented")
    )
    func notApplicable() async throws {
      specTestNotImplemented()
    }

    // @Test(.spec("auth.session.sign_out.in_a_comment"), .notImplemented)

    @Test
    func notASpecTest() {}

    // spec-tests-insert: new stubs go above this line
  }

  """#

@Suite struct SpecTestReaderTests {
  @Test func readsTheIdTheStateTheBackendAndTheLineOfEachSpecTest() throws {
    #expect(
      try readSpecTests(in: file) == [
        FoundTest(
          id: "auth.session.sign_out.stub", state: .notImplemented, backend: .stack, line: 6),
        FoundTest(
          id: "auth.session.sign_out.written", state: .implemented, backend: .stack, line: 11),
        FoundTest(
          id: "auth.session.sign_out.mocked", state: .notImplemented, backend: .mock, line: 16),
        FoundTest(
          id: "auth.session.sign_out.pending", state: .pending, detail: "SDK-1234",
          backend: .stack, line: 21),
        FoundTest(
          id: "auth.session.sign_out.not_applicable", state: .notApplicable,
          detail: "A scope is an enum (it has three cases), not .mock or .notImplemented",
          backend: .stack, line: 27),
      ]
    )
  }

  @Test func aSuiteThatIsNotImplementedCountsForItsTestsWithNoMarkerOfTheirOwn() throws {
    let muted = file.replacing("@Suite(.enabled(", with: "@Suite(\n  .notImplemented,\n  .enabled(")

    #expect(
      try readSpecTests(in: muted).map(\.state) == [
        .notImplemented, .notImplemented, .notImplemented, .pending, .notApplicable,
      ]
    )
  }

  @Test func aSuiteCountsForTheSuitesInItAndForNoOther() throws {
    let source = #"""
      @Suite(.notImplemented)
      struct Outer {
        @Suite struct Inner {
          @Test(.spec("a.b.c.inner")) func inner() {}
        }
      }

      @Suite struct Other {
        @Test(.spec("a.b.c.other")) func other() {}
      }
      """#

    #expect(try readSpecTests(in: source).map(\.state) == [.notImplemented, .implemented])
  }

  @Test func aSuiteThatIsPendingOrNotApplicableCountsWithItsDetail() throws {
    let source = #"""
      @Suite(.pending("SDK-123"))
      struct Pending {
        @Test(.spec("a.b.c.one")) func one() {}
        @Test(.spec("a.b.c.two"), .notImplemented) func two() {}
      }

      @Suite(.notApplicable("No such scope"))
      struct NotApplicable {
        @Test(.spec("a.b.c.three"), .mock) func three() {}
        @Test(.spec("a.b.c.four"), .pending("SDK-456")) func four() {}
      }
      """#

    #expect(
      try readSpecTests(in: source) == [
        FoundTest(id: "a.b.c.one", state: .pending, detail: "SDK-123", backend: .stack, line: 3),
        FoundTest(id: "a.b.c.two", state: .notImplemented, backend: .stack, line: 4),
        FoundTest(
          id: "a.b.c.three", state: .notApplicable, detail: "No such scope", backend: .mock,
          line: 9),
        FoundTest(id: "a.b.c.four", state: .pending, detail: "SDK-456", backend: .stack, line: 10),
      ]
    )
  }

  @Test func theNearestSuiteWithAStateMarkerCounts() throws {
    let source = #"""
      @Suite(.pending("SDK-123"))
      struct Outer {
        @Suite(.notImplemented) struct Inner {
          @Test(.spec("a.b.c.inner")) func inner() {}
        }

        @Suite struct Plain {
          @Test(.spec("a.b.c.plain")) func plain() {}
        }
      }
      """#

    #expect(
      try readSpecTests(in: source) == [
        FoundTest(id: "a.b.c.inner", state: .notImplemented, backend: .stack, line: 4),
        FoundTest(id: "a.b.c.plain", state: .pending, detail: "SDK-123", backend: .stack, line: 8),
      ]
    )
  }

  @Test func aDetailIsTheValueOfItsString() throws {
    let source = #"""
      @Test(.spec("a.b.c.one"), .pending("An \"escaped\" issue"))
      func one() {}
      """#

    #expect(try readSpecTests(in: source).map(\.detail) == [#"An "escaped" issue"#])
  }

  @Test func aDetailThatIsNoPlainStringIsLeftOut() throws {
    let source = #"""
      @Test(.spec("a.b.c.one"), .pending(issue))
      func one() {}

      @Test(.spec("a.b.c.two"), .notApplicable("No \(reason)"))
      func two() {}
      """#

    #expect(
      try readSpecTests(in: source) == [
        FoundTest(id: "a.b.c.one", state: .pending, backend: .stack, line: 1),
        FoundTest(id: "a.b.c.two", state: .notApplicable, backend: .stack, line: 4),
      ]
    )
  }

  @Test func onlyATestWithAPlainSpecIdIsASpecTest() throws {
    let source = #"""
      import Testing

      @Test func plain() {}

      @Test("auth.session.sign_out.looks_like_an_id") func named() {}

      @Test(.spec(id)) func computed() {}

      @Test(.tags(.spec)) func tagged() {}

      func helper() {
        let text = #"@Test(.spec("a.b.c.in_a_string"), .mock)"#
      }
      """#

    #expect(try readSpecTests(in: source).isEmpty)
  }

  @Test func textWithNoTestGivesNone() throws {
    #expect(try readSpecTests(in: "").isEmpty)
  }

  @Test func textThatDoesNotParseFailsWithTheLine() {
    let source = """
      struct Tests {
        @Test(.spec("a.b.c.one") func one() {}
      }
      """

    let error = #expect(throws: UnreadableSource.self) {
      try readSpecTests(in: source)
    }
    #expect(error?.description.hasPrefix("Line 2 does not parse: ") == true)
  }
}
