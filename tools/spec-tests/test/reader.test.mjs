import assert from "node:assert/strict";
import { test } from "node:test";
import { readSpecTests } from "../reader.mjs";

const FILE = `import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct AuthSessionSignOutSpecTests {
  // https://github.com/supabase/sdk/blob/0123/specs/auth/session/sign_out.md?plain=1#L348
  @Test(.spec("auth.session.sign_out.stub"), .notImplemented)
  func stub() async throws {
    specTestNotImplemented()
  }

  @Test(.spec("auth.session.sign_out.written"))
  func written() async throws {
    #expect(Bool(true))
  }

  @Test(.spec("auth.session.sign_out.mocked"), .mock, .notImplemented)
  func mocked() async throws {
    specTestNotImplemented()
  }

  @Test(.spec("auth.session.sign_out.pending"), .pending("SDK-1234"))
  func pending() async throws {
    specTestNotImplemented()
  }

  @Test(
    .spec("auth.session.sign_out.not_applicable"),
    .notApplicable("A scope is an enum (it has three cases), not .mock or .notImplemented")
  )
  func notApplicable() async throws {
    specTestNotImplemented()
  }

  // @Test(.spec("auth.session.sign_out.in_a_comment"), .notImplemented)

  @Test
  func notASpecTest() {}

  // spec-tests-insert: new stubs go above this line
}
`;

test("reads the id, the state, the backend and the line of each spec test", () => {
  assert.deepEqual(readSpecTests(FILE), [
    { id: "auth.session.sign_out.stub", state: "not_implemented", backend: "stack", line: 6 },
    { id: "auth.session.sign_out.written", state: "implemented", backend: "stack", line: 11 },
    { id: "auth.session.sign_out.mocked", state: "not_implemented", backend: "mock", line: 16 },
    {
      id: "auth.session.sign_out.pending",
      state: "pending",
      detail: "SDK-1234",
      backend: "stack",
      line: 21,
    },
    {
      id: "auth.session.sign_out.not_applicable",
      state: "not_applicable",
      detail: "A scope is an enum (it has three cases), not .mock or .notImplemented",
      backend: "stack",
      line: 27,
    },
  ]);
});

test("a suite marked not implemented mutes the tests with no marker of their own", () => {
  const muted = FILE.replace(
    "@Suite(.enabled(",
    "@Suite(\n  .notImplemented,\n  .enabled(",
  );
  assert.deepEqual(
    readSpecTests(muted).map((found) => found.state),
    ["not_implemented", "not_implemented", "not_implemented", "pending", "not_applicable"],
  );
});

test("finds nothing in a file with no spec test", () => {
  assert.deepEqual(readSpecTests("import Testing\n\n@Test func plain() {}\n"), []);
});
