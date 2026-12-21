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
  (cd apps/server && go build -trimpath -o dist/sync-server .)
  apps/server/dist/sync-server "$root/.feedback/exchange" 0 >"$tmp/port" &
  server_pid=$!
  cd apps/ipad
  for i in {1..50}; do [[ -s "$tmp/port" ]] && break; sleep 0.1; done
  printf "%s" "$(cat "$tmp/port")" >"$(documents)/Documents/demo-port"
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
const images = history.filter(e => first.new_replies.includes(e.id));
assert.equal(images.length, 3); // Two board cells and the single-image editor.
assert.equal(first.new_replies.length, 3);
const image = e => PNG.sync.read(readFileSync(join(root, ".feedback", e.images[0].path)));
const originals = history.filter(e => e.role === "agent" && e.images.length);
const margins = [];
let edited = 0;
for (const event of images) {
  assert.equal(event.role, "human");
  assert.equal(event.kind, "image");
  const n = originals.findIndex(e => e.id === event.reply_to);
  assert.notEqual(n, -1);
  const before = image(originals[n]), after = image(event);
  assert.equal(before.width, after.width);
  assert.equal(before.height, after.height);
  assert(!before.data.equals(after.data));
  // Locate the blue button and the red stroke independently in the delivered PNG.
  let red = 0, redX = 0, blue = 0, blueX = 0;
  for(let y=0;y<after.height;y++) for(let x=0;x<after.width;x++){
    const pos=(y*after.width+x)*4;
    const r=after.data[pos],g=after.data[pos+1],b=after.data[pos+2];
    if(y>after.height*0.80 && r>185 && g<125 && b<135){red++;redX+=x;}
    if(y>after.height*0.50 && r<120 && b>155 && g<135){blue++;blueX+=x;}
  }
  if(red>50){
    assert(blue>500);
    // The first card's line starts on the left, the second on the right.
    assert.equal(redX/red<after.width/2,n===0);
    assert.equal(blueX/blue<after.width*0.56,n===0);
    console.log("Margin verified",event.reply_to,red,"red pixels below the photo");
    margins.push(n);
  } else {
    assert.equal(n,1);
    edited++;
  }
}
assert.deepEqual(margins.sort(),[0,1]);
assert.equal(edited,1);
assert.deepEqual(pull().new_replies, []);
console.log("PASS · CLI → iPad Simulator → PencilKit → CLI",image(images[0]).width,image(images[0]).height);
JS
