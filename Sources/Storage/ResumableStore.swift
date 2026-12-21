//
//  ResumableStore.swift
//  Storage
//
//  Created by Guilherme Souza on 15/10/26.
//

import Crypto
import Foundation
import Helpers

/// The identity of one resumable upload: a hex SHA-256 digest, 64 lowercase hex characters.
///
/// The store names an upload's files `<fingerprint>.json` and `<fingerprint>.bin`, and only a
/// value that parses here can name one. So the store never builds a path from another string,
/// and never touches a file in its directory that it did not write.
struct Fingerprint: RawRepresentable, Hashable, Codable, Sendable {
  let rawValue: String

  /// Parses `rawValue`, or returns `nil` when it is not 64 lowercase hex characters.
  init?(rawValue: String) {
    guard
      rawValue.utf8.count == 64,
      rawValue.utf8.allSatisfy({
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
          || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
      })
    else { return nil }
    self.rawValue = rawValue
  }

  /// Parses the fingerprint from a record file name, `<fingerprint>.json`, or returns `nil` for
  /// any other name.
  init?(recordFileName name: String) {
    guard name.hasSuffix(".json") else { return nil }
    self.init(rawValue: String(name.dropLast(".json".count)))
  }

  init(digest: SHA256.Digest) {
    rawValue = digest.hex
  }

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let rawValue = try container.decode(String.self)
    guard let fingerprint = Self(rawValue: rawValue) else {
      throw DecodingError.dataCorruptedError(
        in: container, debugDescription: "A fingerprint is 64 lowercase hex characters.")
    }
    self = fingerprint
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}

extension SHA256.Digest {
  fileprivate var hex: String {
    map { String(format: "%02x", $0) }.joined()
  }
}

/// Where the bytes of a resumable upload are read from.
enum ResumableSource: Hashable, Codable, Sendable {
  /// A file inside the app container, used in place and addressed relative to the container so
  /// the record survives the container moving between launches.
  case container(relativePath: String)
  /// A copy the store owns, at `<fingerprint>.bin` in its directory.
  case sandboxCopy
}

/// Everything needed to continue an upload after a relaunch: what is uploaded, where on the
/// server, and how far it got.
struct ResumableUploadRecord: Hashable, Codable, Sendable {
  let fingerprint: Fingerprint
  let bucketID: String
  let path: String
  let totalBytes: Int64
  let source: ResumableSource
  let sourceModificationDate: Date
  var uploadURL: URL
  let createdAt: Date
  var expiresAt: Date
  var lastKnownOffset: Int64
  let chunkSize: Int64
  let upsert: Bool?
  let contentType: String?
  let cacheControl: String
  let metadata: JSONObject?
  /// The signed-in user the upload was made for, or `nil` when there was none. A record of
  /// another user is never listed or resumed.
  var owner: String?
}

/// One JSON file per in-flight resumable upload, plus the sandbox copies of sources the app
/// cannot rely on finding again.
///
/// A record is stale, and removed on the next read, once it has expired or once its source no
/// longer matches the size and modification date it was created with.
struct ResumableStore: Sendable {
  /// Where the records and sandbox copies live.
  let directory: URL
  private let container: URL
  private let temporaryDirectory: URL
  private let now: @Sendable () -> Date

  /// How long a record lives when the server sends no `Upload-Expires`.
  static let defaultLifetime: TimeInterval = 24 * 60 * 60

  init(configuration: ResumableUploadConfiguration) {
    if let directory = configuration.directory {
      self.init(directory: directory)
    } else {
      self.init()
    }
  }

  init(
    directory: URL = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("io.supabase.storage/resumable", isDirectory: true),
    container: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true),
    temporaryDirectory: URL = FileManager.default.temporaryDirectory,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.directory = directory
    self.container = container.standardizedFileURL
    self.temporaryDirectory = temporaryDirectory.standardizedFileURL
    self.now = now
  }

  /// SHA-256 of the endpoint, owner, bucket, path, size and modification date, so the same file
  /// picked twice through different temporary URLs is the same upload, and two projects or two
  /// users that share a record directory never share an upload.
  static func fingerprint(
    url: URL, owner: String?, bucketID: String, path: String, fileURL: URL
  ) throws -> Fingerprint {
    let (size, modificationDate) = try attributes(of: fileURL)
    return fingerprint(
      url: url, owner: owner, bucketID: bucketID, path: path,
      source: "\(size)\n\(modificationDate.timeIntervalSince1970)")
  }

  static func fingerprint(
    url: URL, owner: String?, bucketID: String, path: String, data: Data
  ) -> Fingerprint {
    fingerprint(
      url: url, owner: owner, bucketID: bucketID, path: path,
      source: "\(data.count)\n\(SHA256.hash(data: data).hex)")
  }

  private static func fingerprint(
    url: URL, owner: String?, bucketID: String, path: String, source: String
  ) -> Fingerprint {
    fingerprint("\(url.absoluteString)\n\(owner ?? "")\n\(bucketID)\n\(path)\n\(source)")
  }

  private static func fingerprint(_ input: String) -> Fingerprint {
    Fingerprint(digest: SHA256.hash(data: Data(input.utf8)))
  }

  /// Uses `fileURL` in place when it sits in the app container outside its temporary directory;
  /// otherwise copies it into the store, since picker and `Transferable` URLs do not outlive the
  /// process.
  @concurrent
  func prepare(fileURL: URL, fingerprint: Fingerprint) async throws -> ResumableSource {
    let path = fileURL.standardizedFileURL.path
    if isInsideContainer(fileURL), !path.hasPrefix(temporaryDirectory.path + "/") {
      return .container(relativePath: String(path.dropFirst(container.path.count + 1)))
    }
    let copy = sandboxCopyURL(fingerprint: fingerprint)
    try createDirectory()
    try? FileManager.default.removeItem(at: copy)
    try FileManager.default.copyItem(at: fileURL, to: copy)
    Self.protectCopy(copy)
    return .sandboxCopy
  }

  func prepare(data: Data, fingerprint: Fingerprint) throws -> ResumableSource {
    try createDirectory()
    let copy = sandboxCopyURL(fingerprint: fingerprint)
    try data.write(to: copy, options: Self.writingOptions)
    Self.excludeFromBackup(copy)
    return .sandboxCopy
  }

  func fileURL(for record: ResumableUploadRecord) -> URL {
    fileURL(for: record.source, fingerprint: record.fingerprint)
  }

  func fileURL(for source: ResumableSource, fingerprint: Fingerprint) -> URL {
    switch source {
    case .container(let relativePath):
      container.appendingPathComponent(relativePath)
    case .sandboxCopy:
      sandboxCopyURL(fingerprint: fingerprint)
    }
  }

  /// The size and modification date of the file at `url`, as the record keeps them.
  static func attributes(of url: URL) throws -> (size: Int64, modificationDate: Date) {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (
      (attributes[.size] as? NSNumber)?.int64Value ?? 0,
      (attributes[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
    )
  }

  func save(_ record: ResumableUploadRecord) throws {
    try createDirectory()
    let url = recordURL(fingerprint: record.fingerprint)
    try Self.encoder.encode(record).write(to: url, options: Self.writingOptions)
    Self.excludeFromBackup(url)
  }

  /// The record, or `nil` when there is none, it is stale, or it is corrupt: it does not
  /// decode, or it holds a value ``isValid(_:)`` refuses. A stale or corrupt record is removed
  /// with its sandbox copy. Only files named by a ``Fingerprint`` are
  /// touched, since ``directory`` can be a folder the app shares, such as an app group
  /// container.
  ///
  /// A stale record goes to `prune`, which removes it unless told otherwise.
  ///
  /// - Throws: The file system's error when the record exists but cannot be read, for example
  ///   while data protection locks it. The record is kept.
  func record(
    fingerprint: Fingerprint, prune: ((ResumableUploadRecord) -> Void)? = nil
  ) throws -> ResumableUploadRecord? {
    let url = recordURL(fingerprint: fingerprint)
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch CocoaError.fileReadNoSuchFile {
      return nil
    }
    guard let record = try? Self.decoder.decode(ResumableUploadRecord.self, from: data),
      isValid(record)
    else {
      removeFiles(fingerprint: fingerprint)
      return nil
    }
    guard !isStale(record) else {
      (prune ?? remove)(record)
      return nil
    }
    return record
  }

  /// Every live record, oldest first. Stale and corrupt ones are removed on the way (see
  /// ``record(fingerprint:prune:)``), a stale one through `prune`; one that cannot be read is
  /// skipped and kept. Files whose name does not parse as a ``Fingerprint`` are not the
  /// store's, and are ignored.
  ///
  /// - Throws: ``StorageError`` when the directory cannot be read.
  func records(
    prune: ((ResumableUploadRecord) -> Void)? = nil
  ) throws -> [ResumableUploadRecord] {
    guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    } catch {
      throw StorageError(
        kind: .invalidRequest,
        message: "The resumable upload records could not be read.",
        underlyingError: error)
    }
    return
      names
      .compactMap(Fingerprint.init(recordFileName:))
      .compactMap { try? record(fingerprint: $0, prune: prune) }
      .sorted { $0.createdAt < $1.createdAt }
  }

  func remove(_ record: ResumableUploadRecord) {
    try? FileManager.default.removeItem(at: recordURL(fingerprint: record.fingerprint))
    if record.source == .sandboxCopy {
      try? FileManager.default.removeItem(at: sandboxCopyURL(fingerprint: record.fingerprint))
    }
  }

  /// Removes `record` only while the record on disk is still `record`. A prune that read a
  /// stale record must not delete one that replaced it since, such as one a recreate wrote.
  func removeIfUnchanged(_ record: ResumableUploadRecord) {
    guard let data = try? Data(contentsOf: recordURL(fingerprint: record.fingerprint)),
      (try? Self.decoder.decode(ResumableUploadRecord.self, from: data)) == record
    else { return }
    remove(record)
  }

  /// Deletes the record file and the sandbox copy, if any, for `fingerprint`.
  func removeFiles(fingerprint: Fingerprint) {
    try? FileManager.default.removeItem(at: recordURL(fingerprint: fingerprint))
    try? FileManager.default.removeItem(at: sandboxCopyURL(fingerprint: fingerprint))
  }

  func removeAll() throws {
    guard FileManager.default.fileExists(atPath: directory.path) else { return }
    try FileManager.default.removeItem(at: directory)
  }

  /// Refuses what the store never writes, so a record edited on disk cannot name a file outside
  /// the container or drive the upload loop with an impossible chunk size or offset.
  private func isValid(_ record: ResumableUploadRecord) -> Bool {
    guard record.chunkSize > 0, record.lastKnownOffset >= 0,
      record.lastKnownOffset <= record.totalBytes
    else { return false }
    return isValid(record.source)
  }

  /// Whether `source` names a file the store may read: its sandbox copy, or a file inside the
  /// container once symbolic links are resolved.
  func isValid(_ source: ResumableSource) -> Bool {
    guard case .container(let relativePath) = source else { return true }
    guard !relativePath.isEmpty, !relativePath.hasPrefix("/"),
      !relativePath.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    else { return false }
    return isInsideContainer(container.appendingPathComponent(relativePath))
  }

  /// Checks the path as written and with symbolic links resolved, so a link inside the
  /// container cannot point the upload at a file outside it.
  private func isInsideContainer(_ url: URL) -> Bool {
    url.standardizedFileURL.path.hasPrefix(container.path + "/")
      && url.resolvingSymlinksInPath().path.hasPrefix(
        container.resolvingSymlinksInPath().path + "/")
  }

  private func isStale(_ record: ResumableUploadRecord) -> Bool {
    guard record.expiresAt > now(),
      let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(for: record).path),
      (attributes[.size] as? NSNumber)?.int64Value == record.totalBytes
    else { return true }
    guard case .container = record.source else { return false }
    let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    return abs(modified - record.sourceModificationDate.timeIntervalSince1970) > 0.001
  }

  func recordURL(fingerprint: Fingerprint) -> URL {
    directory.appendingPathComponent("\(fingerprint.rawValue).json")
  }

  private func sandboxCopyURL(fingerprint: Fingerprint) -> URL {
    directory.appendingPathComponent("\(fingerprint.rawValue).bin")
  }

  /// Atomic, and on platforms with data protection readable only after the first unlock: an
  /// upload can go on while the device is locked, but not before it was ever unlocked.
  private static var writingOptions: Data.WritingOptions {
    #if canImport(Darwin)
      [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    #else
      .atomic
    #endif
  }

  /// Gives a copied file the protection ``writingOptions`` gives a written one, since a copy
  /// keeps its source's. Best effort: the upload goes on without it.
  private static func protectCopy(_ url: URL) {
    #if canImport(Darwin)
      try? FileManager.default.setAttributes(
        [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
        ofItemAtPath: url.path)
    #endif
    excludeFromBackup(url)
  }

  /// Keeps a file the store wrote out of backups: it holds an upload URL or a user's file, and is
  /// worthless on another device. An atomic write replaces the file, so every write sets it
  /// again. Per file, not on ``directory``, since that can be a folder the app shares. Best
  /// effort: the upload goes on without it.
  private static func excludeFromBackup(_ url: URL) {
    #if canImport(Darwin)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      var url = url
      try? url.setResourceValues(values)
    #endif
  }

  private func createDirectory() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  /// Dates as epoch seconds, so they round-trip exactly.
  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    return encoder
  }()

  private static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    return decoder
  }()
}
