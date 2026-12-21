//
//  PostgrestServerTimeIntegrationTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 02/12/26.
//

import Foundation
@_spi(Experimental) import PostgrestMacros
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct PostgrestServerTimeIntegrationTests {
  let client = try! PostgrestClient(
    configuration: .init(
      url: URL(string: "\(DotEnv.supabaseURL)/rest/v1")!,
      headers: [.apikey: DotEnv.supabasePublishableKey]
    )
  )

  /// The local stack runs on this machine, so its clock and the test's agree well within this.
  let tolerance: TimeInterval = 60

  private func delete(_ rows: [TemporalValues]) async throws {
    try await client.from(TemporalValues.self)
      .delete()
      .where { $0.id.in(rows.map(\.id)) }
      .execute()
  }

  /// The local stack's session time zone is UTC, so Postgres reads `now` as a `date` in UTC.
  private func dayInUTC(of date: Date) -> _PostgresDate {
    _PostgresDate(date, in: .gmt)
  }

  @Test
  func insertSetsEveryDateTypeToTheServerTime() async throws {
    let row = try await client.from(TemporalValues.self)
      .insert(
        TemporalValues.Draft(atInstant: .serverTime, atLocal: .serverTime, onDay: .serverTime)
      )
      .returning()
      .single()
      .execute()
      .value

    #expect(abs(row.atInstant.timeIntervalSinceNow) < tolerance)
    #expect(row.atLocal == row.atInstant)
    #expect(row.onDay == dayInUTC(of: row.atInstant))
    try await delete([row])
  }

  @Test
  func everyRowOfABulkInsertGetsTheSameServerTime() async throws {
    let rows = try await client.from(TemporalValues.self)
      .insert([
        TemporalValues.Draft(atInstant: .serverTime, atLocal: .serverTime, onDay: .serverTime),
        TemporalValues.Draft(atInstant: .serverTime, atLocal: .serverTime, onDay: .serverTime),
      ])
      .returning()
      .execute()
      .value

    #expect(rows.count == 2)
    #expect(Set(rows.map(\.atInstant)).count == 1)
    try await delete(rows)
  }

  @Test
  func serverTimeAndAClientDateMixInOneInsert() async throws {
    let past = Date(timeIntervalSince1970: 86_400)
    let pastDay = _PostgresDate(year: 1970, month: 1, day: 2)
    let row = try await client.from(TemporalValues.self)
      .insert(TemporalValues.Draft(atInstant: .serverTime, atLocal: past, onDay: pastDay))
      .returning()
      .single()
      .execute()
      .value

    #expect(abs(row.atInstant.timeIntervalSinceNow) < tolerance)
    #expect(row.atLocal == past)
    #expect(row.onDay == pastDay)
    try await delete([row])
  }

  @Test
  func updateSetsAColumnToTheServerTime() async throws {
    let past = Date(timeIntervalSince1970: 86_400)
    let inserted = try await client.from(TemporalValues.self)
      .insert(
        TemporalValues.Draft(
          atInstant: past, atLocal: past, onDay: _PostgresDate(year: 1970, month: 1, day: 2))
      )
      .returning()
      .single()
      .execute()
      .value

    let updated = try await client.from(TemporalValues.self)
      .update {
        $0.atInstant = .serverTime
        $0.onDay = .serverTime
      }
      .where { $0.id.eq(inserted.id) }
      .returning()
      .single()
      .execute()
      .value

    #expect(abs(updated.atInstant.timeIntervalSinceNow) < tolerance)
    #expect(updated.atLocal == past)
    #expect(updated.onDay == dayInUTC(of: updated.atInstant))
    try await delete([updated])
  }

  @Test
  func serverTimeSetsATimeColumn() async throws {
    let row = try await client.from(PostgresValues.self)
      .insert(PostgresValues.Draft(atTime: .serverTime, atTimeTz: .serverTime))
      .returning()
      .single()
      .execute()
      .value

    #expect(row.atTime != nil)
    #expect(row.atTime != .serverTime)
    #expect(row.atTimeTz != nil)
    #expect(row.atTimeTz != .serverTime)
    try await client.from(PostgresValues.self).delete().where { $0.id.eq(row.id) }.execute()
  }
}
