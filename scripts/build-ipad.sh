#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../apps/ipad"
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your signing team ID}"
out="${BUILD_DIR:-$PWD/DerivedData}"
host="${DF_SERVER_HOST:-}"
if [[ -z "$host" ]]; then
  host=$(tailscale status --json | node -pe 'JSON.parse(require("fs").readFileSync(0)).Self.DNSName.replace(/\.$/,"")')
fi
[[ "$host" =~ ^[A-Za-z0-9-]+\.[A-Za-z0-9-]+\.ts\.net$ ]] || { echo "Set DF_SERVER_HOST to the Mac MagicDNS FQDN" >&2; exit 1; }
xcodegen generate
xcodebuild -project DesignFeedback.xcodeproj -scheme DesignFeedback \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$out" CODE_SIGN_STYLE=Automatic \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" DF_SERVER_HOST="$host" build
app="$out/Build/Products/Release-iphoneos/DesignFeedback.app"
test -f "$app/embedded.mobileprovision"
codesign --verify --deep --strict --verbose=2 "$app"
printf 'Signed iPad app: %s\n' "$app"
