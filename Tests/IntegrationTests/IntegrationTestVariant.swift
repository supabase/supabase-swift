import Foundation
import Testing

extension Trait where Self == ConditionTrait {
  /// Runs the test only in the integration test variant `name`.
  ///
  /// A variant is a run against `Tests/IntegrationTests/supabase-variants` with the Auth settings
  /// from `supabase-variants/<name>.env`. `scripts/test-integration.sh` sets
  /// `INTEGRATION_TEST_VARIANT` to the name for that run, so the main run skips these tests on its
  /// own.
  static func variant(_ name: String) -> Self {
    .enabled(
      if: ProcessInfo.processInfo.environment["INTEGRATION_TEST_VARIANT"] == name,
      "Runs only in the \(name) variant; see supabase-variants/\(name).env"
    )
  }
}
