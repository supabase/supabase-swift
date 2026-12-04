//
//  URLSessionTransport.swift
//  Helpers
//
//  Created by Guilherme Souza on 09/09/26.
//

import ConcurrencyExtras
public import Foundation
public import HTTPTypes
import HTTPTypesFoundation

#if canImport(FoundationNetworking)
  public import FoundationNetworking
#endif

/// The default ``ClientTransport``, backed by `URLSession`.
///
/// - Bodies created with ``HTTPBody/init(_:)`` upload from memory; bodies created with
///   ``HTTPBody/init(fileURL:)`` stream from disk through an upload task. Any other body streams
///   chunk by chunk on Apple platforms through `uploadTask(withStreamedRequest:)`, pulling the
///   next chunk only when `URLSession` has room for it; a ``HTTPBody/Length/known(_:)`` length
///   is sent as `Content-Length` and the body must yield exactly that many bytes or the request
///   fails with ``HTTPBodyLengthMismatchError``, an ``HTTPBody/Length/unknown`` one uses chunked
///   transfer. Because the body is pulled while the request is in flight, a gap between chunks
///   longer than the request timeout fails the request with `URLError.timedOut`. On Linux,
///   swift-corelibs-foundation never calls a per-task delegate to feed a stream from, so such
///   bodies are first spooled to a temporary file (checked against a known length the same way)
///   and uploaded from there.
/// - On Apple platforms a ``HTTPBody/IterationBehavior/single`` body cannot be sent twice. A 307
///   or 308 redirect, which would resend it, is not followed: the redirect response is returned
///   to the caller as-is. If `URLSession` asks for the body again for any other reason (an
///   authentication retry), the request fails with ``HTTPBodyAlreadyConsumedError``. On Linux the
///   spooled copy can be resent, so redirects are followed for every body kind.
/// - A redirect to another origin (scheme, host or port) is followed without the `apikey` and
///   `Authorization` headers, so the project's key and the user's token do not reach that host.
///   On Linux this needs a session without a delegate: the default `URLSession.shared` and a
///   session from ``init(configuration:)`` qualify, but a session you pass to
///   ``init(session:)`` with your own delegate keeps the platform's behavior, which forwards both.
///   Headers in the session configuration's `httpAdditionalHeaders` are added by `URLSession`
///   itself, after the redirect is decided, so keep credentials out of them.
/// - Response bodies stream on Apple platforms: the head is returned as soon as it arrives and
///   each chunk is one `didReceive(data:)` delivery from `URLSession`, so chunk boundaries follow
///   the network, not the payload. swift-corelibs-foundation never calls a per-task delegate, so
///   on Linux the response is buffered and delivered as one chunk.
/// - The SDK sets `URLRequest.timeoutInterval` on every request it sends
///   (``HTTPClientConfiguration/timeout``, or 60 seconds — 150 for Functions — when unset), so
///   it wins over the session's `timeoutIntervalForRequest`.
/// - Every request ignores the session's `URLCache`
///   (`URLRequest.CachePolicy.reloadIgnoringLocalCacheData`). Storage serves objects with the
///   `Cache-Control` they were uploaded with, and the default session would otherwise answer
///   `info`, `exists` or `download` from a cached copy after the object changed or was removed.
///   `URLSession` still writes cacheable responses to that cache, and `URLSession.shared` writes
///   them to `URLCache.shared`, on disk. To keep them out, pass a session whose configuration
///   has no `urlCache`.
/// - A buffered response body is `.multiple`, while a streamed one is `.single`, so
///   replay-sensitive middleware behaves differently per platform.
/// - An empty response body comes back as `nil` on Linux but as a non-nil body that yields no
///   chunks on Apple platforms, so middleware must not branch on `body == nil` to detect
///   emptiness — collect the body and check its byte count instead.
///
/// ```swift
/// let configuration = URLSessionConfiguration.default
/// configuration.httpAdditionalHeaders = ["X-App": "demo"]
/// let transport = URLSessionTransport(configuration: configuration)
/// ```
public struct URLSessionTransport: ClientTransport {
  package let session: URLSession

  #if canImport(FoundationNetworking)
    /// The session requests go through. swift-corelibs-foundation asks only the session's
    /// delegate about a redirect, so a session without one is rebuilt from its configuration with
    /// a delegate that applies ``RedirectPolicy``.
    private let requestSession: OwnedSession
  #endif

  /// Creates a transport over an existing session. Defaults to `URLSession.shared`.
  public init(session: URLSession = .shared) {
    self.session = session
    #if canImport(FoundationNetworking)
      requestSession = OwnedSession(redirectSafeCopyOf: session)
    #endif
  }

  /// Creates a transport with its own session built from `configuration`.
  public init(configuration: URLSessionConfiguration) {
    self.init(session: URLSession(configuration: configuration))
  }

  /// Sends `request` through the session; see the type documentation for how each body kind
  /// is uploaded.
  public func send(_ request: HTTPTypes.HTTPRequest, body: HTTPBody?) async throws -> (
    HTTPTypes.HTTPResponse, HTTPBody?
  ) {
    var urlRequest = try Self.makeURLRequest(request)
    if let timeout = RequestTimeout.current {
      urlRequest.timeoutInterval = timeout.timeInterval
    }
    // URLSession recomputes Content-Length from an in-memory or file body, but it cannot see the
    // length of a streamed one and falls back to chunked transfer without this header.
    if let body, case .known(let count) = body.length,
      urlRequest.value(forHTTPHeaderField: "Content-Length") == nil
    {
      urlRequest.setValue(String(count), forHTTPHeaderField: "Content-Length")
    }
    if case .data(let data)? = body?.storage {
      urlRequest.httpBody = data
    }

    #if canImport(FoundationNetworking)
      // swift-corelibs-foundation declares `URLSessionTask.delegate` (Swift 6.0, #4970) but never
      // calls it: on swift:6.2.4-noble and swift:6.3.3 a delegate set before `resume()` gets no
      // callback at all, not even `didCompleteWithError` (SDK-2009). A delegate passed to the
      // async `data(for:delegate:)` / `upload(for:fromFile:delegate:)` does hear
      // `didSendBodyData` and `didReceive(data:)`, which gives real upload progress. It cannot
      // stream a response: those methods still return the whole body, so a streamed copy would
      // only double the memory. Hence the buffered response and the spooled stream body below.
      var fileURL: URL?
      var spool: URL?
      defer { if let spool { try? FileManager.default.removeItem(at: spool) } }
      if let body, let data = try await Self.inMemoryBytes(of: body) {
        urlRequest.httpBody = data
      } else if case .file(let url)? = body?.storage {
        fileURL = url
      } else if let body, case .stream = body.storage {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        spool = url
        try await body.write(to: url)
        if case .known(let declared) = body.length {
          let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
          let actual = (attributes[.size] as? NSNumber)?.int64Value ?? 0
          guard actual == declared else {
            throw HTTPBodyLengthMismatchError(declared: declared, actual: actual)
          }
        }
        fileURL = url
      }
      let progress = body?.onUploadProgress.map(UploadProgressDelegate.init)
      let session = requestSession.session
      let (data, response) =
        if let fileURL {
          try await session.upload(for: urlRequest, fromFile: fileURL, delegate: progress)
        } else {
          try await session.data(for: urlRequest, delegate: progress)
        }
      return (try Self.makeHead(response), Self.makeBody(data))
    #else
      return try await streamResponse(
        from: makeTask(for: urlRequest, body: body), requestBody: body)
    #endif
  }

  /// The largest file or stream body that swift-corelibs-foundation sends from memory.
  ///
  /// swift-corelibs-foundation reads a file body in the background and pauses libcurl until each
  /// read lands. If the task is cancelled during a read, the read then unpauses a handle that
  /// libcurl has dropped, and a `try!` in `_EasyHandle._PauseState.setState(on:)` traps the
  /// process. An in-memory body never pauses, so cancelling it is safe. A stream body is not an
  /// option: libcurl sends it chunked, whatever `Content-Length` says.
  static let inMemoryUploadLimit: Int64 = 16 * 1024 * 1024

  /// The bytes to send from memory: a data body, or a file or stream body whose known length is
  /// at most ``inMemoryUploadLimit``. Returns `nil` for any other body.
  ///
  /// A file is read through the body, so a file that grew after the body was created never
  /// loads more than ``inMemoryUploadLimit`` plus one byte.
  ///
  /// - Throws: ``HTTPBodyLengthMismatchError`` when the body holds a different number of bytes
  ///   than its declared length, or the error from reading the body.
  @concurrent
  static func inMemoryBytes(of body: HTTPBody) async throws -> Data? {
    if case .data(let data) = body.storage { return data }
    guard case .known(let declared) = body.length, declared <= inMemoryUploadLimit else {
      return nil
    }
    let cap = inMemoryUploadLimit + 1
    let data: Data
    do {
      data = try await Data(collecting: body, upTo: Int(cap))
    } catch is HTTPBodyTooLargeError {
      throw HTTPBodyLengthMismatchError(declared: declared, actual: cap)
    }
    guard Int64(data.count) == declared else {
      throw HTTPBodyLengthMismatchError(declared: declared, actual: Int64(data.count))
    }
    return data
  }

  #if !canImport(FoundationNetworking)
    /// Creates the task that sends `body`, telling the scheduler how many bytes to expect when
    /// the length is known.
    func makeTask(for urlRequest: URLRequest, body: HTTPBody?) -> URLSessionTask {
      let task: URLSessionTask
      switch body?.storage {
      case .file(let fileURL)?:
        task = session.uploadTask(with: urlRequest, fromFile: fileURL)
      case .stream?:
        task = session.uploadTask(withStreamedRequest: urlRequest)
      case .data?, nil:
        task = session.dataTask(with: urlRequest)
      }
      if case .known(let count)? = body?.length {
        task.countOfBytesClientExpectsToSend = count
      }
      return task
    }

    private func streamResponse(from task: URLSessionTask, requestBody: HTTPBody?) async throws
      -> (HTTPTypes.HTTPResponse, HTTPBody?)
    {
      let (chunks, continuation) = AsyncThrowingStream<ArraySlice<UInt8>, any Error>.makeStream(
        bufferingPolicy: .unbounded
      )
      let delegate = StreamingTaskDelegate(body: continuation, requestBody: requestBody)
      task.delegate = delegate
      continuation.onTermination = { _ in task.cancel() }

      let response = try await withTaskCancellationHandler {
        try await delegate.head(starting: task)
      } onCancel: {
        task.cancel()
      }
      let head = try Self.makeHead(response)
      let length = Self.responseBodyLength(
        expectedContentLength: response.expectedContentLength, head: head)
      let body = HTTPBody(storage: .stream, length: length, iterationBehavior: .single) { chunks }
      return (head, body)
    }

    static func responseBodyLength(
      expectedContentLength: Int64, head: HTTPTypes.HTTPResponse
    ) -> HTTPBody.Length {
      guard expectedContentLength >= 0 else { return .unknown }
      // URLSession decodes a compressed body, but some OS versions report the encoded
      // `Content-Length` as the expected length.
      let encoding = head.headerFields[.contentEncoding]?.trimmingCharacters(in: .whitespaces)
      if let encoding, encoding.lowercased() != "identity" {
        return .unknown
      }
      return .known(expectedContentLength)
    }
  #endif

  private static func makeURLRequest(_ request: HTTPTypes.HTTPRequest) throws -> URLRequest {
    guard var urlRequest = URLRequest(httpRequest: request) else {
      throw URLError(.badURL)
    }
    urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
    return urlRequest
  }

  private static func makeHead(_ response: URLResponse) throws -> HTTPTypes.HTTPResponse {
    guard let head = (response as? HTTPURLResponse)?.httpResponse else {
      throw URLError(.badServerResponse)
    }
    return head
  }

  private static func makeBody(_ data: Data) -> HTTPBody? {
    data.isEmpty ? nil : HTTPBody(data)
  }
}

#if canImport(FoundationNetworking)
  /// The session a transport sends through on swift-corelibs-foundation, invalidated when the
  /// last copy of the transport goes away. A session holds its delegate until it is invalidated.
  final class OwnedSession: Sendable {
    let session: URLSession
    private let isOwned: Bool

    /// Wraps `session` as is when it has a delegate already: replacing that delegate would drop
    /// the caller's behavior, so such a session does not get ``RedirectPolicy``. A session without
    /// one is rebuilt from its configuration with ``RedirectPolicyDelegate``.
    init(redirectSafeCopyOf session: URLSession) {
      if session.delegate != nil {
        self.session = session
        isOwned = false
      } else if session === URLSession.shared {
        self.session = Self.shared
        isOwned = false
      } else {
        self.session = URLSession(
          configuration: session.configuration, delegate: RedirectPolicyDelegate(),
          delegateQueue: nil)
        isOwned = true
      }
    }

    deinit {
      if isOwned { session.finishTasksAndInvalidate() }
    }

    /// Stands in for `URLSession.shared`, which every transport created with the default
    /// argument shares.
    private static let shared = URLSession(
      configuration: URLSession.shared.configuration, delegate: RedirectPolicyDelegate(),
      delegateQueue: nil)
  }

  /// Applies ``RedirectPolicy`` to each redirect a session follows.
  final class RedirectPolicyDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      completionHandler(RedirectPolicy.request(following: request, from: response.url))
    }
  }

  /// Forwards `URLSession`'s sent-byte counts to ``HTTPBody/onUploadProgress``.
  final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (_ bytesSoFar: Int64) -> Void

    init(_ onProgress: @escaping @Sendable (_ bytesSoFar: Int64) -> Void) {
      self.onProgress = onProgress
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
      totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
      onProgress(totalBytesSent)
    }
  }
#else
  /// Per-task delegate that hands the response head to `head(starting:)`, forwards every
  /// `didReceive(data:)` delivery to the body stream as one chunk, and feeds a streamed request
  /// body to `URLSession` through ``HTTPBodyOutputStreamBridge`` whenever it asks for one.
  final class StreamingTaskDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private enum State {
      case idle
      case waitingForHead(CheckedContinuation<URLResponse, any Error>)
      case headDelivered
      case finished
    }

    private let body: AsyncThrowingStream<ArraySlice<UInt8>, any Error>.Continuation
    private let requestBody: HTTPBody?
    private let state = LockIsolated(State.idle)
    private let bridge = LockIsolated<HTTPBodyOutputStreamBridge?>(nil)
    private let requestBodyError = LockIsolated<(any Error)?>(nil)

    init(
      body: AsyncThrowingStream<ArraySlice<UInt8>, any Error>.Continuation,
      requestBody: HTTPBody? = nil
    ) {
      self.body = body
      self.requestBody = requestBody
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      needNewBodyStream completionHandler: @escaping @Sendable (InputStream?) -> Void
    ) {
      var input: InputStream?
      var output: OutputStream?
      if requestBody != nil {
        Stream.getBoundStreams(
          withBufferSize: 64 * 1024, inputStream: &input, outputStream: &output)
      }
      guard let requestBody, let input, let output else {
        completionHandler(nil)
        return
      }
      let next = HTTPBodyOutputStreamBridge(body: requestBody, output: output) {
        [requestBodyError] error in
        requestBodyError.withValue { $0 = $0 ?? error }
        task.cancel()
      }
      bridge.withValue { current in
        current?.cancel()
        current = next
      }
      completionHandler(input)
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
      // 307 and 308 keep the method and resend the body (the other 3xx codes turn into a bodiless
      // GET). A one-shot body cannot be sent again, so the redirect response is returned as-is
      // rather than failing the request halfway through — the same rule Go's net/http applies.
      let resendsBody = response.statusCode == 307 || response.statusCode == 308
      completionHandler(
        resendsBody && requestBody?.iterationBehavior == .single
          ? nil : RedirectPolicy.request(following: request, from: response.url))
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
      totalBytesSent: Int64, totalBytesExpectedToSend: Int64
    ) {
      requestBody?.onUploadProgress?(totalBytesSent)
    }

    func head(starting task: URLSessionTask) async throws -> URLResponse {
      try await withCheckedThrowingContinuation { continuation in
        state.setValue(.waitingForHead(continuation))
        task.resume()
      }
    }

    func urlSession(
      _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
      completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
      takePendingHead()?.resume(returning: response)
      completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
      body.yield(ArraySlice(data))
    }

    func urlSession(
      _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
    ) {
      bridge.withValue { current in
        current?.cancel()
        current = nil
      }
      let pending = takePendingHead(finished: true)
      if let error {
        let error = requestBodyError.value ?? error
        pending?.resume(throwing: error)
        body.finish(throwing: error)
      } else {
        pending?.resume(throwing: URLError(.badServerResponse))
        body.finish()
      }
    }

    private func takePendingHead(finished: Bool = false) -> CheckedContinuation<
      URLResponse, any Error
    >? {
      state.withValue { state in
        defer { state = finished ? .finished : .headDelivered }
        if case .waitingForHead(let continuation) = state { return continuation }
        return nil
      }
    }
  }
#endif
