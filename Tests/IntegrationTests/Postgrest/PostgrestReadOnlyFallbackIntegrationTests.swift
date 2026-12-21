import Foundation
@_spi(Experimental) import PostgrestMacros
import Testing

@Function("echo_arguments")
struct EchoArguments {
  typealias Result = JSONObject
  var payload: JSONValue?
  var limit: JSONValue?
  var note: JSONValue?
}

/// A read-only call whose argument cannot travel as a query parameter is sent as a `POST`, so the
/// argument reaches `echo_arguments` instead of being read as an option or a filter.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct PostgrestReadOnlyFallbackIntegrationTests {
  let client = try! PostgrestClient(
    configuration: .init(
      url: URL(string: "\(DotEnv.supabaseURL)/rest/v1")!,
      headers: [.apikey: DotEnv.supabasePublishableKey]
    )
  )

  @Test(arguments: [
    EchoArguments(payload: [1, 2]),
    EchoArguments(limit: 3),
    EchoArguments(note: "eq.5"),
    EchoArguments(note: "not.available"),
  ])
  func readOnlyArgumentsReachTheFunction(arguments: EchoArguments) async throws {
    let expected: JSONObject = [
      "payload": arguments.payload ?? .null,
      "limit": arguments.limit ?? .null,
      "note": arguments.note ?? .null,
    ]

    let typed = try await client.rpc(arguments).readOnly().execute().value
    let untyped: JSONObject =
      try await client.rpc("echo_arguments", params: arguments, get: true).execute().value

    #expect(typed == expected)
    #expect(untyped == expected)
  }

  /// A count on a call that fell back to `POST` stays a `POST`, so `note` reaches `repeat_note`
  /// and PostgREST still reports the count. Over `HEAD`, `eq.5` would be read as a filter.
  @Test
  func aCountAfterTheFallbackReachesTheFunction() async throws {
    let params = ["note": "eq.5"]

    let head = try await client.rpc("repeat_note", params: params, head: true, count: .exact)
      .execute()
    let readOnly = try await client.rpc("repeat_note", params: params, get: true)
      .execute(options: FetchOptions(head: true, count: .exact))

    #expect(head.count == 3)
    #expect(readOnly.count == 3)
  }
}
