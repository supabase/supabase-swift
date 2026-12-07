// expected-error: 'init(supabaseURL:supabaseKey:options:)' has been renamed to 'init(supabaseURL:supabaseKey:configuration:)'

import Foundation
import Supabase

func makeClient(url: URL) throws -> SupabaseClient {
  try SupabaseClient(supabaseURL: url, supabaseKey: "key", options: .init())
}
