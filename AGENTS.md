# supabase-swift

The Supabase SDK for Swift (Auth, PostgREST, Realtime, Storage, Functions). It mirrors supabase-js.

## Commands

- Test: `./scripts/swift-test.sh [--filter <Suite>]`. Plain `swift test` does not compile the
  tests on macOS. In a new worktree the first run builds everything and takes more than 10
  minutes, even with `--filter`, so run it in the background.
- Before you commit: `./scripts/precommit.sh`. It formats, lints, and checks docs and the public
  API against `sdk-compliance.yaml`. Use Xcode 26.x (Swift 6.3), not Xcode 27: set
  `DEVELOPER_DIR` to your installed Xcode 26, for example
  `/Applications/Xcode-26.4.0.app/Contents/Developer`, and put its toolchain's `usr/bin` first
  on `PATH`, since a swiftly 6.4 toolchain drops SPI symbols. Run
  `npm ci --prefix tools/node` once per worktree.
- `supabase start` in a project under `Tests/IntegrationTests` adds lines to its `.gitignore`
  and leaves `supabase.lock`. Before you commit, remove the lines it added (keep your own) and
  delete `supabase.lock`. `Tests/IntegrationTests/supabase/.supabase.lock.lease` is a tracked
  file: from the repository root, restore it with `git restore --source=HEAD --staged --worktree
  Tests/IntegrationTests/supabase/.supabase.lock.lease` and do not delete it. In the
  `supabase-secure-email-change` and `supabase-eddsa` projects, `supabase.lock` and
  `.supabase.lock.lease` are both untracked: delete both.
- `Tests/IntegrationTests/Postgrest/Generated.swift` is not checked in CI. A new test table that
  only untyped integration tests use does not need the file regenerated.
- `./scripts/refresh-typegen-fixtures.sh` introspects with the postgrest-typegen at the commit
  checked out in `SDK_DIR`, and stops if `packages/postgrest-typegen` has uncommitted changes. It
  rewrites the metadata fixtures and writes that commit into `provenance.json`. Refresh from a
  merged `supabase/sdk` commit before a PR merges. The script does not touch the goldens:
  record them with `SUPABASE_TYPEGEN_RECORD=1 swift test --package-path tools/supabase-typegen
  --filter EmitterTests`, which fails on purpose, then run the tests again without the variable.
- `./scripts/test-integration.sh` stops at the first project with a failing test, so the
  secure-email-change and EdDSA projects do not run. Re-run them by hand after such a failure.
  To run one suite by hand, set `SUPABASE_URL` and `MAILPIT_URL` from `./scripts/stack-env.sh`
  explicitly. In `Tests/IntegrationTests`, pass `--skip verifyOTPForSecureEmailChange --skip
  claimsVerifiesEdDSALocallyAgainstJWKS`, as `test-integration.sh` does: those two tests need their
  own projects. `claimsVerifiesEdDSALocallyAgainstJWKS` can fail when the EdDSA project runs twice
  in a row, because the second run makes a new key.
- After a change to a public type that tests use, the test build can fail to link with undefined
  symbols from stale integration-test objects. `touch` those test files and build again.
- A stopped test run can leave `swiftpm-testing-helper` holding the `.build` lock. Find it with
  `pgrep -fl swiftpm-testing-helper` and stop only the one under this worktree's path
  (`kill <pid>`), since other worktrees' test runs use the same helper.
- A change to the supabase-typegen header changes `EmitterTests` and four goldens, three of them
  root test sources (`Tests/SupabaseTypegen*/Generated.swift`). Record them with
  `SUPABASE_TYPEGEN_RECORD=1`.
- A test run in the root package rewrites the root `Package.resolved`. A run inside
  `tools/supabase-typegen` does not, but it can update that package's own tracked
  `Package.resolved`. Before you commit, run `git diff` and `git diff --cached` from the repository
  root, with both paths (`Package.resolved` and `tools/supabase-typegen/Package.resolved`). Revert
  one only if the change is not an intended dependency update.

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
- Do not add the `guardrail-change-ok` or `api-break-false-positive` label. Only a maintainer
  adds them. To pass a failing check, fix the code, not the check: do not edit a lint or format
  config, a check script, the compliance baseline, or a snapshot, and do not disable a test,
  unless the task asks for it. Say so in the PR description when it does.
