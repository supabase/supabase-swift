//
//  PostgresValueTypes.swift
//  PostgREST
//
//  Created by Guilherme Souza on 10/10/26.
//

public import Foundation
public import Helpers

/// A Postgres range column, such as `int4range` or `tstzrange`, as its literal: `[1,10)`, `empty`.
///
/// `Bound` is a marker for the Postgres range type, such as ``_Int4Range`` or ``_TSTZRange``. It
/// is never stored; it keeps a `daterange` operand off a `tstzrange` column. The literal is not
/// parsed, because Postgres canonicalizes it — `[2024-01-01,2024-01-31]` comes back as
/// `[2024-01-01,2024-02-01)`.
public struct _PostgresRange<Bound>: RawRepresentable, Hashable, Sendable, Codable,
  ExpressibleByStringLiteral, PostgrestFilterValue
{
  /// The range literal, for example `[1,10)`.
  public let rawValue: String

  /// Creates a range from its range literal. The text is not checked.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  /// Creates a range from a string literal.
  public init(stringLiteral value: String) {
    self.init(rawValue: value)
  }

  /// Decodes a range from a JSON string.
  public init(from decoder: any Decoder) throws {
    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
  }

  /// Encodes the range literal as a JSON string.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// The `Bound` of a Postgres `int4range` column: `_PostgresRange<_Int4Range>`.
public enum _Int4Range {}
/// The `Bound` of a Postgres `int8range` column: `_PostgresRange<_Int8Range>`.
public enum _Int8Range {}
/// The `Bound` of a Postgres `numrange` column: `_PostgresRange<_NumRange>`.
public enum _NumRange {}
/// The `Bound` of a Postgres `tsrange` column: `_PostgresRange<_TSRange>`.
public enum _TSRange {}
/// The `Bound` of a Postgres `tstzrange` column: `_PostgresRange<_TSTZRange>`.
public enum _TSTZRange {}
/// The `Bound` of a Postgres `daterange` column: `_PostgresRange<_DateRange>`.
public enum _DateRange {}

/// A Postgres `interval`, as the text PostgREST sends, for example `1 day 02:00:00`.
///
/// The text is not parsed: its format depends on the server's `IntervalStyle`. Any form Postgres
/// accepts works as an operand or a write, including ISO 8601 (`P1DT2H`).
public struct _PostgresInterval: RawRepresentable, Hashable, Sendable, Codable,
  ExpressibleByStringLiteral, PostgrestFilterValue
{
  /// The interval text, for example `1 day 02:00:00`.
  public let rawValue: String

  /// Creates an interval from its interval text. The text is not checked.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  /// Creates an interval from a string literal.
  public init(stringLiteral value: String) {
    self.init(rawValue: value)
  }

  /// Decodes an interval from a JSON string.
  public init(from decoder: any Decoder) throws {
    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
  }

  /// Encodes the interval text as a JSON string.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

/// A Postgres `time` or `timetz`, as the text PostgREST sends, for example `13:45:00` or
/// `13:45:00+02`.
public struct _PostgresTime: RawRepresentable, Hashable, Sendable, Codable,
  ExpressibleByStringLiteral, PostgrestFilterValue
{
  /// The time text, for example `13:45:00`.
  public let rawValue: String

  /// Creates a time from its time text. The text is not checked.
  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  /// Creates a time from a string literal.
  public init(stringLiteral value: String) {
    self.init(rawValue: value)
  }

  /// Decodes a time from a JSON string.
  public init(from decoder: any Decoder) throws {
    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
  }

  /// Encodes the time text as a JSON string.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

extension _PostgresTime {
  /// The database server's current time, for an insert or an update.
  ///
  /// It sends the text `now`, which Postgres reads as the start of the current transaction, so
  /// every column and row one request sets this way gets the same value. Use it only to write:
  /// it is not a time of day, and a row read back never holds it.
  public static let serverTime = _PostgresTime(rawValue: "now")
}

/// A value an insert or an update can write to a `date`, `timestamp`, or `timestamptz` column:
/// a `Date`, or ``_PostgresDateWrite/serverTime``.
///
/// Generated code takes this as `any _PostgresDateWritable`, so a draft accepts either one:
///
/// ```swift
/// Event.Draft(title: "Launch", startsAt: someDate)
/// Event.Draft(title: "Launch", startsAt: .serverTime)
/// ```
public protocol _PostgresDateWritable {
  /// This value in the form a write sends.
  var _postgresDateWrite: _PostgresDateWrite { get }
}

extension _PostgresDateWritable where Self == _PostgresDateWrite {
  /// The database server's current time, for an insert or an update.
  ///
  /// It sends the text `now` in place of a client-side date, so the server's clock sets the value,
  /// not the device's. Postgres reads `now` as the start of the current transaction, so every
  /// column and row one request sets this way gets the same value. A `date` column gets the
  /// current date.
  public static var serverTime: _PostgresDateWrite { _PostgresDateWrite(storage: .serverTime) }
}

/// What an insert or an update writes to a `date`, `timestamp`, or `timestamptz` column: a
/// `Date`, encoded with the encoder's date strategy, or the text `now`.
public struct _PostgresDateWrite: _PostgresDateWritable, Hashable, Sendable, Encodable {
  enum Storage: Hashable, Sendable {
    case date(Date)
    case serverTime
  }

  let storage: Storage

  /// Returns this value unchanged.
  public var _postgresDateWrite: _PostgresDateWrite { self }

  /// Encodes a date through the encoder, so its date strategy applies, or `now` as a JSON string.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch storage {
    case .date(let date):
      try container.encode(date)
    case .serverTime:
      try container.encode("now")
    }
  }
}

extension _PostgresDateWritable where Self == Date {
  /// The device's current date and time, the same as `Date.now`.
  ///
  /// It keeps `Draft(startsAt: .now)` meaning the client's clock. For the server's clock, use
  /// ``_PostgresDateWrite/serverTime``.
  public static var now: Date { Date() }
}

extension Date: _PostgresDateWritable {
  /// This date in the form a write sends.
  public var _postgresDateWrite: _PostgresDateWrite { _PostgresDateWrite(storage: .date(self)) }
}

/// A Postgres `bytea`, read and written in the `\x…` hex form PostgREST uses, not base64.
public struct _PostgresBytes: Hashable, Sendable, Codable, PostgrestFilterValue {
  /// The bytes.
  public var data: Data

  /// Creates a `bytea` value from bytes.
  ///
  /// - Parameter data: The bytes.
  public init(_ data: Data) {
    self.data = data
  }

  /// The hex form, for example `\xdeadbeef`.
  public var rawValue: String {
    let digits = Array("0123456789abcdef".utf8)
    var bytes = [UInt8](repeating: 0, count: 2 + 2 * data.count)
    bytes[0] = UInt8(ascii: "\\")
    bytes[1] = UInt8(ascii: "x")
    for (index, byte) in data.enumerated() {
      bytes[2 + 2 * index] = digits[Int(byte >> 4)]
      bytes[3 + 2 * index] = digits[Int(byte & 0x0f)]
    }
    return String(decoding: bytes, as: UTF8.self)
  }

  /// Decodes the bytes from a JSON string in the `\x…` hex form.
  ///
  /// - Parameter decoder: The decoder to read from.
  /// - Throws: `DecodingError` when the value is not a string, or is not in hex form.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let text = try container.decode(String.self)
    guard let data = Self.data(fromHex: text) else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Expected a bytea in hex form (\\x…), got \(text)")
    }
    self.data = data
  }

  /// Encodes the bytes as a JSON string in the `\x…` hex form.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  static func data(fromHex text: String) -> Data? {
    guard text.hasPrefix("\\x") else { return nil }
    let digits = Array(text.utf8.dropFirst(2))
    guard digits.count.isMultiple(of: 2) else { return nil }
    var bytes = [UInt8](repeating: 0, count: digits.count / 2)
    for index in bytes.indices {
      guard let high = nibble(digits[2 * index]), let low = nibble(digits[2 * index + 1]) else {
        return nil
      }
      bytes[index] = high << 4 | low
    }
    return Data(bytes)
  }

  private static func nibble(_ digit: UInt8) -> UInt8? {
    switch digit {
    case UInt8(ascii: "0")...UInt8(ascii: "9"): digit - UInt8(ascii: "0")
    case UInt8(ascii: "a")...UInt8(ascii: "f"): digit - UInt8(ascii: "a") + 10
    case UInt8(ascii: "A")...UInt8(ascii: "F"): digit - UInt8(ascii: "A") + 10
    default: nil
    }
  }
}

/// A column whose Postgres type has no Swift mapping: a composite, a geometric type, an extension
/// type. It holds whatever JSON PostgREST sends — an object for a composite, a string for most
/// other types — and writes it back unchanged.
///
/// It has no filters: Postgres has no equality for a composite (`0A000`) or a `point` (`42883`).
/// Use ``_PostgrestFilterableExpression/raw(_:)`` for an operator the type supports.
public struct _PostgresUnmapped: Hashable, Sendable, Codable {
  /// The value as PostgREST sends it.
  public var value: JSONValue

  /// Creates an unmapped value from JSON.
  ///
  /// - Parameter value: The value as PostgREST sends it.
  public init(_ value: JSONValue) {
    self.value = value
  }

  /// Decodes whatever JSON value the decoder holds.
  public init(from decoder: any Decoder) throws {
    self.value = try JSONValue(from: decoder)
  }

  /// Encodes ``value`` unchanged.
  public func encode(to encoder: any Encoder) throws {
    try value.encode(to: encoder)
  }
}
