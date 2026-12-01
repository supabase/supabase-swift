//
//  WaitUntilTests.swift
//  HelpersTests
//

import ConcurrencyExtras
import Foundation
import TestHelpers
import Testing

@Suite(.timeLimit(.minutes(1)))
struct WaitUntilTests {
  @Test
  func returnsTrueOnceTheConditionHolds() async {
    let ready = LockIsolated(false)
    Task {
      try? await Task.sleep(nanoseconds: 20_000_000)
      ready.setValue(true)
    }

    #expect(await waitUntil { ready.value })
  }

  @Test
  func returnsFalseWhenTheTimeoutElapses() async {
    #expect(await waitUntil(timeout: 0.05) { false } == false)
  }

  @Test
  func aCancelledWaitReturnsPromptlyWithTheConditionValue() async {
    let started = ContinuousClock.now
    let waiting = Task { await waitUntil(timeout: 30) { false } }
    waiting.cancel()

    #expect(await waiting.value == false)
    #expect(ContinuousClock.now - started < .seconds(5), "The wait polled until its timeout.")
  }

  @Test
  func aCancelledAsyncWaitReturnsPromptlyWithTheConditionValue() async {
    let started = ContinuousClock.now
    let waiting = Task { await waitUntil(timeout: 30) { () async -> Bool in false } }
    waiting.cancel()

    #expect(await waiting.value == false)
    #expect(ContinuousClock.now - started < .seconds(5), "The wait polled until its timeout.")
  }

  @Test
  func aCancelledWaitReturnsTheConditionValueAfterTheCancel() async {
    let waiting = Task { await waitUntil(timeout: 30) { Task.isCancelled } }
    waiting.cancel()

    #expect(await waiting.value)
  }
}
