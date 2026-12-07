public import Foundation
public import Helpers
public import Logging
@_spi(Experimental) public import Storage

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

extension SupabaseClient {
  /// The settings a ``SupabaseClient`` is created with.
  ///
  /// Pass it to ``SupabaseClient/init(supabaseURL:supabaseKey:configuration:)`` to override the
  /// defaults of any sub-client. The client derives each sub-client's URL and key itself, so no
  /// type here repeats a module's own configuration type.
  ///
  /// ```swift
  /// var configuration = SupabaseClient.Configuration()
  /// configuration.database.schema = "private"
  /// configuration.global.headers[HTTPField.Name("X-App")!] = "my-app"
  /// let supabase = try SupabaseClient(
  ///   supabaseURL: supabaseURL,
  ///   supabaseKey: supabaseKey,
  ///   configuration: configuration
  /// )
  /// ```
  public struct Configuration: Sendable {
    /// Settings for the database (PostgREST) sub-client.
    public var database: Database
    /// Settings for the Auth sub-client.
    public var auth: Auth
    /// Settings shared across all sub-clients.
    public var global: Global
    /// Settings for the Edge Functions sub-client.
    public var functions: Functions
    /// Settings for the Realtime sub-client.
    public var realtime: Realtime
    /// Settings for the Storage sub-client.
    public var storage: Storage

    /// Settings for the database (PostgREST) sub-client.
    public struct Database: Sendable {
      /// The Postgres schema which your tables belong to. Must be on the list of exposed schemas in
      /// Supabase.
      public var schema: String?

      /// The JSONEncoder to use when encoding database request objects.
      ///
      /// The typed API uses it too, but ignores its `keyEncodingStrategy`: typed column names
      /// come from `CodingKeys`.
      public var encoder: JSONEncoder

      /// The JSONDecoder to use when decoding database response objects.
      ///
      /// The typed API uses it too, but ignores its `keyDecodingStrategy`: typed column names
      /// come from `CodingKeys`.
      public var decoder: JSONDecoder

      /// Whether to automatically retry transient (network, 503 or 520) PostgREST errors on GET
      /// and HEAD requests. Defaults to `true`.
      public var retryEnabled: Bool

      /// Creates the database settings.
      /// - Parameters:
      ///   - schema: The Postgres schema queries target. `nil` uses `public`.
      ///   - encoder: The encoder for request bodies. Defaults to a new
      ///     `JSONEncoder.supabase()`.
      ///   - decoder: The decoder for responses. Defaults to a new
      ///     `JSONDecoder.supabase()`.
      ///   - retryEnabled: Whether to retry transient errors on GET and HEAD requests.
      public init(
        schema: String? = nil,
        encoder: JSONEncoder = .supabase(),
        decoder: JSONDecoder = .supabase(),
        retryEnabled: Bool = true
      ) {
        self.schema = schema
        self.encoder = encoder
        self.decoder = decoder
        self.retryEnabled = retryEnabled
      }
    }

    /// Settings for the Auth sub-client.
    public struct Auth: Sendable {
      /// A storage provider. Used to store the logged-in session. `nil` uses the platform's default
      /// storage. See ``AuthClient/Configuration/storage``.
      public var storage: (any AuthStorage)?

      /// Default URL to be used for redirect on the flows that requires it.
      public var redirectTo: URL?

      /// Whether a redirect URL with tokens (`#access_token=…`) signs in. Defaults to `false`. See
      /// ``AuthClient/Configuration/acceptsImplicitTokens``.
      public var acceptsImplicitTokens: Bool

      /// Optional key name used for storing tokens in local storage.
      public var storageKey: String?

      /// When the Auth client refreshes the session on its own. See
      /// ``AuthClient/Configuration/autoRefresh``.
      public var autoRefresh: AuthClient.AutoRefreshPolicy

      /// Whether auto refresh pauses in the background and resumes in the foreground. See
      /// ``AuthClient/Configuration/observesAppLifecycle``.
      public var observesAppLifecycle: Bool

      /// How long the Auth client waits, when it starts with an expired stored session, for one
      /// refresh of that session before it delivers ``AuthEvent/initialSession``. Defaults to
      /// 5 seconds. A value of zero or less turns the start-up refresh off.
      ///
      /// The client refreshes at start-up only under ``AuthClient/AutoRefreshPolicy/automatic``.
      /// With `.manual` or `.disabled`, or when ``accessToken`` is set, this value has no effect.
      /// See ``AuthClient/Configuration/initialRefreshTimeout``.
      public var initialRefreshTimeout: Duration

      /// Whether to automatically retry transient Auth errors on `GET` requests. Defaults to
      /// `true`. See ``AuthClient/Configuration/retryEnabled``.
      public var retryEnabled: Bool

      /// Optional function for using a third-party authentication system with Supabase. The function should return an access token or ID token (JWT) by obtaining it from the third-party auth client library.
      /// Note that this function may be called concurrently and many times. Use memoization and locking techniques if this is not supported by the client libraries.
      /// When set, the `auth` namespace of the Supabase client cannot be used.
      /// When set, the client also never refreshes a stored session on its own, whatever ``autoRefresh`` says.
      /// Create another client if you wish to use Supabase Auth and third-party authentications concurrently in the same application.
      ///
      /// If it throws, a database, Storage, or Functions call, or a Realtime `httpSend`, throws
      /// that module's error with kind `accessToken`, and this function's error as
      /// `underlyingError`. A failure to read the Auth session gives the same kind.
      public var accessToken: (@Sendable () async throws -> String?)?

      /// Creates the Auth settings.
      /// - Parameters:
      ///   - storage: Where the session is stored. `nil` uses the platform default.
      ///   - redirectTo: The default redirect URL for Auth flows.
      ///   - acceptsImplicitTokens: Whether a redirect URL with tokens signs in. Defaults to
      ///     `false`.
      ///   - storageKey: The storage key for the session. `nil` derives it from the project.
      ///   - autoRefresh: When the client refreshes the session.
      ///   - observesAppLifecycle: Whether auto refresh follows the app's foreground state.
      ///   - initialRefreshTimeout: How long to wait for the refresh of an expired stored session
      ///     before ``AuthEvent/initialSession``. Defaults to 5 seconds.
      ///   - retryEnabled: Whether to retry transient errors on `GET` requests.
      ///   - accessToken: A third-party token source. When set, ``SupabaseClient/auth`` cannot be
      ///     used.
      public init(
        storage: (any AuthStorage)? = nil,
        redirectTo: URL? = nil,
        acceptsImplicitTokens: Bool = false,
        storageKey: String? = nil,
        autoRefresh: AuthClient.AutoRefreshPolicy = .automatic,
        observesAppLifecycle: Bool = true,
        initialRefreshTimeout: Duration = .seconds(5),
        retryEnabled: Bool = true,
        accessToken: (@Sendable () async throws -> String?)? = nil
      ) {
        self.storage = storage
        self.redirectTo = redirectTo
        self.acceptsImplicitTokens = acceptsImplicitTokens
        self.storageKey = storageKey
        self.autoRefresh = autoRefresh
        self.observesAppLifecycle = observesAppLifecycle
        self.initialRefreshTimeout = initialRefreshTimeout
        self.retryEnabled = retryEnabled
        self.accessToken = accessToken
      }
    }

    /// Settings shared across all Supabase sub-clients.
    public struct Global: Sendable {
      /// Optional headers for initializing the client, it will be passed down to all sub-clients.
      public var headers: HTTPFields

      /// The logger to use across all Supabase sub-packages. Defaults to a silent logger that
      /// emits nothing, in every build configuration. Pass your own `Logging.Logger` to receive
      /// the SDK's log lines. The SDK never logs credentials, tokens, header values, query
      /// strings, or request and response bodies.
      public var logger: Logging.Logger

      /// The transport, middleware chain and request timeout every sub-client sends through.
      ///
      /// A `nil` ``HTTPClientConfiguration/transport`` (the default) uses ``URLSessionTransport``
      /// over `URLSession.shared`. To send through your own `URLSession`, pass
      /// `URLSessionTransport(session:)` as the transport. The middlewares run before a module's
      /// own, then the SDK's (trace context, access-token injection), and before the request
      /// reaches the transport; in a module that retries (Auth, PostgREST, Storage) they run once
      /// per attempt.
      /// ``HTTPClientConfiguration/timeout`` is the idle timeout for every request; leave it `nil`
      /// for the defaults (60 seconds; 150 for Edge Functions).
      ///
      /// To change the HTTP behavior of one sub-client only, branch on the request path in a
      /// middleware or a transport: `/auth/v1`, `/rest/v1`, `/storage/v1`, `/functions/v1`, or
      /// `/realtime/v1`. See <doc:ConfiguringOneModule>.
      public var http: HTTPClientConfiguration

      /// The clock the time-based sub-client behaviors sleep on: Auth's token auto-refresh, the
      /// request-retry backoff of Auth, PostgREST and Storage, and Realtime's heartbeat timer and
      /// reconnect backoff.
      ///
      /// Defaults to `ContinuousClock()`. A test hook: import Supabase with `@_spi(Testing)` and set
      /// a `TestClock` here to drive those behaviors deterministically instead of waiting out real
      /// seconds. `TestClock` comes from
      /// [swift-clocks](https://github.com/pointfreeco/swift-clocks); add it to your test target
      /// yourself, as this package does not export it.
      @_spi(Testing) public var clock: any Clock<Duration> = ContinuousClock()

      /// Creates the shared settings.
      /// - Parameters:
      ///   - headers: Extra headers sent on every request made by every sub-client.
      ///   - http: The transport, middleware chain and request timeout every sub-client sends
      ///     through. A `nil` transport (the default) uses ``URLSessionTransport`` over
      ///     `URLSession.shared`.
      ///   - logger: The logger used across all Supabase sub-packages.
      public init(
        headers: HTTPFields = [:],
        http: HTTPClientConfiguration = .init(),
        logger: Logging.Logger = supabaseDefaultLogger(label: "io.supabase")
      ) {
        self.headers = headers
        self.http = http
        self.logger = logger
      }
    }

    /// Settings for the Edge Functions sub-client.
    public struct Functions: Sendable {
      /// The region to invoke functions in. `nil` lets the platform choose.
      public var region: FunctionRegion?

      /// The JSON decoder to use for decoding function response bodies.
      public var decoder: JSONDecoder

      /// Creates the Edge Functions settings.
      /// - Parameters:
      ///   - region: The default region for invocations. `nil` lets the platform pick.
      ///   - decoder: The decoder for function responses. Defaults to a new
      ///     `JSONDecoder.supabase()`.
      public init(
        region: FunctionRegion? = nil,
        decoder: JSONDecoder = .supabase()
      ) {
        self.region = region
        self.decoder = decoder
      }
    }

    /// Settings for the Storage sub-client.
    public struct Storage: Sendable {
      /// Whether storage client should be initialized with the new hostname format, i.e. `project-ref.storage.supabase.co`
      public var usesNewHostname: Bool

      /// Whether to automatically retry transient Storage errors on reads (`GET`, `HEAD`,
      /// `list(path:options:)` and each page of `objects(prefix:options:)`). Writes are never
      /// retried. Defaults to `true`.
      public var retryEnabled: Bool

      /// How resumable uploads are chunked, retried and persisted. See
      /// ``StorageClient/Configuration/resumable``.
      ///
      /// - Warning: Experimental. See `ResumableUpload`.
      @_spi(Experimental) public var resumable = ResumableUploadConfiguration()

      /// Creates the Storage settings.
      /// - Parameters:
      ///   - usesNewHostname: Whether to use the `project-ref.storage.supabase.co` hostname.
      ///   - retryEnabled: Whether to retry transient errors on reads.
      public init(
        usesNewHostname: Bool = false,
        retryEnabled: Bool = true
      ) {
        self.usesNewHostname = usesNewHostname
        self.retryEnabled = retryEnabled
      }
    }

    /// Settings for the Realtime sub-client.
    ///
    /// `SupabaseClient` derives the URL and the access token itself, so they are not settings
    /// here.
    public struct Realtime: Sendable {
      /// Headers sent with the WebSocket upgrade request and `RealtimeChannel.httpSend` calls. A
      /// header set here wins over the same header in ``SupabaseClient/Configuration/Global/headers``
      /// and over the SDK's defaults; names compare without regard to case.
      public var headers: HTTPFields

      /// How often the client sends a heartbeat. See
      /// ``RealtimeClient/Configuration/heartbeatInterval``.
      public var heartbeatInterval: Duration

      /// How long the client waits for the server to answer a request. See
      /// ``RealtimeClient/Configuration/requestTimeout``.
      public var requestTimeout: Duration

      /// Whether subscribing to a channel connects the client. See
      /// ``RealtimeClient/Configuration/connectsOnSubscribe``.
      public var connectsOnSubscribe: Bool

      /// How long the client keeps the socket open after the last channel is removed. See
      /// ``RealtimeClient/Configuration/disconnectOnEmptyChannelsAfter``.
      public var disconnectOnEmptyChannelsAfter: Duration

      /// Whether the client follows the app lifecycle. See
      /// ``RealtimeClient/Configuration/observesAppLifecycle``.
      public var observesAppLifecycle: Bool

      /// Whether the client reconnects as soon as the network is back. See
      /// ``RealtimeClient/Configuration/monitorsNetworkPath``.
      public var monitorsNetworkPath: Bool

      /// How much the Realtime server logs for this connection. `nil` keeps the server's level.
      public var serverLogLevel: RealtimeServerLogLevel?

      /// The WebSocket stack the client connects with. `nil` uses
      /// ``URLSessionWebSocketTransport``. When ``SupabaseClient/Configuration/Global/http`` has a
      /// ``URLSessionTransport`` whose session has a delegate, that transport uses the session's configuration and delegate, and calls the delegate on the session's
      /// `delegateQueue`. So certificate pinning also covers the WebSocket upgrade.
      public var webSocketTransport: (any WebSocketTransport)?

      /// Creates the Realtime settings.
      /// - Parameters:
      ///   - headers: Headers for the WebSocket upgrade request and `httpSend` calls. They win
      ///     over the global headers.
      ///   - heartbeatInterval: How often the client sends a heartbeat.
      ///   - requestTimeout: How long a push waits for the server reply.
      ///   - connectsOnSubscribe: Whether subscribing to a channel connects the socket.
      ///   - disconnectOnEmptyChannelsAfter: How long the socket stays open with no channels.
      ///   - observesAppLifecycle: Whether the client follows the app lifecycle.
      ///   - monitorsNetworkPath: Whether the client reconnects when the network comes back.
      ///   - serverLogLevel: The server-side log level. `nil` uses the server default.
      ///   - webSocketTransport: The WebSocket stack. `nil` uses the default transport.
      public init(
        headers: HTTPFields = [:],
        heartbeatInterval: Duration = RealtimeClient.Configuration.defaultHeartbeatInterval,
        requestTimeout: Duration = RealtimeClient.Configuration.defaultRequestTimeout,
        connectsOnSubscribe: Bool = RealtimeClient.Configuration.defaultConnectsOnSubscribe,
        disconnectOnEmptyChannelsAfter: Duration = RealtimeClient.Configuration
          .defaultDisconnectOnEmptyChannelsAfter,
        observesAppLifecycle: Bool = RealtimeClient.Configuration.defaultObservesAppLifecycle,
        monitorsNetworkPath: Bool = RealtimeClient.Configuration.defaultMonitorsNetworkPath,
        serverLogLevel: RealtimeServerLogLevel? = nil,
        webSocketTransport: (any WebSocketTransport)? = nil
      ) {
        self.headers = headers
        self.heartbeatInterval = heartbeatInterval
        self.requestTimeout = requestTimeout
        self.connectsOnSubscribe = connectsOnSubscribe
        self.disconnectOnEmptyChannelsAfter = disconnectOnEmptyChannelsAfter
        self.observesAppLifecycle = observesAppLifecycle
        self.monitorsNetworkPath = monitorsNetworkPath
        self.serverLogLevel = serverLogLevel
        self.webSocketTransport = webSocketTransport
      }
    }

    /// Creates a configuration.
    ///
    /// - Parameters:
    ///   - database: Settings for the database (PostgREST) sub-client.
    ///   - auth: Settings for the Auth sub-client.
    ///   - global: Settings shared across all sub-clients.
    ///   - functions: Settings for the Edge Functions sub-client.
    ///   - realtime: Settings for the Realtime sub-client.
    ///   - storage: Settings for the Storage sub-client.
    public init(
      database: Database = .init(),
      auth: Auth = .init(),
      global: Global = .init(),
      functions: Functions = .init(),
      realtime: Realtime = .init(),
      storage: Storage = .init()
    ) {
      self.database = database
      self.auth = auth
      self.global = global
      self.functions = functions
      self.realtime = realtime
      self.storage = storage
    }
  }
}
