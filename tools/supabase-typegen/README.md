# supabase-typegen

`tools/supabase-typegen` is a separate SwiftPM package holding the `supabase-typegen` executable,
which turns a `GeneratorMetadata` document into `@Table` structs. It is not part of the root
package on purpose: SwiftPM fetches the dependencies of every product a package vends, so its
swift-format dependency would reach every app that depends on `Supabase` and pin their
swift-syntax to one major. Its `CamelToSnake.swift` is a symlink to the `@Table` macro's source, so
the generator decides `@Column` with the macro's own function.

## Running it on an app

An app does not build or install this package. `supabase gen types --lang swift` downloads the
prebuilt binary of the supabase-swift version in the app's `Package.resolved` from its release
(Supabase CLI versions that bundle `@supabase/typegen` 0.7.0 or later). Before it runs the binary,
it verifies the release's Sigstore build provenance attestation (signed by `typegen-binaries.yml` on
`main` from the pinned commit), the archive's digest, and the version that `--version` prints, then
caches the binary per version and commit. A branch or a commit pin, a platform without a prebuilt
binary (anything but macOS and Linux x86_64 with glibc 2.35 or newer), and a release without an
archive or without an attestation of the pinned commit (3.0.0-alpha.3 and earlier have none) are
built from source instead, with the app's own `git` and Swift 6.2 (Xcode 26) or newer. Any other
failed check stops the run. Supabase CLI 3.3.0 and later with an older `@supabase/typegen` build
every version from source. A source build needs network access to github.com, and the first one for
a commit takes a few minutes, about 5.5 minutes on an Apple M3 with Swift 6.4, and 4.5 to 5.3
minutes on Linux aarch64 with Swift 6.2.4 in Docker, mostly for swift-syntax. It is cached per
commit, and later runs reuse it. supabase-swift 2.x has no generator, so a 2.x pin fails with a
request to update to 3.0.0-alpha.1 or newer. To run a build of your own, such as a change to the
generator, pass `--swift-typegen-source ./path/to/supabase-swift`: it builds in that checkout's
`.build` folder, so later runs are incremental. See "Generate database types" in the
[README](../../README.md#generate-database-types).

## Building and testing it

Run these from the repository root:

```bash
swift build --package-path tools/supabase-typegen
swift test --package-path tools/supabase-typegen

# Rewrite the golden files after an intended change
SUPABASE_TYPEGEN_RECORD=1 swift test --package-path tools/supabase-typegen --filter EmitterTests
```

Three of the goldens are the `Generated.swift` sources of root test targets
(`SupabaseTypegenOutputTests`, `SupabaseTypegenPostgrestTypegenOutputTests`,
`SupabaseTypegenHostileOutputTests`), built with `-enable-library-evolution` on Apple platforms
only, because Linux's Foundation is not built with library evolution. On Darwin the build prints
warnings that `PostgrestMacros` was not compiled with library evolution; they are expected. The
macOS CI jobs compile the generated code with library evolution; the Linux job runs the same
behavioral tests without it. A change to the macros or to `PostgREST` that breaks generated code
fails `swift test` at the root; a generator change that is not recorded fails `EmitterTests`.
`SupabaseTypegenPostgrestTypegenOutputTests` and `SupabaseTypegenHostileOutputTests` build with
`.defaultIsolation(MainActor.self)` and `InferIsolatedConformances`, as an app with Xcode's
"Approachable Concurrency" does; `SupabaseTypegenOutputTests` keeps the nonisolated default.
`SupabaseTypegenOutputTests` also runs queries through the generated types, and
`SupabaseTypegenHostileOutputTests` checks that hostile database names stay data; it names types
from `hostile_metadata.json`, so rename them there and in the test together. `IntegrationTests`
compiles the same file through the symlink `Tests/IntegrationTests/Postgrest/Generated.swift` (a
test target cannot depend on another), so the Postgrest integration tests query the integration
schema with its generated models. After changing a migration there, refresh the fixtures and record
the goldens.

The generated file starts with a comment that says not to edit it, names the generator release
(`version` in `Version.swift`), names the `PostgrestMacros` product that its import needs, since
the `Supabase` product does not include it, and says that the typed query API is experimental. When
that API becomes stable, remove those lines from the header. The goldens hold `VERSION` in place of the release, so
a release bump does not change them.

A Postgres enum becomes a Swift `enum` (`String, Codable, Hashable, Sendable,
PostgrestFilterValue`), generated for every enum in a selected schema and for any other enum a
generated column uses. The set is closed on purpose. "Enum-like Values" in
[CODE_STYLE.md](../../CODE_STYLE.md) governs the SDK's own types, whose values the server owns. A
generated enum mirrors the app's own schema instead, so the app regenerates its types when that
schema changes, as it does for a new column. Until it does, a label added to the Postgres enum
fails to decode.

Every generated row, whether it is a table, a view or a `<Function>Row`, declares `Hashable`, and so
`Equatable`. Swift synthesizes both only where the struct is declared, so an app that holds a row in
its own `Equatable` model cannot add them from another file. Every column type conforms, so the
conformance is not conditional. A row that the app already makes `Equatable` or `Hashable` in an
extension needs that extension removed when the app regenerates.

With `--access-control public`, every generated row also gets a `public init` with one parameter per
column, so another module, such as a preview or a test fake, can build a row. An optional column
defaults to `nil`. Swift's own memberwise init is internal, which is enough without the option.

Generated code names PostgREST types that start with an underscore: the `_Postgres…` value types
below, `_PostgrestComputedField`, `_PostgrestToOneRelation`, `_PostgrestToManyRelation`,
`_PostgrestFunctions` and `_PostgrestFunctionQuery`. They are public only so that generated code
and macro expansions in another module can use them. An app reaches them through generated
properties and methods, such as `row.duration` or `client.rpc.searchBooks(query:)`, and does not
need to write their names. The underscore keeps them out of code completion and marks them as
support types whose names can change.

Each Postgres type maps to one Swift type, so the generated `@Table` property's type is the column's
Postgres type. An app that decodes a column as its own type declares it in `@SelectionOf`. A type
with no plain Swift counterpart gets one of PostgREST's `_Postgres…` types (in
`Sources/PostgREST/Columns/PostgresValueTypes.swift`) when that changes what compiles or how a
value is encoded, and a plain Swift type otherwise:

| Postgres | Swift |
| -------- | ----- |
| `json`, `jsonb` | `JSONValue`, and nothing else is |
| `int4range`, `int8range` / `numrange` / `tsrange`, `tstzrange`, `daterange` | `_PostgresRange<_Int4Range>`, `<_Int8Range>` / `<_NumRange>` / `<_TSRange>`, `<_TSTZRange>`, `<_DateRange>`: one bound marker per range type, so a filter operand must be the column's own range type |
| `date` | `_PostgresDate`, a calendar day with no time zone: `year`, `month`, `day`, and `infinity` |
| `interval` | `_PostgresInterval`, the text PostgREST sends, not parsed (it depends on `IntervalStyle`) |
| `time`, `timetz` | `_PostgresTime` |
| `bytea` | `_PostgresBytes`, `Data` in the `\x…` hex form, not base64 |
| `inet`, `cidr`, `macaddr`, `money`, `xml` | `String` |
| a composite, a geometric type, an extension type other than `citext` | `_PostgresUnmapped` |

`_PostgresUnmapped` holds whatever JSON PostgREST sends for the column and writes it back
unchanged, so one such column never stops generation, and the generator writes a note naming the
column on standard error. It has no filters: Postgres has no equality for a composite or a `point`.

A Postgres `date` becomes `_PostgresDate`, not `Date`, because it names a day and not an instant.
`_PostgresDate(Date(), in: .current)` is today on the device, and `day.date(in: .current)` is the
start of that day. `date(in:)` returns an optional: it is `nil` for `infinity` and `-infinity`,
which a `date` column can hold, so handle those values. A `Draft` takes a `_PostgresDate` or `.serverTime` for a `date` column, but not a
`Date`.

To let the database server's clock set a `date`, `timestamp`, `timestamptz`, `time` or `timetz`
column, write `.serverTime` in a `Draft` or an update: `Event.Draft(startsAt: .serverTime)`,
`$0.updatedAt = .serverTime`. It sends `now`, which Postgres reads as the start of the transaction,
so every row of one request gets the same value. The `@Table` macro stores a `Date` field of
`Draft` as `_PostgresDateWrite` to make room for it, and the row type keeps `Date`. The `Draft`
init still takes a `Date`, and `.now` is still the device's clock, but a `Draft` field is no
longer a `Date`: to bind a form control to it, bind a `Date` and build the `Draft` from it.

Computed fields and relationships come from `functions`: one `nonisolated extension <Type>.Columns`
per relation (so an app built with `.defaultIsolation(MainActor.self)` can read them from the
nonisolated `@SelectionOf` expansion), for each function with one input argument of the
relation's row type, in the relation's own schema, and not named like a column (compared as
Postgres names). A scalar return type gives
`_PostgrestComputedField` (the mapping above applies); a row type gives `_PostgrestToOneRelation`, or
`_PostgrestToManyRelation` when the function returns a `SETOF` with more than one `ROWS`. A function
that returns `void`, `record`, a set of scalars, or a row type the generator does not emit is
skipped. Each skip, and each rename that a name clash needs, is a note on standard error.

Function calls come from `rpcFunctions`, which postgrest-typegen 0.5.0 and later resolve from
`functions` the way PostgREST does. Each callable overload becomes two declarations: a `@Function`
struct that holds the arguments, named `<Function>Function`, and a method in an
`extension _PostgrestFunctions` that builds the struct and calls it. The call reads
`client.rpc.searchBooks(query: "dune")`, and because the method goes through the typed `rpc(_:)`,
`.readOnly()`, `.where`, `.order` and the rest of the typed query API apply. Overloads share the
method name and differ in their argument labels, which is how PostgREST tells them apart too; each
gets a struct of its own, and a struct name that would repeat another type's is numbered, with a
note, as is a method that would repeat another method's labels and types. A function outside
`public` carries its schema as a prefix, `inventoryRestock(amount:)`, and is called in that
schema. A defaulted parameter is optional and left out when `nil`, so the function's default
applies.

The return type decides the struct's `Result`:

| Postgres result | `Result` |
| --------------- | -------- |
| `SETOF` a generated relation | `[Relation]`, filterable through its columns |
| `RETURNS TABLE`, or `SETOF` `OUT` parameters whose columns the document lists | `[<Function>Row]`, a read-only `@Table` struct, filterable through its columns |
| a generated relation's row, not `SETOF` | `Relation?` |
| `OUT` parameters whose columns the document lists, not `SETOF` | `<Function>Row?` |
| a scalar, an array, or a set of scalars | `T?`, or `[T?]` for a set |
| `void` | none, so `Void` |

A column of a `<Function>Row` is optional unless the document has `"is_nullable": false` for it.
postgrest-typegen writes that for a `RETURNS TABLE` column whose `@notNull` comment line or SQL body
proves it. A scalar result is always optional, because Postgres does not record whether a function
can return `NULL`.

A function that returns one row, not a set, decodes as `nil` when it returns `NULL`. PostgREST
answers that with an object whose every field is `null`, and Postgres counts such a row as `NULL`
too, so `execute()` reads an all-null object as no row when `Result` is an optional relation. A
`single()` or `maybeSingle()` request could not tell it apart, since PostgREST counts the result as
one row.

postgrest-typegen lists result columns only for `RETURNS TABLE`, not for `OUT` parameters. A function
with one `OUT` parameter returns that parameter's type, so it maps as a scalar. From its document, a
function with two or more `OUT` parameters returns `_PostgresUnmapped?`, or `[_PostgresUnmapped?]`
for a set, until it lists them. Such a result is not an optional relation, so an all-null object
decodes as a `_PostgresUnmapped` that holds it, not as `nil`.

A `<Function>Row` struct names the function as its relation, so `client.from(_:)` accepts it but
sends a request for a relation that does not exist: reach its rows through the function's method.

Parameters come in the order postgrest-typegen lists them: required ones first, then the defaulted
ones, each by name rather than by their position in the function's declaration. A numbered
overload's number follows the document's order of overloads, so adding an overload can renumber
the ones after it.

A function whose sole parameter is an unnamed `json` or `jsonb` takes the whole body as
`_ body: JSONValue`; its struct is written out by hand instead of with `@Function`, because the
body is not an object. An overload PostgREST cannot resolve, one with another unnamed parameter,
one that takes a row, and one that returns the rows of a relation the file does not declare get no
method, only a note on standard error; a computed field is left to its relation's `Columns` without
a note. A document without `rpcFunctions` still generates, with a note and no function
calls.

## Releasing the typegen binary

See "Releasing the typegen binary" in [RELEASE.md](../../RELEASE.md).

## Refreshing the typegen fixtures

`tools/supabase-typegen/Tests/SupabaseTypegenTests/Fixtures` holds `GeneratorMetadata` documents,
the input of the `supabase-typegen` executable. Two come from postgrest-typegen's `introspect` (in
[supabase/sdk](https://github.com/supabase/sdk)): `generator_metadata.json`, from the integration
migrations, and `postgrest_typegen_metadata.json`, from postgrest-typegen's own test fixtures.
`hostile_metadata.json` is hand-written to exercise renames and fallbacks: the script below does not
touch it and `provenance.json` does not describe it. Regenerate the other two after a migration in
`Tests/IntegrationTests/supabase` changes or after updating postgrest-typegen:

```bash
SDK_DIR=~/work/sdk ./scripts/refresh-typegen-fixtures.sh
```

It needs Docker and bun, and starts and removes its own Postgres containers. `provenance.json` next
to the fixtures records the postgrest-typegen version, the supabase/sdk commit and the
`GeneratorMetadata` version they came from.
