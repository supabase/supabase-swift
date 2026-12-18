#if canImport(CompilationTesting)
  import CompilationTesting
  import Testing

  /// Each v2 name that v3 removed or renamed points to its v3 replacement.
  struct V2NameCompilationTests {
    @Test func anyAction() async {
      await assertCompilation {
        """
        import Supabase

        func use(_ action: AnyAction) {}
        """
      } diagnostics: {
        """
        import Supabase

        func use(_ action: AnyAction) {}
                           ˄
                           ╰─ error: 'AnyAction' is unavailable: Use PostgresChange and check its kind
        """
      }
    }

    @Test func anyJSON() async {
      await assertCompilation {
        """
        import Supabase

        let value: AnyJSON = .null
        """
      } diagnostics: {
        """
        import Supabase

        let value: AnyJSON = .null
                   ˄
                   ╰─ error: 'AnyJSON' has been renamed to 'JSONValue'
                   ╰─ fix-it: JSONValue
        """
      }
    }

    @Test func fileOptions() async {
      await assertCompilation {
        """
        import Supabase

        let options = FileOptions()
        """
      } diagnostics: {
        """
        import Supabase

        let options = FileOptions()
                      ˄
                      ╰─ error: 'FileOptions' has been renamed to 'UploadOptions'
                      ╰─ fix-it: UploadOptions
        """
      }
    }

    @Test func postgresChange() async {
      await assertCompilation {
        """
        import Supabase

        func listen(_ channel: RealtimeChannel) {
          _ = channel.postgresChange(PostgresChange.self, table: "todos")
        }
        """
      } diagnostics: {
        """
        import Supabase

        func listen(_ channel: RealtimeChannel) {
          _ = channel.postgresChange(PostgresChange.self, table: "todos")
                      ˄
                      ╰─ error: 'postgresChange(_:schema:table:filter:)' is unavailable: Use postgresChanges(event:schema:table:filter:select:), or postgresChanges(of:event:schema:table:filter:select:decoder:) for a row type
        }
        """
      }
    }

    @Test func realtimeChannelV2() async {
      await assertCompilation {
        """
        import Supabase

        func use(_ channel: RealtimeChannelV2) {}
        """
      } diagnostics: {
        """
        import Supabase

        func use(_ channel: RealtimeChannelV2) {}
                            ˄
                            ╰─ error: 'RealtimeChannelV2' has been renamed to 'RealtimeChannel'
                            ╰─ fix-it: RealtimeChannel
        """
      }
    }

    @Test func storageUpload() async {
      await assertCompilation {
        """
        import Foundation
        import Supabase

        func upload(_ bucket: StorageBucket, data: Data) async throws {
          _ = try await bucket.upload("a.png", data: data)
        }
        """
      } diagnostics: {
        """
        import Foundation
        import Supabase

        func upload(_ bucket: StorageBucket, data: Data) async throws {
          _ = try await bucket.upload("a.png", data: data)
                               ˄
                               ╰─ error: 'upload(_:data:options:)' has been renamed to 'upload(path:data:options:)'
                               ╰─ fix-it: path:
        }
        """
      }
    }

    @Test func subscribeWithError() async {
      await assertCompilation {
        """
        import Supabase

        func join(_ channel: RealtimeChannel) async throws {
          try await channel.subscribeWithError()
        }
        """
      } diagnostics: {
        """
        import Supabase

        func join(_ channel: RealtimeChannel) async throws {
          try await channel.subscribeWithError()
                            ˄
                            ╰─ error: 'subscribeWithError()' has been renamed to 'subscribe()'
                            ╰─ fix-it: subscribe
        }
        """
      }
    }

    @Test func supabaseClientInit() async {
      await assertCompilation {
        """
        import Foundation
        import Supabase

        func makeClient(url: URL) throws -> SupabaseClient {
          try SupabaseClient(supabaseURL: url, supabaseKey: "key", options: .init())
        }
        """
      } diagnostics: {
        """
        import Foundation
        import Supabase

        func makeClient(url: URL) throws -> SupabaseClient {
          try SupabaseClient(supabaseURL: url, supabaseKey: "key", options: .init())
              ˄
              ╰─ error: 'init(supabaseURL:supabaseKey:options:)' has been renamed to 'init(supabaseURL:supabaseKey:configuration:)'
              ╰─ fix-it: configuration
        }
        """
      }
    }

    @Test func supabaseClientOptions() async {
      await assertCompilation {
        """
        import Supabase

        let options = SupabaseClientOptions()
        """
      } diagnostics: {
        """
        import Supabase

        let options = SupabaseClientOptions()
                      ˄
                      ╰─ error: 'SupabaseClientOptions' has been renamed to 'SupabaseClient.Configuration'
                      ╰─ fix-it: SupabaseClient.Configuration
        """
      }
    }
  }
#endif
