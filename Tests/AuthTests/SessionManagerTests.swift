//
//  SessionManagerTests.swift
//
//
//  Created by Guilherme Souza on 23/10/23.
//

import ConcurrencyExtras
import CustomDump
import Foundation
import InlineSnapshotTesting
import TestHelpers
import Testing

@testable import Auth

// `withMainSerialExecutor` mutates a process-global flag (ConcurrencyExtras'
// `uncheckedUseMainSerialExecutor`) to force deterministic task scheduling within its closure.
// Swift Testing runs tests in the same suite concurrently by default, so two tests racing to
// flip that global would interfere with each other — serialize this suite, mirroring the
// `_clock`-swap precedent in PostgrestBuilderTests (PR #1095). `.mainSerialExecutorSerialized`
// additionally prevents this suite from interleaving with any other suite (in this or another
// target) that also calls `withMainSerialExecutor`, since `.serialized` alone only serializes a
// suite's own tests.
@Suite(.serialized, .mainSerialExecutorSerialized)
struct SessionManagerTests {
  let http = HTTPClientMock()
  // Unique negative clientID so this suite's process-global `Dependencies` entry can't be
  // clobbered by another suite running concurrently (Swift Testing runs suites in parallel;
  // `AuthClientID` is an `Int` and `AuthClient`'s own generator only ever hands out positive ids,
  // so negatives are collision-free).
  let clientID: AuthClientID = -1

  var sut: SessionManager {
    Dependencies[clientID].sessionManager
  }

  init() {
    Dependencies[clientID] = .init(
      configuration: .init(
        url: clientURL,
        localStorage: InMemoryLocalStorage(),
        autoRefreshToken: false
      ),
      http: http,
      api: APIClient(clientID: clientID),
      codeVerifierStorage: .mock,
      sessionStorage: SessionStorage.live(clientID: clientID),
      sessionManager: SessionManager.live(clientID: clientID)
    )
  }

  @Test
  func session_shouldFailWithSessionNotFound() async {
    await withMainSerialExecutor {
      do {
        _ = try await sut.session()
        Issue.record("Expected a \(AuthError.sessionMissing) failure")
      } catch {
        assertInlineSnapshot(of: error, as: .dump) {
          """
          - AuthError.sessionMissing

          """
        }
      }
    }
  }

  @Test
  func session_shouldReturnValidSession() async throws {
    try await withMainSerialExecutor {
      let session = Session.validSession
      Dependencies[clientID].sessionStorage.store(session)

      let returnedSession = try await sut.session()
      expectNoDifference(returnedSession, session)
    }
  }

  @Test
  func session_shouldRefreshSession_whenCurrentSessionExpired() async throws {
    try await withMainSerialExecutor {
      let currentSession = Session.expiredSession
      Dependencies[clientID].sessionStorage.store(currentSession)

      let validSession = Session.validSession

      let refreshSessionCallCount = LockIsolated(0)

      let (refreshSessionStream, refreshSessionContinuation) = AsyncStream<Session>.makeStream()

      await http.when(
        { $0.url.path.contains("/token") },
        return: { _ in
          refreshSessionCallCount.withValue { $0 += 1 }
          let session = await refreshSessionStream.first(where: { _ in true })!
          return .stub(session)
        }
      )

      // Fire N tasks and call sut.session()
      let tasks = (0..<10).map { _ in
        Task {
          try await sut.session()
        }
      }

      await Task.yield()

      refreshSessionContinuation.yield(validSession)
      refreshSessionContinuation.finish()

      // Await for all tasks to complete.
      var result: [Result<Session, any Error>] = []
      for task in tasks {
        let value = await task.result
        result.append(value)
      }

      // Verify that refresher and storage was called only once.
      expectNoDifference(refreshSessionCallCount.value, 1)
      expectNoDifference(
        try result.map { try $0.get().accessToken },
        (0..<10).map { _ in validSession.accessToken }
      )
    }
  }

  // MARK: - Commit guard (SDK-1882)

  /// A session with tokens derived from `name`, so two sessions in one test are distinguishable.
  private func session(_ name: String) -> Session {
    Session(
      accessToken: "\(name)-access",
      tokenType: "bearer",
      expiresIn: 120,
      expiresAt: Date().addingTimeInterval(120).timeIntervalSince1970,
      refreshToken: "\(name)-refresh",
      user: User(fromMockNamed: "user")
    )
  }

  /// Holds the `/token` response until `release()` is called, so a sign-out can interleave.
  private func heldTokenResponse(
    _ response: @escaping @Sendable () throws -> HTTPResponse
  ) async -> (requestSeen: LockIsolated<Bool>, release: @Sendable () -> Void) {
    let (gate, continuation) = AsyncStream<Void>.makeStream()
    let requestSeen = LockIsolated(false)

    await http.when(
      { $0.url.path.contains("/token") },
      return: { _ in
        requestSeen.setValue(true)
        _ = await gate.first(where: { _ in true })
        return try response()
      }
    )

    return (
      requestSeen,
      {
        continuation.yield(())
        continuation.finish()
      }
    )
  }

  private func collectAuthEvents() -> (events: LockIsolated<[AuthChangeEvent]>, stop: () -> Void) {
    let events = LockIsolated<[AuthChangeEvent]>([])
    let token = Dependencies[clientID].eventEmitter.attach { event, _ in
      events.withValue { $0.append(event) }
    }
    return (events, { token.cancel() })
  }

  @Test
  func staleRefreshDoesNotOverwriteANewerStoredSession() async throws {
    let userA = session("A")
    let userB = session("B")
    let refreshedA = session("A2")

    Dependencies[clientID].sessionStorage.store(userA)
    let (requestSeen, release) = await heldTokenResponse {
      .stub(refreshedA)
    }
    let (events, stopCollecting) = collectAuthEvents()
    defer { stopCollecting() }

    let refresh = Task { try await sut.refreshSession(userA.refreshToken) }
    let sawRequest = await waitUntil { requestSeen.value }
    #expect(sawRequest)

    // User A signs out, then user B signs in — both land while A's refresh is in flight.
    await sut.remove()
    await sut.update(userB)

    release()
    let result = await refresh.result

    expectNoDifference(
      Dependencies[clientID].sessionStorage.get()?.refreshToken, userB.refreshToken)
    #expect(!events.value.contains(.tokenRefreshed))
    expectNoDifference(result.error as? AuthError, .refreshDiscarded)
  }

  @Test
  func staleRefreshDoesNotDeleteANewerStoredSessionOnACleanupError() async throws {
    let userA = session("A")
    let userB = session("B")

    Dependencies[clientID].sessionStorage.store(userA)
    // `/logout` has already revoked A's refresh token by the time this answer arrives.
    let (requestSeen, release) = await heldTokenResponse {
      .stub(
        #"{"code":"refresh_token_not_found","message":"Refresh Token Not Found"}"#,
        code: 400,
        headers: ["X-Supabase-Api-Version": "2024-01-01"]
      )
    }
    let (events, stopCollecting) = collectAuthEvents()
    defer { stopCollecting() }

    let refresh = Task { try await sut.refreshSession(userA.refreshToken) }
    let sawRequest = await waitUntil { requestSeen.value }
    #expect(sawRequest)

    await sut.remove()
    await sut.update(userB)

    release()
    let result = await refresh.result

    expectNoDifference(
      Dependencies[clientID].sessionStorage.get()?.refreshToken, userB.refreshToken)
    #expect(!events.value.contains(.signedOut))
    // A's caller still learns its own session is gone — the server did reject A's refresh token.
    // What must not happen is B being signed out along with it.
    expectNoDifference(result.error as? AuthError, .sessionMissing)
  }

  @Test
  func refreshForADifferentTokenDoesNotJoinAnInFlightRefresh() async throws {
    let userA = session("A")
    let userB = session("B")
    let refreshedA = session("A2")
    let refreshedB = session("B2")

    Dependencies[clientID].sessionStorage.store(userA)

    let tokensRequested = LockIsolated<[String]>([])
    let (gate, continuation) = AsyncStream<Void>.makeStream()

    struct RefreshBody: Decodable { let refreshToken: String }

    // Answers each token with its own rotated session, so joining the wrong task is visible in
    // the result and not only in the request count.
    await http.when(
      { $0.url.path.contains("/token") },
      return: { request in
        let refreshToken = try AuthClient.Configuration.jsonDecoder.decode(
          RefreshBody.self, from: request.body ?? Data()
        ).refreshToken
        tokensRequested.withValue { $0.append(refreshToken) }

        // Hold A's request only, so B's refresh is requested while A's is still in flight.
        if refreshToken == userA.refreshToken {
          _ = await gate.first(where: { _ in true })
        }
        return .stub(refreshToken == userA.refreshToken ? refreshedA : refreshedB)
      }
    )

    let refreshA = Task { try await sut.refreshSession(userA.refreshToken) }
    let sawRequest = await waitUntil { tokensRequested.value.contains(userA.refreshToken) }
    #expect(sawRequest)

    await sut.update(userB)
    // Started as a task, not awaited inline: while the bug is present B joins A's gated task, and
    // awaiting inline would deadlock against the release below instead of failing.
    let refreshB = Task { try await sut.refreshSession(userB.refreshToken) }
    _ = await waitUntil { tokensRequested.value.count == 2 }

    continuation.yield(())
    continuation.finish()
    _ = await refreshA.result
    let resultB = await refreshB.result

    // B asked to refresh its own token, so it must not be served A's in-flight task.
    expectNoDifference(try resultB.get().refreshToken, refreshedB.refreshToken)
    expectNoDifference(tokensRequested.value.sorted(), [userA, userB].map(\.refreshToken).sorted())
  }

  @Test
  func refreshForTheSameTokenJoinsTheInFlightRefreshAfterAnotherTokenIntervened() async throws {
    let userA = session("A")
    let userB = session("B")

    Dependencies[clientID].sessionStorage.store(userA)

    let tokensRequested = LockIsolated<[String]>([])
    let (gate, continuation) = AsyncStream<Void>.makeStream()

    struct RefreshBody: Decodable { let refreshToken: String }

    await http.when(
      { $0.url.path.contains("/token") },
      return: { request in
        let refreshToken = try AuthClient.Configuration.jsonDecoder.decode(
          RefreshBody.self, from: request.body ?? Data()
        ).refreshToken
        tokensRequested.withValue { $0.append(refreshToken) }

        if refreshToken == userA.refreshToken {
          _ = await gate.first(where: { _ in true })
        }
        return .stub(userA)
      }
    )

    let firstA = Task { try await sut.refreshSession(userA.refreshToken) }
    let sawFirstA = await waitUntil { tokensRequested.value.contains(userA.refreshToken) }
    #expect(sawFirstA)

    // B's refresh must not evict A's in-flight task, so this second A joins the first rather than
    // redeeming A's refresh token a second time.
    let refreshB = Task { try await sut.refreshSession(userB.refreshToken) }
    _ = await waitUntil { tokensRequested.value.contains(userB.refreshToken) }
    let secondA = Task { try await sut.refreshSession(userA.refreshToken) }
    // A short window: while the bug is present the third request is issued as soon as the join
    // check misses, so this only has to outlast that — not wait out a full timeout.
    _ = await waitUntil(timeout: 0.5) { tokensRequested.value.count > 2 }

    continuation.yield(())
    continuation.finish()
    _ = await firstA.result
    _ = await refreshB.result
    _ = await secondA.result

    expectNoDifference(tokensRequested.value.filter { $0 == userA.refreshToken }.count, 1)
  }

  @Test
  func refreshCommitsWhenStorageStartsEmpty() async throws {
    // `setSession(accessToken:refreshToken:)` refreshes an externally-sourced token with nothing
    // stored yet. The guard must not mistake that for a session replaced under it.
    let hydrated = session("hydrated")

    await http.when(
      { $0.url.path.contains("/token") },
      return: { _ in .stub(hydrated) }
    )

    let result = try await sut.refreshSession("externally-sourced-refresh")

    expectNoDifference(result.refreshToken, hydrated.refreshToken)
    expectNoDifference(
      Dependencies[clientID].sessionStorage.get()?.refreshToken, hydrated.refreshToken)
  }

  // MARK: - Ownership (SDK-1894)

  @Test
  func refreshStartingFromEmptyStorageDoesNotOverwriteASessionStoredMeanwhile() async throws {
    let hydrated = session("hydrated")
    let userB = session("B")

    let (requestSeen, release) = await heldTokenResponse {
      .stub(hydrated)
    }
    let (events, stopCollecting) = collectAuthEvents()
    defer { stopCollecting() }

    // Storage is empty when this refresh starts — the `setSession` hydration path.
    let refresh = Task { try await sut.refreshSession(hydrated.refreshToken) }
    let sawRequest = await waitUntil { requestSeen.value }
    #expect(sawRequest)

    // User B signs in while the refresh is in flight.
    await sut.update(userB)

    release()
    let result = await refresh.result

    expectNoDifference(
      Dependencies[clientID].sessionStorage.get()?.refreshToken, userB.refreshToken)
    #expect(!events.value.contains(.tokenRefreshed))
    expectNoDifference(result.error as? AuthError, .refreshDiscarded)
  }

  @Test
  func refreshStartingFromEmptyStorageDoesNotDeleteASessionStoredMeanwhileOnACleanupError()
    async throws
  {
    let userB = session("B")

    let (requestSeen, release) = await heldTokenResponse {
      .stub(
        #"{"code":"refresh_token_not_found","message":"Refresh Token Not Found"}"#,
        code: 400,
        headers: ["X-Supabase-Api-Version": "2024-01-01"]
      )
    }
    let (events, stopCollecting) = collectAuthEvents()
    defer { stopCollecting() }

    let refresh = Task { try await sut.refreshSession("externally-sourced-refresh") }
    let sawRequest = await waitUntil { requestSeen.value }
    #expect(sawRequest)

    await sut.update(userB)

    release()
    let result = await refresh.result

    expectNoDifference(
      Dependencies[clientID].sessionStorage.get()?.refreshToken, userB.refreshToken)
    #expect(!events.value.contains(.signedOut))
    expectNoDifference(result.error as? AuthError, .sessionMissing)
  }

  @Test
  func foreignRefreshTokenFailureDoesNotSignOutTheStoredSession() async throws {
    let userB = session("B")
    Dependencies[clientID].sessionStorage.store(userB)

    await http.when(
      { $0.url.path.contains("/token") },
      return: { _ in
        .stub(
          #"{"code":"refresh_token_not_found","message":"Refresh Token Not Found"}"#,
          code: 400,
          headers: ["X-Supabase-Api-Version": "2024-01-01"]
        )
      })
    let (events, stopCollecting) = collectAuthEvents()
    defer { stopCollecting() }

    // `refreshSession(refreshToken:)` is public and takes any token. A token that is not B's
    // cannot scope its failure to B just because B happens to be stored.
    let result = await Task { try await sut.refreshSession("foreign-refresh") }.result

    expectNoDifference(
      Dependencies[clientID].sessionStorage.get()?.refreshToken, userB.refreshToken)
    #expect(!events.value.contains(.signedOut))
    expectNoDifference(result.error as? AuthError, .sessionMissing)
  }

  @Test
  func foreignRefreshTokenSuccessReplacesTheStoredSession() async throws {
    // `setSession(accessToken:refreshToken:)` with an expired token while another user is stored
    // refreshes a token storage does not hold. The caller asked for that replacement; only a
    // session that changed under the refresh is grounds to discard it.
    let userB = session("B")
    let refreshedA = session("A2")
    Dependencies[clientID].sessionStorage.store(userB)

    await http.when(
      { $0.url.path.contains("/token") },
      return: { _ in .stub(refreshedA) }
    )

    let result = try await sut.refreshSession("A-refresh")

    expectNoDifference(result.refreshToken, refreshedA.refreshToken)
    expectNoDifference(
      Dependencies[clientID].sessionStorage.get()?.refreshToken, refreshedA.refreshToken)
  }
}

/// Polls `condition` until it returns `true` or `timeout` elapses.
///
/// Swift Testing has no direct equivalent of `XCTestExpectation` + `fulfillment(of:timeout:)` for
/// "wait for an async condition driven by a concurrently-running task".
@discardableResult
private func waitUntil(
  timeout: TimeInterval = 10.0,
  pollInterval: UInt64 = 10_000_000,
  condition: @escaping @Sendable () -> Bool
) async -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline {
    if condition() { return true }
    try? await Task.sleep(nanoseconds: pollInterval)
  }
  return condition()
}
