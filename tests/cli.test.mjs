import { randomUUID, createHash } from "node:crypto";
import { test } from "node:test";
import assert from "node:assert/strict";
import * as fs from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync, execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { PNG } from "pngjs";

const cli = fileURLToPath(
  new URL("../packages/cli/dist/index.js", import.meta.url),
);
function image(color = 0) {
  const png = new PNG({ width: 6, height: 6 });
  png.data.fill(255);
  png.data[0] = color;
  return PNG.sync.write(png, { deflateLevel: 0 });
}
function fixture(t, withGit = false) {
  const root = fs.mkdtempSync(join(tmpdir(), "design-feedback-"));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const file = (...p) => join(root, ...p);
  const git = (...args) => execFileSync("git", args, { cwd: root });
  if (withGit) git("init", "-q", "-b", "main");
  function run(...args) {
    const result = spawnSync(process.execPath, [cli, "--json", ...args], {
      cwd: root,
      encoding: "utf8",
    });
    assert.ok(result.stdout, "CLI failed: " + result.stderr);
    return { ...JSON.parse(result.stdout), code: result.status };
  }
  function ok(...args) {
    const r = run(...args);
    assert.equal(r.code, 0, JSON.stringify(r));
    return r;
  }
  const put = (p, color) => fs.writeFileSync(file(p), image(color));
  const init = () => ok("init", "--yes");
  const start = () => {
    init();
    put("1-home.png", 0);
    return ok("push", "--markers", "1-home.png", "-s", "demo");
  };
  return { root, file, git, run, ok, put, init, start };
}

test("init previews and preserves existing files; Git excludes the entire working area", (t) => {
  const { file, git, run, ok } = fixture(t, true);
  fs.writeFileSync(file("AGENTS.md"), "keep me");
  fs.writeFileSync(file(".gitignore"), "build/");
  assert.equal(ok("init", "--agents").changes.length, 3);
  assert.equal(fs.existsSync(file(".feedback")), false);
  ok("init", "--agents", "--yes");
  assert.deepEqual(ok("init", "--agents", "--yes").changes, []);
  assert.match(fs.readFileSync(file("AGENTS.md"), "utf8"), /^keep me/);
  assert.match(fs.readFileSync(file(".gitignore"), "utf8"), /^build\//);
  git("check-ignore", ".feedback/exchange/a.png");
  fs.writeFileSync(file("AGENTS.md"), "run dfb push");
  assert.equal(run("init", "--agents", "--yes").code, 1);
});
test("Files order, caption carry-over, changed marks, history and explicit removal", (t) => {
  const { file, init, put, ok, run } = fixture(t, true);
  init();
  const names = ["10-last.png", "2b-added.png", "1-first.png", "2-second.png"];
  names.forEach((n, i) => put(n, i));
  const first = ok("push", "--markers", ...names, "-c", "1-first.png=最初");
  assert.deepEqual(
    first.manifest.images.map((i) => i.id),
    ["first", "second", "added", "last"],
  );
  assert.match(
    fs.readFileSync(join(first.path, "00-index.txt"), "utf8"),
    /最初/,
  );
  fs.renameSync(
    join(first.path, "approve-template.txt"),
    join(first.path, "approved.txt"),
  );
  assert.equal(run("pull").code, 2);
  assert.equal(ok("pull", "--trust-marker").decision, "approved");
  put("2-second.png", 91);
  assert.equal(run("push", ...names.slice(1)).code, 1);
  const second = ok("push", ...names.slice(1), "--drop", names[0]);
  assert.deepEqual(
    second.manifest.images.map((i) => i.change),
    ["同一", "変更", "同一"],
  );
  assert.equal(second.manifest.images[0].caption, "最初");
  assert.deepEqual(second.manifest.removed, [names[0]]);
  assert.equal(ok("pull", "--round", "r001").decision, "approved");
  assert.equal(ok("status").state, "unseen");
  fs.copyFileSync(
    join(first.path, "approved.txt"),
    join(second.path, "approved.txt"),
  );
  assert.equal(run("pull", "--trust-marker").code, 2);
});
test("offline return, renamed annotation, wait timeout, durable idempotent reply", (t) => {
  const { file, start, ok, run } = fixture(t);
  const { path } = start();
  const call = (...a) => ok("-s", "demo", ...a);
  assert.equal(run("status").code, 1);
  assert.equal(run("wait", "-s", "demo", "--timeout", "0").code, 3);
  const annotated = join(path, "1-home_annotated.png");
  fs.copyFileSync(join(path, "1-home.png"), annotated);
  assert.equal(call("pull").state, "unseen");
  fs.writeFileSync(annotated, image(13));
  assert.equal(call("wait", "--timeout", "1").state, "feedback");
  fs.renameSync(join(path, "done-template.txt"), join(path, "done.txt"));
  assert.equal(call("status").decision, null);
  const reply = call("pull");
  assert.equal(reply.decision, "changes_requested");
  assert.equal(call("pull").fresh, false);
  const screen = reply.screens[0];
  assert.deepEqual(
    fs.readFileSync(file(".feedback", screen.original)),
    image(0),
  );
  assert.deepEqual(
    fs.readFileSync(file(".feedback", screen.annotated)),
    image(13),
  );
  fs.writeFileSync(annotated, image(14));
  assert.equal(call("pull").fresh, true);
  fs.rmSync(path, { recursive: true });
  assert.equal(call("pull").fresh, false);
});
test("identical mtime and size, overwritten copy, explicit completion, branch separation", (t) => {
  const { file, git, ok, run, start } = fixture(t, true);
  const { path } = start();
  const copy = join(path, "1-home.png");
  const time = new Date(1700000000000);
  fs.utimesSync(copy, time, time);
  assert.equal(ok("pull", "-s", "demo").state, "unseen");
  const size = fs.statSync(copy).size;
  const alt = Array.from({ length: 255 }, (_, i) => image(i + 1)).find(
    (b) => b.length === size,
  );
  assert.ok(alt);
  fs.writeFileSync(copy, alt);
  fs.utimesSync(copy, time, time);
  const reply = ok("pull", "-s", "demo", "--done", "chat", "--round", "r001");
  assert.equal(reply.decision, "changes_requested");
  assert.deepEqual(
    fs.readFileSync(file(".feedback", reply.screens[0].original)),
    image(0),
  );
  git("switch", "-q", "--orphan", "other");
  assert.equal(run("status", "-s", "demo").code, 1);
});
test("wrong revision, conflicting markers, partial PNG, unknown sidecar and symlinks block confirmation", (t) => {
  const { file, start, run } = fixture(t, true);
  const { path } = start();
  const blocked = () =>
    assert.equal(run("-s", "demo", "pull", "--trust-marker").code, 2);
  const extra = join(path, "1-home_annotated.png");
  fs.writeFileSync(extra, image(3).subarray(0, 34));
  blocked();
  fs.unlinkSync(extra);
  fs.symlinkSync(file("1-home.png"), extra);
  blocked();
  fs.unlinkSync(extra);
  fs.writeFileSync(join(path, "comments.md"), "pending");
  blocked();
  fs.unlinkSync(join(path, "comments.md"));
  fs.renameSync(join(path, "approve-template.txt"), join(path, "approved.txt"));
  fs.renameSync(join(path, "done-template.txt"), join(path, "done.txt"));
  blocked();
  fs.unlinkSync(join(path, "done.txt"));
  fs.writeFileSync(file("new-source.ts"), "changed");
  blocked();
});
test("explicit approval and close are separate; closed sessions preserve history", (t) => {
  const { start, run, ok } = fixture(t);
  start();
  assert.equal(
    run("-s", "demo", "approve", "--round", "r002", "--source", "chat").code,
    1,
  );
  const r = ok("-s", "demo", "approve", "--round", "r001", "--source", "chat");
  assert.equal(r.decision, "approved");
  ok("-s", "demo", "close", "--yes");
  assert.equal(ok("-s", "demo", "status").closed, true);
  assert.equal(run("-s", "demo", "push", "1-home.png").code, 1);
});
test("capture failure, expected screen missing or source changed never publishes a partial round", (t) => {
  const { file, init, put, run, ok } = fixture(t, true);
  init();
  put("1-home.png", 1);
  fs.writeFileSync(
    file("capture"),
    '#!/bin/sh\ncp 1-home.png "$DESIGN_FEEDBACK_OUTPUT/1-home.png"\ntouch changed\n',
    { mode: 0o700 },
  );
  assert.equal(run("push", "--capture", "./capture").code, 1);
  assert.equal(run("push", "--capture", "/usr/bin/false").code, 1);
  assert.equal(run("push", "1-home.png", "--expect", "2-next.png").code, 1);
  assert.equal(ok("status").round, null);
  assert.equal(ok("push", "--capture", "./capture").manifest.round, "r001");
});
test("push never blocks; app discovers rounds, seen state and late feedback survive restarts", (t) => {
  const { file, start, ok, put } = fixture(t);
  const a = start();
  const call = (...args) => ok("-s", "demo", ...args);
  const meta = JSON.parse(fs.readFileSync(join(a.path, "round.json"), "utf8"));
  assert.equal(meta.images[0].name, "1-home.png");
  assert.equal(meta.round, "r001");
  assert.ok(!JSON.stringify(meta).includes(file()));
  fs.writeFileSync(join(a.path, "seen.txt"), meta.token);
  assert.equal(call("status").state, "seen");
  put("1-home.png", 5);
  const b = call("push", "1-home.png");
  assert.equal(b.manifest.round, "r002");
  fs.writeFileSync(join(a.path, "1-home.txt"), "位置を調整");
  fs.writeFileSync(join(a.path, "1-home_annotated.png"), image(42));
  const response = call("pull");
  assert.equal(response.state, "unseen");
  assert.equal(response.conversation.turns.length, 2);
  assert.equal(
    response.conversation.turns[0].replies[0].screens[0].comments[0],
    "位置を調整",
  );
  assert.equal(fs.existsSync(join(b.path, "approve-template.txt")), false);
  assert.equal(response.new_replies.length, 1);
  const earlier = response.rounds[0];
  assert.equal(earlier.state, "feedback");
  assert.equal(earlier.decision, null);
  assert.equal(earlier.screens[0].comments[0], "位置を調整");
  assert.deepEqual(call("pull").new_replies, []);
  assert.equal(call("pull", "--round", "r001").reply_id, earlier.reply_id);
  assert.equal(call("push", "1-home.png").manifest.round, "r003");
});
test("audio and late ink are snapshotted under separate reply IDs even after an optional approval", (t) => {
  const { start, ok, file } = fixture(t);
  const { path } = start();
  const call = (...args) => ok("-s", "demo", ...args);
  fs.renameSync(join(path, "approve-template.txt"), join(path, "approved.txt"));
  const sign = call("pull", "--trust-marker");
  assert.equal(sign.decision, "approved");
  call("push", "1-home.png");
  fs.writeFileSync(join(path, "1-home_annotated.png"), image(23));
  const audio = Buffer.from("00000014667479704d344120000002004d344120", "hex");
  fs.writeFileSync(join(path, "1-home.m4a"), audio);
  const late = call("pull").rounds[0];
  assert.notEqual(late.reply_id, sign.reply_id);
  assert.equal(late.decision, null);
  assert.equal(late.state, "feedback");
  assert.deepEqual(
    fs.readFileSync(file(".feedback", late.screens[0].audio[0])),
    audio,
  );
  assert.equal(call("pull").new_replies.length, 0);
});
test("wait exits on new feedback without a decision, and close retains outstanding replies", (t) => {
  const { start, ok, run } = fixture(t);
  const { path } = start();
  fs.writeFileSync(join(path, "1-home.txt"), "お願いします");
  const reply = ok("wait", "-s", "demo", "--timeout", "0");
  assert.equal(reply.fresh, true);
  assert.equal(reply.decision, null);
  assert.equal(run("wait", "-s", "demo", "--timeout", "0").code, 3);
  ok("close", "--yes", "-s", "demo");
  assert.equal(ok("pull", "-s", "demo").reply_id, reply.reply_id);
});

test("inbox keeps multiple drawings before pull, in the project timeline across branches", (t) => {
  const { start, ok, run, git, file } = fixture(t, true);
  const a = start();
  const time = Date.now() + 60000;
  const send = (n) => {
    const id = randomUUID();
    const dir = join(a.path, "messages", id);
    fs.mkdirSync(dir, { recursive: true });
    const ink = image(n);
    fs.writeFileSync(join(dir, "ink.png"), ink);
    const receipt = {
      schema: 1,
      id,
      token: a.manifest.token,
      created: new Date(time + n).toISOString(),
      screen: "home",
      files: { "ink.png": createHash("sha256").update(ink).digest("hex") },
    };
    fs.writeFileSync(join(dir, "message.json"), JSON.stringify(receipt));
    return dir;
  };
  ok("push", "-s", "quiet", "1-home.png");
  ok("push", "-s", "demo", "1-home.png", "-m", "次の投稿");
  send(3);
  send(1);
  assert.equal(ok("status", "-s", "demo").rounds[0].pending, 2);
  git("checkout", "-q", "-b", "other");
  ok("push", "-m", "別ブランチで続きを作成中");
  assert.equal(run("status", "-s", "demo").code, 1);

  const r = ok("pull");
  assert.equal(r.conversations.length, 1);
  assert.equal(r.new_replies.length, 2);
  const thread = r.conversations[0];
  assert.equal(thread.turns.length, 4);
  assert.equal(thread.timeline.filter((t) => t.role === "human").length, 2);
  assert.equal(thread.turns.at(-1).branch, "other");
  assert.deepEqual(
    thread.timeline.map((e) => e.role),
    ["agent", "agent", "agent", "agent", "human", "human"],
  );
  const [first, next] = thread.turns.filter(
    (t) => t.session === a.manifest.session,
  );
  assert.equal(next.message, "次の投稿");
  assert.equal(next.replies.length, 0);
  assert.deepEqual(
    first.replies.map(
      (x) =>
        PNG.sync.read(
          fs.readFileSync(file(".feedback", x.screens[0].annotated)),
        ).data[0],
    ),
    [1, 3],
  );
  assert.deepEqual(ok("pull").new_replies, []);
  const broken = send(5);
  fs.writeFileSync(join(broken, "ink.png"), image(6));
  send(7);
  const partial = run("pull");
  assert.equal(partial.code, 2);
  assert.equal(partial.issues.length, 1);
  assert.equal(partial.new_replies.length, 1);
  fs.writeFileSync(join(broken, "ink.png"), image(5));
  assert.equal(ok("pull").conversations[0].turns[0].replies.length, 4);
});

test("text posts keep the previous image reference and never close the conversation", (t) => {
  const { start, ok } = fixture(t);
  start();
  const call = (...args) => ok("-s", "demo", ...args);
  assert.deepEqual(call("push", "-m", "ここを直します").manifest.images, []);
  const next = call("push", "1-home.png");
  assert.equal(next.manifest.images[0].change, "同一");
  assert.equal(call("pull").conversation.turns.length, 3);
});

test("a short history keeps late replies, indexes their full context and never trims storage", (t) => {
  const { start, ok, run } = fixture(t);
  const first = start();
  const call = (...args) => ok("-s", "demo", ...args);
  const second = call("push", "1-home.png");
  fs.writeFileSync(join(first.path, "1-home.txt"), "初回の指摘");
  call("pull");
  for (let i = 0; i < 4; i++) call("push", "-m", "続き" + i);
  fs.writeFileSync(join(first.path, "1-home.txt"), "追記");
  fs.writeFileSync(join(second.path, "1-home.txt"), "別の指摘");
  assert.equal(run("pull", "--context", "0").code, 1);
  assert.equal(run("pull", "--context", "1", "--round", "r001").code, 1);
  const view = ok("pull", "--context", "1");
  assert.equal(view.new_replies.length, 2);
  assert.equal(view.rounds, undefined);
  assert.equal(view.omitted_turns, 3);
  const { turns, timeline } = view.conversations[0];
  assert.deepEqual(
    turns.map((t) => t.round),
    ["r001", "r002", "r006"],
  );
  assert.equal(turns[0].replies.length, 2);
  for (const event of timeline) {
    const post = turns[event.turn_index];
    assert.equal(post.round, event.round);
    if (event.role === "human")
      assert.equal(post.replies[event.reply_index].id, event.reply_id);
    else assert.equal(event.reply_index, null);
  }
  const again = call("pull", "--context", "1");
  assert.equal(again.conversations[0].turns.length, 2);
  assert.deepEqual(again.new_replies, []);
  assert.equal(ok("pull").conversations[0].turns.length, 6);
});

test("the history index preserves numeric order across r999 and r1000 at equal timestamps", async () => {
  const { projectHistory } = await import("../packages/core/dist/index.js");
  const turns = Array.from({ length: 1001 }, (_, index) => ({
    created: "2026-12-19T00:00:00.000Z",
    session: "demo",
    round: "r" + String(1001 - index).padStart(3, "0"),
    images: [],
    author: "Agent",
    message: "update",
    replies: [],
  }));
  turns.at(-1).replies.push({
    id: "late",
    screens: [],
    created: "2026-12-20T00:00:00.000Z",
  });
  const view = projectHistory([{ turns }], new Set(), 3);
  assert.deepEqual(
    view.turns.map((t) => t.round),
    ["r001", "r999", "r1000", "r1001"],
  );
  assert.equal(view.omitted_turns, 997);
  assert.equal(view.timeline.at(-1).turn_index, 0);
  assert.equal(view.timeline.at(-1).reply_index, 0);
});

test("a shared timeline reads as a conversation before and after a person joins with an image", (t) => {
  const { file, init, ok, put } = fixture(t, true);
  init();
  assert.deepEqual(ok("pull").conversations, []);
  const note = ok("push", "--author", "設計担当", "-m", "余白を調整します");
  put("1-home.png", 42);
  const post = ok(
    "push",
    "--author",
    "UI担当",
    "-m",
    "少し広げました",
    "1-home.png",
  );
  const shared = JSON.parse(
    fs.readFileSync(join(post.path, "round.json"), "utf8"),
  );
  assert.equal(shared.author, "UI担当");
  assert.equal(JSON.stringify(shared).includes(file()), false);
  const read = () => ok("pull").conversations[0].timeline;
  const start = read();
  assert.deepEqual(
    start.map((e) => [e.author, e.kind, e.text]),
    [
      ["設計担当", "text", "余白を調整します"],
      ["UI担当", "image", "少し広げました"],
    ],
  );
  assert.equal(note.event.id, start[0].id);
  assert.deepEqual(post.event.images, start[1].images);
  fs.writeFileSync(join(post.path, "1-home_annotated.png"), image(123));
  fs.writeFileSync(join(post.path, "1-home.txt"), "ここです");
  const reply = read().at(-1);
  assert.equal(reply.role, "human");
  assert.equal(reply.kind, "image");
  assert.equal(reply.reply_to, post.event.id);
  assert.equal(reply.text, "ここです");
  assert.equal(reply.images[0].screen, "home");
  assert.deepEqual(
    fs.readFileSync(file(".feedback", reply.images[0].path)),
    image(123),
  );
  ok("push", "-m", "さらに広げます", "--author", "UI担当");
  const history = read();
  assert.deepEqual(
    history.map((e) => e.role),
    ["agent", "agent", "human", "agent"],
  );
  assert.deepEqual(history[2], reply);
});

test("sharing guidance is read-only, detects the GUI client and does not disclose unrelated devices", (t) => {
  const { root, file } = fixture(t);
  const bin = file("tailscale");
  fs.writeFileSync(
    bin,
    `#!/bin/sh
case "$*" in
"status --json") echo '{"BackendState":"Running","Self":{"TailscaleIPs":["100.64.0.5"]},"Peer":{"x":"private-peer"}}';;
"drive list") echo "not supported when using the macOS GUI app" >&2;exit 1;;
*) touch unexpected;exit 2;;
esac
`,
    { mode: 0o700 },
  );
  const env = { ...process.env, PATH: root + ":" + process.env.PATH };
  const guide = (...args) =>
    JSON.parse(
      execFileSync(
        process.execPath,
        [cli, "init", "--sharing", "--json", ...args],
        { cwd: root, env, encoding: "utf8" },
      ),
    ).sharing;
  const preview = guide();
  assert.equal(preview.taildrive, "gui");
  assert.equal(
    preview.path,
    join(fs.realpathSync(root), ".feedback", "exchange"),
  );
  assert.match(preview.steps.join(" "), /smb:\/\/100\.64\.0\.5/);
  assert.doesNotMatch(JSON.stringify(preview), /private-peer/);
  assert.equal(fs.existsSync(file(".feedback")), false);
  assert.equal(guide("--yes").name, preview.name);
  assert.equal(fs.existsSync(preview.path), true);
  assert.equal(fs.existsSync(file("unexpected")), false);
});

test("warm pull finds nested late receipts and same-size overwrites with restored mtime", (t) => {
  const { start, ok, file } = fixture(t);
  const { path, manifest } = start();
  ok("push", "-s", "demo", "-m", "newer post");
  const shared = join(path, "1-home.png");
  const time = new Date(1700000000000);
  fs.utimesSync(shared, time, time);
  const id = randomUUID();
  const dir = join(path, "messages", id);
  fs.mkdirSync(dir, { recursive: true });
  const note = Buffer.from("late");
  fs.writeFileSync(join(dir, "note.txt"), note);
  assert.equal(ok("pull").issues[0].pending, 1);
  const cache = file(
    ".feedback",
    "sessions",
    manifest.session,
    ".pull-index-v1.json",
  );
  assert.ok(JSON.parse(fs.readFileSync(cache)).r001);
  fs.writeFileSync(
    join(dir, "message.json"),
    JSON.stringify({
      schema: 1,
      token: manifest.token,
      id,
      screen: "home",
      created: new Date().toISOString(),
      files: { "note.txt": createHash("sha256").update(note).digest("hex") },
    }),
  );
  const late = ok("pull", "--context", "1");
  assert.equal(late.new_replies.length, 1);
  assert.equal(late.conversations[0].turns[0].round, "r001");
  assert.deepEqual(ok("pull").new_replies, []);
  const bytes = image(17);
  assert.equal(bytes.length, fs.statSync(shared).size);
  fs.writeFileSync(shared, bytes);
  fs.utimesSync(shared, time, time);
  assert.equal(ok("pull", "-s", "demo").new_replies.length, 1);
  fs.writeFileSync(cache, "{");
  assert.deepEqual(ok("pull").new_replies, []);
});

test("push records the actual Git branch and older manifests still open", (t) => {
  const { start, git, ok, file } = fixture(t, true);
  const first = start();
  const meta = JSON.parse(fs.readFileSync(join(first.path, "round.json")));
  assert.equal(meta.branch, "main");
  assert.equal(first.event.branch, "main");
  const local = file(
    ".feedback",
    "sessions",
    meta.session,
    "rounds",
    meta.round,
    "manifest.json",
  );
  const old = JSON.parse(fs.readFileSync(local));
  delete old.branch;
  fs.writeFileSync(local, JSON.stringify(old));
  git("switch", "-q", "--orphan", "feature/compact");
  ok("push", "1-home.png");
  const history = ok("pull").conversations[0];
  assert.deepEqual(
    history.timeline.map((e) => e.branch),
    ["main", "feature/compact"],
  );
  assert.equal(fixture(t).start().event.branch, "");
});

test("diagram is scoped to one post and round-trips through pull", (t) => {
  const { init, file, put, ok, run } = fixture(t, true);
  init();
  const files = ["1-home.png", "2-detail.png"];
  files.forEach((name, i) => put(name, i));
  const push = (...args) =>
    run("push", ...files, "--diagram", "edges.json", ...args);
  const edge = { from: "home", to: "detail", label: "詳細へ" };
  for (const edges of [
    [],
    [edge, edge],
    [null],
    [{ ...edge, to: "missing" }],
    [{ ...edge, to: "home" }],
    [{ ...edge, label: "a\nb" }],
  ]) {
    fs.writeFileSync(file("edges.json"), JSON.stringify({ edges }));
    assert.equal(push().code, 1);
  }
  const diagram = { edges: [edge, { from: "detail", to: "home" }] };
  fs.writeFileSync(file("edges.json"), JSON.stringify(diagram));
  const first = ok("push", ...files, "--diagram", "edges.json");
  assert.equal(first.manifest.round, "r001");
  assert.deepEqual(first.event.diagram, diagram);
  assert.deepEqual(
    JSON.parse(fs.readFileSync(join(first.path, "round.json"))).diagram,
    diagram,
  );
  const second = ok("push", ...files);
  assert(!("diagram" in second.event));
  const timeline = ok("pull").conversations[0].timeline;
  assert.deepEqual(timeline[0].diagram, diagram);
  assert(!("diagram" in timeline[1]));
});

test("free-form input needs only image names and IDs and preserves optional context", (t) => {
  const { file, init, put, ok, run } = fixture(t, true);
  init();
  put("Red icon.png", 1);
  put("青.png", 2);
  const images = [
    { id: "red", name: "Red icon.png" },
    { id: "青", name: "青.png" },
  ];
  const post = (spec) => {
    fs.writeFileSync(file("post.json"), JSON.stringify(spec));
    return ok("push", "--format", "post.json");
  };
  const basic = post({ images });
  assert.deepEqual(
    basic.event.images.map((i) => i.screen),
    ["red", "青"],
  );
  assert(!("groups" in basic.event));
  const next = post({
    images: [{ ...images[0], version: 8, label: "A" }, images[1]],
    groups: [{ members: ["red", "青"], layout: "grid", future: true }],
    diagram: { edges: [{ from: "red", to: "青" }] },
    unknown: { type: "arbitrary" },
    text: "line one\nline two",
    author: "Agent",
  });
  const shared = JSON.parse(fs.readFileSync(join(next.path, "round.json")));
  assert.equal(shared.images[0].version, 8);
  assert.equal(shared.images[0].caption, "A");
  assert.equal(shared.groups[0].layout, "grid");
  assert.equal(shared.message, "line one\nline two");
  assert(!("unknown" in shared));
  const timeline = ok("pull").conversations[0].timeline;
  assert.equal(timeline[1].images[0].version, 8);
  assert.deepEqual(timeline[1].groups[0].members, ["red", "青"]);
  assert.equal(timeline[1].diagram.edges[0].to, "青");
  for (const invalid of [
    [images[0], images[0]],
    [{ id: "x", name: "../Red icon.png" }],
  ]) {
    fs.writeFileSync(file("post.json"), JSON.stringify({ images: invalid }));
    assert.equal(run("push", "--format", "post.json").code, 1);
  }
});

test("malformed format input explains the minimum post without echoing its contents", (t) => {
  const { init, run, file } = fixture(t, true);
  init();
  fs.writeFileSync(file("broken.json"), '{"secretValue": ???}');
  const result = run("push", "--format", "broken.json");
  assert.equal(result.code, 1);
  assert.match(result.error, /broken\.json.*images.*name/);
  assert.doesNotMatch(result.error, /secretValue/);
});

test("rounds include text, versions follow original bytes across gaps and reversions", (t) => {
  const { start, ok, put } = fixture(t);
  const first = start().event.images[0];
  assert.equal(first.revision_number, 1);
  assert.equal(first.parent_version_id, null);
  const push = (...args) => ok("push", "-s", "demo", ...args).event;
  assert.equal(push("-m", "checking").round, "r002");
  assert.equal(push("1-home.png").images[0].version_id, first.version_id);
  put("1-home.png", 5);
  const next = push("1-home.png").images[0];
  assert.equal(next.parent_version_id, first.version_id);
  put("1-home.png", 0);
  const last = push("1-home.png").images[0];
  assert.equal(last.parent_version_id, next.version_id);
  assert.equal(last.revision_number, 3);
  assert.equal(
    ok("pull").conversations[0].timeline.at(-1).images[0].version_id,
    last.version_id,
  );
});

test("split map is pending across pulls until the overview arrives, then new exactly once", (t) => {
  const { start, ok } = fixture(t);
  const first = start(),
    second = ok("push", "-s", "demo", "1-home.png");
  const id = randomUUID();
  const add = (post, part, total = 2, send = id) => {
    const key = randomUUID(),
      dir = join(post.path, "messages", key);
    fs.mkdirSync(dir, { recursive: true });
    const files = {};
    const info = {
      id: send,
      part,
      total,
      kind: part === total - 1 ? "overview" : "crop",
      groups: [],
      targets: total === 1 ? [] : ["home"],
    };
    for (const [name, bytes] of [
      ["ink.png", image(17)],
      [
        "note.txt",
        Buffer.from(
          "DFMAP1 " +
            JSON.stringify(info) +
            "\n" +
            (info.kind === "overview" ? "マップ全体図" : ""),
        ),
      ],
    ]) {
      fs.writeFileSync(join(dir, name), bytes);
      files[name] = createHash("sha256").update(bytes).digest("hex");
    }
    fs.writeFileSync(
      join(dir, "message.json"),
      JSON.stringify({
        schema: 1,
        id: key,
        token: post.manifest.token,
        screen: "home",
        created: new Date().toISOString(),
        files,
      }),
    );
  };
  add(first, 0);
  for (let i = 0; i < 2; i++) {
    const pending = ok("pull");
    assert.equal(pending.issues[0].pending, 1);
    assert.equal(ok("status", "-s", "demo").rounds[0].pending, 1);
    assert.deepEqual(pending.new_replies, []);
    assert.equal(pending.conversations[0].timeline.length, 2);
  }
  add(second, 1);
  const result = ok("pull", "--context", "1");
  assert.equal(result.new_replies.length, 2);
  assert.equal(
    result.conversations[0].timeline.filter((e) => e.map?.id === id).length,
    2,
  );
  assert.deepEqual(ok("pull").new_replies, []);
  add(second, 0, 1, randomUUID());
  const free = ok("pull").conversations[0].timeline.at(-1);
  assert.deepEqual(free.screens, []);
  assert.equal(free.images[0].screen, null);
});
