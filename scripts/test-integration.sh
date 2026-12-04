#!/usr/bin/env bash
# Runs the integration tests against local Supabase stacks: the main suite against
# Tests/IntegrationTests, then each variant against Tests/IntegrationTests/supabase-variants.
#
#   scripts/test-integration.sh              # the main suite and every variant
#   scripts/test-integration.sh main         # the main suite only
#   scripts/test-integration.sh es512 eddsa  # these variants only
#
# A variant is one supabase-variants/<name>.env file, read with `source`. It sets:
# - FILTER: the `swift test --filter` for its tests, which carry `.variant("<name>")`.
# - SETUP (optional): a command to run from the repository root before `supabase start`.
#   VARIANT_SUPABASE_DIR holds the path of supabase-variants/supabase.
# - SUPABASE_* overrides of supabase-variants/supabase/config.toml. The CLI maps
#   SUPABASE_AUTH_EMAIL_ENABLE_CONFIRMATIONS to auth.email.enable_confirmations, and so on.
#
# Every run goes on after an earlier one fails. The script prints a summary and exits non-zero if
# any run failed. CI runs this script.
set -euo pipefail
cd "$(dirname "$0")/.."

export INTEGRATION_TESTS=1
unset INTEGRATION_TEST_VARIANT

MAIN_PROJECT=Tests/IntegrationTests
VARIANTS_DIR=Tests/IntegrationTests/supabase-variants
export VARIANT_SUPABASE_DIR="$VARIANTS_DIR/supabase"

NATIVE=false
START_FLAGS=()
SWIFT_FLAGS=()
if [[ "$(uname)" == "Darwin" ]]; then
  NATIVE=true
  export SUPABASE_EXPERIMENTAL_STACK=1
  START_FLAGS=(--runtime native --eager)
  SWIFT_FLAGS=(--triple "$(uname -m)-apple-macosx14.0" -Xswiftc -Xfrontend -Xswiftc -enable-cross-import-overlays)
fi

# Starts the project in $1, runs `swift test` with the other arguments, and stops the project.
# On the native stack, STACK names the stack, so each variant gets its own and never resumes
# another variant's settings. The Docker stack has no named stacks, so the variants share one
# there, one after another. Call it in a subshell: it sets a trap and exports variables.
run_suite() {
  local project="$1"
  shift
  local stack_args=()
  if [[ "$NATIVE" == true && -n "${STACK:-}" ]]; then
    stack_args=(--stack "$STACK")
  fi

  # shellcheck disable=SC2064 # expand now: the locals are gone when the trap runs
  trap "cd '$project' && supabase stop ${stack_args[*]-}" EXIT
  (cd "$project" && supabase start ${START_FLAGS[@]+"${START_FLAGS[@]}"} ${stack_args[@]+"${stack_args[@]}"})
  if [[ "$NATIVE" == true ]]; then
    # The native stack picks its own ports; point the tests at them.
    # Capture first: `export $(...)` would hide a failure of the script.
    local stack_env
    stack_env="$(./scripts/stack-env.sh "$project" ${STACK:+"$STACK"})"
    unset MAILPIT_URL # a project with no Mailpit must not inherit the previous one's
    # shellcheck disable=SC2086,SC2163 # one KEY=value word per line
    export $stack_env
  elif [[ "$project" == "$MAIN_PROJECT" ]]; then
    ./scripts/enable-storage-test-features.sh
    export STORAGE_TEST_FEATURES=1
  fi
  swift test ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} "$@" --no-parallel
}

run_main() {
  run_suite "$MAIN_PROJECT" --filter IntegrationTests
}

run_variant() {
  local name="$1"
  local file="$VARIANTS_DIR/$name.env"
  if [[ ! -f "$file" ]]; then
    echo "test-integration.sh: no variant '$name' ($file not found)" >&2
    return 1
  fi
  set -a
  # shellcheck source=/dev/null
  source "$file"
  set +a
  : "${FILTER:?$file sets no FILTER}"
  export INTEGRATION_TEST_VARIANT="$name"
  if [[ -n "${SETUP:-}" ]]; then
    eval "$SETUP"
  fi
  STACK="variant-$name" run_suite "$VARIANTS_DIR" --filter "$FILTER"
}

runs=("$@")
if [[ ${#runs[@]} -eq 0 ]]; then
  runs=(main)
  for file in "$VARIANTS_DIR"/*.env; do
    runs+=("$(basename "$file" .env)")
  done
fi

passed=()
failed=()
for run in "${runs[@]}"; do
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::group::$run"; else echo "==> $run"; fi
  # A plain statement, not `( ... ) || ...`: bash ignores `set -e` inside a subshell on the left
  # of `||`, so a failed `supabase start` would not stop the run.
  set +e
  if [[ "$run" == main ]]; then
    (run_main)
  else
    (run_variant "$run")
  fi
  status=$?
  set -e
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::endgroup::"; fi
  if [[ $status -eq 0 ]]; then
    passed+=("$run")
  else
    failed+=("$run")
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::error::Integration tests failed: $run"; fi
  fi
done

summary="Integration tests: ${#passed[@]} passed (${passed[*]-}), ${#failed[@]} failed (${failed[*]-})"
echo "$summary"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  {
    echo "| Run | Result |"
    echo "|---|---|"
    for run in ${passed[@]+"${passed[@]}"}; do echo "| $run | passed |"; done
    for run in ${failed[@]+"${failed[@]}"}; do echo "| $run | failed |"; done
  } >>"$GITHUB_STEP_SUMMARY"
fi
[[ ${#failed[@]} -eq 0 ]]
