//
//  StorageIntegrationHelpers.swift
//
//
//  Created by Guilherme Souza on 13/10/26.
//

import ConcurrencyExtras
import Foundation
import Helpers
import Storage
import Testing

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

enum StorageIntegration {
  static let url = URL(string: "\(DotEnv.supabaseURL)/storage/v1")!

  static func client(
    headers: HTTPFields = [.authorization: "Bearer \(DotEnv.supabaseSecretKey)"],
    middlewares: [any ClientMiddleware] = []
  ) throws -> StorageClient {
    try StorageClient(
      configuration: StorageClient.Configuration(
        url: url,
        headers: headers,
        http: HTTPClientConfiguration(middlewares: middlewares)
      ))
  }

  static let hasTestFeatures = ProcessInfo.processInfo.environment["STORAGE_TEST_FEATURES"] != nil

  struct ForwardedPurge: Decodable, Equatable {
    struct Body: Decodable, Equatable {
      var type: String
      var bucketID: String?
      var objectName: String?

      enum CodingKeys: String, CodingKey {
        case type
        case bucketID = "bucketId"
        case objectName
      }
    }
    var path: String
    var body: Body
  }

  static func forwardedPurges() async throws -> [ForwardedPurge] {
    let (data, _) = try await fetch(URL(string: "http://127.0.0.1:54329/requests")!)
    return try JSONDecoder().decode([ForwardedPurge].self, from: data)
  }

  static func clearForwardedPurges() async throws {
    var request = URLRequest(url: URL(string: "http://127.0.0.1:54329/requests")!)
    request.httpMethod = "DELETE"
    _ = try await URLSession.shared.data(for: request)
  }

  static let admin = try! client()

  static func newBucket(
    _ prefix: String, options: CreateBucketOptions = CreateBucketOptions(isPublic: true)
  ) async throws -> String {
    await finishPendingDrops()
    let name = "\(prefix)-\(UUID().uuidString.lowercased())"
    _ = try await admin.createBucket(name, options: options)
    return name
  }

  /// Drops still running from earlier tests.
  ///
  /// Storage's file backend removes empty folders up to its root after each delete, without a
  /// lock against uploads. When a drop deletes the last object on the stack while another test
  /// uploads, the upload's `mkdir` loses its parent and fails with "no such file or directory".
  /// So each new bucket waits for earlier drops to finish.
  private static let pendingDrops = LockIsolated<[Task<Void, Never>]>([])

  static func finishPendingDrops() async {
    let drops = pendingDrops.withValue { drops in
      defer { drops = [] }
      return drops
    }
    for drop in drops { await drop.value }
  }

  static func dropBucket(_ name: String) {
    let drop = Task {
      try? await admin.emptyBucket(name)
      try? await admin.deleteBucket(name)
    }
    pendingDrops.withValue { $0.append(drop) }
  }

  static func fixtureURL(_ name: String) -> URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .appendingPathComponent("Fixtures/Upload")
      .appendingPathComponent(name)
  }

  static func storageError(
    _ body: () async throws -> Void, sourceLocation: SourceLocation = #_sourceLocation
  ) async -> StorageError? {
    do {
      try await body()
      Issue.record("Expected a StorageError", sourceLocation: sourceLocation)
    } catch let error as StorageError {
      return error
    } catch {
      Issue.record("Unexpected error \(error)", sourceLocation: sourceLocation)
    }
    return nil
  }

  static func fetch(_ url: URL) async throws -> (Data, HTTPURLResponse) {
    let (data, response) = try await URLSession.shared.data(from: url)
    return (data, try #require(response as? HTTPURLResponse))
  }
}

extension String {
  /// The key as it appears in the path of a signed URL. Storage returns the raw key with only `?`
  /// encoded (supabase/storage#1793), and `URLComponents` encodes what a path cannot hold.
  var signedURLEncodedKey: String {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~!$&'()*+,;=:@")
    return split(separator: "/", omittingEmptySubsequences: false)
      .map { $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
      .joined(separator: "/")
  }
}
