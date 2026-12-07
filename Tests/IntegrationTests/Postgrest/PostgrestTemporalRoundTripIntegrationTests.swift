//
//  PostgrestTemporalRoundTripIntegrationTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 09/10/26.
//

import Foundation
@_spi(Experimental) import PostgrestMacros
import Testing

@SelectionOf(TemporalValues.self)
struct TemporalTimestamps {
  var atInstant: Date
  var atLocal: Date
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct PostgrestTemporalRoundTripIntegrationTests {
  let client = try! PostgrestClient(
    configuration: .init(
      url: URL(string: "\(DotEnv.supabaseURL)/rest/v1")!,
      headers: [.apikey: DotEnv.supabasePublishableKey]
    )
  )

  let instant = Date(timeIntervalSince1970: TimeInterval(Int.random(in: 0..<2_000_000_000)))

  var day: _PostgresDate {
    _PostgresDate(instant, in: .gmt)
  }

  private func insertRow() async throws {
    try await client.from(TemporalValues.self)
      .insert(TemporalValues.Draft(atInstant: instant, atLocal: instant, onDay: day))
      .execute()
  }

  private func deleteRow() async throws {
    try await client.from(TemporalValues.self).delete().where { $0.atInstant.eq(instant) }.execute()
  }

  @Test
  func timestamptzAndTimestampRoundTrip() async throws {
    try await insertRow()

    let row = try await client.from(TemporalValues.self)
      .select(TemporalTimestamps.self)
      .where { $0.atInstant.eq(instant) }
      .single()
      .execute()
      .value

    #expect(row.atInstant == instant)
    #expect(row.atLocal == instant)
    try await deleteRow()
  }

  @Test
  func dateRoundTrip() async throws {
    try await insertRow()

    let days: [[String: String]] = try await client.from("temporal_values")
      .select("on_day")
      .eq("at_instant", value: instant)
      .execute()
      .value
    #expect(days == [["on_day": day.description]])

    let row = try await client.from(TemporalValues.self)
      .select()
      .where { $0.atInstant.eq(instant) }
      .single()
      .execute()
      .value
    #expect(row.onDay == day)
    try await deleteRow()
  }

  @Test
  func typedUpdateWritesDates() async throws {
    try await insertRow()
    let laterInstant = instant.addingTimeInterval(3_600)
    let laterDay = _PostgresDate(instant.addingTimeInterval(86_400), in: .gmt)

    try await client.from(TemporalValues.self)
      .update {
        $0.atLocal = laterInstant
        $0.onDay = laterDay
      }
      .where { $0.atInstant.eq(instant) }
      .execute()

    let row = try await client.from(TemporalValues.self)
      .select()
      .where { $0.atInstant.eq(instant) }
      .single()
      .execute()
      .value
    #expect(row.atLocal == laterInstant)
    #expect(row.onDay == laterDay)
    try await deleteRow()
  }

  @Test
  func aDayReadWestOfUTCIsTheSameDay() async throws {
    let day = _PostgresDate(year: 2026, month: 12, day: 1)
    try await client.from(TemporalValues.self)
      .insert(TemporalValues.Draft(atInstant: instant, atLocal: instant, onDay: day))
      .execute()

    let row = try await client.from(TemporalValues.self)
      .select()
      .where { $0.atInstant.eq(instant) }
      .single()
      .execute()
      .value
    let saoPaulo = try #require(TimeZone(identifier: "America/Sao_Paulo"))
    let startOfDay = try #require(row.onDay.date(in: saoPaulo))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = saoPaulo
    #expect(calendar.component(.day, from: startOfDay) == 1)
    #expect(calendar.component(.hour, from: startOfDay) == 0)
    try await deleteRow()
  }

  @Test
  func everyFormOfADayRoundTripsAndFilters() async throws {
    let days: [_PostgresDate] = [
      .negativeInfinity,
      _PostgresDate(year: -43, month: 3, day: 15),
      _PostgresDate(year: 2026, month: 12, day: 1),
      .infinity,
    ]
    try await client.from(TemporalValues.self)
      .insert(days.map { TemporalValues.Draft(atInstant: instant, atLocal: instant, onDay: $0) })
      .execute()

    let text: [[String: String]] = try await client.from("temporal_values")
      .select("on_day")
      .eq("at_instant", value: instant)
      .order("on_day")
      .execute()
      .value
    #expect(text.map { $0["on_day"] } == ["-infinity", "0044-03-15 BC", "2026-12-01", "infinity"])

    let rows = try await client.from(TemporalValues.self)
      .select()
      .where { $0.atInstant.eq(instant) }
      .order { $0.onDay }
      .execute()
      .value
    #expect(rows.map(\.onDay) == days)

    let finite = try await client.from(TemporalValues.self)
      .select()
      .where {
        $0.atInstant.eq(instant) && $0.onDay.gt(.negativeInfinity) && $0.onDay.lt(.infinity)
      }
      .order { $0.onDay }
      .execute()
      .value
    #expect(finite.map(\.onDay) == Array(days[1...2]))

    let listed = try await client.from(TemporalValues.self)
      .select()
      .where { $0.atInstant.eq(instant) && $0.onDay.in([days[1], days[3]]) }
      .order { $0.onDay }
      .execute()
      .value
    #expect(listed.map(\.onDay) == [days[1], days[3]])
    try await deleteRow()
  }
}
