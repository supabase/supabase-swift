import Clocks
import ConcurrencyExtras
import Foundation
import HTTPTypes
import TestHelpers
import Testing

@_spi(Experimental) @_spi(Testing) @testable import Storage

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

@Suite
struct ResumableUploadTests {
  private final class Script: Sendable {
    typealias Step = @Sendable (HTTPRequest, Data) async throws -> (HTTPResponse, Data)

    let steps: LockIsolated<[Step]>
    let log = LockIsolated<[String]>([])
    let upserts = LockIsolated<[String?]>([])

    init(_ steps: [Step]) {
      self.steps = LockIsolated(steps)
    }

    func send(_ request: HTTPRequest, body: HTTPBody?) async throws -> (HTTPResponse, HTTPBody?) {
      let data = if let body { try await Data(collecting: body, upTo: .max) } else { Data() }
      var line = "\(request.method.rawValue) \(request.path ?? "")"
      if let offset = request.headerFields[.uploadOffset] { line += " @\(offset)" }
      if !data.isEmpty { line += " +\(data.count)" }
      let entry = line
      log.withValue { $0.append(entry) }
      upserts.withValue { $0.append(request.headerFields[.xUpsert]) }
      let step = steps.withValue { $0.isEmpty ? nil : $0.removeFirst() }
      guard let step else { throw URLError(.badServerResponse) }
      let (response, responseBody) = try await step(request, data)
      return (response, responseBody.isEmpty ? nil : HTTPBody(responseBody))
    }
  }

  private static func created(offset: Int64) -> Script.Step {
    { _, _ in
      (
        HTTPResponse(
          status: .created,
          headerFields: [.location: "/storage/v1/upload/resumable/abc", .uploadOffset: "\(offset)"]),
        Data()
      )
    }
  }

  private static func appended(offset: Int64, complete: Bool = false) -> Script.Step {
    { _, _ in
      var headers: HTTPFields = [.uploadOffset: "\(offset)"]
      if complete { headers[.tusComplete] = "1" }
      return (
        HTTPResponse(status: .noContent, headerFields: headers),
        complete
          ? Data(#"{"Key":"bucket/video.mp4","Id":"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"}"#.utf8)
          : Data()
      )
    }
  }

  private static func head(offset: Int64) -> Script.Step {
    { _, _ in (HTTPResponse(status: .ok, headerFields: [.uploadOffset: "\(offset)"]), Data()) }
  }

  private static func status(_ code: Int, _ message: String = "nope") -> Script.Step {
    { _, _ in
      (
        HTTPResponse(status: .init(code: code), headerFields: [.contentType: "text/plain"]),
        Data(message.utf8)
      )
    }
  }

  private static let transportFailure: Script.Step = { _, _ in
    throw URLError(.networkConnectionLost)
  }

  /// `steps`, `count` times over.
  private static func repeating(_ steps: [Script.Step], _ count: Int) -> [Script.Step] {
    Array(Array(repeating: steps, count: count).joined())
  }

  private let root: URL
  private let fileURL: URL

  init() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    fileURL = root.appendingPathComponent("video.mp4")
    try Data((0..<20).map(UInt8.init)).write(to: fileURL)
  }

  private func makeBucket(
    _ script: Script, retryDelays: [Duration] = ResumableUploadConfiguration().retryDelays,
    retryTimeout: Duration = ResumableUploadConfiguration().retryTimeout,
    clock: any Clock<Duration> = ImmediateClock()
  ) throws -> StorageBucket {
    try makeStorage(script, retryDelays: retryDelays, retryTimeout: retryTimeout, clock: clock)
      .from("bucket")
  }

  private func makeStorage(
    _ script: Script, retryDelays: [Duration] = ResumableUploadConfiguration().retryDelays,
    retryTimeout: Duration = ResumableUploadConfiguration().retryTimeout,
    clock: any Clock<Duration> = ImmediateClock()
  ) throws -> StorageClient {
    var configuration = StorageClient.Configuration(
      url: URL(string: "http://localhost:54321/storage/v1")!,
      headers: [:],
      http: .init(transport: ClosureTransport { try await script.send($0, body: $1) }))
    configuration.resumable = ResumableUploadConfiguration(
      chunkSize: 8, retryDelays: retryDelays, retryTimeout: retryTimeout,
      directory: root.appendingPathComponent("store"))
    configuration.clock = clock
    return try StorageClient(configuration: configuration)
  }

  private var store: ResumableStore {
    ResumableStore(directory: root.appendingPathComponent("store"))
  }

  @Test
  func startCreatesThenAppendsEveryChunkAndCompletes() async throws {
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    let progress = upload.progress()
    let statuses = upload.statusChanges()

    #expect(upload.totalBytes == 20)
    #expect(upload.bucketID == "bucket")
    #expect(upload.path == "video.mp4")
    try await upload.start()
    let object = try await upload.result

    #expect(
      object
        == UploadedObject(
          id: UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F"), path: "video.mp4",
          fullPath: "bucket/video.mp4"))
    #expect(
      script.log.value == [
        "POST /storage/v1/upload/resumable",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "PATCH /storage/v1/upload/resumable/abc @8 +8",
        "PATCH /storage/v1/upload/resumable/abc @16 +4",
      ])
    var completed: [Int64] = []
    for await p in progress {
      completed.append(p.completedBytes); if p.completedBytes == 20 { break }
    }
    #expect(completed.last == 20, "a late reader gets the newest value, as the stream buffers one")
    #expect(completed == completed.sorted())
    var seen: [String] = []
    for await status in statuses {
      seen.append(status.name)
      if case .completed = status { break }
    }
    #expect(seen == ["pending", "uploading", "completed"])
    #expect(try store.records().isEmpty)
    guard case .completed(let final) = await upload.status else {
      Issue.record("not completed"); return
    }
    #expect(final == object)
  }

  @Test
  func startThrowsWhenTheServerRejectsTheCreation() async throws {
    let upload = try makeBucket(Script([Self.status(413)])).resumableUpload(
      path: "video.mp4", fileURL: fileURL)

    let error = await #expect(throws: StorageError.self) { try await upload.start() }

    #expect(error?.code == nil)
    #expect(error?.serverError?.statusCode == 413)
    guard case .failed = await upload.status else { Issue.record("not failed"); return }
    await #expect(throws: StorageError.self) { try await upload.result }
  }

  @Test
  func offsetConflictResyncsWithHead() async throws {
    let script = Script([
      Self.created(offset: 0), Self.status(409), Self.head(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(
      script.log.value.dropFirst() == [
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "HEAD /storage/v1/upload/resumable/abc",
        "PATCH /storage/v1/upload/resumable/abc @8 +8",
        "PATCH /storage/v1/upload/resumable/abc @16 +4",
      ])
  }

  /// A server that answers every `PATCH` with `409`, while its offset keeps moving between two
  /// values, never lets the upload finish. Each resync counts as a retry, so `retryTimeout` ends
  /// it with the last `409`.
  @Test
  func repeatedConflictsSpendTheRetryBudgetAndFailTheUpload() async throws {
    let loop: [Script.Step] = [
      Self.status(409), Self.head(offset: 8), Self.status(409), Self.head(offset: 0),
    ]
    let script = Script(
      [Self.created(offset: 0)] + Array(repeating: loop, count: 50).flatMap { $0 })
    let upload = try makeBucket(script, retryTimeout: .seconds(5))
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.kind == .server)
    #expect(error?.response?.status.code == 409)
    #expect(!script.steps.value.isEmpty)
    #expect(try store.records().count == 1)
  }

  private struct CountingClock: Clock {
    let sleeps = LockIsolated(0)
    var now: ContinuousClock.Instant { .now }
    var minimumResolution: Duration { .zero }
    func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws {
      sleeps.withValue { $0 += 1 }
    }
  }

  @Test
  func eachStallWaitsBeforeTheNextAttempt() async throws {
    let clock = CountingClock()
    let script = Script(
      [Self.created(offset: 0)] + Array(repeating: Self.appended(offset: 0), count: 20))
    let upload = try makeStorage(script, clock: clock).from("bucket")
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try? await upload.result

    #expect(clock.sleeps.value == ResumableUpload.stallBudget)
  }

  @Test
  func anUploadThatIsGoneOnEveryChunkSpendsTheBudget() async throws {
    let loop: [Script.Step] = [Self.status(404), Self.created(offset: 0)]
    let script = Script(
      [Self.created(offset: 0)] + Array(repeating: loop, count: 20).flatMap { $0 })
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.kind == .server)
    let creates = script.log.value.filter { $0.hasPrefix("POST") }
    #expect(creates.count == ResumableUpload.stallBudget + 1)
  }

  @Test
  func anOffsetThatNeverMovesSpendsTheBudget() async throws {
    let script = Script(
      [Self.created(offset: 0)] + Array(repeating: Self.appended(offset: 0), count: 20))
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.kind == .server)
    let patches = script.log.value.filter { $0.hasPrefix("PATCH") }
    #expect(patches.count == ResumableUpload.stallBudget + 1)
  }

  /// Four chunks that leave the offset where it was, progress, then four more: eight stalls in
  /// all, more than the budget, but progress refills it, so the upload completes.
  @Test
  func progressRefillsTheBudget() async throws {
    #expect(ResumableUpload.stallBudget < 8)
    let script = Script(
      [Self.created(offset: 0)] + Array(repeating: Self.appended(offset: 0), count: 4)
        + [Self.appended(offset: 8)] + Array(repeating: Self.appended(offset: 8), count: 4)
        + [Self.appended(offset: 16), Self.appended(offset: 20, complete: true)])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result
  }

  @Test
  func aConflictThatLeavesTheOffsetUnchangedFailsTheUpload() async throws {
    let script = Script([
      Self.created(offset: 0), Self.status(409, "The resource already exists"),
      Self.head(offset: 0),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.code == .keyAlreadyExists)
    #expect(
      script.log.value.dropFirst() == [
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "HEAD /storage/v1/upload/resumable/abc",
      ])
    #expect(try store.records().isEmpty)
  }

  @Test
  func upsertTravelsOnEveryChunk() async throws {
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(
      path: "video.mp4", fileURL: fileURL, options: UploadOptions(upsert: true))

    try await upload.start()
    _ = try await upload.result

    #expect(script.upserts.value == ["true", "true", "true", "true"])
  }

  @Test
  func goneUploadIsCreatedAgain() async throws {
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.status(404), Self.created(offset: 0),
      Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(
      script.log.value[2...4] == [
        "PATCH /storage/v1/upload/resumable/abc @8 +8",
        "POST /storage/v1/upload/resumable",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
      ])
  }

  @Test(arguments: [404, 410])
  func uploadGoneAtTheResyncHeadIsCreatedAgain(code: Int) async throws {
    let script = Script([
      Self.created(offset: 0), Self.transportFailure, Self.status(code, ""),
      Self.created(offset: 0), Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(
      script.log.value[1...4] == [
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "HEAD /storage/v1/upload/resumable/abc",
        "POST /storage/v1/upload/resumable",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
      ])
  }

  @Test
  func transportFailuresRetryAfterAHeadUntilTheBudgetIsSpent() async throws {
    let script = Script([
      Self.created(offset: 0), Self.transportFailure, Self.head(offset: 0), Self.transportFailure,
      Self.head(offset: 0), Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(script.log.value.count == 8)

    let exhausted = Script(
      [Self.created(offset: 0)] + Array(repeating: Self.transportFailure, count: 100))
    let failing = try makeBucket(exhausted, retryTimeout: .seconds(5)).resumableUpload(
      path: "video.mp4", fileURL: fileURL)
    try await failing.start()
    let error = await #expect(throws: StorageError.self) { try await failing.result }
    #expect(error?.kind == .transport)
    #expect(exhausted.steps.value.count > 50)
    #expect(
      try store.records().count == 1,
      "the record survives a transport failure so a relaunch can resume it")
  }

  @Test
  func retriesWaitTheDefaultDelaysInOrder() async throws {
    let script = Script(
      [Self.created(offset: 0)]
        + Self.repeating([Self.transportFailure, Self.head(offset: 0)], 5)
        + [
          Self.appended(offset: 8), Self.appended(offset: 16),
          Self.appended(offset: 20, complete: true),
        ])
    let clock = RecordingClock()
    let upload = try makeBucket(script, clock: clock)
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(clock.sleeps.value == [.zero, .seconds(3), .seconds(5), .seconds(10), .seconds(20)])
  }

  /// Storage answers a stalled `PATCH` body with 408 and a held upload lock with 503; a gateway
  /// in front of it can answer 429 or another 5xx. Each is transient, so the upload resyncs.
  @Test(arguments: [408, 429, 500, 502, 503, 504])
  func aTransientStatusOnPatchRetriesAfterAResync(code: Int) async throws {
    let script = Script([
      Self.created(offset: 0), Self.status(code), Self.head(offset: 0), Self.appended(offset: 8),
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(
      script.log.value == [
        "POST /storage/v1/upload/resumable",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "HEAD /storage/v1/upload/resumable/abc",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "PATCH /storage/v1/upload/resumable/abc @8 +8",
        "PATCH /storage/v1/upload/resumable/abc @16 +4",
      ])
  }

  /// A gateway's error page is neither JSON nor plain text, so only the HTTP status says it is
  /// transient.
  @Test
  func aGatewayErrorPageOnPatchRetriesAfterAResync() async throws {
    let gatewayPage: Script.Step = { _, _ in
      (
        HTTPResponse(status: .badGateway, headerFields: [.contentType: "text/html"]),
        Data("<html>502 Bad Gateway</html>".utf8)
      )
    }
    let script = Script([
      Self.created(offset: 0), gatewayPage, Self.head(offset: 0), Self.appended(offset: 8),
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(
      script.log.value == [
        "POST /storage/v1/upload/resumable",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "HEAD /storage/v1/upload/resumable/abc",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "PATCH /storage/v1/upload/resumable/abc @8 +8",
        "PATCH /storage/v1/upload/resumable/abc @16 +4",
      ])
  }

  /// The upload loop alone retries its resync `HEAD`, so each attempt waits the next of
  /// `retryDelays` and none is hidden in the HTTP layer's own backoff.
  @Test
  func aTransientStatusOnTheResyncHeadRetriesOnTheDelayList() async throws {
    let script = Script([
      Self.created(offset: 0), Self.transportFailure, Self.status(503), Self.head(offset: 8),
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let clock = RecordingClock()
    let upload = try makeBucket(script, clock: clock)
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(clock.sleeps.value == [.zero, .seconds(3)])
    #expect(try store.records().isEmpty)
  }

  @Test
  func aTransientStatusThatOutlastsTheRetriesKeepsTheRecord() async throws {
    let script = Script(
      [Self.created(offset: 0)] + Array(repeating: Self.status(503), count: 100))
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.serverError?.statusCode == 503)
    #expect(try store.records().count == 1, "resume() can continue the upload later")
  }

  @Test
  func theDelayListCapsTheRetriesOfAChunk() async throws {
    let script = Script(
      [Self.created(offset: 0)]
        + Self.repeating([Self.status(503), Self.head(offset: 0)], 10))
    let upload = try makeBucket(script, retryDelays: [.zero, .zero])
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.serverError?.statusCode == 503)
    #expect(script.log.value.filter { $0.hasPrefix("PATCH") }.count == 3)
    #expect(try store.records().count == 1)
  }

  @Test
  func anEmptyDelayListFailsOnTheFirstTransientError() async throws {
    let script = Script([Self.created(offset: 0), Self.transportFailure])
    let upload = try makeBucket(script, retryDelays: [])
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.kind == .transport)
    #expect(script.log.value.count == 2)
    #expect(try store.records().count == 1)
  }

  /// The budget is wall time since the chunk first failed, so slow failing requests spend it
  /// even when every wait is zero.
  @Test
  func theRetryTimeoutCountsTimeSinceTheFirstFailure() async throws {
    let clock = ImmediateClock()
    let slowFailure: Script.Step = { request, data in
      try await clock.sleep(for: .seconds(100))
      return try await Self.status(503)(request, data)
    }
    let script = Script(
      [Self.created(offset: 0)]
        + Self.repeating([slowFailure, Self.head(offset: 0)], 10))
    let upload = try makeBucket(
      script, retryDelays: [.zero, .zero, .zero], retryTimeout: .seconds(60), clock: clock
    )
    .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.serverError?.statusCode == 503)
    #expect(script.log.value.filter { $0.hasPrefix("PATCH") }.count == 2)
    #expect(try store.records().count == 1)
  }

  @Test
  func aRetryWhoseWaitWouldPassTheTimeoutIsNotMade() async throws {
    let script = Script(
      [Self.created(offset: 0)]
        + Self.repeating([Self.status(503), Self.head(offset: 0)], 10))
    let clock = RecordingClock()
    let upload = try makeBucket(
      script, retryDelays: [.seconds(10), .seconds(10)], retryTimeout: .seconds(15), clock: clock
    )
    .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }

    #expect(clock.sleeps.value == [.seconds(10)])
  }

  @Test
  func aChunkThatLandsResetsTheRetryBounds() async throws {
    let script = Script([
      Self.created(offset: 0), Self.status(503), Self.head(offset: 0), Self.appended(offset: 8),
      Self.status(503), Self.head(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script, retryDelays: [.zero])
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(script.steps.value.isEmpty)
  }

  @Test
  func aZeroRetryTimeoutTurnsRetriesOff() async throws {
    let script = Script([Self.created(offset: 0), Self.status(503)])
    let upload = try makeBucket(script, retryTimeout: .zero)
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }

    #expect(script.log.value.count == 2)
    #expect(try store.records().count == 1)
  }

  /// The second chunk fails 140 s after the first chunk first failed, past the 100 s budget, but
  /// only 70 s after its own first failure.
  @Test
  func aChunkThatLandsResetsTheRetryTimeout() async throws {
    let clock = ImmediateClock()
    let slowHead: @Sendable (Int64) -> Script.Step = { offset in
      { request, data in
        try await clock.sleep(for: .seconds(70))
        return try await Self.head(offset: offset)(request, data)
      }
    }
    let script = Script([
      Self.created(offset: 0), Self.status(503), slowHead(0), Self.appended(offset: 8),
      Self.status(503), slowHead(8), Self.status(503), Self.head(offset: 8),
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(
      script, retryDelays: [.zero, .zero, .zero], retryTimeout: .seconds(100), clock: clock
    )
    .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(script.steps.value.isEmpty)
  }

  /// A transient failure while the upload is created again after a 404 retries the creation,
  /// not a `HEAD` on the upload the server lost.
  @Test
  func aTransientStatusWhileRecreatingRetriesTheCreation() async throws {
    let script = Script([
      Self.created(offset: 0), Self.status(404), Self.status(503), Self.created(offset: 0),
      Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(
      script.log.value.prefix(4) == [
        "POST /storage/v1/upload/resumable",
        "PATCH /storage/v1/upload/resumable/abc @0 +8",
        "POST /storage/v1/upload/resumable",
        "POST /storage/v1/upload/resumable",
      ])
  }

  @Test
  func aRecreationThatOutlastsTheRetriesKeepsTheRecord() async throws {
    let script = Script(
      [Self.created(offset: 0), Self.status(404)] + Array(repeating: Self.status(503), count: 20))
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }

    #expect(try store.records().count == 1, "resume() after a relaunch needs the record")
  }

  /// A pause while the last allowed attempt is in flight stays a pause when that attempt fails.
  @Test
  func aPauseDuringTheLastAttemptIsNotTurnedIntoAFailure() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0),
      { request, data in
        for await _ in gate { break }
        return try await Self.status(503)(request, data)
      },
    ])
    let upload = try makeBucket(script, retryDelays: [])
      .resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    try #require(await waitUntil { script.log.value.count >= 2 })

    await upload.pause()
    open.yield()
    try #require(await waitUntil { await !upload.isRunning })

    guard case .paused = await upload.status else {
      Issue.record("expected paused, got \(await upload.status)")
      return
    }
    #expect(try store.records().count == 1)
  }

  /// A `PATCH` whose response is lost still landed when the resync finds the offset moved, so it
  /// resets the bounds as a `PATCH` that answers does.
  @Test
  func aResyncThatFindsProgressResetsTheRetryBounds() async throws {
    let script = Script([
      Self.created(offset: 0), Self.transportFailure, Self.head(offset: 8), Self.transportFailure,
      Self.head(offset: 16), Self.transportFailure, Self.head(offset: 20),
    ])
    let upload = try makeBucket(script, retryDelays: [.zero])
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(script.steps.value.isEmpty)
  }

  @Test
  func aTransientHeadFailureAfterAConflictKeepsTheConflict() async throws {
    let script = Script([
      Self.created(offset: 0), Self.status(409), Self.status(503), Self.head(offset: 0),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.response?.status.code == 409)
    #expect(script.log.value.count == 4)
  }

  /// A resync that ends past the budget without progress sends no further `PATCH`.
  @Test
  func noRequestStartsOnceTheRetryTimeoutHasPassed() async throws {
    let clock = ImmediateClock()
    let slowHead: Script.Step = { request, data in
      try await clock.sleep(for: .seconds(70))
      return try await Self.head(offset: 0)(request, data)
    }
    let script = Script([
      Self.created(offset: 0), Self.status(503), slowHead, Self.appended(offset: 8),
    ])
    let upload = try makeBucket(
      script, retryDelays: [.zero, .zero], retryTimeout: .seconds(60), clock: clock
    )
    .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.response?.status.code == 503)
    #expect(script.log.value.count == 3)
    #expect(try store.records().count == 1)
  }

  /// A retry wait that wakes up past the timeout, for example after the app was suspended,
  /// sends no further request.
  @Test
  func aRetryWaitThatWakesPastTheTimeoutSendsNoRequest() async throws {
    let clock = RecordingClock(lateness: .seconds(90))
    let script = Script([Self.created(offset: 0), Self.status(503), Self.head(offset: 0)])
    let upload = try makeBucket(
      script, retryDelays: [.seconds(3)], retryTimeout: .seconds(60), clock: clock
    )
    .resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.response?.status.code == 503)
    #expect(script.log.value.count == 2)
    #expect(try store.records().count == 1)
  }

  /// A pause while a resync is in flight stays a pause when the resync ends past the timeout.
  @Test
  func aPauseDuringAResyncThatEndsPastTheTimeoutIsNotTurnedIntoAFailure() async throws {
    let clock = ImmediateClock()
    let (gate, open) = AsyncStream<Void>.makeStream()
    let slowHead: Script.Step = { request, data in
      for await _ in gate { break }
      try await clock.sleep(for: .seconds(70))
      return try await Self.head(offset: 0)(request, data)
    }
    let script = Script([Self.created(offset: 0), Self.status(503), slowHead])
    let upload = try makeBucket(
      script, retryDelays: [.zero, .zero], retryTimeout: .seconds(60), clock: clock
    )
    .resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    try #require(await waitUntil { script.log.value.count >= 3 })

    await upload.pause()
    open.yield()
    try #require(await waitUntil { await !upload.isRunning })

    guard case .paused = await upload.status else {
      Issue.record("expected paused, got \(await upload.status)")
      return
    }
    #expect(try store.records().count == 1)
  }

  /// Progress is measured within each upload: a resync after a recreate compares against the
  /// new upload's offset, not the old upload's.
  @Test
  func aResyncAfterARecreateMeasuresProgressOnTheNewUpload() async throws {
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.appended(offset: 16),
      Self.status(404), Self.created(offset: 0), Self.transportFailure, Self.head(offset: 8),
      Self.transportFailure, Self.head(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script, retryDelays: [.zero])
      .resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(script.steps.value.isEmpty)
  }

  /// `pending()` prunes expired records; it must not take the source of an upload that is
  /// creating itself again in this process.
  @Test
  func pendingDuringARecreateLeavesTheLiveUploadsSource() async throws {
    let storage = LockIsolated<StorageClient?>(nil)
    let expired: Script.Step = { _, _ in
      (
        HTTPResponse(
          status: .created,
          headerFields: [
            .location: "/storage/v1/upload/resumable/abc", .uploadOffset: "0",
            .uploadExpires: "Thu, 01 Jan 2026 00:00:00 GMT",
          ]),
        Data()
      )
    }
    let recreatedWhilePendingRuns: Script.Step = { request, data in
      _ = try await storage.value?.resumableUploads.pending()
      return try await Self.created(offset: 0)(request, data)
    }
    let script = Script([
      expired, Self.status(404), recreatedWhilePendingRuns, Self.appended(offset: 8),
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let client = try makeStorage(script)
    storage.setValue(client)
    let upload = try client.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    _ = try await upload.result

    #expect(script.steps.value.isEmpty)
  }

  @Test
  func resumeRetriesAStartThatFailedWithATransientStatus() async throws {
    let script = Script([
      Self.status(503), Self.created(offset: 0), Self.appended(offset: 8),
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    await #expect(throws: StorageError.self) { try await upload.start() }

    try await upload.resume()
    _ = try await upload.result

    #expect(script.steps.value.isEmpty)
  }

  @Test
  func serverErrorsFailWithoutRetry() async throws {
    let script = Script([Self.created(offset: 0), Self.status(413)])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    let error = await #expect(throws: StorageError.self) { try await upload.result }

    #expect(error?.code == nil)
    #expect(error?.serverError?.statusCode == 413)
    #expect(script.log.value.count == 2)
    #expect(try store.records().isEmpty)
  }

  @Test
  func pauseStopsAfterTheInFlightChunkAndResumeContinuesFromTheServerOffset() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0),
      { request, data in
        for await _ in gate { break }
        return try await Self.appended(offset: 8)(request, data)
      },
      Self.head(offset: 8), Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    try #require(await waitUntil { script.log.value.count >= 2 })

    await upload.pause()
    guard case .paused = await upload.status else { Issue.record("not paused"); return }
    open.yield()
    try #require(await waitUntil { await !upload.isRunning })
    #expect(script.log.value.count == 2)
    #expect(try store.record(fingerprint: upload.fingerprint)?.lastKnownOffset == 8)

    try await upload.resume()
    _ = try await upload.result

    #expect(
      script.log.value.dropFirst(2) == [
        "HEAD /storage/v1/upload/resumable/abc",
        "PATCH /storage/v1/upload/resumable/abc @8 +8",
        "PATCH /storage/v1/upload/resumable/abc @16 +4",
      ])
  }

  @Test
  func cancelTerminatesOnTheServerAndRemovesTheRecord() async throws {
    let (gate, _) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0),
      { _, _ in
        for await _ in gate {}
        throw CancellationError()
      },
      { _, _ in (HTTPResponse(status: .noContent), Data()) },
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    try #require(await waitUntil { script.log.value.count >= 2 })

    await upload.cancel()

    guard case .cancelled = await upload.status else { Issue.record("not cancelled"); return }
    #expect(script.log.value.last == "DELETE /storage/v1/upload/resumable/abc")
    #expect(try store.records().isEmpty)
    await #expect(throws: CancellationError.self) { try await upload.result }
  }

  @Test
  func cancelWhileStartCreatesTheUploadTerminatesItAndRemovesTheRecord() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      { request, data in
        for await _ in gate { break }
        return try await Self.created(offset: 0)(request, data)
      },
      { _, _ in (HTTPResponse(status: .noContent), Data()) },
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    let starting = Task { try await upload.start() }
    try #require(await waitUntil { !script.log.value.isEmpty })

    let cancelling = Task { await upload.cancel() }
    try #require(await waitUntil { await upload.status.name == "cancelled" })
    open.yield()
    await cancelling.value

    #expect(
      script.log.value == [
        "POST /storage/v1/upload/resumable", "DELETE /storage/v1/upload/resumable/abc",
      ],
      "cancel() returns only after the upload start() created is gone")
    #expect(try store.records().isEmpty)
    try await starting.value
    guard case .cancelled = await upload.status else { Issue.record("not cancelled"); return }
  }

  @Test
  func cancelWhileStartFailsKeepsTheUploadCancelled() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      { request, data in
        for await _ in gate { break }
        return try await Self.status(413)(request, data)
      }
    ])
    let upload = try makeBucket(script).resumableUpload(
      path: "video.mp4", data: Data((0..<20).map(UInt8.init)))
    let starting = Task { try await upload.start() }
    try #require(await waitUntil { !script.log.value.isEmpty })

    let cancelling = Task { await upload.cancel() }
    try #require(await waitUntil { await upload.status.name == "cancelled" })
    open.yield()
    await cancelling.value
    try await starting.value

    #expect(script.log.value == ["POST /storage/v1/upload/resumable"])
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: store.directory.path).isEmpty,
      "the sandbox copy start() made has no record, so cancel() removes it by fingerprint")
    guard case .cancelled = await upload.status else {
      Issue.record("not cancelled: \(await upload.status)")
      return
    }
  }

  @Test
  func cancelWhileStartLooksUpAnEarlierRecordRemovesItWhenTheLookupFails() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0), Self.transportFailure,
      { request, data in
        for await _ in gate { break }
        return try await Self.status(403)(request, data)
      },
      { _, _ in (HTTPResponse(status: .noContent), Data()) },
    ])
    let storage = try makeStorage(script, retryTimeout: .zero)
    let earlier = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await earlier.start()
    await #expect(throws: StorageError.self) { try await earlier.result }
    #expect(try store.records().count == 1)

    let upload = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    let starting = Task { try await upload.start() }
    try #require(await waitUntil { script.log.value.count >= 3 })
    let cancelling = Task { await upload.cancel() }
    try #require(await waitUntil { await upload.status.name == "cancelled" })
    open.yield()
    await cancelling.value
    try await starting.value

    #expect(
      script.log.value.dropFirst(2) == [
        "HEAD /storage/v1/upload/resumable/abc", "DELETE /storage/v1/upload/resumable/abc",
      ])
    #expect(try store.records().isEmpty)
  }

  @Test
  func pendingDuringCancelCleanupReturnsTheCancelledHandle() async throws {
    let (createGate, openCreate) = AsyncStream<Void>.makeStream()
    let (deleteGate, openDelete) = AsyncStream<Void>.makeStream()
    let script = Script([
      { request, data in
        for await _ in createGate { break }
        return try await Self.created(offset: 0)(request, data)
      },
      { _, _ in
        for await _ in deleteGate { break }
        return (HTTPResponse(status: .noContent), Data())
      },
    ])
    let storage = try makeStorage(script)
    let upload = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    let starting = Task { try await upload.start() }
    try #require(await waitUntil { !script.log.value.isEmpty })
    let cancelling = Task { await upload.cancel() }
    try #require(await waitUntil { await upload.status.name == "cancelled" })
    openCreate.yield()
    try #require(await waitUntil { script.log.value.count >= 2 })

    let pending = try await storage.resumableUploads.pending()

    #expect(
      pending.allSatisfy { $0 === upload },
      "no second handle takes the record while cancel() deletes it")
    openDelete.yield()
    await cancelling.value
    try await starting.value
    #expect(try store.records().isEmpty)
  }

  @Test
  func aSecondCancelReturnsOnlyAfterTheFirstCancelCleansUp() async throws {
    let (chunkGate, _) = AsyncStream<Void>.makeStream()
    let (deleteGate, openDelete) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0),
      { _, _ in
        for await _ in chunkGate {}
        throw CancellationError()
      },
      { _, _ in
        for await _ in deleteGate { break }
        return (HTTPResponse(status: .noContent), Data())
      },
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    try #require(await waitUntil { script.log.value.count >= 2 })
    let first = Task { await upload.cancel() }
    try #require(await waitUntil { script.log.value.count >= 3 })

    let secondReturned = LockIsolated(false)
    let second = Task {
      await upload.cancel()
      secondReturned.setValue(true)
    }
    try await Task.sleep(for: .milliseconds(50))

    #expect(!secondReturned.value, "the second cancel() waits while the DELETE is in flight")
    #expect(try store.records().count == 1)
    openDelete.yield()
    await first.value
    await second.value
    #expect(try store.records().isEmpty)
    #expect(script.log.value.filter { $0.hasPrefix("DELETE") }.count == 1)
  }

  @Test
  func cancelWhileResumeWaitsForThePausedChunkKeepsTheUploadCancelled() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0),
      { request, data in
        for await _ in gate { break }
        return try await Self.appended(offset: 8)(request, data)
      },
      { _, _ in (HTTPResponse(status: .noContent), Data()) },
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    try #require(await waitUntil { script.log.value.count >= 2 })
    await upload.pause()

    let resuming = Task { try await upload.resume() }
    try await Task.sleep(for: .milliseconds(50))
    let cancelling = Task { await upload.cancel() }
    try #require(await waitUntil { await upload.status.name == "cancelled" })
    open.yield()
    try await resuming.value
    await cancelling.value

    guard case .cancelled = await upload.status else {
      Issue.record("not cancelled: \(await upload.status)")
      return
    }
    #expect(await !upload.isRunning)
    #expect(script.log.value.last == "DELETE /storage/v1/upload/resumable/abc")
    #expect(try store.records().isEmpty)
  }

  @Test
  func cancelOnAPendingHandleLeavesTheUploadAnotherHandleIsResuming() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.transportFailure,
      { request, data in
        for await _ in gate { break }
        return try await Self.head(offset: 8)(request, data)
      },
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let storage = try makeStorage(script, retryTimeout: .zero)
    let upload = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }
    let other = try #require(try await storage.resumableUploads.pending().first)
    #expect(other !== upload)

    let resuming = Task { try await upload.resume() }
    try #require(await waitUntil { script.log.value.count >= 4 })
    await other.cancel()

    guard case .cancelled = await other.status else {
      Issue.record("not cancelled: \(await other.status)")
      return
    }
    #expect(!script.log.value.contains { $0.hasPrefix("DELETE") })
    #expect(try store.record(fingerprint: upload.fingerprint) != nil)
    open.yield()
    try await resuming.value
    _ = try await upload.result
    #expect(script.log.value.count == 6)
  }

  @Test
  func resumeAfterAFailedStartCreatesTheUpload() async throws {
    let script = Script([
      Self.transportFailure, Self.created(offset: 0), Self.appended(offset: 8),
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    let error = await #expect(throws: StorageError.self) { try await upload.start() }
    #expect(error?.kind == .transport)

    try await upload.resume()
    let object = try await upload.result

    #expect(object.fullPath == "bucket/video.mp4")
    #expect(script.log.value.filter { $0.hasPrefix("POST") }.count == 2)
    #expect(try store.records().isEmpty)
  }

  @Test
  func cancelWhileResumeCreatesTheUploadAgainTerminatesIt() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.transportFailure,
      { request, data in
        for await _ in gate { break }
        return try await Self.created(offset: 0)(request, data)
      },
      { _, _ in (HTTPResponse(status: .noContent), Data()) },
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    await #expect(throws: StorageError.self) { try await upload.start() }
    let resuming = Task { try await upload.resume() }
    try #require(await waitUntil { script.log.value.count >= 2 })

    let cancelling = Task { await upload.cancel() }
    try #require(await waitUntil { await upload.status.name == "cancelled" })
    open.yield()
    await cancelling.value
    try await resuming.value

    #expect(script.log.value.last == "DELETE /storage/v1/upload/resumable/abc")
    #expect(try store.records().isEmpty)
    guard case .cancelled = await upload.status else {
      Issue.record("not cancelled: \(await upload.status)")
      return
    }
  }

  @Test
  func resumeAfterAFailedStartLeavesTheUploadAnotherHandleStarted() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.transportFailure, Self.created(offset: 0),
      { request, data in
        for await _ in gate { break }
        return try await Self.appended(offset: 8)(request, data)
      },
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let storage = try makeStorage(script)
    let failed = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    await #expect(throws: StorageError.self) { try await failed.start() }
    let other = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    #expect(other !== failed)
    try await other.start()
    try #require(await waitUntil { script.log.value.count >= 3 })

    try await failed.resume()

    #expect(
      script.log.value.count == 3, "the failed handle sends nothing for an upload it does not own")
    guard case .failed = await failed.status else {
      Issue.record("not failed: \(await failed.status)")
      return
    }
    open.yield()
    _ = try await other.result
    #expect(script.log.value.filter { $0.hasPrefix("POST") }.count == 2)
  }

  @Test
  func resumeAfterTheServerRejectsTheCreationThrowsWithoutAnotherRequest() async throws {
    let script = Script([Self.status(413)])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    await #expect(throws: StorageError.self) { try await upload.start() }

    let error = await #expect(throws: StorageError.self) { try await upload.resume() }

    #expect(error?.serverError?.statusCode == 413)
    #expect(script.log.value.count == 1)
  }

  @Test
  func resultAfterResumingAFailedUploadReportsTheNewOutcome() async throws {
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.transportFailure,
      Self.head(offset: 8), Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script, retryTimeout: .zero).resumableUpload(
      path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }

    try await upload.resume()
    let statuses = upload.statusChanges()
    let object = try await upload.result

    #expect(object.fullPath == "bucket/video.mp4")
    var seen: [String] = []
    for await status in statuses {
      seen.append(status.name)
      if case .completed = status { break }
    }
    #expect(seen.last == "completed")
  }

  @Test(arguments: [false, true])
  func clearKeepsTheRecordOfAFailedUploadThatIsResuming(
    whileAnotherHandleIsPending: Bool
  ) async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.transportFailure,
      { request, data in
        for await _ in gate { break }
        return try await Self.head(offset: 8)(request, data)
      },
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let storage = try makeStorage(script, retryTimeout: .zero)
    let upload = try storage.from("bucket").resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }
    let pending = whileAnotherHandleIsPending ? try await storage.resumableUploads.pending() : []
    #expect(pending.allSatisfy { $0 !== upload })

    let resuming = Task { try await upload.resume() }
    try #require(await waitUntil { script.log.value.count >= 4 })
    try await storage.resumableUploads.clear()

    #expect(try store.record(fingerprint: upload.fingerprint) != nil)
    open.yield()
    try await resuming.value
    try #require(await waitUntil { await !upload.isRunning })
    guard case .completed = await upload.status else {
      Issue.record("not completed: \(await upload.status)")
      return
    }
    withExtendedLifetime(pending) {}
  }

  @Test
  func aSecondUploadOverTheSameStoreContinuesFromTheRecord() async throws {
    let first = Script([Self.created(offset: 0), Self.appended(offset: 8), Self.transportFailure])
    let upload = try makeBucket(first, retryTimeout: .zero).resumableUpload(
      path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    await #expect(throws: StorageError.self) { try await upload.result }

    let second = Script([
      Self.head(offset: 8), Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let relaunched = try makeBucket(second).resumableUpload(path: "video.mp4", fileURL: fileURL)
    #expect(relaunched.id == upload.id)
    try await relaunched.start()
    _ = try await relaunched.result

    #expect(second.log.value.first == "HEAD /storage/v1/upload/resumable/abc")
    #expect(try store.records().isEmpty)
  }

  @Test
  func cancellingAnObserverLeavesTheUploadRunning() async throws {
    let (gate, open) = AsyncStream<Void>.makeStream()
    let script = Script([
      Self.created(offset: 0),
      { request, data in
        for await _ in gate { break }
        return try await Self.appended(offset: 8)(request, data)
      },
      Self.appended(offset: 16), Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)
    try await upload.start()
    let observer = Task { try await upload.result }
    try #require(await waitUntil { script.log.value.count >= 2 })

    observer.cancel()
    await #expect(throws: CancellationError.self) { try await observer.value }
    open.yield()
    _ = try await upload.result

    #expect(script.log.value.count == 4)
  }

  @Test
  func dataIsSpooledIntoTheStore() async throws {
    let script = Script([Self.created(offset: 0), Self.appended(offset: 3, complete: true)])
    let upload = try makeBucket(script).resumableUpload(path: "small.bin", data: Data("abc".utf8))

    try await upload.start()
    _ = try await upload.result

    #expect(upload.totalBytes == 3)
    #expect(script.log.value.last == "PATCH /storage/v1/upload/resumable/abc @0 +3")
    #expect(try store.records().isEmpty)
  }

  @Test
  func concurrentStartsCreateOneUpload() async throws {
    let script = Script([
      { request, body in
        try await Task.sleep(for: .milliseconds(50))
        return try await Self.created(offset: 0)(request, body)
      },
      Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    async let first: Void = upload.start()
    async let second: Void = upload.start()
    _ = try await (first, second)
    _ = try await upload.result

    #expect(script.log.value.filter { $0.hasPrefix("POST") }.count == 1)
  }

  @Test
  func startTwiceIsANoOp() async throws {
    let script = Script([
      Self.created(offset: 0), Self.appended(offset: 8), Self.appended(offset: 16),
      Self.appended(offset: 20, complete: true),
    ])
    let upload = try makeBucket(script).resumableUpload(path: "video.mp4", fileURL: fileURL)

    try await upload.start()
    try await upload.start()
    _ = try await upload.result

    #expect(script.log.value.filter { $0.hasPrefix("POST") }.count == 1)
  }
}

extension ResumableUpload.Status {
  fileprivate var name: String {
    switch self {
    case .pending: "pending"
    case .uploading: "uploading"
    case .paused: "paused"
    case .completed: "completed"
    case .failed: "failed"
    case .cancelled: "cancelled"
    }
  }
}

private final class RecordingClock: Clock, Sendable {
  let base = ImmediateClock()
  let sleeps = LockIsolated<[Duration]>([])
  /// How long after its deadline each sleep ends, as after the app was suspended.
  let lateness: Duration

  init(lateness: Duration = .zero) { self.lateness = lateness }

  var now: ImmediateClock<Duration>.Instant { base.now }
  var minimumResolution: Duration { base.minimumResolution }

  func sleep(until deadline: ImmediateClock<Duration>.Instant, tolerance: Duration?) async throws {
    let duration = base.now.duration(to: deadline)
    sleeps.withValue { $0.append(duration) }
    try await base.sleep(until: deadline.advanced(by: lateness), tolerance: tolerance)
  }
}
