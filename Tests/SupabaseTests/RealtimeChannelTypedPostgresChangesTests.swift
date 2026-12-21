//
//  RealtimeChannelTypedPostgresChangesTests.swift
//  Supabase
//
//  Created by Guilherme Souza on 30/10/26.
//

import Foundation
import Testing

@testable import Realtime
@_spi(Experimental) @testable import Supabase

/// Written out as `@Table("todos")` would expand it. Using the macro here would link the macro
/// plugin into this target, and its sources would count as uncovered lines in the coverage report.
struct RealtimeTodo: _PostgrestRelation, Equatable {
  static let relationName = "todos"
  static let selectString = "id,title,is_done,priority,due_date,tags,data"

  var id: Int
  var title: String
  var isDone: Bool
  var priority: Int
  var dueDate: Date?
  var tags: [String]?
  var data: JSONValue?

  enum CodingKeys: String, CodingKey {
    case id, title, priority, tags, data
    case isDone = "is_done"
    case dueDate = "due_date"
  }

  struct Columns: Sendable {
    let id = _PostgrestColumn<RealtimeTodo, Int>("id")
    let title = _PostgrestColumn<RealtimeTodo, String>("title")
    let isDone = _PostgrestColumn<RealtimeTodo, Bool>("is_done")
    let priority = _PostgrestColumn<RealtimeTodo, Int>("priority")
    let dueDate = _PostgrestNullableColumn<RealtimeTodo, Date>("due_date")
    let tags = _PostgrestNullableColumn<RealtimeTodo, [String]>("tags")
    let data = _PostgrestNullableColumn<RealtimeTodo, JSONValue>("data")
  }

  static let columns = Columns()
}

@Suite
struct RealtimeChannelTypedPostgresChangesTests {
  typealias Filter = _PostgrestFilter<RealtimeTodo>

  static let renderings: [(Filter, String)] = {
    let c = RealtimeTodo.columns
    return [
      (c.id.eq(1), "id=eq.1"),
      (c.id.neq(1), "id=neq.1"),
      (c.priority.gt(3), "priority=gt.3"),
      (c.priority.gte(3), "priority=gte.3"),
      (c.priority.lt(3), "priority=lt.3"),
      (c.priority.lte(3), "priority=lte.3"),
      (c.priority.in([1, 2, 3]), "priority=in.(1,2,3)"),
      (c.title.like("%milk%"), "title=like.%milk%"),
      (c.title.ilike("%milk%"), "title=ilike.%milk%"),
      (c.title.regexMatch("^a"), "title=match.^a"),
      (c.title.regexIMatch("^a"), "title=imatch.^a"),
      (c.dueDate.isNull(), "due_date=is.null"),
      (c.isDone.isTrue(), "is_done=is.true"),
      (c.isDone.isFalse(), "is_done=is.false"),
      (c.priority.isDistinct(3), "priority=isdistinct.3"),
      (!c.id.eq(1), "id=not.eq.1"),
      (!(!c.id.eq(1)), "id=eq.1"),
      (!c.dueDate.isNull(), "due_date=not.is.null"),
      (c.title.eq("a,b"), #"title=eq."a,b""#),
      (c.title.in(["a,b", "c"]), #"title=in.("a,b",c)"#),
      (c.title.raw("eq.milk"), "title=eq.milk"),
      (!c.title.raw("eq.milk"), "title=not.eq.milk"),
      (c.title.raw("not.ilike.%milk%"), "title=not.ilike.%milk%"),
      (!c.title.raw("not.eq.milk"), "title=eq.milk"),
      (c.title.raw("not.not.eq.milk"), "title=not.not.eq.milk"),
      (c.title.raw("eq.a,"), "title=eq.a,"),
      (c.priority.raw("in.(1,2)"), "priority=in.(1,2)"),
      (Filter.raw("title", "isdistinct.milk"), "title=isdistinct.milk"),
      (
        c.id.eq(1) && c.isDone.isFalse() && !c.priority.gt(3),
        "id=eq.1,is_done=is.false,priority=not.gt.3"
      ),
      (c.id.eq(1) && (c.priority.gt(3) && c.title.eq("x")), "id=eq.1,priority=gt.3,title=eq.x"),
      // The server judges operators, columns, and the raw form. The SDK only renders them.
      (c.tags.contains(["home"]), "tags=cs.{home}"),
      (!c.tags.contains(["home"]), "tags=not.cs.{home}"),
      (c.title.likeAllOf(["a%"]), "title=like(all).{a%}"),
      (c.data.jsonText("k").eq("x"), #"data->>"k"=eq.x"#),
      (c.tags.raw("cs.{home}"), "tags=cs.{home}"),
      (c.title.raw("eq"), "title=eq"),
      (Filter.raw("priority::text", "eq.1"), "priority::text=eq.1"),
      // The PostgREST renderer quotes `limit` and `order`; the Realtime grammar has no such names.
      (Filter.raw("limit", "eq.1"), "limit=eq.1"),
      (Filter.raw("order", "eq.1"), "order=eq.1"),
    ]
  }()

  @Test(arguments: renderings)
  func rendersTheRealtimeFilterGrammar(filter: Filter, expected: String) throws {
    #expect(try filter.realtimeFilter == expected)
  }

  static let rejections: [(Filter, String)] = {
    let c = RealtimeTodo.columns
    return [
      (c.id.eq(1) || c.id.eq(2), "cannot use `||`"),
      (c.id.eq(1) && (c.id.eq(2) || c.id.eq(3)), "cannot use `||`"),
      (!(c.id.eq(1) && c.id.eq(2)), "cannot negate a group"),
      (!(c.id.eq(1) || c.id.eq(2)), "cannot negate a group"),
      (c.data.eq(.number(JSONNumber("1e-400")!)), "has no wire form"),
    ]
  }()

  @Test(arguments: rejections)
  func rejectsFiltersTheRealtimeGrammarCannotWrite(filter: Filter, reason: String) {
    #expect {
      try filter.realtimeConditions()
    } throws: { error in
      (error as? UnsupportedRealtimeFilter)?.reason.contains(reason) == true
    }
  }

  @Test
  func throwsAnInvalidRequestForAFilterTheRealtimeGrammarCannotWrite() async throws {
    let client = try RealtimeClient(
      configuration: RealtimeClient.Configuration(
        url: URL(string: "https://localhost:54321/realtime/v1")!)
    )
    let channel = await client.channel("todos")

    await #expect {
      _ = try await channel.postgresChanges(
        of: RealtimeTodo.self, where: { $0.id.eq(1) || $0.id.eq(2) })
    } throws: { error in
      let error = error as? RealtimeError
      return error?.kind == .invalidRequest && error?.underlyingError is UnsupportedRealtimeFilter
    }
  }

  @Test
  func streamsTypedChangesForTheRelationTableAndFilter() async throws {
    let client = try RealtimeClient(
      configuration: RealtimeClient.Configuration(
        url: URL(string: "https://localhost:54321/realtime/v1")!)
    )
    let channel = await client.channel("todos")

    let changes = try await channel.postgresChanges(
      of: RealtimeTodo.self, event: .insert, where: { $0.priority.gt(3) && $0.title.eq("milk") }
    )

    let expectedConfig = PostgresJoinConfig(
      event: .insert, schema: "public", table: "todos", filter: "priority=gt.3,title=eq.milk"
    )
    #expect(await client.bindings(of: channel) == [expectedConfig])

    await client.installSubscribedRecord(
      of: channel,
      serverChanges: [
        PostgresJoinConfig(
          event: .insert, schema: "public", table: "todos", filter: "priority=gt.3,title=eq.milk",
          id: 1)
      ])
    await client.apply(
      .frame(
        RealtimeMessage(
          joinRef: nil,
          ref: nil,
          topic: "realtime:todos",
          event: ChannelEvent.postgresChanges,
          payload: [
            "ids": [1],
            "data": [
              "type": "INSERT",
              "schema": "public",
              "table": "todos",
              "commit_timestamp": "2026-10-30T12:00:00.000Z",
              "record": [
                "id": 1, "title": "milk", "is_done": false, "priority": 5,
                "due_date": "2026-10-31T09:30:00.000Z", "tags": ["home"],
              ],
            ],
          ]
        )
      ))
    await client.finishStreams(of: channel)

    var received: [TypedPostgresChange<RealtimeTodo>] = []
    for await change in changes {
      received.append(change)
    }

    #expect(received.map(\.kind) == [.insert])
    #expect(
      try received.first?.row()
        == RealtimeTodo(
          id: 1, title: "milk", isDone: false, priority: 5,
          dueDate: Date(timeIntervalSince1970: 1_793_439_000), tags: ["home"]
        )
    )
  }

  @Test
  func decodesRowsWithTheClientTypedRowDecoderByDefault() async throws {
    var configuration = RealtimeClient.Configuration(
      url: URL(string: "https://localhost:54321/realtime/v1")!)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    configuration.typedRowDecoder = decoder
    let client = try RealtimeClient(configuration: configuration)
    let channel = await client.channel("todos")

    let changes = try await channel.postgresChanges(of: RealtimeTodo.self, event: .insert)

    await client.installSubscribedRecord(
      of: channel,
      serverChanges: [
        PostgresJoinConfig(event: .insert, schema: "public", table: "todos", id: 1)
      ])
    await client.apply(
      .frame(
        RealtimeMessage(
          joinRef: nil,
          ref: nil,
          topic: "realtime:todos",
          event: ChannelEvent.postgresChanges,
          payload: [
            "ids": [1],
            "data": [
              "type": "INSERT",
              "schema": "public",
              "table": "todos",
              "commit_timestamp": "2026-10-30T12:00:00.000Z",
              "record": [
                "id": 1, "title": "milk", "is_done": false, "priority": 5, "due_date": 1000,
              ],
            ],
          ]
        )
      ))
    await client.finishStreams(of: channel)

    var received: [TypedPostgresChange<RealtimeTodo>] = []
    for await change in changes {
      received.append(change)
    }

    #expect(try received.first?.row().dueDate == Date(timeIntervalSince1970: 1_000))
  }

  @Test
  func usesTheRelationSchemaAndNoFilterByDefault() async throws {
    enum PrivateSchema: _PostgrestSchema {
      static let name = "private"
    }

    struct Secret: _PostgrestRelation {
      typealias Schema = PrivateSchema
      static let relationName = "secrets"
      static let selectString = "*"

      var id: Int

      struct Columns: Sendable {}

      static let columns = Columns()
    }

    let client = try RealtimeClient(
      configuration: RealtimeClient.Configuration(
        url: URL(string: "https://localhost:54321/realtime/v1")!)
    )
    let channel = await client.channel("secrets")

    let changes = try await channel.postgresChanges(of: Secret.self)
    withExtendedLifetime(changes) {}

    let configs = await client.bindings(of: channel)
    #expect(configs == [PostgresJoinConfig(event: .all, schema: "private", table: "secrets")])
    #expect(configs.map(\.event) == [.all])
  }
}

extension RealtimeClient {
  /// The Postgres bindings of the open streams of `channel`, in registration order.
  fileprivate func bindings(of channel: RealtimeChannel) -> [PostgresJoinConfig] {
    state(of: channel)?.joinSnapshot.bindings ?? []
  }

  /// Puts a subscribed record for `channel` in the core, with the bindings the server confirmed,
  /// so a frame for it reaches its streams without a socket.
  fileprivate func installSubscribedRecord(
    of channel: RealtimeChannel, serverChanges: [PostgresJoinConfig]
  ) {
    var record = ChannelRecord(topic: channel.topic, configuration: RealtimeChannelConfiguration())
    record.phase = .subscribed(joinRef: "1")
    record.hasBeenSubscribed = true
    record.serverChanges = serverChanges.map { ServerPostgresBinding($0) }
    core.channels.setRecord(record, for: channel.id)
  }

  /// Ends every stream of `channel`, so a test reads what a stream buffered without waiting.
  fileprivate func finishStreams(of channel: RealtimeChannel) {
    state(of: channel)?.finishAll()
  }
}
