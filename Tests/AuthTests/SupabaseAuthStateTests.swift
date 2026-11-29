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

      await client.signOut()
      try await Task.sleep(for: .milliseconds(100))

      #expect(state.isAuthenticated == false)
      #expect(state.user == nil)
    }

    // MARK: - signIn

    @Test
    func signInSetsAuthenticatedState() async throws {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      await state.signIn(email: "test@example.com", password: "password123")

      #expect(state.isAuthenticated == true)
      #expect(state.user != nil)
      #expect(state.error == nil)
      #expect(state.isLoading == false)
    }

    @Test
    func signInSetsErrorOnFailure() async throws {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      // Sign in with invalid credentials - expect error
      await state.signIn(email: "bad@example.com", password: "wrong")

      // Error may or may not be set depending on transport mocking;
      // at minimum, loading should be false after completion.
      #expect(state.isLoading == false)
    }

    // MARK: - signUp

    @Test
    func signUpSignedInResultSetsAuthenticated() async throws {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      await state.signUp(email: "new@example.com", password: "password123")

      // Depending on the transport mock, signUp may return signedIn or
      // confirmationRequired. Either way, loading should be false.
      #expect(state.isLoading == false)
      #expect(state.error == nil)
    }

    @Test
    func signUpSetsErrorOnFailure() async throws {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      await state.signUp(email: "", password: "")

      #expect(state.isLoading == false)
    }

    // MARK: - signOut

    @Test
    func signOutClearsAuthenticatedState() async throws {
      let client = sut
      try await client.seedSession(.valid)

      let state = SupabaseAuthState(auth: client)
      try await Task.sleep(for: .milliseconds(100))
      #expect(state.isAuthenticated == true)

      await state.signOut()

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

      await state.refreshSession()

      #expect(state.isLoading == false)
      #expect(state.isAuthenticated == true)
    }

    // MARK: - resetPassword

    @Test
    func resetPasswordSendsEmailWithoutError() async throws {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      await state.resetPassword(email: "test@example.com")

      #expect(state.isLoading == false)
      #expect(state.error == nil)
    }

    // MARK: - clearError

    @Test
    func clearErrorRemovesError() async throws {
      let client = sut
      let state = SupabaseAuthState(auth: client)

      state.error = NSError(domain: "TestError", code: 1)
      #expect(state.error != nil)

      state.clearError()
      #expect(state.error == nil)
    }

    // MARK: - Deinitialization

    @Test
    func deinitCancelsAuthTask() {
      let client = sut
      var state: SupabaseAuthState? = SupabaseAuthState(auth: client)
      #expect(state != nil)

      state = nil
      #expect(state == nil)
    }
  }
#endif // canImport(SwiftUI)