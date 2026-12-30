//
//  HTTPErrorResponse.swift
//  Helpers
//
//  Created by Guilherme Souza on 14/09/26.
//

public import Foundation
public import HTTPTypes

/// The HTTP response that produced a ``SupabaseError``.
///
/// Every module error that came from a server round trip carries one of these in its
/// `response` property, so the status, headers, raw body and Supabase request id are
/// available without re-running the request.
///
/// ```swift
/// } catch let error as any SupabaseError {
///   if let response = error.response {
///     print(response.status.code, response.requestID ?? "no request id")
///   }
/// }
/// ```
public struct HTTPErrorResponse: Sendable, Hashable {
  /// The HTTP status, e.g. `404 Not Found`.
  public var status: HTTPResponse.Status

  /// Every response header. Read one by name, such as `headers[.contentType]`. The SDK re-exports
  /// `HTTPTypes`, so you do not import it.
  public var headers: HTTPFields

  /// The raw response body. Empty when the server sent none.
  public var body: Data

  /// The `sb-request-id` header Supabase attaches to every response through its API gateway.
  ///
  /// Quote this value when contacting Supabase support. `nil` on self-hosted stacks that do not
  /// set the header.
  public var requestID: String? {
    headers[.sbRequestID]
  }

  /// Creates a response summary, for tests and mocks.
  public init(status: HTTPResponse.Status, headers: HTTPFields, body: Data) {
    self.status = status
    self.headers = headers
    self.body = body
  }

  /// Summarizes a response head and the body that came with it.
  package init(_ response: HTTPResponse, body: Data) {
    self.init(status: response.status, headers: response.headerFields, body: body)
  }
}

extension HTTPField.Name {
  /// `sb-request-id`, the request id Supabase's API gateway assigns to every response.
  public static let sbRequestID = HTTPField.Name("sb-request-id")!
}
