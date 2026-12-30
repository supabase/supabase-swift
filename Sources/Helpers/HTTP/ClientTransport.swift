//
//  ClientTransport.swift
//  Helpers
//
//  Created by Guilherme Souza on 09/09/26.
//

package import Foundation
public import HTTPTypes

/// Performs one HTTP exchange. The single seam between the SDK and the network.
///
/// Implement this to route every request made by any Supabase sub-client through your own
/// networking stack, or to simulate the network in tests:
///
/// ```swift
/// struct EmptyListTransport: ClientTransport {
///   func send(_ request: HTTPRequest, body: HTTPBody?) async throws -> (HTTPResponse, HTTPBody?) {
///     (HTTPResponse(status: .ok), HTTPBody(Data("[]".utf8)))
///   }
/// }
/// let client = try SupabaseClient(
///   supabaseURL: url, supabaseKey: key,
///   configuration: .init(global: .init(http: .init(transport: EmptyListTransport())))
/// )
/// ```
///
/// The default implementation is ``URLSessionTransport``. The `SupabaseTesting` library has
/// implementations for tests.
///
/// ## Isolation
///
/// The SDK enables `NonisolatedNonsendingByDefault`, so it calls ``send(_:body:)`` on the actor
/// that started the request: the main actor when your UI code calls the SDK, or an internal SDK
/// actor for a request the SDK starts itself, such as a token refresh. When your `send` is
/// `nonisolated(nonsending)`, the default in a module that enables the same feature, it runs on
/// that actor until it first suspends. Do not block in it: await asynchronous I/O, and move
/// CPU-heavy work to a `@concurrent` function.
public protocol ClientTransport: Sendable {
  /// Sends a request and returns the response head as soon as it arrives. The body streams.
  ///
  /// - Parameters:
  ///   - request: The head: method, URL (scheme, authority and path pseudo-headers) and
  ///     header fields.
  ///   - body: The request body, or `nil` for a bodiless request. Check
  ///     ``HTTPBody/length`` to pick `Content-Length` versus chunked framing.
  /// - Returns: The response head and body. Return `nil` for an empty body.
  /// - Throws: The transport's error when no response head arrives, or `CancellationError` when
  ///   the task is cancelled.
  func send(_ request: HTTPTypes.HTTPRequest, body: HTTPBody?) async throws -> (
    HTTPTypes.HTTPResponse, HTTPBody?
  )
}

/// Observes or rewrites requests and responses on their way to and from a ``ClientTransport``.
///
/// Middlewares run in array order for requests and in reverse order for responses. Call
/// `next` exactly once to continue the chain, or return without calling it to short-circuit.
///
/// ```swift
/// struct UserAgentMiddleware: ClientMiddleware {
///   func intercept(
///     _ request: HTTPRequest, body: HTTPBody?,
///     next: nonisolated(nonsending) @Sendable (HTTPRequest, HTTPBody?) async throws
///       -> (HTTPResponse, HTTPBody?)
///   ) async throws -> (HTTPResponse, HTTPBody?) {
///     var request = request
///     request.headerFields[.userAgent] = "my-app/1.0"
///     return try await next(request, body)
///   }
/// }
/// ```
///
/// A middleware that retries must check ``HTTPBody/iterationBehavior`` and skip the retry
/// when it is ``HTTPBody/IterationBehavior/single``.
///
/// Like a ``ClientTransport``, a middleware can run on the actor that started the request until
/// it first suspends, so it must not block.
public protocol ClientMiddleware: Sendable {
  /// Handles one exchange.
  ///
  /// - Parameters:
  ///   - request: The outgoing request head.
  ///   - body: The outgoing body, if any.
  ///   - next: The rest of the chain, ending in the transport.
  ///     It runs on the caller's executor whether or not your module enables
  ///     `NonisolatedNonsendingByDefault`, so spell the type as written here.
  /// - Returns: The response head and body, from `next` or from the middleware itself.
  /// - Throws: Whatever `next` throws, or the middleware's own error to fail the request.
  func intercept(
    _ request: HTTPTypes.HTTPRequest,
    body: HTTPBody?,
    next:
      nonisolated(nonsending) @Sendable (HTTPTypes.HTTPRequest, HTTPBody?) async throws -> (
        HTTPTypes.HTTPResponse, HTTPBody?
      )
  ) async throws -> (HTTPTypes.HTTPResponse, HTTPBody?)
}

/// Carries the internal per-request timeout from `HTTPClient` to ``URLSessionTransport``.
///
/// `HTTPTypes.HTTPRequest` has no timeout field, and this SDK promises per-client
/// (``HTTPClientConfiguration/timeout``) and per-request (`FunctionInvokeOptions.timeout`)
/// timeouts. A task local flows through every middleware without appearing in the public protocol.
/// Custom transports own their own timeouts and can ignore it.
package enum RequestTimeout {
  @TaskLocal package static var current: Duration?
}
