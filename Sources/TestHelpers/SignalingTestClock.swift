//
//  SignalingTestClock.swift
//  TestHelpers
//

package import Clocks
import Foundation

/// A `TestClock` whose `advance` waits for the sleep it is meant to fire.
///
/// swift-clocks' `TestClock.advance` fires the sleeps already registered and then moves `now`
/// on. A subject that schedules its sleep a few actor hops after the event a test observed (a
/// retry sleep after a failed connect, a backoff after a dropped socket) can register it after
/// `advance` has returned; the deadline is then in the past and never fires, and the test hangs.
///
/// This clock records every pending deadline itself. Before each step, `advance` waits up to
/// `grace` of real time for a sleep that the step would fire, then fires due sleeps in deadline
/// order and repeats, so chained sleeps (timeout, then retry) are honoured in one call. When no
/// sleep becomes due within the grace, it moves `now` to the target like `TestClock` does.
package final class SignalingTestClock: Clock, @unchecked Sendable {
  package typealias Instant = TestClock<Duration>.Instant

  private let inner = TestClock<Duration>()
  private let lock = NSLock()
  private var pending: [UUID: Instant] = [:]
  private var registrations = 0
  private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
  private var timedOut: Set<UUID> = []

  package init() {}

  package var now: Instant { inner.now }
  package var minimumResolution: Duration { inner.minimumResolution }

  package var pendingSleepCount: Int { lock.withLock { pending.count } }

  package func sleep(until deadline: Instant, tolerance: Duration? = nil) async throws {
    let id = UUID()
    let woken = lock.withLock {
      pending[id] = deadline
      registrations += 1
      defer { waiters.removeAll() }
      return Array(waiters.values)
    }
    woken.forEach { $0.resume() }
    defer { lock.withLock { pending[id] = nil } }
    try await inner.sleep(until: deadline, tolerance: tolerance)
  }

  /// Advances `now` by `duration`, firing every sleep that becomes due on the way.
  ///
  /// - Parameter grace: Real time to wait, before each step, for the subject to schedule a
  ///   sleep that the step would fire. The wait suspends until `sleep` registers, so the last
  ///   step costs the full grace of idle real time but no CPU.
  package func advance(by duration: Duration, grace: Duration = .seconds(1)) async {
    let target = now.advanced(by: duration)
    while let next = await nextDeadline(upTo: target, grace: grace) {
      lock.withLock { pending = pending.filter { $0.value > next } }
      await inner.advance(to: next)
    }
    await inner.advance(to: target)
  }

  private func nextDeadline(upTo target: Instant, grace: Duration) async -> Instant? {
    let giveUp = ContinuousClock.now.advanced(by: grace)
    while true {
      let (next, seen) = lock.withLock {
        (pending.values.filter { $0 <= target }.min(), registrations)
      }
      if let next { return next }
      let remaining = ContinuousClock.now.duration(to: giveUp)
      guard remaining > .zero else { return nil }
      await waitForRegistration(after: seen, timeout: remaining)
    }
  }

  /// Suspends until a sleep registers after the `seen`-th one, or until `timeout` of real time
  /// passes. It suspends rather than polls, so a waiting test leaves the cooperative pool to the
  /// subject that has to register the sleep.
  private func waitForRegistration(after seen: Int, timeout: Duration) async {
    let id = UUID()
    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        await withCheckedContinuation { continuation in
          let isDone = self.lock.withLock {
            guard self.registrations == seen, !self.timedOut.contains(id) else { return true }
            self.waiters[id] = continuation
            return false
          }
          if isDone { continuation.resume() }
        }
      }
      group.addTask {
        try? await Task.sleep(for: timeout)
        let continuation = self.lock.withLock {
          self.timedOut.insert(id)
          return self.waiters.removeValue(forKey: id)
        }
        continuation?.resume()
      }
      await group.next()
      group.cancelAll()
    }
    lock.withLock { _ = timedOut.remove(id) }
  }
}
