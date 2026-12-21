//
//  StorageBucket+V2Names.swift
//  Storage
//

public import Foundation

// v2 names, kept as unavailable stubs so the compiler offers a fix-it. Remove them in v4.

/// Unavailable. Renamed ``UploadOptions`` in v3.
@available(*, unavailable, renamed: "UploadOptions")
public typealias FileOptions = UploadOptions

extension StorageBucket {
  /// Unavailable. Renamed ``upload(path:data:options:progress:)`` in v3.
  @available(*, unavailable, renamed: "upload(path:data:options:)")
  public func upload(
    _ path: String,
    data: Data,
    options: UploadOptions = UploadOptions()
  ) async throws -> UploadedObject {
    fatalError()
  }

  /// Unavailable. Renamed ``upload(path:fileURL:options:progress:)`` in v3.
  @available(*, unavailable, renamed: "upload(path:fileURL:options:)")
  public func upload(
    _ path: String,
    fileURL: URL,
    options: UploadOptions = UploadOptions()
  ) async throws -> UploadedObject {
    fatalError()
  }

  /// Unavailable. Renamed ``update(path:data:options:progress:)`` in v3.
  @available(*, unavailable, renamed: "update(path:data:options:)")
  public func update(
    _ path: String,
    data: Data,
    options: UploadOptions = UploadOptions()
  ) async throws -> UploadedObject {
    fatalError()
  }

  /// Unavailable. Renamed ``update(path:fileURL:options:progress:)`` in v3.
  @available(*, unavailable, renamed: "update(path:fileURL:options:)")
  public func update(
    _ path: String,
    fileURL: URL,
    options: UploadOptions = UploadOptions()
  ) async throws -> UploadedObject {
    fatalError()
  }
}
