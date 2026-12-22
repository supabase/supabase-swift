public import Foundation
import HTTPTypes
public import Helpers
public import Logging

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// The main entry point for interacting with a PostgREST server.
///
/// ``PostgrestClient`` lets you query and mutate data exposed by PostgREST. Start by calling
/// ``from(_:)->PostgrestQueryBuilder`` to target a table or view, or ``rpc(_:params:head:get:count:)`` to invoke a
/// stored function.
///
/// ```swift
/// let client = try PostgrestClient(
///   configuration: .init(
///     url: URL(string: "https://<project>.supabase.co/rest/v1")!,
///     headers: [.apikey: "<anon-key>"]
///   )
/// )
///
/// // SELECT * FROM todos
/// let todos: [Todo] = try await client
///   .from("todos")
///   .select()
///   .execute()
///   .value
/// ```
///
/// ## Topics
///
/// ### Creating a Client
///
/// - ``init(configuration:)``
/// - ``Configuration``
///
/// ### Querying and Mutating Data
///
/// - ``from(_:)->PostgrestQueryBuilder``
/// - ``rpc(_:params:head:get:count:)``
/// - ``rpc(_:head:get:count:)``
///
/// ### Switching the Schema
///
/// - ``schema(_:)->PostgrestClient``
///
/// ### Inspecting Configuration
///
/// - ``configuration``
public struct PostgrestClient: Sendable {
  /// Configuration options for a ``PostgrestClient`` instance.
  ///
  /// Create a ``Configuration`` value and pass it to ``PostgrestClient/init(configuration:)`` when
  /// you need fine-grained control over the client, such as supplying a custom ``http`` transport
  /// or middleware chain, or a custom ``encoder`` and ``decoder``. Start a custom coder from
  /// `JSONEncoder.supabase()` or `JSONDecoder.supabase()`, so `Date` values keep working.
  ///
  /// ## Topics
  ///
  /// ### Creating Configuration
  ///
  /// - ``init(url:schema:headers:http:logger:encoder:decoder:retryEnabled:)``
  ///
  /// ### Configuration Properties
  ///
  /// - ``url``
  /// - ``schema``
  /// - ``headers``
  /// - ``http``
  /// - ``logger``
  /// - ``encoder``
  /// - ``decoder``
  /// - ``retryEnabled``
  public struct Configuration: Sendable {
    /// The base URL of the PostgREST endpoint.
    public var url: URL

    /// The PostgreSQL schema to query, or `nil` to use the PostgREST default (`public`).
    public var schema: String?

    /// Additional HTTP headers sent with every request.
    ///
    /// Header names compare without regard to case. The client adds an `X-Client-Info` header
    /// unless you set that header yourself.
    public var headers: HTTPFields

    /// The transport and middleware chain every request goes through.
    ///
    /// To send a user's access token, add an `AccessTokenMiddleware` to its middlewares. It runs
    /// on every attempt, so a retried request gets a fresh token. A provider failure throws
    /// ``PostgrestError`` with kind ``PostgrestError/Kind-swift.struct/accessToken``. An
    /// `Authorization` header in ``headers`` or on the request wins over the middleware.
    ///
    /// ```swift
    /// let client = try PostgrestClient(
    ///   configuration: .init(
    ///     url: url,
    ///     headers: [.apikey: key],
    ///     http: .init(middlewares: [AccessTokenMiddleware { try await tokens.current() }])
    ///   )
    /// )
    /// ```
    public var http: HTTPClientConfiguration

    /// The logger for request and response diagnostics. Defaults to a silent logger that emits
    /// nothing. The client removes tokens, secrets, and URL query strings from each line before
    /// your handler sees it, and tags the logger with the `system` metadata key set to `postgrest`.
    public var logger: Logging.Logger

    /// The `JSONEncoder` used to serialize request bodies.
    ///
    /// Defaults to a new `JSONEncoder.supabase()`, which writes `Date` values the way Postgres
    /// reads them.
    ///
    /// Individual calls to ``PostgrestRequestBuilder/insert(_:returning:count:defaultToNull:encoder:)``,
    /// ``PostgrestRequestBuilder/update(_:returning:count:encoder:)``, and
    /// ``PostgrestRequestBuilder/upsert(_:onConflict:returning:count:ignoreDuplicates:defaultToNull:encoder:)``
    /// can override this per call.
    ///
    /// The typed API (`from(_:)` with a relation type, and `rpc(_:)` with a function type) uses
    /// this encoder too, with one change: it ignores `keyEncodingStrategy`. The typed API takes
    /// column names from `CodingKeys`, and a key strategy would rename them.
    public var encoder: JSONEncoder

    /// The `JSONDecoder` used to deserialize response bodies.
    ///
    /// Defaults to a new `JSONDecoder.supabase()`, which reads `Date` values the way Postgres
    /// writes them.
    ///
    /// Individual calls to ``PostgrestRequestBuilder/execute(options:decoder:)``
    /// can override this per call. Never used to decode ``PostgrestError/ServerError`` — that
    /// always uses a fixed internal decoder, decoupled from this setting.
    ///
    /// The typed API (`from(_:)` with a relation type, and `rpc(_:)` with a function type) uses
    /// this decoder too, with one change: it ignores `keyDecodingStrategy`. The typed API takes
    /// column names from `CodingKeys`, and a key strategy would rename them.
    public var decoder: JSONDecoder

    /// Whether the client should automatically retry transient errors.
    ///
    /// When `true` (the default), GET and HEAD requests that receive an HTTP 503 or 520
    /// response, or encounter a network error, are retried up to three times with jittered
    /// exponential back-off. Set to `false` to disable retries globally; individual requests
    /// can also override this via ``PostgrestRequestBuilder/retry(enabled:)``.
    public var retryEnabled: Bool

    /// The one retry rule PostgREST applies when ``retryEnabled`` is `true`, mirroring
    /// postgrest-js. Fixed on purpose: only GET and HEAD are replayed, and only a 503 or a
    /// Cloudflare 520 counts as transient — both mean the schema cache or the edge is
    /// reloading. Every other status is a real answer from the database and is never retried.
    static let retryPolicy = RetryPolicy(
      maxAttempts: 4,
      baseDelay: .seconds(1),
      maxDelay: .seconds(30),
      retryableStatuses: [503, 520],
      retryableMethods: [.get, .head]
    )

    /// The clock the waits between retries sleep on, and that times a call's
    /// `http.client.request.duration` measurement with the `OpenTelemetry` trait.
    ///
    /// Defaults to `ContinuousClock()`. Pass a `TestClock` to drive retries deterministically in
    /// tests instead of waiting out real seconds. `TestClock` comes from
    /// [swift-clocks](https://github.com/pointfreeco/swift-clocks); add it to your test target
    /// yourself, as this package does not export it.
    ///
    /// A test hook: import PostgREST with `@_spi(Testing)`, and set it on the configuration before
    /// you create the client.
    @_spi(Testing) public var clock: any Clock<Duration> = ContinuousClock()

    /// Creates a new ``Configuration``.
    ///
    /// - Parameters:
    ///   - url: The base URL of the PostgREST endpoint.
    ///   - schema: The PostgreSQL schema to use. Defaults to `nil` (PostgREST default).
    ///   - headers: Additional HTTP headers sent with every request.
    ///   - http: The transport and middleware chain every request goes through.
    ///   - logger: A logger for diagnostic output. Defaults to a silent logger.
    ///   - encoder: The `JSONEncoder` used for request bodies. Defaults to a new
    ///     `JSONEncoder.supabase()`.
    ///   - decoder: The `JSONDecoder` used for response bodies. Defaults to a new
    ///     `JSONDecoder.supabase()`.
    ///   - retryEnabled: Whether to retry transient errors. Defaults to `true`.
    public init(
      url: URL,
      schema: String? = nil,
      headers: HTTPFields = [:],
      http: HTTPClientConfiguration = .init(),
      logger: Logging.Logger = supabaseDefaultLogger(label: "io.supabase.postgrest"),
      encoder: JSONEncoder = .supabase(),
      decoder: JSONDecoder = .supabase(),
      retryEnabled: Bool = true
    ) {
      self.url = url
      self.schema = schema
      self.headers = headers
      self.http = http
      self.logger = logger
      self.encoder = encoder
      self.decoder = decoder
      self.retryEnabled = retryEnabled
    }
  }

  /// The configuration this client was created with.
  public let configuration: Configuration

  /// Creates a ``PostgrestClient`` from a ``Configuration``.
  ///
  /// - Parameter configuration: The configuration to use.
  /// - Throws: ``PostgrestError`` with kind ``PostgrestError/Kind-swift.struct/invalidConfiguration``
  ///   if `configuration.url` has no scheme or no host.
  public init(configuration: Configuration) throws {
    guard configuration.url.hasSchemeAndHost else {
      throw PostgrestError(
        kind: .invalidConfiguration,
        message:
          "PostgrestClient configured with a URL that has no scheme or host: \(configuration.url)")
    }
    self.init(checkedConfiguration: configuration)
  }

  /// Creates a client from a configuration whose URL ``init(configuration:)`` already accepted.
  private init(checkedConfiguration configuration: Configuration) {
    var configuration = configuration
    configuration.logger = configuration.logger.redactingSecrets()
    configuration.logger[metadataKey: "system"] = "postgrest"
    self.configuration = configuration
  }

  /// Returns a query builder targeting the specified table or view.
  ///
  /// Call ``PostgrestRequestBuilder/select(_:head:count:)`` on the returned builder to begin a
  /// `SELECT`, or use ``PostgrestRequestBuilder/insert(_:returning:count:defaultToNull:encoder:)``,
  /// ``PostgrestRequestBuilder/update(_:returning:count:encoder:)``,
  /// ``PostgrestRequestBuilder/upsert(_:onConflict:returning:count:ignoreDuplicates:defaultToNull:encoder:)``, or
  /// ``PostgrestRequestBuilder/delete(returning:count:)`` for write operations.
  ///
  /// - Parameter table: The name of the table or view to query.
  /// - Returns: A ``PostgrestQueryBuilder`` for the specified table or view.
  public func from(_ table: String) -> PostgrestQueryBuilder {
    PostgrestQueryBuilder(client: self, request: makeRequest(table))
  }

  /// Calls a PostgreSQL stored function (RPC) with parameters.
  ///
  /// ```swift
  /// // Call a function that accepts a parameter
  /// let result: [String] = try await client
  ///   .rpc("search_todos", params: ["keyword": "groceries"])
  ///   .execute()
  ///   .value
  /// ```
  ///
  /// - Parameters:
  ///   - fn: The name of the function to invoke.
  ///   - params: An `Encodable` value whose properties are passed as function arguments.
  ///   - head: When `true`, the response body is omitted (HEAD request). Useful for retrieving only the count.
  ///     The parameters are sent as query string items, an array as a Postgres array literal and
  ///     an object as JSON text.
  ///   - get: When `true`, parameters are sent as query string items and the function runs in read-only mode.
  ///     The call is sent as a `POST` with the parameters as its body instead when one of them
  ///     cannot reach the function as a query parameter: a name PostgREST reads as an option, such
  ///     as `limit` or `select`, a name with a `.`, a `null`, array or object value, or a string
  ///     that starts like a filter, such as `eq.5`. A call sent as a `POST` is not retried. To
  ///     count its rows without decoding them, use `execute(options:)` with `head: true`.
  ///   - count: The row-count algorithm to use for [set-returning functions](https://www.postgresql.org/docs/current/functions-srf.html), or `nil` to skip counting.
  /// - Returns: A ``PostgrestFilterBuilder`` that you can further filter or execute.
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `params` does not encode, or
  ///   does not encode as a key-value JSON object when `head` or `get` is `true`. Nothing is sent.
  public func rpc(
    _ fn: String,
    params: some Encodable,
    head: Bool = false,
    get: Bool = false,
    count: CountOption? = nil
  ) throws -> PostgrestFilterBuilder {
    let bodyData = try configuration.encoder.encodeRequestBody(params)
    let arguments =
      head
      ? try Self.queryArguments(forJSONObject: bodyData)
      : get ? try Self.readOnlyQueryArguments(forJSONObject: bodyData) : nil
    var request = makeRequest(
      "rpc/\(fn)", method: head ? .head : arguments == nil ? .post : .get)

    if let arguments {
      request.leadingQuery.append(contentsOf: arguments)
    } else if !(params is NoParams) {
      request.body = bodyData
      request.isReadOnlyFallback = get
    }

    if let count {
      request.setPreference("count=\(count.rawValue)")
    }

    return PostgrestFilterBuilder(client: self, request: request)
  }

  /// Calls a PostgreSQL stored function (RPC) with no parameters.
  ///
  /// Use this overload when the function takes no arguments.
  ///
  /// ```swift
  /// let count: Int = try await client
  ///   .rpc("active_user_count")
  ///   .execute()
  ///   .value
  /// ```
  ///
  /// - Parameters:
  ///   - fn: The name of the function to invoke.
  ///   - head: When `true`, the response body is omitted (HEAD request). Useful for retrieving only the count.
  ///   - get: When `true`, the function runs in read-only mode.
  ///   - count: The row-count algorithm to use for [set-returning functions](https://www.postgresql.org/docs/current/functions-srf.html), or `nil` to skip counting.
  /// - Returns: A ``PostgrestFilterBuilder`` that you can further filter or execute.
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` if the request cannot be constructed.
  public func rpc(
    _ fn: String,
    head: Bool = false,
    get: Bool = false,
    count: CountOption? = nil
  ) throws -> PostgrestFilterBuilder {
    try rpc(fn, params: NoParams(), head: head, get: get, count: count)
  }

  /// Returns a new client that queries the specified PostgreSQL schema.
  ///
  /// The schema must be listed in the PostgREST `db-schemas` configuration. Calling this method
  /// does not mutate the receiver; it returns a fresh ``PostgrestClient`` with the schema applied.
  ///
  /// ```swift
  /// let privateClient = client.schema("private")
  /// let rows = try await privateClient.from("secrets").select().execute().value
  /// ```
  ///
  /// - Parameter schema: The PostgreSQL schema name.
  /// - Returns: A new ``PostgrestClient`` configured to use the given schema.
  public func schema(_ schema: String) -> PostgrestClient {
    var configuration = configuration
    configuration.schema = schema
    return PostgrestClient(checkedConfiguration: configuration)
  }

  /// The arguments of a `HEAD` function call, one query item per key in key order, rendered by
  /// ``queryValue(for:)``.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `body` is not a JSON object.
  static func queryArguments(forJSONObject body: Data) throws -> [URLQueryItem] {
    queryItems(for: try argumentObject(body))
  }

  /// The arguments of a read-only function call, one query item per key in key order, or `nil`
  /// when one of them cannot reach the function as a query parameter, so the call is sent as a
  /// `POST` with `body` instead. The typed and untyped calls share it, so both treat the same
  /// arguments the same way.
  ///
  /// An argument cannot travel as a query parameter when PostgREST would read its name as an
  /// option of the request (`select`, `columns`, `on_conflict`, `order`, `limit`, `offset`, `and`,
  /// `or`) or as an embedded resource path (a name with a `.`), when its value is `null`, an array
  /// or an object, whose text form depends on the parameter's type, or when its value starts like
  /// a filter, which PostgREST applies to the result instead of passing it to the function.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `body` is not a JSON object.
  static func readOnlyQueryArguments(forJSONObject body: Data) throws -> [URLQueryItem]? {
    let arguments = try argumentObject(body)
    let travels = arguments.allSatisfy { name, value in
      guard !requestOptionNames.contains(name), !name.contains(".") else { return false }
      switch value {
      case .bool, .number: return true
      case .string(let string): return !startsLikeFilter(string)
      case .null, .array, .object: return false
      }
    }
    return travels ? queryItems(for: arguments) : nil
  }

  /// The arguments in `body`.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `body` is not a JSON object.
  private static func argumentObject(_ body: Data) throws -> JSONObject {
    guard case .object(let arguments)? = try? JSONDecoder().decode(JSONValue.self, from: body)
    else {
      throw PostgrestError(
        kind: .invalidRequest,
        message: "Params should be a key-value type when using `GET` or `HEAD` options."
      )
    }
    return arguments
  }

  /// The arguments, one query item per key in key order. A number keeps its exact digits.
  private static func queryItems(for arguments: JSONObject) -> [URLQueryItem] {
    arguments.sorted { $0.key < $1.key }.map { key, value in
      URLQueryItem(name: key, value: queryValue(for: value))
    }
  }

  /// A Postgres array literal for an array, compact JSON with sorted keys for an object, and the
  /// plain text of any other value.
  private static func queryValue(for value: JSONValue) -> String {
    switch value {
    case .null:
      return "null"
    case .bool(let bool):
      return bool ? "true" : "false"
    case .number(let number):
      return number.description
    case .string(let string):
      return string
    case .array(let array):
      return "{\(array.map(arrayElementValue(for:)).joined(separator: ","))}"
    case .object:
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      guard let data = try? encoder.encode(value) else { return "" }
      return String(decoding: data, as: UTF8.self)
    }
  }

  /// One element of a Postgres array literal. An element that is empty, spells NULL, or holds
  /// `,` `{` `}` `"` `\` is double-quoted, as for the `cs`/`cd` filters, so it stays one element
  /// with its own text. A nested array stays a bare sub-literal, and a JSON null a bare `null`.
  private static func arrayElementValue(for value: JSONValue) -> String {
    switch value {
    case .null, .array:
      return queryValue(for: value)
    case .bool, .number, .string, .object:
      return escapePostgRESTArrayLiteralElement(queryValue(for: value))
    }
  }

  private static let requestOptionNames: Set = [
    "select", "columns", "on_conflict", "order", "limit", "offset", "and", "or",
  ]

  /// The operators of `_PostgrestFilterOperator`, without their modifiers. Keep the two in step.
  private static let filterOperators = [
    "eq", "neq", "gt", "gte", "lt", "lte", "like", "ilike", "match", "imatch", "cs", "cd", "ov",
    "sl", "sr", "nxl", "nxr", "adj", "in", "is", "isdistinct", "fts", "plfts", "phfts", "wfts",
  ]

  /// Whether `text` starts as a PostgREST filter does: `not.`, or an operator with an optional
  /// parenthesised modifier and then a `.`, as in `eq.5`, `like(any).{a*}` and `fts(english).cat`.
  private static func startsLikeFilter(_ text: String) -> Bool {
    if text.hasPrefix("not.") { return true }
    return filterOperators.contains { op in
      guard text.hasPrefix(op) else { return false }
      var rest = text.dropFirst(op.count)
      if rest.hasPrefix("("), let close = rest.firstIndex(of: ")") {
        rest = rest[rest.index(after: close)...]
      }
      return rest.hasPrefix(".")
    }
  }
}

struct NoParams: Encodable {}

extension HTTPField.Name {
  static let prefer = Self("Prefer")!
}
