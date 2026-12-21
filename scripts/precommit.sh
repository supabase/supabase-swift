#!/usr/bin/env bash
# Runs the checks that CI runs on every change and that need no Supabase stack: format, lint,
# lint-rule self-test, spell check, doc snippets, DocC curation, and API compliance.
# Run it before you commit. A failure names the script to read.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/format.sh
if ! git diff --quiet -- '*.swift'; then
  echo "format.sh changed files. Review and stage them." >&2
fi
swiftlint lint --strict --quiet
./scripts/check-lint-rules.sh
./scripts/check-doc-snippets.sh
./scripts/check-docc-curation.sh
./scripts/spell-check.sh
./scripts/check-compliance.sh
