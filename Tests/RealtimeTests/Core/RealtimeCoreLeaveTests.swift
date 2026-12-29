//
//  RealtimeCoreLeaveTests.swift
//  RealtimeTests
//

import Foundation
import Helpers
import TestHelpers
import Testing

@testable import Realtime

/// How a channel of ``RealtimeCore`` ends or loses its join: `unsubscribe`, the server's
/// `phx_close` and `phx_error`, a socket that goes away, and `disconnect()`.
@Suite
struct RealtimeCoreLeaveTests {
  typealias Event = RealtimeCore.Event
  typealias Effect = RealtimeCore.Effect

  static let topic = "room"
  static let noStreams = JoinSnapshot(bindings: [], presenceEnabled: false)
  static let dropped = RealtimeError.socketClosed(
    code: WebSocketCloseCode(rawValue: 1001), reason: nil)

  // MARK: Unsubscribe

  @Test
  func unsubscribeFromSubscribedSendsLeaveAndWaitsForClose() {
    var harness = Self.subscribed()
    let w = harness.waiter()

    #expect(
      harness.send(.unsubscribe(channel: .room, waiter: w)) == [
        .send(Self.leave(joinRef: "1", ref: "2")),
        .publishChannelStatus(.room, .unsubscribing),
        .schedule(.leaveTimeout(channel: .room, ref: "2"), after: .seconds(10)),
      ])
    #expect(harness.core.channels[.room]?.phase == .leaving(joinRef: "1", leaveRef: "2"))

    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
      ])
    #expect(harness.core.channels[.room]?.phase == .unsubscribed)
  }

  @Test
  func leaveTimeoutCompletesUnsubscribe() {
    var harness = Self.subscribed()
    let w = harness.waiter()
    _ = harness.send(.unsubscribe(channel: .room, waiter: w))

    #expect(harness.send(.timerFired(.leaveTimeout(channel: .room, ref: "9"))) == [])
    #expect(
      harness.send(.timerFired(.leaveTimeout(channel: .room, ref: "2"))) == [
        .resume(w, .success),
        .publishChannelStatus(.room, .unsubscribed),
      ])
    // The leave is over, so a late close is for a join the channel no longer has.
    #expect(harness.send(.frame(Self.close(joinRef: "1"))) == [])
    #expect(harness.core.channels[.room]?.phase == .unsubscribed)
  }

  @Test
  func unsubscribeWhileJoiningSendsLeaveWithoutWaiting() {
    var harness = CoreHarness.connected()
    let first = harness.waiter()
    let second = harness.waiter()
    _ = harness.send(Self.subscribe(first))
    _ = harness.send(Self.subscribe(second))
    let w = harness.waiter()

    #expect(
      harness.send(.unsubscribe(channel: .room, waiter: w)) == [
        .send(Self.leave(joinRef: "1", ref: "2")),
        .resume(first, .cancelled),
        .resume(second, .cancelled),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
        .resume(w, .success),
      ])
    #expect(harness.send(.frame(Self.reply(ref: "1"))) == [])
  }

  @Test
  func unsubscribeWhileSocketDownSkipsLeave() {
    var harness = Self.subscribed()
    _ = harness.send(.socketClosed(code: 1001, reason: nil))
    let w = harness.waiter()

    #expect(
      harness.send(.unsubscribe(channel: .room, waiter: w)) == [
        .publishChannelStatus(.room, .unsubscribed),
        .resume(w, .success),
      ])
  }

  @Test
  func unsubscribeReportsEveryPresenceAsALeave() throws {
    var harness = Self.subscribed()
    // Inbound presence comes with Task 9.
    var presence = try #require(harness.core.channels[.room]?.presence)
    let joined = presence.applyState(["ana": ["metas": [["phx_ref": "r1"]]]])
    harness.core.channels.update(.room) { $0.presence = presence }
    let w = harness.waiter()

    let effects = harness.send(.unsubscribe(channel: .room, waiter: w))

    #expect(
      effects.first
        == .deliver(.room, .presence(PresenceChange(leaves: joined.joins), PresenceState())))
    #expect(harness.core.channels[.room]?.presence.state == PresenceState())
  }

  @Test
  func unsubscribeWithoutAJoinSucceeds() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()

    #expect(harness.send(.unsubscribe(channel: .room, waiter: w)) == [.resume(w, .success)])
  }

  @Test
  func subscribeDuringLeaveJoinsWhenTheLeaveEnds() throws {
    var harness = Self.subscribed()
    let leaver = harness.waiter()
    let subscriber = harness.waiter()
    _ = harness.send(.unsubscribe(channel: .room, waiter: leaver))

    #expect(harness.send(Self.subscribe(subscriber)) == [])
    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(leaver, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
        .publishChannelStatus(.room, .subscribing(attempt: 1)),
        .send(try Self.join(ref: "3")),
        .schedule(.joinTimeout(channel: .room, ref: "3"), after: .seconds(10)),
      ])
    // `unsubscribe` made the next join a new subscription, not a rejoin.
    #expect(
      harness.send(.frame(Self.reply(ref: "3"))) == [
        .resume(subscriber, .success),
        .publishChannelStatus(.room, .subscribed),
        .cancel(.joinTimeout(channel: .room, ref: "3")),
      ])
  }

  @Test
  func unsubscribeDuringLeaveCancelsTheQueuedSubscribe() {
    var harness = Self.subscribed()
    let leaver = harness.waiter()
    let subscriber = harness.waiter()
    let lastLeaver = harness.waiter()
    _ = harness.send(.unsubscribe(channel: .room, waiter: leaver))
    _ = harness.send(Self.subscribe(subscriber))

    #expect(
      harness.send(.unsubscribe(channel: .room, waiter: lastLeaver)) == [
        .resume(subscriber, .cancelled)
      ])
    #expect(
      harness.send(.timerFired(.leaveTimeout(channel: .room, ref: "2"))) == [
        .resume(leaver, .success),
        .resume(lastLeaver, .success),
        .publishChannelStatus(.room, .unsubscribed),
      ])
  }

  // MARK: Server close

  @Test
  func serverCloseWhileJoiningFailsWithChannelClosedByServer() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(w))

    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w, .failure(.channelClosedByServer)),
        .publishChannelStatus(.room, .failed(.channelClosedByServer)),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
        .finishChannel(.room),
      ])
    #expect(harness.core.channels[.room] == nil)
  }

  @Test
  func serverCloseWhileSubscribedUnsubscribes() {
    var harness = Self.subscribed()

    #expect(
      harness.send(.frame(Self.close(joinRef: nil))) == [
        .publishChannelStatus(.room, .unsubscribed),
        .finishChannel(.room),
      ])
    #expect(harness.core.channels[.room] == nil)
  }

  /// The server shuts a channel down with a `system` error, then `phx_close`, as on the tenant's
  /// events-per-second limit. The channel fails with the server's reason, and so do its pushes.
  @Test
  func serverShutdownOfSubscribedChannelFailsWithTheReason() {
    var harness = Self.subscribed()
    let w = harness.waiter()
    _ = harness.send(.push(channel: .room, event: "x", payload: [:], waiter: w))
    let shutdown = RealtimeError.channelClosed(reason: "Too many messages per second")

    // Not a replication failure: the channel did not ask for replication.
    #expect(harness.send(.frame(Self.shutdown("Too many messages per second", joinRef: "1"))) == [])
    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w, .failure(shutdown)),
        .cancel(.pushTimeout(channel: .room, ref: "2")),
        .publishChannelStatus(.room, .failed(shutdown)),
        .finishChannel(.room),
      ])
    #expect(harness.core.channels[.room] == nil)
  }

  /// A rejoin starts clean: the reason the old join got does not fail the new one.
  @Test
  func rejoinClearsTheShutdownReason() {
    var harness = Self.subscribed()
    _ = harness.send(.frame(Self.shutdown("Too many messages per second", joinRef: "1")))
    _ = harness.send(.frame(Self.error(joinRef: "1")))
    _ = harness.send(.timerFired(.rejoin(channel: .room)))
    guard case .joining(let ref, _)? = harness.core.channels[.room]?.phase else {
      Issue.record("Expected a rejoin")
      return
    }
    _ = harness.send(.frame(Self.reply(ref: ref)))

    #expect(harness.core.channels[.room]?.shutdownError == nil)
    #expect(
      harness.send(.frame(Self.close(joinRef: ref))) == [
        .publishChannelStatus(.room, .unsubscribed),
        .finishChannel(.room),
      ])
  }

  /// A `system` error without `join_ref` names no join when the channel has none.
  @Test
  func shutdownReasonWithoutJoinRefIsIgnoredWithoutAJoin() {
    var harness = Self.subscribed()
    _ = harness.send(.frame(Self.error(joinRef: "1")))
    #expect(harness.core.channels[.room]?.currentJoinRef == nil)

    _ = harness.send(.frame(Self.shutdown("Too many messages per second", joinRef: nil)))

    #expect(harness.core.channels[.room]?.shutdownError == nil)
  }

  /// `phx_error` without `join_ref` on a channel that left has no join to end.
  @Test
  func channelErrorOnUnsubscribedChannelChangesNothing() {
    var harness = Self.subscribed()
    _ = harness.send(.unsubscribe(channel: .room, waiter: harness.waiter()))
    _ = harness.send(.timerFired(.leaveTimeout(channel: .room, ref: "2")))

    #expect(harness.send(.frame(Self.error(joinRef: nil))) == [])
    #expect(harness.core.channels[.room]?.phase == .unsubscribed)
  }

  @Test
  func serverShutdownReasonKeepsItsCode() {
    let error = RealtimeError.channelClosed(reason: "TenantNotFound: Tenant not found")

    #expect(error.kind == .channelClosed)
    #expect(error.message == "TenantNotFound: Tenant not found")
    #expect(error.code == .tenantNotFound)
  }

  @Test
  func serverShutdownDuringJoinFailsTheSubscribeWithTheReason() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(w))
    let shutdown = RealtimeError.channelClosed(reason: "Node request timeout")

    _ = harness.send(.frame(Self.shutdown("Node request timeout", joinRef: "1")))
    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w, .failure(shutdown)),
        .publishChannelStatus(.room, .failed(shutdown)),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
        .finishChannel(.room),
      ])
  }

  /// A `system` error for an older join says nothing about the current one.
  @Test
  func staleShutdownReasonIsIgnored() {
    var harness = Self.subscribed()

    _ = harness.send(.frame(Self.shutdown("Too many messages per second", joinRef: "9")))
    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .publishChannelStatus(.room, .unsubscribed),
        .finishChannel(.room),
      ])
  }

  /// The answer to `phx_leave` ends the leave, even after a `system` error.
  @Test
  func shutdownReasonDuringLeaveStillUnsubscribes() {
    var harness = Self.subscribed()
    let w = harness.waiter()
    _ = harness.send(.unsubscribe(channel: .room, waiter: w))

    _ = harness.send(.frame(Self.shutdown("Too many messages per second", joinRef: "1")))
    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
      ])
  }

  /// Without a reason, a push on a subscribed channel fails with an error that does not claim
  /// the channel was subscribing.
  @Test
  func serverCloseWithoutReasonFailsPushesWithChannelClosedByServer() {
    var harness = Self.subscribed()
    let w = harness.waiter()
    _ = harness.send(.push(channel: .room, event: "x", payload: [:], waiter: w))

    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w, .failure(.channelClosedByServer)),
        .cancel(.pushTimeout(channel: .room, ref: "2")),
        .publishChannelStatus(.room, .unsubscribed),
        .finishChannel(.room),
      ])
    #expect(!RealtimeError.channelClosedByServer.message.contains("subscribing"))
  }

  /// `phx_error` on a subscribed channel fails its pushes, waits, and joins again, as
  /// supabase-js does. The confirmed rejoin emits `resubscribed`.
  @Test
  func serverErrorWhileSubscribedWaitsAndRejoins() throws {
    var harness = Self.subscribed()
    let push = harness.waiter()
    harness.core.channels.update(.room) { $0.pendingPushes["7"] = push }

    #expect(
      harness.send(.frame(Self.error(joinRef: "1"))) == [
        .resume(push, .failure(.channelError)),
        .cancel(.pushTimeout(channel: .room, ref: "7")),
        .publishChannelStatus(
          .room, .resubscribing(attempt: 1, retryIn: .seconds(1), lastError: .channelError)),
        .schedule(.rejoin(channel: .room), after: .seconds(1)),
      ])
    #expect(harness.core.channels[.room]?.currentJoinRef == nil)

    #expect(
      harness.send(.timerFired(.rejoin(channel: .room))) == [
        .publishChannelStatus(.room, .subscribing(attempt: 2)),
        .send(try Self.join(ref: "2")),
        .schedule(.joinTimeout(channel: .room, ref: "2"), after: .seconds(10)),
      ])
    #expect(
      harness.send(.frame(Self.reply(ref: "2"))) == [
        .publishChannelStatus(.room, .subscribed),
        .deliver(.room, .event(.resubscribed)),
        .cancel(.joinTimeout(channel: .room, ref: "2")),
      ])
  }

  /// A rejoin after `phx_error` backs off like any other: the next failure waits 2 s.
  @Test
  func serverErrorAgainBacksOff() {
    var harness = Self.subscribed()
    _ = harness.send(.frame(Self.error(joinRef: "1")))
    _ = harness.send(.timerFired(.rejoin(channel: .room)))

    #expect(
      harness.send(.frame(Self.error(joinRef: "2"))) == [
        .publishChannelStatus(
          .room, .resubscribing(attempt: 2, retryIn: .seconds(2), lastError: .channelError)),
        .schedule(.rejoin(channel: .room), after: .seconds(2)),
        .cancel(.joinTimeout(channel: .room, ref: "2")),
      ])
  }

  /// `phx_error` for a join in flight counts as a failed attempt: the caller keeps waiting.
  @Test
  func serverErrorWhileJoiningRetriesAndKeepsTheCaller() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(w))

    #expect(
      harness.send(.frame(Self.error(joinRef: "1"))) == [
        .publishChannelStatus(
          .room, .resubscribing(attempt: 1, retryIn: .seconds(1), lastError: .channelError)),
        .schedule(.rejoin(channel: .room), after: .seconds(1)),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
      ])
    #expect(harness.core.channels[.room]?.subscribeWaiters == [w])
  }

  /// A join that timed out can still error on the server. The channel keeps its wait.
  @Test
  func serverErrorForATimedOutJoinKeepsTheWait() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(w))
    _ = harness.send(.timerFired(.joinTimeout(channel: .room, ref: "1")))
    let phase = harness.core.channels[.room]?.phase

    #expect(harness.send(.frame(Self.error(joinRef: "1"))) == [])
    #expect(harness.core.channels[.room]?.phase == phase)
    #expect(harness.core.channels[.room]?.currentJoinRef == nil)
    #expect(harness.core.channels[.room]?.subscribeWaiters == [w])
  }

  @Test
  func repeatedServerErrorDuringTheWaitIsIgnored() {
    var harness = Self.subscribed()
    _ = harness.send(.frame(Self.error(joinRef: "1")))

    #expect(harness.send(.frame(Self.error(joinRef: "1"))) == [])
    #expect(
      harness.core.channels[.room]?.phase
        == .waitingToRetry(attempt: 1, retryIn: .seconds(1), lastError: .channelError))
  }

  @Test
  func unsubscribeDuringTheWaitAfterServerErrorSendsNoLeave() {
    var harness = Self.subscribed()
    _ = harness.send(.frame(Self.error(joinRef: "1")))
    let w = harness.waiter()

    #expect(
      harness.send(.unsubscribe(channel: .room, waiter: w)) == [
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.rejoin(channel: .room)),
        .resume(w, .success),
      ])
  }

  @Test
  func staleCloseIsIgnored() {
    var harness = Self.subscribed()
    _ = harness.send(.socketClosed(code: 1001, reason: nil))
    _ = harness.send(.timerFired(.reconnect))
    _ = harness.send(.socketOpened(FakeWebSocket.fakes().0))
    _ = harness.send(.frame(Self.reply(ref: "2")))

    #expect(harness.send(.frame(Self.close(joinRef: "1"))) == [])
    #expect(harness.send(.frame(Self.error(joinRef: "1"))) == [])
    #expect(harness.core.channels[.room]?.phase == .subscribed(joinRef: "2"))
  }

  // MARK: Socket loss

  @Test
  func subscribeWaiterSurvivesSocketDropAndWake() throws {
    var harness = CoreHarness.connected()
    let socket = try #require(harness.socket)
    let w = harness.waiter()
    let push = harness.waiter()
    _ = harness.send(Self.subscribe(w))
    // The drop fails whatever waits for a reply.
    harness.core.channels.update(.room) { $0.pendingPushes["7"] = push }
    _ = harness.send(.appBackground)

    #expect(
      harness.send(.socketFailed(.heartbeatTimeout)) == [
        .publishClientStatus(
          .reconnecting(attempt: 1, retryIn: .seconds(1), lastError: .heartbeatTimeout)),
        .closeSocket(socket, code: 1001, reason: "error: heartbeat timeout"),
        .stopSocketLoops,
        .schedule(.reconnect, after: .seconds(1)),
        .cancel(.heartbeat),
        .resume(push, .failure(.notConnected)),
        .cancel(.pushTimeout(channel: .room, ref: "7")),
        .publishChannelStatus(
          .room,
          .resubscribing(attempt: 1, retryIn: .seconds(1), lastError: .heartbeatTimeout)),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
      ])
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))
    #expect(harness.core.channels[.room]?.subscribeWaiters == [w])
    #expect(harness.core.channels[.room]?.pendingPushes.isEmpty == true)

    #expect(
      harness.send(.appForeground) == [
        .publishClientStatus(.connecting(attempt: 2)), .cancel(.reconnect), .openSocket,
        .publishChannelStatus(.room, .subscribing(attempt: 1)),
      ])
    let next = FakeWebSocket.fakes().0
    #expect(
      harness.send(.socketOpened(next)) == [
        .publishClientStatus(.connected),
        .installSocket(next),
        .schedule(.heartbeat, after: .seconds(25)),
        .send(try Self.join(ref: "2")),
        .schedule(.joinTimeout(channel: .room, ref: "2"), after: .seconds(10)),
      ])
    #expect(
      harness.send(.frame(Self.reply(ref: "2"))) == [
        .resume(w, .success),
        .publishChannelStatus(.room, .subscribed),
        .cancel(.joinTimeout(channel: .room, ref: "2")),
      ])
  }

  @Test
  func subscribedChannelRejoinsAfterReconnect() throws {
    var harness = Self.subscribed()

    let dropped = harness.send(.socketClosed(code: 1001, reason: nil))
    #expect(
      dropped.last
        == .publishChannelStatus(
          .room, .resubscribing(attempt: 1, retryIn: .seconds(1), lastError: Self.dropped)))
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))

    _ = harness.send(.timerFired(.reconnect))
    let next = FakeWebSocket.fakes().0
    let opened = harness.send(.socketOpened(next))
    #expect(opened.contains(.installSocket(next)))
    #expect(opened.contains(.send(try Self.join(ref: "2"))))
    #expect(
      harness.send(.frame(Self.reply(ref: "2"))) == [
        .publishChannelStatus(.room, .subscribed),
        .deliver(.room, .event(.resubscribed)),
        .cancel(.joinTimeout(channel: .room, ref: "2")),
      ])
  }

  /// During an outage the channel reports each reconnect wait with its error, and goes back to
  /// `subscribing` while a connect attempt runs, so an app can tell the user it is offline.
  @Test
  func channelReportsEachReconnectWaitDuringAnOutage() throws {
    var harness = Self.subscribed()
    _ = harness.send(.socketClosed(code: 1001, reason: nil))

    #expect(
      harness.send(.timerFired(.reconnect)) == [
        .publishClientStatus(.connecting(attempt: 2)),
        .openSocket,
        .publishChannelStatus(.room, .subscribing(attempt: 1)),
      ])

    let unreachable = RealtimeError.transport("unreachable")
    #expect(
      harness.send(.socketOpenFailed(unreachable)) == [
        .publishClientStatus(
          .reconnecting(attempt: 2, retryIn: .seconds(2), lastError: unreachable)),
        .schedule(.reconnect, after: .seconds(2)),
        .publishChannelStatus(
          .room, .resubscribing(attempt: 1, retryIn: .seconds(2), lastError: unreachable)),
      ])

    _ = harness.send(.timerFired(.reconnect))
    let opened = harness.send(.socketOpened(FakeWebSocket.fakes().0))
    #expect(!opened.contains { if case .publishChannelStatus = $0 { true } else { false } })
    #expect(
      harness.send(.frame(Self.reply(ref: "2"))).first
        == .publishChannelStatus(.room, .subscribed))
  }

  /// A channel that starts to wait partway through a reconnect wait reports the time left, not
  /// the whole backoff.
  @Test
  func channelThatJoinsAReconnectWaitLateReportsTheTimeLeft() {
    var options = RealtimeCore.Options.test
    options.connectsOnSubscribe = false
    var harness = CoreHarness.connected(options: options)
    _ = harness.send(.socketClosed(code: 1001, reason: nil))
    harness.advance(by: .milliseconds(400))

    #expect(
      harness.send(Self.subscribe(harness.waiter())) == [
        .publishChannelStatus(
          .room,
          .resubscribing(attempt: 1, retryIn: .milliseconds(600), lastError: Self.dropped))
      ])
  }

  /// A wake hint that moves the reconnect earlier reports the shorter wait on the channel.
  @Test
  func wakeHintThatShortensTheReconnectWaitReportsItOnTheChannel() {
    var options = RealtimeCore.Options.test
    options.retryDelay = { _ in .seconds(30) }
    var harness = CoreHarness.connected(options: options)
    _ = harness.send(Self.subscribe(harness.waiter()))
    _ = harness.send(.frame(Self.reply(ref: "1")))
    _ = harness.send(.socketClosed(code: 1001, reason: nil))
    harness.advance(by: .seconds(1))

    #expect(
      harness.send(.wake) == [
        .schedule(.reconnect, after: .seconds(1)),
        .publishChannelStatus(
          .room, .resubscribing(attempt: 1, retryIn: .seconds(1), lastError: Self.dropped)),
      ])
  }

  /// A subscribe during a reconnect wait connects at once, so the channel reports only
  /// `subscribing`, never the wait it cut short.
  @Test
  func subscribeDuringAReconnectWaitReportsOnlySubscribing() {
    var harness = CoreHarness.connected()
    _ = harness.send(.socketClosed(code: 1001, reason: nil))

    let effects = harness.send(Self.subscribe(harness.waiter()))

    #expect(
      effects.filter { if case .publishChannelStatus = $0 { true } else { false } } == [
        .publishChannelStatus(.room, .subscribing(attempt: 1))
      ])
    #expect(effects.contains(.openSocket))
  }

  /// `disconnect()` ends the reconnect wait, so a waiting channel reports `subscribing` again,
  /// as the docs of `disconnect(code:reason:)` say.
  @Test
  func disconnectDuringAnOutageReportsSubscribing() {
    var harness = Self.subscribed()
    _ = harness.send(.socketClosed(code: 1001, reason: nil))

    let effects = harness.send(.disconnectRequested(code: nil, reason: nil))

    #expect(effects.contains(.publishChannelStatus(.room, .subscribing(attempt: 1))))
  }

  /// The core rejoins on reconnect itself, so `installSocket` must not lead to a second join.
  @Test
  func reconnectSendsOneJoinPerChannel() {
    var harness = Self.subscribed()
    _ = harness.send(
      .subscribe(
        channel: .other, topic: "other", configuration: RealtimeChannelConfiguration(),
        waiter: harness.waiter(), snapshot: Self.noStreams))
    _ = harness.send(.timerFired(.joinTimeout(channel: .other, ref: "2")))
    _ = harness.send(.socketClosed(code: 1001, reason: nil))
    _ = harness.send(.timerFired(.reconnect))

    let opened = harness.send(.socketOpened(FakeWebSocket.fakes().0))

    let joins = opened.compactMap { effect -> String? in
      guard case .send(let message) = effect, message.event == ChannelEvent.join else {
        return nil
      }
      return message.topic
    }
    // The core rejoins channels in the order of their ids, not of their topics.
    #expect(joins == ["realtime:room", "realtime:other"])
    #expect(harness.core.channels[.other]?.phase == .joining(ref: "4", attempt: 2))
  }

  @Test
  func socketLossKeepsAWaitingChannelWaiting() {
    var harness = CoreHarness()
    let w = harness.waiter()
    _ = harness.send(.connect(waiter: nil))
    _ = harness.send(Self.subscribe(w))

    #expect(harness.send(.socketClosed(code: 1001, reason: nil)) == [])
    #expect(harness.send(.socketFailed(.heartbeatTimeout)) == [])
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))
    #expect(harness.core.channels[.room]?.subscribeWaiters == [w])
  }

  @Test
  func socketLossEndsALeave() {
    var harness = Self.subscribed()
    let w = harness.waiter()
    _ = harness.send(.unsubscribe(channel: .room, waiter: w))

    let effects = harness.send(.socketClosed(code: 1001, reason: nil))

    #expect(
      Array(effects.suffix(3)) == [
        .resume(w, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
      ])
    #expect(harness.core.channels[.room]?.phase == .unsubscribed)
  }

  /// Ruling 8: a channel that lost its socket rejoins once the app comes back and connects
  /// again.
  @Test
  func foregroundAfterTheClientStoppedRejoinsChannels() throws {
    var harness = Self.subscribed()
    _ = harness.send(.appBackground)
    _ = harness.send(.socketClosed(code: 4001, reason: "jwt expired"))
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))

    #expect(
      harness.send(.appForeground) == [
        .publishClientStatus(.connecting(attempt: 1)), .openSocket,
      ])
    let next = FakeWebSocket.fakes().0
    let opened = harness.send(.socketOpened(next))
    #expect(opened.contains(.installSocket(next)))
    #expect(opened.contains(.send(try Self.join(ref: "2"))))
  }

  @Test
  func serverAuthCloseFailsPendingSubscribe() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(w))
    let closed = RealtimeError.socketClosed(
      code: WebSocketCloseCode(rawValue: 4001), reason: "jwt expired")

    let effects = harness.send(.socketClosed(code: 4001, reason: "jwt expired"))

    #expect(
      Array(effects.suffix(3)) == [
        .cancel(.joinTimeout(channel: .room, ref: "1")),
        .resume(w, .failure(closed)),
        .publishChannelStatus(.room, .failed(closed)),
      ])
    #expect(harness.core.channels[.room]?.phase == .failed(closed))
    #expect(harness.core.channels[.room]?.subscribeWaiters.isEmpty == true)
  }

  @Test
  func serverAuthCloseKeepsASubscribedChannelWaitingToRejoin() throws {
    var harness = Self.subscribed()

    _ = harness.send(.socketClosed(code: 4001, reason: "jwt expired"))
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))

    _ = harness.send(.connect(waiter: nil))
    let opened = harness.send(.socketOpened(FakeWebSocket.fakes().0))
    #expect(opened.contains(.send(try Self.join(ref: "2"))))
  }

  // MARK: disconnect()

  @Test
  func userDisconnectFailsSubscribeWithDisconnectedWhileSubscribing() throws {
    var harness = CoreHarness.connected()
    let socket = try #require(harness.socket)
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(w))

    #expect(
      harness.send(.disconnectRequested(code: nil, reason: nil)) == [
        .publishClientStatus(.disconnected(nil)),
        .cancelAllTasks,
        .closeSocket(socket, code: nil, reason: "Client disconnect"),
        .cancel(.heartbeat),
        .resume(w, .failure(.disconnectedWhileSubscribing)),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
      ])
    #expect(harness.core.channels[.room]?.phase == .unsubscribed)
  }

  /// The server drops the join with the socket, so a subscribed channel waits for the next
  /// `connect()` and joins again on its own, as supabase-js and Flutter do.
  @Test
  func userDisconnectKeepsASubscribedChannelForTheNextConnect() throws {
    var harness = Self.subscribed()
    let socket = try #require(harness.socket)

    #expect(
      harness.send(.disconnectRequested(code: nil, reason: nil)) == [
        .publishClientStatus(.disconnected(nil)),
        .cancelAllTasks,
        .closeSocket(socket, code: nil, reason: "Client disconnect"),
        .cancel(.heartbeat),
        .publishChannelStatus(.room, .subscribing(attempt: 1)),
      ])
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))

    _ = harness.send(.connect(waiter: nil))
    let opened = harness.send(.socketOpened(FakeWebSocket.fakes().0))
    #expect(opened.contains(.send(try Self.join(ref: "1"))))
    #expect(
      harness.send(.frame(Self.reply(ref: "1"))) == [
        .publishChannelStatus(.room, .subscribed),
        .deliver(.room, .event(.resubscribed)),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
      ])
  }

  /// A channel the SDK rejoins after a drop also waits for the next `connect()`. Only the
  /// `subscribe()` caller that waited for the rejoin fails.
  @Test
  func userDisconnectKeepsARejoiningChannelForTheNextConnect() {
    var harness = Self.subscribed()
    _ = harness.send(.socketClosed(code: 1001, reason: nil))
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(w))

    let effects = harness.send(.disconnectRequested(code: nil, reason: nil))

    #expect(effects.contains(.resume(w, .failure(.disconnectedWhileSubscribing))))
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))
    #expect(harness.core.channels[.room]?.subscribeWaiters.isEmpty == true)
  }

  /// `subscribe()` on a channel that waits for the next `connect()` connects, as it does for an
  /// unsubscribed channel.
  @Test
  func subscribeAfterUserDisconnectConnects() throws {
    var harness = Self.subscribed()
    _ = harness.send(.disconnectRequested(code: nil, reason: nil))
    let w = harness.waiter()

    #expect(
      harness.send(Self.subscribe(w)) == [
        .publishClientStatus(.connecting(attempt: 1)), .openSocket,
      ])

    let opened = harness.send(.socketOpened(FakeWebSocket.fakes().0))
    #expect(opened.contains(.send(try Self.join(ref: "1"))))
    let joined = harness.send(.frame(Self.reply(ref: "1")))
    #expect(joined.contains(.resume(w, .success)))
  }

  /// Without `connectsOnSubscribe`, `subscribe()` throws at once, and the channel still joins
  /// on the next `connect()`.
  @Test
  func subscribeAfterUserDisconnectWithoutConnectsOnSubscribeFailsTheCallerOnly() {
    var options = RealtimeCore.Options.test
    options.connectsOnSubscribe = false
    var harness = CoreHarness.connected(options: options)
    _ = harness.send(Self.subscribe(harness.waiter(), channel: harness.channel()))
    _ = harness.send(.frame(Self.reply(ref: "1")))
    _ = harness.send(.disconnectRequested(code: nil, reason: nil))
    let w = harness.waiter()

    #expect(
      harness.send(Self.subscribe(w)) == [.resume(w, .failure(.notConnectedToSubscribe))])
    #expect(harness.core.channels[.room]?.phase == .waitingForSocket(attempt: 1))
  }

  /// `unsubscribe()` after `disconnect()` stops the rejoin: no `phx_leave` goes out, because
  /// the server holds no join.
  @Test
  func unsubscribeAfterUserDisconnectStopsTheRejoin() {
    var harness = Self.subscribed()
    _ = harness.send(.disconnectRequested(code: nil, reason: nil))
    let w = harness.waiter()

    #expect(
      harness.send(.unsubscribe(channel: .room, waiter: w)) == [
        .publishChannelStatus(.room, .unsubscribed),
        .resume(w, .success),
      ])

    _ = harness.send(.connect(waiter: nil))
    let opened = harness.send(.socketOpened(FakeWebSocket.fakes().0))
    #expect(!opened.contains { if case .send = $0 { true } else { false } })
  }

  @Test
  func userDisconnectFailsAChannelWaitingForTheSocket() {
    var harness = CoreHarness()
    let w = harness.waiter()
    _ = harness.send(.connect(waiter: nil))
    _ = harness.send(Self.subscribe(w))

    #expect(
      harness.send(.disconnectRequested(code: nil, reason: nil)) == [
        .publishClientStatus(.disconnected(nil)),
        .cancelAllTasks,
        .resume(w, .failure(.disconnectedWhileSubscribing)),
        .publishChannelStatus(.room, .unsubscribed),
      ])
  }

  // MARK: removeChannel

  @Test
  func removeChannelFailsInFlightSubscribe() {
    var harness = CoreHarness.connected()
    let w1 = harness.waiter()
    let w2 = harness.waiter()
    _ = harness.send(Self.subscribe(w1))

    #expect(
      harness.send(.removeChannel(channel: .room, waiter: w2)) == [
        .send(Self.leave(joinRef: "1", ref: "2")),
        .resume(w1, .failure(.channelRemoved)),
        .publishChannelStatus(.room, .unsubscribing),
        .cancel(.joinTimeout(channel: .room, ref: "1")),
        .schedule(.leaveTimeout(channel: .room, ref: "2"), after: .seconds(10)),
      ])
    #expect(harness.core.channels[.room]?.phase == .leaving(joinRef: "1", leaveRef: "2"))

    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w2, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
        .finishChannel(.room),
        .schedule(.idleDisconnect, after: .seconds(50)),
      ])
    #expect(harness.core.channels[.room] == nil)
    #expect(harness.send(.frame(Self.reply(ref: "1"))) == [])
  }

  @Test
  func removeChannelOfASubscribedChannelFinishesAfterTheLeaveTimeout() {
    var harness = Self.subscribed()
    let w = harness.waiter()

    #expect(
      harness.send(.removeChannel(channel: .room, waiter: w)) == [
        .send(Self.leave(joinRef: "1", ref: "2")),
        .publishChannelStatus(.room, .unsubscribing),
        .schedule(.leaveTimeout(channel: .room, ref: "2"), after: .seconds(10)),
      ])
    #expect(
      harness.send(.timerFired(.leaveTimeout(channel: .room, ref: "2"))) == [
        .resume(w, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .finishChannel(.room),
        .schedule(.idleDisconnect, after: .seconds(50)),
      ])
    #expect(harness.core.channels[.room] == nil)
  }

  /// A `phx_close` that answers an earlier `unsubscribe()` also ends the removal: the channel
  /// is finished and dropped, which a plain unsubscribe never does.
  @Test
  func removeChannelDuringALeaveFinishesWhenTheCloseArrives() {
    var harness = Self.subscribed()
    let leaver = harness.waiter()
    let remover = harness.waiter()
    _ = harness.send(.unsubscribe(channel: .room, waiter: leaver))

    #expect(harness.send(.removeChannel(channel: .room, waiter: remover)) == [])
    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(leaver, .success),
        .resume(remover, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
        .finishChannel(.room),
        .schedule(.idleDisconnect, after: .seconds(50)),
      ])
    #expect(harness.core.channels[.room] == nil)
  }

  @Test
  func removeChannelWithoutAJoinFinishesAtOnce() {
    var harness = CoreHarness()
    let w1 = harness.waiter()
    let w2 = harness.waiter()
    _ = harness.send(Self.subscribe(w1))

    let effects = harness.send(.removeChannel(channel: .room, waiter: w2))

    #expect(
      effects == [
        .resume(w1, .failure(.channelRemoved)),
        .publishChannelStatus(.room, .unsubscribed),
        .resume(w2, .success),
        .finishChannel(.room),
        .schedule(.idleDisconnect, after: .seconds(50)),
      ])
    #expect(harness.core.channels[.room] == nil)
  }

  @Test
  func removeChannelOfAnUnsubscribedChannelFinishesAtOnce() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()
    _ = harness.send(Self.subscribe(harness.waiter()))
    _ = harness.send(.unsubscribe(channel: .room, waiter: harness.waiter()))

    #expect(
      harness.send(.removeChannel(channel: .room, waiter: w)) == [
        .resume(w, .success),
        .finishChannel(.room),
        .schedule(.idleDisconnect, after: .seconds(50)),
      ])
  }

  @Test
  func removeChannelOfAnUnknownTopicSucceeds() {
    var harness = CoreHarness.connected()
    let w = harness.waiter()

    #expect(
      harness.send(.removeChannel(channel: .room, waiter: w)) == [
        .resume(w, .success),
        .schedule(.idleDisconnect, after: .seconds(50)),
      ])
  }

  @Test
  func removeChannelCancelsPresenceAndFailsPendingPushes() throws {
    var harness = Self.subscribed()
    let pusher = harness.waiter()
    harness.core.channels.update(.room) { $0.pendingPushes["5"] = pusher }
    let w = harness.waiter()

    let effects = harness.send(.removeChannel(channel: .room, waiter: w))

    #expect(effects.first == .resume(pusher, .failure(.channelRemoved)))
    #expect(harness.core.channels[.room]?.pendingPushes.isEmpty == true)
  }

  @Test
  func subscribeOnAChannelBeingRemovedFails() {
    var harness = Self.subscribed()
    _ = harness.send(.removeChannel(channel: .room, waiter: harness.waiter()))
    let w = harness.waiter()

    #expect(harness.send(Self.subscribe(w)) == [.resume(w, .failure(.channelRemoved))])
  }

  @Test
  func userDisconnectDuringRemovalFinishesTheChannel() throws {
    var harness = Self.subscribed()
    let socket = try #require(harness.socket)
    let w = harness.waiter()
    _ = harness.send(.removeChannel(channel: .room, waiter: w))

    #expect(
      harness.send(.disconnectRequested(code: nil, reason: nil)) == [
        .publishClientStatus(.disconnected(nil)),
        .cancelAllTasks,
        .closeSocket(socket, code: nil, reason: "Client disconnect"),
        .cancel(.heartbeat),
        .resume(w, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
        .finishChannel(.room),
      ])
    #expect(harness.core.channels[.room] == nil)
  }

  @Test
  func socketLossDuringRemovalFinishesTheChannel() {
    var harness = Self.subscribed()
    let w = harness.waiter()
    _ = harness.send(.removeChannel(channel: .room, waiter: w))

    let effects = harness.send(.socketClosed(code: 1006, reason: nil))

    #expect(effects.contains(.resume(w, .success)))
    #expect(effects.contains(.finishChannel(.room)))
    #expect(harness.core.channels[.room] == nil)
  }

  @Test
  func removingTheLastChannelSchedulesIdleDisconnect() {
    var harness = Self.subscribed()
    let w = harness.waiter()
    _ = harness.send(.removeChannel(channel: .room, waiter: w))

    let effects = harness.send(.frame(Self.close(joinRef: "1")))

    #expect(effects.last == .schedule(.idleDisconnect, after: .seconds(50)))
    #expect(harness.core.idleDisconnectPending)
  }

  @Test
  func removingAChannelWhileAnotherRemainsDoesNotScheduleIdleDisconnect() {
    var harness = Self.subscribed()
    _ = harness.send(
      .subscribe(
        channel: .other, topic: "other", configuration: RealtimeChannelConfiguration(),
        waiter: harness.waiter(),
        snapshot: Self.noStreams))
    let w = harness.waiter()
    _ = harness.send(.removeChannel(channel: .room, waiter: w))

    let effects = harness.send(.frame(Self.close(joinRef: "1")))

    #expect(!effects.contains(.schedule(.idleDisconnect, after: .seconds(50))))
    #expect(effects.last == .finishChannel(.room))
    #expect(!harness.core.idleDisconnectPending)
  }

  @Test
  func removingTheLastRecordWhileTheClientRegistersAChannelDoesNotScheduleIdleDisconnect() {
    var options = RealtimeCore.Options.test
    options.hasRegisteredChannels = { true }
    var harness = CoreHarness.connected(options: options)
    _ = harness.send(Self.subscribe(harness.waiter()))
    _ = harness.send(.frame(Self.reply(ref: "1")))
    _ = harness.send(.removeChannel(channel: .room, waiter: harness.waiter()))

    let effects = harness.send(.frame(Self.close(joinRef: "1")))

    #expect(effects.last == .finishChannel(.room))
    #expect(!harness.core.idleDisconnectPending)
  }

  @Test
  func removingTheLastChannelDisconnectsAtOnceWhenTheDelayIsZero() throws {
    var options = RealtimeCore.Options.test
    options.disconnectOnEmptyChannelsAfter = .zero
    var harness = CoreHarness.connected(options: options)
    let socket = try #require(harness.socket)
    let w1 = harness.waiter()
    let w2 = harness.waiter()
    _ = harness.send(Self.subscribe(w1))
    _ = harness.send(.frame(Self.reply(ref: "1")))
    _ = harness.send(.removeChannel(channel: .room, waiter: w2))

    #expect(
      harness.send(.frame(Self.close(joinRef: "1"))) == [
        .resume(w2, .success),
        .publishChannelStatus(.room, .unsubscribed),
        .cancel(.leaveTimeout(channel: .room, ref: "2")),
        .finishChannel(.room),
        .publishClientStatus(.disconnected(nil)),
        .cancelAllTasks,
        .closeSocket(socket, code: nil, reason: "Client disconnect"),
        .cancel(.heartbeat),
      ])
    #expect(!harness.core.idleDisconnectPending)
  }

  @Test
  func commandOnRemovedTopicFails() {
    var harness = Self.subscribed()
    _ = harness.send(.removeChannel(channel: .room, waiter: harness.waiter()))
    _ = harness.send(.frame(Self.close(joinRef: "1")))
    let w = harness.waiter()

    #expect(
      harness.send(.push(channel: .room, event: "x", payload: [:], waiter: w)) == [
        .resume(w, .failure(.notSubscribed))
      ])
    #expect(harness.send(.push(channel: .room, event: "x", payload: [:], waiter: nil)) == [])
  }

  // MARK: Helpers

  static func subscribe(_ waiter: WaiterID, channel: ChannelID = .room) -> Event {
    .subscribe(
      channel: channel, topic: topic, configuration: RealtimeChannelConfiguration(), waiter: waiter,
      snapshot: noStreams)
  }

  /// A connected harness whose channel joined with ref `"1"`. It used waiter id 1.
  static func subscribed() -> CoreHarness {
    var harness = CoreHarness.connected()
    _ = harness.send(subscribe(harness.waiter(), channel: harness.channel()))
    _ = harness.send(.frame(reply(ref: "1")))
    return harness
  }

  static func join(ref: Ref) throws -> RealtimeMessage {
    let payload = RealtimeJoinPayload(
      config: RealtimeJoinConfig(
        RealtimeChannelConfiguration(), bindings: [], presenceEnabled: false),
      accessToken: nil, version: nil)
    return RealtimeMessage(
      joinRef: ref, ref: ref, topic: "realtime:\(topic)", event: "phx_join",
      payload: try JSONObject(payload))
  }

  static func reply(ref: Ref) -> RealtimeMessage {
    RealtimeMessage(
      joinRef: ref, ref: ref, topic: "realtime:\(topic)", event: "phx_reply",
      payload: ["status": "ok", "response": [:]])
  }

  static func leave(joinRef: Ref, ref: Ref) -> RealtimeMessage {
    RealtimeMessage(
      joinRef: joinRef, ref: ref, topic: "realtime:\(topic)", event: "phx_leave", payload: [:])
  }

  static func close(joinRef: Ref?) -> RealtimeMessage {
    RealtimeMessage(
      joinRef: joinRef, ref: nil, topic: "realtime:\(topic)", event: "phx_close", payload: [:])
  }

  /// The `system` error the server pushes right before it stops the channel.
  static func shutdown(_ reason: String, joinRef: Ref?) -> RealtimeMessage {
    RealtimeMessage(
      joinRef: joinRef, ref: nil, topic: "realtime:\(topic)", event: "system",
      payload: [
        "status": "error", "extension": "system", "message": .string(reason), "channel": "room",
      ])
  }

  static func error(joinRef: Ref?) -> RealtimeMessage {
    RealtimeMessage(
      joinRef: joinRef, ref: nil, topic: "realtime:\(topic)", event: "phx_error", payload: [:])
  }
}
