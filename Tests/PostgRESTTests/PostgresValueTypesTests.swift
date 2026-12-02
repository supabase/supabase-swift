//
//  PostgresValueTypesTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 10/10/26.
//

import Foundation
import Testing

@testable import PostgREST

@Suite
struct PostgresValueTypesTests {
  struct Row: _PostgrestRelation {
    static let relationName = "postgres_values"
    static let selectString = "*"

    var span: _PostgresRange<_Int4Range>
    var duration: _PostgresInterval
    var at: _PostgresTime
    var payload: _PostgresBytes

    struct Columns: Sendable {
      let span = _PostgrestColumn<Row, _PostgresRange<_Int4Range>>("span")
      let duration = _PostgrestColumn<Row, _PostgresInterval>("duration")
      let at = _PostgrestColumn<Row, _PostgresTime>("at")
      let payload = _PostgrestColumn<Row, _PostgresBytes>("payload")
    }

    static let columns = Columns()
  }

  private func rendered(_ filter: _PostgrestFilter<Row>) -> String {
    filter.queryItems().map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
  }

  @Test
  func anOperandIsTheBareTextForm() {
    let columns = Row.columns
    #expect(rendered(columns.duration.eq("1 day")) == "duration=eq.1 day")
    #expect(rendered(columns.at.gt("12:00")) == "at=gt.12:00")
    #expect(rendered(columns.span.eq("[1,10)")) == "span=eq.[1,10)")
    #expect(
      rendered(columns.payload.eq(_PostgresBytes(Data([0xde, 0xad])))) == #"payload=eq.\xdead"#)
  }

  @Test
  func aNonJSONOperandIsNotEncodedAsJSON() {
    let columns = Row.columns
    #expect(rendered(columns.duration.eq("1 day")) == "duration=eq.1 day")
    #expect(rendered(columns.duration.in(["1 day", "-1 days"])) == "duration=in.(1 day,-1 days)")
    #expect(rendered(columns.span.neq("[1,10)")) == "span=neq.[1,10)")
    #expect(
      rendered(columns.payload.isDistinct(_PostgresBytes(Data()))) == #"payload=isdistinct.\x"#)
  }

  @Test
  func anOperandIsQuotedInAGroupAndAList() {
    let columns = Row.columns
    #expect(
      rendered(columns.span.eq("[1,10)") || columns.duration.eq("1 day"))
        == #"or=(span.eq."[1,10)",duration.eq.1 day)"#)
    #expect(
      rendered(columns.payload.in([_PostgresBytes(Data([0x01])), _PostgresBytes(Data())]))
        == #"payload=in.("\\x01","\\x")"#)
  }

  @Test
  func bytesRoundTripThroughTheHexForm() throws {
    let bytes = _PostgresBytes(Data([0xde, 0xad, 0xbe, 0xef]))
    let encoded = try JSONEncoder().encode(bytes)
    #expect(String(decoding: encoded, as: UTF8.self) == #""\\xdeadbeef""#)
    #expect(try JSONDecoder().decode(_PostgresBytes.self, from: encoded) == bytes)
    #expect(_PostgresBytes.data(fromHex: #"\xDEAD"#) == Data([0xde, 0xad]))
    #expect(_PostgresBytes.data(fromHex: #"\x"#) == Data())
  }

  @Test
  func largeBytesRoundTripThroughTheHexForm() throws {
    let data = Data((0..<(1 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    let rawValue = _PostgresBytes(data).rawValue
    #expect(rawValue.utf8.count == 2 + 2 * data.count)
    #expect(rawValue.hasPrefix(#"\x001f3e5d"#))
    #expect(_PostgresBytes.data(fromHex: rawValue) == data)
  }

  @Test
  func bytesRejectAnythingButHex() {
    #expect(_PostgresBytes.data(fromHex: "3q2+7w==") == nil)
    #expect(_PostgresBytes.data(fromHex: #"\x123"#) == nil)
    #expect(_PostgresBytes.data(fromHex: #"\xzz"#) == nil)
    #expect(_PostgresBytes.data(fromHex: #"\x+f"#) == nil)
    #expect(_PostgresBytes.data(fromHex: #"\xde g"#) == nil)
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(_PostgresBytes.self, from: Data(#""3q2+7w==""#.utf8))
    }
  }

  @Test
  func textTypesRoundTripAsStrings() throws {
    let span: _PostgresRange<_DateRange> = "[2024-01-01,2024-02-01)"
    let data = try JSONEncoder().encode([span])
    #expect(try JSONDecoder().decode([_PostgresRange<_DateRange>].self, from: data) == [span])
    #expect(
      try JSONDecoder().decode(_PostgresInterval.self, from: Data(#""1 day 02:00:00""#.utf8))
        == "1 day 02:00:00")
    let interval: _PostgresInterval = "P1DT2H"
    #expect(String(decoding: try JSONEncoder().encode(interval), as: UTF8.self) == #""P1DT2H""#)
    let time: _PostgresTime = "13:45:00+02"
    let encodedTime = try JSONEncoder().encode(time)
    #expect(String(decoding: encodedTime, as: UTF8.self) == #""13:45:00+02""#)
    #expect(try JSONDecoder().decode(_PostgresTime.self, from: encodedTime) == time)
  }

  @Test
  func serverTimeOfATimeColumnIsNow() throws {
    let time: _PostgresTime = .serverTime
    #expect(String(decoding: try JSONEncoder().encode(time), as: UTF8.self) == #""now""#)
  }

  @Test
  func aDateWriteOfADateUsesTheEncodersDateStrategy() throws {
    let date = Date(timeIntervalSince1970: 0)
    let write = date._postgresDateWrite
    let encoded = try JSONEncoder.supabase().encode([write])
    #expect(String(decoding: encoded, as: UTF8.self) == #"["\#(date.iso8601String)"]"#)
  }

  @Test
  func aDateWriteOfServerTimeIsNowWhateverTheDateStrategy() throws {
    let write: _PostgresDateWrite = .serverTime
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    #expect(String(decoding: try encoder.encode([write]), as: UTF8.self) == #"["now"]"#)
    #expect(
      String(decoding: try JSONEncoder.supabase().encode([write]), as: UTF8.self) == #"["now"]"#)
  }

  @Test
  func nowInADateWriteIsTheClientClock() throws {
    func write(_ value: any _PostgresDateWritable) -> _PostgresDateWrite {
      value._postgresDateWrite
    }
    let before = Date()
    let written = write(.now)
    guard case .date(let date) = written.storage else {
      Issue.record("`.now` must be a client date, not server time")
      return
    }
    #expect(date >= before)
    #expect(date.timeIntervalSince(before) < 60)
  }

  @Test
  func serverTimeIsNotEqualToAnyDate() {
    let write: _PostgresDateWrite = .serverTime
    #expect(write != Date(timeIntervalSince1970: 0)._postgresDateWrite)
    #expect(write == .serverTime)
  }

  @Test
  func anUnmappedValueRoundTripsItsJSON() throws {
    let json = Data(#"{"amount":1,"currency":"USD"}"#.utf8)
    let value = try JSONDecoder().decode(_PostgresUnmapped.self, from: json)
    #expect(value == _PostgresUnmapped(["amount": 1, "currency": "USD"]))
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    #expect(try encoder.encode(value) == json)
  }
}
