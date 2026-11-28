//
//  SupabaseAuthState.swift
//  SupabaseAuthUI
//
//  SwiftUI integration for Supabase Auth.
//  Provides an ObservableObject wrapper around SupabaseClient.auth
//  with environment injection for SwiftUI views.
//

import Foundation
import SwiftUI

// MARK: - SupabaseAuthState

/// Observable object that wraps `SupabaseClient.auth` for SwiftUI integration.
///
/// Use this class in your SwiftUI views to listen to authentication state changes,
/// perform sign-in/sign-up/sign-out operations, and handle errors declaratively.
///
/// ```swift
/// @StateObject private var authState = SupabaseAuthState(client: client)
///
/// var body: some View {
///     SupabaseAuthGate {
///         DashboardView()
///     } unauthenticated: {
///         LoginView()
///     }
///     .supabaseAuth(authState)
/// }
/// ```
@MainActor
public final class SupabaseAuthState: ObservableObject, Sendable {
    /// Whether a user is currently signed in.
    @Published public private(set) var isAuthenticated: Bool = false

    /// The currently signed-in user, if any.
    @Published public private(set) var user: Auth.User?

    /// Whether an auth operation is in progress.
    @Published public private(set) var isLoading: Bool = false

    /// Any error that occurred during the last auth operation.
    @Published public private(set) var error: Error?

    private let client: SupabaseClient

    /// Create an auth state observer bound to a Supabase client.
    ///
    /// - Parameter client: The `SupabaseClient` instance to observe.
    public init(client: SupabaseClient) {
        self.client = client
        self.user = client.auth.currentUser
        self.isAuthenticated = client.auth.currentUser != nil
    }

    // MARK: - Authentication Methods

    /// Sign in with email and password.
    ///
    /// - Parameters:
    ///   - email: The user's email address.
    ///   - password: The user's password.
    public func signIn(email: String, password: String) async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            let response = try await client.auth.signIn(email: email, password: password)
            self.user = response.user
            self.isAuthenticated = true
        } catch {
            self.error = error
        }
    }

    /// Sign up with email and password.
    ///
    /// - Parameters:
    ///   - email: The user's email address.
    ///   - password: The user's password.
    public func signUp(email: String, password: String) async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            let response = try await client.auth.signUp(email: email, password: password)
            self.user = response.user
            self.isAuthenticated = true
        } catch {
            self.error = error
        }
    }

    /// Sign out the current user.
    public func signOut() async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            try await client.auth.signOut()
            self.user = nil
            self.isAuthenticated = false
        } catch {
            self.error = error
        }
    }

    /// Refresh the current user session.
    public func refreshSession() async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            let response = try await client.auth.refreshSession()
            self.user = response.user
            self.isAuthenticated = response.user != nil
        } catch {
            self.error = error
        }
    }

    /// Send a password reset email.
    ///
    /// - Parameter email: The user's email address.
    public func resetPassword(email: String) async {
        isLoading = true
        error = nil
        defer { isLoading = false }

        do {
            try await client.auth.resetPasswordForEmail(email)
        } catch {
            self.error = error
        }
    }

    /// Clear any stored error.
    public func clearError() {
        self.error = nil
    }
}

// MARK: - Environment Key

private struct SupabaseAuthStateKey: EnvironmentKey {
    static let defaultValue: SupabaseAuthState? = nil
}

public extension EnvironmentValues {
    /// The auth state object injected into the view environment.
    var supabaseAuth: SupabaseAuthState? {
        get { self[SupabaseAuthStateKey.self] }
        set { self[SupabaseAuthStateKey.self] = newValue }
    }
}

// MARK: - View Modifiers

public extension View {
    /// Injects a `SupabaseAuthState` into the view environment.
    ///
    /// - Parameter state: The auth state object to inject.
    /// - Returns: A view with the auth state available via `@Environment(\.supabaseAuth)`.
    func supabaseAuth(_ state: SupabaseAuthState) -> some View {
        environment(\.supabaseAuth, state)
    }

    /// Shows an alert when an auth error occurs.
    ///
    /// - Parameter state: The auth state object to monitor for errors.
    /// - Returns: A view that displays an alert when `state.error` is non-nil.
    func supabaseAuthErrorAlert(state: SupabaseAuthState) -> some View {
        alert(
            state.error?.localizedDescription ?? "Authentication Error",
            isPresented: .constant(state.error != nil),
            actions: {
                Button("OK") { state.clearError() }
            },
            message: {
                Text(state.error?.localizedDescription ?? "An authentication error occurred.")
            }
        )
    }
}

// MARK: - Convenience Views

/// A button that signs in the user with email and password.
///
/// Requires a `SupabaseAuthState` in the environment.
public struct SupabaseSignInButton: View {
    @Environment(\.supabaseAuth) private var authState
    @State private var email = ""
    @State private var password = ""

    public init() {}

    public var body: some View {
        Button {
            Task {
                await authState?.signIn(email: email, password: password)
            }
        } label: {
            Text("Sign In")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.blue)
                .foregroundColor(.white)
                .cornerRadius(10)
        }
        .disabled(authState?.isLoading == true)
    }
}

/// A button that signs out the current user.
///
/// Requires a `SupabaseAuthState` in the environment.
public struct SupabaseSignOutButton: View {
    @Environment(\.supabaseAuth) private var authState

    public init() {}

    public var body: some View {
        Button {
            Task { await authState?.signOut() }
        } label: {
            Text("Sign Out")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.red)
                .foregroundColor(.white)
                .cornerRadius(10)
        }
        .disabled(authState?.isLoading == true || authState?.isAuthenticated == false)
    }
}

/// A view that conditionally shows signed-in or signed-out content.
///
/// Requires a `SupabaseAuthState` in the environment.
///
/// ```swift
/// SupabaseAuthGate {
///     ProfileView()
/// } unauthenticated: {
///     LoginView()
/// }
/// ```
public struct SupabaseAuthGate<AuthenticatedContent: View, UnauthenticatedContent: View>: View {
    @Environment(\.supabaseAuth) private var authState
    private let authenticatedContent: AuthenticatedContent
    private let unauthenticatedContent: UnauthenticatedContent

    public init(
        @ViewBuilder authenticatedContent: () -> AuthenticatedContent,
        @ViewBuilder unauthenticatedContent: () -> UnauthenticatedContent
    ) {
        self.authenticatedContent = authenticatedContent()
        self.unauthenticatedContent = unauthenticatedContent()
    }

    public var body: some View {
        Group {
            if authState?.isAuthenticated == true {
                authenticatedContent
            } else {
                unauthenticatedContent
            }
        }
    }
}