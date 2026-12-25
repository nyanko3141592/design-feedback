// Exercise the real CLI with a synthetic iPad message. No device, network or account.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { PNG } from "pngjs";

const cli = fileURLToPath(
  new URL("../packages/cli/dist/index.js", import.meta.url),
);
const args = process.argv.slice(2);
if (args.length > 1)
  throw new Error("Usage: node scripts/demo.mjs [new-directory]");
const root = args.length
  ? resolve(args[0])
  : mkdtempSync(join(tmpdir(), "design-feedback-"));
if (args.length) mkdirSync(root, { mode: 0o700 });
const call = (...argv) =>
  JSON.parse(
    execFileSync(process.execPath, [cli, "--json", ...argv], {
      cwd: root,
      encoding: "utf8",
    }),
  );
const post = (...argv) => call("push", "-s", "demo", ...argv);
function sample(ink = false, moved = false) {
  const png = new PNG({ width: 720, height: 1080 });
  png.data.fill(255);
  function rect(x, y, w, h, color) {
    for (let row = y; row < y + h; row++)
      for (let col = x; col < x + w; col++)
        png.data.set(color, (row * 720 + col) * 4);
  }
  const blue = [69, 79, 212, 255],
    gray = [222, 227, 241, 255],
    red = [228, 50, 72, 255];
  rect(0, 0, 720, 16, blue);
  rect(64, 90, 332, 48, [28, 39, 67, 255]);
  for (let i = 0; i < 4; i++) {
    rect(64, 218 + i * 135, 82, 82, gray);
    rect(184, 224 + i * 135, 354 - i * 34, 25, gray);
    rect(184, 270 + i * 135, 147, 17, gray);
  }
  rect(moved ? 436 : 250, 870, 220, 86, blue);
  if (ink) {
    for (let i = 0; i < 1200; i++) {
      const a = (i * Math.PI) / 600;
      rect(
        Math.round(356 + 141 * Math.cos(a)),
        Math.round(908 + 81 * Math.sin(a)),
        9,
        9,
        red,
      );
    }
    rect(480, 910, 167, 9, red);
    for (let i = 0; i < 42; i++) {
      rect(643 - i, 910 - i, 9, 9, red);
      rect(643 - i, 910 + i, 9, 9, red);
    }
  }
  return PNG.sync.write(png);
}
call("init", "--yes", "--name", "Design Feedback Demo");
post("--author", "設計担当", "-m", "ボタンの位置を調整します");
const file = join(root, "1-home.png");
const original = sample();
writeFileSync(file, original);
const image = post(
  "--author",
  "UI担当",
  file,
  "-m",
  "中央に配置しました",
  "-c",
  "1-home.png=購入画面",
);
const { token } = JSON.parse(
  readFileSync(join(image.path, "round.json"), "utf8"),
);
const id = randomUUID();
const dir = join(image.path, "messages", id);
mkdirSync(dir, { recursive: true });
const files = {};
for (const [name, data] of [
  ["ink.png", sample(true)],
  ["note.txt", Buffer.from("右に寄せてください")],
]) {
  writeFileSync(join(dir, name), data);
  files[name] = createHash("sha256").update(data).digest("hex");
}
writeFileSync(
  join(dir, "message.json"),
  JSON.stringify({
    schema: 1,
    id,
    token,
    screen: "home",
    created: new Date().toISOString(),
    files,
  }),
);
const first = call("pull");
const reply = first.conversations[0].timeline.at(-1);
assert.deepEqual(first.new_replies, [reply.id]);
assert.equal(reply.reply_to, image.event.id);
assert.equal(reply.kind, "image");
const bytes = (path) => readFileSync(join(root, ".feedback", path));
assert.deepEqual(bytes(reply.images[0].path), sample(true));
writeFileSync(file, sample(false, true));
const comparison = process.env.DF_DEMO_PAIR
  ? [join(root, "2-reference.png")]
  : [];
if (comparison.length) writeFileSync(comparison[0], original);
post("--author", "UI担当", file, ...comparison, "-m", "右端に揃えました");
const next = call("pull");
assert.deepEqual(next.new_replies, []);
assert.deepEqual(bytes(image.event.images[0].path), original);
const timeline = next.conversations[0].timeline;
assert.deepEqual(
  timeline.map((e) => e.role),
  ["agent", "agent", "human", "agent"],
);
assert.equal(timeline[2].id, reply.id);
for (const e of timeline) console.log(e.author + " · " + e.text);
console.log("PASS · 原画保持、画像返信、修正版、再取得の重複なし");
console.log("Project:", root);
console.log("Share only:", join(root, ".feedback", "exchange"));
