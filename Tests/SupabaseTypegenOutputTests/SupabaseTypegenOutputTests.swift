//
//  SupabaseTypegenOutputTests.swift
//  SupabaseTypegenOutputTests
//
//  Created by Guilherme Souza on 09/10/26.
//

import Foundation
import HTTPTypes
@_spi(Experimental) import PostgrestMacros
import TestHelpers
import Testing

@SelectionOf(Channels.self)
struct ChannelFeed {
  var slug: String
  var shoutedSlug: String?
  @Relationship(computed: \Channels.Columns.channelMessages) var messages: [Messages]
  @Relationship(computed: \Channels.Columns.firstMessage) var first: Messages?
}

func recordingClient(body: String = "[]") throws -> (PostgrestClient, RecordingTransport) {
  let transport = RecordingTransport { _, _ in
    (HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), Data(body.utf8))
  }
  let client = try PostgrestClient(
    configuration: .init(
      url: URL(string: "https://example.supabase.co")!,
      http: .init(transport: transport)
    )
  )
  return (client, transport)
}

@Suite
struct SupabaseTypegenOutputTests {
  @Test
  func relationNameIsTheTableName() {
    #expect(Users.relationName == "users")
    #expect(KeyValueStorage.relationName == "key_value_storage")
  }

  @Test
  func rowsAreEquatableAndHashable() {
    let note = PersonalNotes(id: 1, body: "a")
    #expect(note == PersonalNotes(id: 1, body: "a"))
    #expect(note != PersonalNotes(id: 1, body: "b"))
    #expect(Set([note, PersonalNotes(id: 1, body: "a")]).count == 1)
  }

  @Test
  func snakeCaseColumnKeepsItsName() {
    #expect(Posts.columns.discussionID.postgrestExpression == "discussion_id")
    #expect(Todos.columns.isComplete.postgrestExpression == "is_complete")
  }

  @Test
  func draftLeavesOutAnAlwaysIdentityColumn() async throws {
    #expect(Mirror(reflecting: Counters.Draft(count: 1)).children.map(\.label) == ["count"])

    let (client, transport) = try recordingClient()
    _ = try await client.from(Counters.self).insert(Counters.Draft(count: 1)).execute()
    #expect(
      transport.requests.first?.body.map { String(decoding: $0, as: UTF8.self) } == #"{"count":1}"#)
  }

  @Test
  func generatedEnumIsAFilterOperand() async throws {
    let (client, transport) = try recordingClient(
      body: #"[{"id":"7c1f0f4e-5d3b-4b8e-9d8a-1b2c3d4e5f60","status":"OFFLINE"}]"#
    )
    let rows = try await client.from(Users.self).select()
      .where { $0.status.eq(.online) || $0.status.in([.offline]) }
      .execute().value

    #expect(
      transport.requests.first?.head.path?.removingPercentEncoding
        == "/users?select=*&or=(status.eq.ONLINE,status.in.(OFFLINE))"
    )
    #expect(rows.map(\.status) == [.offline])
  }

  @Test
  func computedFieldAndRelationshipsInASelection() async throws {
    #expect(
      ChannelFeed.selectString
        == "slug:slug,shouted_slug:shouted_slug,messages:channel_messages(*),"
        + "first:first_message(*)"
    )

    let (client, transport) = try recordingClient()
    _ = try await client.from(Channels.self).select(ChannelFeed.self)
      .where { $0.shoutedSlug.eq("GENERAL") }
      .execute()
    #expect(
      transport.requests.first?.head.path?.removingPercentEncoding
        == "/channels?select=slug:slug,shouted_slug:shouted_slug,"
        + "messages:channel_messages(*),first:first_message(*)&shouted_slug=eq.GENERAL"
    )
  }

  @Test
  func generatedFunctionCallSendsItsArgumentsAndFilters() async throws {
    let (client, transport) = try recordingClient()
    _ = try await client.rpc.searchMessages(query: "hello")
      .where { $0.channelID.eq(1) }
      .execute()

    let request = try #require(transport.requests.first)
    #expect(request.head.method == .post)
    #expect(
      request.head.path?.removingPercentEncoding == "/rpc/search_messages?channel_id=eq.1")
    #expect(request.body.map { String(decoding: $0, as: UTF8.self) } == #"{"query":"hello"}"#)
  }

  @Test
  func overloadsAreToldApartByTheirLabels() async throws {
    let (client, transport) = try recordingClient()
    _ = try await client.rpc.messagesOf(channelSlug: "public", maxCount: 1).execute()

    let body = try #require(transport.requests.first?.body)
    #expect(
      try JSONDecoder().decode(JSONValue.self, from: body)
        == ["channel_slug": "public", "max_count": 1])
  }

  /// A generated call is a `rpc(_:)` call, so `readOnly()` moves its arguments into the query.
  @Test
  func generatedFunctionCallCanBeReadOnly() async throws {
    let (client, transport) = try recordingClient()
    _ = try await client.rpc.searchMessages(query: "hello", channelID: 1)
      .readOnly()
      .where { $0.channelID.eq(1) }
      .execute()

    let request = try #require(transport.requests.first)
    #expect(request.head.method == .get)
    #expect(request.body == nil)
    #expect(
      request.head.path?.removingPercentEncoding
        == "/rpc/search_messages?channel_id=1&query=hello&channel_id=eq.1")
  }

  @Test
  func generatedFunctionWithAJsonBodySendsItWhole() async throws {
    let (client, transport) = try recordingClient(body: "[1,2]")
    let echoed = try await client.rpc.echo([1, 2]).execute().value

    #expect(echoed == [1, 2])
    #expect(transport.requests.first?.body.map { String(decoding: $0, as: UTF8.self) } == "[1,2]")
  }

  @Test
  func generatedFunctionReturningOneRowDecodesTheRow() async throws {
    let (client, _) = try recordingClient(
      body: #"{"id":7,"channel_id":1,"data":null,"message":"hi","username":"supabot"}"#)
    let message = try await client.rpc.messageByID(messageID: 7).execute().value

    #expect(message?.id == 7)
    #expect(message?.message == "hi")
  }

  /// PostgREST answers a function that returns a `NULL` row with an object whose every field is
  /// `null`.
  @Test
  func generatedFunctionReturningOneRowDecodesAnAllNullRowAsNil() async throws {
    let (client, _) = try recordingClient(
      body: #"{"id":null,"channel_id":null,"data":null,"message":null,"username":null}"#)
    let message = try await client.rpc.messageByID(messageID: 0).execute().value

    #expect(message == nil)
  }
}
