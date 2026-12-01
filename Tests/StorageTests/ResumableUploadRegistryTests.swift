import ConcurrencyExtras
import Foundation
import HTTPTypes
import TestHelpers
import Testing

@_spi(Experimental) @testable import Storage

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite
struct ResumableUploadRegistryTests {
  private let root: URL
  private let fileURL: URL
  private let requests = LockIsolated<[String]>([])
  private let responses = LockIsolated<[(HTTPResponse, Data)]>([])

  init() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    fileURL = root.appendingPathComponent("video.mp4")
    try Data(repeating: 1, count: 20).write(to: fileURL)
  }

  private var storage: StorageClient {
    get throws { try storage(owner: nil) }
  }

  private func storage(owner: String?) throws -> StorageClient {
    try storage(owner: { owner })
  }

  private func storage(owner: @escaping @Sendable () -> String?) throws -> StorageClient {
    do {
      var configuration = StorageClient.Configuration(
        url: URL(string: "http://localhost:54321/storage/v1")!,
        headers: [:],
        http: .init(
          transport: ClosureTransport { [requests, responses] request, _ in
            requests.withValue { $0.append("\(request.method.rawValue) \(request.path ?? "")") }
            guard
              let (response, body) = responses.withValue({ $0.isEmpty ? nil : $0.removeFirst() })
            else {
              try await Task.sleep(for: .seconds(60))
              throw URLError(.cancelled)
            }
            return (response, body.isEmpty ? nil : HTTPBody(body))
          }))
      configuration.resumable = ResumableUploadConfiguration(
        chunkSize: 8, directory: root.appendingPathComponent("store"))
      configuration.resumableOwner = owner
      return try StorageClient(configuration: configuration)
    }
  }

  private var store: ResumableStore {
    ResumableStore(directory: root.appendingPathComponent("store"))
  }

  private func saveRecord(
    fingerprint: Fingerprint, offset: Int64 = 8,
    uploadURL: URL? = nil, owner: String? = nil
  ) throws -> ResumableUploadRecord {
    let source = try store.prepare(data: Data(repeating: 1, count: 20), fingerprint: fingerprint)
    let record = ResumableUploadRecord(
      fingerprint: fingerprint, bucketID: "bucket", path: "video.mp4", totalBytes: 20,
      source: source, sourceModificationDate: .distantPast,
      uploadURL: uploadURL
        ?? URL(
          string: "http://localhost:54321/storage/v1/upload/resumable/\(fingerprint.rawValue)")!,
      createdAt: Date(), expiresAt: .distantFuture, lastKnownOffset: offset, chunkSize: 8,
      upsert: true, contentType: "video/mp4", cacheControl: "max-age=1", metadata: nil,
      owner: owner)
    try store.save(record)
    return record
  }

  private func respond(_ status: HTTPResponse.Status, headers: HTTPFields = [:], body: String = "")
  {
    responses.withValue {
      $0.append((HTTPResponse(status: status, headerFields: headers), Data(body.utf8)))
    }
  }

  @Test
  func pendingListsOnlyTheRecordsOfTheSignedInUser() async throws {
    _ = try saveRecord(fingerprint: .repeating("a"), owner: "alice")
    _ = try saveRecord(fingerprint: .repeating("b"), owner: "bob")
    _ = try saveRecord(fingerprint: .repeating("c"))

    #expect(
      try await storage(owner: "alice").resumableUploads.pending().map(\.fingerprint) == [
        .repeating("a")
      ])
    #expect(
      try await storage(owner: "bob").resumableUploads.pending().map(\.fingerprint) == [
        .repeating("b")
      ])
    #expect(try await storage.resumableUploads.pending().map(\.fingerprint) == [.repeating("c")])
  }

  @Test
  func aRecordOfAnotherProjectIsNotListedForTheSameUser() async throws {
    _ = try saveRecord(
      fingerprint: .repeating("a"),
      uploadURL: URL(string: "http://other.test/storage/v1/upload/resumable/a")!, owner: "alice")

    #expect(try await storage(owner: "alice").resumableUploads.pending().isEmpty)
  }

  @Test
  func theSameFileGetsAnotherUploadForAnotherUser() throws {
    let alice = try storage(owner: "alice").from("bucket")
      .resumableUpload(path: "video.mp4", fileURL: fileURL)
    let bob = try storage(owner: "bob").from("bucket")
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    #expect(alice !== bob)
    #expect(alice.fingerprint != bob.fingerprint)
  }

  /// A record without an owner goes too: it can predate the owner field. A record of another
  /// project that shares the directory stays.
  @Test
  func signOutRemovesTheRecordsOfThisProject() async throws {
    _ = try saveRecord(fingerprint: .repeating("a"), owner: "alice")
    _ = try saveRecord(fingerprint: .repeating("b"), owner: "bob")
    _ = try saveRecord(fingerprint: .repeating("c"))
    _ = try saveRecord(
      fingerprint: .repeating("d"),
      uploadURL: URL(string: "http://other.test/storage/v1/upload/resumable/d")!, owner: "alice")

    try await storage.resumableUploads.removeRecordsAtSignOut()

    #expect(try store.records().map(\.fingerprint) == [.repeating("d")])
    #expect(try await storage(owner: "alice").resumableUploads.resumeAll().isEmpty)
    #expect(
      !FileManager.default.fileExists(
        atPath: store.fileURL(for: .sandboxCopy, fingerprint: .repeating("a")).path))
  }

  /// An upload in flight stops at sign-out, so it does not go on with the next user's token. It
  /// keeps its record for its own user.
  @Test
  func signOutPausesAnUploadInFlightAndKeepsItsRecord() async throws {
    respond(.created, headers: [.location: "/storage/v1/upload/resumable/x", .uploadOffset: "0"])
    let upload = try storage(owner: "alice").from("bucket")
      .resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()

    try await storage.resumableUploads.removeRecordsAtSignOut()

    guard case .paused = await upload.status else {
      Issue.record("Expected .paused, got \(await upload.status)")
      return
    }
    #expect(try store.records().count == 1)
    respond(.noContent)
    await upload.cancel()
  }

  @Test
  func anUploadOfAnotherUserDoesNotStart() async throws {
    let current = LockIsolated<String?>("alice")
    let upload = try storage(owner: { current.value }).from("bucket")
      .resumableUpload(path: "video.mp4", fileURL: fileURL)
    current.setValue("bob")

    let error = await #expect(throws: StorageError.self) { try await upload.start() }

    #expect(error?.kind == .invalidRequest)
    #expect(requests.value.isEmpty)
  }

  /// The user changes while `start()` creates the upload, as at a sign-out then, so no chunk goes
  /// out with the next user's token. The record stays for its own user.
  @Test
  func anUploadStopsBeforeTheFirstChunkWhenTheUserChanges() async throws {
    respond(.created, headers: [.location: "/storage/v1/upload/resumable/x", .uploadOffset: "0"])
    let upload = try storage(owner: { [requests] in requests.value.isEmpty ? "alice" : "bob" })
      .from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.kind == .invalidRequest)
    #expect(requests.value.map { $0.prefix(4) } == ["POST"])
    #expect(try store.records().count == 1)
  }

  @Test
  func pendingReturnsAHandlePerRecordOldestFirst() async throws {
    let a = try saveRecord(fingerprint: .repeating("a"))
    _ = try saveRecord(fingerprint: .repeating("b"))

    let uploads = try await storage.resumableUploads.pending()

    #expect(uploads.map(\.fingerprint) == [.repeating("a"), .repeating("b")])
    #expect(uploads[0].bucketID == a.bucketID)
    #expect(uploads[0].path == a.path)
    #expect(uploads[0].totalBytes == 20)
  }

  @Test
  func pendingReturnsTheHandleAlreadyInFlight() async throws {
    respond(.created, headers: [.location: "/storage/v1/upload/resumable/x", .uploadOffset: "0"])
    let upload = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()

    let pending = try await storage.resumableUploads.pending()

    #expect(pending.count == 1)
    #expect(pending.first === upload)
    respond(.noContent)
    await upload.cancel()
  }

  @Test
  func resumableUploadReturnsTheHandleAlreadyInFlightForTheSameFile() async throws {
    respond(.created, headers: [.location: "/storage/v1/upload/resumable/x", .uploadOffset: "0"])
    let first = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await first.start()

    let second = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)

    #expect(second === first)
    respond(.noContent)
    await first.cancel()
    let third = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    #expect(third !== first)
  }

  @Test
  func resumeAllContinuesEveryRecordFromTheServerOffset() async throws {
    let record = try saveRecord(fingerprint: .repeating("a"))
    let path = "/storage/v1/upload/resumable/\(record.fingerprint.rawValue)"
    respond(.ok, headers: [.uploadOffset: "8"])
    respond(.noContent, headers: [.uploadOffset: "16"])
    respond(.noContent, headers: [.uploadOffset: "20", .tusComplete: "1"])

    let outcomes = try await storage.resumableUploads.resumeAll()
    #expect(outcomes.count == 1)
    #expect(outcomes[0].error == nil)
    let object = try await outcomes[0].upload.result

    #expect(object.fullPath == "bucket/video.mp4")
    #expect(
      requests.value == [
        "HEAD \(path)",
        "PATCH \(path)",
        "PATCH \(path)",
      ])
    #expect(try store.records().isEmpty)
  }

  @Test
  func resumeAllReportsTheUploadTheServerRefusesAndResumesTheOthers() async throws {
    let refused = try saveRecord(fingerprint: .repeating("a"))
    let accepted = try saveRecord(fingerprint: .repeating("b"))
    respond(.forbidden, headers: [.contentType: "text/plain"], body: "signature mismatch")
    respond(.ok, headers: [.uploadOffset: "8"])

    let outcomes = try await storage.resumableUploads.resumeAll()

    #expect(outcomes.map(\.upload.fingerprint) == [refused.fingerprint, accepted.fingerprint])
    let error = try #require(outcomes[0].error)
    #expect(error.kind == .server)
    #expect(error.serverError?.statusCode == 403)
    guard case .failed = await outcomes[0].upload.status else {
      Issue.record("The refused upload is not failed.")
      return
    }
    await #expect(throws: StorageError.self) { try await outcomes[0].upload.result }
    #expect(outcomes[1].error == nil)
    guard case .uploading = await outcomes[1].upload.status else {
      Issue.record("The accepted upload is not uploading.")
      return
    }
    respond(.noContent)
    await outcomes[1].upload.cancel()
  }

  @Test
  func resumeAllCreatesAnExpiredUploadAgainWithoutAnError() async throws {
    let record = try saveRecord(fingerprint: .repeating("a"))
    let stalePath = "/storage/v1/upload/resumable/\(record.fingerprint.rawValue)"
    respond(
      .gone, headers: [.contentType: "text/plain"],
      body: "The file for this url no longer exists")
    respond(.created, headers: [.location: "/storage/v1/upload/resumable/new", .uploadOffset: "0"])
    respond(.noContent, headers: [.uploadOffset: "8"])
    respond(.noContent, headers: [.uploadOffset: "16"])
    respond(.noContent, headers: [.uploadOffset: "20", .tusComplete: "1"])

    let outcomes = try await storage.resumableUploads.resumeAll()
    let object = try await outcomes[0].upload.result

    #expect(outcomes.count == 1)
    #expect(outcomes[0].error == nil)
    #expect(object.fullPath == "bucket/video.mp4")
    #expect(requests.value.prefix(2) == ["HEAD \(stalePath)", "POST /storage/v1/upload/resumable"])
    #expect(
      requests.value.dropFirst(2).allSatisfy { $0 == "PATCH /storage/v1/upload/resumable/new" })
    #expect(try store.records().isEmpty)
  }

  @Test
  func clearKeepsTheUploadInFlight() async throws {
    _ = try saveRecord(fingerprint: .repeating("a"))
    respond(.created, headers: [.location: "/storage/v1/upload/resumable/x", .uploadOffset: "0"])
    let upload = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    let record = try #require(try store.record(fingerprint: upload.fingerprint))

    try await storage.resumableUploads.clear()

    #expect(try store.records().map(\.fingerprint) == [upload.fingerprint])
    #expect(FileManager.default.fileExists(atPath: store.fileURL(for: record).path))
    respond(.noContent)
    await upload.cancel()
  }

  @Test
  func clearRemovesTheRecordsOfHandlesThatNeverStarted() async throws {
    _ = try saveRecord(fingerprint: .repeating("a"))
    let pending = try await storage.resumableUploads.pending()

    try await storage.resumableUploads.clear()

    #expect(try store.records().isEmpty)
    withExtendedLifetime(pending) {}
  }

  @Test
  func aHandleThatNeverStartsIsReleased() throws {
    weak var released: ResumableUpload?
    do {
      let upload = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
      released = upload
      #expect(released != nil)
    }
    #expect(released == nil)
  }

  @Test
  func clearRemovesEveryRecord() async throws {
    _ = try saveRecord(fingerprint: .repeating("a"))
    _ = try saveRecord(fingerprint: .repeating("b"))

    try await storage.resumableUploads.clear()

    #expect(try await storage.resumableUploads.pending().isEmpty)
  }

  @Test
  func aCorruptRecordDoesNotBlockPendingAndClearRemovesIt() async throws {
    _ = try saveRecord(fingerprint: .repeating("a"))
    let corrupt = store.recordURL(fingerprint: .repeating("b"))
    try Data("not json".utf8).write(to: corrupt)

    let pending = try await storage.resumableUploads.pending()
    #expect(pending.map(\.fingerprint) == [.repeating("a")])
    #expect(!FileManager.default.fileExists(atPath: corrupt.path))

    try await storage.resumableUploads.clear()
    #expect(try store.records().isEmpty)
  }

  @Test(arguments: [
    "https://attacker.example/storage/v1/upload/resumable/abc",
    "http://localhost:54321/storage/v1/object/bucket/video.mp4",
  ])
  func pendingSkipsARecordWhoseUploadURLLeavesTheStorageOrigin(uploadURL: String) async throws {
    _ = try saveRecord(fingerprint: .repeating("a"))
    let other = try saveRecord(fingerprint: .repeating("b"), uploadURL: URL(string: uploadURL)!)

    let uploads = try await storage.resumableUploads.pending()

    #expect(uploads.map(\.fingerprint) == [.repeating("a")])
    #expect(try store.record(fingerprint: .repeating("b"))?.uploadURL == other.uploadURL)
    #expect(requests.value.isEmpty)
  }

  @Test
  func pendingSkipsAnHTTPRecordForAnHTTPSClient() async throws {
    _ = try saveRecord(
      fingerprint: .repeating("a"),
      uploadURL: URL(string: "http://ref.storage.supabase.co/storage/v1/upload/resumable/abc")!)
    var configuration = StorageClient.Configuration(
      url: URL(string: "https://ref.supabase.co/storage/v1")!, headers: [:])
    configuration.resumable = ResumableUploadConfiguration(
      directory: root.appendingPathComponent("store"))

    let uploads = try await StorageClient(configuration: configuration).resumableUploads.pending()

    #expect(uploads.isEmpty)
  }

  @Test
  func pendingKeepsARecordOnTheProjectHostOfAHostedClient() async throws {
    let record = try saveRecord(
      fingerprint: .repeating("a"),
      uploadURL: URL(string: "https://ref.supabase.co/storage/v1/upload/resumable/abc")!)
    var configuration = StorageClient.Configuration(
      url: URL(string: "https://ref.supabase.co/storage/v1")!, headers: [:])
    configuration.resumable = ResumableUploadConfiguration(
      directory: root.appendingPathComponent("store"))

    let uploads = try await StorageClient(configuration: configuration).resumableUploads.pending()

    #expect(uploads.map(\.fingerprint) == [record.fingerprint])
  }

  @Test
  func startingAnUploadWhoseRecordLeavesTheStorageOriginCreatesItAgain() async throws {
    _ = try saveRecord(fingerprint: .repeating("a"))
    let upload = try #require(try await storage.resumableUploads.pending().first)
    _ = try saveRecord(
      fingerprint: .repeating("a"),
      uploadURL: URL(string: "https://attacker.example/storage/v1/upload/resumable/abc")!)
    respond(.created, headers: [.location: "/storage/v1/upload/resumable/new", .uploadOffset: "0"])

    try await upload.start()

    #expect(requests.value.first == "POST /storage/v1/upload/resumable")
    #expect(
      try store.record(fingerprint: .repeating("a"))?.uploadURL
        == URL(string: "http://localhost:54321/storage/v1/upload/resumable/new"))
    respond(.noContent)
    await upload.cancel()
  }

  @Test
  func startingAHandleWhoseSourceTheStoreRefusesSendsNothing() async throws {
    let saved = try saveRecord(fingerprint: .repeating("a"))
    let record = ResumableUploadRecord(
      fingerprint: saved.fingerprint, bucketID: saved.bucketID, path: saved.path,
      totalBytes: saved.totalBytes, source: .container(relativePath: "../outside.mp4"),
      sourceModificationDate: saved.sourceModificationDate, uploadURL: saved.uploadURL,
      createdAt: saved.createdAt, expiresAt: saved.expiresAt,
      lastKnownOffset: saved.lastKnownOffset, chunkSize: saved.chunkSize, upsert: saved.upsert,
      contentType: saved.contentType, cacheControl: saved.cacheControl, metadata: saved.metadata)
    let upload = ResumableUpload.handle(record: record, api: try storage.api)
    store.removeFiles(fingerprint: .repeating("a"))

    let error = await #expect(throws: StorageError.self) { try await upload.start() }

    #expect(error?.kind == .invalidRequest)
    #expect(requests.value.isEmpty)
  }

  @Test
  func clearKeepsTheRecordOfAnUploadThatIsStillStarting() async throws {
    let record = try saveRecord(fingerprint: .repeating("a"))
    let upload = try #require(try await storage.resumableUploads.pending().first)
    let starting = Task { try await upload.start() }
    await waitUntil { requests.value.contains { $0.hasPrefix("HEAD") } }

    try await storage.resumableUploads.clear()

    #expect(try store.record(fingerprint: .repeating("a"))?.uploadURL == record.uploadURL)
    #expect(FileManager.default.fileExists(atPath: store.fileURL(for: record).path))
    starting.cancel()
    _ = await starting.result
  }

  enum RegistryCall: CaseIterable, Sendable {
    case pending, clear
  }

  @Test(arguments: RegistryCall.allCases)
  func throwsStorageErrorWhenTheRecordDirectoryCannotBeRead(_ call: RegistryCall) async throws {
    try Data().write(to: root.appendingPathComponent("store"))
    let registry = try storage.resumableUploads

    let error = await #expect(throws: StorageError.self) {
      switch call {
      case .pending: _ = try await registry.pending()
      case .clear: try await registry.clear()
      }
    }

    #expect(error?.kind == .invalidRequest)
    #expect(error?.underlyingError != nil)
  }
}
