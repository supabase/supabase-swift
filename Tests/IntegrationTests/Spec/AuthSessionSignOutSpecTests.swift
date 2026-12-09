// Spec tests for auth.session.sign_out, scaffolded from supabase/sdk.
// `./scripts/spec-tests.sh` adds stubs and owns the link above each test.
// Everything else is yours.

import Auth
import Foundation
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct AuthSessionSignOutSpecTests {
  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L352
  @Test(.spec("auth.session.sign_out.default_scope_is_sent"), .notImplemented)
  func defaultScopeIsSent() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L359
  @Test(.spec("auth.session.sign_out.access_token_is_bearer"), .notImplemented)
  func accessTokenIsBearer() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L365
  @Test(.spec("auth.session.sign_out.invalid_scope_is_rejected"), .notImplemented)
  func invalidScopeIsRejected() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L373
  @Test(.spec("auth.session.sign_out.listener_throws_still_sends"), .notImplemented)
  func listenerThrowsStillSends() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L392
  @Test(.spec("auth.session.sign_out.local_no_session"), .notImplemented)
  func localNoSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L393
  @Test(.spec("auth.session.sign_out.global_no_session"), .notImplemented)
  func globalNoSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L396
  @Test(.spec("auth.session.sign_out.others_no_session"), .notImplemented)
  func othersNoSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L406
  @Test(.spec("auth.session.sign_out.local_removes_session_before_request"), .notImplemented)
  func localRemovesSessionBeforeRequest() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L417
  @Test(.spec("auth.session.sign_out.global_removes_session_after_answer"), .notImplemented)
  func globalRemovesSessionAfterAnswer() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L429
  @Test(.spec("auth.session.sign_out.others_keeps_session"), .notImplemented)
  func othersKeepsSession() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L447
  @Test(.spec("auth.session.sign_out.local_clears_auth_state"), .notImplemented)
  func localClearsAuthState() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L448
  @Test(.spec("auth.session.sign_out.global_clears_auth_state"), .notImplemented)
  func globalClearsAuthState() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L463
  @Test(.spec("auth.session.sign_out.local_user_not_found"), .notImplemented)
  func localUserNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L464
  @Test(.spec("auth.session.sign_out.global_user_not_found"), .notImplemented)
  func globalUserNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L467
  @Test(.spec("auth.session.sign_out.others_user_not_found"), .notImplemented)
  func othersUserNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L477
  @Test(.spec("auth.session.sign_out.local_session_not_found"), .notImplemented)
  func localSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L495
  @Test(.spec("auth.session.sign_out.global_session_not_found"), .notImplemented)
  func globalSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L496
  @Test(.spec("auth.session.sign_out.others_session_not_found"), .notImplemented)
  func othersSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L499
  @Test(.spec("auth.session.sign_out.global_session_not_found_then_local"), .notImplemented)
  func globalSessionNotFoundThenLocal() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L508
  @Test(.spec("auth.session.sign_out.local_user_banned"), .notImplemented)
  func localUserBanned() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L525
  @Test(.spec("auth.session.sign_out.global_user_banned"), .notImplemented)
  func globalUserBanned() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L526
  @Test(.spec("auth.session.sign_out.others_user_banned"), .notImplemented)
  func othersUserBanned() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L540
  @Test(.spec("auth.session.sign_out.local_403_bad_jwt"), .mock, .notImplemented)
  func local403BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L541
  @Test(.spec("auth.session.sign_out.local_400_bad_jwt"), .mock, .notImplemented)
  func local400BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L542
  @Test(.spec("auth.session.sign_out.local_401_no_authorization"), .mock, .notImplemented)
  func local401NoAuthorization() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L543
  @Test(.spec("auth.session.sign_out.local_404"), .mock, .notImplemented)
  func local404() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L544
  @Test(.spec("auth.session.sign_out.local_500"), .mock, .notImplemented)
  func local500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L557
  @Test(.spec("auth.session.sign_out.global_403_bad_jwt"), .mock, .notImplemented)
  func global403BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L558
  @Test(.spec("auth.session.sign_out.global_400_bad_jwt"), .mock, .notImplemented)
  func global400BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L559
  @Test(.spec("auth.session.sign_out.global_401_no_authorization"), .mock, .notImplemented)
  func global401NoAuthorization() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L560
  @Test(.spec("auth.session.sign_out.global_404"), .mock, .notImplemented)
  func global404() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L561
  @Test(.spec("auth.session.sign_out.global_500"), .mock, .notImplemented)
  func global500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L565
  @Test(.spec("auth.session.sign_out.others_403_bad_jwt"), .mock, .notImplemented)
  func others403BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L566
  @Test(.spec("auth.session.sign_out.others_400_bad_jwt"), .mock, .notImplemented)
  func others400BadJwt() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L567
  @Test(.spec("auth.session.sign_out.others_401_no_authorization"), .mock, .notImplemented)
  func others401NoAuthorization() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L568
  @Test(.spec("auth.session.sign_out.others_404"), .mock, .notImplemented)
  func others404() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L569
  @Test(.spec("auth.session.sign_out.others_500"), .mock, .notImplemented)
  func others500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L572
  @Test(.spec("auth.session.sign_out.local_network_failure"), .mock, .notImplemented)
  func localNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L590
  @Test(.spec("auth.session.sign_out.global_network_failure"), .mock, .notImplemented)
  func globalNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L591
  @Test(.spec("auth.session.sign_out.others_network_failure"), .mock, .notImplemented)
  func othersNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L594
  @Test(.spec("auth.session.sign_out.global_retry_after_failure"), .mock, .notImplemented)
  func globalRetryAfterFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L605
  @Test(.spec("auth.session.sign_out.local_expired_token"), .notImplemented)
  func localExpiredToken() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L616
  @Test(.spec("auth.session.sign_out.global_expired_token"), .mock, .notImplemented)
  func globalExpiredToken() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L627
  @Test(.spec("auth.session.sign_out.others_expired_token"), .notImplemented)
  func othersExpiredToken() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L639
  @Test(.spec("auth.session.sign_out.local_refresh_token_not_found"), .notImplemented)
  func localRefreshTokenNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L649
  @Test(.spec("auth.session.sign_out.global_refresh_token_not_found"), .notImplemented)
  func globalRefreshTokenNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L660
  @Test(.spec("auth.session.sign_out.others_refresh_token_not_found"), .notImplemented)
  func othersRefreshTokenNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L753
  @Test(.spec("auth.session.sign_out.local_refresh_session_not_found"), .mock, .notImplemented)
  func localRefreshSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L675
  @Test(.spec("auth.session.sign_out.local_refresh_session_expired"), .notImplemented)
  func localRefreshSessionExpired() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L714
  @Test(.spec("auth.session.sign_out.local_refresh_token_already_used"), .notImplemented)
  func localRefreshTokenAlreadyUsed() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L774
  @Test(.spec("auth.session.sign_out.local_refresh_429"), .mock, .notImplemented)
  func localRefresh429() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L775
  @Test(.spec("auth.session.sign_out.local_refresh_500"), .mock, .notImplemented)
  func localRefresh500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L776
  @Test(.spec("auth.session.sign_out.local_refresh_network_failure"), .mock, .notImplemented)
  func localRefreshNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L791
  @Test(.spec("auth.session.sign_out.global_refresh_session_not_found"), .mock, .notImplemented)
  func globalRefreshSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L686
  @Test(.spec("auth.session.sign_out.global_refresh_session_expired"), .notImplemented)
  func globalRefreshSessionExpired() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L725
  @Test(.spec("auth.session.sign_out.global_refresh_token_already_used"), .notImplemented)
  func globalRefreshTokenAlreadyUsed() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L792
  @Test(.spec("auth.session.sign_out.global_refresh_429"), .mock, .notImplemented)
  func globalRefresh429() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L807
  @Test(.spec("auth.session.sign_out.others_refresh_session_not_found"), .mock, .notImplemented)
  func othersRefreshSessionNotFound() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L698
  @Test(.spec("auth.session.sign_out.others_refresh_session_expired"), .notImplemented)
  func othersRefreshSessionExpired() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L737
  @Test(.spec("auth.session.sign_out.others_refresh_token_already_used"), .notImplemented)
  func othersRefreshTokenAlreadyUsed() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L808
  @Test(.spec("auth.session.sign_out.others_refresh_429"), .mock, .notImplemented)
  func othersRefresh429() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L822
  @Test(.spec("auth.session.sign_out.global_refresh_500"), .mock, .notImplemented)
  func globalRefresh500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L823
  @Test(.spec("auth.session.sign_out.global_refresh_network_failure"), .mock, .notImplemented)
  func globalRefreshNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L824
  @Test(.spec("auth.session.sign_out.others_refresh_500"), .mock, .notImplemented)
  func othersRefresh500() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L825
  @Test(.spec("auth.session.sign_out.others_refresh_network_failure"), .mock, .notImplemented)
  func othersRefreshNetworkFailure() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L839
  @Test(.spec("auth.session.sign_out.local_refresh_in_flight"), .notImplemented)
  func localRefreshInFlight() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L840
  @Test(.spec("auth.session.sign_out.global_refresh_in_flight"), .notImplemented)
  func globalRefreshInFlight() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L843
  @Test(.spec("auth.session.sign_out.global_refresh_during_logout"), .notImplemented)
  func globalRefreshDuringLogout() async throws {
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L862
  @Test(.spec("auth.session.sign_out.local_ends_only_this_session"))
  func localEndsOnlyThisSession() async throws {
    let (first, second) = try await SpecUser.signedInOnTwoDevices()

    try await first.signOut(scope: .local)

    _ = try await second.refreshSession()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L863
  @Test(.spec("auth.session.sign_out.global_ends_every_session"))
  func globalEndsEverySession() async throws {
    let (first, second) = try await SpecUser.signedInOnTwoDevices()

    try await first.signOut(scope: .global)

    let error = await #expect(throws: AuthError.self) { try await second.refreshSession() }
    #expect(error?.kind == .sessionInvalidated)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L866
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
