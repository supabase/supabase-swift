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
    // An absolute deadline: if the sleeper registers after `advance` returns, the deadline is
    // already past, so the sleep returns at once and the expectation fails instead of hanging.
    let sleeper = Task {
      try await Task.sleep(for: .milliseconds(100))
      try await clock.sleep(until: start.advanced(by: .seconds(5)))
      return clock.now
    }
    defer { sleeper.cancel() }
    // The sleep must not be pending yet, or the test would not exercise the grace wait.
    try #require(clock.pendingSleepCount == 0)

    await clock.advance(by: .seconds(10), grace: .seconds(1))

    #expect(try await sleeper.value == start.advanced(by: .seconds(5)))
    #expect(clock.now == start.advanced(by: .seconds(10)))
  }

  @Test
  func advanceFiresChainedSleepsInOneCall() async throws {
    let clock = SignalingTestClock()
    let start = clock.now
    let sleeper = Task {
      try await clock.sleep(for: .seconds(1))
      try await clock.sleep(for: .seconds(2))
      return clock.now
    }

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
