//
//  PostgrestReservedColumnFilterTests.swift
//  Supabase
//

import Foundation
import Testing

@_spi(Experimental) @testable import PostgREST

/// PostgREST reads a key as a request option, not a filter, when the whole key is `select`,
/// `columns` or `on_conflict`, or when its last `.` segment is `order`, `limit`, `offset`, `and`
/// or `or`. Unquoted, such a filter is dropped, and an update or delete hits every row.
@Suite
struct PostgrestReservedColumnFilterTests {
  struct Plan: _PostgrestWritableRelation {
    static let relationName = "plans"
    static let selectString = "*"

    var id: Int
    var limit: Int
    var order: Int

    struct Columns: Sendable {
      let id = _PostgrestColumn<Plan, Int>("id")
      let limit = _PostgrestColumn<Plan, Int>("limit")
      let order = _PostgrestColumn<Plan, Int>("order")
    }

    static let columns = Columns()

    struct Draft: Encodable, Sendable {
      var limit: Int
    }
  }

  @Test(arguments: ["select", "columns", "on_conflict", "order", "limit", "offset", "and", "or"])
  func aReservedColumnIsQuoted(_ column: String) async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("plans").select().eq(column, value: 1).execute()
    #expect(capture.query?.contains("\"\(column)\"=eq.1") == true)
  }

  @Test(arguments: ["order", "limit", "offset", "and", "or"])
  func aReservedColumnAfterAnEmbedPathIsQuoted(_ column: String) async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("users").select("*,plans(*)").eq("plans.\(column)", value: 1)
      .execute()
    #expect(capture.query?.contains("plans.\"\(column)\"=eq.1") == true)
  }

  @Test(arguments: ["select", "columns", "on_conflict"])
  func aTopLevelOnlyNameAfterAnEmbedPathIsLeftBare(_ column: String) async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("users").select("*,plans(*)").eq("plans.\(column)", value: 1)
      .execute()
    #expect(capture.query?.contains("plans.\(column)=eq.1") == true)
  }

  @Test
  func everyUntypedFilterQuotesTheColumn() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("plans").select()
      .not("limit", operator: .eq, value: 1)
      .filter("order", operator: "gt", value: "2")
      .in("offset", values: [3, 4])
      .is("and", value: nil)
      .match(["or": 5])
      .execute()
    let query = try #require(capture.query)
    #expect(query.contains("\"limit\"=not.eq.1"))
    #expect(query.contains("\"order\"=gt.2"))
    #expect(query.contains("\"offset\"=in.(3,4)"))
    #expect(query.contains("\"and\"=is.null"))
    #expect(query.contains("\"or\"=eq.5"))
  }

  @Test
  func aColumnThatOnlyContainsAReservedNameIsLeftBare() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("plans").select()
      .eq("limits", value: 1)
      .eq("order_id", value: 2)
      .eq("limit->>a", value: 3)
      .execute()
    let query = try #require(capture.query)
    #expect(query.contains("limits=eq.1"))
    #expect(query.contains("order_id=eq.2"))
    #expect(query.contains("limit->>a=eq.3"))
  }

  @Test
  func anAlreadyQuotedColumnIsNotQuotedAgain() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("users").select("*,plans(*)")
      .eq("\"limit\"", value: 1)
      .eq("plans.\"order\"", value: 2)
      .execute()
    let query = try #require(capture.query)
    #expect(query.contains("&\"limit\"=eq.1"))
    #expect(query.contains("plans.\"order\"=eq.2"))
  }

  @Test
  func aReservedFilterStaysApartFromTheRequestOptionOfTheSameName() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("plans").select()
      .eq("order", value: 1)
      .eq("limit", value: 2)
      .order("id")
      .limit(10)
      .execute()
    let query = try #require(capture.query)
    #expect(query.contains("\"order\"=eq.1"))
    #expect(query.contains("\"limit\"=eq.2"))
    #expect(query.contains("&order=id.asc"))
    #expect(query.contains("&limit=10"))
  }

  @Test
  func anOrGroupKeepsItsKeyBare() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from("users").select("*,plans(*)")
      .or("id.eq.1,id.eq.2")
      .or("limit.eq.3", referencedTable: "plans")
      .execute()
    let query = try #require(capture.query)
    #expect(query.contains("or=(id.eq.1,id.eq.2)"))
    #expect(query.contains("plans.or=(limit.eq.3)"))
    #expect(!query.contains("\"or\""))
  }

  @Test
  func theTypedWhereQuotesAReservedColumn() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Plan.self)
      .select()
      .where { $0.limit.eq(100) && !$0.order.eq(1) && $0.limit.raw("gt.5") }
      .execute()
    let query = try #require(capture.query)
    #expect(query.contains("\"limit\"=eq.100"))
    #expect(query.contains("\"order\"=not.eq.1"))
    #expect(query.contains("\"limit\"=gt.5"))
  }

  @Test
  func aColumnInsideAnOrGroupIsLeftBare() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Plan.self)
      .select()
      .where { $0.limit.eq(1) || $0.order.eq(2) }
      .execute()
    #expect(capture.query?.contains("or=(limit.eq.1,order.eq.2)") == true)
  }

  @Test
  func theTypedDeleteQuotesAReservedColumn() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.from(Plan.self)
      .delete()
      .where { $0.limit.eq(100) }
      .execute()
    #expect(capture.query?.contains("\"limit\"=eq.100") == true)
  }
}
