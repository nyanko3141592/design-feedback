#!/bin/bash
# Install a per-user, loopback-only service without depending on the checkout at runtime.
set -euo pipefail
umask 077
: "${1:?Usage: scripts/install-server.sh /path/to/project/.feedback/exchange}"
root=$(cd "$1" && pwd -P)
[[ "$root" == */.feedback/exchange ]] || { echo "Expected .feedback/exchange" >&2; exit 1; }
cd "$(dirname "$0")/../apps/server"
label=org.design-feedback.sync
domain="gui/$(id -u)"
home="$HOME/Library/Application Support/DesignFeedback"
plist="$HOME/Library/LaunchAgents/$label.plist"
mkdir -p "$home/node_modules" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/DesignFeedback"
pkg=$(node -p 'require("node:path").dirname(require.resolve("pngjs/package.json"))')
ditto "$pkg" "$home/node_modules/pngjs"
install -m 600 server.mjs "$home/server.mjs"
# Copy the executable as well so an unmounted development volume cannot break startup.
install -m 700 "$(node -p 'process.execPath')" "$home/node.next"
"$home/node.next" --version
mv -f "$home/node.next" "$home/node"
python3 - "$label" "$home" "$root" "$plist" <<'PY'
import pathlib, plistlib,sys
label,home,root,plist=sys.argv[1:]
logs=pathlib.Path.home()/"Library/Logs/DesignFeedback"
cfg=dict(Label=label,ProgramArguments=[home+"/node",home+"/server.mjs",root,"47831"],
         RunAtLoad=True,KeepAlive=True,ThrottleInterval=10,
         StandardOutPath=str(logs/"sync.log"),StandardErrorPath=str(logs/"sync.err"))
pathlib.Path(plist).write_bytes(plistlib.dumps(cfg))
PY
plutil -lint "$plist"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
  launchctl bootout "$domain/$label"
fi
launchctl enable "$domain/$label"
launchctl bootstrap "$domain" "$plist"
curl --noproxy '*' --retry 8 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:47831/v1/timeline -o /dev/null
echo "Ready: http://127.0.0.1:47831/v1/timeline"
