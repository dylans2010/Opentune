#!/bin/bash
set -euo pipefail

# Installs Listenify on the paired iPhone and Apple Watch.
#
# `xcrun devicectl device install app` installs only the app bundle it is
# given. Installing the iPhone app does not install the watch app embedded at
# OpenTune.app/Watch/ListenifyWatch.app. This script installs both bundles.

cd "$(dirname "$0")/.."

IPHONE_UDID="${IPHONE_UDID:-00008150-001A39AE2293401C}"
WATCH_UDID="${WATCH_UDID:-00008301-889779AE34D3C02E}"
DERIVED_DATA="${DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/OpenTune-hhpsybanflsujucbzpcaitrtwmdf}"
CONFIGURATION="${CONFIGURATION:-Debug}"

if [[ "${1:-}" == "--watch-only" ]]; then
  WATCH_ONLY=1
else
  WATCH_ONLY=0
fi

if [[ -z "$WATCH_UDID" ]]; then
  WATCH_UDID=$(xcrun devicectl list devices --json-output - 2>/dev/null | python3 -c '
import json, sys
d = json.load(sys.stdin)
for dev in d.get("result", {}).get("devices", []):
    hw = dev.get("hardwareProperties", {})
    if hw.get("deviceType") == "appleWatch" and hw.get("reality") == "physical":
        print(hw.get("udid", ""))
        break
')
fi

if [[ -z "$WATCH_UDID" ]]; then
  echo "error: no paired physical Apple Watch found. Set WATCH_UDID." >&2
  exit 1
fi

if [[ "$WATCH_ONLY" -eq 0 ]]; then
  echo "==> Building $CONFIGURATION for iPhone"
  xcodebuild -project OpenTune.xcodeproj -scheme OpenTune \
    -destination "id=$IPHONE_UDID" -allowProvisioningUpdates build

  IPHONE_APP="$DERIVED_DATA/Build/Products/$CONFIGURATION-iphoneos/OpenTune.app"
  if [[ ! -d "$IPHONE_APP" ]]; then
    echo "error: $IPHONE_APP not found" >&2
    exit 1
  fi

  echo "==> Installing iPhone app"
  xcrun devicectl device install app --device "$IPHONE_UDID" "$IPHONE_APP"
fi

echo "==> Building Release watch app for Apple Watch"
xcodebuild -project OpenTune.xcodeproj -scheme ListenifyWatch \
  -configuration Release -destination 'generic/platform=watchOS' \
  -allowProvisioningUpdates build

WATCH_APP="$DERIVED_DATA/Build/Products/Release-watchos/ListenifyWatch.app"
if [[ ! -d "$WATCH_APP" ]]; then
  echo "error: $WATCH_APP not found" >&2
  exit 1
fi

echo "==> Installing watch app on Apple Watch $WATCH_UDID"
if ! xcrun devicectl device install app --device "$WATCH_UDID" --timeout 240 "$WATCH_APP"; then
  cat >&2 <<'EOF'
error: could not reach the Apple Watch from this Mac.

Keep the Watch awake on the charger, put the Mac, iPhone and Watch on the same
Wi-Fi network, and turn off Bluetooth on the iPhone (Settings > Bluetooth) so
the Watch uses Wi-Fi for the Mac connection. Then run this script again with
--watch-only.
EOF
  exit 1
fi

echo "==> Installed Listenify on iPhone and Apple Watch"
