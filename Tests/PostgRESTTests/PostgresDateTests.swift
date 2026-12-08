import Foundation
import Testing

@testable import PostgREST

@Suite
struct PostgresDateTests {
  struct Row: _PostgrestRelation {
    static let relationName = "days"
    static let selectString = "*"

    var onDay: _PostgresDate

    struct Columns: Sendable {
      let onDay = _PostgrestColumn<Row, _PostgresDate>("on_day")
    }

    static let columns = Columns()
  }

  private func rendered(_ filter: _PostgrestFilter<Row>) -> String {
    filter.queryItems().map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
  }

  private static let saoPaulo = TimeZone(identifier: "America/Sao_Paulo")!
  private static let eastOfUTC = TimeZone(identifier: "Asia/Tokyo")!

  @Test(arguments: [
    ("2026-12-01", _PostgresDate(year: 2026, month: 12, day: 1)),
    ("0005-01-02", _PostgresDate(year: 5, month: 1, day: 2)),
    ("12345-06-07", _PostgresDate(year: 12345, month: 6, day: 7)),
    ("0044-03-15 BC", _PostgresDate(year: -43, month: 3, day: 15)),
    ("0001-01-01 BC", _PostgresDate(year: 0, month: 1, day: 1)),
    ("infinity", .infinity),
    ("-infinity", .negativeInfinity),
  ])
  func parsesAndPrintsEveryFormPostgresSends(text: String, day: _PostgresDate) {
    #expect(_PostgresDate(text) == day)
    #expect(day.description == text)
  }

  @Test(arguments: [
    "", "2026", "2026-12", "2026-12-1", "2026-1-01", "2026/12/01", "2026-12-01T00:00:00Z",
    "2026-12-01 AD", "2026-12-01 bc", "-2026-12-01", "+2026-12-01", " 2026-12-01", "2026-12-01 ",
    "２０２６-12-01", "Infinity", "now",
  ])
  func rejectsAnyOtherText(text: String) {
    #expect(_PostgresDate(text) == nil)
  }

  @Test
  func roundTripsThroughJSONAsAString() throws {
    let days: [_PostgresDate] = [
      _PostgresDate(year: 2026, month: 12, day: 1), _PostgresDate(year: -43, month: 3, day: 15),
      .infinity,
    ]
    let encoded = try JSONEncoder().encode(days)
    #expect(
      String(decoding: encoded, as: UTF8.self) == #"["2026-12-01","0044-03-15 BC","infinity"]"#)
    #expect(try JSONDecoder().decode([_PostgresDate].self, from: encoded) == days)
  }

  @Test
  func decodingATimestampThrows() {
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(_PostgresDate.self, from: Data(#""2026-12-01T00:00:00Z""#.utf8))
    }
  }

  @Test
  func ordersByCalendarDayWithInfinityAtTheEnds() {
    let days: [_PostgresDate] = [
      .infinity,
      _PostgresDate(year: 2026, month: 12, day: 1),
      _PostgresDate(year: -43, month: 3, day: 15),
      _PostgresDate(year: 2026, month: 11, day: 30),
      .negativeInfinity,
      _PostgresDate(year: 2025, month: 12, day: 31),
    ]
    #expect(
      days.sorted() == [
        .negativeInfinity,
        _PostgresDate(year: -43, month: 3, day: 15),
        _PostgresDate(year: 2025, month: 12, day: 31),
        _PostgresDate(year: 2026, month: 11, day: 30),
        _PostgresDate(year: 2026, month: 12, day: 1),
        .infinity,
      ])
  }

  @Test
  func aDecodedDayIsTheSameDayWestOfUTC() throws {
    let day = try JSONDecoder().decode(_PostgresDate.self, from: Data(#""2026-12-01""#.utf8))
    let startOfDay = try #require(day.date(in: Self.saoPaulo))
    #expect(startOfDay == Date(timeIntervalSince1970: 1_796_094_000))  // 2026-12-01T03:00:00Z
    #expect(_PostgresDate(startOfDay, in: Self.saoPaulo) == day)
  }

  @Test
  func anInstantIsTheDayOfItsTimeZone() {
    let instant = Date(timeIntervalSince1970: 1_796_090_400)  // 2026-12-01T02:00:00Z
    #expect(
      _PostgresDate(instant, in: Self.saoPaulo) == _PostgresDate(year: 2026, month: 11, day: 30))
    #expect(
      _PostgresDate(instant, in: Self.eastOfUTC) == _PostgresDate(year: 2026, month: 12, day: 1))
    #expect(_PostgresDate(instant, in: .gmt) == _PostgresDate(year: 2026, month: 12, day: 1))
  }

  @Test
  func aDayBeforeTheCommonEraConvertsBothWays() throws {
    let day = _PostgresDate(year: -43, month: 3, day: 15)
    let date = try #require(day.date(in: .gmt))
    #expect(_PostgresDate(date, in: .gmt) == day)
  }

  @Test
  func infinityHasNoDate() {
    #expect(_PostgresDate.infinity.date(in: .gmt) == nil)
    #expect(_PostgresDate.negativeInfinity.date(in: .gmt) == nil)
  }

  @Test
  func anExtremeYearHasNoDateAndDoesNotTrap() {
    #expect(_PostgresDate(year: .min, month: 6, day: 1).date(in: .gmt) == nil)
    #expect(_PostgresDate(year: .max, month: 6, day: 1).date(in: .gmt) == nil)
  }

  @Test
  func anOperandIsTheDayText() {
    let onDay = Row.columns.onDay
    #expect(
      rendered(onDay.eq(_PostgresDate(year: 2026, month: 12, day: 1))) == "on_day=eq.2026-12-01")
    #expect(rendered(onDay.lt(.infinity)) == "on_day=lt.infinity")
    #expect(
      rendered(
        onDay.in([
          _PostgresDate(year: -43, month: 3, day: 15), _PostgresDate(year: 1, month: 1, day: 1),
        ]))
        == "on_day=in.(0044-03-15 BC,0001-01-01)")
  }

  @Test
  func aDayWriteIsTheDayTextWhateverTheDateStrategy() throws {
    func write(_ value: any _PostgresDayWritable) -> _PostgresDayWrite {
      value._postgresDayWrite
    }
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    let writes = [write(_PostgresDate(year: 2026, month: 12, day: 1)), write(.serverTime)]
    #expect(String(decoding: try encoder.encode(writes), as: UTF8.self) == #"["2026-12-01","now"]"#)
  }

  @Test
  func aDayWriteOfServerTimeIsNowAndNotADay() throws {
    let write: _PostgresDayWrite = .serverTime
    #expect(String(decoding: try JSONEncoder().encode([write]), as: UTF8.self) == #"["now"]"#)
    #expect(write != _PostgresDate(year: 2026, month: 12, day: 1)._postgresDayWrite)
  }
}
