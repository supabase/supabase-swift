//
//  PostgrestReturningSelectionIntegrationTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 18/12/26.
//

import Foundation
@_spi(Experimental) import PostgrestMacros
import Testing

@SelectionOf(Counters.self)
struct CounterID: Hashable {
  var id: Int
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct PostgrestReturningSelectionIntegrationTests {
  let client = try! PostgrestClient(
    configuration: .init(
      url: URL(string: "\(DotEnv.supabaseURL)/rest/v1")!,
      headers: [.apikey: DotEnv.supabasePublishableKey]
    )
  )

  @Test
  func aWriteReturnsOnlyTheSelectedColumns() async throws {
    let inserted = try await client.from(Counters.self)
      .insert(Counters.Draft(count: 1)).returning(CounterID.self).single().execute()
    let id = inserted.value.id
    #expect(
      try JSONSerialization.jsonObject(with: inserted.body) as? [String: Int] == ["id": id])

    let updated = try await client.from(Counters.self)
      .update { $0.count = 2 }.where { $0.id.eq(id) }.returning(CounterID.self).execute()
    #expect(updated.value == [inserted.value])
    #expect(
      try JSONSerialization.jsonObject(with: updated.body) as? [[String: Int]] == [["id": id]])

    let deleted = try await client.from(Counters.self)
      .delete().where { $0.id.eq(id) }.returning(CounterID.self).execute()
    #expect(deleted.value == [inserted.value])
    #expect(
      try JSONSerialization.jsonObject(with: deleted.body) as? [[String: Int]] == [["id": id]])
  }

  @Test
  func aWriteReturnsTheValuesOfOneColumn() async throws {
    let id = try await client.from(Counters.self)
      .insert(Counters.Draft(count: 3)).returning(\.id).single().execute().value

    let doubled = try await client.from(Counters.self)
      .update { $0.count = 4 }.where { $0.id.eq(id) }.returning(\.doubled).execute().value
    #expect(doubled == [8])

    let deleted = try await client.from(Counters.self)
      .delete().where { $0.id.eq(id) }.returning(\.id).maybeSingle().execute().value
    #expect(deleted == id)
  }

  @Test
  func aNullInANullableColumnIsReturnedAsNil() async throws {
    let id = try await client.from(Messages.self)
      .insert(Messages.Draft(message: nil)).returning(\.id).single().execute().value

    let deleted = try await client.from(Messages.self)
      .delete().where { $0.id.eq(id) }.returning(\.message).execute().value
    #expect(deleted == [nil])
  }

  /// PostgREST sorts the returned rows, not the table, so an `order` can use only their columns.
  @Test
  func anOrderByAColumnThatIsNotReturnedFailsWithoutWriting() async throws {
    let id = try await client.from(Counters.self)
      .insert(Counters.Draft(count: 1)).returning(\.id).single().execute().value

    let update = try client.from(Counters.self).update { $0.count = 2 }.where { $0.id.eq(id) }
    let error = await #expect(throws: PostgrestError.self) {
      try await update.returning(\.id).order { $0.doubled.desc() }.execute()
    }
    #expect(error?.code == "42703")
    let counts = try await client.from(Counters.self)
      .select().where { $0.id.eq(id) }.execute().value.map(\.count)
    #expect(counts == [1])

    let ordered = try await update.returning(\.count).order { $0.id.desc() }.execute().value
    #expect(ordered == [2])

    try await client.from(Counters.self).delete().where { $0.id.eq(id) }.execute()
  }

  @Test
  func aWriteThatMatchesNoRowReturnsNoRows() async throws {
    let updated = try await client.from(Counters.self)
      .update { $0.count = 2 }.where { $0.id.eq(-1) }.returning(CounterID.self).execute().value
    #expect(updated.isEmpty)

    let ids = try await client.from(Counters.self)
      .update { $0.count = 2 }.where { $0.id.eq(-1) }.returning(\.id).execute().value
    #expect(ids.isEmpty)
  }
}
