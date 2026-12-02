import Foundation
import Helpers
import TestHelpers
import Testing

@_spi(Testing) @testable import Auth
@_spi(Experimental) @testable import Storage
@_spi(Experimental) @_spi(Testing) @testable import Supabase

/// Resumable upload records belong to the signed-in user: they carry the user's ID, and sign-out
/// removes them.
@Suite
struct SupabaseClientResumableTests {
  private let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent(UUID().uuidString)

  private func makeClient() throws -> SupabaseClient {
    var storage = SupabaseClient.Configuration.Storage()
    storage.resumable = ResumableUploadConfiguration(directory: directory)
    return try SupabaseClient(
      supabaseURL: URL(string: "https://project-ref.supabase.co")!,
      supabaseKey: "PUBLISHABLE_KEY",
      configuration: SupabaseClient.Configuration(
        auth: .init(storage: InMemoryAuthStorage(), autoRefresh: .manual),
        storage: storage
      )
    )
  }

  private func saveRecord(_ digit: Character, owner: String?, client: SupabaseClient) throws {
    let store = ResumableStore(directory: directory)
    let fingerprint = Fingerprint(rawValue: String(repeating: digit, count: 64))!
    let source = try store.prepare(data: Data(repeating: 1, count: 4), fingerprint: fingerprint)
    let uploadURL = client.storage.configuration.url
      .appendingPathComponent("upload/resumable/\(fingerprint.rawValue)")
    try store.save(
      ResumableUploadRecord(
        fingerprint: fingerprint, bucketID: "bucket", path: "a.txt", totalBytes: 4,
        source: source, sourceModificationDate: .distantPast, uploadURL: uploadURL,
        createdAt: Date(), expiresAt: .distantFuture, lastKnownOffset: 0, chunkSize: 4,
        upsert: nil, contentType: nil, cacheControl: "max-age=1", metadata: nil, owner: owner))
  }

  @Test
  func theOwnerIsTheSignedInUser() async throws {
    let client = try makeClient()
    #expect(client.storage.configuration.resumableOwner() == nil)

    let session = Session.stub(accessToken: "user-token")
    try await client.auth.dependencies.sessionStore.commit(.signedIn(session, event: .signedIn))

    #expect(client.storage.configuration.resumableOwner() == session.user.id.uuidString)
  }

  @Test
  func signOutRemovesTheRecords() async throws {
    let client = try makeClient()
    try saveRecord("a", owner: "alice", client: client)
    try saveRecord("b", owner: nil, client: client)

    await client.handleTokenChanged(event: .signedOut, session: nil)

    #expect(try ResumableStore(directory: directory).records().isEmpty)
  }

  @Test
  func otherEventsKeepTheRecords() async throws {
    let client = try makeClient()
    try saveRecord("a", owner: "alice", client: client)

    await client.handleTokenChanged(event: .tokenRefreshed, session: .stub(accessToken: "t"))

    #expect(try ResumableStore(directory: directory).records().count == 1)
  }
}
