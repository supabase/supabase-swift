#!/usr/bin/env bash
set -euo pipefail

: "${SDK_DIR:?Set SDK_DIR to a checkout of https://github.com/supabase/sdk}"
SDK_DIR="$(cd "$SDK_DIR" && pwd)"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PACKAGE="$SDK_DIR/packages/postgrest-typegen"
FIXTURES="$ROOT/tools/supabase-typegen/Tests/SupabaseTypegenTests/Fixtures"
# The image `supabase start` runs for Tests/IntegrationTests/supabase (major_version 15). It
# carries the auth schema and the roles the migrations grant to.
SUPABASE_IMAGE="${SUPABASE_IMAGE:-public.ecr.aws/supabase/postgres:15.19.0.004}"
# The image postgrest-typegen's own introspection tests use.
POSTGRES_IMAGE="${POSTGRES_IMAGE:-postgres:15-alpine}"

# provenance.json records only the commit, so the fixtures must come from that commit as it is.
require_clean_sdk() {
  local status
  status="$(git -C "$SDK_DIR" status --porcelain --untracked-files=all -- packages/postgrest-typegen)"
  if [[ -n "$status" ]]; then
    echo "refresh-typegen-fixtures: $PACKAGE has uncommitted changes; commit or remove them first" >&2
    exit 1
  fi
}
require_clean_sdk
SDK_COMMIT="$(git -C "$SDK_DIR" rev-parse HEAD)"

(cd "$PACKAGE" && bun install --frozen-lockfile >/dev/null)

CONTAINERS=()
# Fixtures go to STAGE first, and reach FIXTURES only after the last SDK check passes.
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"; if ((${#CONTAINERS[@]})); then docker rm -f "${CONTAINERS[@]}" >/dev/null; fi' EXIT

introspect() {
  local image="$1" out="$2"
  shift 2
  local id
  id="$(docker run -d --quiet -e POSTGRES_PASSWORD=postgres -p 127.0.0.1::5432 "$image")"
  CONTAINERS+=("$id")
  local tries=0
  until docker exec "$id" pg_isready -q -h 127.0.0.1 -U postgres; do
    if [[ "$(docker inspect -f '{{.State.Running}}' "$id")" != true ]]; then
      echo "refresh-typegen-fixtures: the $image container exited before Postgres was ready:" >&2
      docker logs --tail 20 "$id" >&2
      exit 1
    fi
    if ((++tries >= 60)); then
      echo "refresh-typegen-fixtures: Postgres in the $image container is not ready after 60s" >&2
      exit 1
    fi
    sleep 1
  done
  for file in "$@"; do
    docker exec -i -e PGPASSWORD=postgres "$id" \
      psql -q -v ON_ERROR_STOP=1 -h 127.0.0.1 -U postgres -d postgres <"$file" >/dev/null
  done
  local port
  port="$(docker port "$id" 5432/tcp | head -n1 | sed 's/.*://')"
  bun "$ROOT/scripts/refresh-typegen-fixtures.ts" "$SDK_DIR" \
    "postgres://postgres:postgres@127.0.0.1:$port/postgres" "$STAGE/$out"
}

mkdir -p "$FIXTURES"
introspect "$SUPABASE_IMAGE" generator_metadata.json \
  "$ROOT"/Tests/IntegrationTests/supabase/migrations/*.sql \
  "$ROOT/Tests/IntegrationTests/supabase/seed.sql"
introspect "$POSTGRES_IMAGE" postgrest_typegen_metadata.json \
  "$PACKAGE"/test/introspection/fixtures/*.sql

require_clean_sdk
if [[ "$(git -C "$SDK_DIR" rev-parse HEAD)" != "$SDK_COMMIT" ]]; then
  echo "refresh-typegen-fixtures: the commit in $SDK_DIR changed during the refresh; run it again" >&2
  exit 1
fi

cat >"$STAGE/provenance.json" <<EOF
{
  "postgrestTypegenVersion": "$(cd "$PACKAGE" && bun -e 'console.log(require("./package.json").version)')",
  "sdkCommit": "$SDK_COMMIT",
  "generatorMetadataVersion": $(cd "$PACKAGE" && bun -e 'console.log((await import("./src/types.ts")).GENERATOR_METADATA_VERSION)')
}
EOF
mv "$STAGE/generator_metadata.json" "$STAGE/postgrest_typegen_metadata.json" \
  "$STAGE/provenance.json" "$FIXTURES/"
echo "Wrote $FIXTURES"
