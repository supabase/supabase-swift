import ConcurrencyExtras
public import Foundation
public import HTTPTypes
import Helpers
import IssueReporting
import Logging
@_spi(Testing) import Auth
@_spi(Experimental) @_spi(Testing) import PostgREST
@_spi(Testing) import Realtime
@_spi(Experimental) @_spi(Testing) import Storage

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// The unified client for all Supabase services.
///
/// Create one instance per Supabase project and share it across your app.
///
/// ```swift
/// let supabase = try SupabaseClient(
///   supabaseURL: URL(string: "https://your-project.supabase.co")!,
///   supabaseKey: "your-anon-key"
/// )
/// ```
///
/// ## Topics
///
/// ### Creating a Client
/// - ``init(supabaseURL:supabaseKey:configuration:)``
/// - ``configuration``
/// - ``Configuration``
///
/// ### Supabase Services
/// - ``auth``
/// - ``storage``
/// - ``functions``
/// - ``realtime``
///
/// ### Querying the Database
/// - ``from(_:)->PostgrestQueryBuilder``
/// - ``rpc(_:params:count:)``
/// - ``rpc(_:count:)``
/// - ``schema(_:)->PostgrestClient``
///
/// ### Realtime Channels
/// - ``channels``
/// - ``channel(_:configure:)``
/// - ``removeChannel(_:)``
/// - ``removeAllChannels()``
///
/// ### Deep Links
/// - ``handleRedirect(_:)``
///
/// ### Configuration
/// - ``headers``
///
/// ## OpenTelemetry Trace Propagation
///
/// Enable the `OpenTelemetry` trait on your dependency declaration to have every outgoing
/// request automatically carry a W3C `traceparent` header derived from the currently active
/// OpenTelemetry span:
///
/// ```swift
/// .package(
///   url: "https://github.com/supabase/supabase-swift.git",
///   from: "2.0.0",
///   traits: ["OpenTelemetry"]
/// )
/// ```
///
/// No further configuration is needed — the trait is the only toggle. With it enabled, whatever
/// span is active (via `opentelemetry-swift`) when a request is made gets propagated; with no
/// active span, or with the trait disabled, requests go out unchanged. PostgREST calls are the
/// exception, below.
///
/// The trait also makes every PostgREST call emit one client span and one
/// `http.client.request.duration` measurement, from the `supabase.postgrest` tracer and meter, to
/// the providers registered with `OpenTelemetry`. The span carries `supabase.postgrest.operation`
/// and the table or function the call targets. Its `url.full` keeps the values of `select`,
/// `order`, `limit` and `offset` and replaces every other query value with `REDACTED`, because
/// filters carry your data. An RPC call redacts every query value, because its query can carry
/// the function's arguments. When the tracer records, `traceparent` names this span instead of the
/// active one, as the parent of the server's spans. So a PostgREST call carries `traceparent` even
/// when no span is active.
public final class SupabaseClient: Sendable {
  /// Derives the default auth storage key from the project ref in `url`'s host, so two projects
  /// in the same app do not share a stored session.
  ///
  /// - Returns: `nil` when `url` has no host, and so no project ref to namespace by. An empty
  ///   host counts as none: `"".split(separator: ".")` is empty.
  static func defaultStorageKey(for url: URL) -> String? {
    url.host(percentEncoded: false)?
      .split(separator: ".").first
      .map { "sb-\($0)-auth-token" }
  }

  /// The configuration this client was created with.
  public let configuration: Configuration
  let supabaseURL: URL
  let supabaseKey: String
  let storageURL: URL
  let databaseURL: URL
  let functionsURL: URL

  let _auth: AuthClient

  /// The Auth client for managing user sessions and authentication.
  ///
  /// Use this property to sign users in and out, retrieve the current session,
  /// and listen for authentication state changes.
  ///
  /// > Warning: Do not access this property when ``SupabaseClient/Configuration/Auth/accessToken``
  /// > is configured — the client will emit a runtime issue. Use a separate ``SupabaseClient``
  /// > without `accessToken` if you need both Supabase Auth and a third-party auth provider.
  public var auth: AuthClient {
    if configuration.auth.accessToken != nil {
      reportIssue(
        """
        Supabase Client is configured with the auth.accessToken option,
        accessing supabase.auth is not possible.
        """
      )
    }
    return _auth
  }

  var rest: PostgrestClient {
    var restConfiguration = PostgrestClient.Configuration(
      url: databaseURL,
      schema: configuration.database.schema,
      headers: dataHeaders,
      http: Self.resolveHTTP(
        global: configuration.global.http,
        sdkMiddlewares: [bearerMiddleware(staleTokenRejection: .postgrest)]
      ),
      logger: configuration.global.logger,
      encoder: configuration.database.encoder,
      decoder: configuration.database.decoder,
      retryEnabled: configuration.database.retryEnabled
    )
    restConfiguration.clock = configuration.global.clock
    // `init` checked `supabaseURL`, so `databaseURL`, derived from it, passes the check too.
    // swift-format-ignore: NeverUseForceTry
    return try! PostgrestClient(configuration: restConfiguration)
  }

  /// The Storage client for uploading, downloading, and managing files.
  public var storage: StorageClient {
    var storageConfiguration = StorageClient.Configuration(
      url: storageURL,
      headers: dataHeaders,
      usesNewHostname: configuration.storage.usesNewHostname,
      http: Self.resolveHTTP(
        global: configuration.global.http,
        sdkMiddlewares: [bearerMiddleware(staleTokenRejection: .storage)]
      ),
      logger: configuration.global.logger,
      retryEnabled: configuration.storage.retryEnabled
    )
    storageConfiguration.clock = configuration.global.clock
    storageConfiguration.resumable = configuration.storage.resumable
    // A third-party `accessToken` has no Auth user, so its records stay bound to the project only.
    if configuration.auth.accessToken == nil {
      storageConfiguration.resumableOwner = { [auth = _auth] in auth.currentUser?.id.uuidString }
    }
    // `init` checked `supabaseURL`, so every URL derived from it passes `StorageClient`'s check.
    // swift-format-ignore: NeverUseForceTry
    return try! StorageClient(configuration: storageConfiguration)
  }

  /// The Realtime client for subscribing to database changes and broadcasting presence events.
  public var realtime: RealtimeClient {
    mutableState.withValue {
      if let realtime = $0.realtime {
        return realtime
      }
      let realtime = _initRealtimeClient()
      $0.realtime = realtime
      return realtime
    }
  }

  /// The Functions client for invoking Supabase Edge Functions.
  ///
  /// Built on first access from ``SupabaseClient/Configuration/Functions`` and the global HTTP
  /// configuration, then cached.
  public var functions: FunctionsClient {
    mutableState.withValue {
      if let functions = $0.functions {
        return functions
      }
      let functions = _initFunctionsClient()
      $0.functions = functions
      return functions
    }
  }

  /// ``headers`` without the static `Authorization`, for PostgREST, Storage and Functions: their
  /// bearer is the bearer middleware's job, so a per-call header and the session token both win
  /// over the key.
  var dataHeaders: HTTPFields {
    var headers = self.headers
    headers[.authorization] = nil
    return headers
  }

  /// The HTTP headers included in every request made by sub-clients.
  ///
  /// These headers are read-only. To supply custom headers, set
  /// ``SupabaseClient/Configuration/Global/headers`` when initializing the client.
  public let headers: HTTPFields

  struct MutableState {
    var listenForAuthEventsTask: Task<Void, Never>?
    var realtime: RealtimeClient?
    var functions: FunctionsClient?

    var changedAccessToken: String?
  }

  let mutableState = LockIsolated(MutableState())

  /// Creates a client.
  /// - Parameters:
  ///   - supabaseURL: Your Supabase project URL, found in the project dashboard.
  ///   - supabaseKey: Your Supabase project anon key, found in the project dashboard.
  ///   - configuration: Settings for the client and its sub-clients.
  /// - Throws: ``SupabaseClientError`` with kind
  ///   ``SupabaseClientError/Kind-swift.struct/invalidConfiguration`` if `supabaseURL` has no
  ///   scheme or no host.
  public init(
    supabaseURL: URL,
    supabaseKey: String,
    configuration: Configuration = .init()
  ) throws {
    guard supabaseURL.hasSchemeAndHost,
      URLComponents(url: supabaseURL, resolvingAgainstBaseURL: false) != nil,
      let defaultStorageKey = Self.defaultStorageKey(for: supabaseURL)
    else {
      throw SupabaseClientError(
        kind: .invalidConfiguration,
        message: "supabaseURL must be a valid URL with a scheme and a host, got \(supabaseURL).")
    }

    self.supabaseURL = supabaseURL
    self.supabaseKey = supabaseKey
    self.configuration = configuration

    APIKeyFormat.checkFormat(supabaseKey)

    storageURL = supabaseURL.appendingPathComponent("/storage/v1")
    databaseURL = supabaseURL.appendingPathComponent("/rest/v1")
    functionsURL = supabaseURL.appendingPathComponent("/functions/v1")

    headers =
      defaultHeaders
      .merging(with: [.authorization: "Bearer \(supabaseKey)", .apikey: supabaseKey])
      .merging(with: configuration.global.headers)

    var authConfiguration = AuthClient.Configuration(
      url: supabaseURL.appendingPathComponent("/auth/v1"),
      storageKey: configuration.auth.storageKey ?? defaultStorageKey,
      headers: headers,
      storage: configuration.auth.storage,
      redirectTo: configuration.auth.redirectTo,
      acceptsImplicitTokens: configuration.auth.acceptsImplicitTokens,
      autoRefresh: configuration.auth.accessToken == nil
        ? configuration.auth.autoRefresh : .disabled,
      observesAppLifecycle: configuration.auth.observesAppLifecycle,
      initialRefreshTimeout: configuration.auth.initialRefreshTimeout,
      http: Self.resolveHTTP(
        global: configuration.global.http
      ),
      logger: configuration.global.logger,
      retryEnabled: configuration.auth.retryEnabled
    )
    authConfiguration.clock = configuration.global.clock
    _auth = try AuthClient(configuration: authConfiguration)

    if configuration.auth.accessToken == nil {
      listenForAuthEvents()
    }
  }

  /// Creates a query builder targeting a table or view.
  /// - Parameter table: The name of the table or view to query.
  /// - Returns: A query builder for constructing and executing the query.
  public func from(_ table: String) -> PostgrestQueryBuilder {
    rest.from(table)
  }

  /// Creates a typed source for a relation, queried in the schema the relation declares.
  ///
  /// > Warning: The typed query API is experimental. Its shape may change in a minor release.
  /// > Opt in with `@_spi(Experimental) import Supabase`.
  ///
  /// - Parameter relation: The relation type to query.
  /// - Returns: A ``_PostgrestSource`` for that relation.
  @_spi(Experimental)
  public func from<R: _PostgrestRelation>(_ relation: R.Type) -> _PostgrestSource<R> {
    rest.from(relation)
  }

  /// Unavailable. Names the SPI import that the typed `from(_:)` needs.
  @available(
    *, unavailable,
    message:
      "The typed query API is experimental. Opt in with `@_spi(Experimental) import Supabase`."
  )
  public func from<R: _PostgrestRelation>(_ relation: R.Type, _: Void = ()) -> _PostgrestSource<R> {
    fatalError()
  }

  /// Calls a Postgres function.
  /// - Parameters:
  ///   - fn: The name of the function to call.
  ///   - params: The parameters to pass to the function.
  ///   - count: The count algorithm to apply to rows returned by set-returning functions.
  /// - Returns: A filter builder for further narrowing the result set.
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `params` does not encode.
  ///   Nothing is sent until you call `execute()`.
  public func rpc(
    _ fn: String,
    params: some Encodable,
    count: CountOption? = nil
  ) throws -> PostgrestFilterBuilder {
    try rest.rpc(fn, params: params, count: count)
  }

  /// Calls a Postgres function with no parameters.
  /// - Parameters:
  ///   - fn: The name of the function to call.
  ///   - count: The count algorithm to apply to rows returned by set-returning functions.
  /// - Returns: A filter builder for further narrowing the result set.
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` if the request cannot be built.
  ///   Nothing is sent until you call `execute()`.
  public func rpc(
    _ fn: String,
    count: CountOption? = nil
  ) throws -> PostgrestFilterBuilder {
    try rest.rpc(fn, count: count)
  }

  /// Calls a database function with typed arguments. See ``PostgrestClient/rpc(_:)``.
  ///
  /// > Warning: The typed query API is experimental. Its shape may change in a minor release.
  /// > Opt in with `@_spi(Experimental) import Supabase`.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when `function` does not encode.
  @_spi(Experimental)
  public func rpc<F: _PostgrestFunction>(_ function: F) throws -> _PostgrestFunctionQuery<F.Result>
  {
    try rest.rpc(function)
  }

  // See the unavailable `from(_:_:)` twin: it names the missing SPI import.
  /// Unavailable. Names the SPI import that the typed `rpc(_:)` needs.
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

  /// The generated database function methods. See ``PostgrestClient/rpc``.
  ///
  /// > Warning: The typed query API is experimental. Its shape may change in a minor release.
  /// > Opt in with `@_spi(Experimental) import Supabase`.
  @_spi(Experimental)
  public var rpc: _PostgrestFunctions { rest.rpc }

  /// Returns a database client scoped to the given Postgres schema.
  ///
  /// The schema must be on the list of exposed schemas in your Supabase project dashboard.
  /// - Parameter schema: The schema to query.
  /// - Returns: A ``PostgrestClient`` configured for the given schema.
  public func schema(_ schema: String) -> PostgrestClient {
    rest.schema(schema)
  }

  /// Returns a scope that only queries relations declared to live in the given schema.
  ///
  /// - Precondition: ``SupabaseClient/Configuration/Database/schema`` is not set.
  ///
  /// > Warning: The typed query API is experimental. Its shape may change in a minor release.
  /// > Opt in with `@_spi(Experimental) import Supabase`.
  ///
  /// - Parameter schema: The schema type to query.
  /// - Returns: A ``_PostgrestSchemaScope`` for that schema.
  @_spi(Experimental)
  public func schema<S: _PostgrestSchema>(_ schema: S.Type) -> _PostgrestSchemaScope<S> {
    rest.schema(schema)
  }

  /// Unavailable. Names the SPI import that the typed `schema(_:)` needs.
  @available(
    *, unavailable,
    message:
      "The typed query API is experimental. Opt in with `@_spi(Experimental) import Supabase`."
  )
  public func schema<S: _PostgrestSchema>(
    _ schema: S.Type, _: Void = ()
  ) -> _PostgrestSchemaScope<S> {
    fatalError()
  }

  /// All active Realtime channels.
  ///
  /// The Realtime client owns its channels, so the read is `async`.
  public var channels: [RealtimeChannel] {
    get async { await realtime.channels }
  }

  /// Returns the Realtime channel for `name`, creating it when it does not exist, with support
  /// for Broadcast, Presence, and Postgres Changes.
  ///
  /// `configure` runs on the caller's actor before the call reaches the Realtime client.
  ///
  /// ```swift
  /// let channel = await supabase.channel("room:lobby") { $0.broadcast.receivesOwnMessages = true }
  /// try await channel.subscribe()
  /// ```
  ///
  /// - Parameters:
  ///   - name: A unique name for the channel.
  ///   - configure: A closure that sets the channel's ``RealtimeChannelConfiguration``. A
  ///     channel that already exists for `name` keeps its configuration.
  /// - Returns: A configured ``RealtimeChannel`` ready to subscribe.
  public func channel(
    _ name: String,
    configure: (inout RealtimeChannelConfiguration) -> Void = { _ in }
  ) async -> RealtimeChannel {
    await realtime.channel(name, configure: configure)
  }

  /// Unsubscribes from and removes a Realtime channel.
  /// - Parameter channel: The channel to remove.
  public func removeChannel(_ channel: RealtimeChannel) async {
    await realtime.removeChannel(channel)
  }

  /// Unsubscribes from and removes all active Realtime channels.
  public func removeAllChannels() async {
    await realtime.removeAllChannels()
  }

  /// Finishes the auth flow that a redirect URL reports. Forwards to
  /// ``AuthClient/handleRedirect(_:)``.
  ///
  /// Pass the URLs that reach your auth callback. ``AuthClient/isAuthRedirect(_:)`` checks one. A
  /// URL that is not an auth redirect returns `nil`: only a URL that opens
  /// ``SupabaseClient/Configuration/Auth/redirectTo`` or the redirect URL of a pending flow is
  /// one. The same URL can arrive more than once; the later deliveries get the first result and
  /// send no request.
  ///
  /// A URL with tokens (`#access_token=…`) signs in the account that the tokens belong to. Pass
  /// only URLs that reach your own callback.
  ///
  /// ```swift
  /// SomeView()
  ///   .onOpenURL { url in
  ///     Task { try await supabase.handleRedirect(url) }
  ///   }
  /// ```
  ///
  /// - Parameter url: The URL that opened the app.
  /// - Returns: `nil` when `url` is not an auth redirect, else what the redirect did.
  /// - Throws: The error of ``AuthClient/handleRedirect(_:)``.
  @discardableResult
  public func handleRedirect(_ url: URL) async throws -> RedirectResult? {
    try await auth.handleRedirect(url)
  }

  deinit {
    mutableState.listenForAuthEventsTask?.cancel()
  }

  /// A module's HTTP configuration: the global one plus the SDK's middlewares.
  ///
  /// A `nil` transport falls back to ``URLSessionTransport``. The middlewares run in this order:
  /// the global ones, ``TraceContextMiddleware``, then `sdkMiddlewares`.
  private static func resolveHTTP(
    global: HTTPClientConfiguration,
    sdkMiddlewares: [any ClientMiddleware] = []
  ) -> HTTPClientConfiguration {
    var http = global
    http.transport = global.transport ?? URLSessionTransport()
    http.middlewares += [TraceContextMiddleware()] + sdkMiddlewares
    return http
  }

  /// The SDK middleware that sets the bearer: the session token, else the key when `keyAsBearer`.
  ///
  /// It captures only the dependencies it needs, never `self`, because each sub-client stores its
  /// middlewares for its whole lifetime: the cached ``realtime`` and ``functions`` sub-clients are
  /// held in ``mutableState`` for the lifetime of the client, and a caller may hold any sub-client
  /// for that long too. Capturing `self` here would form a `self -> sub-client -> middleware ->
  /// self` retain cycle that keeps ``deinit`` from ever running.
  ///
  /// - Parameters:
  ///   - staleTokenRejection: How the sub-client's service tells that it rejected the access
  ///     token. Not used with a third-party token provider.
  ///   - keyAsBearer: Whether the key is the bearer when there is no token. When `false`, such a
  ///     request carries no `Authorization` header. A token is always sent as given.
  /// - Returns: The middleware to add to a sub-client's chain.
  private func bearerMiddleware(
    staleTokenRejection: StaleTokenRejection,
    keyAsBearer: Bool = true
  ) -> any ClientMiddleware {
    let fallbackToken = keyAsBearer ? supabaseKey : nil
    guard configuration.auth.accessToken == nil else {
      return AccessTokenMiddleware(getAccessToken: {
        [provider = accessTokenProvider] in
        try await provider() ?? fallbackToken
      })
    }
    return AuthMiddleware(
      auth: _auth,
      fallbackToken: fallbackToken,
      staleTokenRejection: staleTokenRejection,
      autoRefresh: configuration.auth.autoRefresh
    )
  }

  /// Resolves the access token to send on outgoing requests, without capturing `self`.
  ///
  /// Swallows only ``AuthError/sessionMissing`` — the expected "no signed-in user" case, which
  /// should resolve to `nil` (falling back to the anon key) rather than failing the caller. Every
  /// other error (a network failure refreshing the session, or one thrown by a configured
  /// ``SupabaseClient/Configuration/Auth/accessToken`` third-party auth provider) propagates, so
  /// callers of this closure never need their own knowledge of which auth errors are benign.
  private var accessTokenProvider: @Sendable () async throws -> String? {
    { [accessToken = configuration.auth.accessToken, auth = _auth] in
      do {
        if let accessToken {
          return try await accessToken()
        }
        return try await auth.session().accessToken
      } catch let error as AuthError where error.kind == .sessionMissing {
        return nil
      }
    }
  }

  private func _getAccessToken() async throws -> String? {
    try await accessTokenProvider()
  }

  /// Mirrors Auth state onto the Realtime V2 sub-client for the client's lifetime.
  ///
  /// `events()` finishes only when the Auth client is released, and this client owns it, so the
  /// observing task must not capture `self` strongly: it would keep the client alive forever, and
  /// ``deinit`` — the only place that cancels this task — could never run. The stream is
  /// therefore resolved up front (so the task doesn't need `self` to reach `auth`) and `self` is
  /// captured weakly.
  private func listenForAuthEvents() {
    let task = Task.named("supabase.client.authEvents") { [weak self, events = _auth.events()] in
      for await change in events {
        guard let self else { return }
        await self.handleTokenChanged(event: change.event, session: change.session)
      }
    }
    mutableState.withValue {
      $0.listenForAuthEventsTask = task
    }
  }

  /// Pushes the new token to the Realtime client only when it already exists. Building it here
  /// would install its observers in apps that never use Realtime; a client built later pulls
  /// the current token itself. At sign-out, also pauses and removes this project's resumable
  /// uploads. That builds a `StorageClient`, which is cheap, and reads the record directory only
  /// when it exists.
  func handleTokenChanged(event: AuthEvent, session: Session?) async {
    if event == .signedOut {
      // The next user of the device must not see or resume the previous user's uploads. Best
      // effort: a record directory that cannot be read has nothing to remove.
      try? await storage.resumableUploads.removeRecordsAtSignOut()
    }
    if let accessToken = realtimeTokenToPush(event: event, session: session),
      let realtime = mutableState.realtime
    {
      await realtime.setAuth(accessToken)
    }
  }

  /// The token Realtime has to receive for this change, or `nil` when it already has it.
  ///
  /// The token is derived from the session, not from the event kind: any event can carry a new
  /// one. A recovery or email-change verification, an MFA step-up, or a linked identity replaces
  /// the session without a `.signedIn`. A signed-out change resets Realtime to the API key.
  ///
  /// Calling it records the token as pushed, so call it once per change.
  func realtimeTokenToPush(event: AuthEvent, session: Session?) -> String? {
    let signedOutToken = realtimeSignedOutToken
    return mutableState.withValue {
      if event == .signedOut {
        $0.changedAccessToken = nil
        return signedOutToken
      }

      guard $0.changedAccessToken != session?.accessToken else { return nil }
      $0.changedAccessToken = session?.accessToken
      return session?.accessToken ?? signedOutToken
    }
  }

  /// The token Realtime uses with no signed-in user: the bearer token of its own headers. That
  /// is the API key, unless ``Configuration/Realtime/headers`` sets another `Authorization`.
  var realtimeSignedOutToken: String {
    headers.merging(with: configuration.realtime.headers)[.authorization]
      .flatMap { $0.split(separator: " ").last.map(String.init) } ?? supabaseKey
  }

  private func _initFunctionsClient() -> FunctionsClient {
    // `init` checked `supabaseURL`, so `functionsURL`, derived from it, passes the check too.
    // swift-format-ignore: NeverUseForceTry
    try! FunctionsClient(
      configuration: .init(
        url: functionsURL,
        headers: dataHeaders,
        region: configuration.functions.region,
        http: Self.resolveHTTP(
          global: configuration.global.http,
          sdkMiddlewares: [
            bearerMiddleware(
              staleTokenRejection: .functions,
              keyAsBearer: !APIKeyFormat.isNew(supabaseKey)
            )
          ]
        ),
        logger: configuration.global.logger,
        decoder: configuration.functions.decoder
      )
    )
  }

  private func _initRealtimeClient() -> RealtimeClient {
    let realtime = configuration.realtime
    let http = Self.resolveHTTP(global: configuration.global.http)
    let logger = configuration.global.logger

    var realtimeConfiguration = RealtimeClient.Configuration(
      url: supabaseURL.appendingPathComponent("/realtime/v1"),
      headers: headers.merging(with: realtime.headers),
      heartbeatInterval: realtime.heartbeatInterval,
      requestTimeout: realtime.requestTimeout,
      connectsOnSubscribe: realtime.connectsOnSubscribe,
      disconnectOnEmptyChannelsAfter: realtime.disconnectOnEmptyChannelsAfter,
      observesAppLifecycle: realtime.observesAppLifecycle,
      monitorsNetworkPath: realtime.monitorsNetworkPath,
      serverLogLevel: realtime.serverLogLevel,
      // The signed-out token when no user is signed in, as `.signedOut` pushes: Realtime treats
      // `nil` as a sign-out of its own.
      accessToken: { [weak self, signedOutToken = realtimeSignedOutToken] in
        try await self?._getAccessToken() ?? signedOutToken
      },
      webSocketTransport: realtime.webSocketTransport
        ?? Self.webSocketTransport(sharingDelegateOf: http.transport, logger: logger),
      http: http,
      logger: logger
    )
    realtimeConfiguration.clock = configuration.global.clock
    realtimeConfiguration.typedRowDecoder = configuration.database.decoder

    // `init` checked `supabaseURL`, so the Realtime URL, derived from it, passes the check too.
    // swift-format-ignore: NeverUseForceTry
    return try! RealtimeClient(configuration: realtimeConfiguration)
  }

  /// A WebSocket transport that answers TLS challenges with the HTTP session's delegate, so
  /// certificate pinning set on ``URLSessionTransport`` also covers the Realtime upgrade.
  ///
  /// The delegate is called on the session's `delegateQueue`, as `URLSession` would call it.
  /// Returns `nil`, and Realtime's default transport is used, when the session has no delegate.
  /// A custom transport hides its session, so it logs a warning instead. The Realtime client is
  /// built once per ``SupabaseClient``, so the warning is too.
  static func webSocketTransport(
    sharingDelegateOf transport: (any ClientTransport)?,
    logger: Logging.Logger
  ) -> URLSessionWebSocketTransport? {
    switch transport {
    case let transport as URLSessionTransport:
      guard let delegate = transport.session.delegate else { return nil }
      return URLSessionWebSocketTransport(
        configuration: transport.session.configuration,
        delegate: delegate,
        delegateQueue: transport.session.delegateQueue
      )
    case nil:
      return nil
    default:
      logger.warning(
        """
        Realtime cannot see the URLSession behind a custom transport, so the WebSocket uses the \
        default URLSessionWebSocketTransport. If that session has a delegate (for example for \
        certificate pinning), set `SupabaseClient.Configuration.Realtime.webSocketTransport` \
        to a `URLSessionWebSocketTransport` built from the same session.
        """
      )
      return nil
    }
  }
}
