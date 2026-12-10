//
//  RetryRequestInterceptorTests.swift
//  Helpers
//
//  Created by Guilherme Souza on 23/04/26.
//

import ConcurrencyExtras
import Foundation
import HTTPTypes
import HTTPTypesFoundation
import Testing

@testable import Helpers

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite
struct RetryRequestInterceptorTests {

  let instant = RetryPolicy(baseDelay: .zero)

  func makeResponse(statusCode: Int, headers: HTTPFields = [:]) -> (
    HTTPTypes.HTTPResponse, HTTPBody?
  ) {
    (
      HTTPTypes.HTTPResponse(
        status: HTTPTypes.HTTPResponse.Status(code: statusCode), headerFields: headers), nil
    )
  }

  func makeInterceptor(
    _ policy: RetryPolicy? = nil, clock: any Clock<Duration> = ContinuousClock()
  ) -> RetryRequestInterceptor {
    RetryRequestInterceptor(policy: policy ?? instant, clock: clock)
  }

  func makeRequest(
    method: HTTPTypes.HTTPRequest.Method = .get, headers: HTTPFields = [:]
  ) -> HTTPTypes.HTTPRequest {
    HTTPTypes.HTTPRequest(
      method: method, url: URL(string: "https://example.com")!, headerFields: headers)
  }

  @Test
  func retriesEveryDefaultRetryableStatus() async throws {
    let interceptor = makeInterceptor(clock: RecordingClock())

    for code in RetryPolicy.default.retryableStatuses {
      let callCount = LockIsolated(0)
      let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        guard callCount.value < 2 else { return self.makeResponse(statusCode: 200) }
        return self.makeResponse(
          statusCode: code, headers: code == 429 ? [.retryAfter: "1"] : [:])
      }
      #expect(head.status.code == 200, "Should retry on \(code) and succeed")
      #expect(callCount.value == 2, "Should have called next twice for \(code)")
    }
  }

  @Test
  func rateLimitIsRetriedOnlyWithRetryAfter() async throws {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      return self.makeResponse(statusCode: 429)
    }

    #expect(head.status.code == 429)
    #expect(callCount.value == 1)
  }

  @Test
  func doesNotRetryNonRetryableStatuses() async throws {
    let interceptor = makeInterceptor()

    for code in [400, 401, 403, 404, 422] {
      let callCount = LockIsolated(0)
      let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        return self.makeResponse(statusCode: code)
      }
      #expect(head.status.code == code)
      #expect(callCount.value == 1, "Should not retry on \(code)")
    }
  }

  @Test
  func retriesTransportErrors() async throws {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      if callCount.value < 2 { throw URLError(.networkConnectionLost) }
      return self.makeResponse(statusCode: 200)
    }
    #expect(head.status.code == 200)
    #expect(callCount.value == 2)
  }

  @Test
  func connectionFailuresOnlyRetriesAnyMethodAfterAConnectionFailure() async throws {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    let (head, _) = try await RequestRetry.$connectionFailuresOnly.withValue(true) {
      try await interceptor.intercept(makeRequest(method: .post), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        if callCount.value < 2 { throw URLError(.cannotConnectToHost) }
        return self.makeResponse(statusCode: 200)
      }
    }
    #expect(head.status.code == 200)
    #expect(callCount.value == 2)
  }

  @Test(arguments: [URLError.Code.timedOut, .networkConnectionLost, .secureConnectionFailed])
  func connectionFailuresOnlyDoesNotRetryAFailureAfterTheSend(code: URLError.Code) async {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    await #expect(throws: URLError.self) {
      try await RequestRetry.$connectionFailuresOnly.withValue(true) {
        try await interceptor.intercept(self.makeRequest(), body: nil) { _, _ in
          callCount.withValue { $0 += 1 }
          throw URLError(code)
        }
      }
    }
    #expect(callCount.value == 1)
  }

  @Test
  func connectionFailuresOnlyDoesNotRetryAResponse() async throws {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    let (head, _) = try await RequestRetry.$connectionFailuresOnly.withValue(true) {
      try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        return self.makeResponse(statusCode: 503)
      }
    }
    #expect(head.status.code == 503)
    #expect(callCount.value == 1)
  }

  @Test
  func connectionFailureCodesAreRetryableTransportErrors() {
    #expect(
      RetryRequestInterceptor.connectionFailureURLErrorCodes.isSubset(
        of: RetryRequestInterceptor.retryableURLErrorCodes))
  }

  @Test
  func doesNotRetryErrorsThrownByUserCode() async {
    struct CustomTransportError: Error {}
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    await #expect(throws: CustomTransportError.self) {
      try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        throw CustomTransportError()
      }
    }
    #expect(callCount.value == 1, "Only URLError is a transport failure worth replaying")
  }

  @Test
  func doesNotRetryNonIdempotentMethod() async throws {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(method: .post), body: nil) {
      _, _ in
      callCount.withValue { $0 += 1 }
      return self.makeResponse(statusCode: 500)
    }
    #expect(head.status.code == 500)
    #expect(callCount.value == 1, "POST should not be retried")
  }

  @Test
  func doesNotRetryDeterministicURLErrors() async {
    let interceptor = makeInterceptor()

    for code in [URLError.Code.serverCertificateUntrusted, .badURL, .fileDoesNotExist] {
      let callCount = LockIsolated(0)
      await #expect(throws: URLError.self) {
        try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
          callCount.withValue { $0 += 1 }
          throw URLError(code)
        }
      }
      #expect(callCount.value == 1, "\(code) is not transient and should not be retried")
    }
  }

  @Test
  func respectsMaxAttempts() async throws {
    let interceptor = makeInterceptor(RetryPolicy(maxAttempts: 3, baseDelay: .zero))
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      return self.makeResponse(statusCode: 503)
    }
    #expect(head.status.code == 503)
    #expect(callCount.value == 3)
  }

  @Test
  func disabledPolicyMakesOneAttempt() async throws {
    let interceptor = makeInterceptor(.disabled)
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      return self.makeResponse(statusCode: 503)
    }
    #expect(head.status.code == 503)
    #expect(callCount.value == 1)
  }

  @Test
  func setsRetryCountHeaderOnRetriesOnly() async throws {
    let interceptor = makeInterceptor()
    let seen = LockIsolated<[String?]>([])

    _ = try await interceptor.intercept(makeRequest(), body: nil) { request, _ in
      seen.withValue { $0.append(request.headerFields[.xRetryCount]) }
      return self.makeResponse(statusCode: seen.value.count < 3 ? 503 : 200)
    }
    #expect(seen.value == [nil, "1", "2"])
  }

  @Test
  func doesNotRetryCancellation() async {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    await #expect(throws: CancellationError.self) {
      try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        throw CancellationError()
      }
    }
    #expect(callCount.value == 1)
  }

  @Test
  func doesNotRetryCancelledURLError() async {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    await #expect(throws: URLError.self) {
      try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        throw URLError(.cancelled)
      }
    }
    #expect(callCount.value == 1)
  }

  @Test
  func cancelledTaskSurfacesAsCancellationErrorNotURLError() async {
    let interceptor = makeInterceptor()

    let task = Task {
      try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        try? await Task.sleep(nanoseconds: 10_000_000_000)
        throw URLError(.cancelled)
      }
    }
    task.cancel()

    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test
  func cancellationDuringBackoffStopsRetrying() async {
    let interceptor = makeInterceptor(RetryPolicy(baseDelay: .seconds(1)), clock: CancellingClock())
    let callCount = LockIsolated(0)

    await #expect(throws: CancellationError.self) {
      try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
        callCount.withValue { $0 += 1 }
        return self.makeResponse(statusCode: 503)
      }
    }
    #expect(callCount.value == 1)
  }

  @Test
  func singleIterationBodyIsNotRetried() async throws {
    let interceptor = makeInterceptor()
    let attempts = LockIsolated(0)
    let body = HTTPBody(
      AsyncThrowingStream<ArraySlice<UInt8>, any Error> { $0.finish() },
      length: .unknown, iterationBehavior: .single)

    let (head, _) = try await interceptor.intercept(makeRequest(), body: body) { _, _ in
      attempts.withValue { $0 += 1 }
      return (HTTPTypes.HTTPResponse(status: .serviceUnavailable), nil)
    }

    #expect(head.status == .serviceUnavailable)
    #expect(attempts.value == 1)
  }

  @Test
  func multipleIterationBodyIsRetried() async throws {
    let interceptor = makeInterceptor()
    let attempts = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(
      makeRequest(), body: HTTPBody(Data("{}".utf8))
    ) { _, _ in
      attempts.withValue { $0 += 1 }
      return self.makeResponse(statusCode: attempts.value < 2 ? 503 : 200)
    }

    #expect(head.status.code == 200)
    #expect(attempts.value == 2)
  }

  @Test
  func discardedResponseBodyIsDrainedBeforeRetrying() async throws {
    let interceptor = makeInterceptor()
    let iterated = LockIsolated(false)
    let terminated = LockIsolated(false)
    let attempts = LockIsolated(0)

    let body = HTTPBody(storage: .stream, length: .unknown, iterationBehavior: .single) {
      iterated.setValue(true)
      return AsyncThrowingStream { continuation in
        continuation.onTermination = { _ in terminated.setValue(true) }
        for _ in 0..<3 {
          continuation.yield(ArraySlice(repeating: 0, count: 512 * 1024))
        }
        continuation.finish()
      }
    }

    let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      attempts.withValue { $0 += 1 }
      if attempts.value < 2 {
        return (HTTPTypes.HTTPResponse(status: .serviceUnavailable), body)
      }
      return self.makeResponse(statusCode: 200)
    }

    #expect(head.status.code == 200)
    #expect(attempts.value == 2)
    #expect(iterated.value, "The discarded response body should be iterated")
    #expect(terminated.value, "The discarded response body's stream should terminate")
  }

  @Test
  func waitsJitteredBackoffBetweenAttempts() async throws {
    let clock = RecordingClock()
    let interceptor = makeInterceptor(
      RetryPolicy(maxAttempts: 11, baseDelay: .seconds(1), maxDelay: .seconds(1_000)),
      clock: clock)

    _ = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      self.makeResponse(statusCode: 503)
    }

    let durations = clock.durations.value
    #expect(durations.count == 10)
    for (index, duration) in durations.enumerated() {
      let cap = Duration.seconds(1 << index)
      #expect((Duration.zero...cap).contains(duration), "retry \(index + 1)")
    }
    // The window doubles on every retry. If every wait stayed inside the first retry's
    // window, the interceptor would be passing the wrong retry number.
    #expect(durations.contains { $0 > .seconds(1) })
  }

  @Test
  func honoursRetryAfterHeader() async throws {
    let clock = RecordingClock()
    let interceptor = makeInterceptor(
      RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(20)), clock: clock)
    let callCount = LockIsolated(0)

    _ = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      if callCount.value < 2 {
        return self.makeResponse(statusCode: 429, headers: [.retryAfter: "7"])
      }
      return self.makeResponse(statusCode: 200)
    }

    #expect(clock.durations.value == [.seconds(7)])
  }

  @Test(arguments: [503, 429])
  func retryAfterOverMaxDelayReturnsTheResponseWithoutRetrying(code: Int) async throws {
    let clock = RecordingClock()
    let interceptor = makeInterceptor(
      RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(20)), clock: clock)
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      return self.makeResponse(statusCode: code, headers: [.retryAfter: "21"])
    }

    #expect(head.status.code == code)
    #expect(callCount.value == 1)
    #expect(clock.durations.value.isEmpty)
  }

  @Test
  func drainingTheDiscardedBodyCountsTowardTheRetryAfterWait() async throws {
    let clock = AdvancingClock()
    let interceptor = makeInterceptor(
      RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(20)), clock: clock)
    let attempts = LockIsolated(0)

    let slowBody = HTTPBody(storage: .stream, length: .unknown, iterationBehavior: .single) {
      clock.advance(by: .seconds(10))
      return AsyncThrowingStream { continuation in
        continuation.yield(ArraySlice("error".utf8))
        continuation.finish()
      }
    }

    _ = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      attempts.withValue { $0 += 1 }
      if attempts.value < 2 {
        return (
          HTTPTypes.HTTPResponse(status: .serviceUnavailable, headerFields: [.retryAfter: "15"]),
          slowBody
        )
      }
      return self.makeResponse(statusCode: 200)
    }

    #expect(attempts.value == 2)
    #expect(clock.waits.value == [.seconds(5)])
  }

  @Test
  func retryAfterEqualToMaxDelayIsHonoured() async throws {
    let clock = RecordingClock()
    let interceptor = makeInterceptor(
      RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(20)), clock: clock)
    let callCount = LockIsolated(0)

    _ = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      if callCount.value < 2 {
        return self.makeResponse(statusCode: 503, headers: [.retryAfter: "20"])
      }
      return self.makeResponse(statusCode: 200)
    }

    #expect(clock.durations.value == [.seconds(20)])
  }

  @Test
  func retryAfterZeroWaitsTheJitteredBackoff() async throws {
    let clock = RecordingClock()
    let interceptor = makeInterceptor(
      RetryPolicy(maxAttempts: 11, baseDelay: .seconds(1), maxDelay: .seconds(1)), clock: clock)

    _ = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      self.makeResponse(statusCode: 503, headers: [.retryAfter: "0"])
    }

    let durations = clock.durations.value
    #expect(durations.count == 10)
    #expect(durations.allSatisfy { (Duration.zero...(.seconds(1))).contains($0) })
    #expect(durations.contains { $0 > .zero }, "A zero Retry-After must not mean a zero wait")
  }

  @Test
  func rateLimitWithAnUnusableRetryAfterIsNotRetried() async throws {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(), body: nil) { _, _ in
      callCount.withValue { $0 += 1 }
      return self.makeResponse(statusCode: 429, headers: [.retryAfter: "0"])
    }

    #expect(head.status.code == 429)
    #expect(callCount.value == 1)
  }

  @Test
  func optionsIsNotRetriedByDefault() async throws {
    let interceptor = makeInterceptor()
    let callCount = LockIsolated(0)

    let (head, _) = try await interceptor.intercept(makeRequest(method: .options), body: nil) {
      _, _ in
      callCount.withValue { $0 += 1 }
      return self.makeResponse(statusCode: 503)
    }

    #expect(head.status.code == 503)
    #expect(callCount.value == 1)
  }
}

struct RecordingClock: Clock {
  let anchor: ContinuousClock.Instant
  let durations: LockIsolated<[Duration]>

  init() {
    anchor = ContinuousClock().now
    durations = LockIsolated([])
  }

  var now: ContinuousClock.Instant { anchor }
  var minimumResolution: Duration { .zero }

  func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
    durations.withValue { $0.append(anchor.duration(to: deadline)) }
  }
}

/// A clock whose time moves only when a test calls ``advance(by:)``. `sleep` records how much
/// of the wait was left, and returns at once.
struct AdvancingClock: Clock {
  let anchor = ContinuousClock().now
  let offset = LockIsolated(Duration.zero)
  let waits = LockIsolated<[Duration]>([])

  var now: ContinuousClock.Instant { anchor.advanced(by: offset.value) }
  var minimumResolution: Duration { .zero }

  func advance(by duration: Duration) {
    offset.withValue { $0 += duration }
  }

  func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
    waits.withValue { $0.append(now.duration(to: deadline)) }
  }
}

struct CancellingClock: Clock {
  var now: ContinuousClock.Instant { ContinuousClock().now }
  var minimumResolution: Duration { .zero }

  func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
    throw CancellationError()
  }
}
