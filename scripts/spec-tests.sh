#!/usr/bin/env bash
# Usage: spec-tests.sh [--check [--json] [--baseline <file>]] [--specs <reference>]
#
# Creates and updates the spec tests in Tests/IntegrationTests/Spec: the tests of the scenarios in
# the capability specs of supabase/sdk, which every SDK implements.
#
# A capability gets one test file when sdk-compliance.yaml says the SDK implements it and its spec
# has scenarios. Each scenario gets one stub, marked `.notImplemented`. In a file that is there
# already, the script adds a stub for each new scenario, moves the link of a test whose scenario
# was reworded, and marks a test whose scenario is retired. It changes no other line, so the bodies
# stay as you wrote them.
#
# With --check, it writes nothing and compares the tests with the specs. Something broken fails it:
# an id the spec does not know, an id twice, a test without its link. A file that is only behind
# the spec is reported. --json prints one row per test. --baseline <file> names the --json output
# of a check of the base branch: what that does not have fails too.
#
# --specs names the specs to read: a branch, a tag or a commit of supabase/sdk, which is fetched
# from GitHub, or the folder of a checkout of it. Without it, the script reads the branch below.
#
# The sync and the check are the npm package @supabase/sdk-spec-test-sync of supabase/sdk, which
# every SDK shares. npx gets it from npm, in the version the weekly sync runs. What a test file and
# a stub look like in Swift, and which tests a file holds, is this repository's own: the generator
# and the reader, two Swift programs in tools/spec-tests. See tools/spec-tests/README.md.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TOOLS=tools/spec-tests
WORKFLOW=.github/workflows/sync-compliance.yml

# TODO: `main`, once supabase/sdk#422 is merged. Until then only this branch has the tests.
DEFAULT_SPECS=feature/test-generator

COMMAND=sync
if [ "${1:-}" = "--check" ]; then
  COMMAND=check
  shift
fi

HAS_SPECS=false
for ARGUMENT in "$@"; do
  case "$ARGUMENT" in
    --specs | --specs=*) HAS_SPECS=true ;;
  esac
done
if [ "$HAS_SPECS" = false ]; then
  set -- --specs "$DEFAULT_SPECS" "$@"
fi

for PROGRAM in npx swift; do
  if ! command -v "$PROGRAM" > /dev/null; then
    echo "$PROGRAM is not installed. See \"Setup\" in $TOOLS/README.md." >&2
    exit 1
  fi
done

# Run from the root, so the report names the test files as git does.
cd "$ROOT"

# The version of the package that the weekly sync runs, so both write the same files.
VERSION="$(sed -n 's/^ *spec-tests-version: *//p' "$WORKFLOW" | tr -d "\"'")"
if [ -z "$VERSION" ]; then
  echo "$WORKFLOW names no spec-tests-version." >&2
  exit 1
fi

# The sync runs the generator and the reader with `swift run --quiet`, which says nothing while it
# builds. So build both first, where a compile error shows. Nothing goes to the standard output,
# which belongs to the report of the sync.
if [ ! -d "$TOOLS/.build" ]; then
  echo "Building the generator and the reader. The first build takes a minute." >&2
fi
swift build --quiet --disable-automatic-resolution --package-path "$TOOLS" >&2

npx --yes "@supabase/sdk-spec-test-sync@$VERSION" "$COMMAND" --config "$TOOLS/spec-tests.yaml" "$@"
