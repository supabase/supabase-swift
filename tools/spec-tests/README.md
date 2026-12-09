# Capability Matrix Spec Tests

This module contains the Swift sync logic and test generator for the capability matrix spec 
tests located in [`Tests/IntegrationTests/Spec`](../../Tests/IntegrationTests/Spec).

A capability spec in [supabase/sdk](https://github.com/supabase/sdk) ends with a `## Tests` 
section. Every Supabase SDK tests the same scenarios, including Swift. A spec test is the test 
of one of these scenarios. It holds the id of its scenario, so the same string finds the test in 
every SDK.

One tool does the work: `spec-tests`, from the package `@supabase/spec-test-sync` in supabase/sdk.
Every SDK runs the same one. It reads the specs, decides which tests are missing, generates their
stubs, and creates and edits the test files.

The SDK tool is language agnostic, so the logic in his module must define how Swift tests are read
and written, this is done using a Reader and Generator:

- [`generator.mjs`](generator.mjs): what a test file and a stub look like in Swift. It extends
  the `SpecTestGenerator` class of the package and only returns text.
- [`reader.mjs`](reader.mjs): which spec tests a Swift test file holds, and in which state.
- [`spec-tests.config.mjs`](spec-tests.config.mjs): where the test files go, and which
  capability areas have spec tests.

> **Prototype.** The package is not on npm yet. `package.json` links it from a checkout of
> supabase/sdk next to this repository, on its `feature/test-generator` branch.

## Setup

Needs git, bun and npm. Run the commands from the root of this repository.

```bash
# 1. Check out supabase/sdk next to this repository, as ../sdk, on the branch with the package:
git clone --branch feature/test-generator https://github.com/supabase/sdk.git ../sdk

# 2. Build the package there, once and after every change there:
(cd ../sdk/packages/capability-matrix && bun install)
(cd ../sdk/packages/spec-test-sync && bun install && bun run build)

# 3. Link it into this folder, once:
npm install --prefix tools/spec-tests
```

`npm install` fails until steps 1 and 2 are done.

With a checkout of supabase/sdk that you already have, skip the clone:

- **At `../sdk`:** switch it to the branch with `git -C ../sdk switch feature/test-generator`.
- **Somewhere else:** link it with `ln -s <absolute path of your checkout> ../sdk`.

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

The specs come from the checkout at `../sdk`, as it is checked out. The script prints the commit it
read. The link above each new stub names that commit, so push the commit before you share the test
file, or the links lead nowhere.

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
