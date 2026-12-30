# Typed Payloads

Decode broadcast, presence and row payloads into your own types, one element at a time.

## Overview

Every payload arrives as JSON. Each element type has a synchronous `decode(as:decoder:)`:
``BroadcastMessage/decode(as:decoder:)``, ``PostgresRow/decode(as:decoder:)``,
``PresenceEntry/decode(as:decoder:)`` and
``PresenceState/decode(as:decoder:ignoringUndecodable:)``. A payload that does not decode
throws a ``RealtimeError`` of kind ``RealtimeError/Kind-swift.struct/decoding`` at that call, and
the stream goes on. You decide what a bad element means.

```swift
for await message in await channel.broadcasts(event: "cursor") {
  do {
    let cursor = try message.decode(as: Cursor.self)
    move(cursor)
  } catch {
    logger.warning("Skipped a cursor: \(error)")
  }
}
```

Every `decoder:` and `encoder:` parameter is optional. `nil` uses `JSONDecoder.supabase()` or
`JSONEncoder.supabase()`, which read and write Postgres dates. To change a setting, such as the key
strategy, start from one of them so dates still work:

```swift
let decoder = JSONDecoder.supabase()
decoder.keyDecodingStrategy = .convertFromSnakeCase
let message = try broadcast.decode(as: ChatMessage.self, decoder: decoder)
```

### Typed broadcast events

A type that conforms to ``BroadcastEvent`` names its own event, so the sender and the receivers
cannot disagree on the name. ``RealtimeChannel/broadcasts(of:bufferingPolicy:decoder:)`` binds
the type to the stream, and ``RealtimeChannel/broadcast(_:persist:encoder:)`` sends a value under the
type's event name.

```swift
struct Cursor: BroadcastEvent, Codable {
  static let event = "cursor"
  var x: Double
  var y: Double
}

let cursors = await channel.broadcasts(of: Cursor.self)
try await channel.subscribe()
try await channel.broadcast(Cursor(x: 10, y: 20))

for await message in cursors {
  if let cursor = try? message.payload() { move(cursor) }
}
```

The binding is lazy, as for Postgres changes. Each ``TypedBroadcastMessage`` keeps the raw
message in ``TypedBroadcastMessage/raw``, and ``TypedBroadcastMessage/payload()`` decodes it when
you call it. Set ``BroadcastEvent/event`` to a fixed string: clients in other languages listen for
the same name.

### Typed Postgres changes

``RealtimeChannel/postgresChanges(of:event:schema:table:filter:select:decoder:)`` binds a row
type to the stream. The binding is lazy: each ``TypedPostgresChange`` keeps the raw change, and
``TypedPostgresChange/row()`` decodes it when you call it. A row that does not decode never
drops the change or ends the stream.

```swift
let todos = await channel.postgresChanges(of: Todo.self, table: "todos")
try await channel.subscribe()

for await change in todos {
  switch change.kind {
  case .insert, .update:
    if let todo = try? change.row() { upsert(todo) }
  case .delete:
    if let id = change.oldRecord?["id"]?.intValue { remove(id) }
  default:
    break
  }
}
```

A delete has no record, so ``TypedPostgresChange/row()`` throws for it. Read the key from
``TypedPostgresChange/oldRecord``. It stays untyped on purpose: without `REPLICA IDENTITY FULL`,
or under row level security, it holds only the primary key columns. <doc:PostgresChanges> says which
deletes a filter lets through.

``PostgresChange/Kind-swift.struct`` is an open set, so a `switch` over it needs a `default`
branch.

The untyped ``RealtimeChannel/postgresChanges(event:schema:table:filter:select:)`` yields
``PostgresChange`` values. Decode their ``PostgresChange/record`` yourself, or read single
columns through ``PostgresRow/subscript(_:)``.

### Apps with default main actor isolation

In a module whose default isolation is `MainActor`, a plain `struct Todo: Decodable` gets a
conformance isolated to the main actor. The decode calls above are synchronous and run where you
call them, so decoding on the main actor compiles as written.

Decoding anywhere else needs a conformance that is not isolated. Mark the type `nonisolated`:

```swift
nonisolated struct Tick: Decodable {
  let symbol: String
  let price: Double
}
```

Do this for every type you decode in a `@concurrent` function, on another actor, or in a task
group child, such as the loop in <doc:HighRateFeeds>. Types you send follow the same rule:
``RealtimeChannel/broadcast(event:payload:persist:encoder:)`` and ``RealtimeChannel/track(_:encoder:)``
encode on the caller's actor, so a main actor conformance works when you call them from the
main actor. <doc:Isolation> explains why.
