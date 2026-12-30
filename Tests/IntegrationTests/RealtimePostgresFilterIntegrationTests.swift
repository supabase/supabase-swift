//
//  RealtimePostgresFilterIntegrationTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 30/12/26.
//

// Linux: the official Swift images' libcurl is built without WebSocket support.
#if !os(Android) && !os(Linux)
  import Foundation
  import Helpers
  @_spi(Experimental) import Supabase
  import TestHelpers
  import Testing

  /// Which changes a filter lets through, as the "Postgres changes" article documents it.
  @Suite(
    .serialized,
    .timeLimit(.minutes(1)),
    .enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil)
  )
  struct RealtimePostgresFilterIntegrationTests {
    let client: SupabaseClient

    init() throws {
      client = try SupabaseClient(
        supabaseURL: URL(string: DotEnv.supabaseURL)!,
        supabaseKey: DotEnv.supabasePublishableKey,
        configuration: .init(auth: .init(storage: InMemoryTestStorage()))
      )
    }

    private func channel(_ topic: String) async -> RealtimeChannel {
      await client.realtime.channel("\(topic)-\(UUID().uuidString)") {
        $0.postgresChanges.waitsForSubscription = true
      }
    }

    /// Collects the changes up to the insert whose `body` is `"last"`. The server delivers changes
    /// in commit order, so a change missing before that insert was not delivered.
    private func changesUntilLast(
      _ changes: AsyncStream<PostgresChange>
    ) async throws -> [PostgresChange] {
      try await withTimeout(.seconds(20)) {
        var received: [PostgresChange] = []
        for await change in changes {
          if change.record?["body"]?.stringValue == "last" { return received }
          received.append(change)
        }
        throw StreamEnded()
      }
    }

    /// The stream finished before the last insert arrived, so nothing is known about the changes
    /// that are missing.
    struct StreamEnded: Error {}

    struct Row: Encodable {
      var id: Int
      var room: String
      var body: String
    }

    struct Delivery: Sendable, CustomTestStringConvertible {
      var table: String
      /// The columns of the delete's `oldRecord`, or `nil` when the delete does not arrive.
      var deletedColumns: Set<String>?

      var testDescription: String { table }
    }

    @Test(arguments: [
      Delivery(table: "realtime_default_identity", deletedColumns: nil),
      Delivery(table: "realtime_full_identity", deletedColumns: ["id", "room", "body"]),
      Delivery(table: "realtime_full_identity_rls", deletedColumns: ["id"]),
    ])
    func filterOnAColumnOutsideThePrimaryKey(delivery: Delivery) async throws {
      let room = UUID().uuidString
      let otherRoom = UUID().uuidString
      let id = Int.random(in: 1..<1_000_000_000)

      let channel = await channel(delivery.table)
      let changes = await channel.postgresChanges(
        table: delivery.table, filter: .eq("room", value: room))
      try await channel.subscribe()

      let table = client.from(delivery.table)
      try await table.insert([
        Row(id: id, room: room, body: "stays"), Row(id: id + 1, room: otherRoom, body: "enters"),
      ]).execute()
      try await table.update(["body": "edited"]).eq("id", value: id).execute()
      try await table.update(["room": room]).eq("id", value: id + 1).execute()
      try await table.update(["room": otherRoom]).eq("id", value: id + 1).execute()
      // Under row level security the server reads the row again before it sends the change, so
      // delete the row only after its changes arrived.
      let writes = try await withTimeout(.seconds(20)) { await changes.prefix(3).collect() }
      #expect(writes.map(\.kind) == [.insert, .update, .update])
      #expect(writes.map { $0.record?["id"]?.intValue } == [id, id, id + 1])
      #expect(writes.allSatisfy { $0.record?["room"]?.stringValue == room })

      try await table.delete().eq("id", value: id).execute()
      try await table.insert(Row(id: id + 2, room: room, body: "last")).execute()
      let deletes = try await changesUntilLast(changes)
      #expect(deletes.allSatisfy { $0.kind == .delete })
      #expect(deletes.count == (delivery.deletedColumns == nil ? 0 : 1))
      #expect(
        deletes.first?.oldRecord.map { Set($0.values.keys) } == delivery.deletedColumns)

      try await table.delete().in("id", values: [id + 1, id + 2]).execute()
      await client.realtime.removeChannel(channel)
    }

    /// The primary key is in every replica identity, so a filter on it delivers the delete.
    @Test
    func filterOnThePrimaryKeyDeliversTheDelete() async throws {
      let id = Int.random(in: 1..<1_000_000_000)
      let channel = await channel("primary-key")
      let changes = await channel.postgresChanges(
        event: .delete, table: "realtime_default_identity", filter: .eq("id", value: id))
      try await channel.subscribe()

      let table = client.from("realtime_default_identity")
      try await table.insert(Row(id: id, room: "a", body: "b")).execute()
      try await table.delete().eq("id", value: id).execute()

      let change = try await withTimeout(.seconds(20)) { await changes.first { _ in true } }
      #expect(change?.oldRecord?["id"]?.intValue == id)
      await client.realtime.removeChannel(channel)
    }

    /// A typed filter on a `date` column compares by day.
    @Test
    func typedFilterOnADateColumnMatchesTheDay() async throws {
      let day = _PostgresDate(year: Int.random(in: 2100..<9000), month: 3, day: 15)
      let channel = await channel("typed-date")
      let changes = try await channel.postgresChanges(
        of: TemporalValues.self, event: .insert, where: { $0.onDay.eq(day) })
      try await channel.subscribe()

      let previousDay = _PostgresDate(year: day.year, month: 3, day: 14)
      try await client.from(TemporalValues.self).insert([
        TemporalValues.Draft(atInstant: Date(), atLocal: Date(), onDay: previousDay),
        TemporalValues.Draft(atInstant: Date(), atLocal: Date(), onDay: day),
      ]).execute()

      let change = try await withTimeout(.seconds(20)) { await changes.first { _ in true } }
      #expect(try change?.row().onDay == day)
      try await client.from("temporal_values").delete()
        .in("on_day", values: [previousDay.description, day.description]).execute()
      await client.realtime.removeChannel(channel)
    }

    /// An untyped `Date` filter sends a UTC timestamp. On a `date` column the server keeps only
    /// its UTC day.
    @Test
    func dateFilterOnADateColumnMatchesTheUTCDay() async throws {
      let year = Int.random(in: 2100..<9000)
      let lateEvening = try #require(
        ISO8601DateFormatter().date(from: "\(year)-03-15T23:30:00Z"))
      let channel = await channel("untyped-date")
      let changes = await channel.postgresChanges(
        event: .insert, table: "temporal_values", filter: .eq("on_day", value: lateEvening))
      try await channel.subscribe()

      let days = ["\(year)-03-16", "\(year)-03-15"]
      let rows = days.map { ["at_instant": "now", "at_local": "now", "on_day": $0] }
      try await client.from("temporal_values").insert(rows).execute()

      let change = try await withTimeout(.seconds(20)) { await changes.first { _ in true } }
      #expect(change?.record?["on_day"]?.stringValue == "\(year)-03-15")
      try await client.from("temporal_values").delete().in("on_day", values: days).execute()
      await client.realtime.removeChannel(channel)
    }
  }
#endif
