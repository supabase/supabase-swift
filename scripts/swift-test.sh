#!/usr/bin/env bash
# Runs `swift test` (or, with --build-only, `swift build --build-tests`) with the flags the test
# build needs. On macOS, swift-snapshot-testing records attachments through cross-import overlays
# that only Xcode turns on, so SwiftPM fails to compile SnapshotTesting without them.
#
#   ./scripts/swift-test.sh --filter AuthTests
#   ./scripts/swift-test.sh --build-only
set -euo pipefail

FLAGS=()
if [ "$(uname)" = "Darwin" ]; then
  FLAGS=(--triple "$(uname -m)-apple-macosx14.0" -Xswiftc -Xfrontend -Xswiftc -enable-cross-import-overlays)
  # CompilationTests run `swiftc`. Started from a toolchain's usr/bin rather than the xcrun shim,
  # it finds no SDK, so give it the one that `swift build` uses.
  SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
  export SDKROOT
fi

if [ "${1:-}" = "--build-only" ]; then
  shift
  exec swift build --build-tests "${FLAGS[@]}" "$@"
fi
exec swift test "${FLAGS[@]}" "$@"
