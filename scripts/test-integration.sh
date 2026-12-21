#!/usr/bin/env bash
set -euo pipefail

export INTEGRATION_TESTS=1

START_FLAGS=()
SWIFT_FLAGS=()
if [[ "$(uname)" == "Darwin" ]]; then
  export SUPABASE_EXPERIMENTAL_STACK=1
  START_FLAGS=(--runtime native --eager)
  SWIFT_FLAGS=(--triple "$(uname -m)-apple-macosx14.0" -Xswiftc -Xfrontend -Xswiftc -enable-cross-import-overlays)
fi

run_suite() {
  local project="$1"
  shift
  (cd "$project" && supabase start ${START_FLAGS[@]+"${START_FLAGS[@]}"})
  if [[ "$(uname)" == "Darwin" ]]; then
    # The native stack picks its own ports; point the tests at them.
    # Capture first: `export $(...)` would hide a failure of the script.
    stack_env="$(./scripts/stack-env.sh "$project")"
    unset MAILPIT_URL # a project with no Mailpit must not inherit the previous one's
    export $stack_env
  fi
  if [[ "$(uname)" != "Darwin" && "$project" == Tests/IntegrationTests ]]; then
    ./scripts/enable-storage-test-features.sh
    export STORAGE_TEST_FEATURES=1
  fi
  trap "(cd '$project' && supabase stop)" EXIT
  swift test ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} "$@" --no-parallel
  (cd "$project" && supabase stop)
  trap - EXIT
}

run_suite Tests/IntegrationTests --filter IntegrationTests --skip verifyOTPForSecureEmailChange \
  --skip claimsVerifiesEdDSALocallyAgainstJWKS --skip claimsVerifiesES384LocallyAgainstJWKS \
  --skip claimsVerifiesES512LocallyAgainstJWKS
run_suite Tests/IntegrationTests/supabase-secure-email-change --filter verifyOTPForSecureEmailChange
./scripts/gen-eddsa-signing-key.sh Tests/IntegrationTests/supabase-eddsa/supabase/signing_keys.json
run_suite Tests/IntegrationTests/supabase-eddsa --filter claimsVerifiesEdDSALocallyAgainstJWKS
for alg in ES512 ES384; do
  ./scripts/gen-ecdsa-signing-key.sh "$alg" Tests/IntegrationTests/supabase-ecdsa/supabase/signing_keys.json
  run_suite Tests/IntegrationTests/supabase-ecdsa --filter "claimsVerifies${alg}LocallyAgainstJWKS"
done
