//
//  RecordingTransport.swift
//  SupabaseTesting
//
//  Created by Guilherme Souza on 10/09/26.
//

import ConcurrencyExtras
public import Foundation
public import HTTPTypes
public import Helpers
import IssueReporting

/// A `ClientTransport` that records every request and answers from the stubs you register.
///
/// Give it to a client, run the code under test, then read ``requests``:
///
/// ```swift
/// let transport = RecordingTransport()
/// transport.respond(when: { $0.method == .get }) { request, body in
///   (HTTPResponse(status: .ok), Data(#"[{"id": 1}]"#.utf8))
/// }
/// ```
///
/// A copy shares its stubs and its recorded requests with the original, so a test can keep one
/// after it gives the transport to a client.
public struct RecordingTransport: ClientTransport {
  /// Answers a request, given its head and its buffered body. Return empty data for a response
  /// without a body.
  public typealias Handler =
    @Sendable (HTTPTypes.HTTPRequest, Data?) async throws -> (HTTPTypes.HTTPResponse, Data)

  /// A request that the transport received.
  public struct Request: Sendable, Hashable {
    /// The method, the URL, and the header fields.
    public let head: HTTPTypes.HTTPRequest

    /// The complete body, or `nil` for a request without one.
    public let body: Data?
  }

  /// The transport received a request that no stub matches.
  public struct MissingStubError: Error {}

  private struct Stub {
    let matches: @Sendable (HTTPTypes.HTTPRequest) -> Bool
    let handler: Handler
  }

  private struct State {
    var requests: [Request] = []
    var stubs: [Stub] = []
  }

  private let state = LockIsolated(State())

  /// Creates a transport that answers every request with `handler`.
  ///
  /// - Parameter handler: The answer to every request. When it is `nil`, register the answers with
  ///   ``respond(when:_:)``.
  public init(_ handler: Handler? = nil) {
    if let handler { respond(handler) }
  }

  /// The requests received so far, in order. A retry is one more request.
  public var requests: [Request] {
    state.value.requests
  }

  /// Answers the requests that pass `matches` with `handler`.
  ///
  /// When two stubs match a request, the one registered first answers it.
  ///
  /// - Parameters:
  ///   - matches: Gets the head of a request. By default, every request passes.
  ///   - handler: The answer. When it throws a `URLError`, your code gets the module's error with
  ///     kind `transport`. Any other error reaches your code unchanged.
  public func respond(
    when matches: @escaping @Sendable (HTTPTypes.HTTPRequest) -> Bool = { _ in true },
    _ handler: @escaping Handler
  ) {
    state.withValue { $0.stubs.append(Stub(matches: matches, handler: handler)) }
  }

  /// Records `request` and answers it from the first stub that matches.
  ///
  /// On Apple platforms, a request that no stub matches also fails the current test, even when
  /// your code catches the error.
  ///
  /// - Throws: ``MissingStubError`` when no stub matches, or the error that the stub throws.
  public func send(_ request: HTTPTypes.HTTPRequest, body: HTTPBody?) async throws -> (
    HTTPTypes.HTTPResponse, HTTPBody?
  ) {
    let data: Data? =
      if let body { try await Data(collecting: body, upTo: .max) } else { nil }

    let stub = state.withValue {
      $0.requests.append(Request(head: request, body: data))
      return $0.stubs.first { $0.matches(request) }
    }
    guard let stub else {
      reportIssue("No stub matches request: \(request)")
      throw MissingStubError()
    }

    let (head, responseData) = try await stub.handler(request, data)
    return (head, responseData.isEmpty ? nil : HTTPBody(responseData))
  }
}
