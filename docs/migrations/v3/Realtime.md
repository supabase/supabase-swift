# Realtime v3 migration

This file covers the changes to the `Realtime` module from v2 to v3. See
[the v3 migration overview](../../../V3_MIGRATION.md) for steps that apply to every module.

## Start here

Most of this file is about presence, broadcast, and pushes. If your app only listens to Postgres
changes, read these parts first:

1. In "Silent changes": "A rejoin misses events", "`subscribe()` has no attempt limit", "A socket
   drop does not stop `subscribe()`", "A `subscribe()` that gives up leaves the channel
   `.failed`", "A removed channel is spent", "`removeChannel(_:)` also leaves a channel that is
   joining", and "A `postgresChanges` stream opened after `subscribe()` works".
2. [`RealtimeClient` is an actor, and channel reads are `async`](#realtimeclient-is-an-actor-and-channel-reads-are-async).
3. [Streams replace callbacks](#streams-replace-callbacks) and
   [Broadcast and Postgres change payloads](#broadcast-and-postgres-change-payloads).
4. [Keep Postgres changes state in sync](#keep-postgres-changes-state-in-sync), the full pattern.
5. [`RealtimeError` is a struct](#realtimeerror-is-a-struct).

Then fix what the compiler still reports with the
[Renames and type changes](#renames-and-type-changes) table.

## Silent changes

Changes that still compile but behave differently. Check each one by hand.

- **Errors are `RealtimeError`.** `subscribeWithError()`, `httpSend` and connection failures now
  throw a public `RealtimeError` with a `kind`. Code that compared `localizedDescription` or
  checked an `NSError` domain stops matching. Search for those checks and match on `kind`
  instead (see [`RealtimeError` is a struct](#realtimeerror-is-a-struct)).
- **A payload that does not encode throws `RealtimeError`.** `broadcast(event:payload:)`,
  `track(_:)` and `httpSend(event:payload:)` throw a `RealtimeError` of kind `.invalidRequest`
  when the payload does not encode as JSON (or, for `broadcast` and `track`, as a JSON object).
  The cause is in `underlyingError`, and nothing is sent. Search for `as EncodingError` and
  `as DecodingError` near those calls.
- **Cancellation throws `CancellationError`.** A cancelled `httpSend` used to throw
  `URLError(.cancelled)`. Search for `URLError` near `httpSend` and catch `CancellationError`.
- **`httpSend` sends the configured headers.** It sends `Configuration.headers` (and, under
  `SupabaseClient`, the global headers), including `X-Client-Info`, with `Content-Type` and
  `Authorization` set on top. v2 sent only `Content-Type`, `apikey` and `Authorization`. A proxy
  or server rule that keys on those headers now sees them on REST broadcasts too.
- **`httpSend` works without an access token.** v2 threw "Access token is required for
  httpSend()" when it had no token. Now it sends the request with `apikey` only, which the server
  accepts on a public channel. A private channel still needs a token. Search for that message
  near `httpSend`.
- **Reconnect waits are shorter and spread out.** The n-th reconnect now waits a random duration
  in `0...min(30 s, 1 s · 2^(n-1))`, and you cannot change it. v2 started from 7 s and waited in
  the upper half of that range. Code that relied on a minimum wait before a reconnect must not.
- **Reconnect stops on a refused upgrade.** A reconnect attempt that the server refuses with HTTP
  401, 403 or 404 ends in `.disconnected` instead of retrying forever. Fix the key or token, then
  call `connect()` again.
- **A rejoin misses events.** After a socket drop, a `disconnect()` and `connect()`, a server
  error on the channel, or a new `postgresChanges` stream, the channel joins again on its own and
  `events()` emits `.resubscribed`. The server does not replay the changes it sent while the
  channel was away. An app that builds state from Postgres changes must load that state again on
  `.resubscribed`. See
  [Keep Postgres changes state in sync](#keep-postgres-changes-state-in-sync).
- **`subscribe()` has no attempt limit.** It retries until the join succeeds, fails for good, or
  its task is cancelled. After a timeout or a transient server error it rejoins after 1, 2 and
  5 s, then every 10 s. After a rate limit it waits 30 s. An expired token gets one rejoin at once
  with a fresh token from the `accessToken` callback. A join the server refuses for good (for
  example `Unauthorized` from an RLS policy) or a refused upgrade (HTTP 401, 403 or 404) throws at
  once instead of after about a minute. To bound the wait, cancel the task. Search for
  `maxRetryAttempts` and `maxRetryAttemptsReached`.
- **`subscribe()` without a connection throws when `connectsOnSubscribe` is off.** It throws
  `RealtimeError` with `kind == .notConnected` at once instead of retrying. Call `connect()` first.
  While the client is connecting or reconnecting after a drop, `subscribe()` still waits for it.
- **`disconnect()` stops a `subscribe()` in flight.** The call throws `RealtimeError` with
  `kind == .notConnected` instead of connecting again. Call `connect()`, then subscribe again.
- **The next `connect()` rejoins the channels that `disconnect()` stopped.** v2 left them
  `.subscribed`, so a later `subscribe()` did nothing and the channel got no events. Now they
  report `.subscribing` and stay registered, and the next `connect()` joins them again, as
  supabase-js and Flutter do. The join emits `.resubscribed` on `events()`. A `subscribe()` call
  after `connect()` is not needed, but it still works: it waits for that join. To keep a channel
  from joining again, call `unsubscribe()` or `removeChannel(_:)`. Search for `connect()` calls
  that follow a `disconnect()`.
- **A socket drop does not stop `subscribe()`.** A subscribed channel reports `.subscribing`
  until it joins again, with no `.unsubscribed` step, and a `subscribe()` in flight waits for the
  reconnect. After a server close with a code from 4000 to 4999 the client does not reconnect:
  a waiting `subscribe()` throws the close error and the channel becomes `.failed`, and a
  subscribed channel stays `.subscribing` until you call `connect()`. Search for
  `.unsubscribed` in code that reads `statusChanges()`.
- **A server error on a channel (`phx_error`) rejoins it.** A subscribed channel goes to
  `.resubscribing` with `RealtimeError.Kind.channelError` and joins again after 1, 2 and 5 s,
  then every 10 s, as supabase-js does. It does not become `.unsubscribed`. The rejoin emits
  `.resubscribed` on `events()`. Pushes that wait for a reply throw `.channelError`. During a
  join, a `phx_error` counts as a failed attempt, so `subscribe()` keeps waiting instead of
  throwing `.channelClosedByServer`. Remove code that calls `subscribe()` again after the
  status becomes `.unsubscribed`.
- **Cancelling `subscribe()` stops only that call.** While another `subscribe()` call waits for
  the same channel, the join goes on for it. When the last waiting call is cancelled before the
  join is confirmed, a first join rolls back to `.unsubscribed`, and leaves the topic if a join
  went out. A rejoin that the SDK started, for example after a drop or a `disconnect()`, goes on.
  v2 stopped the join for every caller when the first one was cancelled. A call from a
  task that is already cancelled throws `CancellationError` and sends nothing. Search for
  `subscribe()` calls in tasks that you cancel.
- **`unsubscribe()` keeps the channel.** The channel stays in `channels` with its streams open,
  and `subscribe()` joins again on the same instance. v2 dropped the channel from the client
  when the server confirmed the leave. Only `removeChannel(_:)`, or the server closing the
  channel with `phx_close`, ends the streams. Search for `unsubscribe()`.
- **A removed channel is spent.** After `removeChannel(_:)`, `subscribe()`, `broadcast`,
  `track`, `untrack` and `httpSend` throw `RealtimeError` with `kind == .channelRemoved`, and a
  `subscribe()` in flight throws it too. A channel the server closes with `phx_close` is spent
  the same way; a `subscribe()` in flight then throws `.channelClosedByServer`. When the server
  shuts the channel down for a reason, such as the project's messages-per-second limit,
  `statusChanges()` emits `.failed` with `kind == .channelClosed` and the server's reason in
  `message` as its last status, and a waiting `subscribe()` or push throws that error. v2 went
  to `.unsubscribed` with no reason. Once spent, `unsubscribe()`
  returns at once. `await channel.status` reads `.unsubscribed` and `await channel.presenceState`
  is empty. A new stream, including `statusChanges()` and
  `presenceStates()`, ends at once without a replay. Get a new channel from
  `channel(_:configure:)`. Search for `removeChannel(`.
- **`removeChannel(_:)` also leaves a channel that is joining.** v2 left only a subscribed
  channel. The call returns when the leave ends. A new channel for the same topic can subscribe
  at once, while that leave runs. The client routes the join and leave replies and the close and
  error frames by their join reference, so the old channel's leave never ends the new channel's
  join. Broadcast and Postgres changes frames go to the live channel of the topic, so the new
  channel can get a change that the old join was sent just before its leave. A second `removeChannel(_:)` for the
  same channel, made while the first runs, returns at once. A random topic per start, which v2
  apps used to get a fresh channel, is no longer needed. Search for `removeChannel(` followed by
  `channel(` for the same topic. If two starts of your code can overlap, see
  [Keep Postgres changes state in sync](#keep-postgres-changes-state-in-sync).
- **Channel actions need a live client.** A channel holds its client weakly. After the
  `RealtimeClient` is released, `subscribe()`, `broadcast`, `track`, `untrack` and `httpSend`
  throw `RealtimeError` with `kind == .notConnected`, and
  `unsubscribe()` returns at once. `await channel.status` reads `.unsubscribed`,
  `await channel.presenceState` is empty, and a new stream ends at once. This check comes first:
  a removed channel whose client was released throws `.notConnected`, not `.channelRemoved`.
  Keep the client, or the `SupabaseClient`, alive while you use its channels. Search for `RealtimeClient(` and
  `SupabaseClient(` in local scopes.
- **Pushes need a subscribed channel.** `broadcast`, `track` and `untrack` throw `RealtimeError`
  with `kind == .notSubscribed` when the channel is not `.subscribed`, also while the socket
  reconnects. Nothing is queued to send later. v2 sent `track` with only a reported issue, and
  queued frames while the socket was down. Wait for `.subscribed` in `statusChanges()` first.
  Search for `broadcast(`, `track(` and `untrack(`.
- **`channel(_:configure:)` does not cancel a scheduled disconnect.** When
  `disconnectOnEmptyChannelsAfter` scheduled a disconnect after the last channel was removed,
  only the first `subscribe()` cancels it. v2 cancelled it when `channel(_:)` made a channel.
  Search for `disconnectOnEmptyChannelsAfter`.
- **`connect()` during a reconnect tries at once.** It no longer waits for the automatic
  reconnect to finish. If that attempt fails, `connect()` throws and the automatic reconnect
  carries on.
- **The client reports `.reconnecting` while it waits to reconnect.** v2 reported
  `.connecting` for the whole reconnect. Code that waits for `.connecting` after a drop must
  also accept `.reconnecting`.
- **A `subscribe()` that gives up leaves the channel `.failed`.** v2 moved it back to
  `.unsubscribed`. A server close during the join also ends in `.failed`. An automatic rejoin
  that the server refuses for good ends in `.failed` the same way, with no `subscribe()` call to
  throw. A first join that its caller cancels, or that `disconnect()` stops, still ends in
  `.unsubscribed`. See [Keep Postgres changes state in sync](#keep-postgres-changes-state-in-sync)
  for how to handle `.failed`.
- **`SupabaseClient` uses the global logger and HTTP settings for Realtime.**
  `SupabaseClient.Configuration.Realtime` has no `logger` or `http`. Realtime uses
  `Configuration.Global.logger` and `Configuration.Global.http`. See
  [One `http` and one `logger`](../../../V3_MIGRATION.md#one-http-and-one-logger-for-every-sub-client)
  to filter or change one sub-client only.
- **The WebSocket shares the global session's delegate, not the session.** With no
  `webSocketTransport`, when the HTTP settings use a `URLSessionTransport` whose session has a
  delegate, `SupabaseClient` builds the WebSocket from that session's configuration (without its
  `httpAdditionalHeaders`) and delegate, so certificate pinning covers the upgrade. The delegate
  runs on that session's `delegateQueue`. A session with no delegate gives the default transport,
  as before. A custom `ClientTransport` hides its session: Realtime logs a warning and uses the
  default transport. Then pass a transport yourself (see [`session:` is replaced by
  `webSocketTransport:`](#session-is-replaced-by-websockettransport)).
- **The `accessToken` callback is called less often, and before the token expires.** The client
  calls it at most once every 10 seconds; `setAuth()` inside that window keeps the current
  token. Channel joins no longer call it every time. `httpSend` still calls it for every request;
  if it throws, `httpSend` throws a `RealtimeError` of kind `.accessToken`. While connected, it
  also calls it one minute before a JWT's `exp`. A `nil` result still means no signed-in user:
  the client clears the stored token, a later join carries no token, and `httpSend` sends only
  `apikey`, without an `Authorization` header from `headers`. Joined channels now get the
  `apikey` value instead of a `null` token; the server ignores an `sb_` key there, so with one a
  joined channel keeps the old token until it rejoins or the token expires. A callback that throws or times out keeps the current
  token, and `setAuth()` without a callback no longer clears the stored token. The callback runs
  in a task of its own with the client's `requestTimeout`, so cancelling a `subscribe()` no
  longer cancels it. Search for `setAuth()` calls that expect the callback to
  run every time.
- **`topic` has no `realtime:` prefix.** `channel.topic` is the name you pass to `channel(_:)`.
  Search for `"realtime:"` in code that reads or compares topics.
- **Broadcast events match exactly.** v2 matched event names without regard to case;
  `broadcasts(event: "ping")` no longer receives `"Ping"`. `"*"` still receives every event.
  Search for `broadcasts(event:` and check the case of each name.
- **A `postgresChanges` stream opened after `subscribe()` works.** The channel leaves and joins
  again with the new binding: it reports `.subscribing` until the server confirms, then
  `events()` emits `.resubscribed`. v2 reported an issue and dropped the callback.
- **`channel(_:configure:)` keeps the first configuration.** A second call for a topic with a
  different configuration reports an issue and returns the existing channel unchanged. Remove
  the channel first to change its configuration.
- **Payload decode errors are `RealtimeError`.** `BroadcastMessage.decode(as:)`,
  `PostgresRow.decode(as:)` and `TypedPostgresChange.row()` throw `RealtimeError` with
  `kind == .decoding`; the `DecodingError` is in `underlyingError`. A `catch let error as
  DecodingError` around payload decoding stops matching. Search for it and match on `kind`.

## Renames and type changes

| v2 | v3 |
| --- | --- |
| `import RealtimeV2` | `import Realtime` |
| `RealtimeClient`, `RealtimeChannel`, `Presence` (v1 API) | `RealtimeClient` (an actor, see below), `RealtimeChannel`, `PresenceEntry` |
| `RealtimeClientV2`, `RealtimeChannelV2` | `RealtimeClient`, `RealtimeChannel` |
| `RealtimeClientV2.subscriptions`, `channels` (`[String: RealtimeChannelV2]`) | `await RealtimeClient.channels` (`[RealtimeChannel]`, order not specified) |
| `RealtimeClientV2.push(_:)` | removed; use `RealtimeChannel.broadcast` |
| `RealtimeClientV2.Configuration`, `RealtimeClientOptions` | `RealtimeClient.Configuration`, which holds `url` |
| `SupabaseClientOptions(realtime: RealtimeClientOptions)` | `SupabaseClient.Configuration.Realtime`; no `accessToken` (`SupabaseClient` sends the Auth token) |
| `RealtimeClientV2.init(config:)`, `RealtimeClient(url:options:)` | `RealtimeClient(configuration:)` |
| `RealtimeClientV2.addChannel(_:)` | removed; the client tracks channels |
| `RealtimeClientV2.Status` | `RealtimeClientStatus`, with values (see below) |
| `RealtimeClientV2.connect()` | `connect() async throws` |
| `RealtimeClientV2.disconnect()` | `disconnect() async` |
| `RealtimeClientV2.status`, `statusChange`, `onStatusChange(_:)` | `await status`, `await statusChanges()` |
| `RealtimeClientV2.heartbeat`, `onHeartbeat(_:)`, `HeartbeatStatus` | `await heartbeats()`, `HeartbeatEvent` |
| `RealtimeChannelV2.Status` | `RealtimeChannelStatus`, with values (see below) |
| `RealtimeChannelV2.Subscription`, `RealtimeSubscription`, `ObservationToken` | removed; cancel the task that reads the stream |
| `RealtimeChannelV2.subscribe()`, `subscribeWithError()` | `subscribe() async throws` |
| `RealtimeChannelV2.updateAuth(jwt:)` | `RealtimeClient.setAuth(_:)` |
| `RealtimeChannelV2.status`, `statusChange`, `onStatusChange(_:)` | `await status`, `await statusChanges()` |
| `onBroadcast(event:callback:)`, `broadcastStream(event:)`, `broadcast(event:) -> AsyncStream` | `await broadcasts(event:)`, which yields `BroadcastMessage` (see below) |
| `broadcastDataStream(event:)` | `await broadcasts(event:)`; the bytes are in `payload` as `.binary(Data)` |
| `onPostgresChange(_:...)`, `postgresChange(_:schema:table:filter: String?)` | `await postgresChanges(event:schema:table:filter:select:)` or `await postgresChanges(of:event:schema:table:filter:select:decoder:)` (see below) |
| `onPresenceChange(_:)`, `presenceChange()` | `await presenceChanges()`, `await presenceStates()` (see [Presence](#presence)) |
| `PresenceV2`, `PresenceV2.state`, `decodeState(as:decoder:)` | `PresenceEntry`, `payload`, `decode(as:decoder:)` |
| `PresenceAction`, `decodeJoins(as:ignoreOtherTypes:decoder:)`, `decodeLeaves(...)` | `PresenceChange`; decode each `PresenceEntry` |
| `PresenceAction.rawMessage` | removed; the change holds the decoded entries only |
| `onSystem(callback:)`, `system()` | `await events()`, which emits `RealtimeChannelEvent` |
| `channel(_:options:)` (`RealtimeClientV2`, `SupabaseClient`), `RealtimeChannelConfig` | `await channel(_:configure:)`, `RealtimeChannelConfiguration` (see below) |
| `broadcast.acknowledgeBroadcasts`, `.receiveOwnBroadcasts`, `.replicationReady` | `broadcast.acknowledgesMessages`, `.receivesOwnMessages`, `.waitsForReplication` |
| `ReplayOption(since: Int, limit:)` (milliseconds) | `RealtimeChannelConfiguration.Broadcast.Replay(since: Date, limit:)` |
| `presence.key` (`""` for none) | `presence.key: String?` (`nil` for none) |
| `broadcast(event:message:)` (`async`) | `broadcast(event:payload:persist:encoder:) async throws`; waits for the server reply when `broadcast.acknowledgesMessages` is on |
| `broadcast(event:data:)` (`async`) | `async throws` |
| `httpSend(event:message:timeout:)` | `httpSend(event:payload:persist:timeout:encoder:)` |
| `RealtimePostgresFilterValue.rawValue` | `realtimeFilterValue` |
| `track(_:)`, `track(state: JSONObject)`, `untrack()` | `track(_:encoder:)` (a `JSONObject` is `Encodable`), `untrack()`; both `async throws` and always wait for the server reply |
| `RealtimeMessageV2`, `PushStatus` | removed; the client builds and reads the protocol messages, and a push throws `RealtimeError` (see [Pushes throw](#pushes-throw-instead-of-returning-a-status)) |
| `RealtimeClientOptions.headers: [String: String]` | `RealtimeClient.Configuration.headers: HTTPFields`, for example `[.apikey: key]` |
| `RealtimeClientOptions(fetch:)` | `RealtimeClient.Configuration(url:http:)` |
| `RealtimeClientOptions(logger: (any SupabaseLogger)?)` | `logger: Logging.Logger`, defaults to a logger labeled `io.supabase.realtime` |
| `RealtimeClientOptions(vsn:)`, `RealtimeProtocolVersion` | removed; protocol 2.0.0 always |
| `RealtimeClientOptions(timeoutInterval:)` | `requestTimeout:` |
| `RealtimeClientOptions.handleAppLifecycle`, `defaultHandleAppLifecycle` | `observesAppLifecycle`, `defaultObservesAppLifecycle`, on `RealtimeClient.Configuration` and `SupabaseClient.Configuration.Realtime` |
| `heartbeatInterval:`, `disconnectOnEmptyChannelsAfter:` (`TimeInterval`) | same names, `Duration` |
| `RealtimeClientOptions(reconnectDelay:)`, `defaultReconnectDelay` | removed; the reconnect wait is internal (see [Silent changes](#silent-changes)) |
| `RealtimeClientOptions(disconnectOnSessionLoss:)`, `defaultDisconnectOnSessionLoss` | removed; nothing read them |
| `RealtimeClientOptions(logLevel:)`, `LogLevel`, `.warn` | `serverLogLevel:`, `RealtimeServerLogLevel`, `.warning` |
| `RealtimeClientOptions(session:)` | `webSocketTransport:` (see below) |
| `RealtimeClientOptions(maxRetryAttempts:)`, `defaultMaxRetryAttempts` | removed; `subscribe()` has no attempt limit |
| `defaultTimeoutInterval` | `defaultRequestTimeout` |
| `defaultHeartbeatInterval`, `defaultDisconnectOnEmptyChannelsAfter` (`TimeInterval`) | same names, `Duration` |
| `httpSend(...timeout: TimeInterval?)` | `httpSend(...timeout: Duration?)` |
| `InsertAction`, `UpdateAction`, `DeleteAction`, `AnyAction`, `PostgresAction` | `PostgresChange`; check `kind` |
| `PostgresAction.record`, `.oldRecord` (`[String: AnyJSON]`) | `PostgresChange.record`, `.oldRecord` (`PostgresRow?`); read a column with `row["id"]` or all with `.values` |
| `HasRecord.decodeRecord(as:decoder:)`, `HasOldRecord.decodeOldRecord(as:decoder:)` | `PostgresRow.decode(as:decoder:)`, or `TypedPostgresChange.row()` |
| `PostgresAction.rawMessage`, `HasRawMessage` | removed |
| `Column` | `PostgresColumn` |
| `ReplayOption`, `BroadcastJoinConfig`, `PresenceJoinConfig` | removed; set the options on `RealtimeChannelConfiguration` |

A `switch` over `RealtimeServerLogLevel` needs a `default:` case. `init(rawValue:)` is no longer
failable, so drop `if let` around it and `!= nil` checks on it, which are now always `true`.

Remove `vsn:`. The client always uses protocol 2.0.0, so the server must be Realtime v2.63.0 or
later. Upgrade a self-hosted Realtime before you upgrade the SDK.

The v1 API is removed. See
[the RealtimeV2 migration guide in v2.55.4](https://github.com/supabase/supabase-swift/blob/v2.55.4/docs/migrations/RealtimeV2%20Migration%20Guide.md)
to move from v1 to the v2 API first, then apply this guide.

## `RealtimeClient` is an actor, and channel reads are `async`

`RealtimeClient` is now an actor that owns the state of the connection and of every channel.
`disconnect(code:reason:)` is `async`, and `connect()` throws when the socket cannot be opened.
Its `code` is a `WebSocketCloseCode?`, the type a custom `WebSocketConnection` closes with. An integer
literal still compiles (`disconnect(code: 4000)`); an `Int` variable needs
`WebSocketCloseCode(rawValue:)`.
Every read and every stream method is `async` too:

- On the client and on `SupabaseClient`: `channel(_:configure:)`, `channels`, and on the client
  `status`, `statusChanges()` and `heartbeats()`.
- On `RealtimeChannel`: `status`, `presenceState`, `statusChanges()`, `events()`,
  `broadcasts(...)`, `postgresChanges(...)`, `presenceChanges()` and `presenceStates()`.

A stream is registered when its call returns, so it sees every event that an action you start
next causes. The `configure:` closure of `channel(_:configure:)` is not `@Sendable`: it runs in
the caller's isolation. `topic`, `configuration`, `==` and `hash` stay synchronous.
`subscribe()`, `unsubscribe()`, the pushes and `httpSend` stay `async`. Two channels are equal
only when they are the same instance. The client keeps one per topic.

`RealtimeChannel` is a `Sendable` class and a handle: the client owns its state. After
`removeChannel(_:)`, or after the server closes the channel, the handle is spent (see
[Silent changes](#silent-changes)). A new channel for the same topic is a new handle, and it
subscribes at once.

```swift
// v2
let channel = supabase.channel("room:lobby") { $0.broadcast.receiveOwnBroadcasts = true }
let messages = channel.broadcastStream(event: "message")
try await channel.subscribeWithError()
if channel.status == .subscribed { showOnline() }
try await channel.broadcast(event: "message", message: ["text": "hi"])
supabase.realtimeV2.disconnect()
// v3
let channel = await supabase.channel("room:lobby") { $0.broadcast.receivesOwnMessages = true }
let messages = await channel.broadcasts(event: "message")
try await channel.subscribe()
if await channel.status.isSubscribed { showOnline() }
try await channel.broadcast(event: "message", payload: ["text": "hi"])
for await message in messages { print(message.payload) }
await supabase.realtime.disconnect()
```

There is no synchronous read of a status. A SwiftUI view mirrors it with `statusChanges()` in a
`.task`. The stream first emits the status at that moment, and the task ends with the view.

```swift
struct RoomView: View {
  let channel: RealtimeChannel
  @State private var status: RealtimeChannelStatus = .unsubscribed

  var body: some View {
    Text(status.isSubscribed ? "Online" : "Offline")
      .task {
        for await status in await channel.statusChanges() {
          self.status = status
        }
      }
  }
}
```

## Channel options are `RealtimeChannelConfiguration`

Set the options in the `configure:` closure. The broadcast flags drop the `Broadcasts` suffix,
a replay window takes a `Date`, and `postgresChanges` holds the new `waitsForSubscription` and
`subscriptionTimeout` options. `channel.configuration` reads the options back.

```swift
// v2
let channel = supabase.channel("room") {
  $0.isPrivate = true
  $0.broadcast.receiveOwnBroadcasts = true
  $0.broadcast.replay = ReplayOption(since: 1_700_000_000_000, limit: 10)
}
// v3
let channel = await supabase.channel("room") {
  $0.isPrivate = true
  $0.broadcast.receivesOwnMessages = true
  $0.broadcast.replay = .init(since: Date(timeIntervalSince1970: 1_700_000_000), limit: 10)
}
```

## Status enums carry the reason

`RealtimeClientStatus` and `RealtimeChannelStatus` are still enums, but their cases carry the
attempt number, the wait before the next attempt, and the error. They are not `Equatable`: use
`isConnected`, `isSubscribed` and `error`, or match a case. `heartbeats()` emits
`HeartbeatEvent`: `.sent`, `.acknowledged(latency:)` and `.timedOut`. Any reply acknowledges a
heartbeat, so there is no `.error` event. Like every event stream, `heartbeats()` emits only the
heartbeats after the call and never replays an earlier one. `HeartbeatEvent` and
`RealtimeChannelEvent` are `Hashable`.

```swift
// v2
for await status in client.statusChange where status == .connected {
  break
}
for await message in channel.system() where message.payload["extension"] == "postgres_changes" {
  break
}
// v3
for await status in await client.statusChanges() where status.isConnected {
  break
}
for await event in await channel.events() where event == .postgresChangesReady {
  break
}
```

`events()` also emits `.resubscribed` when a channel joins again after a reconnect or to add a
Postgres changes binding. Events sent while it was away are missed, so reload any state built
from them. With `broadcast.waitsForReplication` on, it emits `.replicationReady` or
`.replicationFailed(_:)` in place of the `system` message with `"extension": "system"`. That
error announces a shutdown, so any shutdown before `.replicationReady` emits
`.replicationFailed(_:)` with its reason. Read the reason of a later shutdown from the last
status of `statusChanges()`, `.failed`, not from `events()`.

## Keep Postgres changes state in sync

An app that builds state from Postgres changes follows four steps:

1. Open the `postgresChanges` streams, `events()`, and `statusChanges()`.
2. Call `subscribe()`.
3. Load the state.
4. Load it again each time `events()` emits `.resubscribed`, because the changes sent while the
   channel was away are lost.

```swift
// v3
func sync() async throws {
  // subscribe() returns only when the Postgres changes bindings are live, so no write falls
  // between the load and the first change. The topic belongs to this sync: a channel that
  // other code makes first for it keeps its own configuration.
  let channel = await supabase.channel("todos-sync") { config in
    config.postgresChanges.waitsForSubscription = true
  }
  let changes = await channel.postgresChanges(of: Todo.self, table: "todos")
  let events = await channel.events()
  let statuses = await channel.statusChanges()
  do {
    try await channel.subscribe()
    try await store.load()
    // The streams buffer what came during the first load, so the loads run one at a time.
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        for await change in changes { await store.apply(change) }
      }
      group.addTask {
        for await event in events {
          switch event {
          case .resubscribed: try await store.load()
          // The channel stays subscribed, but no change comes. End the sync.
          case .postgresChangesFailed(let reason): throw SyncError.postgresChanges(reason)
          default: break
          }
        }
      }
      group.addTask {
        for await status in statuses {
          if case .failed(let error) = status { throw error }
        }
      }
      // next() rethrows the first error at once, and leaving the group cancels the other
      // tasks. A task that ends without an error, such as a stream of a closed channel, does
      // not end the sync, so a later status failure still reaches the caller.
      while try await group.next() != nil {}
    }
    // Every stream ended without an error: the server closed the channel with no reason.
    try Task.checkCancellation()
    throw SyncError.channelClosed
  } catch {
    await supabase.removeChannel(channel)
    throw error
  }
}
```

A failed join, a failed load, a failed Postgres changes setup, a channel that becomes `.failed`,
and a channel that the server closes end the sync, remove the channel, and reach the caller.

Changes and loads overlap, so the store must reconcile them:

- A change can be in both a snapshot and the stream. Make `apply(_:)` idempotent: write inserts
  and updates as upserts by row ID, and ignore a delete for a row that is not there.
- A change and a load can arrive in either order. Keep the newest version of each row. Order
  them by a value that both the snapshot rows and the changes carry and that the database sets,
  such as a version column that a trigger fills from one sequence for the whole table. A shared
  sequence keeps growing when a row is deleted and inserted again with the same ID; a counter
  per row starts again and can lose to the tombstone. Do not compare clock times that the app
  writes. If the rows have no such value, the store must define its own order.
- A delete leaves no row to compare, so a reload that omits a deleted row cannot stop an older
  buffered insert from bringing it back. Keep the tombstone in the database: delete rows softly,
  with a `deleted` flag and the same version column, and make the reload return those rows too.
  A tombstone that only the store keeps does not cover a delete made while the channel was
  away.
- A reload can finish after a change that it does not contain. Count the changes that
  `apply(_:)` makes, and load again when the count moved while `load()` ran.

### A channel that becomes `.failed`

The client already retries every join failure that a retry can fix: timeouts, transient server
errors, rate limits, socket drops, and one expired token. So `.failed` means that the same join
will fail again. Do not call `subscribe()` again in a loop. Fix the cause, then start the sync
again:

- `.unauthorized`: the token or an RLS policy refused the join. Start the sync again when the
  session changes, from the code that already observes auth, such as a `.task(id:)` keyed on
  `auth.session?.accessToken`. `SupabaseClient` passes a new token to Realtime in a task of its
  own, so call `await supabase.realtime.setAuth(session.accessToken)` first to make the join
  use it. If the policy still refuses the user, the sync fails again and waits for the next
  session change, so it does not loop.
- `.channelClosed`: the server shut the channel down, for example on the messages-per-second
  limit. Start again later; the sync makes a new channel.
- `.decoding`, `.invalidRequest`, and other kinds: a bug or a configuration problem. Report it.

### Two starts that overlap

`channel(_:configure:)` returns the same channel for a topic until you remove it. So when two
starts of your sync overlap, for example on a network change and a scene-phase change at once,
they can share one channel, and the `removeChannel(_:)` of one ends the streams of the other.
The SDK side is safe: a new channel for a topic can subscribe while the old one leaves (see
"`removeChannel(_:)` also leaves a channel that is joining"). Keep one sync at a time in your
code. Cancel the running sync and wait for it to end before the next one starts:

```swift
// v3
@MainActor func restartSync() {
  let previous = syncTask
  previous?.cancel()
  syncTask = Task {
    await previous?.value
    do {
      try await sync()
    } catch is CancellationError {
      // A restart cancelled this sync. That is not a failure.
    } catch {
      report(error)
    }
  }
}
```

With this, a fixed topic is enough. You do not need a random topic for each start.

## Streams replace callbacks

The `on*` callback methods and `RealtimeSubscription` tokens are removed. Read the matching
`AsyncStream` instead. Cancel the task that reads it to stop listening. Removing the channel
ends every stream; `unsubscribe()` does not.

```swift
// v2
let subscription = channel.onBroadcast(event: "message") { payload in
  print(payload)
}
defer { subscription.cancel() }
// v3
let task = Task {
  for await message in await channel.broadcasts(event: "message") {
    print(message.payload)
  }
}
defer { task.cancel() }
```

Open `presenceChanges` and `presenceStates` streams before `subscribe()`. They shape the join
request. Opening one after the join reports an issue and returns an empty stream. A
`postgresChanges` stream opened after the join makes the channel leave and join again with the
new binding; the channel emits `.resubscribed` when the new join is confirmed. Presence is sent to
the server only when a `presenceChanges()` or `presenceStates()` stream is open.

## Broadcast and Postgres change payloads

A broadcast is a `BroadcastMessage` with the `event`, the `payload` the sender sent (`.json` or
`.binary`), and the server's `id` and `isReplayed` for database broadcasts. It no longer holds the
whole `{event, payload, type, meta}` envelope. A Postgres change is one `PostgresChange` with a
`kind`. `postgresChanges(of:)` binds the change to a row type: `row()` decodes the record when you
call it, so a row that does not decode never ends the stream. `oldRecord` stays untyped, because
without `REPLICA IDENTITY FULL` it holds only the primary key. `kind` keeps change types the SDK
has no member for, so a `switch` needs a `default:` case.

```swift
// v2
for await message in channel.broadcastStream(event: "cursor") {
  let cursor = try message["payload"]?.decode(as: Cursor.self)
}
for await action in channel.postgresChange(AnyAction.self, table: "todos") {
  switch action {
  case .insert(let insert): todos.append(try insert.decodeRecord(as: Todo.self, decoder: decoder))
  case .update(let update): todos.replace(try update.decodeRecord(as: Todo.self, decoder: decoder))
  case .delete(let delete): todos.remove(id: delete.oldRecord["id"]?.intValue)
  }
}
// v3
for await message in await channel.broadcasts(event: "cursor") {
  let cursor = try message.decode(as: Cursor.self)
}
for await change in await channel.postgresChanges(of: Todo.self, table: "todos") {
  switch change.kind {
  case .insert: todos.append(try change.row())
  case .update: todos.replace(try change.row())
  case .delete: todos.remove(id: change.oldRecord?["id"]?.intValue)
  default: break
  }
}
```

## Pushes throw instead of returning a status

`broadcast(event:payload:persist:encoder:)`, `broadcast(event:data:persist:)`, `track(_:encoder:)` and `untrack()` are
`async throws`. The broadcasts return once the frame is queued for the socket; `disconnect()`
still writes the frames queued before it, up to the client's `requestTimeout`. When
`broadcast.acknowledgesMessages` is on, the broadcasts wait for the server reply first. `track` and
`untrack` always wait for the reply. The reply becomes the result of the call:

- The server acknowledged the push: the call returns.
- No reply came within the client's `requestTimeout`: the call throws `RealtimeError` with
  `kind == .timeout`.
- The server rejected the push: the call throws `RealtimeError` with the server's reason in
  `message`, `kind == .payloadTooLarge` for an oversized payload and `.server` otherwise, and
  `code` set when the reason starts with a code.
- The channel left or the socket closed while waiting: `kind == .notSubscribed` or
  `.notConnected`.
- The server closed the channel while waiting: `kind == .channelClosedByServer`, or
  `.channelClosed` with the server's reason when it shut the channel down.

Wrap the call in a `Task` to send without waiting. Cancelling that task stops the wait and
throws `CancellationError`; the frame itself is not recalled.

```swift
// v2
try await channel.broadcast(event: "ping", message: ["n": 1])
// v3
do {
  try await channel.broadcast(event: "ping", payload: ["n": 1])
} catch let error as RealtimeError where error.kind == .timeout {
  // no acknowledgement in time
}
```

A WebSocket `broadcast` on a channel that is not subscribed no longer falls back to the REST
endpoint. It throws `kind == .notSubscribed`. Use `httpSend` to broadcast without a
subscription.

## Presence

`presenceChanges()` yields a `PresenceChange` per sync: the entries that joined and left, as
lists by presence key, so a user on two devices has two entries. `presenceStates()` yields the
whole state after every sync that changes it, and `await presenceState` reads it. To show who is
online, decode the state instead of applying joins and leaves yourself.

```swift
// v2
let presence = channel.presenceChange()
try await channel.subscribeWithError()
try await channel.track(UserStatus(name: "ana"))
for await action in presence {
  let joined = try action.decodeJoins(as: UserStatus.self)
  let left = try action.decodeLeaves(as: UserStatus.self)
}
// v3
let states = await channel.presenceStates()
try await channel.subscribe()
try await channel.track(UserStatus(name: "ana"))
for await state in states {
  let online: [String: [UserStatus]] = try state.decode()
}
```

The SDK does not track again after a rejoin. Call `track` again when `events()` emits
`.resubscribed`.

## Intervals are `Duration`

Pass `Duration` values. Convert a `TimeInterval` with `.seconds(value)`.

```swift
// v2
let options = RealtimeClientOptions(heartbeatInterval: 30, timeoutInterval: 15)
try await channel.httpSend(event: "ping", message: ["n": 1], timeout: 3)
// v3
let configuration = RealtimeClient.Configuration(
  url: realtimeURL, heartbeatInterval: .seconds(30), requestTimeout: .seconds(15)
)
try await channel.httpSend(event: "ping", payload: ["n": 1], timeout: .seconds(3))
```

## `session:` is replaced by `webSocketTransport:`

Pass a `URLSessionWebSocketTransport` built from your session, or your own `WebSocketTransport`.
A custom transport throws `RealtimeError.upgradeFailed(status:underlyingError:)` when the server
refuses the upgrade, so the client knows whether to retry.

```swift
// v2
let options = RealtimeClientOptions(session: pinnedSession)
// v3
let configuration = RealtimeClient.Configuration(
  url: realtimeURL,
  webSocketTransport: URLSessionWebSocketTransport(
    configuration: pinnedSession.configuration,
    delegate: pinnedSession.delegate
  )
)
```

This transport calls the delegate on a private serial queue, not on `pinnedSession.delegateQueue`.
The delegate must not depend on a particular queue or actor, such as the main actor.

## watchOS connections need an opt-in

watchOS blocks `URLSessionWebSocketTask` for most apps (Apple's TN3135), and the connection waits
forever. In v3, `connect()` on watchOS throws a non-retryable `.invalidRequest` error that
cites TN3135. If the app runs in a context that TN3135 allows, such as audio streaming, opt in:

```swift
let configuration = RealtimeClient.Configuration(
  url: realtimeURL,
  webSocketTransport: URLSessionWebSocketTransport(allowsWatchOSConnections: true)
)
```

## `fetch:` is replaced by `http:`

REST broadcast calls go through a `ClientTransport`.

```swift
// v2
let options = RealtimeClientOptions(fetch: { try await session.data(for: $0) })
// v3
let configuration = RealtimeClient.Configuration(
  url: realtimeURL, http: .init(transport: URLSessionTransport(session: session))
)
```

## `RealtimeError` is a struct

Catch `RealtimeError` and match on `kind`. A non-202 `httpSend` reply is `.server` with
`response` set. A refused WebSocket upgrade has `response` set too: its kind is `.unauthorized`
for 401 and 403, `.rateLimited` for 429, and `.server` otherwise. A network or WebSocket failure
is `.transport`; `underlyingError` holds the cause when there is one. An `accessToken` callback
that throws during `httpSend` is `.accessToken`. Realtime takes its token only from that
callback: do not add an `AccessTokenMiddleware` to `Configuration.http`. When the server's error
reason starts with a code, such as `Unauthorized`, `code` holds it as a `RealtimeError.Code`. A
`catch` clause can name a kind or a code directly, as in `catch RealtimeError.Kind.unauthorized`
or `catch RealtimeError.Code.privateOnly`.

`WebSocketCloseCode` accepts an integer literal, as in `let code: WebSocketCloseCode = 4001`.

`subscribe()` no longer gives up after a number of attempts, so there is no
`maxRetryAttemptsReached`. It throws only when a retry cannot help, for example when the server
refused the join for good, or `kind` is `.unauthorized` after the one rejoin with a fresh token.

`.channelRemoved` is new. Every action on a channel that `removeChannel(_:)` removed, or that
the server closed with `phx_close`, throws it. Get a new channel from `channel(_:configure:)`.

```swift
// v2
do {
  try await channel.subscribeWithError()
} catch {
  if error.localizedDescription == "Maximum retry attempts reached." { showError(error) }
}
// v3
do {
  try await channel.subscribe()
} catch let error as RealtimeError where error.kind == .unauthorized {
  showError(error)
}
```
