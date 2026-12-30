# Typed Queries

Describe a table as a Swift type, and let the compiler check column names and value types.

## Overview

> Warning: The typed query API is experimental. Its shape can change in a minor release. A file
> that queries a typed table needs `@_spi(Experimental) import Supabase` or
> `@_spi(Experimental) import PostgREST`. "Why the API is experimental" at the end of this page
> gives the reason and says when that ends.

The untyped API takes column names as strings. A wrong name or a value of the wrong type fails at
run time. The typed API moves both checks to compile time.

### Declare a table

The `@Table` macro maps a struct to a table or a view. The macros are in the `PostgrestMacros`
product of the package, so add that product to your target. Declare the struct at file scope.

```swift
import PostgrestMacros
import Supabase

@Table("todos")
struct Todo {
  @PrimaryKey @Default var id: Int
  var task: String
  @Default var isDone: Bool
  @Column("due_at") var dueDate: Date?
}
```

- A property name converts from camelCase to snake_case: `isDone` is the column `is_done`.
- `@Column` sets a column name that the rule does not give.
- `@PrimaryKey` marks the primary key.
- `@Default` marks a column that has a default in the database, so an insert can leave it out.

Pass `readOnly: true` for a view. The write methods are then not available on the type.

### Generate the types

You do not have to write these structs by hand. The Supabase CLI writes them from your schema:

```bash
supabase gen types --lang swift --local > Sources/App/Database.swift
```

Run it again after each migration.

### Build with Xcode and in CI

The macros run as a compiler plugin, and Xcode does not run a plugin that you have not trusted. The
first build in Xcode stops with an error for `PostgrestMacrosPlugin`. Select the error, then choose
**Trust & Enable**. Xcode asks again after an update of the package, because the trust covers one
commit of it.

`xcodebuild` cannot ask, so on a machine without that trust, such as a CI runner, it fails:

```
Macro "PostgrestMacrosPlugin" from package "Supabase" must be enabled before it can be used
```

After an update of the package, the message says that the macro "was changed since a previous
approval and must be enabled before it can be used". Pass `-skipMacroValidation` in both cases:

```bash
xcodebuild build -scheme App -skipMacroValidation
```

The flag skips the check for every macro in the build, so pin the versions of your packages.
`swift build` and `swift test` do not check, and need no flag.

### Query a table

Pass the type to `from(_:)`. The result decodes as that type, with no annotation.

```swift
@_spi(Experimental) import Supabase

let todos = try await supabase.from(Todo.self).select().execute().value
```

Filter and order closures receive the columns of the table. Each column has its database name
and its Swift type, so an operand of the wrong type is a compile error.

```swift
let urgent = try await supabase.from(Todo.self)
  .select()
  .where { $0.isDone.eq(false) && $0.dueDate.lt(deadline) }
  .order { $0.dueDate.asc() }
  .execute()
  .value
```

The typed API uses ``PostgrestClient/Configuration/encoder`` and
``PostgrestClient/Configuration/decoder``, the same as the untyped builders. So a custom date
strategy applies to both. The one exception is the key strategy: the typed API ignores it,
because column names come from the type's `CodingKeys` and a key strategy would rename them.

### Errors

Typed queries throw the same ``PostgrestError`` as untyped ones. See <doc:HandlingErrors>.

### Why the API is experimental

The typed API is new in v3, and its shape still changes: the macros, the query builders, and the
code that `supabase gen types --lang swift` writes. A stable API can only break in a major
version. So the typed API stays behind `@_spi(Experimental)` in v3.0, and the import shows which
files a change can reach.

"Experimental" is about the shape of the API, not about the requests. A typed query sends the same
kind of request as an untyped one, with the same client, session, and errors. The untyped API is
stable, and one app can use both.

There is no date for the end of the experimental phase. The API becomes stable in a minor release,
when both of these are true:

- The changes that would break the existing API are done.
- A minor release of v3 shipped with no breaking change to the macros, the query builders, or the
  generated code.

The release notes will say so. Your files then no longer need `@_spi(Experimental)` for typed
queries.

Until then:

- Pin the minor version of the package: use `.upToNextMinor(from:)` with the version you have, not
  `from:`. Read the release notes before you move to the next one.
- After an update of the package, run `supabase gen types --lang swift` again. The generator and
  the library change together.
- Keep typed queries in a few files, such as your repository types. A file that only declares or
  passes around the `@Table` structs does not need the SPI import.
