// Spec tests for auth.session.sign_out, scaffolded from supabase/sdk.
// `./scripts/spec-tests.sh` adds stubs and owns the link above each test.
// Everything else is yours.

import Auth
import Foundation
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct AuthSessionSignOutSpecTests {
  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L348
  @Test(.spec("auth.session.sign_out.default_scope_is_sent"), .notImplemented)
  func defaultScopeIsSent() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L355
  @Test(.spec("auth.session.sign_out.access_token_is_bearer"), .notImplemented)
  func accessTokenIsBearer() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L361
  @Test(.spec("auth.session.sign_out.invalid_scope_is_rejected"), .notImplemented)
  func invalidScopeIsRejected() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L369
  @Test(.spec("auth.session.sign_out.listener_throws_still_sends"), .notImplemented)
  func listenerThrowsStillSends() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L388
  @Test(.spec("auth.session.sign_out.local_no_session"), .notImplemented)
  func localNoSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L389
  @Test(.spec("auth.session.sign_out.global_no_session"), .notImplemented)
  func globalNoSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L392
  @Test(.spec("auth.session.sign_out.others_no_session"), .notImplemented)
  func othersNoSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L402
  @Test(.spec("auth.session.sign_out.local_removes_session_before_request"), .notImplemented)
  func localRemovesSessionBeforeRequest() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L413
  @Test(.spec("auth.session.sign_out.global_removes_session_after_answer"), .notImplemented)
  func globalRemovesSessionAfterAnswer() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L425
  @Test(.spec("auth.session.sign_out.others_keeps_session"), .notImplemented)
  func othersKeepsSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L443
  @Test(.spec("auth.session.sign_out.local_clears_auth_state"), .notImplemented)
  func localClearsAuthState() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L444
  @Test(.spec("auth.session.sign_out.global_clears_auth_state"), .notImplemented)
  func globalClearsAuthState() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L459
  @Test(.spec("auth.session.sign_out.local_user_not_found"), .notImplemented)
  func localUserNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L460
  @Test(.spec("auth.session.sign_out.global_user_not_found"), .notImplemented)
  func globalUserNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L463
  @Test(.spec("auth.session.sign_out.others_user_not_found"), .notImplemented)
  func othersUserNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L473
  @Test(.spec("auth.session.sign_out.local_session_not_found"), .notImplemented)
  func localSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L491
  @Test(.spec("auth.session.sign_out.global_session_not_found"), .notImplemented)
  func globalSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L492
  @Test(.spec("auth.session.sign_out.others_session_not_found"), .notImplemented)
  func othersSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L495
  @Test(.spec("auth.session.sign_out.global_session_not_found_then_local"), .notImplemented)
  func globalSessionNotFoundThenLocal() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L504
  @Test(.spec("auth.session.sign_out.local_user_banned"), .notImplemented)
  func localUserBanned() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L521
  @Test(.spec("auth.session.sign_out.global_user_banned"), .notImplemented)
  func globalUserBanned() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L522
  @Test(.spec("auth.session.sign_out.others_user_banned"), .notImplemented)
  func othersUserBanned() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L536
  @Test(.spec("auth.session.sign_out.local_403_bad_jwt"), .mock, .notImplemented)
  func local403BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L537
  @Test(.spec("auth.session.sign_out.local_400_bad_jwt"), .mock, .notImplemented)
  func local400BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L538
  @Test(.spec("auth.session.sign_out.local_401_no_authorization"), .mock, .notImplemented)
  func local401NoAuthorization() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L539
  @Test(.spec("auth.session.sign_out.local_404"), .mock, .notImplemented)
  func local404() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L540
  @Test(.spec("auth.session.sign_out.local_500"), .mock, .notImplemented)
  func local500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L553
  @Test(.spec("auth.session.sign_out.global_403_bad_jwt"), .mock, .notImplemented)
  func global403BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L554
  @Test(.spec("auth.session.sign_out.global_400_bad_jwt"), .mock, .notImplemented)
  func global400BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L555
  @Test(.spec("auth.session.sign_out.global_401_no_authorization"), .mock, .notImplemented)
  func global401NoAuthorization() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L556
  @Test(.spec("auth.session.sign_out.global_404"), .mock, .notImplemented)
  func global404() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L557
  @Test(.spec("auth.session.sign_out.global_500"), .mock, .notImplemented)
  func global500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L561
  @Test(.spec("auth.session.sign_out.others_403_bad_jwt"), .mock, .notImplemented)
  func others403BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L562
  @Test(.spec("auth.session.sign_out.others_400_bad_jwt"), .mock, .notImplemented)
  func others400BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L563
  @Test(.spec("auth.session.sign_out.others_401_no_authorization"), .mock, .notImplemented)
  func others401NoAuthorization() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L564
  @Test(.spec("auth.session.sign_out.others_404"), .mock, .notImplemented)
  func others404() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L565
  @Test(.spec("auth.session.sign_out.others_500"), .mock, .notImplemented)
  func others500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L568
  @Test(.spec("auth.session.sign_out.local_network_failure"), .mock, .notImplemented)
  func localNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L586
  @Test(.spec("auth.session.sign_out.global_network_failure"), .mock, .notImplemented)
  func globalNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L587
  @Test(.spec("auth.session.sign_out.others_network_failure"), .mock, .notImplemented)
  func othersNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L590
  @Test(.spec("auth.session.sign_out.global_retry_after_failure"), .mock, .notImplemented)
  func globalRetryAfterFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L601
  @Test(.spec("auth.session.sign_out.local_expired_token"), .notImplemented)
  func localExpiredToken() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L612
  @Test(.spec("auth.session.sign_out.global_expired_token"), .mock, .notImplemented)
  func globalExpiredToken() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L623
  @Test(.spec("auth.session.sign_out.others_expired_token"), .notImplemented)
  func othersExpiredToken() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L635
  @Test(.spec("auth.session.sign_out.local_refresh_token_not_found"), .notImplemented)
  func localRefreshTokenNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L645
  @Test(.spec("auth.session.sign_out.global_refresh_token_not_found"), .notImplemented)
  func globalRefreshTokenNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L656
  @Test(.spec("auth.session.sign_out.others_refresh_token_not_found"), .notImplemented)
  func othersRefreshTokenNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L680
  @Test(.spec("auth.session.sign_out.local_refresh_session_not_found"), .mock, .notImplemented)
  func localRefreshSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L681
  @Test(.spec("auth.session.sign_out.local_refresh_session_expired"), .mock, .notImplemented)
  func localRefreshSessionExpired() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L695
  @Test(.spec("auth.session.sign_out.local_refresh_token_already_used"), .mock, .notImplemented)
  func localRefreshTokenAlreadyUsed() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L696
  @Test(.spec("auth.session.sign_out.local_refresh_429"), .mock, .notImplemented)
  func localRefresh429() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L697
  @Test(.spec("auth.session.sign_out.local_refresh_500"), .mock, .notImplemented)
  func localRefresh500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L698
  @Test(.spec("auth.session.sign_out.local_refresh_network_failure"), .mock, .notImplemented)
  func localRefreshNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L713
  @Test(.spec("auth.session.sign_out.global_refresh_session_not_found"), .mock, .notImplemented)
  func globalRefreshSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L714
  @Test(.spec("auth.session.sign_out.global_refresh_session_expired"), .mock, .notImplemented)
  func globalRefreshSessionExpired() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L715
  @Test(.spec("auth.session.sign_out.global_refresh_token_already_used"), .mock, .notImplemented)
  func globalRefreshTokenAlreadyUsed() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L716
  @Test(.spec("auth.session.sign_out.global_refresh_429"), .mock, .notImplemented)
  func globalRefresh429() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L731
  @Test(.spec("auth.session.sign_out.others_refresh_session_not_found"), .mock, .notImplemented)
  func othersRefreshSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L732
  @Test(.spec("auth.session.sign_out.others_refresh_session_expired"), .mock, .notImplemented)
  func othersRefreshSessionExpired() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L733
  @Test(.spec("auth.session.sign_out.others_refresh_token_already_used"), .mock, .notImplemented)
  func othersRefreshTokenAlreadyUsed() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L734
  @Test(.spec("auth.session.sign_out.others_refresh_429"), .mock, .notImplemented)
  func othersRefresh429() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L748
  @Test(.spec("auth.session.sign_out.global_refresh_500"), .mock, .notImplemented)
  func globalRefresh500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L749
  @Test(.spec("auth.session.sign_out.global_refresh_network_failure"), .mock, .notImplemented)
  func globalRefreshNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L750
  @Test(.spec("auth.session.sign_out.others_refresh_500"), .mock, .notImplemented)
  func othersRefresh500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L751
  @Test(.spec("auth.session.sign_out.others_refresh_network_failure"), .mock, .notImplemented)
  func othersRefreshNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L765
  @Test(.spec("auth.session.sign_out.local_refresh_in_flight"), .notImplemented)
  func localRefreshInFlight() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L766
  @Test(.spec("auth.session.sign_out.global_refresh_in_flight"), .notImplemented)
  func globalRefreshInFlight() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L769
  @Test(.spec("auth.session.sign_out.global_refresh_during_logout"), .notImplemented)
  func globalRefreshDuringLogout() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L788
  @Test(.spec("auth.session.sign_out.local_ends_only_this_session"))
  func localEndsOnlyThisSession() async throws {
    let (first, second) = try await SpecUser.signedInOnTwoDevices()

    try await first.signOut(scope: .local)

    _ = try await second.refreshSession()
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L789
  @Test(.spec("auth.session.sign_out.global_ends_every_session"))
  func globalEndsEverySession() async throws {
    let (first, second) = try await SpecUser.signedInOnTwoDevices()

    try await first.signOut(scope: .global)

    let error = await #expect(throws: AuthError.self) { try await second.refreshSession() }
    #expect(error?.kind == .sessionInvalidated)
  }

  // https://github.com/supabase/sdk/blob/baabe473b5a300972d864753de862e886528ee12/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L792
  @Test(.spec("auth.session.sign_out.others_ends_every_other_session"))
  func othersEndsEveryOtherSession() async throws {
    let (first, second) = try await SpecUser.signedInOnTwoDevices()

    try await first.signOut(scope: .others)

    let error = await #expect(throws: AuthError.self) { try await second.refreshSession() }
    #expect(error?.kind == .sessionInvalidated)
    _ = try await first.refreshSession()
  }

  // spec-tests-insert: new stubs go above this line
}
