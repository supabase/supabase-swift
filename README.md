<p align="center">
  <a href="https://supabase.io">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/supabase/supabase/master/packages/common/assets/images/supabase-logo-wordmark--dark.svg">
      <source media="(prefers-color-scheme: light)" srcset="https://raw.githubusercontent.com/supabase/supabase/master/packages/common/assets/images/supabase-logo-wordmark--light.svg">
      <img alt="Supabase Logo" width="300" src="https://raw.githubusercontent.com/supabase/supabase/master/packages/common/assets/images/logo-preview.jpg">
    </picture>
  </a>

  <h1 align="center">Supabase Swift SDK</h1>

  <p align="center">
    <a href="https://supabase.com/docs/guides/getting-started">Guides</a>
    ·
    <a href="https://supabase.com/docs/reference/swift/introduction">Reference Docs</a>
  </p>
</p>

<div align="center">

[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fsupabase%2Fsupabase-swift%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/supabase/supabase-swift)
[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fsupabase%2Fsupabase-swift%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/supabase/supabase-swift)
[![Coverage Status](https://coveralls.io/repos/github/supabase/supabase-swift/badge.svg?branch=main)](https://coveralls.io/github/supabase/supabase-swift?branch=main)

</div>

## Libraries

| Library        | Description                                  |
|----------------|----------------------------------------------|
| **Supabase**   | Full client — includes all libraries below   |
| **Auth**       | User authentication and session management   |
| **PostgREST**  | Query your Postgres database via REST        |
| **Realtime**   | Subscribe to database changes over WebSocket |
| **Storage**    | Manage files and objects                     |
| **Functions**  | Invoke Supabase Edge Functions               |

## Quick Start

### Requirements

- iOS 16.0+ / macOS 13.0+ / tvOS 16+ / watchOS 9+ / visionOS 1+
- Xcode 26.0+
- Swift 6.2+

> [!IMPORTANT]
> Check the [Support Policy](#support-policy) to learn when dropping Xcode, Swift, and platform versions will not be considered a **breaking change**.

### Installation

Add `supabase-swift` as a Swift Package Manager dependency:

<!-- x-release-please-start-version -->
<!-- snippet: no-compile -->
```swift
let package = Package(
    ...
    dependencies: [
        .package(
            url: "https://github.com/supabase/supabase-swift.git",
            from: "3.0.0-alpha.5"
        ),
    ],
    targets: [
        .target(
            name: "YourTargetName",
            dependencies: [
                .product(name: "Supabase", package: "supabase-swift")
            ]
        )
    ]
)
```
<!-- x-release-please-end -->

If you're using Xcode, [use this guide](https://developer.apple.com/documentation/swift_packages/adding_package_dependencies_to_your_app) to add `supabase-swift` to your project. Use `https://github.com/supabase/supabase-swift.git` for the URL when Xcode asks.

You can also add individual libraries (`Auth`, `Functions`, `PostgREST`, `PostgrestMacros`, `Realtime`, `Storage`, `StorageIceberg`) instead of the full `Supabase` product.
`PostgrestMacros` and `StorageIceberg` are opt-in: the `Supabase` product does not include them. `StorageIceberg` manages the Apache Iceberg tables in Storage analytics buckets. It is experimental: import it with `@_spi(Experimental) import StorageIceberg`.

### Initialize the client

```swift
let client = try SupabaseClient(
    supabaseURL: URL(string: "https://xyzcompany.supabase.co")!,
    supabaseKey: "your-publishable-key"
)
```

### Initialize with custom options

```swift
let client = try SupabaseClient(
    supabaseURL: URL(string: "https://xyzcompany.supabase.co")!,
    supabaseKey: "your-publishable-key",
    configuration: SupabaseClient.Configuration(
        database: .init(
            schema: "public"
        ),
        auth: .init(
            storage: MyCustomAuthStorage()
        ),
        global: .init(
            headers: [HTTPField.Name("x-my-custom-header")!: "my-app-name"],
            http: .init(transport: URLSessionTransport(session: URLSession.myCustomSession))
        )
    )
)
```

### Sign in and track the session

```swift
// Sign in. The session is stored for you.
try await client.auth.signIn(email: "user@example.com", password: "secret")

// React to every change: sign-in, sign-out, token refresh, and more.
for await change in client.auth.events() {
    print(change.event, change.session?.user.email ?? "signed out")
}
```

In SwiftUI, `AuthModel` (iOS 17, macOS 14, tvOS 17, watchOS 10, visionOS 1 or later) is an
`@Observable` view of the session. Gate your root view on its `status`:

<!-- snippet: no-compile -->
```swift
@State private var auth = AuthModel(client: client.auth)

var body: some View {
    switch auth.status {
    case .loading: ProgressView()
    case .signedOut: SignInView()
    case .signedIn: HomeView()
    }
}
```

Send every auth link that opens your app to `handleRedirect`. It handles OAuth callbacks,
magic links, and password-reset links, and it is safe to call twice with the same URL. A
password-reset link signs the user in, so check the result to show an "update password" screen:

<!-- snippet: no-compile -->
```swift
.onOpenURL { url in
    Task {
        if case .signedIn(_, verification: .recovery)? = try await client.handleRedirect(url) {
            isPasswordRecovery = true
        }
    }
}
```

On Apple platforms the session is stored in the Keychain. On iOS, tvOS, watchOS and visionOS it
stays on the device. On Linux, Android and Windows the default storage keeps the session in
memory, so pass your own `AuthStorage` to keep it across launches.

### Query the database

```swift
struct Todo: Codable {
    let id: Int
    let task: String
}

// Read rows. The result decodes as the type you ask for.
let todos: [Todo] = try await client.from("todos")
    .select()
    .eq("is_done", value: false)
    .order("id")
    .execute()
    .value

// Insert a row, and get it back.
let created: Todo = try await client.from("todos")
    .insert(["task": "Write the docs"])
    .select()
    .single()
    .execute()
    .value
```

### Upload a file

```swift
let avatars = client.storage.from("avatars")

try await avatars.upload(path: "user123.png", data: Data("hello".utf8))
let data = try await avatars.download(path: "user123.png").data()
```

### Listen for Realtime messages

```swift
let channel = await client.channel("room:42")
let messages = await channel.broadcasts(event: "message")

try await channel.subscribe()
for await message in messages {
    print(message)
}
```

### Invoke an Edge Function

```swift
struct Answer: Decodable { let text: String }

// JSON in, typed JSON out
let answer: Answer = try await client.functions.invoke("ask", body: .json(["prompt": "hi"]))

// Raw response: status, headers, bytes
let response = try await client.functions.invoke("report", options: .init(method: .get))
print(response.status, response.body.count)
```

### Stream a response

```swift
let response = try await client.functions.stream("chat", body: .json(["prompt": "hi"]))
for try await chunk in response.body {
  // chunk boundaries follow the network; frame server-sent events yourself
}
```

### Generate database types

`supabase gen types --lang swift` writes `@Table` structs for your schema:

```bash
supabase gen types --lang swift --local > Sources/App/Database.swift
```

The typed query API that uses these structs is experimental: its shape can change in a minor
release, and a file that queries with them needs `@_spi(Experimental) import Supabase`. The
[Typed Queries](Sources/PostgREST/PostgREST.docc/TypedQueries.md#why-the-api-is-experimental)
article says why, and when that ends.

The generated file imports `PostgrestMacros`, which the `Supabase` product does not include. Add
both products to the target that compiles it:

<!-- snippet: no-compile -->
```swift
.target(
    name: "App",
    dependencies: [
        .product(name: "Supabase", package: "supabase-swift"),
        .product(name: "PostgrestMacros", package: "supabase-swift"),
    ]
)
```

In Xcode, add the `PostgrestMacros` library to the app target with the `Supabase` library.
Xcode asks you to trust its macro plugin at the first build and after each update. A command-line
or CI build cannot ask: pass `-skipMacroValidation` to `xcodebuild`.

`supabase gen types --lang swift` runs the `supabase-typegen` executable from this repository. By default, Supabase CLI versions
that bundle `@supabase/typegen` 0.7.0 or later download the prebuilt `supabase-typegen` of the
supabase-swift version that your `Package.resolved` pins, check it, cache it and run it. This needs
no Swift toolchain. Prebuilt binaries exist for macOS (arm64 and x86_64) and Linux x86_64 with
glibc 2.35 or newer. Before the CLI runs a downloaded binary, it checks all of these:

- The release's build provenance attestation verifies against the Sigstore public-good trust root,
  and this repository's `typegen-binaries.yml` workflow on `main` signed it.
- The attestation covers the archive's SHA-256 under the archive's name.
- The workflow ran on the commit your `Package.resolved` pins, which is the commit the version's
  tag points at.
- `supabase-typegen --version` prints the pinned version.

A failed check stops the run, and nothing goes into the cache. Before each later run, the CLI
checks the cached binary against the digest it stored. The download needs network access to
github.com, to tuf-repo-cdn.sigstore.dev for the trust root and, for releases without
`<archive>.sigstore.json` assets (3.0.0-alpha.4), to api.github.com. Set `GITHUB_TOKEN` if
GitHub's rate limit of 60 anonymous API calls an hour gets in the way. The check covers only this
download: the macOS binary is not notarized, and the CLI runs no `supabase-typegen` from your
`PATH`.

To choose another source, pass `--swift-typegen-source` with a version, a branch, a full commit SHA,
or a local checkout. A version gets that release's prebuilt binary. A branch or a commit is built
from supabase-swift's source with your own `git` and Swift 6.2 (Xcode 26) or newer, and cached per
commit. A local checkout is built the same way, but never cached. The CLI also builds a version from
source, and prints why on standard error, when your platform has no prebuilt binary (for example
Linux arm64, or a Linux with an older glibc or musl), when the release has no archive for your
platform or no attestation (3.0.0-alpha.3 and earlier), or when its attestation names another commit
than the pinned one. Any other failed check, such as a wrong signer, digest or version, stops the
run: the CLI does not build around it. Before it builds a version, a branch or a commit, the CLI
checks that the commit is supabase-swift's own: the version tag must point at it, or it must be on
the upstream branch. It does not build a commit from a fork or a pull request. A local checkout
skips this check, because the CLI builds that working tree as it is, with any uncommitted changes.
Windows is not supported.

The first source build for a commit takes a few minutes, mostly to compile swift-syntax: about 5.5
minutes on an Apple M3 with Swift 6.4, and 4.5 to 5.3 minutes on Linux aarch64 with Swift 6.2.4 in
Docker. The CLI prints a line to standard error when the build starts. A prebuilt binary is cached
per version and commit, and a source build per commit. Later runs for a version pin in
`Package.resolved` or a full SHA use the cache and need no network. A version passed to
`--swift-typegen-source`, a branch or the latest release is resolved with `git ls-remote` on every
run, which needs network access, and then uses the cache when it holds that commit or version. A
local checkout is never cached: it runs `swift build` on every run, which is incremental after the
first. To avoid a download or a build on a CI machine, keep the cache directory
(`$XDG_CACHE_HOME/supabase/typegen`, or `~/Library/Caches/supabase/typegen` on macOS and
`~/.cache/supabase/typegen` elsewhere) between runs.

A column that the database fills when an insert leaves it out is optional in the generated `Draft`
(`@Default`): a column with a `DEFAULT`, a `GENERATED BY DEFAULT AS IDENTITY` column, and every
column of a view that accepts inserts. A `BEFORE INSERT` trigger can fill a
`NOT NULL` column that has no `DEFAULT`, but the catalog does not show which columns it sets. Mark
each such column with a line that holds only `@hasDefault` in its comment:

```sql
comment on column asset_values.fx_rate is '@hasDefault';
```

A `nil` field leaves the column out of the request, so the trigger fills it. A value you set is
sent, and the trigger receives it. The directive needs a Supabase CLI that bundles
`@supabase/typegen` 0.6.3 or later (postgrest-typegen 0.11.0).

supabase-swift 2.x has no generator. When your `Package.resolved` pins a 2.x version, the run
fails with a request to update to 3.0.0-alpha.1 or newer.

Supabase CLI 3.3.0 and later with an older `@supabase/typegen` (0.4.0 to 0.6.x) build every
version from source, as described above for a branch or a commit. Supabase CLI 3.2.0 and earlier
download the prebuilt `supabase-typegen` from the release and do not check it. Upgrade the CLI.
Supabase CLI 3.3.0 and later with `@supabase/typegen` 0.4.0 to 0.6.x also run `git ls-remote` for
a version passed to `--swift-typegen-source` before they check the cache, so those runs always need
network access. When Supabase CLI 3.2.0 and earlier cannot download the binary, for example without
network access, they use the `supabase-typegen` on your `PATH`. For that case, each release carries
prebuilt binaries with checksums and build provenance. Install the build that matches the
supabase-swift version your project uses:

<!-- x-release-please-start-version -->
```bash
VERSION=3.0.0-alpha.5 # your supabase-swift version
ASSET=supabase-typegen-macos-universal.tar.gz # or supabase-typegen-linux-x86_64.tar.gz
URL="https://github.com/supabase/supabase-swift/releases/download/v$VERSION"
TMP=$(mktemp -d)
curl -fsSL -o "$TMP/$ASSET" "$URL/$ASSET" -o "$TMP/SHA256SUMS" "$URL/SHA256SUMS"
mkdir -p ~/.local/bin
# Optional, with the GitHub CLI: uncomment to also check the build provenance before tar runs.
# gh attestation verify "$TMP/$ASSET" --repo supabase/supabase-swift \
#   --signer-workflow supabase/supabase-swift/.github/workflows/typegen-binaries.yml &&
(cd "$TMP" && if command -v sha256sum >/dev/null; then sha256sum --ignore-missing -c SHA256SUMS
  else shasum -a 256 --ignore-missing -c SHA256SUMS; fi) &&
  tar -xzf "$TMP/$ASSET" -C ~/.local/bin &&
  ~/.local/bin/supabase-typegen --version
```
<!-- x-release-please-end -->

The checksum tool (`sha256sum`, or `shasum` on macOS) checks the archive against the release's
`SHA256SUMS` before `tar` extracts it. That catches a damaged download, but `SHA256SUMS` comes from
the same release, so it cannot catch someone who replaces both files. The build provenance can:
uncomment the two `gh attestation verify` lines to check that this repository's typegen release
workflow built the archive. The attestation does not name the release version, so check that the
last line prints the version you asked for. Releases up to 3.0.0-alpha.3 have checksums but no
attestation.

Put `~/.local/bin` on your `PATH` if it is not there yet.

On macOS, a binary you download with a browser is quarantined, and Gatekeeper blocks it. `curl`
does not set the quarantine flag. To clear it from a browser download, run
`xattr -d com.apple.quarantine ~/.local/bin/supabase-typegen`.

Additional examples are available in the [Examples](https://github.com/supabase/supabase-swift/tree/main/Examples) directory.

## Documentation

- [API documentation](https://swiftpackageindex.com/supabase/supabase-swift/documentation/supabase)
  on the Swift Package Index. It has a guide for each library: getting started, error handling,
  standalone use, and testing with a stub transport.
- [V3 migration guide](V3_MIGRATION.md), to move an app from v2.
- [Examples](https://github.com/supabase/supabase-swift/tree/main/Examples).

CI compiles the Swift snippets in this file, except the `Package.swift` and SwiftUI fragments. See
[DEVELOPMENT.md](DEVELOPMENT.md#documentation).

## Support Policy

### Xcode

We only support Xcode versions that are currently eligible for submitting apps to the App Store. Once a specific version of Xcode is no longer supported, its removal from Supabase **won't be treated as a breaking change** and will occur in a minor release.

### Swift

The minimum supported Swift version corresponds to the minor version released with the oldest-supported Xcode version. When a Swift version reaches its end of support, it will be dropped in a **minor release**, and **this won't be considered a breaking change**.

### Platforms

We maintain support for the four latest major versions of each platform, including the current version.

When a platform version is no longer supported, Supabase will drop it in a **minor release**, and **this won't count as a breaking change**. For instance, iOS 14 will no longer be supported after the release of iOS 18, allowing its removal in a minor update.

For macOS, the named yearly releases are treated as major versions for this policy, regardless of their version numbers.

> [!IMPORTANT]
> Android, Linux and Windows work but aren't officially supported, and may stop working in future versions of the library.

## Supabase Service Compatibility

The Supabase Swift SDK only guarantees compatibility with the latest release of each Supabase service, unless a minimum supported version is explicitly listed below.

Older service releases are supported on a best-effort basis, but compatibility is not guaranteed.

If you self-host Supabase, we recommend upgrading your services to their latest releases when upgrading the SDK.

| Service   | Library                          | Server releases                                                            | Lowest supported version |
| --------- | -------------------------------- | -------------------------------------------------------------------------- | ------------------------ |
| Auth      | [`Auth`](Sources/Auth)           | [supabase/auth](https://github.com/supabase/auth/releases)                 | Latest release           |
| Storage   | [`Storage`](Sources/Storage)     | [supabase/storage](https://github.com/supabase/storage/releases)           | Latest release           |
| Functions | [`Functions`](Sources/Functions) | [supabase/edge-runtime](https://github.com/supabase/edge-runtime/releases) | Latest release           |
| PostgREST | [`PostgREST`](Sources/PostgREST) | [PostgREST/postgrest](https://github.com/PostgREST/postgrest/releases)     | Latest release           |
| Realtime  | [`Realtime`](Sources/Realtime)   | [supabase/realtime](https://github.com/supabase/realtime/releases)         | Latest release           |

## Contributing

We welcome contributions! Please see the steps below.

1. Fork the repo and clone it locally.
2. Create a feature branch (`git checkout -b feature/my-feature`).
3. Make your changes and add tests.
4. Run `./scripts/format.sh` to format Swift code.
5. Run `PLATFORM=IOS XCODEBUILD_ARGUMENT=test ./scripts/xcodebuild.sh` to verify tests pass.
6. Commit using [Conventional Commits](https://www.conventionalcommits.org/) (e.g. `feat(auth): add PKCE support`).
7. Open a pull request against `main`.

## Support

- **Documentation**: [supabase.com/docs/reference/swift](https://supabase.com/docs/reference/swift/introduction)
- **Community**: [GitHub Discussions](https://github.com/supabase/supabase/discussions)
- **Issues**: [GitHub Issues](https://github.com/supabase/supabase-swift/issues)
- **Discord**: [Supabase Discord](https://discord.supabase.com)

## License

This project is licensed under the MIT License — see the [LICENSE](./LICENSE) file for details.

---

<div align="center">

**[Website](https://supabase.com) • [Documentation](https://supabase.com/docs) • [Community](https://github.com/supabase/supabase/discussions) • [Twitter](https://twitter.com/supabase)**

</div>
