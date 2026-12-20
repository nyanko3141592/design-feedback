#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/design-feedback-ui.XXXXXX")
root="$tmp/demo"
node scripts/demo.mjs "$root"
echo "Demo directory: $tmp"
cd apps/ipad
xcodegen generate
device=$(xcrun simctl create "Design Feedback Demo" com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M2 "${IOS_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-26-4}")
server_pid=""
cleanup() {
  if [[ -n "$server_pid" ]]; then kill "$server_pid" 2>/dev/null || true; fi
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device"
}
trap cleanup EXIT
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
build=(xcodebuild -project DesignFeedback.xcodeproj -scheme ConversationDemo
  -configuration Debug -destination "platform=iOS Simulator,id=$device"
  -derivedDataPath "$tmp/build" CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO)
"${build[@]}" build-for-testing
bundle=com.nyanko3141592.DesignFeedback
xcrun simctl install "$device" "$tmp/build/Build/Products/Debug-iphonesimulator/DesignFeedback.app"
documents() { xcrun simctl get_app_container "$device" "$bundle" data; }
if [[ "${DF_DEMO_MODE:-http}" == folder ]]; then
  cp -R "$root/.feedback/exchange" "$(documents)/Documents/exchange"
else
  cd "$base"
  node --input-type=module - "$root/.feedback/exchange" "$tmp/port" <<'JS' &
import {serve} from "./apps/server/server.mjs";
import {writeFileSync} from "node:fs";
const server=serve(process.argv[2],0);
server.on("listening",()=>writeFileSync(process.argv[3],String(server.address().port)));
JS
  server_pid=$!
  cd apps/ipad
  for i in {1..50}; do [[ -s "$tmp/port" ]] && break; sleep 0.1; done
  cp "$tmp/port" "$(documents)/Documents/demo-port"
fi
"${build[@]}" test-without-building
if [[ -z "$server_pid" ]]; then
  cp -R "$(documents)/Documents/exchange/" "$root/.feedback/exchange/"
fi
cd "$base"
node --input-type=module - "$root" <<'JS'
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {readFileSync} from "node:fs";
import {join} from "node:path";
import {PNG} from "pngjs";
const root = process.argv[2];
const pull = () => JSON.parse(execFileSync(process.execPath,
  ["packages/cli/dist/index.js", "-C", root, "pull", "--json"], {encoding:"utf8"}));
const first = pull();
const history = first.conversations[0].timeline;
const event = history.at(-1);
assert.deepEqual(first.new_replies, [event.id]);
assert.equal(event.role, "human");
assert.equal(event.kind, "image");
assert.equal(event.reply_to, history[3].id);
const image = e => PNG.sync.read(readFileSync(join(root, ".feedback", e.images[0].path)));
const before = image(history[3]), after = image(event);
assert.equal(before.width, after.width);
assert.equal(before.height, after.height);
assert(!before.data.equals(after.data));
assert.deepEqual(pull().new_replies, []);
console.log("PASS · CLI → iPad Simulator → PencilKit → CLI",after.width,after.height);
JS
