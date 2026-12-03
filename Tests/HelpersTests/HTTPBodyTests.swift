//
//  HTTPBodyTests.swift
//  HelpersTests
//
//  Created by Guilherme Souza on 09/09/26.
//

import ConcurrencyExtras
import Foundation
import TestHelpers
import Testing

@testable import Helpers

@Suite
struct HTTPBodyTests {
  @Test
  func dataBodyIsKnownLengthAndIteratesTwice() async throws {
    let body = HTTPBody(Data("hello".utf8))
    #expect(body.length == .known(5))
    #expect(body.iterationBehavior == .multiple)
    #expect(try await Data(collecting: body, upTo: 100) == Data("hello".utf8))
    #expect(try await Data(collecting: body, upTo: 100) == Data("hello".utf8))
  }

  @Test
  func singleIterationBodyThrowsOnSecondPass() async throws {
    let chunks = AsyncStream<ArraySlice<UInt8>> { continuation in
      continuation.yield(ArraySlice("ab".utf8))
      continuation.yield(ArraySlice("cd".utf8))
      continuation.finish()
    }
    let body = HTTPBody(chunks, length: .unknown, iterationBehavior: .single)
    #expect(try await Data(collecting: body, upTo: 100) == Data("abcd".utf8))
    await #expect(throws: HTTPBodyAlreadyConsumedError.self) {
      _ = try await Data(collecting: body, upTo: 100)
    }
  }

  @Test
  func chunkSequenceIsPulledOnlyWhenTheConsumerAsks() async throws {
    let pulls = LockIsolated(0)
    let chunks = AsyncStream<ArraySlice<UInt8>> {
      let count = pulls.withValue { value -> Int in
        value += 1
        return value
      }
      return count <= 5 ? ArraySlice([UInt8(count)]) : nil
    }
    let body = HTTPBody(chunks, length: .unknown, iterationBehavior: .single)

    var iterator = body.makeAsyncIterator()
    #expect(try await iterator.next() == [1])
    try await Task.sleep(for: .milliseconds(50))

    #expect(pulls.value == 1)
  }

  @Test
  func collectingPastTheCapThrows() async throws {
    let body = HTTPBody(Data(repeating: 0, count: 10))
    await #expect(throws: HTTPBodyTooLargeError.self) {
      _ = try await Data(collecting: body, upTo: 9)
    }
  }

  @Test
  func fileBodyReopensTheFileOnEveryIteration() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data("file contents".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let body = try HTTPBody(fileURL: url)
    #expect(body.length == .known(13))
    #expect(body.iterationBehavior == .multiple)
    #expect(try await Data(collecting: body, upTo: 100) == Data("file contents".utf8))
    #expect(try await Data(collecting: body, upTo: 100) == Data("file contents".utf8))
  }

  @Test
  func fileBodyYieldsChunksAsItReads() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let size = 64 * 1024 + 7
    try Data(repeating: 9, count: size).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let body = try HTTPBody(fileURL: url)
    var iterator = body.makeAsyncIterator()
    let first = try #require(try await iterator.next())
    #expect(first.count == 64 * 1024)

    var total = first.count
    while let chunk = try await iterator.next() { total += chunk.count }
    #expect(total == size)
  }

  @Test
  func fileBodyReadsTheNextChunkOnlyWhenPulled() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data(repeating: 1, count: 2 * 64 * 1024).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let body = try HTTPBody(fileURL: url)
    var iterator = body.makeAsyncIterator()
    _ = try await iterator.next()

    let writer = try FileHandle(forWritingTo: url)
    try writer.seek(toOffset: 64 * 1024)
    try writer.write(contentsOf: Data(repeating: 2, count: 64 * 1024))
    try writer.close()

    let second = try #require(try await iterator.next())
    #expect(second.allSatisfy { $0 == 2 })
  }

  @Test(.timeLimit(.minutes(1)))
  func cancellingTheConsumerStopsTheReader() async throws {
    let pulls = LockIsolated(0)
    let chunks = AsyncStream<ArraySlice<UInt8>> {
      pulls.withValue { $0 += 1 }
      try? await Task.sleep(for: .milliseconds(1))
      return [0]
    }
    let body = HTTPBody(chunks, length: .unknown, iterationBehavior: .single)
    let consumer = Task {
      for try await _ in body {}
    }
    let pulled = await waitUntil { pulls.value >= 3 }

    consumer.cancel()
    try #require(pulled)
    _ = await consumer.result
    let afterCancel = pulls.value
    try await Task.sleep(for: .milliseconds(50))

    #expect(pulls.value == afterCancel)
  }

  @Test
  func writeToFileRoundTrips() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }

    try await HTTPBody(Data("on disk".utf8)).write(to: url)
    #expect(try Data(contentsOf: url) == Data("on disk".utf8))
  }

  private func makeDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("HTTPBodyTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  @Test
  func writeToFileReplacesAnExistingFile() async throws {
    let directory = try makeDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("a.txt")
    try Data("old contents".utf8).write(to: url)

    try await HTTPBody(Data("new".utf8)).write(to: url)

    #expect(try Data(contentsOf: url) == Data("new".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["a.txt"])
  }

  @Test
  func aFailedWriteKeepsTheOldFileAndLeavesNoTemporaryFile() async throws {
    struct Lost: Error {}
    let directory = try makeDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("a.txt")
    try Data("old contents".utf8).write(to: url)
    let chunks = AsyncThrowingStream<ArraySlice<UInt8>, any Error> {
      $0.yield(ArraySlice([1, 2]))
      $0.finish(throwing: Lost())
    }

    await #expect(throws: Lost.self) {
      try await HTTPBody(chunks, length: .unknown, iterationBehavior: .single).write(to: url)
    }

    #expect(try Data(contentsOf: url) == Data("old contents".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["a.txt"])
  }

  #if !os(Windows)
    @Test
    func writeToFileCreatesTheTemporaryAndFinalFileOwnerOnly() async throws {
      let directory = try makeDirectory()
      defer { try? FileManager.default.removeItem(at: directory) }
      let url = directory.appendingPathComponent("a.txt")
      let (chunks, continuation) = AsyncThrowingStream<ArraySlice<UInt8>, any Error>.makeStream()
      continuation.yield(ArraySlice([1, 2]))
      defer { continuation.finish() }

      let write = Task {
        try await HTTPBody(chunks, length: .unknown, iterationBehavior: .single).write(to: url)
      }
      #expect(await waitUntil { (try? temporaryFile(in: directory)) != nil })
      let temporary = try #require(try temporaryFile(in: directory))
      let temporaryMode = try permissions(of: directory.appendingPathComponent(temporary))
      continuation.finish()
      try await write.value

      #expect(temporaryMode == 0o600)
      #expect(try permissions(of: url) == 0o600)
    }

    private func temporaryFile(in directory: URL) throws -> String? {
      try FileManager.default.contentsOfDirectory(atPath: directory.path)
        .first { $0.hasSuffix(".download") }
    }

    private func permissions(of url: URL) throws -> Int {
      let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
      return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
  #endif

  @Test
  func writeToAMissingDirectoryThrowsAndCreatesNothing() async throws {
    let directory = try makeDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }

    await #expect(throws: (any Error).self) {
      try await HTTPBody(Data("new".utf8)).write(
        to: directory.appendingPathComponent("missing/a.txt"))
    }

    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
  }

  @Test
  func reportingProgressReportsCumulativeBytes() async throws {
    let chunks = AsyncStream<ArraySlice<UInt8>> { continuation in
      continuation.yield(ArraySlice([1, 2, 3]))
      continuation.yield(ArraySlice([4, 5]))
      continuation.finish()
    }
    let seen = LockIsolated<[Int64]>([])
    let body = HTTPBody(chunks, length: .known(5), iterationBehavior: .single)
      .reportingProgress { bytes in seen.withValue { $0.append(bytes) } }
    _ = try await Data(collecting: body, upTo: 100)
    #expect(seen.value == [3, 5])
    #expect(body.length == .known(5))
  }

  @Test
  func reportingProgressKeepsStorageAndForwardsUploadProgress() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data("file contents".utf8).write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }

    let seen = LockIsolated<[Int64]>([])
    let body = try HTTPBody(fileURL: url)
      .reportingProgress { bytes in seen.withValue { $0.append(bytes) } }

    guard case .file(let storedURL) = body.storage else {
      Issue.record("expected .file storage, got \(body.storage)")
      return
    }
    #expect(storedURL == url)
    #expect(body.length == .known(13))
    #expect(body.iterationBehavior == .multiple)

    let onUploadProgress = try #require(body.onUploadProgress)
    onUploadProgress(5)
    onUploadProgress(13)
    #expect(seen.value == [5, 13])

    _ = try await Data(collecting: body, upTo: 100)
    #expect(seen.value == [5, 13])
  }

  @Test
  func reportingProgressOnAStreamedBodyReportsOnlyOnPull() async throws {
    let chunks = AsyncStream<ArraySlice<UInt8>> {
      $0.yield(ArraySlice([1, 2]))
      $0.finish()
    }
    let body = HTTPBody(chunks, length: .known(2), iterationBehavior: .single)
      .reportingProgress { _ in }

    #expect(body.onUploadProgress == nil)
  }

  @Test
  func mapErrorPassesChunksThroughAndTransformsTheFailure() async throws {
    struct Upstream: Error {}
    struct Mapped: Error {}
    let chunks = AsyncThrowingStream<ArraySlice<UInt8>, any Error> {
      $0.yield(ArraySlice([1, 2]))
      $0.finish(throwing: Upstream())
    }
    let body = HTTPBody(chunks, length: .known(2), iterationBehavior: .single)
      .mapError { error in error is Upstream ? Mapped() : error }

    #expect(body.length == .known(2))
    #expect(body.iterationBehavior == .single)
    var received: [ArraySlice<UInt8>] = []
    await #expect(throws: Mapped.self) {
      for try await chunk in body { received.append(chunk) }
    }
    #expect(received == [[1, 2]])
  }

  /// `AsyncThrowingStream` ends cleanly when its consumer is cancelled, which would make a body
  /// cut short look complete.
  @Test
  func iteratingFromACancelledTaskThrowsCancellationError() async {
    let (chunks, continuation) = AsyncStream<ArraySlice<UInt8>>.makeStream()
    let body = HTTPBody(chunks, length: .unknown, iterationBehavior: .single)
    let (pulled, onPulled) = AsyncStream<Void>.makeStream()

    let task = Task {
      var count = 0
      for try await _ in body {
        count += 1
        onPulled.yield()
      }
      return count
    }
    continuation.yield(ArraySlice([1]))
    for await _ in pulled { break }
    task.cancel()

    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test
  func aPartlyReadBodyYieldsItsHeadThenTheRest() async throws {
    let source = HTTPBody(
      AsyncStream<ArraySlice<UInt8>> {
        $0.yield([1, 2])
        $0.yield([3])
        $0.yield([4, 5])
        $0.finish()
      },
      length: .known(5), iterationBehavior: .single)
    var iterator = source.makeAsyncIterator()
    let first = try #require(try await iterator.next())

    let body = HTTPBody(Data(first), followedBy: iterator)

    #expect(body.length == .unknown)
    #expect(body.iterationBehavior == .single)
    #expect(try await Data(collecting: body, upTo: .max) == Data([1, 2, 3, 4, 5]))
    await #expect(throws: HTTPBodyAlreadyConsumedError.self) {
      _ = try await Data(collecting: body, upTo: .max)
    }
  }

  @Test
  func aPartlyReadBodyWithAnEmptyHeadYieldsOnlyTheRest() async throws {
    let body = HTTPBody(Data(), followedBy: HTTPBody(Data([9])).makeAsyncIterator())

    var chunks: [ArraySlice<UInt8>] = []
    for try await chunk in body { chunks.append(chunk) }

    #expect(chunks == [[9]])
  }

  @Test
  func aPartlyReadBodyPassesOnTheRestsError() async throws {
    struct Failure: Error {}
    let rest = HTTPBody(
      AsyncThrowingStream<ArraySlice<UInt8>, any Error> { $0.finish(throwing: Failure()) },
      length: .unknown, iterationBehavior: .single
    ).makeAsyncIterator()

    let body = HTTPBody(Data([1]), followedBy: rest)

    await #expect(throws: Failure.self) { _ = try await Data(collecting: body, upTo: .max) }
  }
}
