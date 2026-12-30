# ``Realtime``

Broadcast, presence and Postgres changes over one WebSocket, as async streams.

## Overview

``RealtimeClient`` owns the socket. Get it from `supabase.realtime`, or build one with
``RealtimeClient/init(configuration:)``. A ``RealtimeChannel`` is one topic on that socket. The
client is an actor that owns the state of every channel. A channel is a handle to that state,
so you `await` its reads and stream methods too (see <doc:Isolation>).

Every subscription is an `AsyncStream`. Open the streams, subscribe the channel, then iterate:

```swift
let channel = await supabase.channel("room:42")
let messages = await channel.broadcasts(event: "message")

do {
  try await channel.subscribe()
  for await message in messages {
    let chat = try message.decode(as: ChatMessage.self)
    print(chat.text)
  }
} catch {
  // A RealtimeError from subscribe() or decode(as:), or CancellationError.
}
await supabase.removeChannel(channel)
```

Streams never throw. A lost socket is a status, on ``RealtimeClient/statusChanges()``, and the
client reconnects and joins its channels again on its own. A channel that the server closes does
not join again; see <doc:ConnectionBehavior#When-the-server-closes-a-channel>. Calls with one
result, such as ``RealtimeChannel/subscribe()``, throw ``RealtimeError``. See <doc:HandlingErrors>.

## Topics

### Essentials

- <doc:Isolation>
- <doc:Lifetime>
- <doc:TypedPayloads>
- <doc:PostgresChanges>
- <doc:Presence>
- <doc:Auth>
- <doc:ConnectionBehavior>
- <doc:HighRateFeeds>
- <doc:PlatformNotes>
- <doc:CustomTransports>
- <doc:HandlingErrors>
- <doc:Standalone>

### Client

- ``RealtimeClient``
- ``RealtimeClient/Configuration``
- ``RealtimeServerLogLevel``

### Channels

- ``RealtimeChannel``
- ``RealtimeChannelConfiguration``

### Status

- ``RealtimeClientStatus``
- ``RealtimeChannelStatus``
- ``RealtimeChannelEvent``
- ``HeartbeatEvent``

### Broadcast

- ``BroadcastMessage``
- ``BroadcastPayload``
- ``BroadcastEvent``
- ``TypedBroadcastMessage``
- ``BroadcastPersistence``

### Postgres Changes

- ``PostgresChange``
- ``TypedPostgresChange``
- ``PostgresRow``
- ``PostgresColumn``
- ``PostgresChangeEvent``
- ``RealtimePostgresFilter``
- ``RealtimePostgresIsValue``
- ``RealtimePostgresFilterValue``

### Presence State

- ``PresenceState``
- ``PresenceEntry``
- ``PresenceChange``

### Errors

- ``RealtimeError``

### Transport

- ``WebSocketTransport``
- ``WebSocketConnection``
- ``WebSocketFrame``
- ``WebSocketEvent``
- ``WebSocketCloseCode``
- ``URLSessionWebSocketTransport``
