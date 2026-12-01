import Clocks
import Foundation
import TestHelpers
import Testing

@Suite(.timeLimit(.minutes(1)))
struct SignalingTestClockTests {
  @Test
  func advanceFiresASleepThatRegistersDuringTheGrace() async throws {
    let clock = SignalingTestClock()
    let start = clock.now
    // A grace far longer than the test needs, so the sleep can only fire through the grace wait.
    // The test cancels `advance` once the sleep fires, which ends the trailing grace wait.
    let advancing = Task { await clock.advance(by: .seconds(10), grace: .seconds(30)) }
    defer { advancing.cancel() }
    try #require(await waitUntil { clock.isWaitingForSleep })

    // An absolute deadline: if the sleeper registers after `advance` returns, the deadline is
    // already past, so the sleep returns at once and the expectation fails instead of hanging.
    let sleeper = Task {
      try await clock.sleep(until: start.advanced(by: .seconds(5)))
      return clock.now
    }
    defer { sleeper.cancel() }

    #expect(try await sleeper.value == start.advanced(by: .seconds(5)))
    // `advance` parks in a second grace wait only if the grace wait fired the sleep. Had the
    // final step fired it, `advance` would have returned and never park again.
    try #require(await waitUntil { clock.isWaitingForSleep })
    advancing.cancel()
    await advancing.value
    #expect(clock.now == start.advanced(by: .seconds(10)))
  }

  @Test
  func advanceFiresChainedSleepsInOneCall() async throws {
    let clock = SignalingTestClock()
    let start = clock.now
    // Absolute deadlines, so a late sleep fails the expectation instead of waiting forever.
    let sleeper = Task {
      try await clock.sleep(until: start.advanced(by: .seconds(1)))
      try await clock.sleep(until: start.advanced(by: .seconds(3)))
      return clock.now
    }
    defer { sleeper.cancel() }

    await clock.advance(by: .seconds(5), grace: .seconds(1))

    #expect(try await sleeper.value == start.advanced(by: .seconds(3)))
  }

  @Test
  func advanceWithNoSleepWaitsTheGraceThenMovesNow() async {
    let clock = SignalingTestClock()
    let start = clock.now
    let began = ContinuousClock.now

    await clock.advance(by: .seconds(3), grace: .milliseconds(200))

    #expect(clock.now == start.advanced(by: .seconds(3)))
    #expect(began.duration(to: .now) >= .milliseconds(200))
  }

  @Test
  func aSleepBeyondTheTargetStaysPending() async throws {
    let clock = SignalingTestClock()
    let sleeper = Task { try await clock.sleep(for: .seconds(10)) }
    _ = await waitUntil { clock.pendingSleepCount == 1 }

    await clock.advance(by: .seconds(5), grace: .milliseconds(100))

    #expect(clock.pendingSleepCount == 1)
    sleeper.cancel()
  }
}
