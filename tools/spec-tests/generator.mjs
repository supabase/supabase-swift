import { SpecTestGenerator } from "@supabase/sdk-spec-test-sync";

// The generator of supabase-swift: what a spec test file and a stub look like in Swift. It only
// returns text. The sync of supabase/sdk decides what is missing and writes the files.
//
// Nothing formats what it returns, so the text has to pass `swift format lint --strict` and
// `swiftlint lint --strict` as it is.

/** `lineLength` of .swift-format. Code may not be longer. A comment line, such as a link, may. */
const LINE_LENGTH = 100;

/** Names a Swift function cannot have without backticks. */
const KEYWORDS = new Set(
  [
    "Any as associatedtype await break case catch class continue default defer deinit do else",
    "enum extension fallthrough false fileprivate for func guard if import in init inout internal",
    "is let nil open operator precedencegroup private protocol public repeat rethrows return self",
    "Self static struct subscript super switch throw throws true try typealias var where while",
  ].flatMap((line) => line.split(" ")),
);

const capitalize = (word) => word.charAt(0).toUpperCase() + word.slice(1);

/**
 * `auth.session.sign_out` is `AuthSessionSignOutSpecTests`. The type and its file hold the whole
 * capability id, because the tests of every area are in one module.
 */
const typeName = (capability) =>
  `${capability.id.split(/[._]/).map(capitalize).join("")}SpecTests`;

/**
 * `local_403_bad_jwt` is `local403BadJwt`. The prefix `spec` keeps a name legal: SwiftLint's
 * `no_test_prefix` forbids `testFoo` on a `@Test` function, and a name cannot start with a digit
 * or be a keyword.
 */
function functionName(slug) {
  const [first, ...rest] = slug.split("_").filter(Boolean);
  const name = first + rest.map(capitalize).join("");
  const needsPrefix = /^test[A-Z]/.test(name) || /^[0-9]/.test(name) || KEYWORDS.has(name);
  return needsPrefix ? `spec${capitalize(name)}` : name;
}

/**
 * The attribute of a stub: the id, `.mock` for a scenario tagged `@mock`, and the not-implemented
 * marker. On one line when that fits, and one trait per line when it does not.
 */
function attribute(test) {
  const traits = [
    `.spec("${test.id}")`,
    ...(test.backend === "mock" ? [".mock"] : []),
    ".notImplemented",
  ];
  const oneLine = `  @Test(${traits.join(", ")})`;
  return oneLine.length <= LINE_LENGTH ? oneLine : `  @Test(\n    ${traits.join(",\n    ")}\n  )`;
}

export class SwiftGenerator extends SpecTestGenerator {
  path(capability) {
    return `${typeName(capability)}.swift`;
  }

  visitCapability(capability, { stubs, insertMarker }) {
    return `// Spec tests for ${capability.id}, scaffolded from supabase/sdk.
// \`./scripts/spec-tests.sh\` adds stubs and owns the link above each test.
// Everything else is yours.

import Foundation
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["INTEGRATION_TESTS"] != nil))
struct ${typeName(capability)} {
${stubs.join("\n")}
  // ${insertMarker}
}
`;
  }

  // A scenario and a row of a scenario template get the same stub, so the visits of both are the
  // ones of the base class.
  visitTest(test) {
    return `  // ${test.link}
${attribute(test)}
  func ${functionName(test.slug)}() async throws {
    specTestNotImplemented()
  }
`;
  }

  testName(test) {
    return functionName(test.slug);
  }
}
