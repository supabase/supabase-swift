// expected-error: 'upload(_:data:options:)' has been renamed to 'upload(path:data:options:)'

import Foundation
import Supabase

func upload(_ bucket: StorageBucket, data: Data) async throws {
  try await bucket.upload("a.png", data: data)
}
