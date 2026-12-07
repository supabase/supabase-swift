//
//  Realtime+V2Names.swift
//  Realtime
//

// v2 names, kept as unavailable stubs so the compiler offers a fix-it. Remove them in v4.

/// Unavailable. Renamed ``RealtimeClient`` in v3.
@available(*, unavailable, renamed: "RealtimeClient")
public typealias RealtimeClientV2 = RealtimeClient

/// Unavailable. Renamed ``RealtimeChannel`` in v3.
@available(*, unavailable, renamed: "RealtimeChannel")
public typealias RealtimeChannelV2 = RealtimeChannel

/// Unavailable. Use ``PostgresChange`` and check its ``PostgresChange/kind``.
@available(*, unavailable, message: "Use PostgresChange and check its kind")
public typealias AnyAction = PostgresChange

/// Unavailable. Use ``PostgresChange`` and check its ``PostgresChange/kind``.
@available(*, unavailable, message: "Use PostgresChange and check its kind")
public typealias InsertAction = PostgresChange

/// Unavailable. Use ``PostgresChange`` and check its ``PostgresChange/kind``.
@available(*, unavailable, message: "Use PostgresChange and check its kind")
public typealias UpdateAction = PostgresChange

/// Unavailable. Use ``PostgresChange`` and check its ``PostgresChange/kind``.
@available(*, unavailable, message: "Use PostgresChange and check its kind")
public typealias DeleteAction = PostgresChange

extension RealtimeChannel {
  /// Unavailable. Renamed ``subscribe()`` in v3, which throws.
  @available(*, unavailable, renamed: "subscribe()")
  public func subscribeWithError() async throws {
    fatalError()
  }

  /// Unavailable. Use ``postgresChanges(event:schema:table:filter:select:)``, or
  /// `postgresChanges(of:event:schema:table:filter:select:decoder:)` for a row type.
  @available(
    *, unavailable,
    message:
      "Use postgresChanges(event:schema:table:filter:select:), or postgresChanges(of:event:schema:table:filter:select:decoder:) for a row type"
  )
  public func postgresChange<T>(
    _ action: T.Type,
    schema: String = "public",
    table: String? = nil,
    filter: String? = nil
  ) -> AsyncStream<PostgresChange> {
    fatalError()
  }
}
