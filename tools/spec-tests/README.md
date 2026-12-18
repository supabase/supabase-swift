# Capability Matrix Spec Tests

This module contains the Swift sync logic and test generator for the capability matrix spec 
tests located in [`Tests/IntegrationTests/Spec`](../../Tests/IntegrationTests/Spec).

A capability spec in [supabase/sdk](https://github.com/supabase/sdk) ends with a `## Tests` 
section. Every Supabase SDK tests the same scenarios, including Swift. A spec test is the test 
of one of these scenarios. It holds the id of its scenario, so the same string finds the test in 
every SDK.

One tool does the work: `spec-tests`, from the npm package `@supabase/sdk-spec-test-sync` of
supabase/sdk.
Every SDK runs the same one. It reads the specs, decides which tests are missing, generates their
stubs, and creates and edits the test files.

The SDK tool is language agnostic, so the logic in his module must define how Swift tests are read
and written, this is done using a Reader and Generator:

- [`generator.mjs`](generator.mjs): what a test file and a stub look like in Swift. It extends
  the `SpecTestGenerator` class of the package and only returns text.
- [`reader.mjs`](reader.mjs): which spec tests a Swift test file holds, and in which state.
- [`spec-tests.config.mjs`](spec-tests.config.mjs): where the test files go, and which
  capability areas have spec tests.

> **Prototype.** The package is a dev version on npm, `0.0.x`, and the specs with tests are on the
> branch `feature/test-generator` of supabase/sdk until supabase/sdk#422 is merged. Then the specs
> are on `main`, and the first release of the package is `0.1.0`.

## Setup

Needs git, Node 22.12 or later and npm. Run the command from the root of this repository.

```bash
npm ci --prefix tools/spec-tests
```

It installs the package from npm, in the version that `package.json` names. The weekly sync runs
the same version: see `spec-tests-version` in
[`sync-compliance.yml`](../../.github/workflows/sync-compliance.yml). Change both together.

## Commands

```bash
./scripts/spec-tests.sh              # sync: bring the test files in line with the specs
./scripts/spec-tests.sh --check      # check: compare them with the specs, write nothing
npm test --prefix tools/spec-tests   # the tests of the reader
```

The sync needs Node, and no Swift toolchain. For each capability that `sdk-compliance.yaml` lists as
`implemented` or `partially_implemented`, and whose spec has scenarios:

- **No test file yet:** it writes the file, with one stub for each scenario.
- **A test file:** it changes only the lines it owns.
  - It adds a stub for each scenario the file does not have, above the line
    `// spec-tests-insert: new stubs go above this line`.
  - It moves the link of a test when the text of its scenario changed under the same id, and names
    the test in its output. Only a wording fix or a clarification keeps an id: a change to what a
    scenario tests is a new id, and arrives as a new stub. So the body should still fit. Check it
    once against the new text: a clarification can show that the body followed another reading.
  - It replaces the link of a test whose scenario was retired with a line that starts with
    `// spec-test-retired:`. Delete each such test.

The specs come from supabase/sdk on GitHub. The script reads the branch `feature/test-generator`,
and `--specs <reference>` names another branch, a tag or a commit by all 40 characters. It prints
the commit it read, and the link above each new stub names that commit.

`--specs` also takes the folder of a checkout of supabase/sdk, such as `../sdk`, and reads it as
it is checked out. Push the commit there before you share the test file, or the links lead
nowhere.

The check fails on what is broken in the files: an id the spec does not know, an id twice, a test
without its link, a pending test without an issue. A file that is only behind the spec is reported
and does not fail it. With `--baseline <file>`, where the file is the output of
`./scripts/spec-tests.sh --check --json` on the base branch, what the base branch does not have
fails too. So deleting a spec test fails the check of that change.

## In CI

The workflow [`sync-compliance.yml`](../../.github/workflows/sync-compliance.yml) runs the sync
every Monday, after it adds new capability ids to `sdk-compliance.yaml`. When either changes a
file, it opens one pull request with both. The description holds the output of the sync.

- The specs are those of the supabase/sdk commit on the `uses:` line of the workflow.
- The sync is the version of the package that `spec-tests-version` names, from npm. Before it
  runs, the action in
  [`.github/actions/spec-tests-setup`](../../.github/actions/spec-tests-setup/action.yml) installs
  this folder with `npm ci`, because the config and the generator import the package.
- The run syncs the files of `main` and opens its pull request against `main`.
- Every run replaces the branch of that pull request. Write the bodies in later pull requests.

## The test file

One file per capability. `auth.session.sign_out` is `AuthSessionSignOutSpecTests.swift`.

```swift
// https://github.com/supabase/sdk/blob/<commit>/packages/capability-matrix/specs/auth/session/sign_out.md?plain=1#L388
@Test(.spec("auth.session.sign_out.local_no_session"), .notImplemented)
func localNoSession() async throws {
  specTestNotImplemented()
}
```

| Part               | Whose                                                                      |
| ------------------ | -------------------------------------------------------------------------- |
| The link           | The script's. It leads to the scenario. Leave it alone on its line         |
| `.spec("<id>")`    | The script writes it. Never change the id                                  |
| `.mock`            | The script writes it on a scenario tagged `@mock`. Leave it                |
| The state marker   | Yours, from the moment the stub is there                                   |
| The body           | Yours. So are the imports, the helpers and the order of the tests          |
| The insertion line | The script's. New stubs go above it. Keep it as the last line of the suite |

The file repeats nothing from the spec. To read the scenario, follow the link.

## Writing a body

1. Follow the link above the stub and read the scenario.
2. Write the test. Remove `.notImplemented` and the call to `specTestNotImplemented()`.
3. Run it: `./scripts/test-integration.sh`, or see "Working with Integration Tests" in
   [DEVELOPMENT.md](../../DEVELOPMENT.md) to run one suite.

A spec test is in one of four states. The markers are in
[`SpecTest.swift`](../../Tests/IntegrationTests/Spec/SpecTest.swift).

| State           | Marker                       | When                                                   |
| --------------- | ---------------------------- | ------------------------------------------------------ |
| Not implemented | `.notImplemented`            | Nobody wrote the body yet. Every new stub has it       |
| Implemented     | None                         | The test runs                                          |
| Not applicable  | `.notApplicable("<reason>")` | Swift cannot express the scenario                      |
| Pending         | `.pending("<issue>")`        | The SDK fails the scenario today, and an issue says so |

- The three markers skip the test. A skipped test is never a failure.
- A stub fails when it runs. So a stub that loses its marker and gets no body is red.
- `.notImplemented` on the `@Suite` mutes every test in the file.
- A pending test means the SDK does not meet the spec. Set the capability to
  `partially_implemented` in `sdk-compliance.yaml` in the same pull request.

A scenario tagged `@mock` in the spec has a server answer that a local stack cannot produce. Its
stub has the `.mock` trait, and its test answers the request itself, with `RecordingTransport` from
`TestHelpers`. Every other scenario runs against the local stack. The trait changes nothing when
the test runs: keep it when you write the body. A scenario never gains or loses the tag under its
id: one that moves to the local stack arrives as a new stub, and the old test is retired.

Internal API, through `@testable import Auth`, is for setup only: a `Given` that has no public
form, such as an expired stored access token. The call under test and everything the test asserts
use public API.

## The generator and the reader

[`generator.mjs`](generator.mjs) decides the file name, the type name, the function names and the
form of a stub. It is a visitor over the entries of a spec: a capability becomes a file, and a
scenario or a row of a scenario template becomes a stub. Nothing formats what it returns, so its
text has to pass `swift format lint --strict` and `swiftlint lint --strict` as it is. After a
change to it, run both on a file the script created.

[`reader.mjs`](reader.mjs) finds the spec tests in a Swift file by the traits of
[`SpecTest.swift`](../../Tests/IntegrationTests/Spec/SpecTest.swift). The sync sees the tests of
this repository only through it. A change to the traits, or a new way to write them, needs a change
to the reader and a case in [`test/reader.test.mjs`](test/reader.test.mjs).

The sync checks the two against each other on every run: each stub the generator wrote has to read
back through the reader, once, as not implemented.
