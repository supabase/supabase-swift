import Foundation
import TestHelpers
import Testing

@_spi(Experimental) @testable import Storage

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// A bucket ID is one path segment. An empty, `.` or `..` ID would widen the route, for example
/// `purgeCache(bucket: "")` to the whole project, so it is refused before any request.
@Suite
struct BucketIDValidationTests {
  private let transport = RecordingTransport()

  private func makeSUT() throws -> StorageClient {
    try StorageClient(
      configuration: StorageClient.Configuration(
        url: URL(string: "http://localhost:54321/storage/v1")!,
        http: .init(transport: transport),
        retryEnabled: false))
  }

  @Test(arguments: ["", ".", ".."])
  func bucketMethodsRefuseTheIDBeforeAnyRequest(id: String) async throws {
    let sut = try makeSUT()

    await #expect(throws: StorageError.self) { try await sut.purgeCache(bucket: id) }
    await #expect(throws: StorageError.self) { try await sut.bucket(id) }
    await #expect(throws: StorageError.self) { try await sut.emptyBucket(id) }
    await #expect(throws: StorageError.self) { try await sut.deleteBucket(id) }
    await #expect(throws: StorageError.self) { try await sut.lifecycle(forBucket: id) }
    await #expect(throws: StorageError.self) { try await sut.deleteLifecycle(forBucket: id) }
    await #expect(throws: StorageError.self) {
      try await sut.updateBucket(id, options: UpdateBucketOptions())
    }
    await #expect(throws: StorageError.self) { try await sut.analytics.deleteBucket(id) }
    await #expect(throws: StorageError.self) {
      try await sut.from(id).upload(path: "a.txt", data: Data("a".utf8))
    }
    await #expect(throws: StorageError.self) { try await sut.from(id).purgeCache(path: "a.txt") }
    await #expect(throws: StorageError.self) { try await sut.from(id).remove(paths: ["a.txt"]) }
    await #expect(throws: StorageError.self) { try await sut.from(id).list() }
    await #expect(throws: StorageError.self) { try await sut.from(id).download(path: "a.txt") }
    #expect(transport.requests.isEmpty)
  }

  @Test
  func theRefusalIsAnInvalidRequest() async throws {
    let sut = try makeSUT()

    let error = await #expect(throws: StorageError.self) { try await sut.purgeCache(bucket: "") }
    #expect(error?.kind == .invalidRequest)
  }

  @Test
  func purgeCacheWithoutABucketStillPurgesTheProject() async throws {
    let sut = try makeSUT()
    transport.stub(
      .delete, URL(string: "http://localhost:54321/storage/v1/cdn/")!, data: Data("{}".utf8))

    try await sut.purgeCache(bucket: nil)

    #expect(transport.requests.count == 1)
  }
}
