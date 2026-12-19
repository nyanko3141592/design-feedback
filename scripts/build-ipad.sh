#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../apps/ipad"
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your signing team ID}"
out="${BUILD_DIR:-$PWD/DerivedData}"
xcodegen generate
xcodebuild -project DesignFeedback.xcodeproj -scheme DesignFeedback \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$out" CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" build
app="$out/Build/Products/Release-iphoneos/DesignFeedback.app"
test -f "$app/embedded.mobileprovision"
codesign --verify --deep --strict --verbose=2 "$app"
printf 'Signed iPad app: %s\n' "$app"
