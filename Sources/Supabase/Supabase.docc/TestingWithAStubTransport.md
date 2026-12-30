# Testing with a Stub Transport

Test the code that calls Supabase without a network and without a server.

## Overview

Every request from every module goes through one `ClientTransport`. Replace it in your tests, and
each test controls each response. The `SupabaseTesting` library has transports for that.

### Add the testing library

Add the `SupabaseTesting` product to your test target. Do not add it to your app.

```swift
.testTarget(
  name: "MyAppTests",
  dependencies: [
    "MyApp",
    .product(name: "Supabase", package: "supabase-swift"),
    .product(name: "SupabaseTesting", package: "supabase-swift"),
  ]
)
```

### Give a transport to the client

Set the transport in the global HTTP configuration. Auth, the database, Storage and Edge
Functions then use it.

```swift
import Supabase
import SupabaseTesting

func makeClient(transport: any ClientTransport) throws -> SupabaseClient {
  try SupabaseClient(
    supabaseURL: URL(string: "https://test.supabase.co")!,
    supabaseKey: "test-key",
    configuration: .init(
      auth: .init(storage: InMemoryAuthStorage()),
      global: .init(http: .init(transport: transport))
    )
  )
}
```

Keep the session in memory with `InMemoryAuthStorage`. The default storage is the Keychain, and a
test bundle without a host app cannot use it on iOS: every request then fails before it is sent.
In memory, a test also starts with no session and leaves none behind.

Let the code under test receive the client as a parameter. Do not let it read a global client.

### Test a success

`RecordingTransport` answers each request with a closure. The closure gets the request and its
body, and returns the response head and the body.

```swift
@Test func loadsTodos() async throws {
  let transport = RecordingTransport { request, body in
    (HTTPResponse(status: .ok), Data(#"[{"id": 1, "task": "Write tests"}]"#.utf8))
  }
  let supabase = try makeClient(transport: transport)

  let todos: [Todo] = try await supabase.from("todos").select().execute().value

  #expect(todos.map(\.task) == ["Write tests"])
}
```

### Test a failure

Return an error status and an error body. The SDK then throws the module error, as it does
against a real server.

```swift
@Test func reportsADuplicate() async throws {
  let transport = RecordingTransport { request, body in
    (
      HTTPResponse(status: .conflict),
      Data(#"{"code": "23505", "message": "duplicate key value"}"#.utf8)
    )
  }
  let supabase = try makeClient(transport: transport)

  await #expect(throws: PostgrestError.self) {
    try await supabase.from("todos").insert(["task": "Write tests"]).execute()
  }
}
```

To test a network failure, throw a `URLError` from the closure. The SDK wraps it in the module
error with kind `transport`. Any other error reaches your code unchanged.

### Answer more than one request

Register one stub for each kind of request with `respond(when:_:)`. The first stub that matches
answers. For a request that no stub matches, the transport throws an error. On Apple platforms it
also fails the test, even when your code catches the error.

```swift
let transport = RecordingTransport()
transport.respond(when: { $0.method == .get }) { request, body in
  (HTTPResponse(status: .ok), Data("[]".utf8))
}
transport.respond(when: { $0.method == .post }) { request, body in
  (HTTPResponse(status: .created), Data())
}
```

### Check the request

`RecordingTransport` keeps every request in `requests`, with its body.

```swift
let request = try #require(transport.requests.first)
#expect(request.head.method == .post)
#expect(request.head.path == "/rest/v1/todos")
#expect(request.body == Data(#"{"task":"Write tests"}"#.utf8))
```

### Control the streams

`ClosureTransport` gives your closure the `HTTPBody` of the request, and the closure returns the
`HTTPBody` of the response. Use it to test a slow or a broken stream. For full control, write
your own type that conforms to `ClientTransport`. It has one method.

### Things to know

- The SDK retries reads that fail with a transient error or status. Each retry calls the
  transport again. For a test of one failed read, turn retries off for that module, or count the
  calls.
- Realtime uses a WebSocket, not this transport. To test it, set
  `SupabaseClient.Configuration.Realtime(webSocketTransport:)`. See the "Custom Transports"
  article in the Realtime documentation.
- The same transport works for a standalone client: pass it in the `http` setting of the
  configuration of that client.
