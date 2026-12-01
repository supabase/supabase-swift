//
//  AuthAPI+Admin.swift
//  Auth
//
//  Created by Guilherme Souza on 26/10/26.
//

import Foundation
import HTTPTypes

extension HTTPField.Name {
  static let xTotalCount = Self("x-total-count")!
  static let link = Self("link")!
}

// MARK: - Users

extension AuthAPI {
  func adminUser(id: UUID) -> AuthRequest<User> {
    request(.get, "admin/users/\(id)", decode: decoding(User.self))
  }

  func adminUpdateUser(
    id: UUID,
    _ changes: AdminUpdateUser
  ) throws -> AuthRequest<User> {
    try request(
      .put, "admin/users/\(id)", body: encodeBody(changes), decode: decoding(User.self))
  }

  func adminCreateUser(_ user: AdminCreateUser) throws -> AuthRequest<User> {
    try request(
      .post, "admin/users", body: encodeBody(user), decode: decoding(User.self))
  }

  func adminInviteUser(
    email: String,
    userMetadata: JSONObject,
    redirectTo: URL?
  ) throws -> AuthRequest<User> {
    var body: JSONObject = ["email": .string(email)]
    body["data"] = userMetadata.nilIfEmpty.map(JSONValue.object)
    return try request(
      .post, "invite", query: redirectQuery(redirectTo),
      body: encodeBody(body),
      decode: decoding(User.self)
    )
  }

  func adminDeleteUser(id: UUID, softDelete: Bool?) throws -> AuthRequest<Void> {
    try request(
      .delete, "admin/users/\(id)",
      body: softDelete.map { try encodeBody(DeleteUserRequest(shouldSoftDelete: $0)) },
      decode: ignoringBody)
  }

  func adminListUsers(page: Int?, pageSize: Int?) -> AuthRequest<UserPage> {
    struct Response: Decodable {
      let users: [User]
      let aud: String
    }

    return request(
      .get, "admin/users", query: pageQuery(page: page, pageSize: pageSize),
      decode: { [decoder] httpResponse, data in
        let response = try data.decoded(as: Response.self, decoder: decoder)
        let pages = Self.pages(httpResponse)

        return UserPage(
          users: response.users,
          audience: response.aud,
          nextPage: pages.next,
          lastPage: pages.last ?? 0,
          total: pages.total
        )
      }
    )
  }

  func adminGenerateLink(_ link: GenerateLink) throws -> AuthRequest<GenerateLinkResponse> {
    try request(
      .post, "admin/generate_link", query: redirectQuery(link.redirectTo),
      body: encodeBody(link.body), decode: decoding(GenerateLinkResponse.self))
  }

  private func pageQuery(page: Int?, pageSize: Int?) -> [URLQueryItem] {
    [
      page.map { URLQueryItem(name: "page", value: $0.description) },
      pageSize.map { URLQueryItem(name: "per_page", value: $0.description) },
    ].compactMap { $0 }
  }

  /// The pagination GoTrue reports in the `X-Total-Count` and `Link` headers.
  private static func pages(_ response: HTTPResponse) -> (total: Int, last: Int?, next: Int?) {
    let links = parsePaginationLinks(response.headerFields[.link])
    return (
      total: response.headerFields[.xTotalCount].flatMap(Int.init) ?? 0,
      last: links["last"],
      next: links["next"]
    )
  }
}

// MARK: - Factors and passkeys

extension AuthAPI {
  func adminListFactors(userID: UUID) -> AuthRequest<[Factor]> {
    request(.get, "admin/users/\(userID)/factors", decode: decoding([Factor].self))
  }

  func adminUpdateFactor(
    id: UUID,
    userID: UUID,
    _ changes: AdminUpdateFactor
  ) throws -> AuthRequest<Factor> {
    try request(
      .put, "admin/users/\(userID)/factors/\(id)", body: encodeBody(changes),
      decode: decoding(Factor.self))
  }

  func adminDeleteFactor(id: UUID, userID: UUID) -> AuthRequest<Void> {
    request(.delete, "admin/users/\(userID)/factors/\(id)", decode: ignoringBody)
  }

  func adminListPasskeys(userID: UUID) -> AuthRequest<[PasskeyListItem]> {
    request(.get, "admin/users/\(userID)/passkeys", decode: decoding([PasskeyListItem].self))
  }

  func adminDeletePasskey(id: UUID, userID: UUID) -> AuthRequest<Void> {
    request(.delete, "admin/users/\(userID)/passkeys/\(id)", decode: ignoringBody)
  }
}

// MARK: - OAuth clients

extension AuthAPI {
  func adminListOAuthClients() -> AuthRequest<[OAuthClient]> {
    struct Response: Decodable {
      // The server leaves the key out when the list is empty.
      let clients: [OAuthClient]?
    }

    return request(
      .get, "admin/oauth/clients", decode: decoding(Response.self) { $0.clients ?? [] })
  }

  func adminCreateOAuthClient(
    _ client: CreateOAuthClient
  ) throws -> AuthRequest<OAuthClient> {
    try request(
      .post, "admin/oauth/clients", body: encodeBody(client),
      decode: decoding(OAuthClient.self))
  }

  func adminOAuthClient(id: UUID) -> AuthRequest<OAuthClient> {
    request(.get, "admin/oauth/clients/\(id)", decode: decoding(OAuthClient.self))
  }

  func adminUpdateOAuthClient(
    id: UUID,
    _ changes: UpdateOAuthClient
  ) throws -> AuthRequest<OAuthClient> {
    try request(
      .put, "admin/oauth/clients/\(id)", body: encodeBody(changes),
      decode: decoding(OAuthClient.self))
  }

  func adminDeleteOAuthClient(id: UUID) -> AuthRequest<Void> {
    request(.delete, "admin/oauth/clients/\(id)", decode: ignoringBody)
  }

  func adminRegenerateOAuthClientSecret(id: UUID) -> AuthRequest<OAuthClient> {
    request(
      .post, "admin/oauth/clients/\(id)/regenerate_secret", decode: decoding(OAuthClient.self))
  }
}

// MARK: - Custom providers

extension AuthAPI {
  func adminListCustomProviders(type: CustomProviderType?) -> AuthRequest<[CustomProvider]> {
    struct Response: Decodable {
      let providers: [CustomProvider]?
    }

    return request(
      .get, "admin/custom-providers",
      query: type.map { [URLQueryItem(name: "type", value: $0.rawValue)] } ?? [],
      decode: { [decoder] _, data in
        try data.decoded(as: Response.self, decoder: decoder).providers ?? []
      }
    )
  }

  func adminCreateCustomProvider(
    _ provider: CreateCustomProvider
  ) throws -> AuthRequest<CustomProvider> {
    try request(
      .post, "admin/custom-providers", body: encodeBody(provider),
      decode: decoding(CustomProvider.self))
  }

  func adminCustomProvider(identifier: String) throws -> AuthRequest<CustomProvider> {
    try request(
      .get,
      url: pathURL("admin/custom-providers", segment: identifier),
      decode: decoding(CustomProvider.self))
  }

  func adminUpdateCustomProvider(
    identifier: String,
    _ changes: UpdateCustomProvider
  ) throws -> AuthRequest<CustomProvider> {
    try request(
      .put,
      url: pathURL("admin/custom-providers", segment: identifier),
      body: encodeBody(changes),
      decode: decoding(CustomProvider.self))
  }

  func adminDeleteCustomProvider(identifier: String) throws -> AuthRequest<Void> {
    try request(
      .delete,
      url: pathURL("admin/custom-providers", segment: identifier),
      decode: ignoringBody)
  }
}

// MARK: - SSO providers

extension AuthAPI {
  func adminListSSOProviders(
    resourceID: String?,
    resourceIDPrefix: String?
  ) -> AuthRequest<[SSOProvider]> {
    struct Response: Decodable {
      // The server sends `null` when no provider matches.
      let items: [SSOProvider]?
    }

    return request(
      .get, "admin/sso/providers",
      query: [
        resourceID.map { URLQueryItem(name: "resource_id", value: $0) },
        resourceIDPrefix.map { URLQueryItem(name: "resource_id_prefix", value: $0) },
      ].compactMap { $0 },
      decode: decoding(Response.self) { $0.items ?? [] }
    )
  }

  func adminCreateSSOProvider(_ provider: CreateSSOProvider) throws -> AuthRequest<SSOProvider> {
    try request(
      .post, "admin/sso/providers", body: encodeBody(provider),
      decode: decoding(SSOProvider.self))
  }

  func adminSSOProvider(id: String) throws -> AuthRequest<SSOProvider> {
    try request(
      .get, url: pathURL("admin/sso/providers", segment: id),
      decode: decoding(SSOProvider.self))
  }

  func adminUpdateSSOProvider(
    id: String,
    _ changes: UpdateSSOProvider
  ) throws -> AuthRequest<SSOProvider> {
    try request(
      .put, url: pathURL("admin/sso/providers", segment: id),
      body: encodeBody(changes),
      decode: decoding(SSOProvider.self))
  }

  func adminDeleteSSOProvider(id: String) throws -> AuthRequest<Void> {
    try request(
      .delete, url: pathURL("admin/sso/providers", segment: id),
      decode: ignoringBody)
  }
}
