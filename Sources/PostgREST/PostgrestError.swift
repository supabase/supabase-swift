//
//  PostgrestError.swift
//
//
//  Created by Guilherme Souza on 27/01/24.
//

import Foundation
import HTTPTypes

/// An error thrown by the PostgREST client.
///
/// Check ``kind`` to learn what failed. For ``Kind-swift.struct/server``, ``code`` holds the
/// PostgreSQL or PostgREST error code, ``serverError`` holds the rest of the body PostgREST
/// returned (`message`, `details`, `hint`), and ``response`` holds the status, headers and
/// request id.
///
/// ```swift
/// do {
///   try await supabase.from("todos").insert(todo).execute()
/// } catch PostgrestError.Code.uniqueViolation {
///   showDuplicate()
/// } catch let error as PostgrestError where error.code == .foreignKeyViolation {
///   showMissingParent(error.serverError?.details)
/// }
/// ```
public struct PostgrestError: SupabaseError {
  /// What failed. Compare against the static members and keep a fallback branch.
  public struct Kind: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
    /// The kind as a string, such as `"server"`.
    public let rawValue: String

    /// Creates a kind from a raw string value.
    public init(rawValue: String) {
      self.rawValue = rawValue
    }

    /// Creates a kind from a string literal.
    public init(stringLiteral value: String) {
      self.init(rawValue: value)
    }

    /// PostgREST answered with a non-2xx status. Branch on ``PostgrestError/code`` for the
    /// PostgreSQL or PostgREST error code and on ``PostgrestError/response`` for the status
    /// code; ``PostgrestError/serverError`` is `nil` when the body was not a PostgREST error
    /// payload.
    public static let server: Kind = "server"
    /// No response arrived, so whether the database applied the request is unknown. Retry reads
    /// freely; before retrying a write, check that it was not applied.
    /// ``PostgrestError/underlyingError`` is usually a `URLError`.
    public static let transport: Kind = "transport"
    /// PostgREST answered 2xx but the body could not be used: the rows did not decode as the
    /// requested type, or a `count(_:)` reply had no `Content-Range`. Nothing to retry; fix the
    /// model or report it. ``PostgrestError/underlyingError`` is the `DecodingError` when there
    /// was one.
    public static let decoding: Kind = "decoding"
    /// The SDK refused to send the request, e.g. RPC params that are not a JSON object for a
    /// `GET`, or two incompatible transforms on one query. Fix the call. No request was sent.
    public static let invalidRequest: Kind = "invalidRequest"
    /// The access token provider threw, so the request could not be authenticated and was not
    /// sent. The provider is an `AccessTokenMiddleware` in
    /// ``PostgrestClient/Configuration/http``, or `SupabaseClient`'s Auth session.
    /// ``PostgrestError/underlyingError`` is the provider's error, for example an Auth refresh
    /// failure.
    public static let accessToken: Kind = "accessToken"
    /// ``PostgrestClient/init(configuration:)`` refused the configuration: its URL has no scheme
    /// or no host. Fix the configuration. No client was created.
    public static let invalidConfiguration: Kind = "invalidConfiguration"
  }

  /// A PostgreSQL `SQLSTATE` or a PostgREST `PGRST` code, as PostgREST sends it in the `code`
  /// field of an error body.
  ///
  /// The static members name common PostgreSQL codes and common PostgREST `PGRST` codes, such
  /// as ``notExactlyOneRow`` for `PGRST116`. Any other code round-trips through ``rawValue``, so
  /// compare it with a string literal and keep a fallback branch. The full lists are the
  /// PostgreSQL "Error Codes" appendix and the PostgREST "Errors" reference.
  public struct Code: RawRepresentable, Hashable, Sendable, ExpressibleByStringLiteral {
    /// The code as PostgREST sends it, such as `"23505"`.
    public let rawValue: String

    /// Creates a code from the value PostgREST sends.
    public init(rawValue: String) {
      self.rawValue = rawValue
    }

    /// Creates a code from a string literal.
    public init(stringLiteral value: String) {
      self.init(rawValue: value)
    }

    /// `23505`: a row with the same value in a unique column or primary key already exists.
    public static let uniqueViolation: Code = "23505"
    /// `23503`: the row references a row that does not exist, or is still referenced.
    public static let foreignKeyViolation: Code = "23503"
    /// `23502`: a `NOT NULL` column got `NULL`.
    public static let notNullViolation: Code = "23502"
    /// `23514`: a `CHECK` constraint rejected the row.
    public static let checkViolation: Code = "23514"
    /// `22P02`: a value is not valid input for its column type, such as text for a `uuid`.
    public static let invalidTextRepresentation: Code = "22P02"
    /// `42501`: the role lacks a privilege, or a row level security policy rejected the row.
    public static let insufficientPrivilege: Code = "42501"
    /// `42P01`: the table or view does not exist.
    public static let undefinedTable: Code = "42P01"
    /// `42703`: the column does not exist.
    public static let undefinedColumn: Code = "42703"
    /// `42883`: no function matches the name and argument types.
    public static let undefinedFunction: Code = "42883"
    /// `40001`: a serializable transaction could not complete. Retry it.
    public static let serializationFailure: Code = "40001"
    /// `40P01`: the transaction was chosen as a deadlock victim. Retry it.
    public static let deadlockDetected: Code = "40P01"
    /// `57014`: the statement was canceled, for example by `statement_timeout`.
    public static let queryCanceled: Code = "57014"
    /// `P0001`: a PL/pgSQL `RAISE EXCEPTION` without its own `ERRCODE`.
    public static let raiseException: Code = "P0001"

    /// `PGRST003`: the request timed out while it waited for a database connection. Retry it.
    public static let connectionPoolTimeout: Code = "PGRST003"
    /// `PGRST100`: PostgREST could not parse a query string parameter, such as a filter or an
    /// order.
    public static let invalidQueryParameter: Code = "PGRST100"
    /// `PGRST102`: the request body is not valid, for example empty or malformed JSON.
    public static let invalidRequestBody: Code = "PGRST102"
    /// `PGRST103`: the requested range is not valid, for example an offset past the last row.
    public static let invalidRange: Code = "PGRST103"
    /// `PGRST116`: a request for a single object got no row or more than one row, for example
    /// from ``PostgrestRequestBuilder/single()``.
    public static let notExactlyOneRow: Code = "PGRST116"
    /// `PGRST124`: the request would change more rows than the `max-affected` preference
    /// allows, so it changed none.
    public static let maxAffectedExceeded: Code = "PGRST124"
    /// `PGRST200`: the schema cache has no relationship between the tables of an embedding.
    /// The relationship does not exist, or the schema cache is stale.
    public static let relationshipNotFound: Code = "PGRST200"
    /// `PGRST201`: more than one relationship matches an embedding. Name the one to use, as the
    /// error's hint shows.
    public static let ambiguousEmbedding: Code = "PGRST201"
    /// `PGRST202`: the schema cache has no function with this name and these arguments. Compare
    /// ``undefinedFunction``, which PostgreSQL sends.
    public static let functionNotFound: Code = "PGRST202"
    /// `PGRST203`: more than one overloaded function matches the call.
    public static let ambiguousFunction: Code = "PGRST203"
    /// `PGRST204`: the schema cache has no column with this name. Compare ``undefinedColumn``,
    /// which PostgreSQL sends.
    public static let columnNotFound: Code = "PGRST204"
    /// `PGRST205`: the schema cache has no table or view with this name. Compare
    /// ``undefinedTable``, which PostgreSQL sends.
    public static let tableNotFound: Code = "PGRST205"
    /// `PGRST301`: the JWT could not be decoded, or it is not valid.
    public static let invalidJWT: Code = "PGRST301"
    /// `PGRST302`: the request has no JWT, and the server allows no anonymous role.
    public static let anonymousAccessDisabled: Code = "PGRST302"
    /// `PGRST303`: the JWT claims failed validation, for example because the JWT expired.
    public static let invalidJWTClaims: Code = "PGRST303"
  }

  /// The error body PostgREST returns for a rejected request, without its code, which is
  /// ``PostgrestError/code``.
  public struct ServerError: Hashable, Sendable {
    /// The human-readable message.
    public var message: String
    /// Additional detail, as returned by PostgREST in the `details` field.
    public var details: String?
    /// A hint on how to fix the problem, when PostgREST sends one.
    public var hint: String?

    /// Creates the body of a server error.
    ///
    /// - Parameters:
    ///   - message: The human-readable message.
    ///   - details: Additional detail. Defaults to `nil`.
    ///   - hint: A hint on how to fix the problem. Defaults to `nil`.
    public init(message: String, details: String? = nil, hint: String? = nil) {
      self.message = message
      self.details = details
      self.hint = hint
    }
  }

  /// What failed.
  public var kind: Kind
  /// A human-readable description of the failure.
  public var message: String
  /// The PostgreSQL or PostgREST error code, such as ``Code-swift.struct/uniqueViolation`` or
  /// ``Code-swift.struct/notExactlyOneRow``. `nil` when the server sent none.
  public var code: Code?
  /// The decoded error body. Set when ``kind`` is ``Kind-swift.struct/server`` and the body was
  /// a PostgREST error payload; `nil` otherwise.
  public var serverError: ServerError?
  /// The HTTP response PostgREST returned. Set when ``kind`` is ``Kind-swift.struct/server``;
  /// `nil` otherwise.
  public var response: HTTPErrorResponse?
  /// The error that caused this one, such as a `URLError` or a `DecodingError`. `nil` when there
  /// is none.
  public var underlyingError: (any Error)?

  /// Creates an error.
  ///
  /// - Parameters:
  ///   - kind: What failed.
  ///   - message: A human-readable description of the failure.
  ///   - code: The PostgreSQL or PostgREST error code. Defaults to `nil`.
  ///   - serverError: The decoded error body. Defaults to `nil`.
  ///   - response: The HTTP response PostgREST returned. Defaults to `nil`.
  ///   - underlyingError: The error that caused this one. Defaults to `nil`.
  public init(
    kind: Kind,
    message: String,
    code: Code? = nil,
    serverError: ServerError? = nil,
    response: HTTPErrorResponse? = nil,
    underlyingError: (any Error)? = nil
  ) {
    self.kind = kind
    self.message = message
    self.code = code
    self.serverError = serverError
    self.response = response
    self.underlyingError = underlyingError
  }

  /// A one-line text form of the error: its kind and message, then the response status and the
  /// code when it has them.
  public var description: String {
    formattedDescription(kind: kind.rawValue, code: code?.rawValue)
  }
}

extension PostgrestError.Kind {
  /// Matches a ``PostgrestError`` of this ``PostgrestError/kind``, so a `catch` clause can name
  /// the kind directly.
  ///
  /// ```swift
  /// do {
  ///   try await supabase.from("todos").select().execute()
  /// } catch PostgrestError.Kind.transport {
  ///   showOfflineBanner()
  /// }
  /// ```
  public static func ~= (kind: PostgrestError.Kind, error: any Error) -> Bool {
    (error as? PostgrestError)?.kind == kind
  }
}

extension PostgrestError.Code {
  /// Matches a ``PostgrestError`` with this ``PostgrestError/code``, so a `catch` clause can name
  /// the code directly.
  ///
  /// ```swift
  /// do {
  ///   try await supabase.from("todos").insert(todo).execute()
  /// } catch PostgrestError.Code.uniqueViolation {
  ///   showDuplicate()
  /// }
  /// ```
  public static func ~= (code: PostgrestError.Code, error: any Error) -> Bool {
    (error as? PostgrestError)?.code == code
  }
}

extension PostgrestError {
  /// The error for a non-2xx response: the decoded body when it is a PostgREST error payload, or
  /// the status alone.
  static func server(_ response: HTTPResponse, body: Data) -> PostgrestError {
    let errorResponse = HTTPErrorResponse(response, body: body)
    guard let decoded = try? JSONDecoder().decode(Body.self, from: body) else {
      return PostgrestError(
        kind: .server,
        message: "Unexpected response with status code \(response.status.code).",
        response: errorResponse
      )
    }
    return PostgrestError(
      kind: .server,
      message: decoded.serverError.message,
      code: decoded.code,
      serverError: decoded.serverError,
      response: errorResponse
    )
  }

  /// A decoded PostgREST error body: the code goes to ``PostgrestError/code`` and the rest to
  /// ``PostgrestError/ServerError``.
  struct Body: Decodable {
    var code: Code?
    var serverError: ServerError

    private enum CodingKeys: String, CodingKey {
      case code, message, details, hint
    }

    init(from decoder: any Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      code = try container.decodeIfPresent(String.self, forKey: .code).map(Code.init(rawValue:))
      let details: String?
      switch try container.decodeIfPresent(JSONValue.self, forKey: .details) {
      case nil, .null:
        details = nil
      case .string(let text):
        details = text
      case let structured?:
        // Not always a string: an ambiguous embed (`PGRST201`) sends an array of candidate
        // relationships. Kept as JSON text so the field stays a `String` and nothing is dropped.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        details = String(decoding: try encoder.encode(structured), as: UTF8.self)
      }
      serverError = ServerError(
        message: try container.decode(String.self, forKey: .message),
        details: details,
        hint: try container.decodeIfPresent(String.self, forKey: .hint))
    }
  }
}

extension JSONEncoder {
  /// Encodes a request body as JSON.
  ///
  /// - Throws: ``PostgrestError`` with kind ``PostgrestError/Kind-swift.struct/invalidRequest``
  ///   when `value` does not encode. Nothing is sent.
  func encodeRequestBody(_ value: some Encodable) throws -> Data {
    do {
      return try encode(value)
    } catch {
      throw PostgrestError(
        kind: .invalidRequest, message: "The request body cannot be encoded as JSON.",
        underlyingError: error)
    }
  }
}
