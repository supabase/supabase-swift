// expected-error: 'postgresChange(_:schema:table:filter:)' is unavailable: Use postgresChanges(event:schema:table:filter:select:), or postgresChanges(of:event:schema:table:filter:select:decoder:) for a row type

import Supabase

func listen(_ channel: RealtimeChannel) {
  _ = channel.postgresChange(PostgresChange.self, table: "todos")
}
