# Postgres Changes

Receive row changes from the database, and know which ones a filter lets through.

## Overview

``RealtimeChannel/postgresChanges(event:schema:table:filter:select:)`` streams the inserts, updates
and deletes of a table. The table must be in the `supabase_realtime` publication. To bind the rows
to your own type, see <doc:TypedPayloads#Typed-Postgres-changes>.

### Wait until changes are live

``RealtimeChannel/subscribe()`` returns when the server accepts the join. The server sets up Postgres
changes after that, so a change made right after `subscribe()` returns can be missed. When your app
loads rows and then relies on the stream to keep them current, ask the server to hold the join reply
until the changes are live:

```swift
let channel = await supabase.channel("todos") {
  $0.postgresChanges.waitsForSubscription = true
}
let changes = await channel.postgresChanges(table: "todos")
try await channel.subscribe()

// Every change from here on arrives in `changes`.
let todos: [Todo] = try await supabase.from("todos").select().execute().value
```

With this setting, `subscribe()` throws when the server cannot set the changes up. Without it, watch
``RealtimeChannel/events()`` for ``RealtimeChannelEvent/postgresChangesReady`` and
``RealtimeChannelEvent/postgresChangesFailed(_:)``. After a rejoin, load the rows again: the server
does not replay the changes that the channel missed.

### Which row a filter reads

The server runs a ``RealtimePostgresFilter`` on one row of each change:

| Event | The filter reads | So |
| --- | --- | --- |
| Insert | The new row | |
| Update | The new row | A row that leaves the filter sends nothing. A row that enters it arrives as an update, not as an insert. |
| Delete | The old row's replica identity | A filter on any other column sends no delete. |

The replica identity is the part of the old row that Postgres writes to its log. By default it is the
primary key. To filter deletes by another column, log the whole row:

```sql
alter table todos replica identity full;
```

``PostgresChange/oldRecord`` holds the same columns, with one exception: for a delete on a table with
row level security, it holds only the primary key, even with `replica identity full`.

To keep a filtered list correct when rows move out of it, open one stream per event. Filter the
inserts, leave the updates unfiltered, and check each updated row in your app:

```swift
let inserts = await channel.postgresChanges(
  event: .insert, table: "todos", filter: .eq("list_id", value: listID))
let updates = await channel.postgresChanges(event: .update, table: "todos")
let deletes = await channel.postgresChanges(event: .delete, table: "todos")
```

> Important: Row level security does not apply to deletes. A client that listens to a table's
> deletes receives the primary key of every deleted row, also of rows it cannot read.

For an insert or an update, the server reads the row again to check the policies. When the row is
already deleted by then, the insert or the update does not arrive.

### Filter by date

The server converts the filter's text to the type of the column. A `Date` value is sent as a UTC
timestamp, which is right for `timestamptz`. On a `date` column the server keeps only the UTC day,
which can be the day before or after the user's day. Pass the day as text instead:

```swift
let changes = await channel.postgresChanges(
  table: "bookings", filter: .eq("day", value: "2026-12-01"))
```

A typed filter from the experimental typed query API sends the day as it is.
