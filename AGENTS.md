# supabase-swift

The Supabase SDK for Swift (Auth, PostgREST, Realtime, Storage, Functions). It mirrors supabase-js.

## Commands

- Test: `./scripts/swift-test.sh [--filter <Suite>]`. Plain `swift test` does not compile the
  tests on macOS.
- Before you commit: `./scripts/precommit.sh`. It formats, lints, and checks docs and the public
  API against `sdk-compliance.yaml`. Use Xcode 26.x (Swift 6.3), not Xcode 27: set
  `DEVELOPER_DIR` to your installed Xcode 26, for example
  `/Applications/Xcode-26.4.0.app/Contents/Developer`, and put its toolchain's `usr/bin` first
  on `PATH`, since a swiftly 6.4 toolchain drops SPI symbols. Run
  `npm ci --prefix tools/node` once per worktree.
- `supabase start` in a project under `Tests/IntegrationTests` adds lines to its `.gitignore`
  and leaves `supabase.lock`. Before you commit, remove the lines it added (keep your own) and
  delete `supabase.lock`.
- A stopped test run can leave `swiftpm-testing-helper` holding the `.build` lock. Find it with
  `pgrep -fl swiftpm-testing-helper` and stop only the one under this worktree's path
  (`kill <pid>`), since other worktrees' test runs use the same helper.

## Rules that no check catches

- A change to behavior that a capability spec describes starts with a spec change in
  `supabase/sdk` (`packages/capability-matrix/specs/`). Land the spec first.
- Follow the [SDK engineering principles](https://github.com/supabase/sdk/blob/main/docs/principles.md):
  a thin client, validation and defaults in the service, decoding that accepts new values.
- Add a test for each behavior you change.
- Give each new public symbol a `///` summary. A public `throws` function also gets a `- Throws:`
  line.
- A commit title is a Conventional Commit. A breaking change (`!`) also needs an entry in
  `V<N>_MIGRATION.md` and `docs/migrations/v<N>/<Module>.md`.
