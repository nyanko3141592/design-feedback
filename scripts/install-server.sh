#!/bin/bash
# Install a per-user, loopback-only service without depending on the checkout at runtime.
set -euo pipefail
umask 077
: "${1:?Usage: scripts/install-server.sh /path/to/projects.json or /path/to/project/.feedback/exchange}"
if [[ "$1" == *.json && -f "$1" ]]; then
  root=$(cd "$(dirname "$1")" && printf '%s/%s' "$(pwd -P)" "$(basename "$1")")
else
  root=$(cd "$1" && pwd -P)
  [[ "$root" == */.feedback/exchange ]] || { echo "Expected .feedback/exchange" >&2; exit 1; }
fi
cd "$(dirname "$0")/../apps/server"
label=org.design-feedback.sync
domain="gui/$(id -u)"
home="$HOME/Library/Application Support/DesignFeedback"
plist="$HOME/Library/LaunchAgents/$label.plist"
mkdir -p "$home" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/DesignFeedback"
go build -trimpath -o dist/sync-server .
dist/sync-server "$root" check
install -m 700 dist/sync-server "$home/sync-server.next"
mv -f "$home/sync-server.next" "$home/sync-server"
python3 - "$label" "$home" "$root" "$plist" <<'PY'
import pathlib, plistlib,sys
label,home,root,plist=sys.argv[1:]
logs=pathlib.Path.home()/"Library/Logs/DesignFeedback"
cfg=dict(Label=label,ProgramArguments=[home+"/sync-server",root,"47831"],
         RunAtLoad=True,KeepAlive=True,ThrottleInterval=10,
         StandardOutPath=str(logs/"sync.log"),StandardErrorPath=str(logs/"sync.err"))
pathlib.Path(plist).write_bytes(plistlib.dumps(cfg))
PY
plutil -lint "$plist"
if launchctl print "$domain/$label" >/dev/null 2>&1; then
  launchctl bootout "$domain/$label"
fi
launchctl enable "$domain/$label"
# bootout can return before launchd releases the previous service label.
for attempt in {1..10}; do
  if error=$(launchctl bootstrap "$domain" "$plist" 2>&1); then break; fi
  if [[ "$attempt" == 10 ]]; then echo "$error" >&2; exit 1; fi
  sleep 0.3
done
curl --noproxy '*' --retry 8 --retry-connrefused --retry-delay 1 -fsS http://127.0.0.1:47831/v1/timeline -o /dev/null
echo "Ready: http://127.0.0.1:47831/v1/timeline"
