//
//  SpecSupport.swift
//
//
//  What the bodies of the spec tests share.
//

import Auth
import Foundation

/// The users of the `Given` steps, on the local stack.
enum SpecUser {
  /// "A user signed in on two devices": a new user with two sessions. Each client has a storage
  /// of its own, as a device does.
  static func signedInOnTwoDevices() async throws -> (first: AuthClient, second: AuthClient) {
    let email = "spec-\(UUID().uuidString.lowercased())@supabase.com"
    let password = "The.Pa55word!"
    let first = try AuthClientIntegrationTests.makeClient()
    let second = try AuthClientIntegrationTests.makeClient()
    _ = try await first.signUp(email: email, password: password)
    try await second.signIn(email: email, password: password)
    return (first, second)
  }
}
