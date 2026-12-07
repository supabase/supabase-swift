// expected-error: 'subscribeWithError()' has been renamed to 'subscribe()'

import Supabase

func join(_ channel: RealtimeChannel) async throws {
  try await channel.subscribeWithError()
}
