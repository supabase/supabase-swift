//
//  DateFormatterTests.swift
//  Supabase
//
//  Created by Coverage Tests
//

import Foundation
import Testing

@testable import Helpers

@Suite
struct DateFormatterTests {

  @Test
  func dateToISO8601String() throws {
    var components = DateComponents()
    components.year = 2024
    components.month = 1
    components.day = 15
    components.hour = 10
    components.minute = 30
    components.second = 45
    components.nanosecond = 123_000_000
    components.timeZone = TimeZone(secondsFromGMT: 0)

    let calendar = Calendar(identifier: .iso8601)
    let date = try #require(calendar.date(from: components), "Failed to create test date")

    let iso8601String = date.iso8601String

    #expect(iso8601String.contains("2024-01-15"))
    #expect(iso8601String.contains("10:30:45"))
  }

  @Test
  func currentDateToISO8601String() {
    let now = Date()
    let iso8601String = now.iso8601String

    #expect(!iso8601String.isEmpty)
    #expect(iso8601String.contains("T"))
    #expect(iso8601String.contains("-"))
    #expect(iso8601String.contains(":"))
  }

  @Test
  func dateToISO8601StringEndsWithUTCDesignator() {
    let date = Date(timeIntervalSince1970: 1_704_164_645.5)

    #expect(date.iso8601String == "2024-01-02T03:04:05.500Z")
  }

  @Test
  func everyMillisecondOfASecondIsWrittenExactly() {
    for millisecond in 0..<1_000 {
      let date = Date(timeIntervalSince1970: 1_792_657_800 + Double(millisecond) / 1_000)
      let fraction = String(format: "%03d", millisecond)
      #expect(date.iso8601String == "2026-10-22T08:30:00.\(fraction)Z")
    }
  }

  @Test
  func supabaseEncoderWritesDatesWithUTCDesignator() throws {
    let date = Date(timeIntervalSince1970: 1_704_164_645.5)

    let data = try JSONEncoder.supabase().encode([date])

    #expect(String(decoding: data, as: UTF8.self) == #"["2024-01-02T03:04:05.500Z"]"#)
  }

  @Test
  func supabaseDecoderReadsPostgresTimestamps() throws {
    let data = Data(#"["2024-01-02T03:04:05.5+00", "2024-01-02"]"#.utf8)

    let dates = try JSONDecoder.supabase().decode([Date].self, from: data)

    #expect(
      dates == [
        Date(timeIntervalSince1970: 1_704_164_645.5), Date(timeIntervalSince1970: 1_704_153_600),
      ])
  }

  @Test
  func supabaseCodersAreNewOnEachCall() {
    #expect(JSONDecoder.supabase() !== JSONDecoder.supabase())
    #expect(JSONEncoder.supabase() !== JSONEncoder.supabase())
  }

  @Test
  func roundTripIsExactForWholeMilliseconds() throws {
    let date = Date(timeIntervalSince1970: 1_704_164_645.5)

    let parsedDate = try #require(date.iso8601String.date)

    #expect(parsedDate == date)
  }

  @Test
  func parseISO8601StringWithFractionalSeconds() throws {
    let dateString = "2024-01-15T10:30:45.123"
    let parsedDate = try #require(dateString.date, "Failed to parse date string")

    let calendar = Calendar(identifier: .iso8601)
    let components = calendar.dateComponents(
      in: TimeZone(secondsFromGMT: 0)!,
      from: parsedDate
    )

    #expect(components.year == 2024)
    #expect(components.month == 1)
    #expect(components.day == 15)
    #expect(components.hour == 10)
    #expect(components.minute == 30)
    #expect(components.second == 45)
  }

  @Test
  func parseISO8601StringWithoutFractionalSeconds() throws {
    let dateString = "2024-01-15T10:30:45"
    let parsedDate = try #require(dateString.date, "Failed to parse date string")

    let calendar = Calendar(identifier: .iso8601)
    let components = calendar.dateComponents(
      in: TimeZone(secondsFromGMT: 0)!,
      from: parsedDate
    )

    #expect(components.year == 2024)
    #expect(components.month == 1)
    #expect(components.day == 15)
    #expect(components.hour == 10)
    #expect(components.minute == 30)
    #expect(components.second == 45)
  }

  @Test
  func parseInvalidDateString() {
    let invalidStrings = [
      "not a date",
      "2024-13-45",
      "2024/01/15",
      "15-01-2024",
      "",
      "2024-01-15 10:30:45",
    ]

    for invalidString in invalidStrings {
      #expect(
        invalidString.date == nil,
        "Should return nil for invalid date string: \(invalidString)"
      )
    }
  }

  @Test
  func parseEmptyString() {
    let emptyString = ""
    #expect(emptyString.date == nil)
  }

  @Test
  func roundTripConversion() throws {
    var components = DateComponents()
    components.year = 2023
    components.month = 6
    components.day = 15
    components.hour = 14
    components.minute = 30
    components.second = 0
    components.timeZone = TimeZone(secondsFromGMT: 0)

    let calendar = Calendar(identifier: .iso8601)
    let originalDate = try #require(
      calendar.date(from: components), "Failed to create original date")

    let dateString = originalDate.iso8601String
    let parsedDate = try #require(
      dateString.date, "Failed to parse date from string: \(dateString)")

    let timeDifference = abs(originalDate.timeIntervalSince(parsedDate))
    #expect(timeDifference < 1.0, "Dates should be within 1 second of each other")
  }

  @Test
  func roundTripWithCurrentDate() throws {
    let now = Date()
    let dateString = now.iso8601String
    let parsedDate = try #require(
      dateString.date, "Failed to parse current date from string: \(dateString)")

    let timeDifference = abs(now.timeIntervalSince(parsedDate))
    #expect(timeDifference < 1.0, "Dates should be within 1 second of each other")
  }

  @Test
  func parseDateAtMidnight() throws {
    let dateString = "2024-01-01T00:00:00"
    let parsedDate = try #require(dateString.date, "Failed to parse midnight date")

    let calendar = Calendar(identifier: .iso8601)
    let components = calendar.dateComponents(
      in: TimeZone(secondsFromGMT: 0)!,
      from: parsedDate
    )

    #expect(components.hour == 0)
    #expect(components.minute == 0)
    #expect(components.second == 0)
  }

  @Test
  func parseDateAtEndOfDay() throws {
    let dateString = "2024-12-31T23:59:59"
    let parsedDate = try #require(dateString.date, "Failed to parse end-of-day date")

    let calendar = Calendar(identifier: .iso8601)
    let components = calendar.dateComponents(
      in: TimeZone(secondsFromGMT: 0)!,
      from: parsedDate
    )

    #expect(components.month == 12)
    #expect(components.day == 31)
    #expect(components.hour == 23)
    #expect(components.minute == 59)
    #expect(components.second == 59)
  }

  @Test
  func parseLeapYearDate() {
    let dateString = "2024-02-29T12:00:00"
    #expect(dateString.date != nil, "Should parse leap year date")
  }

  @Test
  func parseVariousFractionalSecondFormats() {
    let formats = [
      "2024-01-15T10:30:45.1",
      "2024-01-15T10:30:45.12",
      "2024-01-15T10:30:45.123",
      "2024-01-15T10:30:45.1234",
    ]

    for format in formats {
      let _ = format.date
    }
  }

  @Test(
    arguments: [
      ("2024-01-02T03:04:05.123456+00:00", 1_704_164_645.123456),
      ("2024-01-02T03:04:05+02:00", 1_704_157_445.0),
      ("2024-01-02T03:04:05+0200", 1_704_157_445.0),
      ("2024-01-02T03:04:05+02", 1_704_157_445.0),
      ("2024-01-02T03:04:05Z", 1_704_164_645.0),
      ("2024-01-02T03:04:05.123456", 1_704_164_645.123456),
      ("2024-01-02T03:04:05", 1_704_164_645.0),
      ("2024-01-02", 1_704_153_600.0),
    ]
  )
  func parsesOffset(input: String, expectedTimeIntervalSince1970: Double) throws {
    let date = try #require(input.date, "Failed to parse: \(input)")
    #expect(
      abs(date.timeIntervalSince1970 - expectedTimeIntervalSince1970) < 0.000_001,
      "\(input) parsed as \(date.timeIntervalSince1970), expected \(expectedTimeIntervalSince1970)"
    )
  }

  @Test
  func rejectsSpaceSeparatedTimestampWithOffset() {
    #expect("2024-01-02 03:04:05.123456+00".date == nil)
  }

  @Test
  func convertMultipleDates() {
    let dates = [
      "2020-01-01T00:00:00",
      "2021-06-15T12:30:45",
      "2022-12-31T23:59:59",
      "2023-07-04T16:20:30.500",
      "2024-02-29T08:15:22",
    ]

    for dateString in dates {
      #expect(
        dateString.date != nil,
        "Should parse date: \(dateString)"
      )
    }
  }

  @Test
  func convertDatesInDifferentYears() {
    for year in 2020...2025 {
      let dateString = "\(year)-06-15T12:00:00"
      guard let parsedDate = dateString.date else {
        Issue.record("Failed to parse date for year \(year)")
        continue
      }

      let calendar = Calendar(identifier: .iso8601)
      let components = calendar.dateComponents(
        in: TimeZone(secondsFromGMT: 0)!,
        from: parsedDate
      )

      #expect(components.year == year)
    }
  }
}
