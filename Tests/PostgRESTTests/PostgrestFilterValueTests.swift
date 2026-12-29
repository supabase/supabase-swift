import Foundation
import Helpers
import PostgREST
import Testing

@Suite
struct PostgrestFilterValueTests {
  @Test
  func array() {
    let array = ["is:online", "faction:red"]
    let queryValue = array.rawValue
    #expect(queryValue == "{is:online,faction:red}")
  }

  @Test
  func arrayQuotesElementsContainingReservedCharacters() {
    #expect(["a,b"].rawValue == "{\"a,b\"}")
    #expect(["a", "b,c", "d"].rawValue == "{a,\"b,c\",d}")
    #expect(["a{b"].rawValue == "{\"a{b\"}")
  }

  @Test
  func arrayEscapesQuotesAndBackslashes() {
    #expect([#"a"b"#].rawValue == #"{"a\"b"}"#)
    #expect([#"a\b"#].rawValue == #"{"a\\b"}"#)
  }

  @Test
  func arrayQuotesWhitespaceEmptyAndNullElements() {
    #expect([" a"].rawValue == "{\" a\"}")
    #expect([""].rawValue == "{\"\"}")
    #expect(["NULL"].rawValue == "{\"NULL\"}")
    #expect(["null"].rawValue == "{\"null\"}")
  }

  @Test
  func arrayQuotesElementsWithSurroundingNewlines() {
    #expect(["a\n"].rawValue == "{\"a\n\"}")
    #expect(["\rb"].rawValue == "{\"\rb\"}")
  }

  @Test
  func arrayLeavesSafeAndNumericElementsUnquoted() {
    #expect([1, 2, 3].rawValue == "{1,2,3}")
    #expect(["admin", "user"].rawValue == "{admin,user}")
    #expect(["9:00", "17:00"].rawValue == "{9:00,17:00}")
  }

  @Test
  func arrayPreservesNestedArrayLiterals() {
    #expect([[1, 2], [3, 4]].rawValue == "{{1,2},{3,4}}")
  }

  @Test
  func arrayQuotesScalarStringsThatLookLikeArrayLiterals() {
    #expect(["{a,b}"].rawValue == "{\"{a,b}\"}")
  }

  @Test
  func arrayEncodesNilOptionalElementsAsRealNull() {
    #expect([Optional(1), nil].rawValue == "{1,NULL}")
  }

  @Test
  func arrayEncodesJSONValueNullElementsAsRealNull() {
    #expect(JSONValue.array([.number(1), .null]).rawValue == "{1,NULL}")
  }

  @Test
  func anyJSONArrayEscapesReservedCharacters() {
    #expect(JSONValue.array(["a,b"]).rawValue == "{\"a,b\"}")
  }

  @Test
  func anyJSON() {
    #expect(
      JSONValue.array(["is:online", "faction:red"]).rawValue == "{is:online,faction:red}"
    )
    #expect(
      JSONValue.object(["postalcode": 90210]).rawValue == "{\"postalcode\":90210}"
    )
    #expect(JSONValue.string("string").rawValue == "string")
    #expect(JSONValue.number(3.14).rawValue == "3.14")
    #expect(JSONValue.number(3).rawValue == "3")
    #expect(JSONValue.bool(true).rawValue == "true")
    #expect(JSONValue.null.rawValue == "NULL")
  }

  @Test
  func optionalIsAnArrayElementNotAFilterValue() {
    #expect(Optional.some([1, 2]).postgrestArrayElement == "{1,2}")
    #expect(Optional<[Int]>.none.postgrestArrayElement == "NULL")
  }

  @Test
  func uuid() {
    #expect(
      UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!.rawValue
        == "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")
  }

  @Test(arguments: [1_792_657_800.001, 1_792_657_800.9996])
  func aDateIsTheSameTextAsInARequestBody(secondsSince1970: Double) throws {
    let date = Date(timeIntervalSince1970: secondsSince1970)
    let body = try JSONEncoder.supabase().encode([date])
    #expect(String(decoding: body, as: UTF8.self) == "[\"\(date.rawValue)\"]")
  }

  @Test
  func date() {
    #expect(
      Date(timeIntervalSince1970: 1_737_465_985).rawValue == "2025-01-21T13:26:25.000Z"
    )
  }
}
