# ``SupabaseTesting``

Test the code that calls Supabase, with no network and no server.

## Overview

Every HTTP request of the SDK goes through one `ClientTransport`. This library has two of them
for tests: ``RecordingTransport`` answers requests with stubs and records them, and
``ClosureTransport`` answers them with one closure.

### Add the library

`SupabaseTesting` is an opt-in library. The `Supabase` library does not include it. Add the
`SupabaseTesting` product to your test target only, not to your app:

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

It works with Swift Testing and with XCTest.

### Stub a response and check the request

```swift
import Supabase
import SupabaseTesting
import Testing

@Test func loadsTodos() async throws {
  let transport = RecordingTransport { request, body in
    (HTTPResponse(status: .ok), Data(#"[{"id": 1, "task": "Write tests"}]"#.utf8))
  }
  let supabase = try SupabaseClient(
    supabaseURL: URL(string: "https://test.supabase.co")!,
    supabaseKey: "test-key",
    configuration: .init(
      auth: .init(storage: InMemoryAuthStorage()),
      global: .init(http: .init(transport: transport))
    )
  )

  let todos: [Todo] = try await supabase.from("todos").select().execute().value

  #expect(todos.map(\.task) == ["Write tests"])
  #expect(transport.requests.first?.head.path == "/rest/v1/todos?select=%2A")
}
```

Keep the session in memory, as this example does. The default storage is the Keychain, and a test
bundle without a host app cannot use it on iOS: every request then fails before it is sent.

The "Testing with a Stub Transport" article of the `Supabase` library shows more: failures,
retries, and Realtime.

### Handle errors

When no stub matches a request, ``RecordingTransport`` throws
``RecordingTransport/MissingStubError``. On Apple platforms it also fails the test, even when your
code catches the error.

The SDK wraps a `URLError` from a transport in the error of the module that sent the request, with
kind `transport`. Any other error, such as ``RecordingTransport/MissingStubError``, reaches your
code unchanged.

## Topics

### Transports

- ``RecordingTransport``
- ``ClosureTransport``

### Errors

- ``RecordingTransport/MissingStubError``
