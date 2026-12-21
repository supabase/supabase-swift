//
//  _PostgrestFunction.swift
//  PostgREST
//
//  Created by Guilherme Souza on 07/10/26.
//

import Foundation
import Helpers

/// A database function and its arguments, called through `rpc/<name>`.
///
/// `@Function` generates the conformance; the properties are the arguments and encode as the
/// request's JSON object. A function is not a relation: it takes arguments, so a value of it is
/// what `rpc(_:)` wants and `from(_:)` does not accept.
///
/// ```swift
/// @Function("search_todos")
/// struct SearchTodos {
///   typealias Result = [Todo]
///   var keyword: String
/// }
///
/// let hits = try await client.rpc(SearchTodos(keyword: "groceries")).execute().value
/// ```
///
/// > Warning: Part of the typed query API, which is experimental. Its shape may change in a minor release.
public protocol _PostgrestFunction: Encodable, Sendable {
  /// The function's name as PostgREST addresses it, without the `rpc/` prefix.
  static var functionName: String { get }

  /// The schema the function lives in. Defaults to ``_PublicSchema``.
  associatedtype Schema: _PostgrestSchema = _PublicSchema

  /// What the function returns, decoded from the response. Defaults to `Void` for a function that
  /// returns nothing. Spell a set-returning function as an array of a relation, `[Todo]`, to filter
  /// and order its rows, and one that returns one row as an optional relation, `Todo?`, so a `NULL`
  /// result decodes as `nil`.
  associatedtype Result: Sendable = Void
}

/// A call to a ``_PostgrestFunction``, before it is sent.
///
/// Built by ``PostgrestClient/rpc(_:)``. A set-returning function flows into ``_PostgrestQuery``
/// through ``where(_:)``, ``order(_:)`` or ``rows()``, which is where filters, ordering and paging
/// live; any other result executes directly.
///
/// > Warning: Part of the typed query API, which is experimental. Its shape may change in a minor release.
public struct _PostgrestFunctionQuery<Result: Sendable>: Sendable {
  let client: PostgrestClient

  /// The request this call sends.
  public var request: _PostgrestRequest

  /// Sends the call as a `GET`, with the arguments in the query string rather than the body.
  ///
  /// PostgREST then runs the function in a read-only transaction, which lets it be served by a
  /// read replica and makes a `count` possible. Use it for a function that only reads.
  ///
  /// The arguments are the JSON object the function encodes to, rendered one query item per key
  /// exactly as the untyped `rpc(_:params:get:)` renders them. When an argument cannot reach the
  /// function as a query parameter, the call stays the `POST` it was: a reserved name such as
  /// `limit` or `select`, a name with a `.`, a `nil`, array or object value, or a string that
  /// starts like a filter, such as `eq.5`.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when the function does not encode as
  ///   a JSON object, as the untyped `rpc(_:params:get:)` does. `@Function` always encodes an
  ///   object, so only a hand-written conformance can throw. Nothing is sent.
  public func readOnly() throws -> Self {
    // `rpc(_:)` always sets a body, so a call without one is already read-only.
    guard let body = request.body else { return self }
    var copy = self
    guard let arguments = try PostgrestClient.readOnlyQueryArguments(forJSONObject: body) else {
      copy.request.isReadOnlyFallback = true
      return copy
    }
    copy.request.method = .get
    copy.request.body = nil
    copy.request.leadingQuery = arguments
    return copy
  }
}

extension _PostgrestFunctionQuery where Result: Decodable {
  /// Sends the call and decodes its result.
  ///
  /// A function that is not set-returning and returns a row, spelled as an optional relation such
  /// as `Todo?`, decodes as `nil` when it returns `NULL`. PostgREST answers that with an object
  /// whose every field is `null`, which Postgres also counts as `NULL`.
  ///
  /// - Throws: ``PostgrestError`` when the request fails or the response cannot be decoded.
  @discardableResult
  public func execute() async throws -> PostgrestResponse<Result> {
    try await request.execute(on: client) { [client] in
      let body = Self.isNoRow($0) ? Data("null".utf8) : $0
      return try client.configuration.typedDecoder.decode(Result.self, from: body)
    }
  }

  /// Whether `Result` is an optional relation row and `body` is an object with no non-null field.
  private static func isNoRow(_ body: Data) -> Bool {
    guard Result.self is any OptionalRelationRow.Type,
      let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    else { return false }
    return object.values.allSatisfy { $0 is NSNull }
  }
}

/// An optional relation row, the result of a function that returns one row or `NULL`.
private protocol OptionalRelationRow {}

extension Optional: OptionalRelationRow where Wrapped: _PostgrestRelation {}

extension _PostgrestFunctionQuery where Result == Void {
  /// Sends the call to a function that returns nothing.
  ///
  /// - Throws: ``PostgrestError`` when the request fails.
  @discardableResult
  public func execute() async throws -> PostgrestResponse<Void> {
    try await request.execute(on: client) { _ in () }
  }
}

extension _PostgrestFunctionQuery {
  /// The rows of a set-returning function as a query, so they can be filtered, ordered, paged
  /// and counted like a relation's.
  public func rows<Row: _PostgrestRelation>() -> _PostgrestQuery<Row, [Row]>
  where Result == [Row] {
    _PostgrestQuery(client: client, request: request)
  }

  /// Keeps only the returned rows matching the filter. See ``_PostgrestFilterableRequest/where(_:)``.
  public func `where`<Row: _PostgrestRelation>(
    _ build: (Row.Columns) -> _PostgrestFilter<Row>
  ) -> _PostgrestQuery<Row, [Row]> where Result == [Row] {
    rows().where(build)
  }

  /// Orders the returned rows, like `_PostgrestQuery.order(_:)`.
  public func order<Row: _PostgrestRelation>(
    _ build: (Row.Columns) -> _PostgrestOrdering<Row>
  ) -> _PostgrestQuery<Row, [Row]> where Result == [Row] {
    rows().order(build)
  }
}

extension PostgrestClient {
  /// Calls a database function with typed arguments.
  ///
  /// The call is a `POST` to `rpc/<name>` carrying `function` as its JSON body. Chain
  /// ``_PostgrestFunctionQuery/readOnly()`` to send it as a `GET` instead.
  ///
  /// ```swift
  /// let hits = try await client.rpc(SearchTodos(keyword: "groceries")).execute().value
  /// ```
  ///
  /// > Warning: The typed query API is experimental. Its shape may change in a minor release.
  /// > Opt in with `@_spi(Experimental) import Supabase`.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `function` does not encode.
  ///   Nothing is sent.
  @_spi(Experimental)
  public func rpc<F: _PostgrestFunction>(_ function: F) throws -> _PostgrestFunctionQuery<F.Result>
  {
    let client = scoped(toDeclaredSchema: F.Schema.name)
    var request = client.makeRequest("rpc/\(F.functionName)", method: .post)
    request.body = try client.configuration.typedEncoder.encodeRequestBody(function)
    return _PostgrestFunctionQuery(client: client, request: request)
  }

  // See the unavailable `from(_:_:)` twin: it names the missing SPI import.

  /// Unavailable. Opt in to the typed query API with `@_spi(Experimental) import Supabase`, then
  /// use ``rpc(_:)``.
  @available(
    *, unavailable,
    message:
      "The typed query API is experimental. Opt in with `@_spi(Experimental) import Supabase`."
  )
  public func rpc<F: _PostgrestFunction>(_ function: F, _: Void = ()) throws
    -> _PostgrestFunctionQuery<F.Result>
  {
    fatalError()
  }
}

/// The namespace generated function methods live in, reached as `client.rpc`.
///
/// The schema generator writes one method per database function in an extension of this type.
/// Each method builds the function's ``_PostgrestFunction`` value and passes it to ``call(_:)``.
///
/// ```swift
/// let hits = try await client.rpc.searchTodos(keyword: "milk")
///   .where { $0.isDone.eq(false) }
///   .execute()
/// ```
///
/// > Warning: Part of the typed query API, which is experimental. Its shape may change in a minor release.
public struct _PostgrestFunctions: Sendable {
  let client: PostgrestClient

  /// Calls `function`, which is what every generated method does.
  ///
  /// Generated code calls this rather than ``PostgrestClient/rpc(_:)``, so the file it lives in
  /// does not need `@_spi(Experimental) import`.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `function` does not encode.
  public func call<F: _PostgrestFunction>(_ function: F) throws -> _PostgrestFunctionQuery<F.Result>
  {
    try client.rpc(function)
  }
}

extension PostgrestClient {
  /// The generated database function methods. See ``_PostgrestFunctions``.
  ///
  /// > Warning: The typed query API is experimental. Its shape may change in a minor release.
  /// > Opt in with `@_spi(Experimental) import Supabase`.
  @_spi(Experimental)
  public var rpc: _PostgrestFunctions { _PostgrestFunctions(client: self) }
}
