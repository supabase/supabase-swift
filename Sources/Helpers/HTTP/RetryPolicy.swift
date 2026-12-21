//
//  RetryPolicy.swift
//  Helpers
//
//  Created by Guilherme Souza on 14/09/26.
//

package import Foundation
package import HTTPTypes

/// How a client retries a request that failed transiently.
///
/// One policy drives every HTTP module that retries (Auth, PostgREST, Storage). Realtime's
/// reconnect uses ``BackoffPolicy`` directly, with its own delays. A request is retried when its method is in ``retryableMethods`` and
/// the attempt either failed with a transient `URLError` or returned a response for which
/// ``delay(retry:after:now:random:)`` gives a wait. The wait between attempts is capped exponential
/// backoff with full jitter — `random(0...cap)` where `cap = min(maxDelay, baseDelay · 2^(n-1))`
/// for the n-th retry — unless the response carried a usable `Retry-After`, which is honoured
/// up to ``maxDelay``. A usable `Retry-After` over ``maxDelay`` ends the retries.
///
/// `package` on purpose: which requests are safe to replay is the SDK's decision, so callers
/// only switch retries on or off (`retryEnabled`, `database.retryEnabled`, `storage.retryEnabled`).
package struct RetryPolicy: Sendable, Hashable {
  /// Total attempts, including the first. `1` disables retries.
  package var maxAttempts: Int

  /// The cap for the first retry's wait; doubles on every further retry.
  package var baseDelay: Duration

  /// The longest wait between two attempts, jittered or `Retry-After`.
  package var maxDelay: Duration

  /// Response statuses worth retrying. Includes Cloudflare's 520–524 and 530, which front
  /// every Supabase project and report transient edge failures.
  package var retryableStatuses: Set<Int>

  /// Methods safe to replay. Add a method here only when every request that uses it is
  /// idempotent on the server.
  package var retryableMethods: Set<HTTPTypes.HTTPRequest.Method>

  /// Creates a policy. Every parameter defaults to the ``default`` policy's value.
  package init(
    maxAttempts: Int = 3,
    baseDelay: Duration = .milliseconds(500),
    maxDelay: Duration = .seconds(20),
    retryableStatuses: Set<Int> = [408, 429, 500, 502, 503, 504, 520, 521, 522, 523, 524, 530],
    retryableMethods: Set<HTTPTypes.HTTPRequest.Method> = [.get, .head]
  ) {
    self.maxAttempts = maxAttempts
    self.baseDelay = baseDelay
    self.maxDelay = maxDelay
    self.retryableStatuses = retryableStatuses
    self.retryableMethods = retryableMethods
  }

  /// Three attempts, 500 ms base, 20 s cap, GET and HEAD only.
  package static let `default` = RetryPolicy()

  /// A single attempt: the first failure is the final answer.
  package static let disabled = RetryPolicy(maxAttempts: 1)
}

extension RetryPolicy {
  /// Full-jitter backoff for the `retry`-th retry (1-based): a random duration in `0...cap`,
  /// where `cap = min(maxDelay, baseDelay · 2^(retry-1))`. Full jitter spreads the clients that
  /// lost the same connection over the whole window, so they do not retry in step. `random`
  /// draws the jitter factor from `0...1`; tests pin it.
  package func backoffDelay(
    retry: Int,
    random: (ClosedRange<Double>) -> Double = { Double.random(in: $0) }
  ) -> Duration {
    BackoffPolicy.fullJitter(base: baseDelay, cap: maxDelay)
      .delay(forAttempt: retry, random: random)
  }

  /// The wait before the `retry`-th retry after `response`, or `nil` when `response` is the
  /// request's outcome.
  ///
  /// `nil` when the status is not in ``retryableStatuses``, when a usable `Retry-After` is over
  /// ``maxDelay``, or when a 429 has no usable `Retry-After`. A shorter wait than the server asked
  /// for would spend an attempt on a request it said would fail. Without a time, a 429 gives no
  /// safe moment to come back, and a rate limiter that counts every attempt would only spend more
  /// quota on a replay. Otherwise the usable `Retry-After`, or ``backoffDelay(retry:random:)``.
  package func delay(
    retry: Int,
    after response: HTTPTypes.HTTPResponse,
    now: Date = Date(),
    random: (ClosedRange<Double>) -> Double = { Double.random(in: $0) }
  ) -> Duration? {
    guard retryableStatuses.contains(response.status.code) else { return nil }
    let retryAfter = response.headerFields[.retryAfter].flatMap {
      Self.retryAfterDelay($0, now: now)
    }
    if let retryAfter {
      return retryAfter <= maxDelay ? retryAfter : nil
    }
    return response.status == .tooManyRequests ? nil : backoffDelay(retry: retry, random: random)
  }

  /// Parses a `Retry-After` value (RFC 9110 §10.2.3): positive delta-seconds or an IMF-fixdate in
  /// the future. Anything else is `nil`, which ``delay(retry:after:now:random:)`` treats as no
  /// usable value — `0` and a date that has already passed carry no timing information, and a zero
  /// wait would make every client that saw it replay at the same instant. Delta-seconds too large
  /// for `Int` is still a delay, longer than any ``maxDelay``.
  package static func retryAfterDelay(_ value: String, now: Date) -> Duration? {
    let value = value.trimmingCharacters(in: .whitespaces)
    if !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }) {
      guard let seconds = Int(value) else { return .seconds(Int.max) }
      return seconds > 0 ? .seconds(seconds) : nil
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    guard let date = formatter.date(from: value), date > now else { return nil }
    return .seconds(date.timeIntervalSince(now))
  }
}
