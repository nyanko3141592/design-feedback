#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/design-feedback-ui.XXXXXX")
root="$tmp/demo"
DF_DEMO_PAIR=1 node scripts/demo.mjs "$root"
echo "Demo directory: $tmp"
studio="$tmp/studio"
DF_MAP_EXAMPLE=1 scripts/demo-studio.sh "$studio"
python3 - "$tmp/projects.json" "$root" "$studio" <<'PYTHON'
import json,sys
with open(sys.argv[1],"w") as f:
    json.dump({"projects":[{"root":root} for root in sys.argv[2:]]},f)
PYTHON
cd apps/ipad
xcodegen generate
device=$(xcrun simctl create "Design Feedback Demo" com.apple.CoreSimulator.SimDeviceType.iPad-Air-11-inch-M2 "${IOS_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-26-4}")
server_pid=""
cleanup() {
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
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
  cp -R "$studio/.feedback/exchange" "$(documents)/Documents/studio"
  cp -R "$root/.feedback/exchange" "$(documents)/Documents/exchange"
else
  cd "$base"
  (cd apps/server && go build -trimpath -o dist/sync-server .)
  apps/server/dist/sync-server "$tmp/projects.json" 0 >"$tmp/port" &
  server_pid=$!
  cd apps/ipad
  for i in {1..50}; do [[ -s "$tmp/port" ]] && break; sleep 0.1; done
  printf "%s" "$(cat "$tmp/port")" >"$(documents)/Documents/demo-port"
fi
"${build[@]}" test-without-building -resultBundlePath "$tmp/Run.xcresult"
xcrun xcresulttool export attachments --path "$tmp/Run.xcresult" --output-path "$tmp/shots"
python3 - "$tmp/shots" <<'PYTHON'
import json, pathlib, sys
out = pathlib.Path(sys.argv[1])
for run in json.loads((out / "manifest.json").read_text()):
    for attachment in run["attachments"]:
        name = attachment["suggestedHumanReadableName"].split("_")[0]
        if name[:2].isdigit():
            (out / attachment["exportedFileName"]).rename(out / (name + ".png"))
PYTHON
echo "Screenshots: $tmp/shots"
if [[ -z "$server_pid" ]]; then
  cp -R "$(documents)/Documents/studio/" "$studio/.feedback/exchange/"
  cp -R "$(documents)/Documents/exchange/" "$root/.feedback/exchange/"
fi
cd "$base"
node --input-type=module - "$root" "$studio" <<'JS'
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {readFileSync} from "node:fs";
import {join} from "node:path";
import {PNG} from "pngjs";
const root = process.argv[2];
// Count guide crossings in an empty area above the demo cards, away from the menu.
function guideCount(name) {
  const {width, height, data} = PNG.sync.read(readFileSync(join(root, "../shots", name + ".png")));
  const x0 = Math.floor(width * 0.08), x1 = Math.floor(width * 0.6);
  let max = 0;
  for (let y = Math.floor(height * 0.18); y < height * 0.2; y++) {
    let edges = 0;
    for (let x = x0; x < x1; x++) {
      const i = (y * width + x) * 4;
      if (data[i - 4] - data[i] > 8) edges++;
    }
    max = Math.max(max, edges);
  }
  return max;
}
const guides = guideCount("09-fit");
assert(guides > 5, "expected visible grid by default");
assert.equal(guideCount("16-hidden"), 0);
assert.equal(guideCount("17-visible"), guides);
console.log("Grid verified · default / hidden / restored", guides, 0, guides);
const pull = () => JSON.parse(execFileSync(process.execPath,
  ["packages/cli/dist/index.js", "-C", root, "pull", "--json"], {encoding:"utf8"}));
const other = JSON.parse(execFileSync(process.execPath,
  ["packages/cli/dist/index.js", "-C", process.argv[3], "pull", "--json"], {encoding:"utf8"}));
assert.equal(other.new_replies.length,2);
assert.equal(other.thread_requests.length,1);
assert.equal(other.thread_requests[0].title,"Trip map");
const events=other.conversations[0].timeline;
assert.deepEqual(events.map(e=>e.branch),["main","feature/compact","feature/compact","feature/compact"]);
assert.equal(events[2].reply_to,events[1].id);
console.log("Project isolation verified · Fieldnotes / feature/compact");
const first = pull();
assert.equal(first.thread_requests,undefined);
const history = first.conversations[0].timeline;
const replies = history.filter(e => first.new_replies.includes(e.id));
const maps = replies.filter(e => e.text.includes("マップ全体図"));
assert.equal(maps.length, 1);
assert.equal(new Set(replies.filter(e=>e.map).map(e=>e.map.id)).size,1);
assert.equal(maps[0].map.total,3);
const images = replies.filter(e => !maps.includes(e));
assert.equal(images.length, 3); // Two board cells and the single-image editor.
assert.equal(first.new_replies.length, 4);
const image = e => PNG.sync.read(readFileSync(join(root, ".feedback", e.images[0].path)));
const originals = history.filter(e => e.role === "agent" && e.images.length);
function assertPlainMargin(png) {
  // The synthetic originals and strokes are inset by at least 8 pixels.
  for (let y = 0; y < png.height; y++) {
    for (let x = 0; x < 8; x++) {
      assert.equal(png.data.readUInt32BE((y * png.width + x) * 4), 0xffffffff, "grid in PNG margin");
    }
  }
}
const overview = image(maps[0]);
assertPlainMargin(overview);
assert(overview.width > 720 && overview.height > 1080);
for (const side of [0,1]) {
  let ink=0, blue=0;
  for(let y=0;y<overview.height;y++) for(let x=Math.floor(side*overview.width/2);x<Math.floor((side+1)*overview.width/2);x++){
    const k=(y*overview.width+x)*4;
    const [r,g,b]=overview.data.subarray(k,k+3);
    if(r>185 && g<125 && b<135) ink++;
    if(r<120 && g<135 && b>155) blue++;
  }
  assert(ink>10 && blue>100, "map must contain both cards and both notes");
}
console.log("Map verified · two originals and both strokes");
const margins = [];
let edited = 0;
for (const event of images) {
  assert.equal(event.role, "human");
  assert.equal(event.kind, "image");
  const post=originals.find(e=>e.id===event.reply_to);
  const n=post.images.findIndex(i=>i.screen===event.images[0].screen);
  assert.notEqual(n, -1);
  const before = image({images:[post.images[n]]}), after = image(event);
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
    assertPlainMargin(after);
    assert(blue>500);
    // The first card's line starts on the left, the second on the right.
    assert.equal(redX/red<after.width/2,n===0);
    assert.equal(blueX/blue<after.width*0.56,n===1);
    console.log("Margin verified",event.reply_to,red,"red pixels below the photo");
    margins.push(n);
  } else {
    assert.equal(n,0);
    edited++;
  }
}
assert.deepEqual(margins.sort(),[0,1]);
assert.equal(edited,1);
assert.deepEqual(pull().new_replies, []);
console.log("PASS · CLI → iPad Simulator → PencilKit → CLI",image(images[0]).width,image(images[0]).height);
JS
