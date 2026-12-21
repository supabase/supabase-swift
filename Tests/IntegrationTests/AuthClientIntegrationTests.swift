//
//  AuthClientIntegrationTests.swift
//
//
//  Created by Guilherme Souza on 27/03/24.
//

import ConcurrencyExtras
import Crypto
import CustomDump
import Foundation
import HTTPTypes
import Helpers
import InlineSnapshotTesting
import Logging
import P256K
import TestHelpers
import Testing

@_spi(Experimental) @testable import Auth

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct AuthClientIntegrationTests {
  let authClient = try! makeClient()

  static let authURL = URL(string: "\(DotEnv.supabaseURL)/auth/v1")!

  static func makeAdminClient() -> AuthAdminClient {
    AuthAdminClient(configuration: .init(url: authURL, secretKey: DotEnv.supabaseSecretKey))
  }

  static func makeClient(
    serviceRole: Bool = false,
    storage: any AuthStorage = InMemoryTestStorage(),
    storageKey: String = "sb-test-\(UUID().uuidString)-auth-token",
    redirectTo: URL? = nil,
    acceptsImplicitTokens: Bool = false,
    logger: Logging.Logger = supabaseDefaultLogger(label: "io.supabase.auth")
  ) throws -> AuthClient {
    let key = serviceRole ? DotEnv.supabaseSecretKey : DotEnv.supabasePublishableKey
    return try AuthClient(
      configuration: AuthClient.Configuration(
        url: authURL,
        storageKey: storageKey,
        headers: [
          .apikey: key,
          .authorization: "Bearer \(key)",
        ],
        storage: storage,
        redirectTo: redirectTo,
        acceptsImplicitTokens: acceptsImplicitTokens,
        logger: logger
      )
    )
  }

  @Test
  func tokensAndPasswordsNeverReachTheLogs() async throws {
    let recorder = LogRecorder()
    let client = try Self.makeClient(logger: recorder.makeLogger())
    let email = mockEmail()
    let password = mockPassword()

    _ = try await client.signUp(email: email, password: password)
    let first = try await client.session()
    let refreshed = try await client.refreshSession()
    _ = try await client.user()
    try await client.signOut()

    let logged = recorder.entries.joined(separator: "\n")
    #expect(logged.contains("/auth/v1/token"), "The client logged no requests.")
    for secret in [
      password, first.accessToken, first.refreshToken, refreshed.accessToken,
      refreshed.refreshToken,
    ] {
      #expect(!logged.contains(secret), "A secret reached the log.")
    }
  }

  @Test
  func anExpiredStoredSessionIsRefreshedBeforeTheInitialSession() async throws {
    try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())
    let signedIn = try await authClient.session()
    let (storage, key) = try storing(signedIn, expiredBy: 60)

    let client = try Self.makeClient(storage: storage, storageKey: key)
    var changes = client.events().makeAsyncIterator()

    let initial = try #require(await changes.next())
    #expect(initial.event == .initialSession)
    let refreshed = try #require(initial.session)
    #expect(refreshed.refreshToken != signedIn.refreshToken)
    #expect(refreshed.user.id == signedIn.user.id)
    #expect(!refreshed.isExpired())
  }

  @Test
  func aRejectedRefreshTokenSignsOutInTheInitialSession() async throws {
    try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())
    var rejected = try await authClient.session()
    // A well-formed token the server does not know. A malformed one is a `validation_failed`
    // answer, which is not a rejection of the session.
    rejected.refreshToken = "aaaaaaaaaaaa"
    let (storage, key) = try storing(rejected, expiredBy: 60)

    let client = try Self.makeClient(storage: storage, storageKey: key)
    var changes = client.events().makeAsyncIterator()

    let initial = try #require(await changes.next())
    #expect(initial.event == .initialSession)
    #expect(initial.status == .signedOut(.sessionExpired))
    #expect(try storage.retrieve(key: key) == nil)
  }

  /// A storage that holds `session` as one that a client received `seconds` after it expired.
  private func storing(
    _ session: Session, expiredBy seconds: TimeInterval
  ) throws -> (storage: InMemoryTestStorage, key: String) {
    let storage = InMemoryTestStorage()
    let key = "sb-startup-refresh-\(UUID().uuidString)-auth-token"
    let receivedAt = Date().addingTimeInterval(-session.expiresIn.timeInterval - seconds)
    try storage.store(
      key: key,
      value: PersistedSessionCodec.encode(session.received(at: receivedAt))
    )
    return (storage, key)
  }

  @Test
  func importSessionSignsInASecondClientOnce() async throws {
    try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())

    let client2 = try Self.makeClient()
    await client2.initialization()
    let events = client2.events()

    let sessionFromClient1 = try await authClient.session()
    let sessionFromClient2 = try await client2.importSession(
      accessToken: sessionFromClient1.accessToken,
      refreshToken: sessionFromClient1.refreshToken
    )
    client2.dependencies.sessionStore.finishChanges()

    expectNoDifference(sessionFromClient1.accessToken, sessionFromClient2.accessToken)
    expectNoDifference(sessionFromClient1.refreshToken, sessionFromClient2.refreshToken)
    expectNoDifference(sessionFromClient1.expiresAt, sessionFromClient2.expiresAt)
    let changes = await events.collect()
    expectNoDifference(changes.map(\.event), [.initialSession, .signedIn])
  }

  #if canImport(Observation)
    @MainActor
    @Test
    func authModelFollowsASignInAndASignOut() async throws {
      guard #available(iOS 17, macOS 14, tvOS 17, watchOS 10, visionOS 1, *) else { return }

      let model = AuthModel(client: authClient)
      try #require(await waitUntil { await !model.isLoading })
      #expect(model.status == .signedOut(.sessionMissing))

      let email = mockEmail()
      try await signUpIfNeededOrSignIn(email: email, password: mockPassword())
      try #require(await waitUntil { await model.session != nil })
      #expect(model.session == authClient.currentSession)
      #expect(model.user?.email == email)

      try await authClient.signOut()
      try #require(await waitUntil { await model.session == nil })
      #expect(model.status == .signedOut(.userInitiated))
    }
  #endif

  @Test
  func signOutLocalKeepsTheOtherSessionsOfTheUser() async throws {
    let (thisDevice, otherDevice) = try await signInOnTwoDevices()

    try await thisDevice.signOut()

    #expect(thisDevice.status == .signedOut(.userInitiated))
    _ = try await otherDevice.refreshSession()
  }

  @Test
  func signOutGlobalEndsEveryOtherSessionOfTheUser() async throws {
    let (thisDevice, otherDevice) = try await signInOnTwoDevices()

    try await thisDevice.signOut(scope: .global)

    #expect(thisDevice.status == .signedOut(.userInitiated))
    let error = await #expect(throws: AuthError.self) { try await otherDevice.refreshSession() }
    #expect(error?.kind == .sessionInvalidated)
  }

  @Test
  func aCallWithTheAccessTokenOfAnEndedSessionSignsOutAsExpired() async throws {
    let (thisDevice, otherDevice) = try await signInOnTwoDevices()

    try await thisDevice.signOut(scope: .global)

    let error = await #expect(throws: AuthError.self) { try await otherDevice.user() }
    #expect(error?.code == .sessionNotFound)
    #expect(otherDevice.status == .signedOut(.sessionExpired))
  }

  @Test
  func signOutOthersKeepsThisSession() async throws {
    let (thisDevice, otherDevice) = try await signInOnTwoDevices()

    try await thisDevice.signOut(scope: .others)

    _ = try await thisDevice.refreshSession()
    let error = await #expect(throws: AuthError.self) { try await otherDevice.refreshSession() }
    #expect(error?.kind == .sessionInvalidated)
  }

  @Test
  func signUpAndSignInWithEmail() async throws {
    try await expectAuthEvents([.initialSession, .signedIn, .signedOut, .signedIn]) {
      let email = mockEmail()
      let password = mockPassword()

      let metadata: [String: JSONValue] = [
        "test": .number(42)
      ]

      let result = try await authClient.signUp(
        email: email,
        password: password,
        options: SignUpOptions(userMetadata: metadata)
      )

      guard case .signedIn(let session) = result else {
        Issue.record("Expected .signedIn, got \(result)")
        return
      }
      #expect(authClient.currentSession == session)
      #expect(session.user.email == email)
      #expect(session.user.userMetadata["test"] == 42)

      try await authClient.signOut()

      try await authClient.signIn(email: email, password: password)
    }
  }

  @Test
  func signInWithWeb3Solana() async throws {
    try await expectAuthEvents([.initialSession, .signedIn]) {
      let privateKey = Curve25519.Signing.PrivateKey()
      let address = base58Encode(privateKey.publicKey.rawRepresentation)
      let issuedAt = ISO8601DateFormatter().string(from: Date())

      let message = """
        localhost:3000 wants you to sign in with your Solana account:
        \(address)

        I accept the Terms of Service

        URI: http://localhost:3000
        Version: 1
        Issued At: \(issuedAt)
        """

      let signature = try privateKey.signature(for: Data(message.utf8))

      let session = try await authClient.signInWithWeb3(
        Web3Credentials(
          chain: .solana,
          message: message,
          signature: signature.base64EncodedString()
        )
      )

      #expect(!session.accessToken.isEmpty)
    }
  }

  @Test
  func signInWithWeb3Ethereum() async throws {
    try await expectAuthEvents([.initialSession, .signedIn]) {
      let privateKeyHex = "4c0883a69102937d6231471b5dbb6204fe5129617082792ae468d01a3f362318"
      let address = "0x2c7536E3605D9C16a7a3D7b1898e529396a65c23"
      let issuedAt = ISO8601DateFormatter().string(from: Date())

      let message = """
        localhost:3000 wants you to sign in with your Ethereum account:
        \(address)

        I accept the Terms of Service

        URI: http://localhost:3000
        Version: 1
        Chain ID: 1
        Nonce: supabaseswiftintegrationtest
        Issued At: \(issuedAt)
        """

      let signature = try signEthereumPersonalMessage(message, privateKeyHex: privateKeyHex)

      let session = try await authClient.signInWithWeb3(
        Web3Credentials(
          chain: .ethereum,
          message: message,
          signature: signature
        )
      )

      #expect(!session.accessToken.isEmpty)
    }
  }

  @Test
  func signInWithEmail_invalidEmail() async throws {
    let email = mockEmail()
    let password = mockPassword()

    do {
      try await authClient.signIn(email: email, password: password)
      Issue.record("Expect failure")
    } catch {
      if let error = error as? AuthError {
        #expect(error.localizedDescription == "Invalid login credentials")
      } else {
        Issue.record("Unexpected error: \(error)")
      }
    }
  }

  @Test
  func signOut_otherScope_shouldSignOutLocally() async throws {
    try await expectAuthEvents([.initialSession, .signedIn]) {
      let email = mockEmail()
      let password = mockPassword()

      try await signUpIfNeededOrSignIn(email: email, password: password)
      try await authClient.signOut(scope: .others)
    }
  }

  @Test
  func reauthenticate() async throws {
    let email = mockEmail()
    let password = mockPassword()

    try await signUpIfNeededOrSignIn(email: email, password: password)
    try await authClient.reauthenticate()
  }

  @Test
  func user() async throws {
    let email = mockEmail()
    let password = mockPassword()

    try await signUpIfNeededOrSignIn(email: email, password: password)
    let user = try await authClient.user()
    #expect(user.email == email)
  }

  @Test
  func userWithCustomJWT() async throws {
    let firstUserSession = try await signUpIfNeededOrSignIn(
      email: mockEmail(),
      password: mockPassword()
    ).session
    let secondUserSession = try await signUpIfNeededOrSignIn(
      email: mockEmail(),
      password: mockPassword()
    )

    let accessToken = try #require(firstUserSession?.accessToken)
    let user = try await authClient.user(jwt: accessToken)

    #expect(user.id == firstUserSession?.user.id)
    #expect(user.id != secondUserSession.user.id)
  }

  @Test
  func updateUser() async throws {
    try await expectAuthEvents([.initialSession, .signedIn, .userUpdated]) {
      try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())

      let updatedUser = try await authClient.updateUser(
        .init(userMetadata: ["test": .number(42)]))
      #expect(updatedUser.userMetadata["test"] == 42)
    }
  }

  @Test
  func identities() async throws {
    let session = try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())
    let identities = try await authClient.identities()
    expectNoDifference(
      session.user.identities?.map(\.id) ?? [],
      identities.map(\.id)
    )
  }

  @Test
  func unlinkIdentity_withOnlyOneIdentity() async throws {
    let identities = try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())
      .user.identities
    let identity = try #require(identities?.first)

    do {
      try await authClient.unlinkIdentity(identity)
      Issue.record("Expect failure")
    } catch let error as AuthError {
      #expect(error.code == .singleIdentityNotDeletable)
    }
  }

  @Test
  func unlinkIdentityStoresTheUserFromTheServer() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    let password = mockPassword()
    let phone = "1555\(Int.random(in: 1_000_000...9_999_999))"
    let created = try await admin.createUser(
      AdminCreateUser(
        email: email, phone: phone, password: password, confirmsEmail: true, confirmsPhone: true)
    )
    do {
      let session = try await authClient.signIn(email: email, password: password)
      let phoneIdentity = try #require(session.user.identities?.first { $0.provider == "phone" })

      try await expectAuthEvents([.initialSession, .userUpdated]) {
        try await authClient.unlinkIdentity(phoneIdentity)
      }

      let user = try #require(authClient.currentUser)
      #expect(user.identities?.map(\.provider) == ["email"])
      #expect(user.appMetadata["providers"] == ["email"])
      #expect(user.phone == nil)
      let serverUser = try await authClient.user()
      expectNoDifference(user, serverUser)
    } catch {
      try? await admin.deleteUser(id: created.id)
      throw error
    }
    try await admin.deleteUser(id: created.id)
  }

  @Test
  func resetPassword() async throws {
    let email = mockEmail()
    try await authClient.resetPassword(email: email)
  }

  @Test
  func signInWithEmailOTPAndVerifyIt() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    try await admin.createUser(
      AdminCreateUser(email: email, password: mockPassword(), confirmsEmail: true)
    )

    try await authClient.signInWithOTP(
      email: email, options: EmailOTPOptions(shouldCreateUser: false))
    _ = try await MailCatcher().latestLink(to: email)
    let token = try await emailOTP(for: email, admin: admin)

    let result = LockIsolated<VerifyOTPResult?>(nil)
    try await expectAuthEvents([.initialSession, .signedIn]) {
      let value = try await authClient.verifyOTP(email: email, token: token, type: .email)
      result.setValue(value)
    }
    guard case .signedIn(let session) = result.value else {
      Issue.record("Expected .signedIn, got \(String(describing: result.value))")
      return
    }
    #expect(session.user.email == email)
    #expect(authClient.currentSession == session)
  }

  @Test
  func signInWithOTPCreatesAUserWithItsMetadata() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()

    try await authClient.signInWithOTP(
      email: email, options: EmailOTPOptions(userMetadata: ["plan": "free"]))
    _ = try await MailCatcher().latestLink(to: email)
    let token = try await emailOTP(for: email, admin: admin)
    let result = try await authClient.verifyOTP(email: email, token: token, type: .email)

    guard case .signedIn(let session) = result else {
      Issue.record("Expected .signedIn, got \(result)")
      return
    }
    #expect(session.user.userMetadata["plan"] == "free")
  }

  /// Default options leave `create_user` out, so this proves that the server creates the user.
  @Test
  func signInWithOTPWithDefaultOptionsCreatesTheUser() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()

    try await authClient.signInWithOTP(email: email)
    _ = try await MailCatcher().latestLink(to: email)
    let token = try await emailOTP(for: email, admin: admin)
    let result = try await authClient.verifyOTP(email: email, token: token, type: .email)

    guard case .signedIn(let session) = result else {
      Issue.record("Expected .signedIn, got \(result)")
      return
    }
    #expect(session.user.email == email)
    try await admin.deleteUser(id: session.user.id)
  }

  @Test
  func signInWithOTPWithoutCreatingAUserFailsWithOTPDisabled() async throws {
    let error = await #expect(throws: AuthError.self) {
      try await authClient.signInWithOTP(
        email: mockEmail(), options: EmailOTPOptions(shouldCreateUser: false))
    }
    #expect(error?.code == .otpDisabled)
    #expect(error?.response?.status == 422)
  }

  /// The local stack's magic link email has no code, and the native stack cannot serve a custom
  /// template. A new magic link from the admin API carries the code instead.
  private func emailOTP(for email: String, admin: AuthAdminClient) async throws -> String {
    try await admin.generateLink(.magicLink(email: email)).properties.emailOTP
  }

  @Test
  func resendEmailSucceeds() async throws {
    let email = mockEmail()
    try await authClient.signInWithOTP(email: email)

    try await authClient.resend(
      email: email, type: .signup, options: .init(redirectTo: URL(string: "http://localhost:3000")!)
    )
  }

  @Test
  func refreshToken() async throws {
    try await expectAuthEvents([.initialSession, .signedIn, .tokenRefreshed]) {
      try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())

      let refreshedSession = try await authClient.refreshSession()
      let currentStoredSession = try await authClient.session()

      #expect(currentStoredSession.accessToken == refreshedSession.accessToken)
    }
  }

  @Test
  func signInAnonymous() async throws {
    try await expectAuthEvents([.initialSession, .signedIn]) {
      try await authClient.signInAnonymously()
    }
  }

  @Test
  func signInAnonymouslyStoresUserMetadata() async throws {
    try await expectAuthEvents([.initialSession, .signedIn]) {
      let session = try await authClient.signInAnonymously(
        userMetadata: ["nickname": "guest"]
      )

      #expect(session.user.isAnonymous)
      #expect(session.user.userMetadata["nickname"] == "guest")
      #expect(try await authClient.user().userMetadata["nickname"] == "guest")
    }
  }

  @Test
  func signInAnonymousAndLinkUserWithEmail() async throws {
    try await expectAuthEvents([.initialSession, .signedIn, .userUpdated]) {
      try await authClient.signInAnonymously()

      let email = mockEmail()
      let user = try await authClient.updateUser(UpdateUser(email: email))

      #expect(user.email == email)
    }
  }

  @Test
  func deleteAccountAndSignOut() async throws {
    let response = try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())

    let session = try #require(response.session)

    var request = URLRequest(url: URL(string: "\(DotEnv.supabaseURL)/rest/v1/rpc/delete_user")!)
    request.httpMethod = "POST"
    request.setValue(DotEnv.supabasePublishableKey, forHTTPHeaderField: "apikey")
    request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "Authorization")

    _ = try await URLSession.shared.data(for: request)

    try await expectAuthEvents([.initialSession, .signedOut]) {
      try await authClient.signOut()
    }
  }

  @Test
  func linkIdentity() async throws {
    try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())

    let url = try await authClient.linkIdentityURL(.apple).url
    #expect(url.absoluteString.contains("apple.com"))
  }

  @Test(.disabled("Requires secret key and pre-seeded users"))
  func listUsers() async throws {
    let admin = Self.makeAdminClient()
    let pagination = try await admin.listUsers(pageSize: 10)
    #expect(pagination.users.count == 10)
    #expect(pagination.audience == "authenticated")
    #expect(pagination.nextPage == 2)
  }

  @Test
  func adminListPasskeysEmptyForNewUser() async throws {
    let email = mockEmail()
    let password = mockPassword()
    try await signUpIfNeededOrSignIn(email: email, password: password)
    let session = try await authClient.session()

    let admin = Self.makeAdminClient()
    let passkeys = try await admin.passkeys.list(forUser: session.user.id)
    #expect(passkeys.isEmpty)
  }

  @Test
  func adminDeletePasskeyNotFound() async throws {
    let email = mockEmail()
    let password = mockPassword()
    try await signUpIfNeededOrSignIn(email: email, password: password)
    let session = try await authClient.session()

    let admin = Self.makeAdminClient()
    do {
      try await admin.passkeys.delete(id: UUID(), forUser: session.user.id)
      Issue.record("Expected deletePasskey to throw for a nonexistent passkey")
    } catch let error as AuthError {
      #expect(error.kind == .server)
      #expect(error.response?.status == 404)
    }
  }

  @Test
  func passkeyAuthenticationOptionsAreTheBarePublicKey() async throws {
    let options = try await authClient.passkeys.authenticationOptions()

    let publicKey = try WebAuthnRequestOptions(publicKey: options.options)
    #expect(publicKey.rpID == "localhost")
    #expect(!publicKey.challenge.isEmpty)
  }

  @Test
  func passkeyRegistrationOptionsAreTheBarePublicKey() async throws {
    try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())
    let session = try await authClient.session()

    let options = try await authClient.passkeys.registrationOptions()

    let publicKey = try WebAuthnCreationOptions(publicKey: options.options)
    #expect(publicKey.rpID == "localhost")
    #expect(publicKey.userID == Data(session.user.id.uuidString.lowercased().utf8))
    #expect(publicKey.excludedCredentialIDs.isEmpty)
  }

  @Test
  func passkeyVerifyAuthenticationAcceptsTheChallengeIDAndRejectsAForgedCredential() async throws {
    let options = try await authClient.passkeys.authenticationOptions()

    await #expect {
      try await authClient.passkeys.verifyAuthentication(
        challengeID: options.challengeID,
        credential: [
          "id": "Zm9yZ2Vk", "rawId": "Zm9yZ2Vk", "type": "public-key",
          "response": [
            "clientDataJSON": "e30", "authenticatorData": "AA", "signature": "AA",
            "userHandle": "AA",
          ],
        ]
      )
    } throws: { error in
      // A malformed challenge ID would fail first with "challenge_id must be a valid UUID".
      let error = error as? AuthError
      return error?.kind == .server && error?.message.contains("challenge_id") == false
    }
  }

  @Test
  func mfaWebAuthnChallengeWrapsPublicKeyAndVerifyAcceptsTheType() async throws {
    try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())

    let factorID = try await authClient.mfa.enrollWebAuthnFactor(friendlyName: "Laptop")
    let challenge = try await authClient.mfa.challenge(factorID: factorID)
    let webauthn = try #require(challenge.webauthn)

    #expect(webauthn.type == .create)
    let publicKey = try WebAuthnCreationOptions(publicKey: webauthn.publicKeyOptions())
    #expect(publicKey.rpID == "localhost")

    await #expect {
      try await authClient.mfa.verify(
        factorID: factorID, challengeID: challenge.id, type: webauthn.type,
        credentialResponse: ["id": "Zm9yZ2Vk", "type": "public-key"])
    } throws: { error in
      // Without `webauthn.type` the server answers "WebAuthn type must be create or request".
      (error as? AuthError)?.message == "Invalid credential_response"
    }
  }

  @Test
  func signOut() async throws {
    let changes = try await expectAuthEvents([.initialSession, .signedIn, .signedOut]) {
      try await signUpIfNeededOrSignIn(email: mockEmail(), password: mockPassword())

      _ = try await authClient.session()
      #expect(authClient.currentSession != nil)

      try await authClient.signOut()

      do {
        _ = try await authClient.session()
        Issue.record("Expected to throw AuthError.sessionMissing")
      } catch let error as AuthError {
        #expect(error.kind == .sessionMissing)
      }
      #expect(authClient.currentSession == nil)
    }
    #expect(changes.last?.signOutReason == .userInitiated)
    #expect(authClient.status == .signedOut(.userInitiated))
  }

  @Test
  func pkceRecoveryLinkSignsInThroughHandleRedirect() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    try await admin.createUser(
      AdminCreateUser(email: email, password: mockPassword(), confirmsEmail: true)
    )

    try await authClient.resetPassword(
      email: email,
      options: .init(redirectTo: URL(string: "http://localhost:3000")!)
    )
    let link = try await MailCatcher().latestLink(to: email)
    let location = try await redirectLocation(of: link)
    let items = URLComponents(url: location, resolvingAgainstBaseURL: false)?.queryItems
    #expect(items?.contains { $0.name == "code" } == true)

    let redirectResult = LockIsolated<RedirectResult?>(nil)
    try await expectAuthEvents([.initialSession, .passwordRecovery]) {
      let value = try await authClient.handleRedirect(location)
      redirectResult.setValue(value)
    }
    let result = redirectResult.value
    guard case .signedIn(let session, let verification) = result else {
      Issue.record("Expected .signedIn, got \(String(describing: result))")
      return
    }
    #expect(session.user.email == email)
    #expect(verification == .recovery)

    let replay = try await authClient.handleRedirect(location)
    #expect(replay == result)
  }

  /// An email link carries no flow ID, so the client tries the newest flow first. The server
  /// rejects its verifier, and the client must then finish the magic-link flow and keep the
  /// recovery flow for its own link.
  ///
  /// The reset goes to another user: the server keeps one recovery token per user, so a reset for
  /// the same user makes the magic link itself invalid, before any code exchange.
  @Test
  func anEarlierMagicLinkFinishesAfterALaterPasswordReset() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    let otherEmail = mockEmail()
    let redirectTo = URL(string: "http://localhost:3000")!
    for address in [email, otherEmail] {
      try await admin.createUser(
        AdminCreateUser(
          email: address, password: mockPassword(), confirmsEmail: true)
      )
    }

    try await authClient.signInWithOTP(
      email: email, options: EmailOTPOptions(redirectTo: redirectTo))
    let magicLinkFlow = try #require(
      try await authClient.dependencies.flowStore.pendingFlows().first)
    try await authClient.resetPassword(email: otherEmail, options: .init(redirectTo: redirectTo))
    let recoveryFlow = try #require(
      try await authClient.dependencies.flowStore.pendingFlows().first)
    #expect(recoveryFlow.id != magicLinkFlow.id)

    let magicLink = try await MailCatcher().latestLink(to: email)
    let location = try await redirectLocation(of: magicLink)
    let result = try await authClient.handleRedirect(location)

    guard case .signedIn(let session, let verification) = result else {
      Issue.record("Expected .signedIn, got \(String(describing: result))")
      return
    }
    #expect(session.user.email == email)
    #expect(verification == nil)
    let pending = try await authClient.dependencies.flowStore.pendingFlows()
    #expect(pending.map(\.id) == [recoveryFlow.id])
  }

  @Test
  func implicitMagicLinkSignsInThroughHandleRedirect() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    try await admin.createUser(
      AdminCreateUser(email: email, password: mockPassword(), confirmsEmail: true)
    )

    let link = try await admin.generateLink(.magicLink(email: email))
    let location = try await redirectLocation(of: link.properties.actionLink)
    #expect(location.fragment?.contains("access_token=") == true)
    // The link goes to the Site URL, so the client needs it as its callback.
    let client = try Self.makeClient(
      redirectTo: URL(string: "http://127.0.0.1:3000")!, acceptsImplicitTokens: true)

    let result = try await client.handleRedirect(location)
    guard case .signedIn(let session, _) = result else {
      Issue.record("Expected .signedIn, got \(String(describing: result))")
      return
    }
    #expect(session.user.email == email)
  }

  @Test
  func implicitMagicLinkIsRefusedByDefault() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    try await admin.createUser(
      AdminCreateUser(email: email, password: mockPassword(), confirmsEmail: true)
    )

    let link = try await admin.generateLink(.magicLink(email: email))
    let location = try await redirectLocation(of: link.properties.actionLink)
    #expect(location.fragment?.contains("access_token=") == true)
    let client = try Self.makeClient(redirectTo: URL(string: "http://127.0.0.1:3000")!)

    let error = await #expect(throws: AuthError.self) {
      try await client.handleRedirect(location)
    }
    #expect(error?.kind == .oauthFlowFailed)
    #expect(client.currentSession == nil)
  }

  @Test
  func unrelatedURLIsNotAnAuthRedirect() async throws {
    let result = try await authClient.handleRedirect(URL(string: "http://localhost:3000/profile")!)
    #expect(result == nil)
  }

  @Test
  func implicitMagicLinkWithNoKnownCallbackIsNotHandled() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    try await admin.createUser(
      AdminCreateUser(email: email, password: mockPassword(), confirmsEmail: true)
    )

    let link = try await admin.generateLink(.magicLink(email: email))
    let location = try await redirectLocation(of: link.properties.actionLink)

    #expect(await authClient.isAuthRedirect(location) == false)
    #expect(try await authClient.handleRedirect(location) == nil)
    #expect(authClient.currentSession == nil)
  }

  /// A deep link on another path of the callback's host is not an auth redirect, even with the
  /// real code of a pending flow. The flow stays, and the real redirect still finishes it.
  @Test
  func aRecoveryCodeOnAnotherPathIsNotAnAuthRedirect() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    try await admin.createUser(
      AdminCreateUser(email: email, password: mockPassword(), confirmsEmail: true)
    )
    try await authClient.resetPassword(
      email: email,
      options: .init(redirectTo: URL(string: "http://localhost:3000")!)
    )
    let link = try await MailCatcher().latestLink(to: email)
    let location = try await redirectLocation(of: link)
    var deepLink = try #require(URLComponents(url: location, resolvingAgainstBaseURL: false))
    deepLink.path = "/invite"
    let invite = try #require(deepLink.url)

    #expect(await authClient.isAuthRedirect(invite) == false)
    #expect(try await authClient.handleRedirect(invite) == nil)
    #expect(try await authClient.dependencies.flowStore.pendingFlows().count == 1)

    #expect(await authClient.isAuthRedirect(location))
    let result = try await authClient.handleRedirect(location)
    guard case .signedIn(_, let verification) = result else {
      Issue.record("Expected .signedIn, got \(String(describing: result))")
      return
    }
    #expect(verification == .recovery)
  }

  @Test
  func generateLinkSignUp() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    let password = mockPassword()

    let link = try await admin.generateLink(
      .signUp(
        email: email,
        password: password,
        userMetadata: ["full_name": "John Doe"]
      )
    )

    expectNoDifference(link.properties.actionLink.path, "/auth/v1/verify")
    expectNoDifference(link.properties.verificationType, .signup)
    expectNoDifference(link.user.email, email)
  }

  @Test
  func generateLinkMagicLink() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    let password = mockPassword()

    try await admin.createUser(
      AdminCreateUser(email: email, password: password)
    )

    let link = try await admin.generateLink(.magicLink(email: email))

    expectNoDifference(link.properties.verificationType, .magiclink)
  }

  @Test
  func generateLinkRecovery() async throws {
    let client = try Self.makeClient(serviceRole: true)
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    let password = mockPassword()

    _ = try await client.signUp(email: email, password: password)

    let link = try await admin.generateLink(.recovery(email: email))

    expectNoDifference(link.properties.verificationType, .recovery)
  }

  @Test
  func verifyOTPForRecoveryEmitsPasswordRecovery() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    _ = try await admin.createUser(
      AdminCreateUser(email: email, password: mockPassword(), confirmsEmail: true))
    let link = try await admin.generateLink(.recovery(email: email))

    try await expectAuthEvents([.initialSession, .passwordRecovery]) {
      try await authClient.verifyOTP(tokenHash: link.properties.hashedToken, type: .recovery)
    }

    #expect(authClient.currentUser?.email == email)
  }

  @Test
  func generateLinkInvite() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()

    let link = try await admin.generateLink(.invite(email: email))

    expectNoDifference(link.properties.verificationType, .invite)
  }

  @Test
  func inviteUser() async throws {
    let admin = Self.makeAdminClient()
    let email = mockEmail()

    let user = try await admin.inviteUser(email: email)

    expectNoDifference(user.email, email)
    #expect(user.invitedAt != nil)
    expectNoDifference(user.userMetadata, [:])
    let fetched = try await admin.user(id: user.id)
    expectNoDifference(fetched.userMetadata, [:])
  }

  @Test
  func deleteUserWithDefaultOptionsRemovesTheUser() async throws {
    let admin = Self.makeAdminClient()
    let user = try await admin.createUser(AdminCreateUser(email: mockEmail()))

    try await admin.deleteUser(id: user.id)

    let error = await #expect(throws: AuthError.self) {
      try await admin.user(id: user.id)
    }
    #expect(error?.code == .userNotFound)
  }

  @Test
  func softDeleteUserKeepsTheUser() async throws {
    let admin = Self.makeAdminClient()
    let user = try await admin.createUser(AdminCreateUser(email: mockEmail()))

    try await admin.deleteUser(id: user.id, softDelete: true)

    let deleted = try await admin.user(id: user.id)
    #expect(deleted.id == user.id)
    #expect(deleted.email != user.email)
  }

  @Test
  func verifyOTPForSecureEmailChange() async throws {
    let client = try Self.makeClient(serviceRole: true)
    let admin = Self.makeAdminClient()
    let email = mockEmail()
    let newEmail = mockEmail()
    let password = mockPassword()

    let signUp = try await client.signUp(email: email, password: password)
    guard case .confirmationRequired(let user) = signUp else {
      Issue.record("Expected .confirmationRequired, got \(signUp)")
      return
    }
    expectNoDifference(user.email, email)
    #expect(user.identities?.isEmpty == false)
    #expect(client.currentSession == nil)

    let currentEmailLink = try await admin.generateLink(
      .emailChangeCurrent(email: email, newEmail: newEmail)
    )
    let newEmailLink = try await admin.generateLink(
      .emailChangeNew(email: email, newEmail: newEmail)
    )

    let firstConfirmation = try await client.verifyOTP(
      tokenHash: currentEmailLink.properties.hashedToken,
      type: .emailChange
    )
    guard case .emailChangePending(let message) = firstConfirmation else {
      Issue.record("Expected .emailChangePending, got \(firstConfirmation)")
      return
    }
    #expect(!message.isEmpty)
    #expect(client.currentSession == nil)

    // GoTrue's admin/generate_link response has a bug for `email_change_new`: `hashedToken` is
    // computed from the current email, not the new one, so it never matches what's actually
    // stored. The raw `emailOTP` is correct, so use the email+token overload instead of tokenHash.
    let secondConfirmation = try await client.verifyOTP(
      email: newEmail,
      token: newEmailLink.properties.emailOTP,
      type: .emailChange
    )
    guard case .signedIn(let session) = secondConfirmation else {
      Issue.record("Expected .signedIn, got \(secondConfirmation)")
      return
    }
    expectNoDifference(session.user.email, newEmail)
  }

  @Test
  func adminSignOut() async throws {
    let email = mockEmail()
    let password = mockPassword()

    let session = try await signUpIfNeededOrSignIn(email: email, password: password).session
    let accessToken = try #require(session?.accessToken)

    let admin = Self.makeAdminClient()
    try await admin.signOut(jwt: accessToken)
  }

  @Test
  func wellKnownJWKSServesES256Key() async throws {
    let url = URL(string: "\(DotEnv.supabaseURL)/auth/v1/.well-known/jwks.json")!
    let (data, _) = try await URLSession.shared.data(from: url)
    let jwks = try JSONDecoder().decode(JWKS.self, from: data)

    let jwk = try #require(jwks.keys.first { $0.alg == "ES256" })
    expectNoDifference(jwk.kty, "EC")
    expectNoDifference(jwk.crv, "P-256")
    #expect(jwk.kid != nil)

    expectNoDifference(Base64URL.decode(try #require(jwk.x))?.count, 32)
    expectNoDifference(Base64URL.decode(try #require(jwk.y))?.count, 32)

    expectNoDifference(JWTVerifier.algorithm(for: jwk), .es256)
    #expect(jwk.p256PublicKey != nil)
  }

  @Test
  func claimsVerifiesES256LocallyAgainstJWKS() async throws {
    let email = mockEmail()
    let session = try #require(
      try await authClient.signUp(email: email, password: mockPassword()).session
    )

    let decoded = try #require(JWT.decode(session.accessToken))
    expectNoDifference(decoded.header["alg"] as? String, "ES256")
    #expect(decoded.header["kid"] is String)
    expectNoDifference(decoded.signature.count, 64)

    let result = try await authClient.claims()

    expectNoDifference(result.header.alg, "ES256")
    #expect(result.header.kid != nil)
    expectNoDifference(result.subject, session.user.id.uuidString.lowercased())
    expectNoDifference(result.email, email)
    expectNoDifference(result.role, "authenticated")
  }

  /// Runs alone against `supabase-eddsa`, whose Auth server signs with an Ed25519 key. See
  /// Tests/IntegrationTests/supabase-eddsa/supabase/config.toml.
  @Test
  func claimsVerifiesEdDSALocallyAgainstJWKS() async throws {
    let email = mockEmail()
    let session = try #require(
      try await authClient.signUp(email: email, password: mockPassword()).session
    )

    let decoded = try #require(JWT.decode(session.accessToken))
    expectNoDifference(decoded.header["alg"] as? String, "EdDSA")
    let kid = try #require(decoded.header["kid"] as? String)
    expectNoDifference(decoded.signature.count, 64)

    let url = URL(string: "\(DotEnv.supabaseURL)/auth/v1/.well-known/jwks.json")!
    let (data, _) = try await URLSession.shared.data(from: url)
    let jwk = try #require(try JSONDecoder().decode(JWKS.self, from: data).key(for: kid))
    expectNoDifference(jwk.kty, "OKP")
    expectNoDifference(jwk.crv, "Ed25519")
    expectNoDifference(JWTVerifier.algorithm(for: jwk), .eddsa)
    expectNoDifference(JWTVerifier.verify(decoded, with: jwk), true)

    let result = try await authClient.claims()

    expectNoDifference(result.header.alg, "EdDSA")
    expectNoDifference(result.subject, session.user.id.uuidString.lowercased())
    expectNoDifference(result.email, email)

    // Only local verification throws "Invalid JWT signature": the server fallback would answer
    // with its own error. So this proves the token never took the fallback route.
    let parts = session.accessToken.split(separator: ".")
    var payload = try #require(JWT.decodePayload(session.accessToken))
    payload["role"] = "service_role"
    let tamperedPayload = Base64URL.encode(
      try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    )
    let error = await #expect(throws: AuthError.self) {
      _ = try await authClient.claims(jwt: "\(parts[0]).\(tamperedPayload).\(parts[2])")
    }
    #expect(error?.kind == .jwtVerificationFailed)
    #expect(error?.message == "Invalid JWT signature")
  }

  /// Runs alone against `supabase-ecdsa` started with a P-384 key. See
  /// Tests/IntegrationTests/supabase-ecdsa/supabase/config.toml.
  @Test
  func claimsVerifiesES384LocallyAgainstJWKS() async throws {
    try await assertClaimsVerifiesECDSALocally(
      alg: "ES384", crv: "P-384", algorithm: .es384, signatureLength: 96)
  }

  /// Runs alone against `supabase-ecdsa` started with a P-521 key. See
  /// Tests/IntegrationTests/supabase-ecdsa/supabase/config.toml.
  @Test
  func claimsVerifiesES512LocallyAgainstJWKS() async throws {
    try await assertClaimsVerifiesECDSALocally(
      alg: "ES512", crv: "P-521", algorithm: .es512, signatureLength: 132)
  }

  private func assertClaimsVerifiesECDSALocally(
    alg: String,
    crv: String,
    algorithm: JWTVerifier.Algorithm,
    signatureLength: Int
  ) async throws {
    let email = mockEmail()
    let session = try #require(
      try await authClient.signUp(email: email, password: mockPassword()).session
    )

    let decoded = try #require(JWT.decode(session.accessToken))
    expectNoDifference(decoded.header["alg"] as? String, alg)
    let kid = try #require(decoded.header["kid"] as? String)
    expectNoDifference(decoded.signature.count, signatureLength)

    // Auth sends the key set with `max-age=600`, and the ES384 and ES512 runs share this project's
    // URL, so skip URLCache.shared: it would serve the previous run's key set.
    var request = URLRequest(
      url: URL(string: "\(DotEnv.supabaseURL)/auth/v1/.well-known/jwks.json")!)
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let (data, _) = try await URLSession.shared.data(for: request)
    let jwk = try #require(try JSONDecoder().decode(JWKS.self, from: data).key(for: kid))
    expectNoDifference(jwk.kty, "EC")
    expectNoDifference(jwk.crv, crv)
    expectNoDifference(JWTVerifier.algorithm(for: jwk), algorithm)
    expectNoDifference(JWTVerifier.verify(decoded, with: jwk), true)

    let result = try await authClient.claims()

    expectNoDifference(result.header.alg, alg)
    expectNoDifference(result.subject, session.user.id.uuidString.lowercased())
    expectNoDifference(result.email, email)

    // Only local verification throws "Invalid JWT signature": the server fallback would answer
    // with its own error. So this proves the token never took the fallback route.
    let parts = session.accessToken.split(separator: ".")
    var payload = try #require(JWT.decodePayload(session.accessToken))
    payload["role"] = "service_role"
    let tamperedPayload = Base64URL.encode(
      try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    )
    let error = await #expect(throws: AuthError.self) {
      _ = try await authClient.claims(jwt: "\(parts[0]).\(tamperedPayload).\(parts[2])")
    }
    #expect(error?.kind == .jwtVerificationFailed)
    #expect(error?.message == "Invalid JWT signature")
  }

  @Test
  func claimsRejectsTamperedPayload() async throws {
    let session = try #require(
      try await authClient.signUp(email: mockEmail(), password: mockPassword()).session
    )

    let parts = session.accessToken.split(separator: ".")
    var payload = try #require(
      JWT.decodePayload(session.accessToken)
    )
    payload["role"] = "service_role"
    let tamperedPayload = Base64URL.encode(
      try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    )
    let tamperedJWT = "\(parts[0]).\(tamperedPayload).\(parts[2])"

    let error = await #expect(throws: AuthError.self) {
      _ = try await authClient.claims(jwt: tamperedJWT)
    }
    #expect(error?.kind == .jwtVerificationFailed)
    #expect(error?.message == "Invalid JWT signature")
  }

  @Test
  func claimsRejectsTamperedSignature() async throws {
    let session = try #require(
      try await authClient.signUp(email: mockEmail(), password: mockPassword()).session
    )

    var parts = session.accessToken.split(separator: ".").map(String.init)
    let signature = parts[2]
    let flipped: Character = signature.first == "A" ? "B" : "A"
    parts[2] = String(flipped) + signature.dropFirst()
    let tamperedJWT = parts.joined(separator: ".")

    let error = await #expect(throws: AuthError.self) {
      _ = try await authClient.claims(jwt: tamperedJWT)
    }
    #expect(error?.kind == .jwtVerificationFailed)
    #expect(error?.message == "Invalid JWT signature")
  }

  @Test
  func userReturnsSignedInUser() async throws {
    let session = try #require(
      try await authClient.signUp(email: mockEmail(), password: mockPassword()).session
    )

    let user = try await authClient.user()

    expectNoDifference(user.id, session.user.id)
  }

  @Test
  func updateUserWithCurrentPassword() async throws {
    let email = mockEmail()
    try await authClient.signUp(email: email, password: "pass-1")

    try await authClient.updateUser(UpdateUser(password: "pass-2", currentPassword: "pass-1"))
    try await authClient.signOut()

    let session = try await authClient.signIn(email: email, password: "pass-2")
    expectNoDifference(session.user.email, email)
  }

  @discardableResult
  /// Signs one user in on two clients, so the user has two sessions on the server.
  private func signInOnTwoDevices() async throws -> (AuthClient, AuthClient) {
    let email = mockEmail()
    let password = mockPassword()
    try await signUpIfNeededOrSignIn(email: email, password: password)
    let otherDevice = try Self.makeClient()
    try await otherDevice.signIn(email: email, password: password)
    return (authClient, otherDevice)
  }

  private func signUpIfNeededOrSignIn(
    email: String,
    password: String
  ) async throws -> SignUpResult {
    do {
      let session = try await authClient.signIn(email: email, password: password)
      return .signedIn(session)
    } catch {
      return try await authClient.signUp(email: email, password: password)
    }
  }

  private func mockEmail(length: Int = Int.random(in: 5...10)) -> String {
    var username = ""
    for _ in 0..<length {
      let randomAscii = Int.random(in: 97...122)
      let randomCharacter = Character(UnicodeScalar(randomAscii)!)
      username.append(randomCharacter)
    }
    return "\(username)@supabase.com"
  }

  private func mockPhoneNumber() -> String {
    let countryCode = String(format: "%d", Int.random(in: 1...999))

    let areaCode = String(format: "%03d", Int.random(in: 100...999))

    let subscriberNumber = String(format: "%07d", Int.random(in: 1_000_000...9_999_999))

    let phoneNumber = "\(countryCode)\(areaCode)\(subscriberNumber)"

    return phoneNumber
  }

  private func mockPassword(length: Int = 12) -> String {
    let allowedCharacters =
      "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*()-_=+"
    var password = ""

    for _ in 0..<length {
      let randomIndex = Int.random(in: 0..<allowedCharacters.count)
      let character = allowedCharacters[
        allowedCharacters.index(
          allowedCharacters.startIndex,
          offsetBy: randomIndex
        )
      ]
      password.append(character)
    }

    return password
  }

  @discardableResult
  private func expectAuthEvents(
    _ events: [AuthEvent],
    block: () async throws -> Void
  ) async throws -> [AuthChange] {
    let stream = authClient.events()

    try await block()

    let received = try await withTimeout(.seconds(5)) {
      await stream.prefix(events.count).collect()
    }
    expectNoDifference(events, received.map(\.event))
    return received
  }
}

private let base58Alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz")

private func base58Encode(_ input: Data) -> String {
  let bytes = Array(input)
  var zerosCount = 0
  for byte in bytes {
    if byte == 0 { zerosCount += 1 } else { break }
  }
  var integerBytes = bytes
  var result = [UInt8]()
  var startIndex = zerosCount
  while startIndex < integerBytes.count {
    var remainder = 0
    for i in startIndex..<integerBytes.count {
      let value = remainder * 256 + Int(integerBytes[i])
      integerBytes[i] = UInt8(value / 58)
      remainder = value % 58
    }
    result.append(UInt8(remainder))
    while startIndex < integerBytes.count, integerBytes[startIndex] == 0 {
      startIndex += 1
    }
  }
  let prefix = String(repeating: "1", count: zerosCount)
  let encoded = String(result.reversed().map { base58Alphabet[Int($0)] })
  return prefix + encoded
}

private func signEthereumPersonalMessage(_ message: String, privateKeyHex: String) throws -> String
{
  let privateKey = try P256K.Recovery.PrivateKey(dataRepresentation: bytes(fromHex: privateKeyHex))

  let prefixed = "\u{19}Ethereum Signed Message:\n\(message.utf8.count)\(message)"
  let hash = keccak256(Array(prefixed.utf8))
  let signature = privateKey.signature(for: HashDigest(hash))
  let compact = signature.compactRepresentation

  let v = UInt8(compact.recoveryId) + 27
  return "0x" + hexString(compact.signature) + String(format: "%02x", v)
}

private func bytes(fromHex hex: String) -> [UInt8] {
  var bytes: [UInt8] = []
  var index = hex.startIndex
  while index < hex.endIndex {
    let next = hex.index(index, offsetBy: 2)
    bytes.append(UInt8(hex[index..<next], radix: 16)!)
    index = next
  }
  return bytes
}

private func hexString(_ bytes: some Sequence<UInt8>) -> String {
  bytes.map { String(format: "%02x", $0) }.joined()
}

/// Keccak-256 as Ethereum uses it. This is not the standard `SHA3_256`, which pads with `0x06`
/// instead of `0x01` and gives a different hash.
private func keccak256(_ input: [UInt8]) -> [UInt8] {
  let rate = 136
  var padded = input + [0x01]
  padded += [UInt8](repeating: 0, count: (rate - padded.count % rate) % rate)
  padded[padded.count - 1] |= 0x80

  var state = [UInt64](repeating: 0, count: 25)
  for blockStart in stride(from: 0, to: padded.count, by: rate) {
    for lane in 0..<(rate / 8) {
      for byte in 0..<8 {
        state[lane] ^= UInt64(padded[blockStart + lane * 8 + byte]) << (8 * byte)
      }
    }
    keccakF1600(&state)
  }
  return (0..<32).map { (index: Int) -> UInt8 in
    let shift = UInt64(8 * (index % 8))
    return UInt8(truncatingIfNeeded: state[index / 8] >> shift)
  }
}

private let keccakRoundConstants: [UInt64] = [
  0x0000_0000_0000_0001, 0x0000_0000_0000_8082, 0x8000_0000_0000_808A, 0x8000_0000_8000_8000,
  0x0000_0000_0000_808B, 0x0000_0000_8000_0001, 0x8000_0000_8000_8081, 0x8000_0000_0000_8009,
  0x0000_0000_0000_008A, 0x0000_0000_0000_0088, 0x0000_0000_8000_8009, 0x0000_0000_8000_000A,
  0x0000_0000_8000_808B, 0x8000_0000_0000_008B, 0x8000_0000_0000_8089, 0x8000_0000_0000_8003,
  0x8000_0000_0000_8002, 0x8000_0000_0000_0080, 0x0000_0000_0000_800A, 0x8000_0000_8000_000A,
  0x8000_0000_8000_8081, 0x8000_0000_0000_8080, 0x0000_0000_8000_0001, 0x8000_0000_8000_8008,
]
private let keccakRotations = [
  1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44,
]
private let keccakPiLanes = [
  10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1,
]

private func keccakF1600(_ state: inout [UInt64]) {
  func rotateLeft(_ value: UInt64, _ count: Int) -> UInt64 {
    (value << count) | (value >> (64 - count))
  }

  for roundConstant in keccakRoundConstants {
    // θ
    var columns = [UInt64](repeating: 0, count: 5)
    for x in 0..<5 {
      for y in stride(from: 0, to: 25, by: 5) {
        columns[x] ^= state[y + x]
      }
    }
    for x in 0..<5 {
      let d = columns[(x + 4) % 5] ^ rotateLeft(columns[(x + 1) % 5], 1)
      for y in stride(from: 0, to: 25, by: 5) {
        state[y + x] ^= d
      }
    }

    // ρ and π
    var carried = state[1]
    for (lane, rotation) in zip(keccakPiLanes, keccakRotations) {
      (state[lane], carried) = (rotateLeft(carried, rotation), state[lane])
    }

    // χ
    for y in stride(from: 0, to: 25, by: 5) {
      let row: [UInt64] = Array(state[y..<(y + 5)])
      for x in 0..<5 {
        state[y + x] = row[x] ^ (~row[(x + 1) % 5] & row[(x + 2) % 5])
      }
    }

    // ι
    state[0] ^= roundConstant
  }
}

/// Checks the hand-written Keccak-256 that signs the Ethereum message in
/// ``AuthClientIntegrationTests/signInWithWeb3Ethereum()``. It needs no local stack.
@Suite struct Keccak256Tests {
  @Test func matchesKnownVectors() {
    #expect(
      hexString(keccak256([]))
        == "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"
    )
    #expect(
      hexString(keccak256(Array("abc".utf8)))
        == "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45"
    )
  }

  @Test func derivesTheEthereumAddressOfTheTestKey() throws {
    let privateKey = try P256K.Signing.PrivateKey(
      dataRepresentation: bytes(
        fromHex: "4c0883a69102937d6231471b5dbb6204fe5129617082792ae468d01a3f362318")
    )
    let publicKey = privateKey.publicKey.uncompressedRepresentation.dropFirst()

    #expect(
      hexString(keccak256(Array(publicKey)).suffix(20))
        == "2c7536e3605d9c16a7a3d7b1898e529396a65c23"
    )
  }
}
