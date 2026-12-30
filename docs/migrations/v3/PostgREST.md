# PostgREST v3 migration

This file covers the changes to `PostgrestClient` and the string query builders from v2 to
v3. See [the v3 migration overview](../../../V3_MIGRATION.md) for steps that apply to every
module.

## Silent changes

Changes that still compile but behave differently. Check each one by hand.

- **A value that does not encode throws `PostgrestError`.** `insert`, `upsert`, `update` and
  `rpc` throw a `PostgrestError` of kind `.invalidRequest` instead of the raw `EncodingError`,
  which moves to `underlyingError`. Nothing is sent. Search for `as EncodingError` near
  PostgREST calls.
- **`update`, `upsert` and `delete` no longer return rows by default.** `returning` now defaults
  to `nil`, so no `Prefer: return=representation` is sent. Find each `update`, `upsert` or
  `delete` that reads `.value` and add `.select()` to the chain.
- **`order` no longer forces `NULLS LAST`.** `nullsFirst` is now `Bool?` and defaults to `nil`,
  so the database picks the null placement (`NULLS FIRST` on a descending sort). Pass
  `nullsFirst: false` to keep the v2 order.
- **`retry` returns a new builder.** The builders are structs, so a call whose result you drop
  has no effect. The compiler only gives an "unused result" warning. Chain the call, or assign
  its result. The same holds for `settingHeader`.
- **Enum-like values accept any raw value.** `init(rawValue:)` on `PostgrestOperator`,
  `CountOption`, `PostgrestReturning` and `TextSearchType` never returns `nil` now, so an
  `X(rawValue: s) != nil` check is always `true`. String interpolation prints
  `CountOption(rawValue: "exact")`, not `exact`. Use `.rawValue` where you need the string.
- **Error responses always decode.** A PostgREST error body is decoded with a fixed decoder, not
  your `Configuration.decoder`. Error bodies that failed to decode in v2 and came through as
  `HTTPError` are now a `PostgrestError`.
- **`maybeSingle()` counts the rows itself.** It now asks for the usual JSON array, as supabase-js
  does, instead of `application/vnd.pgrst.object+json`. No row is still `nil`, and more than one
  row still throws `PGRST116` with status 406. But on a write, such as
  `update(...).select().maybeSingle()`, PostgREST no longer rolls back a write that matches more
  than one row: the rows are written, then the call throws. Search for `maybeSingle()` after
  `update`, `upsert` or `delete`, and use `single()` where the rollback matters.
- **Retries wait with jitter.** PostgREST still retries `GET` and `HEAD` on a transient network
  failure, a 503 or a 520, up to three times. The wait is now random up to `min(30 s, 2^n s)`,
  and a `Retry-After` header is honored. Errors from a custom transport or middleware are no
  longer retried.
- **`rpc` checks that each argument can be a query parameter.** An argument cannot be one when
  PostgREST would read it as something else: a reserved name such as `limit` or `select`, a name
  with a `.`, a `null`, array or object value, or a string that starts like a filter, such as
  `eq.5`. With `get: true`, such a call is now sent as a `POST` with the arguments as its body,
  which is not read-only and not retried. With `head: true`, or a count-only read through
  `FetchOptions(head: true)`, such a call now throws a `PostgrestError` of kind
  `.invalidRequest` before it is sent. In v2 it sent the argument in the query string, where
  PostgREST could drop it or read it as a filter. A count-only read of a call without `get`
  now sends its arguments in the query string instead of dropping them, when each of them can be
  a query parameter, and throws otherwise. Search for `rpc` calls with `head: true` or
  `FetchOptions(head: true)` that pass such an argument, and pass `count:` to `rpc` instead: the
  call stays a `POST` and returns the count with the rows. A `POST` is not read-only, so a
  `VOLATILE` function can write. Use this form only when the function is safe to run with write
  access.
- **`csv()` with `stripNulls()` throws one message.** The request still fails before it is sent,
  as a `PostgrestError` of kind `.invalidRequest`. The message is now always
  "`` `.csv()` cannot be combined with `.stripNulls()` ``", whatever the call order. Search for
  code that matches the v2 message "`` `.stripNulls()` cannot be combined with `.csv()` ``".
- **`configuration.headers` holds only the headers you passed.** `PostgrestClient.configuration`
  no longer contains the SDK's default `X-Client-Info`. The client still sends it on every
  request unless you set that header. Search for code that reads
  `configuration.headers[.xClientInfo]`.
- **A filter on a column named like a request option is sent quoted.** A filter column named
  `select`, `columns`, `on_conflict`, `order`, `limit`, `offset`, `and` or `or` (or, after an
  embed path, ending in `order`, `limit`, `offset`, `and` or `or`) is sent quoted, for example
  `"limit"=eq.1`. In v2 PostgREST read such a key as the request option and dropped the filter,
  so an `update` or `delete` matched every row. A call that used such a name on purpose to send
  the option, for example `.filter("order", operator: "id", value: "desc")` as a sort or
  `.raw("or", "(…)")` as a logic group, is now a filter on a column with that name: it fails with
  a 400 if the relation has no such column, and otherwise returns other rows with no error.
  Search `filter`, `not` and `raw` calls for these names. Use `order`, `limit`, `range`,
  `or(_:referencedTable:)` or `||` instead.

## Renames and type changes

| v2 | v3 |
| --- | --- |
| `setHeader(name: String, value:)` on a builder | `settingHeader(name: HTTPField.Name, value:)`; returns a new builder. A `Prefer` value is merged entry by entry into the SDK-built `Prefer` instead of replacing it, so it can no longer drop `resolution=` or `return=` |
| `PostgrestClient.setAuth(_:)` | `AccessTokenMiddleware` in `Configuration.http`; see [Access token](#access-token) |
| `PostgrestClient(url:schema:headers:logger:...)` | `PostgrestClient(configuration: .init(url:schema:headers:http:logger:encoder:decoder:retryEnabled:))`; the flat init is gone, and `http` now comes before `logger` |
| `Configuration.headers: [String: String]` | `Configuration.headers: HTTPFields`, for example `[.apikey: key]` |
| `PostgrestClient.Configuration.defaultHeaders` | removed; the client still adds `X-Client-Info` unless you set it |
| `Configuration.encoder`, `decoder` (`let`) | `var`; `Configuration.logger` is public too |
| `PostgrestClient.Configuration.jsonEncoder`, `.jsonDecoder` | removed; see [Default coders](#default-coders) |
| `Configuration(… fetch:)` | `http: HTTPClientConfiguration` (see the overview) |
| `PostgrestClient.FetchHandler` | `any ClientTransport` |
| `logger: (any SupabaseLogger)?` | `logger: Logging.Logger` |
| `PostgrestClient`, builders: `final class` | `struct` |
| `PostgrestBuilder` | `any PostgrestExecutableBuilder`, or `PostgrestFilterBuilder` / `PostgrestTransformBuilder` |
| `PostgrestFilterBuilder.Operator`: `enum` | `PostgrestOperator` struct (`Operator` is a type alias) |
| `CountOption`, `PostgrestReturningOptions`, `TextSearchType`: `enum` | `struct` with the same static members; `PostgrestReturningOptions` is `PostgrestReturning` |
| `insert(…)`, `upsert(…)` return `PostgrestFilterBuilder` | return `PostgrestTransformBuilder` |
| `PostgrestResponse.response: HTTPURLResponse` | `PostgrestResponse.status: HTTPResponse.Status`, `.headers: HTTPFields` |
| `PostgrestResponse.status: Int` | `PostgrestResponse.status: HTTPResponse.Status`; use `.status.code` for the `Int` |
| `PostgrestResponse.data` | `PostgrestResponse.body` |
| `PostgrestResponse(data:response:value:)`; `let` fields | `PostgrestResponse(status:headers:body:count:value:)`; `var` fields |
| `URLQueryRepresentable` | `PostgrestFilterValue` |
| `PostgrestFilterValue.queryValue` | `PostgrestFilterValue.rawValue` |
| `.like(_:value:)`, `.ilike(_:value:)` | `.like(_:pattern:)`, `.ilike(_:pattern:)` |
| `.in(_:value:)` | `.in(_:values:)` |
| `.plfts`, `.phfts`, `.wfts(_:query:config:)` | `.textSearch(_:query:config:type:)` with `.plain`, `.phrase`, `.websearch` |
| `.explain(…, format: String)` | `.explain(…, format: ExplainFormat)` |
| `PostgrestError.detail`, `init(detail:hint:code:message:)` | removed; see [`PostgrestError` is a struct](#postgresterror-is-a-struct) |
| `Helpers.PostgrestError`, also visible through `import Auth`, `Functions`, `Realtime` or `Storage` | `PostgREST.PostgrestError`; import `PostgREST` or `Supabase` |

A `switch` over `PostgrestOperator`, `CountOption`, `PostgrestReturning` or
`TextSearchType` needs a `default:` case. `PostgrestOperator.allCases` is gone.

## Access token

```swift
// v2
let client = PostgrestClient(url: url)
client.setAuth(token)

// v3
let client = try PostgrestClient(
  configuration: .init(
    url: url,
    http: .init(middlewares: [AccessTokenMiddleware { try await auth.session().accessToken }])
  )
)
```

The middleware runs on every attempt, so a retried request gets a fresh token. A provider that
throws fails the request with a `PostgrestError` of kind `.accessToken`. An `Authorization` header
in `headers:` or from `settingHeader` wins over the middleware.

## Value-type builders

Code that holds a builder or client as a reference type no longer compiles: `weak`, `unowned`,
`AnyObject`, `===` and subclasses. `settingHeader` and `retry` are not available on the builder
that `from(_:)` returns; pick an operation first, or set the header on the client.

```swift
// v2
weak var database: PostgrestClient?
try await client.from("todos").setHeader(name: "Prefer", value: "params=single-object")
  .select(count: .exact).execute()

// v3
var database: PostgrestClient?
let client = try PostgrestClient(
  configuration: .init(url: url, headers: [HTTPField.Name("Prefer")!: "params=single-object"])
)
try await client.from("todos").select(count: .exact).execute()
```

When you call `execute` through `any PostgrestExecutableBuilder`, pass `decoder:`. A protocol
requirement has no default value.

```swift
// v2
let todos: [Todo] = try await builder.execute(options: FetchOptions()).value
// v3
let todos: [Todo] = try await builder.execute(options: FetchOptions(), decoder: nil).value
```

## No filters after `insert` or `upsert`

PostgREST ignores filters on a `POST`, so a filter after `insert` or `upsert` had no effect.
Delete it. All transforms (`select`, `order`, `single`, …) still compile.

```swift
// v2
try await client.from("todos").insert(todo).eq("id", value: 1).execute()
// v3
try await client.from("todos").insert(todo).execute()
```

## `nil` is not a filter value

`Optional` no longer conforms to `PostgrestFilterValue`, so `eq`, `neq`, `gt`, `like`, `in` and
the others do not take an optional. In v2, `eq(…, value: nil)` sent `eq.NULL` and could match the
wrong rows. Use `is` for `NULL`. Optional elements in an array (`contains("tags", value: ["a", nil])`)
still work.

```swift
// v2
try await client.from("users").select().eq("email", value: email).execute()  // email: String?

// v3
let query = client.from("users").select()
let scoped = email.map { query.eq("email", value: $0) } ?? query.is("email", value: nil)
try await scoped.execute()
```

## `PostgrestError` is a struct

`PostgrestError` is a wrapper with `kind`, `message`, `code`, `serverError`, `response` and
`underlyingError`. The body's `code` is `PostgrestError.code`, a `PostgrestError.Code?` with
static members for common PostgreSQL codes, such as `.uniqueViolation` for `23505`. The rest of
the PostgREST body (`message`, `details`, `hint`) moves to `serverError`. `HTTPError`, `URLError` and `DecodingError` from a query now arrive as a
`PostgrestError` with kind `.server`, `.transport` or `.decoding`. A token provider that
throws gives kind `.accessToken`. `PostgrestError` is no longer `Codable`.

```swift
// v2
} catch let error as PostgrestError {
  if error.code == "23505" { showDuplicate(error.details) }
} catch let error as HTTPError {
  print(error.response.statusCode)
}

// v3
} catch PostgrestError.Code.uniqueViolation {
  showDuplicate()
} catch let error as PostgrestError {
  if error.code == .notExactlyOneRow { showNotFound() }
  print(error.response?.status.code ?? 0, error.response?.requestID ?? "")
}
```

To create one yourself, pass a kind: `PostgrestError(kind: .invalidRequest, message: "…")`.

## Deprecated filter aliases

Fifteen second spellings on `PostgrestFilterBuilder` are deprecated. They still send the same
request. They are removed in v4.

| Deprecated | Use |
| --- | --- |
| `.equals(_:value:)` | `.eq(_:value:)` |
| `.notEquals(_:value:)` | `.neq(_:value:)` |
| `.greaterThan(_:value:)` | `.gt(_:value:)` |
| `.greaterThanOrEquals(_:value:)` | `.gte(_:value:)` |
| `.lowerThan(_:value:)` | `.lt(_:value:)` |
| `.lowerThanOrEquals(_:value:)` | `.lte(_:value:)` |
| `.rangeLowerThan(_:range:)` | `.rangeLt(_:range:)` |
| `.rangeGreaterThan(_:value:)` | `.rangeGt(_:range:)` |
| `.rangeGreaterThanOrEquals(_:value:)` | `.rangeGte(_:range:)` |
| `.rangeLowerThanOrEquals(_:value:)` | `.rangeLte(_:range:)` |
| `.fts(_:query:config:)` | `.textSearch(_:query:config:type:)` |
| `.fullTextSearch(_:query:config:)` | `.textSearch(_:query:config:type:)` |
| `.plainToFullTextSearch(_:query:config:)` | `.textSearch(_:query:config:type: .plain)` |
| `.phraseToFullTextSearch(_:query:config:)` | `.textSearch(_:query:config:type: .phrase)` |
| `.webFullTextSearch(_:query:config:)` | `.textSearch(_:query:config:type: .websearch)` |

```swift
// v2
.greaterThanOrEquals("age", value: "18").fullTextSearch("bio", query: "swift")
// v3
.gte("age", value: "18").textSearch("bio", query: "swift")
```

`match(_:)` with a dictionary is not deprecated.

## String builders

The v2 builders (`from("table")`, `rpc`, `PostgrestQueryBuilder`, `PostgrestFilterBuilder`,
`PostgrestTransformBuilder`) keep their names and stay supported in v3, apart from the changes
above. They moved to `Sources/PostgREST/Untyped/` and send requests through the same core as the
typed API. You do not need to move to the typed API.

## Default coders

`PostgrestClient.Configuration.jsonEncoder` and `.jsonDecoder` are gone. They were one shared
instance, so a change to one changed every client that used it. `JSONEncoder.supabase()` and
`JSONDecoder.supabase()` return a new coder with the same settings on each call. Each
`Configuration` gets its own.

```swift
// v2
let decoder = PostgrestClient.Configuration.jsonDecoder
decoder.keyDecodingStrategy = .convertFromSnakeCase

// v3
let decoder = JSONDecoder.supabase()
decoder.keyDecodingStrategy = .convertFromSnakeCase
```

## No per-request timeout

`PostgrestRequestBuilder.timeout(_:)`, which the v3 alphas had, is removed. The timeout on
`PostgrestClient.Configuration.http` applies to every request. To bound one request more tightly,
cancel its task. The call then throws `CancellationError`.

## Experimental APIs

v3 adds a typed query API: the `@Table` and `@SelectionOf` macros, `from(Todo.self)` and
`schema(MySchema.self)`. The entry points are `@_spi(Experimental)`, and the types it declares
have a `_` prefix. The API can change in a minor release. The
[Typed Queries](../../../Sources/PostgREST/PostgREST.docc/TypedQueries.md#why-the-api-is-experimental)
article says why, and when that ends.

```swift
@_spi(Experimental) import Supabase

let todos = try await supabase.from(Todo.self).select().execute().value
```

`@_spi(Experimental) import PostgREST` works the same way. A file that only declares `@Table` or
`@SelectionOf` types does not need the SPI import.
