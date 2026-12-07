//
//  SupabaseClient+V2Names.swift
//  Supabase
//

public import Foundation

// v2 names, kept as unavailable stubs so the compiler offers a fix-it. Remove them in v4.

/// Unavailable. Renamed ``SupabaseClient/Configuration`` in v3.
@available(*, unavailable, renamed: "SupabaseClient.Configuration")
public typealias SupabaseClientOptions = SupabaseClient.Configuration

extension SupabaseClient {
  /// Unavailable. Renamed ``init(supabaseURL:supabaseKey:configuration:)`` in v3.
  @available(*, unavailable, renamed: "init(supabaseURL:supabaseKey:configuration:)")
  public convenience init(
    supabaseURL: URL,
    supabaseKey: String,
    options: Configuration
  ) throws {
    fatalError()
  }
}
