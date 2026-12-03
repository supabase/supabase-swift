//
//  HTTPBody.swift
//  Helpers
//
//  Created by Guilherme Souza on 09/09/26.
//

import ConcurrencyExtras
public import Foundation

#if canImport(Android)
  import Android
#endif

/// A streaming HTTP body: an async sequence of byte chunks with a length hint and an
/// iteration-behavior flag.
///
/// One type carries both request and response bodies through ``ClientTransport`` and
/// ``ClientMiddleware``. Buffered callers collect it with ``Foundation/Data/init(collecting:upTo:)``;
/// streaming callers iterate it directly.
///
/// ```swift
/// let body = HTTPBody(Data("{}".utf8))            // .known(2), .multiple
/// let file = try HTTPBody(fileURL: url)          // .known(size), .multiple
/// let data = try await Data(collecting: body, upTo: 1 << 20)
/// ```
///
/// A body whose ``iterationBehavior`` is ``IterationBehavior/single`` can be iterated once; a
/// second iteration throws ``HTTPBodyAlreadyConsumedError``. Retrying middleware must check
/// the flag before replaying a request.
public final class HTTPBody: AsyncSequence, @unchecked Sendable {
  /// One chunk of the body's bytes.
  public typealias Element = ArraySlice<UInt8>

  /// How many bytes the body holds, when known up front.
  public enum Length: Sendable, Hashable {
    /// The exact byte count. Transports send it as `Content-Length`.
    case known(Int64)
    /// Unknown. Transports fall back to chunked framing.
    case unknown
  }

  /// Whether the body can be iterated more than once.
  public enum IterationBehavior: Sendable, Hashable {
    /// One pass only. Retries must not replay it.
    case single
    /// Any number of passes, each yielding the same bytes.
    case multiple
  }

  /// How the bytes are backed. Lets ``URLSessionTransport`` pick the right task type.
  package enum Storage: Sendable {
    case data(Data)
    case file(URL)
    case stream
  }

  /// The length hint.
  public let length: Length
  /// Whether the body can be iterated more than once.
  public let iterationBehavior: IterationBehavior
  package let storage: Storage
  /// Set by ``reportingProgress(_:)`` on `.file` and `.data` bodies, which the transport uploads
  /// without iterating; it reports through this hook instead. `nil` on `.stream` bodies, which
  /// report as their chunks are pulled.
  package let onUploadProgress: (@Sendable (_ bytesSoFar: Int64) -> Void)?

  private let makeChunks: @Sendable () -> AsyncThrowingStream<ArraySlice<UInt8>, any Error>
  private let consumed = LockIsolated(false)

  /// Creates a body from in-memory bytes. ``length`` is ``Length/known(_:)`` and the body is
  /// ``IterationBehavior/multiple``.
  public convenience init(_ data: Data) {
    self.init(
      storage: .data(data), length: .known(Int64(data.count)), iterationBehavior: .multiple
    ) {
      AsyncThrowingStream { continuation in
        if !data.isEmpty { continuation.yield(ArraySlice(data)) }
        continuation.finish()
      }
    }
  }

  /// Creates a body that streams a file from disk. The file is re-opened on every iteration,
  /// so the body is ``IterationBehavior/multiple`` and safe to retry.
  ///
  /// - Throws: The `FileManager` error when the file's size cannot be read.
  public convenience init(fileURL: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
    let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
    self.init(storage: .file(fileURL), length: .known(size), iterationBehavior: .multiple) {
      let handle = Box<FileHandle?>(nil)
      return AsyncThrowingStream {
        let open = try handle.value ?? FileHandle(forReadingFrom: fileURL)
        handle.value = open
        guard let chunk = try open.read(upToCount: 64 * 1024), !chunk.isEmpty else {
          try open.close()
          return nil
        }
        return ArraySlice(chunk)
      }
    }
  }

  /// Creates a body from any async sequence of byte chunks.
  ///
  /// - Parameters:
  ///   - chunks: The chunk source. Iterated once per pass, and pulled one element at a time
  ///     as the consumer asks, so nothing is read ahead.
  ///   - length: The byte count, if known.
  ///   - iterationBehavior: Pass ``IterationBehavior/multiple`` only if iterating `chunks`
  ///     again yields the same bytes.
  public convenience init<S: AsyncSequence & Sendable>(
    _ chunks: S,
    length: Length,
    iterationBehavior: IterationBehavior
  ) where S.Element == ArraySlice<UInt8> {
    self.init(storage: .stream, length: length, iterationBehavior: iterationBehavior) {
      let iterator = Box(chunks.makeAsyncIterator())
      return AsyncThrowingStream { try await iterator.value.next() }
    }
  }

  package init(
    storage: Storage,
    length: Length,
    iterationBehavior: IterationBehavior,
    onUploadProgress: (@Sendable (_ bytesSoFar: Int64) -> Void)? = nil,
    makeChunks: @escaping @Sendable () -> AsyncThrowingStream<ArraySlice<UInt8>, any Error>
  ) {
    self.storage = storage
    self.length = length
    self.iterationBehavior = iterationBehavior
    self.onUploadProgress = onUploadProgress
    self.makeChunks = makeChunks
  }

  /// Creates an iterator over the body's chunks.
  ///
  /// A ``IterationBehavior/single`` body returns an iterator that throws
  /// ``HTTPBodyAlreadyConsumedError`` on every call after the first.
  public func makeAsyncIterator() -> Iterator {
    if iterationBehavior == .single {
      let alreadyConsumed = consumed.withValue { value -> Bool in
        defer { value = true }
        return value
      }
      if alreadyConsumed {
        return Iterator(
          base: AsyncThrowingStream { $0.finish(throwing: HTTPBodyAlreadyConsumedError()) }
            .makeAsyncIterator())
      }
    }
    return Iterator(base: makeChunks().makeAsyncIterator())
  }

  /// The iterator over a body's chunks.
  public struct Iterator: AsyncIteratorProtocol {
    var base: AsyncThrowingStream<ArraySlice<UInt8>, any Error>.Iterator

    // `@concurrent` because `AsyncThrowingStream.Iterator.next(isolation:)` needs macOS 15 /
    // iOS 18; the plain `next()` it calls is `@concurrent`, so `base` cannot stay on the caller.
    /// Advances to the next chunk. Throws ``HTTPBodyAlreadyConsumedError`` when a `.single`
    /// body is iterated a second time, and `CancellationError` when the iterating task is
    /// cancelled, so a body cut short never looks complete.
    ///
    /// - Returns: The next chunk, or `nil` when the body has no more bytes.
    /// - Throws: ``HTTPBodyAlreadyConsumedError``, `CancellationError`, or the error of the
    ///   chunk source.
    @concurrent public mutating func next() async throws -> ArraySlice<UInt8>? {
      guard let chunk = try await base.next() else {
        // `AsyncThrowingStream` ends cleanly when its consumer is cancelled.
        try Task.checkCancellation()
        return nil
      }
      return chunk
    }
  }
}

/// Thrown when a ``HTTPBody/IterationBehavior/single`` body is iterated a second time.
public struct HTTPBodyAlreadyConsumedError: Error, Sendable {
  /// Creates the error.
  public init() {}
}

/// Thrown when a ``HTTPBody/Length/known(_:)`` request body yields a different number of bytes
/// than it declared. The declared count has already been sent as `Content-Length`, so the
/// request cannot complete correctly either way.
public struct HTTPBodyLengthMismatchError: Error, Sendable {
  /// The byte count the body declared.
  public let declared: Int64
  /// The byte count the body actually yielded, or had yielded when it first exceeded `declared`.
  public let actual: Int64

  /// Creates the error.
  public init(declared: Int64, actual: Int64) {
    self.declared = declared
    self.actual = actual
  }
}

/// Thrown by ``Foundation/Data/init(collecting:upTo:)`` when the body exceeds the cap.
public struct HTTPBodyTooLargeError: Error, Sendable {
  /// The cap that was exceeded, in bytes.
  public let maxBytes: Int

  /// Creates the error.
  ///
  /// - Parameter maxBytes: The cap that was exceeded, in bytes.
  public init(maxBytes: Int) {
    self.maxBytes = maxBytes
  }
}

extension Data {
  /// Collects a body into memory.
  ///
  /// - Parameters:
  ///   - body: The body to drain.
  ///   - maxBytes: Throw ``HTTPBodyTooLargeError`` once more than this many bytes arrive.
  /// - Throws: ``HTTPBodyTooLargeError`` when the body holds more than `maxBytes` bytes, or the
  ///   error the body throws while it is iterated.
  public init(collecting body: HTTPBody, upTo maxBytes: Int) async throws {
    var data = Data()
    if case .known(let count) = body.length, count > 0 {
      data.reserveCapacity(Int(clamping: Swift.min(count, Int64(maxBytes))))
    }
    for try await chunk in body {
      guard data.count + chunk.count <= maxBytes else {
        throw HTTPBodyTooLargeError(maxBytes: maxBytes)
      }
      data.append(contentsOf: chunk)
    }
    self = data
  }

  /// Collects `body` and stops after `cap` bytes instead of throwing, for bodies that are only
  /// reported, never used.
  package init(collecting body: HTTPBody, truncatingAt cap: Int) async throws {
    self.init()
    if case .known(let count) = body.length, count > 0 {
      reserveCapacity(Int(clamping: Swift.min(count, Int64(cap))))
    }
    for try await chunk in body {
      append(contentsOf: chunk.prefix(cap - count))
      if count >= cap { break }
    }
  }
}

extension HTTPBody {
  /// Streams the body to a file, chunk by chunk, so it never has to fit in memory.
  ///
  /// The bytes go to a temporary file next to `fileURL`, which then replaces `fileURL` in one
  /// move. So `fileURL` holds either its old contents or the whole body, never a partial one, and
  /// a failed or cancelled write leaves no temporary file behind. The directory must exist.
  ///
  /// Outside Windows, the file is created with mode `0600`, so only its owner can read it. An
  /// existing file at `fileURL` is replaced, and its mode is not kept.
  ///
  /// - Throws: The error from the body's stream, or the file system error when the write fails.
  public func write(to fileURL: URL) async throws {
    let fileManager = FileManager.default
    let temporary = fileURL.deletingLastPathComponent().appendingPathComponent(
      ".\(fileURL.lastPathComponent).\(UUID().uuidString).download")

    do {
      #if os(Windows)
        guard fileManager.createFile(atPath: temporary.path, contents: nil) else {
          throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: temporary.path])
        }
        let handle = try FileHandle(forWritingTo: temporary)
      #else
        // Owner-only from the first byte: the spool file of a streamed request body sits in the
        // shared temporary directory on Linux. `O_EXCL` refuses a path someone created first.
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
          throw CocoaError(
            .fileWriteUnknown,
            userInfo: [
              NSFilePathErrorKey: temporary.path,
              NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO),
            ])
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
      #endif
      do {
        for try await chunk in self {
          try handle.write(contentsOf: chunk)
        }
        try handle.close()
      } catch {
        try? handle.close()
        throw error
      }
      #if os(Windows)
        if fileManager.fileExists(atPath: fileURL.path) {
          _ = try fileManager.replaceItemAt(fileURL, withItemAt: temporary)
        } else {
          try fileManager.moveItem(at: temporary, to: fileURL)
        }
      #else
        // `rename(2)` replaces an existing file atomically. swift-corelibs-foundation's
        // `replaceItemAt` fails with "The file doesn't exist" when the destination does.
        guard rename(temporary.path, fileURL.path) == 0 else {
          throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
      #endif
    } catch {
      try? fileManager.removeItem(at: temporary)
      throw error
    }
  }

  /// Returns a body that reports the cumulative byte count as its bytes move.
  ///
  /// Works in both directions: wrap a request body to observe upload progress, or a response
  /// body to observe download progress. ``length`` and ``iterationBehavior`` are preserved.
  ///
  /// Exactly one path reports, chosen by how the body is backed:
  /// - A streamed body reports each time a chunk is pulled from it. For a request body sent
  ///   through ``URLSessionTransport`` that is when the chunk is handed to `URLSession`, which
  ///   runs a little ahead of the bytes leaving the device.
  /// - An in-memory or file-backed body stays that way, so ``URLSessionTransport`` still uploads
  ///   it without reading it through the body, and reports `URLSession`'s own sent-byte counts
  ///   instead. Iterating such a body (a middleware that buffers it, for example) reports
  ///   nothing, so progress is never counted twice.
  public func reportingProgress(
    _ onProgress: @escaping @Sendable (_ bytesSoFar: Int64) -> Void
  ) -> HTTPBody {
    let base = self
    let reportsOnPull = if case .stream = storage { true } else { false }
    var onUploadProgress: (@Sendable (Int64) -> Void)?
    if !reportsOnPull {
      onUploadProgress = { bytesSoFar in
        base.onUploadProgress?(bytesSoFar)
        onProgress(bytesSoFar)
      }
    }
    return HTTPBody(
      storage: storage, length: length, iterationBehavior: iterationBehavior,
      onUploadProgress: onUploadProgress
    ) {
      let iterator = Box(base.makeAsyncIterator())
      let total = Box<Int64>(0)
      return AsyncThrowingStream {
        guard let chunk = try await iterator.value.next() else { return nil }
        if reportsOnPull {
          total.value += Int64(chunk.count)
          onProgress(total.value)
        }
        return chunk
      }
    }
  }
}

extension HTTPBody {
  /// Returns a body that passes every error its chunks throw through `transform`. ``length``
  /// and ``iterationBehavior`` are preserved.
  package func mapError(_ transform: @escaping @Sendable (any Error) -> any Error) -> HTTPBody {
    let base = self
    return HTTPBody(
      storage: storage, length: length, iterationBehavior: iterationBehavior,
      onUploadProgress: onUploadProgress
    ) {
      let iterator = Box(base.makeAsyncIterator())
      return AsyncThrowingStream {
        do {
          return try await iterator.value.next()
        } catch {
          throw transform(error)
        }
      }
    }
  }
}

extension HTTPBody {
  /// A one-pass, unknown-length body that yields `head`, then the chunks still left in `rest`.
  /// Hands on a body that was partly read through its iterator.
  package convenience init(_ head: Data, followedBy rest: Iterator) {
    let rest = Box(rest)
    let head = Box<Data?>(head.isEmpty ? nil : head)
    self.init(storage: .stream, length: .unknown, iterationBehavior: .single) {
      AsyncThrowingStream {
        if let data = head.value {
          head.value = nil
          return ArraySlice(data)
        }
        return try await rest.value.next()
      }
    }
  }
}

/// Mutable state for a pull closure. The consuming `AsyncThrowingStream` serializes pulls, so
/// the value is never touched from two places at once.
private final class Box<Value>: @unchecked Sendable {
  var value: Value

  init(_ value: Value) {
    self.value = value
  }
}
