//
//  AuthPathSegmentTests.swift
//  AuthTests
//
//  Created by Guilherme Souza on 01/12/26.
//

import Foundation
import HTTPTypes
import Helpers
import TestHelpers
import Testing

@testable import Auth

/// A caller's string goes into the path as exactly one segment, so `/` and `..` cannot reach a
/// different route.
@Suite
struct AuthPathSegmentTests {
  private let transport = RecordingTransport { _, _ in
    (HTTPResponse(status: .notFound), Data(#"{"code":404,"msg":"not found"}"#.utf8))
  }

  private var sentPath: String? { transport.requests.last?.head.path }

  @Test
  func customProviderIdentifierIsOneSegment() async {
    let admin = AuthAdminClient.testing(http: transport)

    _ = try? await admin.customProviders.provider(identifier: "../../users")
    #expect(sentPath == "/auth/v1/admin/custom-providers/..%2F..%2Fusers")

    _ = try? await admin.customProviders.delete(identifier: "custom:a/b")
    #expect(sentPath == "/auth/v1/admin/custom-providers/custom:a%2Fb")
  }

  @Test
  func ssoProviderIDIsOneSegment() async {
    let admin = AuthAdminClient.testing(http: transport)

    _ = try? await admin.sso.provider(id: "a/b?c")
    #expect(sentPath == "/auth/v1/admin/sso/providers/a%2Fb%3Fc")
  }

  @Test
  func oauthAuthorizationIDIsOneSegment() async throws {
    let sut = AuthClient.testing(http: transport)
    try await sut.seedSession(.valid)

    _ = try? await sut.oauthServer.authorizationDetails(id: "../../admin/users")
    #expect(sentPath == "/auth/v1/oauth/authorizations/..%2F..%2Fadmin%2Fusers")

    _ = try? await sut.oauthServer.approveAuthorization(id: "a/b")
    #expect(sentPath == "/auth/v1/oauth/authorizations/a%2Fb/consent")
  }

  /// The gateway resolves `.` and `..`, even encoded, so they are refused before any request.
  @Test(arguments: [".", ".."])
  func dotIdentifierThrowsBeforeAnyRequest(identifier: String) async throws {
    let admin = AuthAdminClient.testing(http: transport)
    let sut = AuthClient.testing(http: transport)
    try await sut.seedSession(.valid)

    await #expect(throws: AuthError.self) {
      try await admin.customProviders.delete(identifier: identifier)
    }
    await #expect(throws: AuthError.self) { try await admin.sso.provider(id: identifier) }
    await #expect(throws: AuthError.self) {
      try await sut.oauthServer.approveAuthorization(id: identifier)
    }
    #expect(transport.requests.isEmpty)
  }
}
