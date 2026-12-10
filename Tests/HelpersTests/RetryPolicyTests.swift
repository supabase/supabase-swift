//
//  RetryPolicyTests.swift
//  Helpers
//
//  Created by Guilherme Souza on 14/09/26.
//

import Foundation
import HTTPTypes
import Testing

@testable import Helpers

@Suite
struct RetryPolicyTests {
  let now = Date(timeIntervalSince1970: 1_445_412_480)

  @Test
  func defaultsMatchTheAgreedShape() {
    let policy = RetryPolicy.default
    #expect(policy.maxAttempts == 3)
    #expect(policy.baseDelay == .milliseconds(500))
    #expect(policy.maxDelay == .seconds(20))
    #expect(
      policy.retryableStatuses == [408, 429, 500, 502, 503, 504, 520, 521, 522, 523, 524, 530])
    #expect(policy.retryableMethods == [.get, .head])
  }

  func response(
    _ status: HTTPTypes.HTTPResponse.Status, retryAfter: String? = nil
  ) -> HTTPTypes.HTTPResponse {
    var fields = HTTPFields()
    fields[.retryAfter] = retryAfter
    return HTTPTypes.HTTPResponse(status: status, headerFields: fields)
  }

  static let unusableRetryAfters: [String?] = [
    nil, "0", "soon", "-5", "Wed, 21 Oct 2015 07:27:00 GMT",
  ]

  @Test(arguments: unusableRetryAfters)
  func rateLimitWithoutAUsableRetryAfterIsNotRetried(retryAfter: String?) {
    #expect(
      RetryPolicy.default.delay(
        retry: 1, after: response(.tooManyRequests, retryAfter: retryAfter), now: now)
        == nil)
  }

  @Test
  func rateLimitWithAUsableRetryAfterWaitsThatLong() {
    #expect(
      RetryPolicy.default.delay(
        retry: 1, after: response(.tooManyRequests, retryAfter: "5"), now: now)
        == .seconds(5))
  }

  @Test(arguments: [nil, "5"])
  func nonRetryableStatusHasNoDelay(retryAfter: String?) {
    #expect(
      RetryPolicy.default.delay(
        retry: 1, after: response(.notFound, retryAfter: retryAfter), now: now)
        == nil)
  }

  @Test(arguments: unusableRetryAfters)
  func unusableRetryAfterFallsBackToBackoff(retryAfter: String?) {
    let policy = RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(20))
    #expect(
      policy.delay(
        retry: 1, after: response(.serviceUnavailable, retryAfter: retryAfter), now: now,
        random: { $0.upperBound }) == .seconds(1))
  }

  @Test
  func disabledMakesExactlyOneAttempt() {
    #expect(RetryPolicy.disabled.maxAttempts == 1)
  }

  @Test
  func backoffUsesFullJitterWithBaseAndMaxDelay() {
    let policy = RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(60))
    #expect(policy.backoffDelay(retry: 3, random: { $0.lowerBound }) == .zero)
    #expect(policy.backoffDelay(retry: 3, random: { $0.upperBound }) == .seconds(4))
    #expect(policy.backoffDelay(retry: 7, random: { $0.upperBound }) == .seconds(60))
  }

  @Test
  func backoffNeverExceedsMaxDelayEvenForHugeAttemptNumbers() {
    let policy = RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(5))
    for _ in 0..<50 {
      #expect(policy.backoffDelay(retry: 10) <= .seconds(5))
      #expect(policy.backoffDelay(retry: 500) <= .seconds(5))
    }
  }

  @Test
  func backoffDoesNotOverflowForAHugeBaseDelay() {
    let policy = RetryPolicy(baseDelay: .seconds(Int.max), maxDelay: .seconds(5))
    #expect(policy.backoffDelay(retry: 40) <= .seconds(5))
  }

  @Test
  func zeroBaseDelayYieldsZeroBackoff() {
    let policy = RetryPolicy(baseDelay: .zero)
    #expect(policy.backoffDelay(retry: 3) == .zero)
  }

  @Test
  func retryAfterDeltaSeconds() {
    #expect(RetryPolicy.retryAfterDelay("3", now: now) == .seconds(3))
  }

  @Test
  func retryAfterZeroIsNotUsable() {
    #expect(RetryPolicy.retryAfterDelay("0", now: now) == nil)
  }

  @Test
  func retryAfterHTTPDate() {
    #expect(
      RetryPolicy.retryAfterDelay("Wed, 21 Oct 2015 07:28:10 GMT", now: now) == .seconds(10))
  }

  @Test
  func retryAfterHTTPDateNotInTheFutureIsNotUsable() {
    #expect(RetryPolicy.retryAfterDelay("Wed, 21 Oct 2015 07:27:00 GMT", now: now) == nil)
    #expect(RetryPolicy.retryAfterDelay("Wed, 21 Oct 2015 07:28:00 GMT", now: now) == nil)
  }

  @Test
  func retryAfterGarbageIsIgnored() {
    #expect(RetryPolicy.retryAfterDelay("soon", now: now) == nil)
    #expect(RetryPolicy.retryAfterDelay("-5", now: now) == nil)
    #expect(RetryPolicy.retryAfterDelay("+5", now: now) == nil)
  }

  @Test
  func retryAfterTooLargeForIntIsOverAnyMaxDelay() {
    let huge = "99999999999999999999"
    #expect(RetryPolicy.retryAfterDelay(huge, now: now) == .seconds(Int.max))
    #expect(
      RetryPolicy.default.delay(
        retry: 1, after: response(.serviceUnavailable, retryAfter: huge), now: now)
        == nil)
  }

  @Test
  func retryAfterIsHonouredUpToMaxDelay() {
    let policy = RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(20))
    #expect(
      policy.delay(retry: 1, after: response(.serviceUnavailable, retryAfter: "7"), now: now)
        == .seconds(7))
    #expect(
      policy.delay(retry: 1, after: response(.serviceUnavailable, retryAfter: "20"), now: now)
        == .seconds(20))
  }

  @Test(arguments: ["21", "3600", "Wed, 21 Oct 2015 07:28:21 GMT"])
  func retryAfterOverMaxDelayEndsTheRetries(retryAfter: String) {
    let policy = RetryPolicy(baseDelay: .seconds(1), maxDelay: .seconds(20))
    #expect(
      policy.delay(retry: 1, after: response(.serviceUnavailable, retryAfter: retryAfter), now: now)
        == nil)
    #expect(
      policy.delay(retry: 1, after: response(.tooManyRequests, retryAfter: retryAfter), now: now)
        == nil)
  }
}
