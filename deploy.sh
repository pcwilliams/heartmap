#!/bin/bash
# HeartMap device deploy helper.
#
# Usage:
#   ./deploy.sh             # build + install + launch on Paul's iPhone 16 Pro
#   ./deploy.sh sim         # same but on the iPhone 16 Pro simulator (demo mode)
#
# Trailing arguments after the target (or always, in device mode) are
# forwarded as launch arguments to the app:
#   ./deploy.sh -mode demo
#   ./deploy.sh sim -mode heart
#
# Env vars (APPLE_TEAM_ID, IPHONE_UDID, IPHONE_BUILD_ID) come from
# ~/appledev/setupenv.sh — source it from your shell profile if you
# haven't already. HealthKit-bearing bundles can't use wildcard
# provisioning profiles, so the device build uses
# `id=$IPHONE_BUILD_ID -allowProvisioningUpdates DEVELOPMENT_TEAM=…`
# to make Xcode register an explicit App ID with the HealthKit
# capability. The bare `name="…iPhone…"` form silently produces an
# unsigned `.app` that fails to install with "No code signature found".

set -euo pipefail

: "${IPHONE_UDID:?set IPHONE_UDID in ~/appledev/setupenv.sh}"
: "${IPHONE_BUILD_ID:?set IPHONE_BUILD_ID in ~/appledev/setupenv.sh}"
: "${APPLE_TEAM_ID:?set APPLE_TEAM_ID in ~/appledev/setupenv.sh}"

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE_ID="com.pwilliams.HeartMap"
SIM_NAME="iPhone 16 Pro"

target="${1:-device}"
shift 2>/dev/null || true   # consume the target arg if it was provided

if [[ "$target" == "sim" ]]; then
  echo "▶ Building for simulator..."
  xcodebuild -project "$PROJECT_DIR/HeartMap.xcodeproj" -scheme HeartMap \
    -destination "platform=iOS Simulator,name=${SIM_NAME}" build \
    CODE_SIGNING_ALLOWED=NO 2>&1 | tail -3

  APP=$(find ~/Library/Developer/Xcode/DerivedData/HeartMap-*/Build/Products/Debug-iphonesimulator -name HeartMap.app -type d | head -1)
  if [ -z "$APP" ]; then
    echo "✗ Could not find built app under DerivedData."
    exit 1
  fi
  echo "▶ Installing ${APP}"
  xcrun simctl boot "${SIM_NAME}" 2>/dev/null || true
  open -a Simulator
  xcrun simctl install booted "${APP}"
  xcrun simctl terminate booted "${BUNDLE_ID}" 2>/dev/null || true
  # Always force `-mode demo` on the simulator (HealthKit returns no
  # data there). Append any additional caller args after that.
  if [ "$#" -gt 0 ]; then
    echo "  args: -mode demo $*"
    xcrun simctl launch booted "${BUNDLE_ID}" -mode demo "$@"
  else
    xcrun simctl launch booted "${BUNDLE_ID}" -mode demo
  fi
  exit 0
fi

echo "▶ Building for device (team ${APPLE_TEAM_ID})..."
xcodebuild -project "$PROJECT_DIR/HeartMap.xcodeproj" -scheme HeartMap \
  -destination "id=$IPHONE_BUILD_ID" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$APPLE_TEAM_ID" \
  build 2>&1 | tail -3

APP=$(find ~/Library/Developer/Xcode/DerivedData/HeartMap-*/Build/Products/Debug-iphoneos -name HeartMap.app -type d | head -1)
if [ -z "$APP" ]; then
  echo "✗ Could not find built app under DerivedData."
  exit 1
fi
echo "▶ Installing ${APP}"
xcrun devicectl device install app --device "${IPHONE_UDID}" "${APP}" 2>&1 \
  | grep -E "App installed|ERROR|error" | head -3

echo "▶ Launching"
if [ "$#" -gt 0 ]; then
  echo "  args: $*"
  xcrun devicectl device process launch --device "${IPHONE_UDID}" "${BUNDLE_ID}" -- "$@" 2>&1 \
    | grep -E "Launched|ERROR|error" | head -3
else
  xcrun devicectl device process launch --device "${IPHONE_UDID}" "${BUNDLE_ID}" 2>&1 \
    | grep -E "Launched|ERROR|error" | head -3
fi
echo "✓ Done."
