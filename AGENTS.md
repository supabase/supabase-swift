# supabase-swift

The Supabase SDK for Swift (Auth, PostgREST, Realtime, Storage, Functions). It mirrors supabase-js.

## Commands

- Test: `./scripts/swift-test.sh [--filter <Suite>]`. Plain `swift test` does not compile the
  tests on macOS.
- Before you commit: `./scripts/precommit.sh`. It formats, lints, and checks docs and the public
  API against `sdk-compliance.yaml`. Use Xcode 26.x (Swift 6.3), not Xcode 27.

## Rules that no check catches

- A change to behavior that a capability spec describes starts with a spec change in
  `supabase/sdk` (`packages/capability-matrix/specs/`). Land the spec first.
- Follow the [SDK engineering principles](https://github.com/supabase/sdk/blob/main/docs/principles.md):
  a thin client, validation and defaults in the service, decoding that accepts new values.
- Add a test for each behavior you change.
- Give each new public symbol a `///` summary. A public `throws` function also gets a `- Throws:`
  line.
- A commit title is a Conventional Commit. A breaking change (`!`) also needs an entry in the
  migration guide (see the `writing-migration-guides` skill).

## Read when it applies

- [CODE_STYLE.md](CODE_STYLE.md): before you add or change public API.
- [ARCHITECTURE.md](ARCHITECTURE.md): before you add a module, a dependency, or a cross-module type,
  or touch the HTTP layer, concurrency, or logging.
- [CONTRIBUTING.md](CONTRIBUTING.md): `sdk-compliance.yaml` and v2 hotfixes.
- [DEVELOPMENT.md](DEVELOPMENT.md): integration tests, the local stack, Android, mutation testing.
- [tools/supabase-typegen/README.md](tools/supabase-typegen/README.md): before you touch the
  generator, the `@Table` macros, or an integration migration.
- [RELEASE.md](RELEASE.md): before you touch versions, `CHANGELOG.md`, or release workflows.
