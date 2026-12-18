# Capability Matrix Spec Tests

This module contains the Swift sync logic and test generator for the capability matrix spec
tests located in [`Tests/IntegrationTests/Spec`](../../Tests/IntegrationTests/Spec).

A capability spec in [supabase/sdk](https://github.com/supabase/sdk) ends with a `## Tests`
section. Every Supabase SDK tests the same scenarios, including Swift. A spec test is the test
of one of these scenarios. It holds the id of its scenario, so the same string finds the test in
every SDK.

One tool does the work: `spec-tests`, from the npm package `@supabase/sdk-spec-test-sync` of
supabase/sdk. Every SDK runs the same one. It reads the specs, decides which tests are missing,
generates their stubs, and creates and edits the test files.

The SDK tool is language agnostic, so this module defines how Swift tests are written and read,
with a generator and a reader. Both are Swift programs, in one Swift package: this folder.

| File                                                                             | What it is                                                                                                                     |
| -------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------ |
| [`spec-tests.yaml`](spec-tests.yaml)                                             | The config of the tool: the folder of the test files, and the commands of the two programs                                     |
| [`Sources/SpecTestGenerator`](Sources/SpecTestGenerator/SpecTestGenerator.swift) | The generator: what a test file and a stub look like in Swift                                                                  |
| [`Sources/GenerateSpecTests`](Sources/GenerateSpecTests/main.swift)              | The generator as the program the tool runs, `generate-spec-tests`                                                              |
| [`Sources/SpecTestReader`](Sources/SpecTestReader/SpecTestReader.swift)          | The reader: which spec tests a Swift test file holds, and in which state                                                       |
| [`Sources/ReadSpecTests`](Sources/ReadSpecTests/main.swift)                      | The reader as the program the tool runs, `read-spec-tests`                                                                     |
| `Package.swift` and `Package.resolved`                                           | A package of its own, like [`tools/supabase-typegen`](../supabase-typegen): tooling of this repository, and no part of the SDK |

> **Prototype.** The tool is a dev version on npm, `0.0.x`, and the specs with tests are on the
> branch `feature/test-generator` of supabase/sdk until supabase/sdk#422 is merged. Then the specs
> are on `main`, and the first release of the tool is `0.1.0`.

## Setup

Needs git, Node 22.12 or later, and a Swift 6.2 toolchain or later. There is nothing to install:
the script gets the tool from npm with `npx`, and builds the two programs with SwiftPM.

The first run builds swift-syntax, which takes a minute.

## Commands

```bash
# sync: bring the test files in line with the specs
./scripts/spec-tests.sh
# check: compare them with the specs, write nothing
./scripts/spec-tests.sh --check
# the tests of the generator and the reader
swift test --package-path tools/spec-tests
```

The script runs the version of the tool that `spec-tests-version` names in
[`sync-compliance.yml`](../../.github/workflows/sync-compliance.yml), which is the version the
weekly sync runs.

For each capability that `sdk-compliance.yaml` lists as `implemented` or `partially_implemented`,
whose spec has scenarios, and whose area is in `spec-tests.yaml`:

- **No test file yet:** the sync writes the file, with one stub for each scenario.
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

To try a change to the tool before it is on npm, build it in a checkout of supabase/sdk and run
that build in place of the script:

```bash
node ../sdk/packages/spec-test-sync/dist/cli.js check \
  --specs ../sdk --config tools/spec-tests/spec-tests.yaml
```

## In CI

The workflow [`sync-compliance.yml`](../../.github/workflows/sync-compliance.yml) runs the sync
every Monday, after it adds new capability ids to `sdk-compliance.yaml`. When either changes a
file, it opens one pull request with both. The description holds the output of the sync.

- The specs are those of the supabase/sdk commit on the `uses:` line of the workflow.
- The tool is the version that `spec-tests-version` names, from npm. Move the commit and the
  version together: specs that are newer than the tool can need a newer tool.
- The shared workflow has Node and installs no Swift. Before the sync, it uses the action in
  [`.github/actions/spec-tests-setup`](../../.github/actions/spec-tests-setup/action.yml), which
  builds the two programs with the Swift toolchain of the runner, GitHub's `ubuntu-latest` image.
- The run syncs the files of `main` and opens its pull request against `main`.
- Every run replaces the branch of that pull request. Write the bodies in later pull requests.

The workflow [`spec-tests.yml`](../../.github/workflows/spec-tests.yml) runs when this folder, the
script or a spec test file changes:

- The tests of the generator and the reader, on Linux with Swift 6.2, the oldest toolchain the
  package supports.
- `./scripts/spec-tests.sh --check`, on the image of the weekly sync and after the same action.
  So a change that would break the weekly sync fails in its own pull request.

The format check and SwiftLint of [`ci.yml`](../../.github/workflows/ci.yml) cover the package
like the rest of the Swift code.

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
form. The call under test and everything the test asserts use public API. The sign-out tests need
no internal API. Their one test hook is the time the client reads (`@_spi(Testing)`), for an
expired stored access token.

[`SpecSupport.swift`](../../Tests/IntegrationTests/Spec/SpecSupport.swift) holds what the bodies
share. A `SpecDevice` is a device of the scenarios: a client with a storage of its own.

| Step of a scenario                    | In a body                                                    |
| ------------------------------------- | ------------------------------------------------------------ |
| "A signed-in user"                    | `SpecDevice.signedIn()`, or `signedInMocked()` under `.mock` |
| "A user signed in on two devices"     | `SpecDevice.signedInOnTwoDevices()`                          |
| "No session is stored"                | `SpecDevice.onStack()`                                       |
| "The stored access token has expired" | `device.expireStoredAccessToken()`                           |
| "The server answers … with …"         | `device.network.answerLogout(with:)`, and the like           |
| "The logout request is held"          | `device.network.holdLogoutRequests()`                        |
| "The logout request contains …"       | `device.network.logoutRequests`                              |
| "The sign-out event is emitted …"     | `device.recordEvents()`, then `ended()`                      |

A scenario template has one test for each row of its `Examples`. Each of them calls one function
for the template, at the end of the test file, with the values of its row.

### A scenario that names a server setting

A scenario is `@mock` only when no local stack can produce the server's answer. A setting of the
Auth server is not a reason to mock: the scenario names the setting in a `Given`, such as "Given
the Auth server has a session inactivity timeout", and its test runs on a stack that has it.

- The stack is a project of its own under `Tests/IntegrationTests`, such as
  [`supabase-session-limits`](../../Tests/IntegrationTests/supabase-session-limits/supabase/config.toml).
  Its `config.toml` says which settings it changes.
- The tests go in a suite inside the suite of the capability, named after the stack, such as
  `OnAStackWithSessionLimits`. Move a new stub there, with the link above it.
- A run on the default stack skips that suite, and a run on its stack runs nothing else:
  `--skip SessionLimits` and `--filter SessionLimits`. `./scripts/test-integration.sh` and CI do
  both. "Working with Integration Tests" in [DEVELOPMENT.md](../../DEVELOPMENT.md) has the commands
  for one stack.

## A new area

`output` in `spec-tests.yaml` lists every capability area with the folder of its test files. Only
the areas that are not commented out get spec tests. For a new one, uncomment its line. Every
area goes to the same folder, because the name of a test file holds the area.

## The generator and the reader

[`SpecTestGenerator.swift`](Sources/SpecTestGenerator/SpecTestGenerator.swift) decides the file
name, the type name, the function names and the form of a stub: a capability becomes a file, and
a scenario or a row of a scenario template becomes a stub.

- **Nothing formats what it returns.** Its text has to pass `swift format lint --strict` and
  `swiftlint lint --strict` as it is. After a change to it, run both on a file the script created.
- **It parses its own text** with SwiftSyntax before it answers. Text that is no Swift fails the
  run and never reaches a file.
- **The Swift parser says what a legal name is.** A name that is none, such as a keyword or one
  that starts with a digit, gets the prefix `spec`. So does a name that starts with `test`, which
  SwiftLint forbids on a `@Test` function.

[`SpecTestReader.swift`](Sources/SpecTestReader/SpecTestReader.swift) finds the spec tests in a
Swift file by the traits of [`SpecTest.swift`](../../Tests/IntegrationTests/Spec/SpecTest.swift).
The sync sees the tests of this repository only through it. A change to the traits, or a new way
to write them, needs a change to the reader and a case in
[`SpecTestReaderTests.swift`](Tests/SpecTestReaderTests/SpecTestReaderTests.swift).

- **It parses, and does not resolve.** It reads the syntax tree of a file with SwiftSyntax, so it
  knows what is a string, a comment or an attribute. It never looks at where a file is: the sync
  reads its own result back before it writes it, from a copy in a temporary folder.
- **`.notImplemented` on a `@Suite`** counts for each test in that suite, and in the suites inside
  it, that has no state marker of its own.
- **A reason or an issue that is no plain string** is left out, and the check reports it as
  missing.
- **A file that does not parse fails the run.** A test the reader leaves out does not exist for the
  sync, which would then add a second stub for it.

The tool runs both as programs, in this folder, the folder of the config. `spec-tests.yaml` holds
the commands:

```bash
# The request of the sync on the standard input: the capabilities that need spec tests.
swift run --quiet --disable-automatic-resolution generate-spec-tests
# The paths of the test files as arguments.
swift run --quiet --disable-automatic-resolution read-spec-tests <path of a test file>...
```

`swift run` builds a program first when its sources changed, with the versions in
`Package.resolved`, and never changes that file. Each program prints one JSON document. The README
of the package in supabase/sdk has the contract of both.

The sync checks the two against each other on every run: each stub the generator wrote has to read
back through the reader, once, as not implemented.
[`SpecTestGeneratorTests.swift`](Tests/SpecTestGeneratorTests/SpecTestGeneratorTests.swift) holds
the same check.
