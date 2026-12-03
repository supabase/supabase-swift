# Custom Transports

Replace the WebSocket stack, pin certificates, or drive the client from a test.

## Overview

The client reaches the network only through ``WebSocketTransport``. Set
``RealtimeClient/Configuration/webSocketTransport`` to use your own; leave it `nil` for
``URLSessionWebSocketTransport``.

### Pinning certificates

You rarely need a new transport for TLS.
``URLSessionWebSocketTransport/init(configuration:delegate:allowsWatchOSConnections:)`` takes a `URLSessionDelegate` and
sends it the TLS challenges of every connection:

```swift
nonisolated final class PinningDelegate: NSObject, URLSessionDelegate {
  func urlSession(
    _ session: URLSession,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    guard let trust = challenge.protectionSpace.serverTrust, isPinned(trust) else {
      completionHandler(.cancelAuthenticationChallenge, nil)
      return
    }
    completionHandler(.useCredential, URLCredential(trust: trust))
  }
}

var configuration = RealtimeClient.Configuration(url: realtimeURL)
configuration.webSocketTransport = URLSessionWebSocketTransport(delegate: PinningDelegate())
```

`isPinned(_:)` is your check, for example a comparison of the leaf certificate's public key with
the one you ship. URLSession calls the delegate off the main actor, so in an app with default
main actor isolation the delegate and `isPinned(_:)` must be `nonisolated`.

The transport copies `configuration` into a new `URLSession` for each connection, so proxy and
timeout settings apply too.

> Important: On Linux and Android, ``URLSessionWebSocketTransport`` does not call the delegate.
> The connection uses the default TLS checks of the platform, and your pin is not applied. To pin
> certificates on these platforms, write a transport over a TLS stack that you control. See
> <doc:PlatformNotes>.

### Writing a transport

A transport opens one connection per call to
``WebSocketTransport/connect(to:headerFields:)``. The client holds one connection at a time.
Follow the contract in each requirement's documentation. In short:

- When the server answers the upgrade with an HTTP status, throw
  ``RealtimeError/upgradeFailed(status:underlyingError:)``. A 401, 403 or 404 stops the client;
  another status lets it try again. The error's kind follows the status, and its `response`
  carries it.
- When the transport cannot open the URL at all, such as an unsupported scheme, throw a
  ``RealtimeError`` of kind ``RealtimeError/Kind-swift.struct/invalidRequest``. This kind stops
  the client.
- For any other failure, such as a lost network, throw a ``RealtimeError`` of kind
  ``RealtimeError/Kind-swift.struct/transport``.
- Throw `CancellationError` when the task is cancelled during the handshake.
- ``WebSocketConnection/events`` yields every frame, then exactly one
  ``WebSocketEvent/closed(code:reason:)``, then finishes. A close is an event, never a thrown
  error.
- ``WebSocketConnection/send(_:)`` sends frames in call order.
- ``WebSocketConnection/close(code:reason:)`` starts the close and returns at once.
- Accept frames up to 5,000,000 bytes. See <doc:PlatformNotes>.

``WebSocketTransport`` and ``WebSocketConnection`` refine `Sendable`, so their conformances
cannot be isolated to the main actor. In an app with default main actor isolation, mark your
types `nonisolated`:

```swift
nonisolated struct NIOTransport: WebSocketTransport {
  func connect(to url: URL, headerFields: HTTPFields) async throws -> any WebSocketConnection {
    // Open the socket with your stack and wrap it.
  }
}
```

### Testing with a stub

The SDK does not ship a stub transport. A small one lets a test play the server: read what the
client sends, and push frames back.

```swift
actor StubConnection: WebSocketConnection {
  nonisolated let events: AsyncStream<WebSocketEvent>
  private nonisolated let continuation: AsyncStream<WebSocketEvent>.Continuation
  private(set) var sent: [WebSocketFrame] = []

  init() {
    (events, continuation) = AsyncStream.makeStream(of: WebSocketEvent.self)
  }

  func send(_ frame: WebSocketFrame) async throws {
    sent.append(frame)
  }

  nonisolated func close(code: WebSocketCloseCode, reason: String?) {
    continuation.yield(.closed(code: code, reason: reason))
    continuation.finish()
  }

  nonisolated func receive(_ text: String) {
    continuation.yield(.frame(.text(text)))
  }
}

nonisolated struct StubTransport: WebSocketTransport {
  let connection: StubConnection

  func connect(to url: URL, headerFields: HTTPFields) async throws -> any WebSocketConnection {
    connection
  }
}
```

The client speaks the Phoenix protocol, version 2.0.0: each text frame is a JSON array
`[join_ref, ref, topic, event, payload]`, and the topic has a `realtime:` prefix. To let
``RealtimeChannel/subscribe()`` return, read the `phx_join` frame from `sent` and reply with its
`join_ref` and `ref`:

```swift
connection.receive(
  #"["1","1","realtime:room","phx_reply",{"status":"ok","response":{"postgres_changes":[]}}]"#
)
```

Set ``RealtimeClient/Configuration/observesAppLifecycle`` and ``RealtimeClient/Configuration/monitorsNetworkPath``
to `false` in tests, so a real app notification or network change cannot reach your client. To
control the heartbeat timer and the reconnect waits, import Realtime with `@_spi(Testing)` and
pass a `TestClock` as `clock` in `RealtimeClient.Configuration`.
