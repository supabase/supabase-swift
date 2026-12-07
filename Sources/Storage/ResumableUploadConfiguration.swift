//
//  ResumableUploadConfiguration.swift
//  Storage
//
//  Created by Guilherme Souza on 15/10/26.
//

public import Foundation

/// How ``ResumableUpload`` chunks, retries and persists an upload.
///
/// Set it on ``StorageClient/Configuration/resumable``.
///
/// - Warning: Experimental. See ``ResumableUpload``.
@_spi(Experimental)
public struct ResumableUploadConfiguration: Sendable {
  /// The bytes sent per request. Hosted Supabase accepts exactly 6 MiB, the default, for every
  /// chunk but the last; a self-hosted Storage can be configured for another size.
  public var chunkSize: Int64

  /// The wait before each retry of a chunk, in order. A chunk is retried after a network
  /// failure, an HTTP 408, 429 or 5xx, or an offset conflict, at most once per entry; once the
  /// list is used up, the upload is ``ResumableUpload/Status/failed(_:)`` and its record stays for
  /// a later ``ResumableUpload/resume()``. An empty list turns retries off.
  public var retryDelays: [Duration]

  /// How long a chunk may keep retrying, counted from its first failure. A retry is made only when
  /// its wait ends before this; otherwise the upload fails as when ``retryDelays`` runs out, so
  /// `.zero` turns retries off. An attempt already in flight is not cut short, so the upload can
  /// fail up to one request's time after this. A chunk that lands resets both bounds.
  public var retryTimeout: Duration

  /// Where upload records and sandbox copies live. `nil` uses `Application Support`; pass an app
  /// group container to share uploads with an extension.
  public var directory: URL?

  /// Creates a configuration.
  public init(
    chunkSize: Int64 = 6 * 1024 * 1024,
    retryDelays: [Duration] = [.zero, .seconds(3), .seconds(5), .seconds(10), .seconds(20)],
    retryTimeout: Duration = .seconds(120),
    directory: URL? = nil
  ) {
    self.chunkSize = chunkSize
    self.retryDelays = retryDelays
    self.retryTimeout = retryTimeout
    self.directory = directory
  }
}
