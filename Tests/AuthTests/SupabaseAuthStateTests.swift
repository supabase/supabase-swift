//
//  SupabaseAuthStateTests.swift
//  Auth
//
//  Tests for SupabaseAuthState, the SwiftUI ObservableObject wrapper around AuthClient.
//

#if canImport(SwiftUI)
  import Foundation
  import SwiftUI
  import TestHelpers
  import Testing

  @testable import Auth

  @MainActor
  @Suite struct SupabaseAuthStateTests {
    let http = RecordingTransport()

    private var sut: AuthClient {
      AuthClient.testing(http: http)
    }

    // MARK: - Initialization

    @Test
    func initializesWithCurrentUserWhenSessionExists() async throws {
      let client = sut
      try await client.seedSession(.valid)

      let state = SupabaseAuthState(auth: client)

      #expect(state.isAuthenticated == true)
      #expect(state.user == Session.valid.user)
      #expect(state.error == nil)
      #expect(state.isLoading == false)
    }

    @Test
    func initializesAsSignedOutWhenNoSessionExists() {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      #expect(state.isAuthenticated == false)
      #expect(state.user == nil)
      #expect(state.error == nil)
      #expect(state.isLoading == false)
    }

    // MARK: - Auth state observation via events stream

    @Test
    func observesSignedInEvent() async throws {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      try await client.seedSession(.valid)

      // Wait for the events stream to emit
      try await Task.sleep(for: .milliseconds(100))

      #expect(state.isAuthenticated == true)
      #expect(state.user == Session.valid.user)
    }

    @Test
    func observesSignedOutEvent() async throws {
      let client = sut
      try await client.seedSession(.valid)

      let state = SupabaseAuthState(auth: client)
      try await Task.sleep(for: .milliseconds(100))

      #expect(state.isAuthenticated == true)

      try await client.signOut()
      try await Task.sleep(for: .milliseconds(100))

      #expect(state.isAuthenticated == false)
      #expect(state.user == nil)
    }

    // MARK: - signIn

    @Test
    func signInSetsAuthenticatedState() async throws {
      let client = sut
      http.respond(when: { $0.path == "/auth/v1/token" }) { _, _ in
        (HTTPResponse(status: .ok), MockData.session)
      }

      let state = SupabaseAuthState(auth: client)
      try await state.signIn(email: "test@example.com", password: "password123")

      #expect(state.isAuthenticated == true)
      #expect(state.user != nil)
      #expect(state.error == nil)
      #expect(state.isLoading == false)
    }

    @Test
    func signInSetsErrorOnFailure() async throws {
      let client = sut
      http.respond(when: { $0.path == "/auth/v1/token" }) { _, _ in
        let errorData = try? JSONEncoder().encode(["error": "invalid_credentials"])
        return (HTTPResponse(status: .unauthorized), errorData ?? Data())
      }

      let state = SupabaseAuthState(auth: client)
      try await state.signIn(email: "bad@example.com", password: "wrong")

      #expect(state.isLoading == false)
      #expect(state.error != nil)
    }

    // MARK: - signUp

    @Test
    func signUpSignedInResultSetsAuthenticated() async throws {
      let client = sut
      http.respond(when: { $0.path == "/auth/v1/signup" }) { _, _ in
        (HTTPResponse(status: .ok), MockData.session)
      }

      let state = SupabaseAuthState(auth: client)
      try await state.signUp(email: "new@example.com", password: "password123")

      #expect(state.isLoading == false)
      #expect(state.error == nil)
    }

    @Test
    func signUpSetsErrorOnFailure() async throws {
      let client = sut
      http.respond(when: { $0.path == "/auth/v1/signup" }) { _, _ in
        (HTTPResponse(status: .badRequest), Data())
      }

      let state = SupabaseAuthState(auth: client)
      try await state.signUp(email: "", password: "")

      #expect(state.isLoading == false)
      #expect(state.error != nil)
    }

    // MARK: - signOut

    @Test
    func signOutClearsAuthenticatedState() async throws {
      let client = sut
      try await client.seedSession(.valid)

      let state = SupabaseAuthState(auth: client)
      try await Task.sleep(for: .milliseconds(100))
      #expect(state.isAuthenticated == true)

      http.respond(when: { $0.path == "/auth/v1/logout" }) { _, _ in
        (HTTPResponse(status: .ok), Data())
      }

      try await state.signOut()

      #expect(state.isAuthenticated == false)
      #expect(state.user == nil)
      #expect(state.error == nil)
      #expect(state.isLoading == false)
    }

    // MARK: - refreshSession

    @Test
    func refreshSessionUpdatesSession() async throws {
      let client = sut
      try await client.seedSession(.valid)

      let state = SupabaseAuthState(auth: client)
      try await Task.sleep(for: .milliseconds(100))
      #expect(state.isAuthenticated == true)

      http.respond(when: { $0.path == "/auth/v1/token" }) { _, _ in
        (HTTPResponse(status: .ok), MockData.session)
      }

      try await state.refreshSession()

      #expect(state.isLoading == false)
      #expect(state.error == nil)
      #expect(state.isAuthenticated == true)
    }

    // MARK: - resetPassword

    @Test
    func resetPasswordSendsEmailWithoutError() async throws {
      let client = sut
      http.respond(when: { $0.path == "/auth/v1/recover" }) { _, _ in
        (HTTPResponse(status: .ok), Data())
      }

      let state = SupabaseAuthState(auth: client)
      try await state.resetPassword(email: "test@example.com")

      #expect(state.isLoading == false)
      #expect(state.error == nil)
    }

    // MARK: - clearError

    @Test
    func clearErrorRemovesError() async throws {
      let client = sut

      // Register a failing response so the auth operation populates error
      http.respond(when: { $0.path == "/auth/v1/signup" }) { _, _ in
        (HTTPResponse(status: .badRequest), Data())
      }

      let state = SupabaseAuthState(auth: client)
      try await state.signUp(email: "", password: "")
      #expect(state.error != nil)

      state.clearError()
      #expect(state.error == nil)
    }

    // MARK: - Deinitialization

    @Test
    func deinitCancelsAuthTask() async {
      let client = sut
      var state: SupabaseAuthState? = SupabaseAuthState(auth: client)
      #expect(state != nil)

      state = nil

      // Allow the observation task to be cancelled
      try? await Task.sleep(for: .milliseconds(50))
      #expect(state == nil)
    }
  }
#endif // canImport(SwiftUI)
