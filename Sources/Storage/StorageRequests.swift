//
//  StorageRequests.swift
//  Storage
//
//  Created by Guilherme Souza on 09/10/26.
//

import Foundation
import HTTPTypes
import IssueReporting

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// One request to send: the head, an optional body, whether a non-idempotent method is still
/// safe to replay (a list is a `POST` that only reads), and whether the HTTP layer retries it at
/// all (`false` when the caller runs its own retries).
struct StorageRequest: Sendable {
  var head: HTTPRequest
  var body: HTTPBody?
  var replayable = false
  var retried = true
}

/// Builds the request for each Storage route, so every URL, header and body is spelled in one
/// place. Object paths arrive as ``ObjectKey`` values; bucket ids are encoded here for the one
/// segment they occupy.
struct StorageRequests: Sendable {
  private let base: URLComponents
  /// The base for the tus route: on hosted Supabase always the storage host, whatever
  /// `usesNewHostname` says, since the docs require the direct host for tus uploads.
  private let resumableBase: URLComponents

  /// The base URL every route is appended to.
  let url: URL

  init(url: URL) throws {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      throw StorageError(
        kind: .invalidConfiguration,
        message: "Storage client initialized with an invalid URL: \(url)")
    }
    let resumableURL = try StorageAPI.storageHost(url)
    while components.percentEncodedPath.hasSuffix("/") {
      components.percentEncodedPath.removeLast()
    }
    self.base = components
    self.url = url
    var resumable = components
    resumable.host = URLComponents(url: resumableURL, resolvingAgainstBaseURL: false)?.host
    self.resumableBase = resumable
  }

  /// The URL for `encodedPath` under the base, with `query` appended.
  func url(_ encodedPath: String, query: [URLQueryItem] = []) -> URL {
    url(encodedPath, query: query, under: base)
  }

  private func url(_ encodedPath: String, query: [URLQueryItem] = [], under base: URLComponents)
    -> URL
  {
    var components = base
    components.percentEncodedPath += "/\(encodedPath)"
    guard let url = components.url else {
      preconditionFailure("Storage built an invalid URL from \(components)")
    }
    return url.appendingQueryItems(query)
  }

  /// Resolves a URL the server returned relative to its own root, such as a signed URL, against
  /// the base, with `query` appended. The error names no part of the URL, because it carries a
  /// token.
  func resolve(_ relative: String, query: [URLQueryItem] = []) throws -> URL {
    guard let relativeComponents = URLComponents(string: relative) else {
      throw StorageError(
        kind: .decoding, message: "The server returned a signed URL that is not valid.")
    }
    var components = base
    let path = relativeComponents.percentEncodedPath
    components.percentEncodedPath += path.hasPrefix("/") ? path : "/\(path)"
    components.percentEncodedQueryItems = relativeComponents.percentEncodedQueryItems
    guard let url = components.url else {
      throw StorageError(
        kind: .decoding, message: "The server returned a signed URL that is not valid.")
    }
    return url.appendingQueryItems(query)
  }

  private func json(_ value: some Encodable) throws -> HTTPBody {
    do {
      return HTTPBody(try JSONEncoder.storage.encode(value))
    } catch {
      throw StorageError(
        kind: .invalidRequest, message: "The request body cannot be encoded as JSON.",
        underlyingError: error)
    }
  }

  /// `id` as one path segment. An empty, `.` or `..` ID would widen the route, for example
  /// `cdn/` purges the whole project, so it is refused.
  private func bucketSegment(_ id: String) throws -> String {
    guard !id.isEmpty, id != ".", id != ".." else {
      throw StorageError(
        kind: .invalidRequest, message: "A bucket ID must not be empty, '.' or '..'.")
    }
    return ObjectKey.encode(id)
  }

  private func objectPath(_ bucket: String, _ key: ObjectKey) throws -> String {
    "\(try bucketSegment(bucket))/\(key.encoded)"
  }

  func listBuckets(_ options: BucketListOptions) -> StorageRequest {
    StorageRequest(head: HTTPRequest(method: .get, url: url("bucket", query: options.queryItems)))
  }

  func bucket(_ id: String) throws -> StorageRequest {
    StorageRequest(head: HTTPRequest(method: .get, url: url("bucket/\(try bucketSegment(id))")))
  }

  func createBucket(_ parameters: some Encodable) throws -> StorageRequest {
    StorageRequest(head: HTTPRequest(method: .post, url: url("bucket")), body: try json(parameters))
  }

  func updateBucket(_ id: String, _ parameters: some Encodable) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .put, url: url("bucket/\(try bucketSegment(id))")),
      body: try json(parameters))
  }

  func emptyBucket(_ id: String) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .post, url: url("bucket/\(try bucketSegment(id))/empty")))
  }

  func deleteBucket(_ id: String) throws -> StorageRequest {
    StorageRequest(head: HTTPRequest(method: .delete, url: url("bucket/\(try bucketSegment(id))")))
  }

  func lifecycle(_ id: String, method: HTTPRequest.Method, body: HTTPBody? = nil) throws
    -> StorageRequest
  {
    StorageRequest(
      head: HTTPRequest(method: method, url: url("bucket/\(try bucketSegment(id))/lifecycle")),
      body: body)
  }

  func setLifecycle(_ id: String, _ configuration: LifecycleConfiguration) throws -> StorageRequest
  {
    try lifecycle(id, method: .put, body: try json(configuration))
  }

  /// `DELETE cdn/` purges the whole tenant, `cdn/{bucket}` one bucket, `cdn/{bucket}/{key}` one
  /// object.
  func purgeCache(bucket: String?, key: ObjectKey? = nil, transformationsOnly: Bool)
    throws -> StorageRequest
  {
    let path =
      if let bucket {
        if let key { try objectPath(bucket, key) } else { try bucketSegment(bucket) }
      } else {
        ""
      }
    return StorageRequest(
      head: HTTPRequest(
        method: .delete,
        url: url(
          "cdn/\(path)",
          query: transformationsOnly
            ? [URLQueryItem(name: "transformations", value: "true")] : [])
      ))
  }

  func analyticsBuckets(_ options: BucketListOptions) -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .get, url: url("iceberg/bucket", query: options.queryItems)))
  }

  private struct AnalyticsBucketBody: Encodable {
    let name: String
  }

  func createAnalyticsBucket(_ name: String) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .post, url: url("iceberg/bucket")),
      body: try json(AnalyticsBucketBody(name: name)))
  }

  func deleteAnalyticsBucket(_ name: String) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .delete, url: url("iceberg/bucket/\(try bucketSegment(name))")))
  }

  /// `POST` creates, `PUT` replaces. The file travels as the raw body, the same shape
  /// supabase-js uses for `ArrayBuffer` uploads; what a multipart form would carry as fields
  /// travels in headers: `Content-Type`, `Cache-Control`, and base64 JSON in `x-metadata`.
  func upload(
    method: HTTPRequest.Method, bucket: String, key: ObjectKey, body: HTTPBody,
    options: UploadOptions
  ) throws -> StorageRequest {
    var headers = try uploadHeaders(key: key, options: options)
    if method == .post, let upsert = options.upsert {
      headers[.xUpsert] = "\(upsert)"
    } else if method != .post, options.upsert == true {
      reportIssue(
        "UploadOptions.upsert has no effect on update(path:): PUT always replaces the object.")
    }
    return StorageRequest(
      head: HTTPRequest(
        method: method, url: url("object/\(try objectPath(bucket, key))"), headerFields: headers),
      body: body)
  }

  /// Upsert is decided by the token, so `options.upsert` is not sent.
  func uploadToSignedURL(
    bucket: String, key: ObjectKey, token: String, body: HTTPBody, options: UploadOptions
  ) throws -> StorageRequest {
    let headers = try uploadHeaders(key: key, options: options)
    return StorageRequest(
      head: HTTPRequest(
        method: .put,
        url: url(
          "object/upload/sign/\(try objectPath(bucket, key))",
          query: [URLQueryItem(name: "token", value: token)]),
        headerFields: headers),
      body: body)
  }

  private func uploadHeaders(key: ObjectKey, options: UploadOptions) throws
    -> HTTPFields
  {
    var headers = options.headers
    if headers[.contentType] == nil {
      headers[.contentType] =
        options.contentType ?? mimeType(forPathExtension: key.path.pathExtension)
    }
    if headers[.cacheControl] == nil {
      headers[.cacheControl] = options.cacheControl.rawValue
    }
    if let metadata = options.metadata {
      headers[.xMetadata] = try encodeMetadata(metadata)
    }
    return headers
  }

  static let tusVersion = "1.0.0"
  static let tusContentType = "application/offset+octet-stream"

  /// `POST upload/resumable`. The object's attributes travel in `Upload-Metadata` as
  /// `key base64(value)` pairs, the form storage-api reads them in; `cacheControl` is the
  /// `max-age` seconds alone, as the server rebuilds the header from it.
  func tusCreate(
    bucket: String, key: ObjectKey, length: Int64, options: UploadOptions, firstChunk: Data?
  ) throws -> StorageRequest {
    var headers = options.headers
    headers[.tusResumable] = Self.tusVersion
    headers[.uploadLength] = "\(length)"
    headers[.uploadMetadata] = try tusMetadata(bucket: bucket, key: key, options: options)
    if let upsert = options.upsert {
      headers[.xUpsert] = "\(upsert)"
    }
    if firstChunk != nil {
      headers[.contentType] = Self.tusContentType
    }
    return StorageRequest(
      head: HTTPRequest(
        method: .post, url: url("upload/resumable", under: resumableBase), headerFields: headers),
      body: firstChunk.map { HTTPBody($0) })
  }

  func tusOffset(of uploadURL: URL, upsert: Bool?) -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(
        method: .head, url: uploadURL, headerFields: tusFollowUpHeaders(upsert: upsert)))
  }

  func tusAppend(_ chunk: HTTPBody, at offset: Int64, to uploadURL: URL, upsert: Bool?)
    -> StorageRequest
  {
    var headers = tusFollowUpHeaders(upsert: upsert)
    headers[.contentType] = Self.tusContentType
    headers[.uploadOffset] = "\(offset)"
    return StorageRequest(
      head: HTTPRequest(method: .patch, url: uploadURL, headerFields: headers), body: chunk)
  }

  func tusTerminate(_ uploadURL: URL, upsert: Bool?) -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(
        method: .delete, url: uploadURL, headerFields: tusFollowUpHeaders(upsert: upsert)))
  }

  /// Storage checks `x-upsert` on every tus request, not only on creation: a `PATCH` or `DELETE`
  /// without it over an existing object answers `409 The resource already exists`. Each one
  /// sends the same value as ``tusCreate(bucket:key:length:options:firstChunk:)``.
  private func tusFollowUpHeaders(upsert: Bool?) -> HTTPFields {
    var headers: HTTPFields = [.tusResumable: Self.tusVersion]
    if let upsert {
      headers[.xUpsert] = "\(upsert)"
    }
    return headers
  }

  /// The upload URL for the resolved `Location` of a tus creation: its path and query on the
  /// origin of the tus endpoint, or `nil` when the path is not an upload under
  /// `upload/resumable/`.
  ///
  /// The origin is replaced rather than checked, since storage-api builds `Location` from
  /// `X-Forwarded-Host`, and the hosted gateway sets that to the project host when the request
  /// came in on a custom domain. So the access token never goes to a host the client was not
  /// configured with.
  func tusUploadURL(location: URL) -> URL? {
    guard let source = URLComponents(url: location, resolvingAgainstBaseURL: true) else {
      return nil
    }
    var components = resumableBase
    components.percentEncodedPath = source.percentEncodedPath
    components.percentEncodedQuery = source.percentEncodedQuery
    guard let url = components.url, isTusUploadURL(url) else { return nil }
    return url
  }

  /// Whether `url` is an upload under the tus endpoint, on its scheme, host and port. The
  /// project host counts as the storage host, as ``StorageAPI/storageHost(_:)`` maps it.
  func isTusUploadURL(_ url: URL) -> Bool {
    guard let canonical = try? StorageAPI.storageHost(url),
      let components = URLComponents(url: canonical, resolvingAgainstBaseURL: false),
      components.user == nil, components.password == nil,
      components.scheme?.lowercased() == resumableBase.scheme?.lowercased(),
      components.host?.lowercased() == resumableBase.host?.lowercased(),
      Self.effectivePort(of: components) == Self.effectivePort(of: resumableBase)
    else { return false }
    let prefix = resumableBase.percentEncodedPath + "/upload/resumable/"
    return components.percentEncodedPath.hasPrefix(prefix)
      && components.percentEncodedPath.count > prefix.count
      && !components.path.split(separator: "/").contains { $0 == "." || $0 == ".." }
  }

  private static func effectivePort(of components: URLComponents) -> Int? {
    components.port ?? ["http": 80, "https": 443][components.scheme?.lowercased() ?? ""]
  }

  private func tusMetadata(bucket: String, key: ObjectKey, options: UploadOptions) throws
    -> String
  {
    var entries = [
      ("bucketName", bucket),
      ("objectName", key.path),
      ("contentType", options.contentType ?? mimeType(forPathExtension: key.path.pathExtension)),
    ]
    if let seconds = options.cacheControl.maxAgeSeconds {
      entries.append(("cacheControl", seconds))
    }
    if let metadata = options.metadata {
      entries.append(("metadata", try encodeMetadataJSON(metadata)))
    }
    return
      entries
      .map { "\($0.0) \(Data($0.1.utf8).base64EncodedString())" }
      .joined(separator: ",")
  }

  func createSignedUploadURL(bucket: String, key: ObjectKey, upsert: Bool) throws -> StorageRequest
  {
    var headers = HTTPFields()
    if upsert {
      headers[.xUpsert] = "true"
    }
    return StorageRequest(
      head: HTTPRequest(
        method: .post, url: url("object/upload/sign/\(try objectPath(bucket, key))"),
        headerFields: headers))
  }

  private struct MoveOrCopyBody: Encodable {
    struct Metadata: Encodable {
      let cacheControl: String?
      let mimetype: String?
    }

    let bucketID: String
    let sourceKey: String
    let destinationKey: String
    let destinationBucket: String?
    let sourceVersionID: String?
    var copyMetadata: Bool?
    var metadata: Metadata?

    enum CodingKeys: String, CodingKey {
      case bucketID = "bucketId"
      case sourceKey
      case destinationKey
      case destinationBucket
      case sourceVersionID = "sourceVersionId"
      case copyMetadata
      case metadata
    }
  }

  func move(
    bucket: String, source: ObjectKey, destination: ObjectKey, destinationBucket: String?,
    sourceVersionID: String?
  ) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .post, url: url("object/move")),
      body: try json(
        MoveOrCopyBody(
          bucketID: bucket, sourceKey: source.path, destinationKey: destination.path,
          destinationBucket: destinationBucket, sourceVersionID: sourceVersionID)))
  }

  /// User metadata and upsert travel in headers, as on upload; the system metadata override in
  /// the body.
  func copy(
    bucket: String, source: ObjectKey, destination: ObjectKey, destinationBucket: String?,
    sourceVersionID: String?, options: CopyOptions
  ) throws -> StorageRequest {
    var body = MoveOrCopyBody(
      bucketID: bucket, sourceKey: source.path, destinationKey: destination.path,
      destinationBucket: destinationBucket, sourceVersionID: sourceVersionID)
    if !options.copyMetadata {
      body.copyMetadata = false
    }
    if options.cacheControl != nil || options.contentType != nil {
      body.metadata = MoveOrCopyBody.Metadata(
        cacheControl: options.cacheControl?.rawValue, mimetype: options.contentType)
    }
    var headers = HTTPFields()
    if options.upsert {
      headers[.xUpsert] = "true"
    }
    if let metadata = options.metadata {
      headers[.xMetadata] = try encodeMetadata(metadata)
    }
    return StorageRequest(
      head: HTTPRequest(method: .post, url: url("object/copy"), headerFields: headers),
      body: try json(body))
  }

  private struct SignBody: Encodable {
    let expiresIn: Int
    let transform: ImageTransform.Body?
    let versionID: String?

    enum CodingKeys: String, CodingKey {
      case expiresIn
      case transform
      case versionID = "versionId"
    }
  }

  func sign(
    bucket: String, key: ObjectKey, expiresIn: Int, transform: ImageTransform?, versionID: String?
  ) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .post, url: url("object/sign/\(try objectPath(bucket, key))")),
      body: try json(
        SignBody(
          expiresIn: expiresIn, transform: transform?.isEmpty == false ? transform?.body : nil,
          versionID: versionID)))
  }

  private struct SignManyBody: Encodable {
    let expiresIn: Int
    let paths: [String]
  }

  func sign(bucket: String, keys: [ObjectKey], expiresIn: Int) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .post, url: url("object/sign/\(try bucketSegment(bucket))")),
      body: try json(SignManyBody(expiresIn: expiresIn, paths: keys.map(\.path))))
  }

  private struct RemoveBody<Prefix: Encodable>: Encodable {
    let prefixes: [Prefix]
  }

  private struct VersionPrefix: Encodable {
    let path: String
    let versionID: String

    enum CodingKeys: String, CodingKey {
      case path
      case versionID = "versionId"
    }
  }

  func remove(bucket: String, keys: [ObjectKey]) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(method: .delete, url: url("object/\(try bucketSegment(bucket))")),
      body: try json(RemoveBody(prefixes: keys.map(\.path))))
  }

  func remove(bucket: String, versions: [(key: ObjectKey, versionID: String)]) throws
    -> StorageRequest
  {
    StorageRequest(
      head: HTTPRequest(method: .delete, url: url("object/\(try bucketSegment(bucket))")),
      body: try json(
        RemoveBody(
          prefixes: versions.map { VersionPrefix(path: $0.key.path, versionID: $0.versionID) })))
  }

  private struct SortBody: Encodable {
    let column: String
    let order: SortOrder?
  }

  private struct ListBody: Encodable {
    let prefix: String
    let limit: Int?
    let offset: Int?
    let sortBy: SortBody?
    let search: String?
    let exactMatch: Bool?
    let noncurrentVersions: String?
    let deleteMarkers: String?
  }

  /// Leaves out the fields the caller left `nil`, so Storage applies its own defaults. Storage
  /// rejects a `sortBy` without a column, so an order alone goes with the `name` column.
  func list(bucket: String, prefix: ObjectKey, options: ListOptions) throws -> StorageRequest {
    let sortBy =
      options.sortBy == nil && options.order == nil
      ? nil : SortBody(column: (options.sortBy ?? .name).rawValue, order: options.order)
    let body = ListBody(
      prefix: prefix.path,
      limit: options.limit,
      offset: options.offset,
      sortBy: sortBy,
      search: options.search,
      exactMatch: options.exactMatch,
      noncurrentVersions: options.versions?.rawValue,
      deleteMarkers: options.deleteMarkers?.rawValue)
    return StorageRequest(
      head: HTTPRequest(method: .post, url: url("object/list/\(try bucketSegment(bucket))")),
      body: try json(body), replayable: true)
  }

  private struct ListV2Body: Encodable {
    let prefix: String
    let limit: Int?
    let cursor: String?
    let withDelimiter: Bool?
    let sortBy: SortBody?
    let exactMatch: Bool?
    let noncurrentVersions: String?
    let deleteMarkers: String?

    enum CodingKeys: String, CodingKey {
      case prefix, limit, cursor, sortBy, exactMatch, noncurrentVersions, deleteMarkers
      case withDelimiter = "with_delimiter"
    }
  }

  /// The cursor locks the sort and filters server-side, so every page sends the same options.
  func objects(bucket: String, prefix: ObjectKey, options: ObjectListingOptions, cursor: String?)
    throws -> StorageRequest
  {
    let sortBy =
      options.sortBy == nil && options.order == nil
      ? nil
      : SortBody(
        column: (options.sortBy ?? .name).rawValue, order: options.order ?? .ascending)
    let body = ListV2Body(
      prefix: prefix.path,
      limit: options.pageSize,
      cursor: cursor,
      withDelimiter: options.delimited,
      sortBy: sortBy,
      exactMatch: options.exactMatch,
      noncurrentVersions: options.versions?.rawValue,
      deleteMarkers: options.deleteMarkers?.rawValue)
    return StorageRequest(
      head: HTTPRequest(method: .post, url: url("object/list-v2/\(try bucketSegment(bucket))")),
      body: try json(body), replayable: true)
  }

  /// A transform routes to `render/image/authenticated`; the plain object route otherwise.
  func download(bucket: String, key: ObjectKey, options: DownloadOptions) throws -> StorageRequest {
    let transform = options.transform?.queryItems ?? []
    let route = transform.isEmpty ? "object" : "render/image/authenticated"
    var query = transform
    if let versionID = options.versionID {
      query.append(URLQueryItem(name: "versionId", value: versionID))
    }
    if let cacheNonce = options.cacheNonce {
      query.append(URLQueryItem(name: "cacheNonce", value: cacheNonce))
    }
    var headers = HTTPFields()
    if let range = options.range {
      headers[.range] = "bytes=\(range.lowerBound)-\(range.upperBound)"
    }
    return StorageRequest(
      head: HTTPRequest(
        method: .get, url: url("\(route)/\(try objectPath(bucket, key))", query: query),
        headerFields: headers.merging(with: options.headers)))
  }

  func info(bucket: String, key: ObjectKey, versionID: String?) throws -> StorageRequest {
    StorageRequest(
      head: HTTPRequest(
        method: .get,
        url: url(
          "object/info/\(try objectPath(bucket, key))",
          query: versionID.map { [URLQueryItem(name: "versionId", value: $0)] } ?? [])))
  }

  /// A transform routes to `render/image/public`; the plain public object route otherwise.
  func publicURL(bucket: String, key: ObjectKey, transform: [URLQueryItem], query: [URLQueryItem])
    -> URL
  {
    let route = transform.isEmpty ? "object" : "render/image"
    return url(
      "\(route)/public/\(ObjectKey.encode(bucket))/\(key.encoded)", query: query + transform)
  }
}

/// The body Storage returns for an upload, a signed-URL upload and a copy: the full key, and
/// the object id except after a signed-URL upload.
struct UploadResponse: Decodable {
  let key: String
  let id: String?

  enum CodingKeys: String, CodingKey {
    case key = "Key"
    case id = "Id"
  }
}

extension HTTPField.Name {
  static let xMetadata = Self("x-metadata")!
  static let xUpsert = Self("x-upsert")!

  static let tusResumable = Self("Tus-Resumable")!
  static let tusComplete = Self("Tus-Complete")!
  static let uploadLength = Self("Upload-Length")!
  static let uploadMetadata = Self("Upload-Metadata")!
  static let uploadOffset = Self("Upload-Offset")!
  static let uploadExpires = Self("Upload-Expires")!
}
