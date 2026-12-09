#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIGURATION="${CONFIGURATION:-Release}"
SCHEME="${SCHEME:-OpenTune}"
OUTPUT_DIR="${OUTPUT_DIR:-build/ipa}"

settings=$(xcodebuild -project OpenTune.xcodeproj -scheme "$SCHEME" -configuration "$CONFIGURATION" \
  -sdk iphoneos -showBuildSettings 2>/dev/null)
setting() { awk -F' = ' -v key="$1" '$1 ~ "^ *"key"$" { print $2; exit }' <<<"$settings"; }

APP="$(setting BUILT_PRODUCTS_DIR)/$(setting WRAPPER_NAME)"
VERSION="$(setting MARKETING_VERSION)"

if [[ ! -d "$APP" ]]; then
  echo "error: $APP not found. Build the $SCHEME scheme ($CONFIGURATION, iphoneos) with xcodebuild first." >&2
  exit 1
fi

built=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")
if [[ "$built" != "$VERSION" ]]; then
  echo "error: built app is $built but the project is $VERSION. Rebuild first." >&2
  exit 1
fi

IPA="$OUTPUT_DIR/Listenify-$VERSION.ipa"
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT

mkdir -p "$staging/Payload" "$OUTPUT_DIR"
ditto "$APP" "$staging/Payload/$(basename "$APP")"
rm -f "$IPA"
(cd "$staging" && zip -qry ipa.zip Payload)
mv "$staging/ipa.zip" "$IPA"

echo "$IPA"
echo "size: $(du -h "$IPA" | cut -f1)"
echo "sha256: $(shasum -a 256 "$IPA" | cut -d' ' -f1)"
