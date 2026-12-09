// Spec tests for auth.session.sign_out, scaffolded from supabase/sdk.
// `./scripts/spec-tests.sh` adds stubs and owns the link above each test.
// Everything else is yours.

import Auth
import Foundation
import TestHelpers
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct AuthSessionSignOutSpecTests {
  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L352
  @Test(.spec("auth.session.sign_out.default_scope_is_sent"))
  func defaultScopeIsSent() async throws {
    let device = try await SpecDevice.signedIn()

    try await device.auth.signOut()

    // `local` is the default scope of this SDK.
    #expect(device.network.logoutRequests.map { $0.queryValue("scope") } == ["local"])
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L359
  @Test(.spec("auth.session.sign_out.access_token_is_bearer"))
  func accessTokenIsBearer() async throws {
    let device = try await SpecDevice.signedIn()
    let session = try #require(device.auth.currentSession)

    try await device.auth.signOut(scope: .local)

    #expect(device.network.logoutRequests.map(\.bearerCredential) == [session.accessToken])
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L365
  @Test(
    .spec("auth.session.sign_out.invalid_scope_is_rejected"),
    .notApplicable("SignOutScope is an enum, so an invalid scope does not compile"))
  func invalidScopeIsRejected() async throws {}

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L373
  @Test(
    .spec("auth.session.sign_out.listener_throws_still_sends"),
    .notApplicable("Auth events are an AsyncStream, so the SDK calls no listener that can throw"))
  func listenerThrowsStillSends() async throws {}

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L392
  @Test(.spec("auth.session.sign_out.local_no_session"))
  func localNoSession() async throws {
    try await signOutWithoutAStoredSessionSucceeds(scope: .local)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L393
  @Test(.spec("auth.session.sign_out.global_no_session"))
  func globalNoSession() async throws {
    try await signOutWithoutAStoredSessionSucceeds(scope: .global)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L396
  @Test(.spec("auth.session.sign_out.others_no_session"))
  func othersNoSession() async throws {
    let device = try await SpecDevice.onStack()
    let events = device.recordEvents()

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: .others)
    }

    #expect(error?.kind == .sessionMissing)
    #expect(device.network.requests.isEmpty)
    #expect(await events.ended().signOutReasons.isEmpty)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L406
  @Test(
    .spec("auth.session.sign_out.local_removes_session_before_request"), .timeLimit(.minutes(1)))
  func localRemovesSessionBeforeRequest() async throws {
    let device = try await SpecDevice.signedIn()
    let held = device.network.holdLogoutRequests()
    let whileHeld = device.recordEvents()
    let untilTheEnd = device.recordEvents()

    let signOut = Task { try await device.auth.signOut(scope: .local) }
    await held.arrivals(1)

    expectNoSession(on: device)
    #expect(await whileHeld.ended().signOutReasons == [.userInitiated])

    held.open()
    try await signOut.value

    // Still one sign-out event: no further one.
    #expect(await untilTheEnd.ended().signOutReasons == [.userInitiated])
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L417
  @Test(.spec("auth.session.sign_out.global_removes_session_after_answer"), .timeLimit(.minutes(1)))
  func globalRemovesSessionAfterAnswer() async throws {
    let device = try await SpecDevice.signedIn()
    let session = try #require(device.auth.currentSession)
    let held = device.network.holdLogoutRequests()
    let whileHeld = device.recordEvents()
    let untilTheEnd = device.recordEvents()

    let signOut = Task { try await device.auth.signOut(scope: .global) }
    await held.arrivals(1)

    expectSession(session, on: device)
    #expect(await whileHeld.ended().signOutReasons.isEmpty)

    held.open()
    try await signOut.value

    expectNoSession(on: device)
    #expect(await untilTheEnd.ended().signOutReasons == [.userInitiated])
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L429
  @Test(.spec("auth.session.sign_out.others_keeps_session"))
  func othersKeepsSession() async throws {
    let device = try await SpecDevice.signedIn()
    let session = try #require(device.auth.currentSession)
    let events = device.recordEvents()

    try await device.auth.signOut(scope: .others)

    expectSession(session, on: device)
    #expect(await events.ended().signOutReasons.isEmpty)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L447
  @Test(.spec("auth.session.sign_out.local_clears_auth_state"))
  func localClearsAuthState() async throws {
    try await signOutClearsAllStoredAuthState(scope: .local)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L448
  @Test(.spec("auth.session.sign_out.global_clears_auth_state"))
  func globalClearsAuthState() async throws {
    try await signOutClearsAllStoredAuthState(scope: .global)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L463
  @Test(.spec("auth.session.sign_out.local_user_not_found"))
  func localUserNotFound() async throws {
    try await aDeletedUserIsAlreadySignedOut(scope: .local)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L464
  @Test(.spec("auth.session.sign_out.global_user_not_found"))
  func globalUserNotFound() async throws {
    try await aDeletedUserIsAlreadySignedOut(scope: .global)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L467
  @Test(.spec("auth.session.sign_out.others_user_not_found"))
  func othersUserNotFound() async throws {
    let device = try await SpecDevice.signedIn()
    let session = try #require(device.auth.currentSession)
    try await device.deleteUser()
    let events = device.recordEvents()

    try await device.auth.signOut(scope: .others)

    expectSession(session, on: device)
    #expect(await events.ended().signOutReasons.isEmpty)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L477
  @Test(.spec("auth.session.sign_out.local_session_not_found"))
  func localSessionNotFound() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()
    try await second.auth.signOut(scope: .others)
    let events = first.recordEvents()

    try await first.auth.signOut(scope: .local)

    expectNoSession(on: first)
    #expect(await events.ended().signOutReasons.count == 1)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L495
  @Test(.spec("auth.session.sign_out.global_session_not_found"))
  func globalSessionNotFound() async throws {
    try await signOutFailsWhenAnotherDeviceEndedTheSession(scope: .global)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L496
  @Test(.spec("auth.session.sign_out.others_session_not_found"))
  func othersSessionNotFound() async throws {
    try await signOutFailsWhenAnotherDeviceEndedTheSession(scope: .others)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L499
  @Test(.spec("auth.session.sign_out.global_session_not_found_then_local"))
  func globalSessionNotFoundThenLocal() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()
    try await second.auth.signOut(scope: .others)
    let failed = await #expect(throws: AuthError.self) {
      try await first.auth.signOut(scope: .global)
    }
    expectError(failed, of: .error(.forbidden, "session_not_found"))

    try await first.auth.signOut(scope: .local)

    expectNoSession(on: first)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L508
  @Test(.spec("auth.session.sign_out.local_user_banned"))
  func localUserBanned() async throws {
    let device = try await SpecDevice.signedIn()
    try await device.banUser()

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: .local)
    }

    expectError(error, of: .error(.forbidden, "user_banned"))
    expectNoSession(on: device)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L525
  @Test(.spec("auth.session.sign_out.global_user_banned"))
  func globalUserBanned() async throws {
    try await aBannedUserKeepsTheSession(scope: .global)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L526
  @Test(.spec("auth.session.sign_out.others_user_banned"))
  func othersUserBanned() async throws {
    try await aBannedUserKeepsTheSession(scope: .others)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L540
  @Test(.spec("auth.session.sign_out.local_403_bad_jwt"), .mock)
  func local403BadJwt() async throws {
    try await localSignOutStaysSignedOut(whenLogoutAnswers: .error(.forbidden, "bad_jwt"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L541
  @Test(.spec("auth.session.sign_out.local_400_bad_jwt"), .mock)
  func local400BadJwt() async throws {
    try await localSignOutStaysSignedOut(whenLogoutAnswers: .error(.badRequest, "bad_jwt"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L542
  @Test(.spec("auth.session.sign_out.local_401_no_authorization"), .mock)
  func local401NoAuthorization() async throws {
    try await localSignOutStaysSignedOut(
      whenLogoutAnswers: .error(.unauthorized, "no_authorization"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L543
  @Test(.spec("auth.session.sign_out.local_404"), .mock)
  func local404() async throws {
    try await localSignOutStaysSignedOut(whenLogoutAnswers: .error(.notFound))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L544
  @Test(.spec("auth.session.sign_out.local_500"), .mock)
  func local500() async throws {
    try await localSignOutStaysSignedOut(whenLogoutAnswers: .error(.internalServerError))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L557
  @Test(.spec("auth.session.sign_out.global_403_bad_jwt"), .mock)
  func global403BadJwt() async throws {
    try await signOutKeepsTheSession(
      scope: .global, whenLogoutAnswers: .error(.forbidden, "bad_jwt"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L558
  @Test(.spec("auth.session.sign_out.global_400_bad_jwt"), .mock)
  func global400BadJwt() async throws {
    try await signOutKeepsTheSession(
      scope: .global, whenLogoutAnswers: .error(.badRequest, "bad_jwt"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L559
  @Test(.spec("auth.session.sign_out.global_401_no_authorization"), .mock)
  func global401NoAuthorization() async throws {
    try await signOutKeepsTheSession(
      scope: .global, whenLogoutAnswers: .error(.unauthorized, "no_authorization"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L560
  @Test(.spec("auth.session.sign_out.global_404"), .mock)
  func global404() async throws {
    try await signOutKeepsTheSession(scope: .global, whenLogoutAnswers: .error(.notFound))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L561
  @Test(.spec("auth.session.sign_out.global_500"), .mock)
  func global500() async throws {
    try await signOutKeepsTheSession(
      scope: .global, whenLogoutAnswers: .error(.internalServerError))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L565
  @Test(.spec("auth.session.sign_out.others_403_bad_jwt"), .mock)
  func others403BadJwt() async throws {
    try await signOutKeepsTheSession(
      scope: .others, whenLogoutAnswers: .error(.forbidden, "bad_jwt"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L566
  @Test(.spec("auth.session.sign_out.others_400_bad_jwt"), .mock)
  func others400BadJwt() async throws {
    try await signOutKeepsTheSession(
      scope: .others, whenLogoutAnswers: .error(.badRequest, "bad_jwt"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L567
  @Test(.spec("auth.session.sign_out.others_401_no_authorization"), .mock)
  func others401NoAuthorization() async throws {
    try await signOutKeepsTheSession(
      scope: .others, whenLogoutAnswers: .error(.unauthorized, "no_authorization"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L568
  @Test(.spec("auth.session.sign_out.others_404"), .mock)
  func others404() async throws {
    try await signOutKeepsTheSession(scope: .others, whenLogoutAnswers: .error(.notFound))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L569
  @Test(.spec("auth.session.sign_out.others_500"), .mock)
  func others500() async throws {
    try await signOutKeepsTheSession(
      scope: .others, whenLogoutAnswers: .error(.internalServerError))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L572
  @Test(.spec("auth.session.sign_out.local_network_failure"), .mock)
  func localNetworkFailure() async throws {
    try await localSignOutStaysSignedOut(whenLogoutAnswers: .networkFailure)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L590
  @Test(.spec("auth.session.sign_out.global_network_failure"), .mock)
  func globalNetworkFailure() async throws {
    try await signOutKeepsTheSession(scope: .global, whenLogoutAnswers: .networkFailure)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L591
  @Test(.spec("auth.session.sign_out.others_network_failure"), .mock)
  func othersNetworkFailure() async throws {
    try await signOutKeepsTheSession(scope: .others, whenLogoutAnswers: .networkFailure)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L594
  @Test(.spec("auth.session.sign_out.global_retry_after_failure"), .mock)
  func globalRetryAfterFailure() async throws {
    let device = try await SpecDevice.signedInMocked()
    device.network.answerLogout(with: .error(.internalServerError), .noContent)

    let first = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: .global)
    }
    try await device.auth.signOut(scope: .global)

    expectError(first, of: .error(.internalServerError))
    expectNoSession(on: device)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L605
  @Test(.spec("auth.session.sign_out.local_expired_token"))
  func localExpiredToken() async throws {
    let device = try await SpecDevice.signedIn()
    try device.expireStoredAccessToken()
    let events = device.recordEvents()

    try await device.auth.signOut(scope: .local)

    #expect(device.network.tokenRefreshes.count == 1)
    let refreshed = try #require(device.network.refreshedSessions.first)
    #expect(device.network.logoutRequests.map(\.bearerCredential) == [refreshed.accessToken])
    expectNoSession(on: device)
    #expect(await events.ended().map(\.event) == [.initialSession, .signedOut])
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L616
  @Test(.spec("auth.session.sign_out.global_expired_token"), .mock)
  func globalExpiredToken() async throws {
    let device = try await SpecDevice.signedInMocked()
    try device.expireStoredAccessToken()
    device.network.answerTokenRefresh(with: .session(.refreshed))
    device.network.answerLogout(with: .error(.internalServerError))

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: .global)
    }

    let refreshed = SpecServerSession.refreshed
    #expect(device.network.logoutRequests.map(\.bearerCredential) == [refreshed.accessToken])
    expectError(error, of: .error(.internalServerError))
    expectSession(from: refreshed, on: device)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L627
  @Test(.spec("auth.session.sign_out.others_expired_token"))
  func othersExpiredToken() async throws {
    let device = try await SpecDevice.signedIn()
    try device.expireStoredAccessToken()

    try await device.auth.signOut(scope: .others)

    let refreshed = try #require(device.network.refreshedSessions.first)
    #expect(device.network.logoutRequests.map(\.bearerCredential) == [refreshed.accessToken])
    expectSession(from: refreshed, on: device)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L639
  @Test(.spec("auth.session.sign_out.local_refresh_token_not_found"))
  func localRefreshTokenNotFound() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()
    try await second.auth.signOut(scope: .others)
    try first.expireStoredAccessToken()

    try await first.auth.signOut(scope: .local)

    #expect(first.network.logoutRequests.isEmpty)
    expectNoSession(on: first)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L649
  @Test(.spec("auth.session.sign_out.global_refresh_token_not_found"))
  func globalRefreshTokenNotFound() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()
    try await second.auth.signOut(scope: .others)
    try first.expireStoredAccessToken()
    let events = first.recordEvents()

    let error = await #expect(throws: AuthError.self) {
      try await first.auth.signOut(scope: .global)
    }

    expectError(error, of: .error(.badRequest, "refresh_token_not_found"))
    #expect(first.network.logoutRequests.isEmpty)
    expectNoSession(on: first)
    #expect(await events.ended().signOutReasons == [.userInitiated])
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L660
  @Test(.spec("auth.session.sign_out.others_refresh_token_not_found"))
  func othersRefreshTokenNotFound() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()
    try await second.auth.signOut(scope: .others)
    try first.expireStoredAccessToken()
    let events = first.recordEvents()

    let error = await #expect(throws: AuthError.self) {
      try await first.auth.signOut(scope: .others)
    }

    expectError(error, of: .error(.badRequest, "refresh_token_not_found"))
    #expect(first.network.logoutRequests.isEmpty)
    expectNoSession(on: first)
    #expect(await events.ended().signOutReasons == [.sessionExpired])
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L753
  @Test(.spec("auth.session.sign_out.local_refresh_session_not_found"), .mock)
  func localRefreshSessionNotFound() async throws {
    let device = try await SpecDevice.signedInMocked()
    try device.expireStoredAccessToken()
    device.network.answerTokenRefresh(with: .error(.badRequest, "session_not_found"))

    try await device.auth.signOut(scope: .local)

    #expect(device.network.logoutRequests.isEmpty)
    expectNoSession(on: device)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L774
  @Test(.spec("auth.session.sign_out.local_refresh_429"), .mock)
  func localRefresh429() async throws {
    try await localSignOutStaysSignedOut(whenTheRefreshFailsWith: .error(.tooManyRequests))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L775
  @Test(.spec("auth.session.sign_out.local_refresh_500"), .mock)
  func localRefresh500() async throws {
    try await localSignOutStaysSignedOut(whenTheRefreshFailsWith: .error(.internalServerError))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L776
  @Test(.spec("auth.session.sign_out.local_refresh_network_failure"), .mock)
  func localRefreshNetworkFailure() async throws {
    try await localSignOutStaysSignedOut(whenTheRefreshFailsWith: .networkFailure)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L791
  @Test(.spec("auth.session.sign_out.global_refresh_session_not_found"), .mock)
  func globalRefreshSessionNotFound() async throws {
    try await globalSignOutRemovesTheSession(
      onRefreshAnswer: .error(.badRequest, "session_not_found"))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L792
  @Test(.spec("auth.session.sign_out.global_refresh_429"), .mock)
  func globalRefresh429() async throws {
    try await globalSignOutRemovesTheSession(onRefreshAnswer: .error(.tooManyRequests))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L807
  @Test(.spec("auth.session.sign_out.others_refresh_session_not_found"), .mock, .notImplemented)
  func othersRefreshSessionNotFound() async throws {
    // Swift does not meet this scenario yet, so the body is commented out. The scenario asks for
    // the session-expired reason on the sign-out event. For this refresh answer Swift emits
    // `SignOutReason.sessionRevoked`, a reason that the Sign-Out Reason spec does not list.
    //
    // try await othersSignOutRemovesTheSession(
    //   onRefreshAnswer: .error(.badRequest, "session_not_found"))
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L808
  @Test(.spec("auth.session.sign_out.others_refresh_429"), .mock, .notImplemented)
  func othersRefresh429() async throws {
    // Swift does not meet this scenario yet, so the body is commented out. The scenario says
    // that a 429 answer to the refresh removes the session and emits the sign-out event. Swift
    // keeps the session and emits no event: it signs out only when the answer ends the session,
    // such as `refresh_token_not_found`.
    //
    // try await othersSignOutRemovesTheSession(onRefreshAnswer: .error(.tooManyRequests))
    specTestNotImplemented()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L822
  @Test(.spec("auth.session.sign_out.global_refresh_500"), .mock)
  func globalRefresh500() async throws {
    try await signOutKeepsTheSession(
      scope: .global, ifTheRefreshFailsWith: .error(.internalServerError))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L823
  @Test(.spec("auth.session.sign_out.global_refresh_network_failure"), .mock)
  func globalRefreshNetworkFailure() async throws {
    try await signOutKeepsTheSession(scope: .global, ifTheRefreshFailsWith: .networkFailure)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L824
  @Test(.spec("auth.session.sign_out.others_refresh_500"), .mock)
  func othersRefresh500() async throws {
    try await signOutKeepsTheSession(
      scope: .others, ifTheRefreshFailsWith: .error(.internalServerError))
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L825
  @Test(.spec("auth.session.sign_out.others_refresh_network_failure"), .mock)
  func othersRefreshNetworkFailure() async throws {
    try await signOutKeepsTheSession(scope: .others, ifTheRefreshFailsWith: .networkFailure)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L839
  @Test(.spec("auth.session.sign_out.local_refresh_in_flight"), .timeLimit(.minutes(1)))
  func localRefreshInFlight() async throws {
    try await aTokenRefreshInFlightDoesNotRestoreTheSession(scope: .local)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L840
  @Test(.spec("auth.session.sign_out.global_refresh_in_flight"), .timeLimit(.minutes(1)))
  func globalRefreshInFlight() async throws {
    try await aTokenRefreshInFlightDoesNotRestoreTheSession(scope: .global)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L843
  @Test(.spec("auth.session.sign_out.global_refresh_during_logout"), .timeLimit(.minutes(1)))
  func globalRefreshDuringLogout() async throws {
    let device = try await SpecDevice.signedIn()
    let held = device.network.holdLogoutRequests()
    let events = device.recordEvents()

    let signOut = Task { try await device.auth.signOut(scope: .global) }
    await held.arrivals(1)
    // This SDK does not make a refresh wait for a sign-out. So the refresh ends, and stores its
    // session, while the logout request is held.
    _ = try await device.auth.refreshSession()
    held.open()

    try await signOut.value
    expectNoSession(on: device)
    #expect(await events.ended().signOutReasons.count == 1)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L862
  @Test(.spec("auth.session.sign_out.local_ends_only_this_session"))
  func localEndsOnlyThisSession() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()

    try await first.auth.signOut(scope: .local)

    _ = try await second.auth.refreshSession()
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L863
  @Test(.spec("auth.session.sign_out.global_ends_every_session"))
  func globalEndsEverySession() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()

    try await first.auth.signOut(scope: .global)

    let error = await #expect(throws: AuthError.self) { try await second.auth.refreshSession() }
    #expect(error?.kind == .sessionInvalidated)
  }

  // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L866
  @Test(.spec("auth.session.sign_out.others_ends_every_other_session"))
  func othersEndsEveryOtherSession() async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()

    try await first.auth.signOut(scope: .others)

    let error = await #expect(throws: AuthError.self) { try await second.auth.refreshSession() }
    #expect(error?.kind == .sessionInvalidated)
    _ = try await first.auth.refreshSession()
  }

  /// The scenarios that name a setting of the Auth server: a session inactivity timeout, or a
  /// refresh token reuse interval of 0 seconds. They run on the stack of
  /// `Tests/IntegrationTests/supabase-session-limits`, where every session ends 2 seconds after
  /// its last token refresh. So a run on the default stack skips this suite
  /// (`--skip SessionLimits`), and a run on that stack runs nothing else
  /// (`--filter SessionLimits`).
  @Suite struct OnAStackWithSessionLimits {
    // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L675
    @Test(.spec("auth.session.sign_out.local_refresh_session_expired"))
    func localRefreshSessionExpired() async throws {
      let device = try await SpecDevice.signedIn()
      try await device.letSessionTimeOut()
      try device.expireStoredAccessToken()

      try await device.auth.signOut(scope: .local)

      #expect(device.network.logoutRequests.isEmpty)
      expectNoSession(on: device)
    }

    // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L686
    @Test(.spec("auth.session.sign_out.global_refresh_session_expired"))
    func globalRefreshSessionExpired() async throws {
      let device = try await SpecDevice.signedIn()
      try await device.letSessionTimeOut()
      try device.expireStoredAccessToken()
      let events = device.recordEvents()

      let error = await #expect(throws: AuthError.self) {
        try await device.auth.signOut(scope: .global)
      }

      expectError(error, of: .error(.badRequest, "session_expired"))
      #expect(device.network.logoutRequests.isEmpty)
      expectNoSession(on: device)
      #expect(await events.ended().signOutReasons == [.userInitiated])
    }

    // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L698
    @Test(.spec("auth.session.sign_out.others_refresh_session_expired"))
    func othersRefreshSessionExpired() async throws {
      let device = try await SpecDevice.signedIn()
      try await device.letSessionTimeOut()
      try device.expireStoredAccessToken()
      let events = device.recordEvents()

      let error = await #expect(throws: AuthError.self) {
        try await device.auth.signOut(scope: .others)
      }

      expectError(error, of: .error(.badRequest, "session_expired"))
      #expect(device.network.logoutRequests.isEmpty)
      expectNoSession(on: device)
      #expect(await events.ended().signOutReasons == [.sessionExpired])
    }

    // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L714
    @Test(.spec("auth.session.sign_out.local_refresh_token_already_used"))
    func localRefreshTokenAlreadyUsed() async throws {
      let device = try await SpecDevice.signedIn()
      try await device.refreshSessionTwiceOnSecondClient()
      try device.expireStoredAccessToken()

      let error = await #expect(throws: AuthError.self) {
        try await device.auth.signOut(scope: .local)
      }

      expectError(error, of: .error(.badRequest, "refresh_token_already_used"))
      #expect(device.network.logoutRequests.isEmpty)
      expectNoSession(on: device)
    }

    // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L725
    @Test(.spec("auth.session.sign_out.global_refresh_token_already_used"))
    func globalRefreshTokenAlreadyUsed() async throws {
      let device = try await SpecDevice.signedIn()
      try await device.refreshSessionTwiceOnSecondClient()
      try device.expireStoredAccessToken()
      let events = device.recordEvents()

      let error = await #expect(throws: AuthError.self) {
        try await device.auth.signOut(scope: .global)
      }

      expectError(error, of: .error(.badRequest, "refresh_token_already_used"))
      #expect(device.network.logoutRequests.isEmpty)
      expectNoSession(on: device)
      #expect(await events.ended().signOutReasons == [.userInitiated])
    }

    // https://github.com/supabase/sdk/blob/03ba0b5c25eec91a3b529785b669b9be497b1b41/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L737
    @Test(.spec("auth.session.sign_out.others_refresh_token_already_used"), .notImplemented)
    func othersRefreshTokenAlreadyUsed() async throws {
      // Swift does not meet this scenario yet, so the body is commented out. The scenario asks
      // for the session-expired reason on the sign-out event. For this refresh answer Swift
      // emits `SignOutReason.sessionRevoked`, a reason that the Sign-Out Reason spec does not
      // list.
      //
      // let device = try await SpecDevice.signedIn()
      // try await device.refreshSessionTwiceOnSecondClient()
      // try device.expireStoredAccessToken()
      // let events = device.recordEvents()
      //
      // let error = await #expect(throws: AuthError.self) {
      //   try await device.auth.signOut(scope: .others)
      // }
      //
      // expectError(error, of: .error(.badRequest, "refresh_token_already_used"))
      // #expect(device.network.logoutRequests.isEmpty)
      // expectNoSession(on: device)
      // #expect(await events.ended().signOutReasons == [.sessionExpired])
      specTestNotImplemented()
    }
  }

  // spec-tests-insert: new stubs go above this line
}

// MARK: - Scenario templates

// A scenario template has one test for each row of its `Examples`. Each of those tests calls the
// function of its template here, with the values of its row.
extension AuthSessionSignOutSpecTests {
  /// "Sign-out without a stored session succeeds under <scope>".
  private func signOutWithoutAStoredSessionSucceeds(scope: SignOutScope) async throws {
    let device = try await SpecDevice.onStack()
    let flow = try await device.startPKCESignIn()
    try #require(device.storageHolds(flow))
    let events = device.recordEvents()

    try await device.auth.signOut(scope: scope)

    #expect(device.network.requests.isEmpty)
    #expect(!device.storageHolds(flow))
    #expect(await events.ended().signOutReasons.count == 1)
  }

  /// "Sign-out with scope <scope> clears all stored auth state".
  private func signOutClearsAllStoredAuthState(scope: SignOutScope) async throws {
    let device = try await SpecDevice.signedIn()
    let user = try #require(device.auth.currentUser)
    let flow = try await device.startPKCESignIn()
    try #require(device.storageHolds(flow))
    try #require(device.storageMentions(user.id.uuidString))

    try await device.auth.signOut(scope: scope)

    expectNoSession(on: device)
    #expect(!device.storageHolds(flow))
    // This SDK stores the user object inside the session only. So no copy is left when nothing
    // in storage names the user.
    #expect(!device.storageMentions(user.id.uuidString))
  }

  /// "A deleted user is already signed out under <scope>".
  private func aDeletedUserIsAlreadySignedOut(scope: SignOutScope) async throws {
    let device = try await SpecDevice.signedIn()
    try await device.deleteUser()
    let events = device.recordEvents()

    try await device.auth.signOut(scope: scope)

    expectNoSession(on: device)
    #expect(await events.ended().signOutReasons.count == 1)
  }

  /// "Sign-out with scope <scope> fails when another device ended the session".
  private func signOutFailsWhenAnotherDeviceEndedTheSession(scope: SignOutScope) async throws {
    let (first, second) = try await SpecDevice.signedInOnTwoDevices()
    let session = try #require(first.auth.currentSession)
    try await second.auth.signOut(scope: .others)
    let events = first.recordEvents()

    let error = await #expect(throws: AuthError.self) {
      try await first.auth.signOut(scope: scope)
    }

    expectError(error, of: .error(.forbidden, "session_not_found"))
    expectSession(session, on: first)
    #expect(await events.ended().signOutReasons.isEmpty)
  }

  /// "Sign-out with scope <scope> of a banned user keeps the session".
  private func aBannedUserKeepsTheSession(scope: SignOutScope) async throws {
    let device = try await SpecDevice.signedIn()
    let session = try #require(device.auth.currentSession)
    try await device.banUser()
    let events = device.recordEvents()

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: scope)
    }

    expectError(error, of: .error(.forbidden, "user_banned"))
    expectSession(session, on: device)
    #expect(await events.ended().signOutReasons.isEmpty)
  }

  /// "Local sign-out stays signed out when logout answers <answer>", and the scenario of a
  /// network failure, which has the same steps.
  private func localSignOutStaysSignedOut(whenLogoutAnswers answer: SpecAnswer) async throws {
    let device = try await SpecDevice.signedInMocked()
    device.network.answerLogout(with: answer)

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: .local)
    }

    expectError(error, of: answer)
    expectNoSession(on: device)
  }

  /// "Sign-out with scope <scope> keeps the session when logout answers <answer>", and "… on a
  /// network failure", which has the same steps.
  private func signOutKeepsTheSession(
    scope: SignOutScope, whenLogoutAnswers answer: SpecAnswer
  ) async throws {
    let device = try await SpecDevice.signedInMocked()
    let session = try #require(device.auth.currentSession)
    device.network.answerLogout(with: answer)
    let events = device.recordEvents()

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: scope)
    }

    expectError(error, of: answer)
    expectSession(session, on: device)
    #expect(await events.ended().signOutReasons.isEmpty)
  }

  /// "Local sign-out stays signed out when the refresh fails with <failure>".
  private func localSignOutStaysSignedOut(
    whenTheRefreshFailsWith failure: SpecAnswer
  ) async throws {
    let device = try await SpecDevice.signedInMocked()
    try device.expireStoredAccessToken()
    device.network.answerTokenRefresh(with: failure)

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: .local)
    }

    expectError(error, of: failure)
    #expect(device.network.logoutRequests.isEmpty)
    expectNoSession(on: device)
  }

  /// "Global sign-out removes the session on refresh answer <answer>".
  private func globalSignOutRemovesTheSession(onRefreshAnswer answer: SpecAnswer) async throws {
    try await signOutRemovesTheSession(
      scope: .global, onRefreshAnswer: answer, reason: .userInitiated)
  }

  /// "Sign-out of the other sessions removes the session on refresh answer <answer>".
  private func othersSignOutRemovesTheSession(onRefreshAnswer answer: SpecAnswer) async throws {
    try await signOutRemovesTheSession(
      scope: .others, onRefreshAnswer: answer, reason: .sessionExpired)
  }

  /// The steps the two templates above share. They differ in the reason of the sign-out event.
  private func signOutRemovesTheSession(
    scope: SignOutScope, onRefreshAnswer answer: SpecAnswer, reason: SignOutReason
  ) async throws {
    let device = try await SpecDevice.signedInMocked()
    try device.expireStoredAccessToken()
    device.network.answerTokenRefresh(with: answer)
    let events = device.recordEvents()

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: scope)
    }

    expectError(error, of: answer)
    #expect(device.network.logoutRequests.isEmpty)
    expectNoSession(on: device)
    #expect(await events.ended().signOutReasons == [reason])
  }

  /// "Sign-out with scope <scope> keeps the session if the refresh fails with <failure>".
  private func signOutKeepsTheSession(
    scope: SignOutScope, ifTheRefreshFailsWith failure: SpecAnswer
  ) async throws {
    let device = try await SpecDevice.signedInMocked()
    try device.expireStoredAccessToken()
    let session = try #require(device.auth.currentSession)
    device.network.answerTokenRefresh(with: failure)

    let error = await #expect(throws: AuthError.self) {
      try await device.auth.signOut(scope: scope)
    }

    expectError(error, of: failure)
    #expect(device.network.logoutRequests.isEmpty)
    expectSession(session, on: device)
  }

  /// "A token refresh in flight does not restore the session under <scope>".
  private func aTokenRefreshInFlightDoesNotRestoreTheSession(scope: SignOutScope) async throws {
    let device = try await SpecDevice.signedIn()
    let held = device.network.holdTokenRefreshAnswers()
    let refresh = Task { try await device.auth.refreshSession() }
    await held.arrivals(1)

    let signOut = Task { try await device.auth.signOut(scope: scope) }
    // The sign-out has started once its logout request is out.
    try #require(await waitUntil { !device.network.logoutRequests.isEmpty })
    held.open()

    try await signOut.value
    _ = await refresh.result
    expectNoSession(on: device)
  }
}

// MARK: - Then

/// "No session is stored": the client holds none, and neither does its storage.
private func expectNoSession(
  on device: SpecDevice, sourceLocation: SourceLocation = #_sourceLocation
) {
  #expect(device.auth.currentSession == nil, sourceLocation: sourceLocation)
  #expect(!device.storageHoldsSession, sourceLocation: sourceLocation)
}

/// "The session is still stored": the client holds `session`, and its storage holds a session.
private func expectSession(
  _ session: Session, on device: SpecDevice, sourceLocation: SourceLocation = #_sourceLocation
) {
  #expect(device.auth.currentSession == session, sourceLocation: sourceLocation)
  #expect(device.storageHoldsSession, sourceLocation: sourceLocation)
}

/// "The session from that refresh is stored": the client holds the tokens that `answer` sent,
/// and its storage holds a session.
private func expectSession(
  from answer: SpecServerSession, on device: SpecDevice,
  sourceLocation: SourceLocation = #_sourceLocation
) {
  let session = device.auth.currentSession
  #expect(session?.accessToken == answer.accessToken, sourceLocation: sourceLocation)
  #expect(session?.refreshToken == answer.refreshToken, sourceLocation: sourceLocation)
  #expect(device.storageHoldsSession, sourceLocation: sourceLocation)
}

/// "The call fails with the server's error", or "with the refresh error": `error` is the error
/// of `answer`. For a network failure it is the SDK's retryable network error.
private func expectError(
  _ error: AuthError?, of answer: SpecAnswer, sourceLocation: SourceLocation = #_sourceLocation
) {
  switch answer {
  case .error(let status, let code):
    #expect(error?.response?.status == status, sourceLocation: sourceLocation)
    #expect(error?.code?.rawValue == code, sourceLocation: sourceLocation)
  case .networkFailure:
    #expect(error?.kind == .transport, sourceLocation: sourceLocation)
  case .noContent, .session:
    Issue.record("\(answer) is not a failure.", sourceLocation: sourceLocation)
  }
}
