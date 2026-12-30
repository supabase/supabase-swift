#!/usr/bin/env bash
# Usage: check-guardrail-changes.sh [<base>] [<head>]    (defaults: origin/main, HEAD)
#
# Fails when a branch changes what the checks enforce, instead of the code they check. A change
# like that can make CI green without making the code right, so a maintainer must approve it:
# the "Guardrail changes" workflow passes when the PR has the `guardrail-change-ok` label.
#
# It reports:
# - a change to a file that configures or runs a check: lint and format configs, the compliance
#   ignore list, check scripts, CODEOWNERS, and review config;
# - a deleted workflow, and a workflow edit that removes a line with `run:`, `uses:`, `scripts/`,
#   `needs:`, or a job name list entry, or adds `continue-on-error`, `|| true`, or `if: false`
#   (an edit that only adds jobs, steps, or matrix entries, or bumps an action's version, passes);
# - a symbol added to scripts/compliance-baseline.txt, which hides new public API from the
#   sdk-compliance.yaml check (a removed symbol is fine);
# - a changed or deleted snapshot under __Snapshots__ (an added one is fine);
# - an added Swift line that turns a check off: `swiftlint:disable` or `swift-format-ignore`
#   anywhere, and `.disabled(`, `withKnownIssue`, or `XCTSkip` in tests;
# - fewer `@Test` functions than the base has (a commented-out `@Test` does not count).
#
# Set ALLOW_GUARDRAIL_CHANGES=1 to report without failing.
set -euo pipefail
cd "$(dirname "$0")/.."

base="${1:-origin/main}"
head="${2:-HEAD}"
merge_base="$(git merge-base "$base" "$head")"

findings=()

guard_files=(
  ':(glob)**/.swiftlint.yml'
  ':(glob)**/.swift-format'
  '.sdk-parse-ignore'
  ':(glob)scripts/check-*.sh'
  'scripts/precommit.sh'
  'scripts/format.sh'
  'scripts/spell-check.sh'
  'scripts/swift-test.sh'
  'scripts/xcodebuild.sh'
  'scripts/test-docs.sh'
  'scripts/test-integration.sh'
  'scripts/spec-tests.sh'
  'scripts/mutation-test.sh'
  '.github/CODEOWNERS'
  '.coderabbit.yaml'
  'REVIEW.md'
)
while IFS=$'\t' read -r status path rest; do
  [[ -n "$status" ]] || continue
  [[ -n "${rest:-}" ]] && path="$path -> $rest"
  findings+=("check config changed ($status): $path")
done < <(git diff --name-status "$merge_base" "$head" -- "${guard_files[@]}")

while IFS=$'\t' read -r status path rest; do
  [[ "$status" == D* || "$status" == R* ]] || continue
  findings+=("workflow removed ($status): $path${rest:+ -> $rest}")
done < <(git diff --name-status "$merge_base" "$head" -- ':(glob).github/workflows/**')

# Prints "<file>: <line>" for each workflow edit that can skip or soften a check.
while IFS= read -r hit; do
  findings+=("workflow check weakened: $hit")
done < <(
  git diff -U0 --diff-filter=M "$merge_base" "$head" -- ':(glob).github/workflows/**' | awk '
    /^\+\+\+ / { file = substr($0, 7); next }
    /^---/ { next }
    /^[-+]/ {
      text = substr($0, 2)
      sub(/^[ \t]+/, "", text)
      sub(/[ \t]+$/, "", text)
      # An action is the same step at any version: compare `uses:` lines without the ref.
      key = text
      if (key ~ /uses:/) sub(/@.*/, "", key)
      if ($0 ~ /^-/) {
        if (text ~ /run:|uses:|scripts\/|needs:|^[a-z0-9_-]+,?$/) {
          removed[file SUBSEP key]++
          shown[file SUBSEP key] = text
        }
      } else {
        added[file SUBSEP key]++
        if (text ~ /continue-on-error|\|\| *true|if: *false/) print file ": added " text
      }
    }
    END {
      # A line removed and added back unchanged only moved.
      for (k in removed) {
        if (removed[k] <= added[k]) continue
        split(k, part, SUBSEP)
        print part[1] ": removed " shown[k]
      }
    }
  '
)

while IFS= read -r symbol; do
  findings+=("compliance baseline hides new public API: $symbol")
done < <(git diff -U0 "$merge_base" "$head" -- scripts/compliance-baseline.txt | sed -n 's/^+\([^+].*\)$/\1/p')

while IFS=$'\t' read -r status path rest; do
  [[ "$status" == A* ]] && continue
  findings+=("snapshot changed ($status): $path${rest:+ -> $rest}")
done < <(git diff --name-status "$merge_base" "$head" -- ':(glob)**/__Snapshots__/**')

# Prints "<file>:<line>: <text>" for each added Swift line that turns a check off.
while IFS= read -r hit; do
  findings+=("check turned off: $hit")
done < <(
  git diff -U0 "$merge_base" "$head" -- '*.swift' | awk '
    /^\+\+\+ / { file = substr($0, 7); next }
    /^@@ / {
      split($3, range, ",")
      line = substr(range[1], 2) + 0
      next
    }
    /^\+/ {
      text = substr($0, 2)
      in_tests = file ~ /(^|\/)Tests\//
      if (text ~ /swiftlint:disable|swift-format-ignore/ ||
        (in_tests && text ~ /\.disabled\(|withKnownIssue|XCTSkip/)) {
        sub(/^[ \t]+/, "", text)
        print file ":" line ": " text
      }
      line++
    }
  '
)

count_tests() {
  { git grep -h -E '@Test([^[:alnum:]_]|$)' "$1" -- ':(glob)Tests/**/*.swift' \
    ':(glob)tools/**/Tests/**/*.swift' || true; } \
    | { grep -v -E '^[[:space:]]*(//|/\*|\*)' || true; } | wc -l | tr -d ' '
}
base_tests="$(count_tests "$merge_base")"
head_tests="$(count_tests "$head")"
if ((head_tests < base_tests)); then
  findings+=("tests removed: $base_tests @Test functions before, $head_tests after")
fi

if ((${#findings[@]} == 0)); then
  echo "No guardrail changes."
  exit 0
fi

echo "This branch changes what the checks enforce:"
for finding in "${findings[@]}"; do
  echo "- $finding"
done
echo
if [[ "${ALLOW_GUARDRAIL_CHANGES:-0}" == 1 ]]; then
  echo "Allowed: a maintainer approved these changes."
  exit 0
fi
echo "A maintainer approves these changes with the guardrail-change-ok label. Agents must not add it."
exit 1
