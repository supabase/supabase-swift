#!/usr/bin/env bash
# Runs the Maestro UI tests against the local Supabase stack.
#
# Usage: maestro/run.sh [flow.yaml ...]     (default: every flow in maestro/flows)
#
# Env vars (all optional):
#   SIMULATOR   Simulator name (default: the newest available iPhone Pro)
#   SKIP_BUILD  Set to 1 to reuse the last build
#   SKIP_RESET  Set to 1 to keep the database as it is
#   MAESTRO_DRIVER_STARTUP_TIMEOUT  Milliseconds to wait for the XCUITest driver (default: 180000)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PROJECT="$(cd "$HERE/.." && pwd)"
ROOT="$(cd "$PROJECT/../.." && pwd)"
SIMULATOR="${SIMULATOR-}"
DERIVED_DATA="$ROOT/.build/reminders"
APP="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/Reminders.app"
# The XCUITest driver often needs more than Maestro's default time to start on a cold simulator.
export MAESTRO_DRIVER_STARTUP_TIMEOUT="${MAESTRO_DRIVER_STARTUP_TIMEOUT-180000}"

# Without SIMULATOR, pick the newest iPhone Pro of the newest iOS runtime.
UDID="$(xcrun simctl list --json devices available \
  | jq -r --arg name "$SIMULATOR" '
    [.devices | to_entries[]
      | select(.key | test("\\.iOS-[0-9-]+$"))
      | (.key | capture("iOS-(?<v>[0-9-]+)$").v | split("-") | map(tonumber)) as $runtime
      | .value[]
      | select(if $name == "" then .name | test("^iPhone [0-9]+ Pro$") else .name == $name end)
      | {udid, key: ($runtime + [if $name == "" then (.name | capture("(?<n>[0-9]+)").n | tonumber) else 0 end])}]
    | sort_by(.key)
    | last | .udid')"
if [[ -z "$UDID" || "$UDID" == "null" ]]; then
  if [[ -n "$SIMULATOR" ]]; then
    echo "No available simulator named '$SIMULATOR'." >&2
  else
    echo "No available iPhone Pro simulator. Set SIMULATOR to a simulator name." >&2
  fi
  exit 1
fi

if [[ -z "${SKIP_RESET-}" ]]; then
  (cd "$PROJECT" && supabase db reset)
fi

if [[ -z "${SKIP_BUILD-}" ]]; then
  xcodebuild -quiet \
    -workspace "$ROOT/Supabase.xcworkspace" \
    -scheme Reminders \
    -destination "platform=iOS Simulator,id=$UDID" \
    -derivedDataPath "$DERIVED_DATA" \
    build
fi

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" >/dev/null
xcrun simctl install "$UDID" "$APP"
# The attachment flow picks this image. The newest photo is first in the picker.
xcrun simctl addmedia "$UDID" "$HERE/fixtures/photo.jpg"

if [[ $# -eq 0 ]]; then
  set -- "$HERE/flows"
fi

# The flows that change data from outside the app need the secret key of the local
# stack. It is read here and never written to a file.
status="$(cd "$PROJECT" && supabase status -o env 2>/dev/null)"
value_of() { sed -n "s/^$1=\"\(.*\)\"\$/\1/p" <<<"$status"; }

maestro --device "$UDID" test \
  -e SUPABASE_URL="$(value_of API_URL)" \
  -e SUPABASE_SECRET_KEY="$(value_of SECRET_KEY)" \
  "$@"
