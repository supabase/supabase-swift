//
//  PostgrestRequestBuilder.swift
//  PostgREST
//
//  Created by Guilherme Souza on 20/08/26.
//

public import Foundation
public import HTTPTypes
import Helpers
import Logging

/// A marker protocol conformed to by every phase whose builder can execute a request and set
/// per-request headers/retry behavior.
///
/// Conform a phase type to this — or, more commonly, to ``PostgrestTransformablePhase`` or
/// ``PostgrestFilterablePhase``, both of which refine it — to grant
/// `settingHeader`/`retry`/`execute` on ``PostgrestRequestBuilder`` when `Phase` is that type.
public protocol PostgrestExecutablePhase {}

/// A marker protocol for phases that can still apply ordering, pagination, and response-format
/// transformations. Refines ``PostgrestExecutablePhase``, so every transformable phase is also
/// executable.
public protocol PostgrestTransformablePhase: PostgrestExecutablePhase {}

/// A marker protocol for phases that can still apply WHERE-clause filters. Refines
/// ``PostgrestTransformablePhase``, so every filterable phase is also transformable and
/// executable.
public protocol PostgrestFilterablePhase: PostgrestTransformablePhase {}

/// The phase immediately after ``PostgrestClient/from(_:)->PostgrestQueryBuilder``, before an operation
/// (`select`/`insert`/`update`/`upsert`/`delete`) has been chosen.
///
/// This phase conforms to none of the capability protocols: you cannot filter, transform, set
/// headers, or execute until you pick an operation.
public enum PostgrestQueryPhase {}

/// The phase after a filterable operation (`select`/`update`/`delete`) has been chosen (or after
/// ``PostgrestClient/rpc(_:params:head:get:count:)``). Supports filtering, transforming, and
/// executing.
public enum PostgrestFilterPhase: PostgrestFilterablePhase {}

/// The phase after `insert`/`upsert`, or after any transformation (`order`, `limit`, `single`,
/// ...) has been applied. Supports further transformations and executing, but not filtering:
/// PostgREST ignores filters on an insert, which has no existing rows to match.
public enum PostgrestTransformPhase: PostgrestTransformablePhase {}

/// Builder for all PostgREST requests, parameterized by the request's current phase.
///
/// Don't reference this generic type directly — use the phase-specific type aliases instead:
/// ``PostgrestQueryBuilder``, ``PostgrestFilterBuilder``, and ``PostgrestTransformBuilder``. The
/// `Phase` parameter is a compile-time-only marker (never constructed) that determines which
/// methods are available: filter methods require ``PostgrestFilterablePhase``, transform methods
/// require ``PostgrestTransformablePhase``, and `settingHeader`/`retry`/`execute` require
/// ``PostgrestExecutablePhase``. You don't construct this type directly — call
/// ``PostgrestClient/from(_:)->PostgrestQueryBuilder`` or ``PostgrestClient/rpc(_:params:head:get:count:)`` and chain
/// from there.
///
/// ## Topics
///
/// ### Setting Headers
///
/// - ``settingHeader(name:value:)``
///
/// ### Configuring Retries
///
/// - ``retry(enabled:)``
/// - ``timeout(_:)``
///
/// ### Executing the Request
///
/// - ``execute(options:)->PostgrestResponse<Void>``
/// - ``execute(options:decoder:)``
public struct PostgrestRequestBuilder<Phase>: Sendable {
  let client: PostgrestClient

  /// The request this builder sends. Every method returns a copy with a changed request.
  var request: _PostgrestRequest

  var configuration: PostgrestClient.Configuration { client.configuration }

  init(client: PostgrestClient, request: _PostgrestRequest) {
    self.client = client
    self.request = request
  }

  /// Recasts an existing builder to a different phase, preserving every field.
  ///
  /// Every method that changes phase (e.g. `select` moving from ``PostgrestQueryPhase`` to
  /// ``PostgrestFilterPhase``, or `insert` and any transform method moving to
  /// ``PostgrestTransformPhase``) goes through this initializer instead of resetting state,
  /// because the request's `maybeSingle()` flag must survive a phase change.
  init<From>(carryingFrom other: PostgrestRequestBuilder<From>) {
    self.client = other.client
    self.request = other.request
  }
}

/// Builder for SELECT, INSERT, UPDATE, UPSERT, and DELETE operations on a table or view.
///
/// This is ``PostgrestRequestBuilder`` specialized to ``PostgrestQueryPhase``, the phase a request
/// starts in before an operation has been chosen.
///
/// Obtain one by calling ``PostgrestClient/from(_:)->PostgrestQueryBuilder`` and then chain one of the operation methods.
/// `select`, `update`, and `delete` return a ``PostgrestFilterBuilder`` so you can narrow the
/// affected rows with WHERE clauses before executing. `insert` and `upsert` return a
/// ``PostgrestTransformBuilder``, because an insert has no existing rows to filter.
///
/// ```swift
/// // INSERT a single row
/// try await client
///   .from("todos")
///   .insert(["task": "Buy milk", "done": false])
///   .execute()
///
/// // SELECT with a filter
/// let todos: [Todo] = try await client
///   .from("todos")
///   .select()
///   .eq("done", value: false)
///   .execute()
///   .value
/// ```
///
/// ## Topics
///
/// ### Querying Rows
///
/// - ``PostgrestRequestBuilder/select(_:head:count:)``
///
/// ### Inserting Rows
///
/// - ``PostgrestRequestBuilder/insert(_:returning:count:defaultToNull:encoder:)``
///
/// ### Updating Rows
///
/// - ``PostgrestRequestBuilder/update(_:returning:count:encoder:)``
///
/// ### Upsert Rows
///
/// - ``PostgrestRequestBuilder/upsert(_:onConflict:returning:count:ignoreDuplicates:defaultToNull:encoder:)``
///
/// ### Deleting Rows
///
/// - ``PostgrestRequestBuilder/delete(returning:count:)``
public typealias PostgrestQueryBuilder = PostgrestRequestBuilder<PostgrestQueryPhase>

/// Builder for applying WHERE-clause filters to a PostgREST query, before transforming or
/// executing it.
///
/// This is ``PostgrestRequestBuilder`` specialized to ``PostgrestFilterPhase``.
///
/// Obtain one from ``PostgrestRequestBuilder/select(_:head:count:)``,
/// ``PostgrestRequestBuilder/update(_:returning:count:encoder:)``, or
/// ``PostgrestRequestBuilder/delete(returning:count:)`` on ``PostgrestQueryBuilder``, or from
/// ``PostgrestClient/rpc(_:params:head:get:count:)``. Chain one
/// or more filter methods, then call
/// ``PostgrestRequestBuilder/execute(options:decoder:)`` to send the request.
///
/// All filter methods return `Self` so they can be freely chained:
///
/// ```swift
/// let results: [Todo] = try await client
///   .from("todos")
///   .select()
///   .eq("done", value: false)
///   .order("created_at", ascending: false)
///   .limit(20)
///   .execute()
///   .value
/// ```
///
/// ## Topics
///
/// ### Equality Filters
///
/// - ``PostgrestRequestBuilder/eq(_:value:)``
/// - ``PostgrestRequestBuilder/neq(_:value:)``
/// - ``PostgrestRequestBuilder/is(_:value:)``
/// - ``PostgrestRequestBuilder/isDistinct(_:value:)``
/// - ``PostgrestRequestBuilder/in(_:values:)``
/// - ``PostgrestRequestBuilder/notIn(_:values:)``
/// - ``PostgrestRequestBuilder/match(_:)``
///
/// ### Comparison Filters
///
/// - ``PostgrestRequestBuilder/gt(_:value:)``
/// - ``PostgrestRequestBuilder/gte(_:value:)``
/// - ``PostgrestRequestBuilder/lt(_:value:)``
/// - ``PostgrestRequestBuilder/lte(_:value:)``
///
/// ### Pattern Matching Filters
///
/// - ``PostgrestRequestBuilder/like(_:pattern:)``
/// - ``PostgrestRequestBuilder/likeAllOf(_:patterns:)``
/// - ``PostgrestRequestBuilder/likeAnyOf(_:patterns:)``
/// - ``PostgrestRequestBuilder/ilike(_:pattern:)``
/// - ``PostgrestRequestBuilder/iLikeAllOf(_:patterns:)``
/// - ``PostgrestRequestBuilder/iLikeAnyOf(_:patterns:)``
/// - ``PostgrestRequestBuilder/match(_:pattern:)``
/// - ``PostgrestRequestBuilder/imatch(_:pattern:)``
///
/// ### Array and Range Filters
///
/// - ``PostgrestRequestBuilder/contains(_:value:)``
/// - ``PostgrestRequestBuilder/containedBy(_:value:)``
/// - ``PostgrestRequestBuilder/overlaps(_:value:)``
/// - ``PostgrestRequestBuilder/rangeLt(_:range:)``
/// - ``PostgrestRequestBuilder/rangeGt(_:range:)``
/// - ``PostgrestRequestBuilder/rangeGte(_:range:)``
/// - ``PostgrestRequestBuilder/rangeLte(_:range:)``
/// - ``PostgrestRequestBuilder/rangeAdjacent(_:range:)``
///
/// ### Full-Text Search
///
/// - ``PostgrestRequestBuilder/textSearch(_:query:config:type:)``
/// - ``PostgrestRequestBuilder/fts(_:query:config:)``
///
/// ### Logical Operators
///
/// - ``PostgrestRequestBuilder/not(_:operator:value:)``
/// - ``PostgrestRequestBuilder/or(_:referencedTable:)``
/// - ``PostgrestRequestBuilder/filter(_:operator:value:)``
///
/// ### Operators
///
/// - ``PostgrestOperator``
public typealias PostgrestFilterBuilder = PostgrestRequestBuilder<PostgrestFilterPhase>

/// Builder for ordering, pagination, and response-format transformations, before executing a
/// PostgREST request.
///
/// This is ``PostgrestRequestBuilder`` specialized to ``PostgrestTransformPhase``. It sits between
/// ``PostgrestFilterBuilder`` (WHERE clauses) and
/// ``PostgrestRequestBuilder/execute(options:decoder:)`` (sending the request). All
/// transformation methods narrow the builder to ``PostgrestTransformPhase``, so once you call one
/// you can no longer filter — only transform further or execute.
///
/// ``PostgrestRequestBuilder/insert(_:returning:count:defaultToNull:encoder:)`` and
/// ``PostgrestRequestBuilder/upsert(_:onConflict:returning:count:ignoreDuplicates:defaultToNull:encoder:)``
/// return this builder directly, because PostgREST ignores filters on an insert.
///
/// ```swift
/// let page: [Todo] = try await client
///   .from("todos")
///   .select()
///   .order("created_at", ascending: false)
///   .range(from: 0, to: 9)
///   .execute()
///   .value
/// ```
///
/// ## Topics
///
/// ### Returning Modified Rows
///
/// - ``PostgrestRequestBuilder/select(_:)``
///
/// ### Ordering and Pagination
///
/// - ``PostgrestRequestBuilder/order(_:ascending:nullsFirst:referencedTable:)``
/// - ``PostgrestRequestBuilder/limit(_:referencedTable:)``
/// - ``PostgrestRequestBuilder/range(from:to:referencedTable:)``
///
/// ### Response Format
///
/// - ``PostgrestRequestBuilder/single()``
/// - ``PostgrestRequestBuilder/maybeSingle()``
/// - ``PostgrestRequestBuilder/csv()``
/// - ``PostgrestRequestBuilder/geojson()``
/// - ``PostgrestRequestBuilder/stripNulls()``
///
/// ### Query Analysis
///
/// - ``PostgrestRequestBuilder/explain(analyze:verbose:settings:buffers:wal:format:)``
///
/// ### Limiting Affected Rows
///
/// - ``PostgrestRequestBuilder/maxAffected(_:)``
///
/// ### Testing Mutations
///
/// - ``PostgrestRequestBuilder/dryRun()``
public typealias PostgrestTransformBuilder = PostgrestRequestBuilder<PostgrestTransformPhase>

/// A type-erased PostgREST builder that can execute a request and set per-request
/// headers/retry behavior, regardless of its concrete phase.
///
/// ``PostgrestFilterBuilder`` and ``PostgrestTransformBuilder`` both conform to this
/// automatically; ``PostgrestQueryBuilder`` does not, since it hasn't had an operation
/// (`select`/`insert`/`update`/`upsert`/`delete`) applied yet. Use this when you need to accept
/// "any executable PostgREST builder" regardless of which filter/transform methods were chained
/// to produce it.
public protocol PostgrestExecutableBuilder: Sendable {
  /// See ``PostgrestRequestBuilder/execute(options:)->PostgrestResponse<Void>``.
  func execute(options: FetchOptions) async throws -> PostgrestResponse<Void>

  /// See ``PostgrestRequestBuilder/execute(options:decoder:)``.
  func execute<T: Decodable>(options: FetchOptions, decoder: JSONDecoder?) async throws
    -> PostgrestResponse<T>
}

extension PostgrestRequestBuilder: PostgrestExecutableBuilder
where Phase: PostgrestExecutablePhase {}

extension PostgrestRequestBuilder where Phase: PostgrestExecutablePhase {
  /// Returns a new builder with an HTTP header added to the request, replaced if the request
  /// already has it, or merged into it for `Prefer`.
  ///
  /// Use this method to attach arbitrary headers — for example, to pass custom PostgREST
  /// `Prefer` values or to forward user-supplied metadata. Because the builder is a value type,
  /// this method does not mutate `self` — it returns a new builder. Discarding the return value
  /// is a no-op, so always use the result:
  ///
  /// ```swift
  /// try await client.from("todos")
  ///   .select()
  ///   .settingHeader(name: .init("X-Custom-Header")!, value: "x-custom-header")
  ///   .execute()
  /// ```
  ///
  /// A `Prefer` header is merged with the one the builder already carries instead of replacing
  /// it, so the preferences the SDK built, such as `resolution=merge-duplicates` from
  /// ``PostgrestRequestBuilder/upsert(_:onConflict:returning:count:ignoreDuplicates:defaultToNull:encoder:)``,
  /// are kept. Each comma-separated preference in `value` replaces the one with the same name,
  /// or is added if there is none.
  ///
  /// - Parameters:
  ///   - name: The header field. Names match case-insensitively.
  ///   - value: The value of the header field.
  /// - Returns: A new builder with the header set.
  public func settingHeader(name: HTTPField.Name, value: String) -> Self {
    var copy = self
    if name == .prefer {
      copy.request.setPreference(value)
    } else {
      copy.request.headerFields[name] = value
    }
    return copy
  }

  /// Controls whether automatic retries are enabled for this specific request.
  ///
  /// When enabled, GET and HEAD requests that receive an HTTP 503 or 520 response, or encounter
  /// a network error, are retried up to three times with jittered exponential back-off. That
  /// rule is fixed; the global default is set via ``PostgrestClient/Configuration/retryEnabled``
  /// and this method overrides it per request.
  ///
  /// - Parameter enabled: Pass `false` to disable retries for this request.
  /// - Returns: A new builder value carrying the setting.
  public func retry(enabled: Bool) -> Self {
    var copy = self
    copy.request.retryEnabled = enabled
    return copy
  }

  /// Sets the idle timeout for this specific request.
  ///
  /// The request fails once no data has moved for `duration`. The client-wide default is
  /// ``HTTPClientConfiguration/timeout`` on ``PostgrestClient/Configuration/http`` (60 seconds
  /// when unset); this method overrides it per request. Each retry attempt gets the full duration.
  ///
  /// ```swift
  /// let rows: [Todo] = try await client.from("todos").select()
  ///   .timeout(.seconds(5))
  ///   .execute()
  ///   .value
  /// ```
  ///
  /// - Parameter duration: The idle timeout.
  /// - Returns: The same builder value so calls can be chained.
  public func timeout(_ duration: Duration) -> Self {
    var copy = self
    copy.request.timeout = duration
    return copy
  }

  /// Executes the request and discards the response body.
  ///
  /// Use this overload for mutations (INSERT, UPDATE, DELETE) when you do not need the
  /// affected rows, or when you have already called ``PostgrestRequestBuilder/csv()`` or
  /// a similar method that changes the response format.
  ///
  /// - Parameter options: Options controlling whether to include a row count and whether to
  ///   use the HEAD method. Defaults to ``FetchOptions/init(head:count:)``.
  /// - Returns: A ``PostgrestResponse`` whose `value` is `Void`.
  /// - Throws: ``PostgrestError`` with kind `.server` if PostgREST returns a non-2xx status, or
  ///   `.transport` if the request never completes. With ``FetchOptions/head``, kind
  ///   `.invalidRequest` when a function call has an argument that cannot be a query parameter.
  @discardableResult
  public func execute(
    options: FetchOptions = FetchOptions()
  ) async throws -> PostgrestResponse<Void> {
    try await execute(options: options) { _ in () }
  }

  /// Executes the request and decodes the response body into the inferred type.
  ///
  /// ```swift
  /// let todos: [Todo] = try await client
  ///   .from("todos")
  ///   .select()
  ///   .execute()
  ///   .value
  /// ```
  ///
  /// - Parameters:
  ///   - options: Options controlling whether to include a row count and whether to
  ///     use the HEAD method. Defaults to ``FetchOptions/init(head:count:)``.
  ///   - decoder: The `JSONDecoder` used to decode the response body into `T`. Overrides
  ///     ``PostgrestClient/Configuration/decoder`` when non-`nil`. Never used to decode
  ///     ``PostgrestError/ServerError`` — that always uses a fixed internal decoder.
  /// - Returns: A ``PostgrestResponse`` whose `value` is the decoded `T`.
  /// - Throws: ``PostgrestError`` with kind `.decoding` if the body cannot be decoded as `T`, or
  ///   another kind for server, transport and unexpected responses. With ``FetchOptions/head``,
  ///   kind `.invalidRequest` when a function call has an argument that cannot be a query
  ///   parameter.
  @discardableResult
  public func execute<T: Decodable>(
    options: FetchOptions = FetchOptions(),
    decoder: JSONDecoder? = nil
  ) async throws -> PostgrestResponse<T> {
    let decoder = decoder ?? configuration.decoder
    return try await execute(options: options) { [configuration] data in
      do {
        return try decoder.decode(T.self, from: data)
      } catch {
        configuration.logger.debug(
          "Failed to decode type '\(T.self)' with error: \(LogRedaction.summary(of: error))")
        throw PostgrestError(
          kind: .decoding,
          message: "Failed to decode the PostgREST response as \(T.self).",
          underlyingError: error
        )
      }
    }
  }

  private func execute<T>(
    options: FetchOptions,
    decode: (Data) throws -> T
  ) async throws -> PostgrestResponse<T> {
    var request = request
    if options.head {
      try request.makeCountOnly()
    }
    if let count = options.count {
      request.setPreference("count=\(count.rawValue)")
    }
    return try await request.execute(on: client, decode: decode)
  }
}
