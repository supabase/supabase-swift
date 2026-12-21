//
//  StorageResumableIntegrationTests.swift
//
//
//  Created by Guilherme Souza on 15/10/26.
//

import ConcurrencyExtras
import Foundation
import HTTPTypes
import Helpers
import TestHelpers
@_spi(Experimental) import Storage
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
final class StorageResumableIntegrationTests {
  static let fileSize = 20 << 20

  let bucketName: String
  let directory: URL
  let fileURL: URL

  init() async throws {
    bucketName = try await StorageIntegration.newBucket("resumable")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    directory = root.appendingPathComponent("store")
    fileURL = root.appendingPathComponent("big.bin")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try Self.writeFixture(to: fileURL)
  }

  deinit {
    StorageIntegration.dropBucket(bucketName)
    try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
  }

  private static func writeFixture(to url: URL) throws {
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }
    let piece = 1 << 20
    for index in 0..<(fileSize / piece) {
      handle.write(Data((0..<piece).map { UInt8(truncatingIfNeeded: ($0 &+ index) &* 31) }))
    }
  }

  private func client(
    transport: FailingTransport? = nil,
    retryDelays: [Duration] = ResumableUploadConfiguration().retryDelays
  ) throws -> StorageClient {
    var configuration = StorageClient.Configuration(
      url: StorageIntegration.url,
      headers: [.authorization: "Bearer \(DotEnv.supabaseSecretKey)"])
    if let transport { configuration.http = .init(transport: transport.transport) }
    configuration.resumable = ResumableUploadConfiguration(
      retryDelays: retryDelays, directory: directory)
    return try StorageClient(configuration: configuration)
  }

  /// Sends requests to the local stack. Fails each request whose method is in `failing` as a
  /// dropped connection would, answers the next request of a method in `statuses` with the first
  /// status queued for it, since a live server cannot drop a connection or time out a lock on cue,
  /// and holds each `HEAD` while `holdHead` is set.
  private final class FailingTransport: Sendable {
    let failing = LockIsolated<Set<HTTPRequest.Method>>([])
    let statuses = LockIsolated<[HTTPRequest.Method: ArraySlice<Int>]>([:])
    let sent = LockIsolated<[HTTPRequest.Method]>([])
    let holdHead = LockIsolated<AsyncStream<Void>?>(nil)

    var transport: ClosureTransport {
      let base = URLSessionTransport()
      return ClosureTransport { [failing, statuses, sent, holdHead] request, body in
        sent.withValue { $0.append(request.method) }
        if failing.value.contains(request.method) { throw URLError(.networkConnectionLost) }
        if let status = statuses.withValue({ $0[request.method]?.popFirst() }) {
          return (HTTPResponse(status: .init(code: status)), HTTPBody(Data("unavailable".utf8)))
        }
        if request.method == .head, let gate = holdHead.value {
          for await _ in gate { break }
        }
        return try await base.send(request, body: body)
      }
    }

    func count(_ method: HTTPRequest.Method) -> Int { sent.value.filter { $0 == method }.count }
  }

  private func bucket(_ client: StorageClient) -> StorageBucket {
    client.from(bucketName)
  }

  private func waitForFirstChunk(of upload: ResumableUpload) async {
    for await progress in upload.progress() where progress.completedBytes > 0 { return }
  }

  private func expectObject(_ client: StorageClient, path: String) async throws {
    let info = try await bucket(client).info(path: path)
    #expect(info.size == Int64(Self.fileSize))
    let downloaded = try await bucket(client).download(path: path).data()
    #expect(downloaded == (try Data(contentsOf: fileURL)))
  }

  @Test
  func uploadsALargeFileInChunks() async throws {
    let client = try client()
    let upload = try bucket(client).resumableUpload(path: "whole.bin", fileURL: fileURL)
    let progress = upload.progress()
    var statuses = upload.statusChanges().makeAsyncIterator()
    guard case .pending? = await statuses.next() else {
      Issue.record("a new upload's status stream starts with .pending"); return
    }

    try await upload.start()
    let object = try await upload.result

    #expect(object.fullPath == "\(bucketName)/whole.bin")
    var last: Int64 = 0
    for await report in progress {
      #expect(report.completedBytes >= last)
      #expect(report.totalBytes == Int64(Self.fileSize))
      last = report.completedBytes
    }
    #expect(last == Int64(Self.fileSize))
    try await expectObject(client, path: "whole.bin")
    #expect(try await client.resumableUploads.pending().isEmpty)
  }

  @Test
  func pauseThenResumeFinishesTheUpload() async throws {
    let client = try client()
    let upload = try bucket(client).resumableUpload(path: "paused.bin", fileURL: fileURL)

    try await upload.start()
    await waitForFirstChunk(of: upload)
    await upload.pause()
    guard case .paused = await upload.status else {
      Issue.record("Expected a paused upload")
      return
    }
    #expect(try await client.resumableUploads.pending().count == 1)

    try await upload.resume()
    _ = try await upload.result

    try await expectObject(client, path: "paused.bin")
    #expect(try await client.resumableUploads.pending().isEmpty)
  }

  @Test
  func cancelRemovesTheUploadAndItsRecord() async throws {
    let client = try client()
    let upload = try bucket(client).resumableUpload(path: "cancelled.bin", fileURL: fileURL)

    try await upload.start()
    await waitForFirstChunk(of: upload)
    await upload.cancel()

    guard case .cancelled = await upload.status else {
      Issue.record("Expected a cancelled upload")
      return
    }
    await #expect(throws: CancellationError.self) { try await upload.result }
    #expect(try await client.resumableUploads.pending().isEmpty)
    #expect(try await bucket(client).exists(path: "cancelled.bin") == false)
  }

  @Test
  func everyConcurrentCancelReturnsAfterTheRecordIsGone() async throws {
    let client = try client()
    let upload = try bucket(client).resumableUpload(path: "cancelled-twice.bin", fileURL: fileURL)
    try await upload.start()
    await waitForFirstChunk(of: upload)

    async let first = Self.cancelThenCountPending(upload, client)
    async let second = Self.cancelThenCountPending(upload, client)

    let pendingAfterEachCancel: [Int] = try await [first, second]
    #expect(pendingAfterEachCancel == [0, 0])
    #expect(try await bucket(client).exists(path: "cancelled-twice.bin") == false)
  }

  private static func cancelThenCountPending(_ upload: ResumableUpload, _ client: StorageClient)
    async throws -> Int
  {
    await upload.cancel()
    return try await client.resumableUploads.pending().count
  }

  @Test
  func aSecondClientResumesFromTheRecord() async throws {
    let first = try client()
    let upload = try bucket(first).resumableUpload(path: "relaunched.bin", fileURL: fileURL)
    try await upload.start()
    await waitForFirstChunk(of: upload)
    await upload.pause()

    let second = try client()
    let resumed = try await second.resumableUploads.resumeAll()
    #expect(resumed.count == 1)
    #expect(resumed.first?.upload.id == upload.id)
    #expect(resumed.first?.error == nil)
    _ = try await resumed[0].upload.result

    try await expectObject(second, path: "relaunched.bin")
    #expect(try await second.resumableUploads.pending().isEmpty)
  }

  @Test
  func aCorruptRecordDoesNotBlockRelaunchRecovery() async throws {
    let first = try client()
    let upload = try bucket(first).resumableUpload(path: "corrupt-neighbor.bin", fileURL: fileURL)
    try await upload.start()
    await waitForFirstChunk(of: upload)
    await upload.pause()
    let corrupt = directory.appendingPathComponent("\(String(repeating: "c", count: 64)).json")
    try Data("{".utf8).write(to: corrupt)

    let second = try client()
    let resumed = try await second.resumableUploads.resumeAll()
    #expect(resumed.map(\.upload.id) == [upload.id])
    #expect(resumed.allSatisfy { $0.error == nil })
    _ = try await resumed[0].upload.result

    try await expectObject(second, path: "corrupt-neighbor.bin")
    #expect(!FileManager.default.fileExists(atPath: corrupt.path))
  }

  @Test
  func aRecordMovedToAnotherHostIsSkippedAndSendsNothing() async throws {
    // A failed PATCH ends the upload loop, so no write of the record races the edit below.
    let failing = FailingTransport()
    let first = try client(transport: failing, retryDelays: [])
    let upload = try bucket(first).resumableUpload(path: "moved-host.bin", fileURL: fileURL)
    failing.failing.setValue([.patch])
    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }
    let recordURL = directory.appendingPathComponent("\(upload.id.rawValue).json")
    var record = try #require(
      try JSONSerialization.jsonObject(with: Data(contentsOf: recordURL)) as? [String: Any])
    let storedURL = try #require(record["uploadURL"] as? String)
    var uploadURL = try #require(URLComponents(string: storedURL))
    uploadURL.host = "attacker.invalid"
    record["uploadURL"] = uploadURL.string
    try JSONSerialization.data(withJSONObject: record).write(to: recordURL)

    let transport = FailingTransport()
    let second = try client(transport: transport)
    let resumed = try await second.resumableUploads.resumeAll()

    #expect(resumed.isEmpty)
    #expect(transport.sent.value.isEmpty)
    #expect(FileManager.default.fileExists(atPath: recordURL.path))
  }

  /// Storage answers a `PATCH` with 503 when the upload's lock times out. The upload resyncs
  /// with the live server and finishes, with no `resume()`.
  @Test
  func aPatchAnsweredWithA503ResyncsAndFinishes() async throws {
    let transport = FailingTransport()
    let client = try client(transport: transport, retryDelays: [.zero, .zero])
    transport.statuses.setValue([.patch: [503, 503]])
    let upload = try bucket(client).resumableUpload(path: "unavailable.bin", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(transport.count(.head) == 2)
    try await expectObject(client, path: "unavailable.bin")
    #expect(try await client.resumableUploads.pending().isEmpty)
  }

  @Test
  func resumeAfterAFailedStartCreatesTheUpload() async throws {
    let transport = FailingTransport()
    let client = try client(transport: transport)
    let upload = try bucket(client).resumableUpload(path: "failed-start.bin", fileURL: fileURL)
    transport.failing.setValue([.post])
    let error = await #expect(throws: StorageError.self) { try await upload.start() }
    #expect(error?.kind == .transport)
    transport.failing.setValue([])

    try await upload.resume()
    _ = try await upload.result

    try await expectObject(client, path: "failed-start.bin")
    #expect(try await client.resumableUploads.pending().isEmpty)
  }

  @Test
  func cancelOnAPendingHandleLeavesTheUploadAnotherHandleResumes() async throws {
    let transport = FailingTransport()
    let client = try client(transport: transport, retryDelays: [])
    let upload = try bucket(client).resumableUpload(path: "shared-record.bin", fileURL: fileURL)
    transport.failing.setValue([.patch])
    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }
    transport.failing.setValue([])
    let other = try #require(try await client.resumableUploads.pending().first)
    #expect(other !== upload)

    let (gate, open) = AsyncStream<Void>.makeStream()
    transport.holdHead.setValue(gate)
    try await upload.resume()
    await other.cancel()
    open.finish()
    _ = try await upload.result

    #expect(transport.count(.delete) == 0, "cancel() left the server upload the resume drives")
    #expect(transport.count(.post) == 1, "the upload was never created again")
    try await expectObject(client, path: "shared-record.bin")
  }
}

/// Resumable uploads over an object that already exists. Kept apart from
/// ``StorageResumableIntegrationTests`` so these small uploads skip its 20 MB fixture.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
final class StorageResumableUpsertIntegrationTests {
  let bucketName: String
  let directory: URL

  init() async throws {
    bucketName = try await StorageIntegration.newBucket("resumable-upsert")
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  }

  deinit {
    StorageIntegration.dropBucket(bucketName)
    try? FileManager.default.removeItem(at: directory)
  }

  private var client: StorageClient {
    get throws {
      var configuration = StorageClient.Configuration(
        url: StorageIntegration.url,
        headers: [.authorization: "Bearer \(DotEnv.supabaseSecretKey)"])
      configuration.resumable = ResumableUploadConfiguration(directory: directory)
      return try StorageClient(configuration: configuration)
    }
  }

  @Test(.timeLimit(.minutes(2)))
  func upsertOverwritesAnExistingObject() async throws {
    let client = try self.client
    try await client.from(bucketName).upload(path: "taken.txt", data: Data("old".utf8))
    let replacement = Data("the new content".utf8)

    let upload = try client.from(bucketName).resumableUpload(
      path: "taken.txt", data: replacement, options: UploadOptions(upsert: true))
    try await upload.start()
    _ = try await upload.result

    #expect(try await client.from(bucketName).download(path: "taken.txt").data() == replacement)
  }

  @Test(.timeLimit(.minutes(2)))
  func withoutUpsertAnExistingObjectFailsWithKeyAlreadyExists() async throws {
    let client = try self.client
    try await client.from(bucketName).upload(path: "kept.txt", data: Data("old".utf8))

    let upload = try client.from(bucketName).resumableUpload(
      path: "kept.txt", data: Data("new".utf8))
    let error = await #expect(throws: StorageError.self) {
      try await upload.start()
      _ = try await upload.result
    }

    #expect(error?.code == .keyAlreadyExists)
    #expect(try await client.from(bucketName).download(path: "kept.txt").data() == Data("old".utf8))
  }
}
