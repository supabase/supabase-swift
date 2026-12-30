//
//  PostgrestRequest.swift
//  PostgREST
//
//  Created by Guilherme Souza on 02/10/26.
//

import Foundation
import HTTPTypes
import Helpers
import Logging

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// The request every PostgREST call sends, held as a plain value: the typed ``_PostgrestQuery``,
/// ``_PostgrestMutation`` and ``_PostgrestRawQuery``, and the untyped ``PostgrestRequestBuilder``.
///
/// Every method on those types returns a copy with a changed request, so chaining off the same
/// value twice gives two independent requests.
///
/// > Warning: Part of the typed query API, which is experimental. Its shape may change in a minor
/// > release. Opt in with `@_spi(Experimental) import Supabase`.
///
/// Its members are not public yet. Reading a request back without sending it is planned, but the
/// shape is not settled.
public struct _PostgrestRequest: Sendable {
  var method: HTTPTypes.HTTPRequest.Method
  var relation: String
  var query: [URLQueryItem] = []

  /// Query items sent ahead of ``query`` that a later item with the same name never replaces: the
  /// arguments of a GET or HEAD `rpc` call.
  var leadingQuery: [URLQueryItem] = []

  var headerFields: HTTPFields
  var body: Data?

  /// Overrides ``PostgrestClient/Configuration/retryEnabled`` for this request when set.
  var retryEnabled: Bool?

  /// The idle timeout for this request, or `nil` for the client's.
  var timeout: Duration?

  /// Asks PostgREST to drop `null` fields from JSON responses. Applied when the request is built,
  /// because `single()` may still change the media type it has to be added to.
  var stripsNulls = false

  /// Set by `maybeSingle()`. A JSON array response with no row decodes from `null`, one row
  /// decodes from that row, and more than one row throws PostgREST's `PGRST116` error.
  var expectsAtMostOneRow = false

  /// Why a filter on this request has no wire form, set by the first such filter. A filter method
  /// cannot throw, so the failure waits here and `execute()` throws it before anything is sent.
  var invalidFilterReason: String?

  /// The SDK features used to build this request, added to its `X-Client-Info` header.
  var clientInfoFeatures: Set<ClientInfoFeature> = []

  /// Turns this request into a count-only `HEAD`, which returns no rows. A function call sent as
  /// `POST` moves its arguments to the query string, since a `HEAD` has no body.
  ///
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` when an argument of the function
  ///   call cannot be a query parameter. A `POST` would let a `VOLATILE` function write.
  mutating func makeCountOnly() throws {
    if method == .post, relation.hasPrefix("rpc/"), let body {
      leadingQuery.append(contentsOf: try PostgrestClient.headQueryArguments(forJSONObject: body))
      self.body = nil
    }
    method = .head
    expectsAtMostOneRow = false
  }

  init(
    method: HTTPTypes.HTTPRequest.Method = .get,
    relation: String,
    headerFields: HTTPFields = HTTPFields()
  ) {
    self.method = method
    self.relation = relation
    self.headerFields = headerFields
  }

  /// Adds or replaces each comma-separated preference in `value` in the `Prefer` header, and
  /// keeps the others.
  mutating func setPreference(_ value: String) {
    for preference in value.split(separator: ",") {
      let preference = preference.trimmingCharacters(in: .whitespaces)
      if !preference.isEmpty {
        headerFields.appendOrUpdate(.prefer, value: preference)
      }
    }
  }

  /// Sends the request and decodes a successful response.
  ///
  /// - Parameters:
  ///   - client: Supplies the base URL, headers, schema, access token and transport.
  ///   - decode: Turns a 2xx body into the value. It carries its own decoder, so the core never
  ///     reads ``PostgrestClient/Configuration/decoder``.
  /// - Returns: A ``PostgrestResponse`` whose `value` is the result of `decode`.
  /// - Throws: ``PostgrestError`` with kind `.invalidRequest` if the request cannot be sent,
  ///   `.server` if PostgREST returns a non-2xx status, `.transport` if the request never
  ///   completes, `.accessToken` if the access token provider fails, or `.decoding` if `decode`
  ///   throws an error that is not a ``PostgrestError``. `CancellationError` if the task is
  ///   cancelled.
  func execute<T>(
    on client: PostgrestClient,
    decode: (Data) throws -> T
  ) async throws -> PostgrestResponse<T> {
    if let invalidFilterReason {
      throw PostgrestError(kind: .invalidRequest, message: invalidFilterReason)
    }

    if stripsNulls, headerFields[.accept] == "text/csv" {
      throw PostgrestError(
        kind: .invalidRequest, message: "`.csv()` cannot be combined with `.stripNulls()`")
    }

    let configuration = client.configuration
    let request = httpRequest(for: configuration)

    let retries = retryEnabled ?? configuration.retryEnabled
    let http = HTTPClient(
      configuration: configuration.http,
      retrying: RetryRequestInterceptor(
        policy: retries ? PostgrestClient.Configuration.retryPolicy : .disabled,
        clock: client.configuration.clock),
      appending: [LoggerInterceptor(logger: configuration.logger)])

    let response: HTTPTypes.HTTPResponse
    let data: Data
    do {
      (response, data) = try await instrument(request, clock: configuration.clock) {
        try await http.send(request, body: body, timeout: timeout)
      }
    } catch let urlError as URLError {
      throw PostgrestError(
        kind: .transport, message: urlError.localizedDescription, underlyingError: urlError)
    } catch let failure as AccessTokenFailure {
      throw PostgrestError(
        kind: .accessToken,
        message: AccessTokenFailure.message,
        underlyingError: failure.underlyingError
      )
    }

    func decoded(_ response: HTTPTypes.HTTPResponse, body: Data) throws -> PostgrestResponse<T> {
      do {
        return PostgrestResponse(response, body: body, value: try decode(body))
      } catch let error as PostgrestError {
        throw error
      } catch {
        configuration.logger.debug(
          "Failed to decode type '\(T.self)' with error: \(LogRedaction.summary(of: error))")
        throw PostgrestError(
          kind: .decoding,
          message: "Failed to decode the PostgREST response as \(T.self).",
          underlyingError: error
        )
      }
    }

    guard 200..<300 ~= response.status.code else {
      throw PostgrestError.server(response, body: data)
    }
    guard expectsAtMostOneRow, let rowCount = Self.rowCount(of: data) else {
      return try decoded(response, body: data)
    }
    guard rowCount <= 1 else {
      throw Self.singularityError(rowCount: rowCount, response: response)
    }
    var single = response
    single.headerFields[.contentLength] = nil
    return try decoded(single, body: rowCount == 0 ? Data("null".utf8) : Self.onlyElement(of: data))
  }

  /// The number of elements in a JSON array body, or `nil` when the body is not a JSON array,
  /// such as the empty body of a `HEAD` request.
  private static func rowCount(of data: Data) -> Int? {
    (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [Any])?.count
  }

  /// The bytes of the only element of a one-element JSON array, unchanged, so numbers keep their
  /// precision.
  private static func onlyElement(of array: Data) -> Data {
    let bytes = array.trimmingJSONWhitespace().dropFirst().dropLast()
    return Data(bytes).trimmingJSONWhitespace()
  }

  /// The error PostgREST sends for `Accept: application/vnd.pgrst.object+json` when more than
  /// one row matches. `maybeSingle()` counts the rows itself, like supabase-js, so the request
  /// asks for the usual array and this error is built here with PostgREST's code, status and
  /// wording.
  private static func singularityError(
    rowCount: Int, response: HTTPTypes.HTTPResponse
  ) -> PostgrestError {
    var notAcceptable = response
    notAcceptable.status = .notAcceptable
    notAcceptable.headerFields[.contentLength] = nil
    notAcceptable.headerFields[.contentRange] = nil
    let body = Data(
      #"""
      {"code":"PGRST116","details":"The result contains \#(rowCount) rows",\#
      "hint":null,"message":"Cannot coerce the result to a single JSON object"}
      """#.utf8)
    return PostgrestError.server(notAcceptable, body: body)
  }

  func httpRequest(for configuration: PostgrestClient.Configuration) -> HTTPTypes.HTTPRequest {
    var fields = headerFields
    if fields[.accept] == nil {
      fields[.accept] = "application/json"
    }
    if stripsNulls {
      switch fields[.accept] {
      case "application/vnd.pgrst.object+json":
        fields[.accept] = "application/vnd.pgrst.object+json;nulls=stripped"
      case "application/json":
        fields[.accept] = "application/vnd.pgrst.array+json;nulls=stripped"
      default:
        break
      }
    }
    fields[.contentType] = "application/json"
    if let clientInfo = fields[.xClientInfo] {
      fields[.xClientInfo] = ClientInfoFeature.clientInfo(clientInfo, adding: clientInfoFeatures)
    }
    if let schema = configuration.schema {
      fields[method == .get || method == .head ? .acceptProfile : .contentProfile] = schema
    }
    return HTTPTypes.HTTPRequest(
      method: method,
      url: configuration.url.appendingPathComponent(relation).appendingQueryItems(
        leadingQuery + query),
      headerFields: fields
    )
  }
}

extension Data {
  fileprivate func trimmingJSONWhitespace() -> Data {
    let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
    guard let start = firstIndex(where: { !whitespace.contains($0) }),
      let end = lastIndex(where: { !whitespace.contains($0) })
    else { return Data() }
    return Data(self[start...end])
  }
}

extension PostgrestClient {
  func makeRequest(
    _ relation: String,
    method: HTTPTypes.HTTPRequest.Method = .get
  ) -> _PostgrestRequest {
    _PostgrestRequest(
      method: method, relation: relation,
      headerFields: PostgrestClient.Configuration.defaultHeaders.merging(
        with: configuration.headers))
  }
}

extension HTTPField.Name {
  static let acceptProfile = Self("Accept-Profile")!
  static let contentProfile = Self("Content-Profile")!
}
