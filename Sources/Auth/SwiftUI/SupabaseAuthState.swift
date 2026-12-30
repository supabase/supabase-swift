//
//  SupabaseAuthState.swift
//  SupabaseAuthUI
//
//  SwiftUI integration for Supabase Auth.
//
//  This file is guarded by #if canImport(SwiftUI) because SwiftUI is not available
//  on Linux, and the Auth target builds on Linux as well.
//

#if canImport(SwiftUI)

import Foundation
import SwiftUI

// MARK: - SupabaseAuthState

/// Observable object that wraps `AuthClient.auth` for SwiftUI integration.
///
/// Use this class in your SwiftUI views to listen to authentication state changes,
/// perform sign-in/sign-up/sign-out operations, and handle errors declaratively.
///
/// ```swift
/// @StateObject private var authState = SupabaseAuthState(auth: client.auth)
///
/// var body: some View {
///     SupabaseAuthGate {
///         DashboardView()
///     } unauthenticated: {
///         LoginView()
///     }
///     .environmentObject(authState)
/// }
/// ```
@MainActor
public final class SupabaseAuthState: ObservableObject {
    /// Whether a user is currently signed in.
    @Published public private(set) var isAuthenticated: Bool = false

    /// The currently signed-in user, if any.
    @Published public private(set) var user: Auth.User?

    /// Whether an auth operation is in progress.
    @Published public private(set) var isLoading: Bool = false

    /// Any error that occurred during the last auth operation.
    @Published public private(set) var error: Error?

    private let auth: AuthClient
    private var authTask: Task<Void, Never>?

    /// Create an auth state observer bound to an `AuthClient`.
    ///
    /// - Parameter auth: The `AuthClient` instance to observe.
    public init(auth: AuthClient) {
        self.auth = auth
        self.user = auth.currentUser
        self.isAuthenticated = auth.currentUser != nil
        self.authTask = Task { [weak self] in
            for await change in auth.events() {
                await MainActor.run {
                    self?.user = change.session?.user
                    self?.isAuthenticated = change.status.session != nil
                }
            }
        }
    }

    deinit {
        authTask?.cancel()
    }

    // MARK: - Authentication Methods

    /// Sign in with email and password.
    ///
    /// - Parameters:
    ///   - email: The user's email address.
    ///   - password: The user's password.
    /// - Throws: `CancellationError` if the task is cancelled; other errors are
    ///   published to the `error` property.
    public func signIn(email: String, password: String) async throws {
        isLoading = true
        error = nil
        defer {
            isLoading = false
        }

        do {
            let session = try await auth.signIn(email: email, password: password)
            self.user = session.user
            self.isAuthenticated = true
            self.error = nil
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            self.error = error
        }
    }

    /// Sign up with email and password.
    ///
    /// - Parameters:
    ///   - email: The user's email address.
    ///   - password: The user's password.
    /// - Throws: `CancellationError` if the task is cancelled; other errors are
    ///   published to the `error` property.
    public func signUp(email: String, password: String) async throws {
        isLoading = true
        error = nil
        defer {
            isLoading = false
        }

        do {
            let result = try await auth.signUp(email: email, password: password)
            switch result {
            case .signedIn(let session):
                self.user = session.user
                self.isAuthenticated = true
                self.error = nil
            case .confirmationRequired(let user):
                // When confirmation is required, no session is created by
                // AuthClient. Leave session-derived fields unchanged so the
                // wrapper stays consistent with the client's actual state.
                if auth.currentUser == nil {
                    self.user = user
                    self.isAuthenticated = false
                }
                self.error = nil
            }
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            self.error = error
        }
    }

    /// Sign out the current user.
    /// - Throws: `CancellationError` if the task is cancelled; other errors are
    ///   published to the `error` property.
    public func signOut() async throws {
        isLoading = true
        error = nil
        defer {
            isLoading = false
        }

        do {
            try await auth.signOut()
            self.user = nil
            self.isAuthenticated = false
            self.error = nil
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            self.error = error
        }
    }

    /// Refresh the current user session.
    /// - Throws: `CancellationError` if the task is cancelled; other errors are
    ///   published to the `error` property.
    public func refreshSession() async throws {
        isLoading = true
        error = nil
        defer {
            isLoading = false
        }

        do {
            let session = try await auth.refreshSession()
            self.user = session.user
            self.isAuthenticated = true
            self.error = nil
        } catch let cancellation as CancellationError {
            throw cancellation
        } catch {
            self.error = error
        }
    }

    /// Send a password reset email.
    ///
    /// - Parameter email: The user's email address.
    /// - Throws: `CancellationError` if the task is cancelled; other errors are
    ///   published to the `error` property.
    public func resetPassword(email: String) async throws {
        isLoading = true
        error = nil
        defer {
            isLoading = false
        }

        do {
            try await auth.resetPassword(email: email)
            self.error = nil
        } catch let cancellation as CancellationError {
            throw cancellation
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
    /// Injects a `SupabaseAuthState` into the view environment using
    /// `.environmentObject` so consumers can observe changes with
    /// `@EnvironmentObject`.
    ///
    /// - Parameter state: The auth state object to inject.
    /// - Returns: A view with the auth state available via `@EnvironmentObject`.
    func supabaseAuth(_ state: SupabaseAuthState) -> some View {
        environmentObject(state)
    }

    /// Shows an alert when an auth error occurs.
    ///
    /// - Parameter state: The auth state object to monitor for errors.
    /// - Returns: A view that displays an alert when `state.error` is non-nil.
    func supabaseAuthErrorAlert(state: SupabaseAuthState) -> some View {
        modifier(SupabaseAuthErrorAlertModifier(state: state))
    }
}

/// View modifier that observes `SupabaseAuthState` and presents an alert
/// when its `error` property changes.
private struct SupabaseAuthErrorAlertModifier: ViewModifier {
    @ObservedObject private var state: SupabaseAuthState

    init(state: SupabaseAuthState) {
        self.state = state
    }

    func body(content: Content) -> some View {
        content.alert(
            state.error?.localizedDescription ?? "Authentication Error",
            isPresented: Binding(
                get: { state.error != nil },
                set: { if !$0 { state.clearError() } }
            ),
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
/// Requires a `SupabaseAuthState` in the environment via `.supabaseAuth(_:)`.
public struct SupabaseSignInButton: View {
    @EnvironmentObject private var authState: SupabaseAuthState
    @Binding var email: String
    @Binding var password: String

    /// Create a sign-in button with credential bindings.
    ///
    /// - Parameters:
    ///   - email: Binding to the email text field.
    ///   - password: Binding to the password text field.
    public init(email: Binding<String>, password: Binding<String>) {
        self._email = email
        self._password = password
    }

    public var body: some View {
        Button {
            Task {
                do {
                    try await authState.signIn(email: email, password: password)
                } catch is CancellationError {
                    // Cancellation is not an auth error; do not alert.
                } catch {
                    // Error is already published by SupabaseAuthState; the
                    // supabaseAuthErrorAlert modifier will present it.
                }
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
        .disabled(authState.isLoading)
    }
}

/// A button that signs out the current user.
///
/// Requires a `SupabaseAuthState` in the environment via `.supabaseAuth(_:)`.
public struct SupabaseSignOutButton: View {
    @EnvironmentObject private var authState: SupabaseAuthState

    public init() {}

    public var body: some View {
        Button {
            Task {
                do {
                    try await authState.signOut()
                } catch is CancellationError {
                    // Cancellation is not an auth error; do not alert.
                } catch {
                    // Error is already published by SupabaseAuthState.
                }
            }
        } label: {
            Text("Sign Out")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding()
                .background(Color.red)
                .foregroundColor(.white)
                .cornerRadius(10)
        }
        .disabled(authState.isLoading || !authState.isAuthenticated)
    }
}

/// A view that conditionally shows signed-in or signed-out content.
///
/// Requires a `SupabaseAuthState` in the environment via `.supabaseAuth(_:)`.
///
/// ```swift
/// SupabaseAuthGate {
///     ProfileView()
/// } unauthenticated: {
///     LoginView()
/// }
/// ```
public struct SupabaseAuthGate<AuthenticatedContent: View, UnauthenticatedContent: View>: View {
    @EnvironmentObject private var authState: SupabaseAuthState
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
            if authState.isAuthenticated {
                authenticatedContent
            } else {
                unauthenticatedContent
            }
        }
    }
}

#endif // canImport(SwiftUI)