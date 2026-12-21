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
#   VARIANT_SUPABASE_DIR holds the path of supabase-variants/supabase, and
#   INTEGRATION_TEST_VARIANT the variant's name: write generated files under a name that holds
#   it, so variants never share an input.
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
if [[ "$(uname)" == "Darwin" ]]; then
  NATIVE=true
  export SUPABASE_EXPERIMENTAL_STACK=1
  START_FLAGS=(--runtime native --eager)
fi

# Stops the project in $1 (with `--stack <name>` after it, if any). Run from the EXIT trap that
# start_project sets: it keeps a failed run's status, and fails a passed run whose stop fails, so
# the next variant never starts on a project that may still be running.
stop_project() {
  local status="$1" project="$2"
  shift 2
  if ! (cd "$project" && supabase stop "$@"); then
    echo "test-integration.sh: could not stop $project $*" >&2
    if [[ $status -eq 0 ]]; then status=1; fi
  fi
  exit "$status"
}

# Starts the project in $1, points the tests at it, and stops it when the calling subshell exits.
# On the native stack, STACK names the stack, so each variant gets its own and never resumes
# another variant's settings. The Docker stack has no named stacks, so the variants share one
# there, one after another. Call it in a subshell: it sets a trap and exports variables.
start_project() {
  local project="$1"
  local stack_args=()
  if [[ "$NATIVE" == true && -n "${STACK:-}" ]]; then
    stack_args=(--stack "$STACK")
  fi

  if [[ "$NATIVE" != true && "$project" == "$VARIANTS_DIR" ]]; then
    # The Docker variants share one project. Stop whatever an interrupted earlier run left
    # running, so `supabase start` applies this variant's overrides instead of resuming another's.
    (cd "$project" && supabase stop)
  fi
  # shellcheck disable=SC2064 # expand now: the locals are gone when the trap runs
  trap "stop_project \$? '$project' ${stack_args[*]-}" EXIT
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
}

run_main() {
  start_project "$MAIN_PROJECT"
  ./scripts/swift-test.sh --filter IntegrationTests --no-parallel
  if [[ "$NATIVE" == true ]]; then
    # The client span suites compile only with the OpenTelemetry trait, so they need a second
    # build. macOS only: on Apple platforms OpenTelemetry's default context manager differs from
    # the one the Linux trait job exercises, so the trait unit suites run here too.
    ./scripts/swift-test.sh --traits OpenTelemetry \
      --filter 'PostgrestTelemetryIntegrationTests|PostgrestInstrumentationTests|TracingTests' \
      --no-parallel
  fi
}

run_variant() {
  local name="$1"
  local file="$VARIANTS_DIR/$name.env"
  if [[ ! -f "$file" ]]; then
    echo "test-integration.sh: no variant '$name' ($file not found)" >&2
    return 1
  fi
  export INTEGRATION_TEST_VARIANT="$name"
  set -a
  # shellcheck source=/dev/null
  source "$file"
  set +a
  : "${FILTER:?$file sets no FILTER}"
  if [[ -n "${SETUP:-}" ]]; then
    eval "$SETUP"
  fi
  STACK="variant-$name" start_project "$VARIANTS_DIR"
  ./scripts/swift-test.sh --filter "$FILTER" --no-parallel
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
  # Each run is a subshell with `set -e` of its own: a failed setup, start, or endpoint export
  # ends that run as failed, before its tests. `set +e` here only lets the loop go on.
  set +e
  if [[ "$run" == main ]]; then
    (set -e; run_main)
  else
    (set -e; run_variant "$run")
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
