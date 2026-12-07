#!/usr/bin/env bash
set -euo pipefail

CONFIG="${CONFIG-Debug}"
PLATFORM="${PLATFORM-IOS}"
SCHEME="${SCHEME-Supabase}"
WORKSPACE="${WORKSPACE-Supabase.xcworkspace}"
XCODEBUILD_ARGUMENT="${XCODEBUILD_ARGUMENT-test}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH-$HOME/.derivedData/$CONFIG}"

# Picks a simulator on the newest runtime that the selected Xcode's SDK supports.
# Runner images ship runtimes newer than the selected Xcode (for example watchOS 27
# next to Xcode 26.4), and xcodebuild rejects a destination on such a runtime.
# A runtime matches by its name too: simctl reports visionOS runtimes with platform "xrOS".
udid_for() {
  local platform="$1" sdk="$2" sdk_version udid
  sdk_version=$(xcrun --sdk "$sdk" --show-sdk-version)
  udid=$(jq -rn \
    --arg platform "$platform" \
    --arg sdk_version "$sdk_version" \
    --argjson runtimes "$(xcrun simctl list --json runtimes available)" \
    --argjson devices "$(xcrun simctl list --json devices available)" '
      def ver: split(".") | map(tonumber) | .[0:2];
      [$runtimes.runtimes[]
        | select(.platform == $platform or (.name | startswith($platform + " ")))
        | select((.version | ver) <= ($sdk_version | ver))
        | select(($devices.devices[.identifier] // []) | length > 0)]
      | sort_by(.version | ver) | last
      | if . == null then empty else $devices.devices[.identifier][0].udid end')
  if [[ -z "$udid" ]]; then
    echo "No $platform simulator found for SDK $sdk_version" >&2
    exit 1
  fi
  echo "$udid"
}

case "$PLATFORM" in
  IOS) DESTINATION="platform=iOS Simulator,id=$(udid_for iOS iphonesimulator)" ;;
  MACOS) DESTINATION="platform=macOS" ;;
  MAC_CATALYST) DESTINATION="platform=macOS,variant=Mac Catalyst" ;;
  TVOS) DESTINATION="platform=tvOS Simulator,id=$(udid_for tvOS appletvsimulator)" ;;
  VISIONOS) DESTINATION="platform=visionOS Simulator,id=$(udid_for visionOS xrsimulator)" ;;
  WATCHOS) DESTINATION="platform=watchOS Simulator,id=$(udid_for watchOS watchsimulator)" ;;
  *)
    echo "Unknown PLATFORM: $PLATFORM" >&2
    exit 1
    ;;
esac

PLATFORM_ID=$(echo "$DESTINATION" | sed -E "s/.+,id=(.+)/\1/")
if [[ -n "$PLATFORM_ID" ]]; then
  xcrun simctl boot "$PLATFORM_ID" && open -a Simulator --args -CurrentDeviceUDID "$PLATFORM_ID" || true
  # `simctl boot` returns before the simulator's system services are up. A test that touches
  # UIKit or SwiftUI before then can hang, so wait for the boot to finish.
  if [[ "$DESTINATION" == *",id="* ]]; then
    xcrun simctl bootstatus "$PLATFORM_ID" -b
  fi
fi

XCODEBUILD_FLAGS=(
  -configuration "$CONFIG"
  -derivedDataPath "$DERIVED_DATA_PATH"
  -destination "$DESTINATION"
  -scheme "$SCHEME"
  -skipMacroValidation
  -workspace "$WORKSPACE"
)

XCODEBUILD_ARGS=()
if [[ -n "$XCODEBUILD_ARGUMENT" ]]; then
  XCODEBUILD_ARGS+=("$XCODEBUILD_ARGUMENT")
fi
XCODEBUILD_ARGS+=("${XCODEBUILD_FLAGS[@]}")

# A test that hangs fails after this many seconds instead of stalling the job until its timeout.
# The allowance covers Swift Testing tests too.
if [[ "$XCODEBUILD_ARGUMENT" == test ]]; then
  XCODEBUILD_ARGS+=(
    -test-timeouts-enabled YES
    -default-test-execution-time-allowance "${TEST_TIME_ALLOWANCE-120}"
    -maximum-test-execution-time-allowance "${TEST_TIME_ALLOWANCE-120}"
  )
fi

# Without this, xcodebuild buffers its output when it writes to a pipe, so a log stops kilobytes
# before the test that is running.
export NSUnbufferedIO=YES

if command -v xcbeautify >/dev/null 2>&1; then
  xcodebuild "${XCODEBUILD_ARGS[@]}" | xcbeautify
else
  xcodebuild "${XCODEBUILD_ARGS[@]}"
fi
