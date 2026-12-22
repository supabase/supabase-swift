//
//  SpecTest.swift
//
//
//  The markers of a spec test: a test of one scenario of a capability spec in supabase/sdk
//  (`packages/capability-matrix/specs`). Every SDK implements the same scenarios.
//

import Testing

/// Ties a test to one scenario of a capability spec.
struct SpecTrait: TestTrait {
  /// The qualified id of the scenario, such as `auth.session.sign_out.local_no_session`.
  let id: String
}

extension Trait where Self == SpecTrait {
  /// Marks a test as the implementation of the spec scenario `id`.
  static func spec(_ id: String) -> Self { Self(id: id) }
}

/// Says that the scenario of a test is tagged `@mock` in the spec.
struct SpecMockTrait: TestTrait {}

extension Trait where Self == SpecMockTrait {
  /// The scenario is tagged `@mock`: no local stack can produce the server's answer, so the test
  /// answers the request itself, with a `RecordingTransport`. The trait changes nothing when the
  /// test runs. It tells the reader of the test which kind of body to expect.
  static var mock: Self { Self() }
}

// The state of a spec test. A test with none of the three is implemented: it runs.
// Each one skips the test, and works on a `@Suite` for every test in it.
extension Trait where Self == ConditionTrait {
  /// The body is not written yet. Remove the marker when you write it.
  static var notImplemented: Self { .disabled("Spec test not implemented") }

  /// The SDK cannot express the scenario, for `reason`.
  static func notApplicable(_ reason: String) -> Self {
    .disabled(Comment(rawValue: "Spec test not applicable: \(reason)"))
  }

  /// The SDK fails the scenario today. `issue` is the issue that tracks the fix.
  static func pending(_ issue: String) -> Self {
    .disabled(Comment(rawValue: "Spec test pending: \(issue)"))
  }
}

/// The body of a stub. It fails, so a stub that loses its marker cannot pass with no body.
func specTestNotImplemented(sourceLocation: SourceLocation = #_sourceLocation) {
  Issue.record("Spec test not implemented", sourceLocation: sourceLocation)
}
