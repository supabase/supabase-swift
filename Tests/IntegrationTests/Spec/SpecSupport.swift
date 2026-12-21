//
//  SpecSupport.swift
//
//
//  What the bodies of the spec tests share: the devices of the `Given` steps, the network a test
//  watches or answers, and the auth events a test reads.
//
//  The bodies use public API. The two exceptions are test hooks: the time a client reads
//  (`@_spi(Testing)`), and the helpers of `TestHelpers`.
//

@_spi(Testing) import Auth
import ConcurrencyExtras
import Foundation
import TestHelpers
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// MARK: - Devices

/// A device of the scenarios: a client with a storage of its own.
struct SpecDevice: Sendable {
  /// The client of the device. The call under test goes through it.
  let auth: AuthClient
  /// The requests the client sent. For a `.mock` scenario it is also the server.
  let network: SpecNetwork

  private let storage: InMemoryTestStorage
  private let storageKey: String
  /// How far the time the client reads is ahead of the system clock, in seconds.
  private let clockOffset: LockIsolated<TimeInterval>

  private init(url: URL, headers: HTTPFields, network: SpecNetwork) throws {
    let storage = InMemoryTestStorage()
    let storageKey = "sb-spec-\(UUID().uuidString.lowercased())-auth-token"
    let clockOffset = LockIsolated<TimeInterval>(0)
    var configuration = AuthClient.Configuration(
      url: url,
      storageKey: storageKey,
      headers: headers,
      storage: storage,
      // A scenario says when a token refresh happens, so the client must not start one itself.
      autoRefresh: .manual,
      http: HTTPClientConfiguration(transport: network.transport)
    )
    configuration.now = { Date().addingTimeInterval(clockOffset.value) }

    self.auth = try AuthClient(configuration: configuration)
    self.network = network
    self.storage = storage
    self.storageKey = storageKey
    self.clockOffset = clockOffset
  }

  /// A device on the local stack. "No session is stored" on it.
  static func onStack() async throws -> SpecDevice {
    let key = DotEnv.supabasePublishableKey
    let device = try SpecDevice(
      url: AuthClientIntegrationTests.authURL,
      headers: [.apikey: key, .authorization: "Bearer \(key)"],
      network: .stack()
    )
    await device.auth.initialization()
    return device
  }

  /// A device whose server is the test, for a `.mock` scenario. No request leaves the process.
  static func mocked() async throws -> SpecDevice {
    let device = try SpecDevice(
      url: SpecNetwork.mockURL, headers: [:], network: .mock())
    await device.auth.initialization()
    return device
  }
}

// MARK: - Stacks

/// The local stacks a spec test runs on. A scenario with no setting in its `Given` steps runs on
/// the default one, `Tests/IntegrationTests/supabase`. A scenario that names a setting of the
/// Auth server needs a stack that has it.
enum SpecStack {
  /// The session inactivity timeout of `Tests/IntegrationTests/supabase-session-limits`. Keep it
  /// equal to `inactivity_timeout` in the `config.toml` of that project.
  static let sessionInactivityTimeout: Duration = .seconds(2)
}

// MARK: - Given

extension SpecDevice {
  private static let password = "The.Pa55word!"

  private static func newEmail() -> String {
    "spec-\(UUID().uuidString.lowercased())@supabase.com"
  }

  /// "A signed-in user", on the local stack: a new user, signed in on a new device.
  static func signedIn() async throws -> SpecDevice {
    let device = try await onStack()
    _ = try await device.auth.signUp(email: newEmail(), password: password)
    return device
  }

  /// "A user signed in on two devices", on the local stack: a new user with two sessions.
  static func signedInOnTwoDevices() async throws -> (first: SpecDevice, second: SpecDevice) {
    let email = newEmail()
    let first = try await onStack()
    let second = try await onStack()
    _ = try await first.auth.signUp(email: email, password: password)
    try await second.auth.signIn(email: email, password: password)
    return (first, second)
  }

  /// "A signed-in user" of a `.mock` scenario: the test's server signs the user in.
  static func signedInMocked() async throws -> SpecDevice {
    let device = try await mocked()
    device.network.answerSignIn(with: .signedIn)
    try await device.auth.signIn(email: newEmail(), password: password)
    return device
  }

  /// "The stored access token has expired": moves the time the client reads past the expiry of
  /// the stored session. That is what the client judges the token by. The server still accepts
  /// the refresh token.
  func expireStoredAccessToken() throws {
    let session = try #require(auth.currentSession)
    let lifetime = TimeInterval(session.expiresIn.components.seconds)
    clockOffset.withValue { $0 += lifetime + 60 }
  }

  /// "The session has been inactive for longer than the timeout": waits, with no token refresh,
  /// until the Auth server has ended the session. For a stack with a session inactivity timeout.
  func letSessionTimeOut() async throws {
    try await Task.sleep(for: SpecStack.sessionInactivityTimeout + .milliseconds(300))
  }

  /// "A second client has refreshed the session twice, starting from the stored refresh token."
  /// The second client gets a copy of the session, as an app extension does. The device still
  /// holds the first refresh token, which is then two refreshes old.
  func refreshSessionTwiceOnSecondClient() async throws {
    let session = try #require(auth.currentSession)
    let second = try await SpecDevice.onStack()
    try await second.auth.importSession(
      accessToken: session.accessToken, refreshToken: session.refreshToken)
    _ = try await second.auth.refreshSession()
    _ = try await second.auth.refreshSession()
  }

  /// "An unfinished PKCE sign-in has left its code verifier in storage": starts an OAuth sign-in
  /// and never finishes it. The call sends no request.
  func startPKCESignIn() async throws -> OAuthFlow {
    try await auth.oauthSignInURL(.github)
  }

  /// "The user was deleted through the admin API."
  func deleteUser() async throws {
    let user = try #require(auth.currentUser)
    try await AuthClientIntegrationTests.makeAdminClient().deleteUser(id: user.id)
  }

  /// "The user was banned through the admin API."
  func banUser() async throws {
    let user = try #require(auth.currentUser)
    _ = try await AuthClientIntegrationTests.makeAdminClient().updateUser(
      id: user.id, AdminUpdateUser(banDuration: .seconds(24 * 60 * 60)))
  }
}

// MARK: - Then

extension SpecDevice {
  /// Whether the storage of the device holds a session. `auth.currentSession` is what the client
  /// holds in memory.
  var storageHoldsSession: Bool {
    storage.retrieve(key: storageKey) != nil
  }

  /// Whether the storage of the device still holds the PKCE flow `flow`, and so its code verifier.
  func storageHolds(_ flow: OAuthFlow) -> Bool {
    storageMentions(flow.id.uuidString)
  }

  /// Whether any value in the storage of the device holds `text`, in any letter case.
  func storageMentions(_ text: String) -> Bool {
    storage.storage.values.contains {
      String(decoding: $0, as: UTF8.self).localizedCaseInsensitiveContains(text)
    }
  }

  /// Starts to record the auth events of the device. Call it after the `Given` steps.
  func recordEvents() -> SpecEvents {
    SpecEvents(auth.events())
  }
}

/// The auth events of one device, from the moment the recording started.
struct SpecEvents: Sendable {
  private let changes: AsyncStream<AuthChange>

  fileprivate init(_ changes: AsyncStream<AuthChange>) {
    self.changes = changes
  }

  /// Ends the recording and returns every change so far. The first one is the
  /// ``AuthEvent/initialSession`` that every stream of events starts with.
  ///
  /// A client hands a change to its streams before the call that caused it returns, so no change
  /// is still on its way. A cancelled reader gets what the stream holds, and then the stream ends.
  func ended() async -> [AuthChange] {
    let reader = Task {
      var seen: [AuthChange] = []
      for await change in changes { seen.append(change) }
      return seen
    }
    reader.cancel()
    return await reader.value
  }
}

extension [AuthChange] {
  /// The reason of each sign-out event among the changes, in order.
  var signOutReasons: [SignOutReason?] {
    filter { $0.event == .signedOut }.map(\.signOutReason)
  }
}

// MARK: - The network

/// What the server of a `.mock` scenario does with a request.
enum SpecAnswer: Sendable {
  /// `204 No Content`.
  case noContent
  /// `200 OK` with a session.
  case session(SpecServerSession)
  /// An error status. With a `code`, the body is an error of the Auth server.
  case error(HTTPResponse.Status, String? = nil)
  /// No answer: the connection drops.
  case networkFailure
}

/// A session as the server of a `.mock` scenario sends it.
struct SpecServerSession: Sendable {
  let accessToken: String
  let refreshToken: String

  /// The session the user signs in with.
  static let signedIn = SpecServerSession(
    accessToken: "spec-access-token", refreshToken: "spec-refresh-token")
  /// The session a token refresh answers with: "a new session".
  static let refreshed = SpecServerSession(
    accessToken: "spec-refreshed-access-token", refreshToken: "spec-refreshed-refresh-token")

  fileprivate var body: Data {
    let expiresAt = Int(Date().timeIntervalSince1970) + 3600
    return Data(
      """
      {
        "access_token": "\(accessToken)",
        "token_type": "bearer",
        "expires_in": 3600,
        "expires_at": \(expiresAt),
        "refresh_token": "\(refreshToken)",
        "user": {
          "id": "f33d3ec9-a2ee-47c4-80e1-5bd919f3d8b8",
          "aud": "authenticated",
          "role": "authenticated",
          "email": "spec@supabase.com",
          "phone": "",
          "app_metadata": { "provider": "email", "providers": ["email"] },
          "user_metadata": {},
          "identities": [],
          "created_at": "2022-03-30T10:33:41.005433Z",
          "updated_at": "2022-03-30T10:33:41.022688Z"
        }
      }
      """.utf8)
  }
}

/// The network of a device. It records every request. It sends each one to the local stack, or
/// lets the test answer it.
struct SpecNetwork: Sendable {
  /// One answer of the local stack.
  private struct Exchange {
    let request: HTTPRequest
    let body: Data
  }

  /// A place where requests wait until the test lets them go on.
  private struct Hold {
    enum Point { case beforeTheServer, afterTheServer }
    let point: Point
    let matches: @Sendable (HTTPRequest) -> Bool
    let gate: Gate
  }

  fileprivate static let mockURL = URL(string: "http://spec.invalid/auth/v1")!

  fileprivate let transport: RecordingTransport
  private let exchanges = LockIsolated<[Exchange]>([])
  private let holds = LockIsolated<[Hold]>([])

  private init(transport: RecordingTransport) {
    self.transport = transport
  }

  /// A network with no server but the test: a request that no `answer…` call covers fails the
  /// test.
  fileprivate static func mock() -> SpecNetwork {
    SpecNetwork(transport: RecordingTransport())
  }

  /// A network that sends every request to the local stack.
  fileprivate static func stack() -> SpecNetwork {
    let network = SpecNetwork(transport: RecordingTransport())
    let live = URLSessionTransport()
    network.transport.respond { [network] request, body in
      await network.wait(at: .beforeTheServer, for: request)
      let (response, stream) = try await live.send(request, body: body.map { HTTPBody($0) })
      let data = if let stream { try await Data(collecting: stream, upTo: .max) } else { Data() }
      network.exchanges.withValue { $0.append(Exchange(request: request, body: data)) }
      await network.wait(at: .afterTheServer, for: request)
      return (response, data)
    }
    return network
  }

  private func wait(at point: Hold.Point, for request: HTTPRequest) async {
    for hold in holds.value where hold.point == point && hold.matches(request) {
      await hold.gate.pass()
    }
  }
}

// What a test reads.
extension SpecNetwork {
  /// Every request the client sent so far, in order.
  var requests: [HTTPRequest] {
    transport.requests.map(\.head)
  }

  /// The logout requests the client sent so far, in order.
  var logoutRequests: [HTTPRequest] {
    requests.filter(\.isLogout)
  }

  /// The token refreshes the client sent so far, in order.
  var tokenRefreshes: [HTTPRequest] {
    requests.filter(\.isTokenRefresh)
  }

  /// The sessions the local stack answered token refreshes with, in order.
  var refreshedSessions: [SpecServerSession] {
    exchanges.value.filter(\.request.isTokenRefresh).compactMap { exchange in
      guard
        let json = try? JSONSerialization.jsonObject(with: exchange.body) as? [String: Any],
        let accessToken = json["access_token"] as? String,
        let refreshToken = json["refresh_token"] as? String
      else { return nil }
      return SpecServerSession(accessToken: accessToken, refreshToken: refreshToken)
    }
  }
}

// What a test holds, on the local stack.
extension SpecNetwork {
  /// "The logout request is held": each logout request waits, before it reaches the server, until
  /// the returned gate opens.
  func holdLogoutRequests() -> Gate {
    hold(\.isLogout, at: .beforeTheServer)
  }

  /// "A token refresh is sent and its answer is held": the answer to each token refresh waits,
  /// after the server sent it, until the returned gate opens.
  func holdTokenRefreshAnswers() -> Gate {
    hold(\.isTokenRefresh, at: .afterTheServer)
  }

  private func hold(
    _ matches: @escaping @Sendable (HTTPRequest) -> Bool, at point: Hold.Point
  ) -> Gate {
    let gate = Gate()
    holds.withValue { $0.append(Hold(point: point, matches: matches, gate: gate)) }
    return gate
  }
}

// What the server of a `.mock` scenario answers.
extension SpecNetwork {
  /// "The server answers the logout request with …": the first logout request gets the first
  /// answer, the second the second, and the last answer repeats.
  func answerLogout(with answers: SpecAnswer...) {
    answer(\.isLogout, with: answers)
  }

  /// "The server answers the token refresh with …", or "the token refresh fails with …".
  func answerTokenRefresh(with answers: SpecAnswer...) {
    answer(\.isTokenRefresh, with: answers)
  }

  fileprivate func answerSignIn(with session: SpecServerSession) {
    answer(\.isPasswordSignIn, with: [.session(session)])
  }

  private func answer(
    _ matches: @escaping @Sendable (HTTPRequest) -> Bool, with answers: [SpecAnswer]
  ) {
    let received = LockIsolated(0)
    transport.respond(when: matches) { _, _ in
      let index = received.withValue { count in
        defer { count += 1 }
        return min(count, answers.count - 1)
      }
      return try answers[index].response()
    }
  }
}

extension SpecAnswer {
  fileprivate func response() throws -> (HTTPResponse, Data) {
    switch self {
    case .noContent:
      return (HTTPResponse(status: .noContent), Data())
    case .session(let session):
      return (
        HTTPResponse(status: .ok, headerFields: [.contentType: "application/json"]), session.body
      )
    case .error(let status, let code):
      // The body of the Auth server for API version 2024-01-01, or of a proxy that sends none.
      let body = code.map { #"{"code":"\#($0)","message":"\#($0)"}"# } ?? "{}"
      return (
        HTTPResponse(status: status, headerFields: [.contentType: "application/json"]),
        Data(body.utf8)
      )
    case .networkFailure:
      // The client sends a logout or a refresh again only when the request never reached the
      // server. A lost connection may have, so the client throws at once, with no wait.
      throw URLError(.networkConnectionLost)
    }
  }
}

extension HTTPRequest {
  /// The value of the query item `name`, or `nil` when the request has none.
  func queryValue(_ name: String) -> String? {
    url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
      .queryItems?.first { $0.name == name }?.value
  }

  /// The bearer credential of the request, or `nil` when it has none.
  var bearerCredential: String? {
    guard let authorization = headerFields[.authorization], authorization.hasPrefix("Bearer ")
    else { return nil }
    return String(authorization.dropFirst("Bearer ".count))
  }

  fileprivate var isLogout: Bool {
    method == .post && url?.path.hasSuffix("/logout") == true
  }

  fileprivate var isTokenRefresh: Bool {
    isTokenRequest && queryValue("grant_type") == "refresh_token"
  }

  fileprivate var isPasswordSignIn: Bool {
    isTokenRequest && queryValue("grant_type") == "password"
  }

  private var isTokenRequest: Bool {
    method == .post && url?.path.hasSuffix("/token") == true
  }
}
