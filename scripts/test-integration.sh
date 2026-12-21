#!/usr/bin/env bash
set -euo pipefail

(cd Tests/IntegrationTests && supabase start && supabase db reset)
INTEGRATION_TESTS=1 swift test --filter IntegrationTests --no-parallel
(cd Tests/IntegrationTests && supabase stop)
