//
//  SupabaseTestingTests.swift
//  SupabaseTests
//
//  Created by Guilherme Souza on 30/12/26.
//

import Foundation
import Supabase
import SupabaseTesting
import Testing

/// Uses the `SupabaseTesting` library as an app's tests do, with public API only.
@Suite struct SupabaseTestingTests {
  private struct Todo: Codable, Equatable {
    var id: Int
    var task: String
  }

  private func makeClient(transport: any ClientTransport) throws -> SupabaseClient {
    try SupabaseClient(
      supabaseURL: URL(string: "https://test.supabase.co")!,
      supabaseKey: "test-key",
      configuration: .init(
        auth: .init(storage: InMemoryAuthStorage()),
        global: .init(http: .init(transport: transport))
      )
    )
  }

  @Test func recordingTransportAnswersAReadAndRecordsIt() async throws {
    let transport = RecordingTransport { _, _ in
      (HTTPResponse(status: .ok), Data(#"[{"id": 1, "task": "Write tests"}]"#.utf8))
    }
    let supabase = try makeClient(transport: transport)

    let todos: [Todo] = try await supabase.from("todos").select().execute().value

    #expect(todos == [Todo(id: 1, task: "Write tests")])
    let request = try #require(transport.requests.first)
    #expect(transport.requests.count == 1)
    #expect(request.head.path == "/rest/v1/todos?select=%2A")
    #expect(request.body == nil)
  }

  @Test func recordingTransportRecordsTheBodyOfAWrite() async throws {
    let transport = RecordingTransport()
    transport.respond(when: { $0.method == .get }) { _, _ in
      (HTTPResponse(status: .ok), Data("[]".utf8))
    }
    transport.respond(when: { $0.method == .post }) { _, _ in
      (HTTPResponse(status: .created), Data())
    }
    let supabase = try makeClient(transport: transport)

    let response = try await supabase.from("todos").insert(["task": "Write tests"]).execute()

    #expect(response.status == 201)
    let request = try #require(transport.requests.first)
    #expect(request.head.method == .post)
    #expect(request.head.path == "/rest/v1/todos")
    #expect(request.body == Data(#"{"task":"Write tests"}"#.utf8))
  }

  @Test func firstMatchingStubAnswers() async throws {
    let transport = RecordingTransport()
    transport.respond { _, _ in (HTTPResponse(status: .accepted), Data()) }
    transport.respond { _, _ in (HTTPResponse(status: .created), Data()) }

    let (head, body) = try await transport.send(
      HTTPRequest(method: .get, url: URL(string: "https://test.supabase.co")!), body: nil)

    #expect(head.status == .accepted)
    #expect(body == nil)
  }

  // `reportIssue` reaches `withKnownIssue` only on Darwin.
  #if canImport(Darwin)
    @Test func aRequestWithoutAStubFailsTheTest() async throws {
      await withKnownIssue {
        await #expect(throws: RecordingTransport.MissingStubError.self) {
          try await sendWithoutAStub()
        }
      } matching: { issue in
        issue.comments.contains { $0.rawValue.contains("No stub matches request") }
      }
    }
  #else
    @Test func aRequestWithoutAStubThrows() async throws {
      await #expect(throws: RecordingTransport.MissingStubError.self) {
        try await sendWithoutAStub()
      }
    }
  #endif

  private func sendWithoutAStub() async throws {
    let supabase = try makeClient(transport: RecordingTransport())
    try await supabase.from("todos").insert(["task": "Write tests"]).execute()
  }

  @Test func closureTransportErrorReachesTheCallerAsATransportError() async throws {
    let supabase = try makeClient(
      transport: ClosureTransport { _, _ in throw URLError(.notConnectedToInternet) })

    let error = await #expect(throws: PostgrestError.self) {
      try await supabase.from("todos").insert(["task": "Write tests"]).execute()
    }

    #expect(error?.kind == .transport)
    #expect((error?.underlyingError as? URLError)?.code == .notConnectedToInternet)
  }

  @Test func closureTransportStreamsTheResponse() async throws {
    let supabase = try makeClient(
      transport: ClosureTransport { _, _ in
        (HTTPResponse(status: .ok), HTTPBody(Data(#"[{"id": 1, "task": "Stream"}]"#.utf8)))
      })

    let todos: [Todo] = try await supabase.from("todos").select().execute().value

    #expect(todos == [Todo(id: 1, task: "Stream")])
  }
}
