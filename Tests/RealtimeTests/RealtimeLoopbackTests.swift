//
//  RealtimeLoopbackTests.swift
//  RealtimeTests
//
//  Created by Guilherme Souza on 19/10/26.
//

import ConcurrencyExtras
import Foundation
import Helpers
import TestHelpers
import Testing

@_spi(Testing) @testable import Realtime

#if canImport(Network) && !os(Linux)
  import Network

  /// End-to-end: the production client, the real `URLSessionWebSocketTransport`, and a
  /// loopback WebSocket server that speaks just enough Phoenix to join and broadcast.
  @Suite(.serialized, .timeLimit(.minutes(1)))
  struct RealtimeLoopbackTests {
    @Test
    func connectsJoinsAndRoundTripsABroadcast() async throws {
      let server = try LoopbackWebSocketServer()
      let port = try server.start()
      defer { server.stop() }
      let joins = script(server)

      let client = makeClient(port: port)
      try await client.connect()
      #expect(await client.status == .connected)

      let channel = await client.channel("room") {
        $0.broadcast.receivesOwnMessages = true
      }
      let pings = await channel.broadcasts(event: "ping")
      try await channel.subscribe()
      #expect(await channel.status == .subscribed)
      #expect(joins.value == 1)

      try await channel.broadcast(event: "ping", payload: ["n": 1] as JSONObject)
      let received = try await withTimeout(.seconds(10)) {
        await pings.first { _ in true }
      }
      #expect(received?.event == "ping")
      #expect(received?.payload == .json(["n": 1]))

      await client.disconnect()
      #expect(await client.status == .disconnected)
    }

    @Test
    func watchOSWithoutOptInFailsConnectAndSubscribeWithoutRetrying() async throws {
      let server = try LoopbackWebSocketServer()
      let port = try server.start()
      defer { server.stop() }
      let joins = script(server)

      let client = makeClient(port: port, transport: URLSessionWebSocketTransport(isWatchOS: true))

      let connectError = await #expect(throws: RealtimeError.self) { try await client.connect() }
      #expect(connectError?.kind == .invalidRequest)
      #expect(connectError?.isRetryable == false)
      #expect(connectError?.message.contains("TN3135") == true)
      #expect(await client.status == .disconnected)

      let channel = await client.channel("room")
      let subscribeError = await #expect(throws: RealtimeError.self) {
        try await channel.subscribe()
      }
      #expect(subscribeError?.kind == .invalidRequest)
      #expect(subscribeError?.message.contains("TN3135") == true)
      #expect(joins.value == 0)
    }

    @Test
    func watchOSWithOptInConnectsAndJoins() async throws {
      let server = try LoopbackWebSocketServer()
      let port = try server.start()
      defer { server.stop() }
      let joins = script(server)

      let client = makeClient(
        port: port,
        transport: URLSessionWebSocketTransport(allowsWatchOSConnections: true, isWatchOS: true))
      try await client.connect()
      let channel = await client.channel("room")
      try await channel.subscribe()

      #expect(await channel.status == .subscribed)
      #expect(joins.value == 1)
      await client.disconnect()
    }

    @Test
    func reconnectsAndRejoinsAfterTheServerCloses() async throws {
      let server = try LoopbackWebSocketServer()
      let port = try server.start()
      defer { server.stop() }
      let joins = script(server)

      let client = makeClient(port: port)
      let channel = await client.channel("room")
      try await channel.subscribe()
      #expect(joins.value == 1)

      var clientStatuses = await client.statusChanges().makeAsyncIterator()
      var channelStatuses = await channel.statusChanges().makeAsyncIterator()
      var channelEvents = await channel.events().makeAsyncIterator()
      #expect(await clientStatuses.next() == .connected)
      #expect(await channelStatuses.next() == .subscribed)

      server.close(code: .protocolCode(.goingAway), reason: "restart")

      let dropped = await clientStatuses.next()
      #expect(dropped == .reconnecting)
      #expect(dropped?.error?.closeCode == .goingAway)
      #expect(await clientStatuses.next() == .connecting)
      #expect(await clientStatuses.next() == .connected)
      // The channel reports the reconnect wait, with the close that caused it.
      let waiting = await channelStatuses.next()
      #expect(waiting == .resubscribing)
      #expect(waiting?.error?.closeCode == .goingAway)
      #expect(await channelStatuses.next() == .subscribing)
      #expect(await channelStatuses.next() == .subscribed)
      #expect(await channelEvents.next() == .resubscribed)
      #expect(joins.value == 2)

      await client.disconnect()
    }

    /// The server keeps the socket open and stops answering, as a suspended app finds it. The
    /// foreground probe reconnects after its 5 s deadline, and the 30 s backoff does not apply.
    @Test
    func foregroundProbeReconnectsWhenTheSocketStoppedAnswering() async throws {
      let server = try LoopbackWebSocketServer()
      let port = try server.start()
      defer { server.stop() }
      let answersHeartbeats = LockIsolated(true)
      let joins = script(server, answersHeartbeats: answersHeartbeats)

      let client = makeClient(port: port, reconnectBackoff: .steps([.seconds(30)]))
      let channel = await client.channel("room")
      try await channel.subscribe()
      #expect(joins.value == 1)

      var clientStatuses = await client.statusChanges().makeAsyncIterator()
      var channelStatuses = await channel.statusChanges().makeAsyncIterator()
      #expect(await clientStatuses.next() == .connected)
      #expect(await channelStatuses.next() == .subscribed)

      answersHeartbeats.setValue(false)
      await client.handleAppForeground()

      #expect(await clientStatuses.next() == .reconnecting)
      #expect(await clientStatuses.next() == .connecting)
      #expect(await clientStatuses.next() == .connected)
      #expect(await channelStatuses.next() == .resubscribing)
      #expect(await channelStatuses.next() == .subscribing)
      #expect(await channelStatuses.next() == .subscribed)
      #expect(joins.value == 2)

      await client.disconnect()
    }

    // MARK: - Helpers

    private func makeClient(
      port: UInt16,
      transport: URLSessionWebSocketTransport = URLSessionWebSocketTransport(),
      reconnectBackoff: BackoffPolicy = .fullJitter(base: .milliseconds(100), cap: .seconds(30))
    ) -> RealtimeClient {
      let configuration = RealtimeClient.Configuration(
        url: URL(string: "http://127.0.0.1:\(port)")!,
        heartbeatInterval: .seconds(30),
        requestTimeout: .seconds(10),
        observesAppLifecycle: false,
        monitorsNetworkPath: false
      )
      return RealtimeClient(
        configuration: configuration,
        transport: transport,
        http: HTTPClient(configuration: configuration.http, appending: []),
        clock: configuration.clock,
        reconnectBackoff: reconnectBackoff
      )
    }

    /// Scripts the server: confirms joins, acknowledges heartbeats and echoes broadcasts back
    /// to the client. Returns the number of joins received. While `answersHeartbeats` is
    /// `false`, the server ignores heartbeats.
    private func script(
      _ server: LoopbackWebSocketServer, answersHeartbeats: LockIsolated<Bool> = LockIsolated(true)
    ) -> LockIsolated<Int> {
      let joins = LockIsolated(0)
      server.onMessage = { data in
        let serializer = RealtimeSerializer()
        func send(_ reply: RealtimeMessage) {
          if let text = try? serializer.encodeText(reply) {
            server.send(text: text)
          }
        }

        if let text = String(data: data, encoding: .utf8),
          let message = try? serializer.decodeText(text)
        {
          switch message.event {
          case "phx_join":
            joins.withValue { $0 += 1 }
            send(
              RealtimeMessage(
                joinRef: message.joinRef, ref: message.ref, topic: message.topic,
                event: "phx_reply",
                payload: ["status": "ok", "response": ["postgres_changes": []]]
              )
            )
          case "heartbeat":
            guard answersHeartbeats.value else { break }
            send(
              RealtimeMessage(
                joinRef: nil, ref: message.ref, topic: "phoenix", event: "phx_reply",
                payload: ["status": "ok", "response": [:]]
              )
            )
          case "broadcast":
            send(
              RealtimeMessage(
                joinRef: nil, ref: nil, topic: message.topic, event: "broadcast",
                payload: message.payload
              )
            )
          default:
            break
          }
        } else if let push = Self.parseBroadcastPush(data) {
          send(
            RealtimeMessage(
              joinRef: nil, ref: nil, topic: push.topic, event: "broadcast",
              payload: [
                "type": "broadcast", "event": .string(push.event), "payload": .object(push.payload),
              ]
            )
          )
        }
      }
      return joins
    }

    /// Parses a client→server broadcast push with a JSON payload (binary kind 0x03). The
    /// production serializer only decodes the server→client kind, so the server side lives here.
    ///
    /// ```
    /// [kind:1][joinRef_len:1][ref_len:1][topic_len:1][event_len:1][meta_len:1][encoding:1]
    /// [joinRef][ref][topic][event][metadata][payload]
    /// ```
    private static func parseBroadcastPush(_ data: Data) -> (
      topic: String, event: String, payload: JSONObject
    )? {
      let header = Array(data.prefix(7))
      guard header.count == 7, header[0] == RealtimeSerializer.BinaryKind.userBroadcastPush.rawValue
      else {
        return nil
      }
      var index = data.startIndex + 7
      func field(_ length: UInt8) -> String {
        let end = index + Int(length)
        defer { index = end }
        return String(decoding: data[index..<end], as: UTF8.self)
      }
      _ = field(header[1])
      _ = field(header[2])
      let topic = field(header[3])
      let event = field(header[4])
      _ = field(header[5])
      guard let payload = try? JSONDecoder().decode(JSONObject.self, from: data[index...]) else {
        return nil
      }
      return (topic, event, payload)
    }
  }
#endif
