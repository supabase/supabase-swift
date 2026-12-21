#!/usr/bin/env bash
set -euo pipefail

(cd Tests/IntegrationTests && supabase start && supabase db reset)
INTEGRATION_TESTS=1 swift test --filter IntegrationTests \
  --skip getClaimsVerifiesES384LocallyAgainstJWKS --skip getClaimsVerifiesES512LocallyAgainstJWKS \
  --no-parallel
(cd Tests/IntegrationTests && supabase stop)

# ES384 needs a CLI with Auth v2.200.0 or later (CLI v3.8.0 or later).
for alg in ES512 ES384; do
  ./scripts/gen-ecdsa-signing-key.sh "$alg" Tests/IntegrationTests/supabase-ecdsa/supabase/signing_keys.json
  (cd Tests/IntegrationTests/supabase-ecdsa && supabase start)
  INTEGRATION_TESTS=1 swift test --filter "getClaimsVerifies${alg}LocallyAgainstJWKS" --no-parallel
  (cd Tests/IntegrationTests/supabase-ecdsa && supabase stop)
done
