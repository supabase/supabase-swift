//
//  URLSessionWebSocketTransport.swift
//  Realtime
//
//  Created by Guilherme Souza on 06/10/26.
//

import ConcurrencyExtras
public import Foundation
public import HTTPTypes
import Helpers
import IssueReporting

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// The default ``WebSocketTransport``, built on `URLSessionWebSocketTask`.
///
/// Every connection gets its own `URLSession` copied from `configuration`, so process-wide
/// `URLSession` state never reaches the socket and the session can be invalidated on close.
/// `delegate` is consulted for TLS challenges only, which is how an app pins certificates:
///
/// ```swift
/// var configuration = RealtimeClient.Configuration(url: realtimeURL)
/// configuration.webSocketTransport = URLSessionWebSocketTransport(
///   configuration: pinnedSession.configuration,
///   delegate: pinnedSession.delegate
/// )
/// ```
///
/// On watchOS the system blocks `URLSessionWebSocketTask` for most apps, and the connection
/// waits forever (Apple's TN3135). The transport therefore refuses to connect there unless the
/// app opts in with `allowsWatchOSConnections`. See <doc:PlatformNotes>.
public struct URLSessionWebSocketTransport: WebSocketTransport, @unchecked Sendable {
  let configuration: URLSessionConfiguration
  let delegate: (any URLSessionDelegate)?
  let delegateQueue: OperationQueue?
  let allowsWatchOSConnections: Bool
  let isWatchOS: Bool
  let handshakeTimeout: TimeInterval

  /// Creates a transport.
  ///
  /// - Parameters:
  ///   - configuration: The configuration each connection's `URLSession` uses. The transport
  ///     keeps a copy, so later changes to `configuration` do not reach it.
  ///   - delegate: Answers TLS authentication challenges. Other delegate methods are not called.
  ///     It is called on a private serial queue, not on the `delegateQueue` of the session it
  ///     came from, so it must not depend on a particular queue or actor.
  ///   - allowsWatchOSConnections: Set to `true` only when the watchOS app runs in a context
  ///     where the system allows WebSockets, such as audio streaming. On watchOS, `connect` throws
  ///     a non-retryable ``RealtimeError/Kind-swift.struct/invalidRequest`` error when this is
  ///     `false`. It has no effect on other platforms. Defaults to `false`.
  public init(
    configuration: URLSessionConfiguration = .default,
    delegate: (any URLSessionDelegate)? = nil,
    allowsWatchOSConnections: Bool = false
  ) {
    self.init(
      configuration: configuration,
      delegate: delegate,
      allowsWatchOSConnections: allowsWatchOSConnections,
      isWatchOS: Self.runsOnWatchOS,
      handshakeTimeout: nil
    )
  }

  /// Creates a transport that calls `delegate` on `delegateQueue`, the queue of the session the
  /// delegate came from, so a delegate built for that queue (for example a main-actor one on
  /// `.main`) is not called from another thread.
  ///
  /// `configuration` usually belongs to an HTTP session, so its `httpAdditionalHeaders` are
  /// dropped: they can break the upgrade handshake on iOS with a -1005 error.
  package init(
    configuration: URLSessionConfiguration,
    delegate: any URLSessionDelegate,
    delegateQueue: OperationQueue
  ) {
    // `copy()` of a `URLSessionConfiguration` returns a `URLSessionConfiguration`.
    // swiftlint:disable:next force_cast
    let webSocketConfiguration = configuration.copy() as! URLSessionConfiguration
    webSocketConfiguration.httpAdditionalHeaders = nil
    self.init(
      configuration: webSocketConfiguration,
      delegate: delegate,
      delegateQueue: delegateQueue,
      isWatchOS: Self.runsOnWatchOS
    )
  }

  /// `isWatchOS` and `handshakeTimeout` are injected so tests can reach the watchOS paths on any
  /// platform. `handshakeTimeout` defaults to the configuration's `timeoutIntervalForRequest`.
  init(
    configuration: URLSessionConfiguration = .default,
    delegate: (any URLSessionDelegate)? = nil,
    delegateQueue: OperationQueue? = nil,
    allowsWatchOSConnections: Bool = false,
    isWatchOS: Bool,
    handshakeTimeout: TimeInterval? = nil
  ) {
    // A copy, because `URLSessionConfiguration` is a mutable class and this type is `Sendable`.
    // swiftlint:disable:next force_cast
    let configuration = configuration.copy() as! URLSessionConfiguration
    self.configuration = configuration
    self.delegate = delegate
    self.delegateQueue = delegateQueue
    self.allowsWatchOSConnections = allowsWatchOSConnections
    self.isWatchOS = isWatchOS
    self.handshakeTimeout = handshakeTimeout ?? configuration.timeoutIntervalForRequest
  }

  private static var runsOnWatchOS: Bool {
    #if os(watchOS)
      return true
    #else
      return false
    #endif
  }

  /// Opens a `URLSessionWebSocketTask` and waits for the upgrade to finish.
  ///
  /// On watchOS this throws at once, unless `allowsWatchOSConnections` is `true`.
  public func connect(to url: URL, headerFields: HTTPFields) async throws
    -> any WebSocketConnection
  {
    if isWatchOS && !allowsWatchOSConnections {
      throw RealtimeError.invalidRequest(
        """
        watchOS blocks WebSocket connections for most apps (Apple TN3135), so the connection \
        would wait forever. If the app streams audio or runs in another context TN3135 \
        allows, set allowsWatchOSConnections to true on URLSessionWebSocketTransport.
        """
      )
    }

    guard url.scheme == "ws" || url.scheme == "wss" else {
      throw RealtimeError.invalidRequest(
        "only ws: and wss: schemes are supported, got \(url.scheme ?? "no scheme").",
        underlyingError: URLError(.unsupportedURL)
      )
    }

    struct Handshake {
      var continuation: CheckedContinuation<URLSessionWebSocketConnection, any Error>?
      var connection: URLSessionWebSocketConnection?
    }
    let handshake = LockIsolated(Handshake())

    // Each callback computes what to do under the lock and runs it after releasing it: resuming
    // a continuation can take the runtime's task-status lock, and holding ours at the same time
    // inverts the order cancellation takes (supabase/supabase-swift#1154).
    let session = URLSession.sessionWithConfiguration(
      configuration,
      onComplete: { session, task, error in
        let afterUnlock: @Sendable () -> Void = handshake.withValue { state in
          if let connection = state.connection {
            return { connection.connectionClosed(code: nil, reason: nil, abnormal: true) }
          }
          session.finishTasksAndInvalidate()
          guard let continuation = state.continuation else { return {} }
          state.continuation = nil
          return { continuation.resume(throwing: Self.connectError(task: task, error: error)) }
        }
        afterUnlock()
      },
      onWebSocketTaskOpened: { session, task, _ in
        let (connection, continuation) = handshake.withValue { state in
          let connection = URLSessionWebSocketConnection(task: task, session: session)
          state.connection = connection
          defer { state.continuation = nil }
          return (connection, state.continuation)
        }
        continuation?.resume(returning: connection)
      },
      onWebSocketTaskClosed: { _, _, code, reason in
        let connection = handshake.withValue(\.connection)
        connection?.connectionClosed(
          code: code.map(WebSocketCloseCode.init(rawValue:)),
          reason: reason.map { String(decoding: $0, as: UTF8.self) },
          abnormal: false
        )
      },
      wrappedDelegate: delegate,
      wrappedDelegateQueue: delegateQueue
    )

    // Headers go on the request, not `httpAdditionalHeaders`: the latter can break the upgrade
    // handshake on iOS with a -1005 error.
    var request = URLRequest(url: url)
    for field in headerFields {
      request.setValue(field.value, forHTTPHeaderField: field.name.rawName)
    }
    let task = session.webSocketTask(with: request)
    // The receive limit. URLSession's 1 MiB default would drop the socket on a large row; the
    // server never sends a frame over its own 5,000,000-byte cap.
    task.maximumMessageSize = 5_000_000
    (session.delegate as? _Delegate)?.associatedTask.setValue(task)

    let awaitHandshake = {
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<URLSessionWebSocketConnection, any Error>) in
          handshake.withValue { $0.continuation = continuation }
          task.resume()
        }
      } onCancel: {
        task.cancel()
      }
    }

    do {
      // On watchOS the task can sit in the waiting state with no URLSession timeout, so the
      // transport enforces its own deadline there. A configuration that disables timeouts with
      // `.infinity` or 0 disables this one too.
      guard isWatchOS, handshakeTimeout.isFinite, handshakeTimeout > 0 else {
        return try await awaitHandshake()
      }
      return try await withTimeout(.seconds(handshakeTimeout), body: awaitHandshake)
    } catch {
      // `URLError.cancelled` alone is not a cancellation: a delegate that rejects a pinned
      // certificate cancels the challenge, and that failure must stay retryable.
      if Task.isCancelled { throw CancellationError() }
      if error is TimeoutError {
        // A handshake that finished as the deadline fired left an open socket nobody owns.
        handshake.withValue(\.connection)?.close(code: .normalClosure, reason: "Connect timed out")
        throw RealtimeError(
          kind: .transport,
          message: """
            the WebSocket handshake did not finish within \(handshakeTimeout) seconds. watchOS \
            blocks WebSocket connections outside a few contexts (Apple TN3135).
            """,
          underlyingError: URLError(.timedOut)
        )
      }
      throw error
    }
  }

  /// Maps a failed handshake to the error `connect` throws.
  static func connectError(task: URLSessionTask, error: (any Error)?) -> any Error {
    if let response = task.response as? HTTPURLResponse, response.statusCode != 101 {
      return RealtimeError.upgradeFailed(response: response, underlyingError: error)
    }
    return RealtimeError(
      kind: .transport,
      message: "connection ended unexpectedly \(error?.localizedDescription ?? "")",
      underlyingError: error
    )
  }

  /// Maps a transport error onto the close code and reason to report, per RFC 6455.
  ///
  /// Returns `nil` for `ENOTCONN`: the socket is already gone and the delegate will report the
  /// peer's own close code, so synthesizing one here would race it.
  static func closeFrame(for error: any Error) -> (code: Int, reason: String)? {
    let nsError = error as NSError

    // errno values differ per platform (ENOTCONN is 57 on Darwin, 107 on Linux), so the
    // platform constants are matched rather than the numbers. `POSIXErrorCode` would read
    // better but Android's Foundation does not vend it.
    switch (nsError.domain, nsError.code) {
    case (NSPOSIXErrorDomain, Int(ENOTCONN)):
      return nil
    case (NSPOSIXErrorDomain, Int(EPROTO)):
      return (1002, nsError.localizedDescription)
    case (NSURLErrorDomain, NSURLErrorTimedOut):
      return (1006, "Connection timed out")
    case (NSURLErrorDomain, NSURLErrorNetworkConnectionLost):
      return (1006, "Network connection lost")
    case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet):
      return (1006, "No internet connection")
    default:
      return (1006, nsError.localizedDescription)
    }
  }

  /// Returns `code` if RFC 6455 §7.4 allows an endpoint to send it, otherwise `nil`.
  ///
  /// Pure so it can be tested directly: the caller reports the rejection, and driving
  /// `reportIssue` from a `@Test` segfaults under `xcodebuild test` (SDK-435).
  static func validatedCloseCode(_ code: Int?) -> Int? {
    guard let code else { return nil }
    let sendable = [1000...1003, 1007...1011, 3000...4999]
    return sendable.contains { $0.contains(code) } ? code : nil
  }

  /// Returns `reason` truncated on whole characters to the 123-byte limit of RFC 6455 §5.5.
  static func validatedCloseReason(_ reason: String?) -> String? {
    guard let reason, reason.utf8.count > 123 else { return reason }

    var truncated = ""
    for character in reason {
      guard truncated.utf8.count + character.utf8.count <= 123 else { break }
      truncated.append(character)
    }
    return truncated
  }
}

/// One `URLSessionWebSocketTask`, read by a single receive loop and written by awaited sends.
final class URLSessionWebSocketConnection: WebSocketConnection {
  let events: AsyncStream<WebSocketEvent>
  private let continuation: AsyncStream<WebSocketEvent>.Continuation
  private let task: URLSessionWebSocketTask
  private let session: URLSession
  private let isClosed = LockIsolated(false)
  /// Owns the connection until the final `.closed` event: it holds `self` so a caller that
  /// drops its reference without closing still gets the socket drained and torn down.
  private let receiveTask = LockIsolated<Task<Void, Never>?>(nil)

  init(task: URLSessionWebSocketTask, session: URLSession) {
    self.task = task
    self.session = session
    (events, continuation) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    receiveTask.setValue(Task.named("supabase.realtime.receiver") { await receiveLoop() })
  }

  private func receiveLoop() async {
    while !isClosed.value {
      do {
        switch try await task.receive() {
        case .string(let text): continuation.yield(.frame(.text(text)))
        case .data(let data): continuation.yield(.frame(.binary(data)))
        @unknown default: closeConnection(with: RealtimeError.decoding("unsupported message type"))
        }
      } catch {
        closeConnection(with: error)
        return
      }
    }
  }

  func send(_ frame: WebSocketFrame) async throws {
    guard !isClosed.value else {
      throw RealtimeError(kind: .notConnected, message: "WebSocket is closed.")
    }
    let message: URLSessionWebSocketTask.Message =
      switch frame {
      case .text(let text): .string(text)
      case .binary(let data): .data(data)
      }
    do {
      // The completion-handler form hands the frame to URLSession before this method first
      // suspends, on the caller's executor. The async form hops to the global pool first, so
      // two overlapping sends could reach the task in either order.
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        task.send(message) { error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume()
          }
        }
      }
    } catch {
      closeConnection(with: error)
      throw RealtimeError(
        kind: .transport, message: "send failed: \(error.localizedDescription)",
        underlyingError: error)
    }
  }

  func close(code: WebSocketCloseCode, reason: String?) {
    guard !isClosed.value else { return }

    let validatedCode = URLSessionWebSocketTransport.validatedCloseCode(code.rawValue)
    if validatedCode == nil {
      reportIssue(
        "Invalid close code \(code.rawValue). Must be in 1000...1003, 1007...1011 or 3000...4999. Closing without a code."
      )
    }

    let validatedReason = URLSessionWebSocketTransport.validatedCloseReason(reason)
    if let reason, validatedReason != reason {
      reportIssue(
        "Close reason is \(reason.utf8.count) bytes, over the 123-byte limit. Truncating it."
      )
    }

    // Darwin imports `CloseCode` as a non-exhaustive `NS_ENUM`, so 4001 goes out as 4001.
    // swift-corelibs-foundation makes it a closed Swift enum, so 3000...4999 convert to `nil`
    // there and the frame goes out with no status rather than a wrong one.
    let closeCode = validatedCode.flatMap(URLSessionWebSocketTask.CloseCode.init(rawValue:))
    if let validatedCode, closeCode == nil {
      reportIssue(
        """
        Close code \(validatedCode) is not representable by \
        `URLSessionWebSocketTask.CloseCode` on this platform. Closing without a code.
        """
      )
    }
    if let closeCode {
      task.cancel(with: closeCode, reason: validatedReason.map { Data($0.utf8) })
    } else {
      task.cancel()
    }
  }

  private func closeConnection(with error: any Error) {
    guard let frame = URLSessionWebSocketTransport.closeFrame(for: error) else { return }
    task.cancel()
    connectionClosed(
      code: WebSocketCloseCode(rawValue: frame.code), reason: frame.reason, abnormal: false)
  }

  /// Emits the final `.closed` event once. `abnormal` is the task completing without a close
  /// frame, after a close from either side would already have reported its own code.
  func connectionClosed(code: WebSocketCloseCode?, reason: String?, abnormal: Bool) {
    let wasClosed = isClosed.withValue { closed in
      defer { closed = true }
      return closed
    }
    guard !wasClosed else { return }

    if abnormal {
      continuation.yield(.closed(code: .abnormalClosure, reason: "abnormal close"))
    } else {
      continuation.yield(.closed(code: code, reason: reason))
    }
    continuation.finish()
    session.finishTasksAndInvalidate()
    receiveTask.value?.cancel()
  }
}

extension RealtimeError {
  /// The error for an HTTP upgrade the server refused with `response`, keeping its headers, such
  /// as `Retry-After` and the request ID.
  static func upgradeFailed(response: HTTPURLResponse, underlyingError: (any Error)?)
    -> RealtimeError
  {
    var error = upgradeFailed(status: response.statusCode, underlyingError: underlyingError)
    if let head = response.httpResponse {
      error.response = HTTPErrorResponse(head, body: Data())
    }
    return error
  }
}
