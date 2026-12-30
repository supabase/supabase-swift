//
//  ClosureTransport.swift
//  SupabaseTesting
//
//  Created by Guilherme Souza on 09/09/26.
//

public import HTTPTypes
public import Helpers

/// A `ClientTransport` that answers every request with a closure.
///
/// The closure gets the body as a stream and can return a stream. Use it to test how your code
/// handles a slow or broken response. For a request with a small body, ``RecordingTransport`` is
/// simpler.
///
/// ```swift
/// let transport = ClosureTransport { request, body in
///   throw URLError(.notConnectedToInternet)
/// }
/// ```
public struct ClosureTransport: ClientTransport {
  let handler:
    @Sendable (HTTPTypes.HTTPRequest, HTTPBody?) async throws -> (
      HTTPTypes.HTTPResponse, HTTPBody?
    )

  /// Creates a transport that answers every request with `handler`.
  ///
  /// - Parameter handler: Gets the request and its body, and returns the response head and body.
  ///   When it throws a `URLError`, your code gets the module's error with kind `transport`. Any
  ///   other error reaches your code unchanged.
  public init(
    _ handler:
      @escaping @Sendable (HTTPTypes.HTTPRequest, HTTPBody?) async throws -> (
        HTTPTypes.HTTPResponse, HTTPBody?
      )
  ) {
    self.handler = handler
  }

  /// Answers `request` with the closure.
  ///
  /// - Throws: The error that the closure throws.
  public func send(_ request: HTTPTypes.HTTPRequest, body: HTTPBody?) async throws -> (
    HTTPTypes.HTTPResponse, HTTPBody?
  ) {
    try await handler(request, body)
  }
}
