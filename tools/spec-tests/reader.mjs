// The reader of supabase-swift: finds the spec tests in the text of a Swift test file, by the
// traits of Tests/IntegrationTests/Spec/SpecTest.swift. The sync and the check of supabase/sdk see
// the spec tests of this repository only through it, so a test it misses does not exist for them.
//
// It reads `@Test(...)` and `@Suite(...)` attributes with patterns, not with a Swift parser. It
// knows these forms:
//
//   @Test(.spec("<id>"))                                implemented
//   @Test(.spec("<id>"), .notImplemented)               not_implemented
//   @Test(.spec("<id>"), .notApplicable("<reason>"))    not_applicable
//   @Test(.spec("<id>"), .pending("<issue>"))           pending
//   @Test(.spec("<id>"), .mock, ...)                    backend mock; stack without it
//   @Suite(..., .notImplemented)                        mutes each test with no marker of its own
//
// An attribute may span lines. A line comment (`// @Test(...)`) is not read.

const ID = /\.spec\(\s*"([^"]+)"\s*\)/;
const NOT_IMPLEMENTED = /\.notImplemented\b/;
const MOCK = /\.mock\b/;
/** A string literal. Its text is cut out before a trait is looked for, so a reason cannot hold one. */
const STRING = /"(?:[^"\\]|\\.)*"/g;
const NOT_APPLICABLE = /\.notApplicable\(\s*"((?:[^"\\]|\\.)*)"\s*\)/;
const PENDING = /\.pending\(\s*"((?:[^"\\]|\\.)*)"\s*\)/;

/** The index just past the `)` that closes the `(` at `open`, or -1. String literals are skipped. */
function closeOf(text, open) {
  let depth = 0;
  for (let at = open; at < text.length; at++) {
    const character = text[at];
    if (character === '"') {
      at++;
      while (at < text.length && text[at] !== '"') {
        at += text[at] === "\\" ? 2 : 1;
      }
    } else if (character === "(") {
      depth++;
    } else if (character === ")" && --depth === 0) {
      return at + 1;
    }
  }
  return -1;
}

/** Each `<name>(...)` attribute of `text` that is not in a line comment: its text and offset. */
function attributes(text, name) {
  const found = [];
  const pattern = new RegExp(`${name}\\(`, "g");
  for (const match of text.matchAll(pattern)) {
    const lineStart = text.lastIndexOf("\n", match.index) + 1;
    if (text.slice(lineStart, match.index).includes("//")) {
      continue;
    }
    const end = closeOf(text, match.index + name.length);
    if (end !== -1) {
      found.push({ text: text.slice(match.index, end), at: match.index });
    }
  }
  return found;
}

const lineAt = (text, offset) => text.slice(0, offset).split("\n").length;

/** The state the traits of one `@Test` attribute give its test. */
function stateOf(attribute, suiteIsMuted) {
  const notApplicable = NOT_APPLICABLE.exec(attribute);
  if (notApplicable) {
    return { state: "not_applicable", detail: notApplicable[1] };
  }
  const pending = PENDING.exec(attribute);
  if (pending) {
    return { state: "pending", detail: pending[1] };
  }
  return NOT_IMPLEMENTED.test(attribute.replace(STRING, '""')) || suiteIsMuted
    ? { state: "not_implemented" }
    : { state: "implemented" };
}

/**
 * The spec tests in the text of a Swift test file.
 *
 * @param {string} text
 * @returns {import("@supabase/sdk-spec-test-sync").FoundTest[]}
 */
export function readSpecTests(text) {
  const suiteIsMuted = attributes(text, "@Suite").some((suite) =>
    NOT_IMPLEMENTED.test(suite.text.replace(STRING, '""')),
  );
  const tests = [];
  for (const attribute of attributes(text, "@Test")) {
    const id = ID.exec(attribute.text);
    if (id) {
      tests.push({
        id: id[1],
        ...stateOf(attribute.text, suiteIsMuted),
        backend: MOCK.test(attribute.text.replace(STRING, '""')) ? "mock" : "stack",
        line: lineAt(text, attribute.at + id.index),
      });
    }
  }
  return tests;
}
