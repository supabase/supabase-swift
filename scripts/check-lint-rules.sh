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
[ "$missing" -eq 0 ] && echo "All $(wc -w <<<"$RULES" | tr -d ' ') custom SwiftLint rules fire."
exit "$missing"
