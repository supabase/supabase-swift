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

/// A Postgres `date`: a calendar day with no time zone, for example `2026-12-01`.
///
/// A `date` names a day, not an instant, so this type keeps the year, month, and day the database
/// holds. To get a `Date`, give a time zone: ``date(in:)`` returns the start of the day there. A
/// `date` decoded as `Date` reads as midnight UTC, which is the previous day west of UTC.
///
/// The year counts as in ISO 8601 and Postgres: year 0 is 1 BC, and year -43 is 44 BC. The fields
/// are not checked, so `2026-02-30` is a value that Postgres rejects when it is written.
public struct _PostgresDate: Hashable, Comparable, Sendable, Codable, LosslessStringConvertible,
  PostgrestFilterValue
{
  /// The year. Year 0 is 1 BC.
  public var year: Int
  /// The month, from 1 to 12.
  public var month: Int
  /// The day of the month, from 1 to 31.
  public var day: Int

  /// Creates a day from its fields. The fields are not checked.
  ///
  /// - Parameters:
  ///   - year: The year. Year 0 is 1 BC.
  ///   - month: The month, from 1 to 12.
  ///   - day: The day of the month, from 1 to 31.
  public init(year: Int, month: Int, day: Int) {
    self.year = year
    self.month = month
    self.day = day
  }

  /// The Postgres `infinity` date, later than every other day. Its ``year`` is `Int.max`.
  public static let infinity = _PostgresDate(year: .max, month: 12, day: 31)

  /// The Postgres `-infinity` date, earlier than every other day. Its ``year`` is `Int.min`.
  public static let negativeInfinity = _PostgresDate(year: .min, month: 1, day: 1)

  /// Creates a day from the text Postgres sends: `2026-12-01`, `0044-03-15 BC`, `infinity`, or
  /// `-infinity`. Returns `nil` for any other text, such as a timestamp.
  ///
  /// - Parameter description: The day text.
  public init?(_ description: String) {
    switch description {
    case "infinity":
      self = .infinity
      return
    case "-infinity":
      self = .negativeInfinity
      return
    default:
      break
    }
    var text = Substring(description)
    let isBeforeChrist = text.hasSuffix(" BC")
    if isBeforeChrist {
      text = text.dropLast(3)
    }
    let fields = text.split(separator: "-", omittingEmptySubsequences: false)
    guard fields.count == 3, fields[1].utf8.count == 2, fields[2].utf8.count == 2,
      let year = Self.number(fields[0]), let month = Self.number(fields[1]),
      let day = Self.number(fields[2])
    else {
      return nil
    }
    self.init(year: isBeforeChrist ? 1 - year : year, month: month, day: day)
  }

  /// The day as Postgres writes it: `2026-12-01`, `0044-03-15 BC`, `infinity`, or `-infinity`.
  public var description: String {
    if self == .infinity { return "infinity" }
    if self == .negativeInfinity { return "-infinity" }
    let eraYear = year > 0 ? year.magnitude : year.magnitude + 1
    let text = [
      Self.zeroPadded(eraYear, width: 4), Self.zeroPadded(month, width: 2),
      Self.zeroPadded(day, width: 2),
    ].joined(separator: "-")
    return year > 0 ? text : text + " BC"
  }

  /// The day text, the same as ``description``.
  public var rawValue: String { description }

  /// Creates the day that holds an instant in a time zone.
  ///
  /// It uses Foundation's Gregorian calendar, which counts days before 15 October 1582 in the
  /// Julian calendar. Postgres counts them in the Gregorian calendar, so such an old instant can
  /// give a different day here than in Postgres.
  ///
  /// - Parameters:
  ///   - date: The instant.
  ///   - timeZone: The time zone whose calendar day to take. The default is the device's.
  public init(_ date: Date, in timeZone: TimeZone = .current) {
    self.init(date, calendar: Self.calendar(in: timeZone))
  }

  private init(_ date: Date, calendar: Calendar) {
    let components = calendar.dateComponents([.era, .year, .month, .day], from: date)
    let eraYear = components.year!
    self.init(
      year: components.era == 0 ? 1 - eraYear : eraYear, month: components.month!,
      day: components.day!)
  }

  /// Returns the start of this day in a time zone.
  ///
  /// It uses Foundation's Gregorian calendar, which counts days before 15 October 1582 in the
  /// Julian calendar. Postgres counts them in the Gregorian calendar, so such an old day starts at
  /// a different instant here than in Postgres.
  ///
  /// - Parameter timeZone: The time zone whose start of the day to return. The default is the
  ///   device's.
  /// - Returns: The start of the day, or `nil` for ``infinity``, ``negativeInfinity``, and a day
  ///   that does not exist, such as `2026-02-30`.
  public func date(in timeZone: TimeZone = .current) -> Date? {
    guard self != .infinity, self != .negativeInfinity,
      let eraYear = year > 0 ? year : Int(exactly: year.magnitude + 1)
    else {
      return nil
    }
    let calendar = Self.calendar(in: timeZone)
    let components = DateComponents(
      era: year > 0 ? 1 : 0, year: eraYear, month: month, day: day)
    guard let date = calendar.date(from: components),
      _PostgresDate(date, calendar: calendar) == self
    else {
      return nil
    }
    return date
  }

  /// Orders days by calendar day, with ``negativeInfinity`` first and ``infinity`` last.
  public static func < (lhs: _PostgresDate, rhs: _PostgresDate) -> Bool {
    (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
  }

  /// Decodes a day from a JSON string in one of the forms that ``description`` lists.
  ///
  /// - Parameter decoder: The decoder to read from.
  /// - Throws: `DecodingError` when the value is not a string, or is not a day.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let text = try container.decode(String.self)
    guard let day = _PostgresDate(text) else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "Expected a Postgres date (yyyy-MM-dd), got \(text)")
    }
    self = day
  }

  /// Encodes the day text as a JSON string.
  ///
  /// - Parameter encoder: The encoder to write to.
  /// - Throws: `EncodingError` when the encoder cannot hold a string.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(description)
  }

  private static func calendar(in timeZone: TimeZone) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar
  }

  private static func number(_ text: Substring) -> Int? {
    guard !text.isEmpty,
      text.utf8.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") })
    else {
      return nil
    }
    return Int(text)
  }

  private static func zeroPadded(_ value: some BinaryInteger, width: Int) -> String {
    let digits = String(value)
    return String(repeating: "0", count: max(0, width - digits.count)) + digits
  }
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
  /// `.serverTime`.
  public static var now: Date { Date() }
}

extension Date: _PostgresDateWritable {
  /// This date in the form a write sends.
  public var _postgresDateWrite: _PostgresDateWrite { _PostgresDateWrite(storage: .date(self)) }
}

/// A value an insert or an update can write to a `date` column: a ``_PostgresDate``, or
/// ``_PostgresDayWrite/serverTime``. A `Date` is not one, because a `date` column holds a day, not
/// an instant.
///
/// Generated code takes this as `any _PostgresDayWritable`, so a draft accepts either one:
///
/// ```swift
/// Task.Draft(title: "Ship", dueOn: _PostgresDate(year: 2026, month: 12, day: 1))
/// Task.Draft(title: "Ship", dueOn: .serverTime)
/// ```
public protocol _PostgresDayWritable {
  /// This value in the form a write sends.
  var _postgresDayWrite: _PostgresDayWrite { get }
}

extension _PostgresDayWritable where Self == _PostgresDayWrite {
  /// The database server's current date, for an insert or an update.
  ///
  /// It sends the text `now` in place of a client-side day, so the server's clock and time zone
  /// set the value, not the device's. Postgres reads `now` as the start of the current
  /// transaction, so every column and row one request sets this way gets the same value.
  public static var serverTime: _PostgresDayWrite { _PostgresDayWrite(storage: .serverTime) }
}

/// What an insert or an update writes to a `date` column: a ``_PostgresDate``, or the text `now`.
public struct _PostgresDayWrite: _PostgresDayWritable, Hashable, Sendable, Encodable {
  enum Storage: Hashable, Sendable {
    case day(_PostgresDate)
    case serverTime
  }

  let storage: Storage

  /// Returns this value unchanged.
  public var _postgresDayWrite: _PostgresDayWrite { self }

  /// Encodes the day text, or `now`, as a JSON string.
  ///
  /// - Parameter encoder: The encoder to write to.
  /// - Throws: `EncodingError` when the encoder cannot hold a string.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    switch storage {
    case .day(let day):
      try container.encode(day)
    case .serverTime:
      try container.encode("now")
    }
  }
}

extension _PostgresDate: _PostgresDayWritable {
  /// This day in the form a write sends.
  public var _postgresDayWrite: _PostgresDayWrite { _PostgresDayWrite(storage: .day(self)) }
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
