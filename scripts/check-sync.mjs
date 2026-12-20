// Run against a dedicated demo. This adds one post, one reply and advances pull.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { fileURLToPath } from "node:url";
import { readFileSync } from "node:fs";
import { resolve, join } from "node:path";
import { PNG } from "pngjs";

const [project, url] = process.argv.slice(2);
assert(
  project && url,
  "Usage: node scripts/check-sync.mjs <DesignFeedbackDemo> http://<MagicDNS>:8787",
);
const base = new URL(url);
assert(
  base.protocol === "http:" &&
    (/^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$/.test(base.hostname) ||
      base.hostname === "127.0.0.1"),
);
const root = resolve(project);
const cli = fileURLToPath(
  new URL("../packages/cli/dist/index.js", import.meta.url),
);
const call = (...args) =>
  JSON.parse(
    execFileSync(
      process.execPath,
      [cli, "--json", "-C", root, "-s", "demo", ...args],
      { encoding: "utf8" },
    ),
  );
const digest = (data) => createHash("sha256").update(data).digest("hex");
const get = async (path, options = {}) => {
  const res = await fetch(new URL(path, base), {
    redirect: "error",
    signal: AbortSignal.timeout(30000),
    ...options,
  });
  assert(res.ok, path + ": HTTP " + res.status);
  return res;
};
const list = async () => (await (await get("/v1/timeline")).json()).turns;
const info = JSON.parse(readFileSync(join(root, ".feedback", "project.json")));
assert.equal(info.name, "Design Feedback Demo");
assert(
  (await list()).some((t) => t.post.project.id === info.id),
  "Server and demo project differ",
);
const post = call(
  "push",
  join(root, "1-home.png"),
  "--author",
  "UI担当",
  "-m",
  "同期テスト · ボタンの位置を確認しています",
);
const turn = (await list()).find((t) => t.post.token === post.manifest.token);
assert(turn);
const { session, round, images, token } = turn.post;
const path = "/v1/posts/" + session + "/" + round;
assert.deepEqual((await (await get(path)).json()).post, turn.post);
const file = images[0];
const bytes = Buffer.from(
  await (await get(path + "/images/" + file.name)).arrayBuffer(),
);
assert.equal(digest(bytes), file.hash);
const png = PNG.sync.read(bytes);
for (let i = 0; i < 2400; i++) {
  const angle = (Math.PI * i) / 1200;
  for (let d = -4; d <= 4; d++) {
    const x = Math.round(546 + (143 + d) * Math.cos(angle)),
      y = Math.round(912 + (72 + d) * Math.sin(angle));
    if (x >= 0 && x < png.width && y >= 0 && y < png.height)
      png.data.set([229, 55, 75, 255], 4 * (y * png.width + x));
  }
}
const ink = PNG.sync.write(png);
const files = {
  "ink.png": ink,
  "note.txt": Buffer.from("同期テスト · この位置です（自動描画）"),
};
const map = (f) =>
  Object.fromEntries(
    Object.entries(files).map(([key, value]) => [key, f(value)]),
  );
const message = {
  schema: 1,
  id: randomUUID(),
  screen: file.id,
  created: new Date().toISOString(),
  token,
  files: map(digest),
};
const send = () =>
  get(path + "/messages", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      message,
      attachments: map((b) => b.toString("base64")),
    }),
  });
assert.equal((await send()).status, 201);
assert.equal((await send()).status, 200);
assert.deepEqual(
  Buffer.from(
    await (
      await get(path + "/messages/" + message.id + "/ink.png")
    ).arrayBuffer(),
  ),
  ink,
);
const response = call("pull");
const event = response.conversations[0].timeline.find(
  (e) => e.reply_to === post.event.id,
);
assert.equal(event.kind, "image");
assert(response.new_replies.includes(event.id));
assert.deepEqual(
  readFileSync(join(root, ".feedback", event.images[0].path)),
  ink,
);
assert.deepEqual(call("pull").new_replies, []);
console.log(
  "PASS · POST 201 / retry 200 · " +
    round +
    " · " +
    png.width +
    "×" +
    png.height +
    " · new replies " +
    response.new_replies.length +
    " → 0",
);
