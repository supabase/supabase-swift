//
//  WaitUntil.swift
//  TestHelpers
//
//  Created by Guilherme Souza on 16/09/26.
//

package import Foundation

/// Polls `condition` until it returns `true` or `timeout` elapses.
/// A cancelled task stops polling and gets the condition's current value.
///
/// Swift Testing has no direct equivalent of `XCTestExpectation` +
/// `fulfillment(of:timeout:)` for "wait for an async condition driven by a
/// concurrently-running task". A background task flips a `LockIsolated`
/// flag/counter instead, and the test awaits this helper to observe it.
@discardableResult
package func waitUntil(
  timeout: TimeInterval = 10.0,
  pollInterval: UInt64 = 10_000_000,
  condition: @escaping @Sendable () -> Bool
) async -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline {
    if condition() { return true }
    if Task.isCancelled { break }
    try? await Task.sleep(nanoseconds: pollInterval)
  }
  return condition()
}

/// The async form: for conditions that read actor state.
@discardableResult
package func waitUntil(
  timeout: TimeInterval = 10.0,
  pollInterval: UInt64 = 10_000_000,
  condition: @escaping @Sendable () async -> Bool
) async -> Bool {
  let deadline = Date().addingTimeInterval(timeout)
  while Date() < deadline {
    if await condition() { return true }
    if Task.isCancelled { break }
    try? await Task.sleep(nanoseconds: pollInterval)
  }
  return await condition()
}
