#!/usr/bin/env bash
# Proves that every custom rule in .swiftlint.yml fires. It plants one violation per rule in a
# scratch copy of the layout (Sources/, Tests/) and fails when a rule reports nothing. A rule
# whose regex or `included` path stops matching would otherwise pass in silence.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/Sources/Probe" "$TMP/Tests/ProbeTests"
cp "$ROOT/.swiftlint.yml" "$TMP/.swiftlint.yml"

cat > "$TMP/Sources/Probe/Probe.swift" <<'SWIFT'
public struct FooConfig {}
public struct ProbeError: Error, Equatable {}
public func probe(headers: [String: String], wait: TimeInterval) throws(ProbeError) {}
public struct P {
  public var redirectUrl: URL?
  public var isRetryable = false
}
func coder() {
  let d = JSONDecoder()
  d.keyDecodingStrategy = .convertFromSnakeCase
}
let lock = NSLock()
@_spi(Internal) public func hidden() {}
SWIFT

# Declarations that span lines, as format.sh lays out long parameter lists.
cat > "$TMP/Sources/Probe/Multiline.swift" <<'SWIFT'
public struct M {
  public init(
    headers: [String: String],
    wait: TimeInterval
  ) throws(ProbeError) {}
}
SWIFT

# Valid code that names the banned types only in comments, strings, or internal API.
cat > "$TMP/Sources/Probe/Clean.swift" <<'SWIFT'
/// Unlike NSLock, this type keeps its state in LockIsolated.
public struct Clean {
  public let note = "NSLock"
  public var deadline: Date = Date(
    timeIntervalSince1970: TimeInterval(0)
  )
  public var ready: Bool { local(
    wait: TimeInterval(1)) }
  public init(
    headers: HTTPFields,
    wait: Duration
  ) throws {}
  func local(wait: TimeInterval) -> Bool { true }
}
SWIFT

cat > "$TMP/Tests/ProbeTests/ProbeTests.swift" <<'SWIFT'
import XCTest
@Suite struct ProbeTests {
  @Test
  func testSomething() {}
}
SWIFT

OUT="$(cd "$TMP" && swiftlint lint --quiet --config .swiftlint.yml 2>&1 || true)"
RULES="$(awk '/^custom_rules:/{on=1; next} on && /^  [a-z_]+:$/{gsub(/[ :]/,""); print}' "$ROOT/.swiftlint.yml")"

missing=0
for rule in $RULES; do
  if ! grep -q "($rule)" <<<"$OUT"; then
    echo "custom rule '$rule' did not fire on its planted violation" >&2
    missing=1
  fi
done
for rule in no_string_dictionary_headers no_public_time_interval untyped_public_throws; do
  if ! grep -q "Multiline.swift:.*($rule)" <<<"$OUT"; then
    echo "custom rule '$rule' did not fire on a declaration that spans lines" >&2
    missing=1
  fi
done
if grep "Clean.swift:" <<<"$OUT" >&2; then
  echo "custom rules fired on valid code in Clean.swift" >&2
  missing=1
fi
[ "$missing" -eq 0 ] && echo "All $(wc -w <<<"$RULES" | tr -d ' ') custom SwiftLint rules fire."
exit "$missing"
