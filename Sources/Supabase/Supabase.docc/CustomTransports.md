# Custom Transports

Send the HTTP requests of the SDK through a `URLSession` that you own.

## Overview

Auth, the database, Storage, Edge Functions and the HTTP requests of Realtime go through one
`ClientTransport`. When you set none, the client uses `URLSessionTransport` over
`URLSession.shared`. That session belongs to your app, so the SDK shares its storage with the
rest of your app.

### What the shared session stores

- **Responses.** `URLSession.shared` can store a response in `URLCache.shared`, in memory and
  on disk. The SDK never answers a request from the cache: each request uses
  `URLRequest.CachePolicy.reloadIgnoringLocalCacheData`. But `URLSession` still writes each
  response that the server marks as cacheable. For example, Storage sends an object with the
  `Cache-Control` that it was uploaded with, so a file that the signed-in user downloads can stay
  in the cache directory of your app until the system removes it.
- **Cookies.** `URLSession.shared` keeps each cookie that a response sets in
  `HTTPCookieStorage.shared`. It sends the cookie back with later requests to that host, also
  the requests that other code in your app sends.

### Use a session without a cache

Make a session from a configuration that has no cache, and pass it as the transport. An
ephemeral configuration writes nothing to disk and keeps its cookies apart from the rest of
your app. Set `urlCache` to `nil` to keep no responses in memory either.

```swift
let configuration = URLSessionConfiguration.ephemeral
configuration.urlCache = nil

let supabase = try SupabaseClient(
  supabaseURL: URL(string: "https://<ref>.supabase.co")!,
  supabaseKey: "sb_publishable_…",
  configuration: .init(
    global: .init(http: .init(transport: URLSessionTransport(configuration: configuration)))
  )
)
```

`URLSessionTransport(configuration:)` makes a new `URLSession` each time you call it. Make the
transport once, with the client, and keep it.

To keep no cookies at all, also set `httpCookieStorage` to `nil` on the configuration.

A standalone module client takes the same transport in its `http` setting.

Realtime sends its HTTP requests, such as `RealtimeChannel.httpSend`, through this transport too.
Its WebSocket does not use it; see the "Custom Transports" article in the documentation of the
`Realtime` module.
