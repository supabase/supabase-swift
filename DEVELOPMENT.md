# Development

How to build, test, lint, and run supabase-swift locally.

## Requirements

- Xcode 26.0+ (supports versions eligible for App Store submission)
- Swift 6.2+
- Supported platforms: iOS 16.0+, macOS 13.0+, tvOS 16+, watchOS 9+, visionOS 1+
- Linux is supported for building but not officially supported for production use

## Build Commands

```bash
# Build the package
swift build

# Build for specific configuration
swift build -c debug
swift build -c release

# Build with library evolution
./scripts/build-for-library-evolution.sh

# Build using Xcode
PLATFORM=IOS ./scripts/xcodebuild.sh
PLATFORM=MACOS ./scripts/xcodebuild.sh
```

## Testing Commands

### macOS test flags

On macOS, every SwiftPM command that compiles the tests needs extra flags. `./scripts/swift-test.sh`
adds them: it runs `swift test`, or `swift build --build-tests` with `--build-only`. To run
SwiftPM yourself, copy the flags from that script.

- Why: swift-snapshot-testing 1.19+ records Swift Testing attachments through cross-import
  overlays (`_Testing_Foundation`, `_Testing_AppKit`). Xcode turns them on; SwiftPM does not, so
  `SnapshotTesting` fails to compile with "requires that 'Data' conform to 'Attachable'". The
  overlays need macOS 14, hence the triple. Upstream:
  [pointfreeco/swift-snapshot-testing#1085](https://github.com/pointfreeco/swift-snapshot-testing/issues/1085).
- Linux, plain `swift build`, and Xcode (`./scripts/xcodebuild.sh`) need no flags; the script adds
  none on Linux. Library code never imports Swift Testing, so the flags affect only test builds.

```bash
# Run all tests via Swift Package Manager
./scripts/swift-test.sh

# Run tests for a specific module
./scripts/swift-test.sh --filter AuthTests
./scripts/swift-test.sh --filter StorageTests

# Run tests via Xcode
PLATFORM=IOS XCODEBUILD_ARGUMENT=test ./scripts/xcodebuild.sh

# Run integration tests (requires Supabase instance)
./scripts/test-integration.sh

# Check that code which must not compile gives the expected diagnostics (macOS and Linux).
# To re-record one, delete its `diagnostics:` closure and run the test again.
./scripts/swift-test.sh --filter CompilationTests

# Generate code coverage
DERIVED_DATA_PATH=~/.derivedData/Debug ./scripts/generate-coverage.sh

# Run mutation testing on the critical code (see "Mutation testing")
./scripts/mutation-test.sh auth
```

### Running the tests on Android

`scripts/test-android.sh` cross-compiles the unit test targets with the Swift SDK for Android,
pushes them to an attached device or emulator, and runs them there. It skips IntegrationTests and
PostgrestMacrosTests. The `android` job in `ci.yml` runs the same script on an x86_64 emulator.

One-time setup. The host toolchain must match the Swift SDK version exactly, so Xcode's own
toolchain does not work:

```bash
swiftly install 6.4.0 --use
swift sdk install https://download.swift.org/swift-6.4.0-release/android-sdk/swift-6.4.0-RELEASE/swift-6.4.0-RELEASE_android.artifactbundle.tar.gz \
  --checksum 21fb555122a3d801ad943d48df7ebffdd8824de61c25c180bb792d3edaee0b43
# Download Android NDK r30 and point ANDROID_NDK_HOME at it, then link it into the Swift SDK.
# On Linux the SDK lives under ~/.config/swiftpm/swift-sdks (or ~/.swiftpm/swift-sdks) instead.
export ANDROID_NDK_HOME=/path/to/android-ndk-r30
~/Library/org.swift.swiftpm/swift-sdks/swift-6.4.0-RELEASE_android.artifactbundle/swift-android/scripts/setup-android-sdk.sh
```

Start a device or an emulator that `adb devices` lists, then run:

```bash
# arm64 device or emulator (default)
./scripts/test-android.sh

# x86_64 emulator, one target
ARCH=x86_64 TARGETS=RealtimeTests ./scripts/test-android.sh
```

`TARGETS`, `FILTER`, `CONFIG`, `API`, and `SCRATCH_PATH` override the defaults at the top of the
script. `BUILD_ONLY=1` builds the tests and stops, with no device needed.

### Mutation testing

[swift-mutation-testing](https://github.com/ericodx/swift-mutation-testing) makes small changes
to the code, for example `<` to `<=`, and runs the tests once for each change. A change that no
test catches "survives". It shows a line that runs in a test, but whose result no test checks.

Install the tool (macOS 15+, Swift 6.2+):

```bash
brew tap ericodx/homebrew-tools
brew trust --formula ericodx/tools/swift-mutation-testing
brew install swift-mutation-testing
```

Run it with `./scripts/mutation-test.sh [auth|helpers|postgrest|realtime|realtime-core|all]`.
Each Realtime scope takes about two hours; the others take minutes to an hour. Extra options go
to the tool, for example `--min-score 80`. The list of files is the `SCOPES` array in the
script, and the settings are in `scripts/mutation-testing.yml`. Reports go to
`.mutation-testing/reports/`. A first run builds the package from scratch, so it is slow.

- Why a wrapper: the tool does not run at the repository root. It refuses
  `Supabase.xcworkspace`, because the workspace refers to the root folder itself, and a plain
  SwiftPM run cannot build the tests without the [macOS test flags](#macos-test-flags). So the
  script copies the package into `.mutation-testing/supabase-swift/` and builds it through a
  workspace that refers to that folder.
- Why `no-cache`: in version 1.7.1, the tool's coverage map leaves real tests out of a mutant's
  run, so mutants survive that the suite kills. Without the cache, each mutant runs the whole
  suite of its scheme.
- Kill a survivor with a test, never with a change to production code. Read the
  [skill](https://github.com/ericodx/swift-mutation-testing/blob/main/skills/swift-mutation-testing/SKILL.md)
  for how to read the report.
- `// swift-mutation-testing:disable-next-line` skips one line. Use it only for a mutant that
  cannot compile or cannot change behavior, and write the reason after it.

## Code Formatting

```bash
# Format all Swift files
./scripts/format.sh
```

This uses `swift-format` to automatically format code. All code should be formatted before committing.

Lint rules live in `.swift-format` at the repo root, which enables `NeverUseForceTry` and
`NeverUseImplicitlyUnwrappedOptionals` on top of the defaults. Library code must not trap on a
value a caller supplied — see SDK-1793.

The root file also enables `AllPublicDeclarationsHaveDocumentation` and
`ValidateDocumentationComments`. Every public type, function, initializer and property needs a `///` comment. A comment that has a
`- Parameters:` section must name each parameter, and must have `- Returns:` and `- Throws:` where
they apply. The lint step in CI fails on a missing one. The rules do not check enum cases, protocol
requirements, or the `- Throws:` of a comment with no `- Parameters:` section, so review those by
hand.

`Tests/.swift-format` turns all four back off. Test code has no users to crash: `try!` on a bundled
fixture is the right tool (a missing fixture should fail the run loudly, and a `static let` cannot
be `throws`), and `PostgrestMacrosTests` declares an implicitly unwrapped property on purpose, to
cover how the `@Table` macro handles that spelling.

Check the rules with:

```bash
swift-format lint --recursive --strict Sources Tests tools/supabase-typegen/Sources tools/supabase-typegen/Tests
```

Do not pass `--configuration` — swift-format finds the nearest `.swift-format` per file, and
naming one explicitly applies it everywhere, re-flagging the test code the nested config exempts.

`NeverForceUnwrap` is deliberately **not** enabled. It has no exemption for literals, so it flags
provably-safe constants like `HTTPField.Name("Prefer")!` the same as `dictionary["key"]!` — about
twenty such sites, all of which would need suppressing for no safety gain.

## Spell Checking

Spell-checking uses [cSpell](https://cspell.org), via Node/npm:

```bash
npm ci --prefix tools/node   # one-time setup (re-run only when tools/node/package-lock.json changes)
./scripts/spell-check.sh     # cspell - Swift and Markdown sources
```

Legitimate technical terms and project-specific words go in `dictionary.txt` at the repository root.

## Linting

```bash
# Lint Sources and Tests (fails on any new violation)
swiftlint lint --strict

# Autocorrect violations that SwiftLint can fix
swiftlint lint --fix
```

This uses [SwiftLint](https://github.com/realm/SwiftLint) for code-smell and
correctness rules; `swift-format` remains the source of truth for formatting,
so the SwiftLint config (`.swiftlint.yml`) disables the purely stylistic rules
that overlap with it. Install SwiftLint locally with `brew install swiftlint`.

Realtime tests must not wait by yielding (`Task.yield()` or `Task.megaYield()` loops); they
wait on a stream, a status or a frame with a bounded timeout (see `RealtimeTestHost` in
`Tests/RealtimeTests`). CI runs the check; run it locally with:

```bash
./scripts/check-no-yield-loops.sh
```

## Documentation

```bash
# Test documentation build
./scripts/test-docs.sh
```

Ensures that the DocC documentation builds without broken links, and that each article in a
`.docc` catalog is linked from the landing page of its catalog
(`./scripts/check-docc-curation.sh`).

### Compiled snippets

The Swift snippets of `README.md` are compiled with the tests. `./scripts/check-doc-snippets.sh`
copies each ` ```swift ` fence into `Tests/DocSnippetsTests/READMESnippets.swift`, one function for
each snippet, so `swift build --build-tests` fails when a snippet no longer compiles.

```bash
# After you change a snippet in README.md
./scripts/check-doc-snippets.sh --update
```

- CI fails when the generated file does not match `README.md`.
- A snippet can use `client`, a `SupabaseClient`. Put other names that an app defines itself in
  `Tests/DocSnippetsTests/Prelude.swift`.
- Put `<!-- snippet: no-compile -->` on the line before a fence that cannot compile on its own,
  such as a `Package.swift` fragment or a SwiftUI modifier.
- To check another Markdown file, add it to `DOCS` in the script.
- The script fails on a Swift fence that it cannot read, such as an indented one.

## Running a Local Supabase Stack

On macOS, always start local Supabase with the CLI's experimental native stack. It runs every
service as a native process, with no Docker, so it starts much faster. CI's macOS integration job
uses the same stack, so a local run matches CI. Use it for local development, the integration
tests, and the `Examples` app:

```bash
export SUPABASE_EXPERIMENTAL_STACK=1
supabase start --runtime native
```

- `supabase start` applies the migrations and the seed. You do not need `supabase db reset`
  after it.
- An older Docker stack (one started without `SUPABASE_EXPERIMENTAL_STACK`) holds the same
  ports, so the native stack fails with "Public port 54322 ... is already in use". Stop the
  Docker stack with the variable unset, from the directory that started it:

  ```bash
  env -u SUPABASE_EXPERIMENTAL_STACK supabase stop
  ```
- Linux has no native stack. There, run plain `supabase start`, which uses Docker.
- CI installs the CLI's `beta` release channel, so CLI regressions show up before they reach a
  stable release. To match CI, install it with `brew install supabase/tap/supabase-beta`. Both
  formulas install the same `supabase` binary, so run `brew unlink supabase` first if you have
  the stable CLI, and `brew unlink supabase-beta && brew link supabase` to switch back.

### Running several local projects (worktrees, agents)

The experimental stack can run one local project for each git worktree, branch, or `--stack` name
on one machine. See the CLI guide
[Running multiple local projects](https://supabase.com/docs/guides/local-development/running-multiple-local-projects).
It needs Supabase CLI v2.119.0 or later (v2.121.0 or later to change ports on a stopped project).

- **Isolation.** A local project is identified by its project root (the directory with
  `supabase/config.toml`), the git branch, and an optional `--stack` name. Two worktrees of this
  repository are two local projects, with separate ports and data. Two agents in one checkout on
  one branch share one project. Give each agent its own worktree, or its own `--stack` name:

  ```bash
  supabase start --stack test
  supabase stop --stack test
  ```
- **Dynamic ports.** The CLI uses a port in `config.toml` exactly as written, so this
  repository's integration projects (`Tests/IntegrationTests/supabase` and
  `supabase-variants`) set none. The native stack picks stable ports from 20000–32767
  for each project, so worktrees do not conflict. Do not add a `port` key back. The `Examples`
  apps still have fixed ports (their `Supabase.swift` files use `54321`), so run one of them at a
  time.
- **Find the endpoints.** Run `supabase status` in the project directory (add `--stack <name>`
  for a named project). `supabase status --env --output-format text` prints `API_URL`, `DB_URL`,
  `MAILPIT_URL`, and the other values as variables.
- **Point the tests at the project.** The integration tests read `SUPABASE_URL` and `MAILPIT_URL`
  from the environment (`Tests/IntegrationTests/DotEnv.swift`) and fall back to the Docker
  stack's ports. After `supabase start`, run:

  ```bash
  export $(scripts/stack-env.sh Tests/IntegrationTests)
  ```

  `./scripts/test-integration.sh` and CI do this for you. Run it again for each variant, which is
  a different stack with different ports. For a project started with `--stack <name>`, pass the name as a second argument:
  `scripts/stack-env.sh Tests/IntegrationTests <name>`. The script is for the experimental stack
  only; skip it on the Docker stack.
- **Manage projects.** `supabase stack list` shows every local project on the machine.
  `supabase stack logs` prints the logs of the current one. `supabase stop` keeps the data.
  `supabase stack stop --all` stops every project. `supabase stack destroy` deletes one project
  and its data; add `--stack <name>` to pick a named project.
- **Runtime.** With no `--runtime` flag, the CLI picks Docker, then Podman, then native. The
  native runtime shares the host's process table and file locks, so for many projects at once the
  CLI guide recommends Docker. This repository still uses `--runtime native` on macOS for speed.
- **`stack = true` instead of the variable.** You may set `stack = true` under `[experimental]`
  in `supabase/config.toml` in place of `SUPABASE_EXPERIMENTAL_STACK=1`. The variable wins when
  both are set. `SUPABASE_EXPERIMENTAL_STACK=0` turns the stack off for one session.
- **Database commands.** `supabase db`, `migration`, and similar commands do not accept
  `--stack`. They use the default project for the current branch. To reach a named project,
  pass its `DB_URL` as `--remote=<postgres-url>`.

## Working with Integration Tests

Integration tests require a local Supabase instance (see "Running a Local Supabase Stack"). The
`swift test` commands below use the [macOS test flags](#macos-test-flags), as CI's macOS job
does. `--eager` starts every service before `start` returns, as CI does. On Linux, or with the
Docker stack on macOS, drop the experimental-stack variable, every flag, and the
`scripts/stack-env.sh` line (the Docker stack keeps the default ports), and make sure
`SUPABASE_URL` and `MAILPIT_URL` are unset. Keep `INTEGRATION_TESTS`:

```bash
export INTEGRATION_TESTS=1  # the suites skip themselves without it
export SUPABASE_EXPERIMENTAL_STACK=1
cd Tests/IntegrationTests
supabase start --runtime native --eager
cd ../..
export $(scripts/stack-env.sh Tests/IntegrationTests)
./scripts/swift-test.sh --filter IntegrationTests --no-parallel
cd Tests/IntegrationTests
supabase stop
```

`./scripts/test-integration.sh` runs these steps for you, then every
[variant](#integration-test-variants). `./scripts/test-integration.sh main` runs the main suite
only. On macOS, run
`export $(scripts/stack-env.sh Tests/IntegrationTests)` after each `supabase start` (see "Running
several local projects"), because the native stack picks its own ports.

The CLI starts Storage without object lifecycles, object versioning, analytics (Iceberg) buckets
or a CDN purge endpoint, and has no setting for them. On the Docker stack (Linux, and CI's Linux job),
`./scripts/enable-storage-test-features.sh` recreates the storage container with them on, a stub
that records each CDN purge, and an Iceberg REST fixture (`apache/iceberg-rest-fixture`) as the
upstream catalog for analytics buckets; then `STORAGE_TEST_FEATURES=1` runs their full integration
tests. The native stack cannot, so without the variable those suites check that Storage refuses
each call instead. To run the full tests on macOS, start the Docker stack (unset
`SUPABASE_EXPERIMENTAL_STACK` and drop `--runtime native --eager`) and run the script after
`supabase start`.

### Integration test variants

Some tests need an Auth setting that the main project cannot have, because the rest of the suite
relies on its value there. Each such setting is a variant: one run of those tests against
`Tests/IntegrationTests/supabase-variants`, a minimal Auth-only project.

A variant is one file, `Tests/IntegrationTests/supabase-variants/<name>.env`. The script reads
it with `source` and uses these keys:

- `FILTER`: the `swift test --filter` for the variant's tests.
- `SETUP` (optional): a command to run from the repository root before `supabase start`.
  `$VARIANT_SUPABASE_DIR` holds the path of `supabase-variants/supabase`.
- `SUPABASE_*`: overrides of `supabase-variants/supabase/config.toml`. The CLI reads
  `SUPABASE_` plus the key path in capitals as an override of that key, on the Docker stack and
  the native stack, for example `SUPABASE_AUTH_EMAIL_ENABLE_CONFIRMATIONS` for
  `auth.email.enable_confirmations`.

The variant's tests carry the `.variant("<name>")` trait
(`Tests/IntegrationTests/IntegrationTestVariant.swift`). It enables a test only when
`INTEGRATION_TEST_VARIANT` is `<name>`, so the main run skips the test with no `--skip` flag.

| Variant | Tests | What differs |
|---|---|---|
| `secure-email-change` | `verifyOTPForSecureEmailChange` | Email confirmations on, for GoTrue's secure-email-change "single confirmation" response |
| `eddsa` | `claimsVerifiesEdDSALocallyAgainstJWKS` | Auth signs with an Ed25519 key |
| `es512` | `claimsVerifiesES512LocallyAgainstJWKS` | Auth signs with a P-521 key |
| `es384` | `claimsVerifiesES384LocallyAgainstJWKS` | Auth signs with a P-384 key |

To add a variant:

1. Add `supabase-variants/<name>.env` with a comment that says why the main project cannot have
   the setting, `FILTER`, and the overrides.
2. Add `.variant("<name>")` to its tests.

`./scripts/test-integration.sh` and CI pick up the new file. Do not add a new Supabase project,
CI step, or `--skip` flag. A variant that needs more than Auth settings (a schema, a seed, or
another service) does not fit this project; discuss it first.

To run variants alone, name them: `./scripts/test-integration.sh es512 eddsa`. The script runs
every variant even after an earlier run fails, prints a summary, and exits non-zero if any run
failed. A run fails before its tests when its setup, `supabase start`, or endpoint export fails,
and it fails when its project does not stop. A setup command writes its files under a name that
holds `$INTEGRATION_TEST_VARIANT` (for example `signing_keys.es512.json`), so two variants never
share an input. On the native stack each variant is its own stack (`--stack variant-<name>`), so
`supabase stack list` shows it. The Docker stack runs the variants one after another on one stack.

Notes on the current variants:

- `supabase gen signing-key` makes only ES256 and RS256 keys, so `scripts/gen-eddsa-signing-key.sh`
  and `scripts/gen-ecdsa-signing-key.sh` write the key sets with openssl. Each set holds an ES256
  `verify` key first, because the CLI mints the local API keys from the first key.
- The EdDSA script needs an openssl with Ed25519 support. The `/usr/bin/openssl` that macOS ships
  is an older LibreSSL without it, so on macOS install OpenSSL 3 with `brew install openssl@3`.
  The script finds Homebrew's OpenSSL on its own; set `OPENSSL` to use another binary.
- The local CLI accepts only HS256, RS256, and ES256 tokens at Auth's own endpoints, so in the
  signing-key variants Auth rejects its own access tokens (for example on `GET /user`). The tests
  check only what the client verifies on the device.
- Auth signs ES384 only from the release that includes supabase/auth#2989. On an older Auth image
  the `es384` variant fails at sign-up with "error generating jwt token".

## CI/CD

### GitHub Actions Workflows

- `ci.yml`: Runs tests on multiple platforms and Xcode versions. On pull requests, the
  `changes` job filters by changed path: Swift builds and tests run only when package sources,
  tests, manifests, or scripts change; the integration tests also run for
  `Tests/IntegrationTests/**` (migrations, seed, config); the Examples jobs also run for
  `Examples/**`. Spell check, format check, and SwiftLint always run. Pushes to `main` and
  `release/*` run everything. Edit the filters in `ci.yml` when you add a path a job depends on.
- `release.yml`: Automated releases via release-please
- `conventional-commits.yml`: Validates commit message format
- `api-stability.yml`: Fails a pull request that breaks public API without `!` or
  `BREAKING CHANGE:` in its title or a commit. A maintainer marks a false positive with the
  `api-break-false-positive` label. The job reads the title and labels when it runs, so re-run
  it after a fix.
- `guardrails.yml`: Fails a pull request that changes what the checks enforce
  (`scripts/check-guardrail-changes.sh` lists the rules) until a maintainer adds the
  `guardrail-change-ok` label. It runs the copy of the script on `main`, so a pull request
  cannot change the check that judges it. Run the script locally to see what it reports. GitHub
  blocks its `pull_request_target` trigger in public repositories by default, so a repository
  Actions policy must allow it.
- `mutation-testing.yml`: Runs `scripts/mutation-test.sh` weekly and on demand, one job per
  scope. It writes the summary to the job page and uploads the reports as artifacts. A failed
  weekly run posts to Slack, as `ci.yml` does for a failure on `main`

### Platform Testing

Tests run on:

- macOS (iOS, macOS, Mac Catalyst, tvOS, watchOS, visionOS simulators)
- Linux (build and unit tests, including the Auth suite; not fully supported)
- Android (unit tests on an x86_64 emulator; best-effort: the job may fail and does not block
  merges, see [Running the tests on Android](#running-the-tests-on-android))
- Windows is best-effort: CI has no runner for it, so the package is not build-checked there
- Multiple Xcode versions (latest and legacy)

### Code Coverage

Coverage is automatically generated for iOS tests on the main CI job and uploaded to Coveralls.

## Support Policy

- **Xcode**: Only versions eligible for App Store submission
- **Swift**: Minimum version from oldest-supported Xcode
- **Platforms**: Four latest major versions (current + 3 previous)

Dropping support for older versions is NOT considered a breaking change and happens in minor releases.

