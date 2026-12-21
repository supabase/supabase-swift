//
//  PostgrestReservedColumnIntegrationTests.swift
//  Supabase
//

import Foundation
import PostgREST
import Testing

/// Columns named like PostgREST request options (`limit`, `order`, `select`). Unquoted, the
/// server reads such a filter as the option and drops it, so a delete hits every row.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct PostgrestReservedColumnIntegrationTests {
  struct Row: Codable, Sendable {
    var id: Int
    var tag: String
    var limit: Int
    var order: Int
    var select: Int
  }

  struct NewRow: Encodable, Sendable {
    var tag: String
    var limit: Int
    var order: Int
    var select: Int
  }

  let client = try! PostgrestClient(
    configuration: .init(
      url: URL(string: "\(DotEnv.supabaseURL)/rest/v1")!,
      headers: [.apikey: DotEnv.supabasePublishableKey]
    )
  )

  private func insertRows(tag: String) async throws -> [Row] {
    try await client.from("reserved_columns")
      .insert([
        NewRow(tag: tag, limit: 1, order: 10, select: 100),
        NewRow(tag: tag, limit: 2, order: 20, select: 200),
      ])
      .select()
      .order("id")
      .execute()
      .value
  }

  private func remainingLimits(tag: String) async throws -> [Int] {
    let rows: [Row] = try await client.from("reserved_columns").select().eq("tag", value: tag)
      .order("id").execute().value
    return rows.map(\.limit)
  }

  @Test
  func aDeleteFilteredOnLimitRemovesOnlyTheMatchingRow() async throws {
    let tag = UUID().uuidString
    _ = try await insertRows(tag: tag)

    try await client.from("reserved_columns").delete()
      .eq("tag", value: tag)
      .eq("limit", value: 1)
      .execute()

    #expect(try await remainingLimits(tag: tag) == [2])
    try await client.from("reserved_columns").delete().eq("tag", value: tag).execute()
  }

  @Test
  func anUpdateFilteredOnOrderOrSelectChangesOnlyTheMatchingRow() async throws {
    let tag = UUID().uuidString
    _ = try await insertRows(tag: tag)

    try await client.from("reserved_columns").update(["limit": 9])
      .eq("tag", value: tag)
      .eq("order", value: 10)
      .execute()
    #expect(try await remainingLimits(tag: tag) == [9, 2])

    try await client.from("reserved_columns").update(["limit": 8])
      .eq("tag", value: tag)
      .filter("select", operator: "eq", value: "200")
      .execute()

    #expect(try await remainingLimits(tag: tag) == [9, 8])
    try await client.from("reserved_columns").delete().eq("tag", value: tag).execute()
  }

  @Test
  func anEmbeddedFilterOnOrderNarrowsTheEmbeddedRows() async throws {
    struct Parent: Decodable {
      var id: Int
      var reservedColumnChildren: [Child]

      enum CodingKeys: String, CodingKey {
        case id
        case reservedColumnChildren = "reserved_column_children"
      }
    }
    struct Child: Codable {
      var parentId: Int
      var order: Int

      enum CodingKeys: String, CodingKey {
        case parentId = "parent_id"
        case order
      }
    }

    let tag = UUID().uuidString
    let parent = try #require(try await insertRows(tag: tag).first)
    try await client.from("reserved_column_children")
      .insert([Child(parentId: parent.id, order: 1), Child(parentId: parent.id, order: 2)])
      .execute()

    let rows: [Parent] = try await client.from("reserved_columns")
      .select("id,reserved_column_children(parent_id,order)")
      .eq("id", value: parent.id)
      .eq("reserved_column_children.order", value: 2)
      .execute()
      .value

    #expect(rows.map { $0.reservedColumnChildren.map(\.order) } == [[2]])
    try await client.from("reserved_columns").delete().eq("tag", value: tag).execute()
  }
}
