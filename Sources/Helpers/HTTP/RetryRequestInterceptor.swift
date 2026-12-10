//
//  RetryRequestInterceptor.swift
//
//
//  Created by Guilherme Souza on 23/04/24.
//

import Foundation
package import HTTPTypes

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The one ``ClientMiddleware`` that retries failed requests, for every HTTP module.
///
/// Driven by a ``RetryPolicy``: which methods and statuses are retryable, how many attempts, and
/// how long to wait (full-jitter backoff or `Retry-After`). Sends `X-Retry-Count: n` on the
/// n-th retry so a server can tell a replay from a first attempt.
///
/// Runs outermost — ahead of the caller's middlewares and the SDK's own — so every attempt
/// re-runs the whole chain and, in particular, resolves a fresh access token.
///
/// A request whose body is ``HTTPBody/IterationBehavior/single`` is never retried — the bytes
/// are gone after the first send. Only a `URLError` in ``retryableURLErrorCodes`` counts as a
/// transport failure; a deterministic one (bad URL, untrusted certificate) and any error thrown
/// by user code propagate untouched. A cancelled task ends the loop at once and surfaces as
/// `CancellationError`.
package struct RetryRequestInterceptor: ClientMiddleware {
  /// The `URLError` codes that mean "try again", as opposed to a deterministic failure.
  static let retryableURLErrorCodes: Set<URLError.Code> = [
    .backgroundSessionInUseByAnotherProcess, .backgroundSessionWasDisconnected,
    .badServerResponse, .callIsActive, .cannotConnectToHost, .cannotFindHost,
    .cannotLoadFromNetwork, .dataNotAllowed, .dnsLookupFailed,
    .downloadDecodingFailedMidStream, .downloadDecodingFailedToComplete,
    .internationalRoamingOff, .networkConnectionLost, .notConnectedToInternet,
    .secureConnectionFailed, .serverCertificateHasBadDate,
    .serverCertificateNotYetValid, .timedOut,
  ]

  /// The `URLError` codes that mean the request never reached the server: no route, no DNS
  /// answer, or no TCP connection. `.timedOut`, `.networkConnectionLost`, and
  /// `.secureConnectionFailed` are left out, since each can arrive after the bytes were sent.
  static let connectionFailureURLErrorCodes: Set<URLError.Code> = [
    .callIsActive, .cannotConnectToHost, .cannotFindHost, .dataNotAllowed, .dnsLookupFailed,
    .internationalRoamingOff, .notConnectedToInternet,
  ]

  package let policy: RetryPolicy
  package let clock: any Clock<Duration>

  package init(policy: RetryPolicy, clock: any Clock<Duration> = ContinuousClock()) {
    self.policy = policy
    self.clock = clock
  }

  package func intercept(
    _ request: HTTPTypes.HTTPRequest,
    body: HTTPBody?,
    next:
      @Sendable (HTTPTypes.HTTPRequest, HTTPBody?) async throws -> (
        HTTPTypes.HTTPResponse, HTTPBody?
      )
  ) async throws -> (HTTPTypes.HTTPResponse, HTTPBody?) {
    guard body?.iterationBehavior != .single else {
      return try await next(request, body)
    }

    var attempt = 1
    // A mutated `while true` is no longer provably infinite: "missing return".
    // swift-mutation-testing:disable-next-line — every mutant here fails to compile
    while true {
      var current = request
      if attempt > 1 {
        current.headerFields[.xRetryCount] = "\(attempt - 1)"
      }

      let result: Result<(HTTPTypes.HTTPResponse, HTTPBody?), any Error>
      do {
        result = .success(try await next(current, body))
      } catch {
        result = .failure(error)
      }

      guard attempt < policy.maxAttempts,
        let delay = retryDelay(request, result: result, retry: attempt)
      else {
        // A task cancelled while the attempt ran gets no result, whatever the attempt returned.
        try Task.checkCancellation()
        return try result.get()
      }

      try await clock.sleep(
        for: delay,
        drainingFirst: {
          if let responseBody = result.value?.1 {
            _ = try? await Data(
              collecting: responseBody, truncatingAt: HTTPClient.maxErrorBodyBytes)
          }
        })
      attempt += 1
    }
  }

  /// The wait before the `retry`-th retry, or `nil` when `result` is the request's outcome.
  private func retryDelay(
    _ request: HTTPTypes.HTTPRequest,
    result: Result<(HTTPTypes.HTTPResponse, HTTPBody?), any Error>,
    retry: Int
  ) -> Duration? {
    if RequestRetry.connectionFailuresOnly {
      guard case .failure(let error as URLError) = result,
        Self.connectionFailureURLErrorCodes.contains(error.code)
      else { return nil }
      return policy.backoffDelay(retry: retry)
    }

    guard policy.retryableMethods.contains(request.method) else { return nil }

    switch result {
    case .success(let (head, _)):
      return policy.delay(retry: retry, after: head)
    case .failure(let error as URLError):
      guard Self.retryableURLErrorCodes.contains(error.code) else { return nil }
      return policy.backoffDelay(retry: retry)
    case .failure:
      return nil
    }
  }
}

/// Narrows ``RetryRequestInterceptor`` for the requests sent inside it.
///
/// When `connectionFailuresOnly` is set, a request of any method is retried only after a failure
/// in ``RetryRequestInterceptor/connectionFailureURLErrorCodes``, and never after a response.
/// Replaying a non-idempotent request is safe only when the server never saw the first one.
package enum RequestRetry {
  @TaskLocal package static var connectionFailuresOnly = false
}

extension Clock where Duration == Swift.Duration {
  /// Waits `delay` counted from now, running `drain` inside the wait. A slow drain of a discarded
  /// response body then does not push the retry past the time a `Retry-After` named.
  fileprivate func sleep(for delay: Duration, drainingFirst drain: () async -> Void) async throws {
    let deadline = now.advanced(by: delay)
    await drain()
    try await sleep(until: deadline, tolerance: nil)
  }
}
