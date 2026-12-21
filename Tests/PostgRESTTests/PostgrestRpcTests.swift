//
//  PostgrestRpcTests.swift
//  PostgREST
//
//  Created by Guilherme Souza on 07/10/26.
//

import Foundation
import Testing

@_spi(Experimental) @testable import PostgREST

/// The typed `rpc(_:)` over hand-written `_PostgrestFunction` conformances, so this target needs
/// no macro import. `from(SearchTodos.self)` does not compile — `SearchTodos` is not a
/// `_PostgrestRelation` — which Swift cannot assert at runtime; everything below is the half it can.
@Suite
struct PostgrestRpcTests {
  struct Todo: _PostgrestRelation {
    static let relationName = "todos"
    static let selectString = "*"
    var id: Int
    var isDone: Bool

    enum CodingKeys: String, CodingKey {
      case id
      case isDone = "is_done"
    }

    struct Columns: Sendable {
      let id = _PostgrestColumn<Todo, Int>("id")
      let isDone = _PostgrestColumn<Todo, Bool>("is_done")
    }
    static let columns = Columns()
  }

  struct SearchTodos: _PostgrestFunction {
    typealias Result = [Todo]
    static let functionName = "search_todos"
    var keyword: String
    var limit: Int
    var tags: [String]
  }

  struct FindTodos: _PostgrestFunction {
    typealias Result = [Todo]
    static let functionName = "find_todos"
    var keyword: String
    var page: Int
  }

  struct CountTodos: _PostgrestFunction {
    typealias Result = Int
    static let functionName = "count_todos"
    var done: Bool
  }

  /// A function that is not set-returning and returns a row: `RETURNS todos`.
  struct TodoByID: _PostgrestFunction {
    typealias Result = Todo?
    static let functionName = "todo_by_id"
    var id: Int
  }

  /// A value that is not a relation's row, such as a `json` result decoded into a struct.
  struct Note: Decodable, Sendable {
    var text: String?
  }

  struct LatestNote: _PostgrestFunction {
    typealias Result = Note?
    static let functionName = "latest_note"
  }

  /// No `Result`, so it defaults to `Void`; no arguments, so it encodes as `{}`.
  struct Ping: _PostgrestFunction {
    static let functionName = "ping"
  }

  enum PrivateSchema: _PostgrestSchema {
    static let name = "private"
  }

  struct Audit: _PostgrestFunction {
    typealias Schema = PrivateSchema
    typealias Result = Int
    static let functionName = "audit"
  }

  /// A conformance that does not encode as an object, which `@Function` can never produce.
  struct Pair: _PostgrestFunction {
    typealias Result = Int
    static let functionName = "pair"
    func encode(to encoder: any Encoder) throws {
      var container = encoder.unkeyedContainer()
      try container.encode(1)
      try container.encode(2)
    }
  }

  /// A set-returning function with an array argument, which cannot travel as a query parameter.
  struct TodosByIDs: _PostgrestFunction {
    typealias Result = [Todo]
    static let functionName = "todos_by_ids"
    var ids: [Int]
  }

  /// Any JSON object as the arguments of `raw`.
  struct RawArguments: _PostgrestFunction {
    static let functionName = "raw"
    var arguments: JSONObject
    func encode(to encoder: any Encoder) throws {
      var container = encoder.singleValueContainer()
      try container.encode(arguments)
    }
  }

  /// Numbers that a `Double` cannot hold exactly.
  struct Precise: _PostgrestFunction {
    typealias Result = [String]
    static let functionName = "precise"
    var big: UInt64
    var amount: Decimal
  }

  private let search = SearchTodos(keyword: "milk", limit: 3, tags: ["a", "b c"])

  /// Arguments that all travel as query parameters, unlike `search`'s `limit` and `tags`.
  private let find = FindTodos(keyword: "milk", page: 3)

  private let precise = Precise(
    big: 9_223_372_036_854_775_809,
    amount: Decimal(string: "12345678901234567.89")!
  )

  /// A `GET` call sends each number with the digits it was encoded with, so PostgREST runs the
  /// function on the same value a `POST` would send.
  @Test
  func readOnlyKeepsTheExactDigitsOfLargeNumbers() async throws {
    let expected =
      "amount=12345678901234567.89&big=9223372036854775809"

    let typed = try QueryCapture()
    _ = try await typed.client.rpc(precise).readOnly().execute()
    #expect(typed.query == expected)

    let untyped = try QueryCapture()
    _ = try await untyped.client.rpc("precise", params: precise, get: true).execute()
    #expect(untyped.query == expected)
  }

  @Test
  func postsTheArgumentsAsTheBody() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.rpc(search).execute()
    #expect(capture.httpMethod == "POST")
    #expect(capture.path == "/rpc/search_todos")
    #expect(capture.query == nil)
    #expect(capture.bodyString == #"{"keyword":"milk","limit":3,"tags":["a","b c"]}"#)
    #expect(capture.header("Content-Type") == "application/json")
  }

  /// The arguments render exactly as the untyped `rpc(_:params:get:)` renders them, so the two
  /// spellings produce the same request.
  @Test
  func readOnlySendsAGetWithTheArgumentsInTheQuery() async throws {
    let typed = try QueryCapture()
    _ = try await typed.client.rpc(find).readOnly().execute()
    #expect(typed.httpMethod == "GET")
    #expect(typed.bodyString == nil)
    #expect(typed.query == "keyword=milk&page=3")

    let untyped = try QueryCapture()
    _ = try await untyped.client.rpc("find_todos", params: find, get: true).execute()
    #expect(
      Set(typed.query?.split(separator: "&") ?? [])
        == Set(untyped.query?.split(separator: "&") ?? [])
    )
  }

  @Test
  func filtersOrderingAndPagingApplyToTheRows() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.rpc(search)
      .where { $0.isDone.eq(false) }
      .order { $0.id.desc() }
      .limit(5)
      .execute()
    #expect(capture.httpMethod == "POST")
    #expect(capture.query == "is_done=eq.false&order=id.desc&limit=5")
    #expect(capture.bodyString?.contains(#""keyword":"milk""#) == true)
  }

  /// A generated method is a call to `rpc(_:)`, so it sends the same request.
  @Test
  func aGeneratedMethodCallsRpc() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.rpc
      .searchTodos(keyword: "milk", limit: 3, tags: ["a", "b c"])
      .where { $0.isDone.eq(false) }
      .order { $0.id.desc() }
      .execute()
    #expect(capture.httpMethod == "POST")
    #expect(capture.path == "/rpc/search_todos")
    #expect(capture.query == "is_done=eq.false&order=id.desc")
    #expect(capture.bodyString == #"{"keyword":"milk","limit":3,"tags":["a","b c"]}"#)
  }

  @Test
  func readOnlyKeepsTheArgumentsAheadOfTheFilters() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.rpc(find).readOnly()
      .rows().where { $0.isDone.eq(false) }.execute()
    #expect(capture.httpMethod == "GET")
    #expect(capture.query == "keyword=milk&page=3&is_done=eq.false")
  }

  @Test
  func aScalarResultDecodes() async throws {
    let capture = try QueryCapture(body: "3")
    let count = try await capture.client.rpc(CountTodos(done: true)).execute().value
    #expect(count == 3)
    #expect(capture.bodyString == #"{"done":true}"#)
  }

  @Test
  func aOneRowResultDecodesTheRow() async throws {
    let capture = try QueryCapture(body: #"{"id":1,"is_done":true}"#)
    let todo = try await capture.client.rpc(TodoByID(id: 1)).execute().value
    #expect(todo?.id == 1)
    #expect(todo?.isDone == true)
  }

  /// PostgREST answers a function that returns a NULL row with an object whose every field is
  /// null, since Postgres expands the NULL to one row of NULL columns. With its nulls stripped the
  /// object is empty.
  @Test(arguments: [
    #"{"id":null,"is_done":null}"#,
    #" { "id" : null , "is_done" : null } "#,
    "{}",
    "null",
  ])
  func noRowDecodesAsNil(body: String) async throws {
    let posted = try QueryCapture(body: body)
    #expect(try await posted.client.rpc(TodoByID(id: 2)).execute().value == nil)

    let read = try QueryCapture(body: body)
    #expect(try await read.client.rpc(TodoByID(id: 2)).readOnly().execute().value == nil)
  }

  /// Only a relation's row means "no row" when every field is null; any other value keeps them.
  @Test
  func aValueThatIsNotARowKeepsItsNullFields() async throws {
    let capture = try QueryCapture(body: #"{"text":null}"#)
    let note = try await capture.client.rpc(LatestNote()).execute().value
    #expect(note != nil)
    #expect(note?.text == nil)
  }

  @Test
  func aRowWithSomeNullFieldsIsNotNil() async throws {
    let capture = try QueryCapture(body: #"{"id":3,"is_done":null}"#)
    await #expect(throws: PostgrestError.self) {
      try await capture.client.rpc(TodoByID(id: 3)).execute()
    }
  }

  @Test
  func aVoidFunctionIgnoresTheEmptyBody() async throws {
    let capture = try QueryCapture(body: "")
    _ = try await capture.client.rpc(Ping()).execute()
    #expect(capture.path == "/rpc/ping")
    #expect(capture.bodyString == "{}")
  }

  @Test
  func theFunctionsSchemaSetsTheProfileHeader() async throws {
    let posted = try QueryCapture(body: "1")
    _ = try await posted.client.rpc(Audit()).execute()
    #expect(posted.header("Content-Profile") == "private")

    let read = try QueryCapture(body: "1")
    _ = try await read.client.rpc(Audit()).readOnly().execute()
    #expect(read.header("Accept-Profile") == "private")
  }

  /// A function with no arguments sends a `GET` with an empty query, as the untyped
  /// `rpc(_:get:)` does.
  @Test
  func readOnlyWithNoArgumentsSendsAnEmptyQuery() async throws {
    let typed = try QueryCapture(body: "")
    _ = try await typed.client.rpc(Ping()).readOnly().execute()
    #expect(typed.httpMethod == "GET")
    #expect(typed.bodyString == nil)

    let untyped = try QueryCapture(body: "")
    _ = try await untyped.client.rpc("ping", get: true).execute()
    #expect(untyped.httpMethod == "GET")
    #expect(untyped.bodyString == nil)
    #expect(typed.query == nil)
    #expect(untyped.query == nil)
  }

  /// A second `readOnly()` keeps the arguments the first one moved into the query.
  @Test
  func readOnlyTwiceKeepsTheArguments() async throws {
    let capture = try QueryCapture()
    _ = try await capture.client.rpc(find).readOnly().readOnly().execute()
    #expect(capture.httpMethod == "GET")
    #expect(capture.bodyString == nil)
    #expect(capture.query == "keyword=milk&page=3")
  }

  /// A read-only call sends the `POST` a call without the option sends when an argument cannot
  /// reach the function as a query parameter: PostgREST would read it as an option or a filter, or
  /// its value has no query-string form that fits every parameter type.
  @Test(
    arguments: [
      ["select": "id"], ["columns": "a"], ["on_conflict": "id"], ["order": "id"], ["limit": 3],
      ["offset": 1], ["and": "x"], ["or": "x"], ["a.b": 1], ["note": .null], ["ids": [1, 2]],
      ["payload": ["a": 1]], ["q": "eq.5"], ["q": "not.available"], ["q": "like(any).{a*}"],
      ["q": "fts(english).cat"], ["q": "isdistinct.x"], ["keyword": "milk", "ids": []],
    ] as [JSONObject])
  func readOnlyPostsWhenAnArgumentCannotBeAQueryParameter(arguments: JSONObject) async throws {
    let expectedBody = try JSONEncoder.supabase().encodeRequestBody(arguments)

    let typed = try QueryCapture(body: "")
    _ = try await typed.client.rpc(RawArguments(arguments: arguments)).readOnly().execute()
    #expect(typed.httpMethod == "POST")
    #expect(typed.query == nil)
    #expect(typed.bodyString == String(decoding: expectedBody, as: UTF8.self))

    let untyped = try QueryCapture(body: "")
    _ = try await untyped.client.rpc("raw", params: arguments, get: true).execute()
    #expect(untyped.httpMethod == "POST")
    #expect(untyped.query == nil)
    #expect(untyped.bodyString == String(decoding: expectedBody, as: UTF8.self))

    // `head: true` asks for a `HEAD`, which PostgREST runs read-only, so it never falls back.
    let head = try QueryCapture(body: "")
    _ = try await head.client.rpc("raw", params: arguments, head: true, count: .exact).execute()
    #expect(head.httpMethod == "HEAD")
    #expect(head.query != nil)
    #expect(head.bodyString == nil)
  }

  /// A count on a call that fell back to `POST` keeps the `POST`, so the arguments still reach
  /// the function: a `HEAD` has no body to carry them.
  @Test
  func countAfterAFallbackKeepsThePost() async throws {
    let typed = try QueryCapture(responseHeaders: ["Content-Range": "0-1/2"])
    let count = try await typed.client.rpc(TodosByIDs(ids: [1, 2])).readOnly().rows()
      .count(.exact)
    #expect(count == 2)
    #expect(typed.httpMethod == "POST")
    #expect(typed.header("Prefer") == "count=exact")
    #expect(typed.bodyString == #"{"ids":[1,2]}"#)

    let untyped = try QueryCapture(responseHeaders: ["Content-Range": "0-1/2"])
    let response = try await untyped.client
      .rpc("todos_by_ids", params: ["ids": [1, 2]] as JSONObject, get: true)
      .execute(options: FetchOptions(head: true, count: .exact))
    #expect(response.count == 2)
    #expect(untyped.httpMethod == "POST")
    #expect(untyped.header("Prefer") == "count=exact")
    #expect(untyped.bodyString == #"{"ids":[1,2]}"#)
  }

  /// A count on a function call made without the read-only option is a `HEAD`, as before, so a
  /// count never runs a function that writes.
  @Test
  func countOnAPlainCallIsAHead() async throws {
    let typed = try QueryCapture(responseHeaders: ["Content-Range": "0-1/2"])
    _ = try await typed.client.rpc(TodosByIDs(ids: [1, 2])).rows().count(.exact)
    #expect(typed.httpMethod == "HEAD")

    let untyped = try QueryCapture(responseHeaders: ["Content-Range": "0-1/2"])
    _ = try await untyped.client.rpc("todos_by_ids", params: ["ids": [1, 2]] as JSONObject)
      .execute(options: FetchOptions(head: true, count: .exact))
    #expect(untyped.httpMethod == "HEAD")
  }

  /// A count after a fallback reads the count even when at most one row was asked for: the rows
  /// the `POST` returns are not checked.
  @Test
  func countAfterAFallbackIgnoresTheOneRowLimit() async throws {
    let rows = #"[{"id":1,"is_done":true},{"id":2,"is_done":false}]"#

    let typed = try QueryCapture(body: rows, responseHeaders: ["Content-Range": "0-1/2"])
    let count = try await typed.client.rpc(TodosByIDs(ids: [1, 2])).readOnly().rows()
      .maybeSingle().count(.exact)
    #expect(count == 2)
    #expect(typed.httpMethod == "POST")

    let untyped = try QueryCapture(body: rows, responseHeaders: ["Content-Range": "0-1/2"])
    let response = try await untyped.client
      .rpc("todos_by_ids", params: ["ids": [1, 2]] as JSONObject, get: true)
      .maybeSingle()
      .execute(options: FetchOptions(head: true, count: .exact))
    #expect(response.count == 2)
    #expect(untyped.httpMethod == "POST")
  }

  /// A count on a call that travels in the query string is a `HEAD`, as before.
  @Test
  func countWithoutABodyIsAHead() async throws {
    let capture = try QueryCapture(responseHeaders: ["Content-Range": "0-1/2"])
    let count = try await capture.client.rpc(find).readOnly().rows().count(.exact)
    #expect(count == 2)
    #expect(capture.httpMethod == "HEAD")
    #expect(capture.query == "keyword=milk&page=3")
  }

  /// Values that only resemble a filter, and names that only resemble an option, still travel in
  /// the query string.
  @Test(
    arguments: [
      (["q": "equal"], "q=equal"), (["q": "eq"], "q=eq"), (["q": "EQ.5"], "q=EQ.5"),
      (["q": "notable.x"], "q=notable.x"), (["q": "isx.y"], "q=isx.y"),
      (["q": "fts(english"], "q=fts(english"), (["q": "null"], "q=null"), (["q": ""], "q="),
      (["selected": 1], "selected=1"), (["n": 1.5], "n=1.5"), (["b": false], "b=false"),
    ] as [(JSONObject, String)])
  func readOnlyGetsWhenEveryArgumentIsAQueryParameter(
    arguments: JSONObject, query: String
  ) async throws {
    let typed = try QueryCapture(body: "")
    _ = try await typed.client.rpc(RawArguments(arguments: arguments)).readOnly().execute()
    #expect(typed.httpMethod == "GET")
    #expect(typed.bodyString == nil)

    let untyped = try QueryCapture(body: "")
    _ = try await untyped.client.rpc("raw", params: arguments, get: true).execute()
    #expect(untyped.httpMethod == "GET")
    #expect(untyped.bodyString == nil)
    #expect(typed.query == query)
    #expect(untyped.query == query)

    let head = try QueryCapture(body: "")
    _ = try await head.client.rpc("raw", params: arguments, head: true).execute()
    #expect(head.httpMethod == "HEAD")
    #expect(head.query == query)
  }

  /// The fallback `POST` keeps the count the call asked for, as a call without the option does.
  @Test
  func theFallbackPostKeepsTheCount() async throws {
    let capture = try QueryCapture(body: "")
    _ = try await capture.client.rpc(
      "raw", params: ["ids": [1, 2]] as JSONObject, get: true, count: .exact
    )
    .execute()
    #expect(capture.httpMethod == "POST")
    #expect(capture.header("Prefer") == "count=exact")
    #expect(capture.bodyString == #"{"ids":[1,2]}"#)
  }

  /// Arguments that are not a JSON object cannot go in a query string. Both spellings throw the
  /// same error before they send anything; neither falls back to a `POST`.
  @Test
  func aNonObjectArgumentThrowsOnBothPaths() throws {
    let capture = try QueryCapture(body: "1")
    let call = try capture.client.rpc(Pair())

    let typed = #expect(throws: PostgrestError.self) { try call.readOnly() }
    let untyped = #expect(throws: PostgrestError.self) {
      try capture.client.rpc("pair", params: [1, 2], get: true)
    }
    #expect(typed?.kind == .invalidRequest)
    #expect(typed?.kind == untyped?.kind)
    #expect(typed?.message == untyped?.message)
    #expect(capture.httpMethod == nil)
  }
}

/// What the schema generator writes for `search_todos`, next to the `SearchTodos` arguments.
extension _PostgrestFunctions {
  fileprivate func searchTodos(keyword: String, limit: Int, tags: [String]) throws
    -> _PostgrestFunctionQuery<[PostgrestRpcTests.Todo]>
  {
    try call(PostgrestRpcTests.SearchTodos(keyword: keyword, limit: limit, tags: tags))
  }
}
