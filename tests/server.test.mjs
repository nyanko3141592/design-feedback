import { test } from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { createHash, randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import * as fs from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import { PNG } from "pngjs";
import { spawn, spawnSync } from "node:child_process";
const binary = fileURLToPath(
  new URL("../apps/server/dist/sync-server", import.meta.url),
);

function png(value, width = 10) {
  const image = new PNG({ width, height: 12 });
  image.data.fill(value);
  return PNG.sync.write(image);
}
const digest = (data) => createHash("sha256").update(data).digest("hex");
const cli = fileURLToPath(
  new URL("../packages/cli/dist/index.js", import.meta.url),
);
async function fixture(t) {
  const root = fs.mkdtempSync(join(tmpdir(), "design-sync-"));
  const run = (...args) =>
    JSON.parse(
      execFileSync(process.execPath, [cli, "--json", "-s", "demo", ...args], {
        cwd: root,
      }),
    );
  run("init", "--yes");
  const original = png(101);
  fs.writeFileSync(join(root, "1-page.png"), original);
  const { path, manifest } = run("push", "1-page.png");
  const exchange = join(root, ".feedback", "exchange");
  const server = spawn(binary, [exchange, "0"], {
    stdio: ["ignore", "pipe", "inherit"],
  });
  t.after(() => {
    server.kill();
    fs.rmSync(root, { recursive: true, force: true });
  });
  const [line] = await once(server.stdout, "data");
  const port = Number(line);
  assert.ok(port > 0);
  const get = (suffix, opts) =>
    fetch("http://127.0.0.1:" + port + suffix, opts);
  const route = "/v1/posts/" + manifest.session + "/" + manifest.round;
  const send = (body) =>
    get(route + "/messages", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
    });
  function payload(files = { "ink.png": png(130) }) {
    const message = {
      schema: 1,
      id: randomUUID(),
      screen: "page",
      token: manifest.token,
      created: new Date().toISOString(),
      files: {},
    };
    const attachments = {};
    for (const [key, data] of Object.entries(files)) {
      message.files[key] = digest(data);
      attachments[key] = data.toString("base64");
    }
    return { message, attachments };
  }
  return { path, root, exchange, original, run, route, get, send, payload };
}

test("sync reads new posts and atomically appends image, voice and text to an older turn", async (t) => {
  const { path, original, run, route, get, send, payload } = await fixture(t);
  run("push", "-m", "続き");
  const feed = await (await get("/v1/timeline")).json();
  assert.equal(feed.turns.length, 2);
  assert.equal(feed.skipped, 0);
  assert.equal(feed.turns[0].post.revision, undefined);
  const bytes = async (p) => Buffer.from(await (await get(p)).arrayBuffer());
  assert.deepEqual(await bytes(route + "/images/1-page.png"), original);
  const files = {
    "ink.png": png(120),
    "note.txt": Buffer.from("ここ"),
    "voice.m4a": Buffer.from("0000ftypM4A  0000"),
  };
  const body = payload(files);
  const results = await Promise.all([send(body), send(body)]);
  assert.deepEqual(results.map((r) => r.status).sort(), [200, 201]);
  const id = body.message.id;
  const entry = await (await get(route)).json();
  assert.deepEqual(entry.messages, [body.message]);
  for (const [name, data] of Object.entries(files))
    assert.deepEqual(await bytes(route + "/messages/" + id + "/" + name), data);
  const change = payload();
  change.message.id = id;
  assert.equal((await send(change)).status, 409);
  assert.deepEqual(fs.readdirSync(join(path, "messages")), [id]);
  const pull = run("pull");
  assert.equal(pull.new_replies.length, 1);
  assert.equal(
    pull.conversations[0].turns[0].replies[0].screens[0].comments[0],
    "ここ",
  );
  assert.deepEqual(run("pull").new_replies, []);
  assert.deepEqual(fs.readFileSync(join(path, "1-page.png")), original);
});

test("bad attachments and stale messages cannot produce a partial reply", async (t) => {
  const { path, payload, send, original } = await fixture(t);
  const wrong = payload();
  wrong.message.token = randomUUID();
  assert.equal((await send(wrong)).status, 409);
  const bad = payload();
  bad.message.files["ink.png"] = "invalid";
  for (const v of [
    bad,
    payload({ "ink.png": original }),
    payload({ "ink.png": png(2, 9) }),
    payload({ "note.txt": Buffer.from(" ") }),
    payload({ other: original }),
    payload({ "voice.m4a": original }),
  ]) {
    assert.equal((await send(v)).status, 400);
  }
  assert.equal(fs.existsSync(join(path, "messages")), false);
  assert.equal(
    (await send(payload({ "note.txt": Buffer.from("ok") }))).status,
    201,
  );
});

test("only declared exchange files can be read and replies cannot follow a link", async (t) => {
  const { path, root, route, get, payload, send } = await fixture(t);
  assert.equal(spawnSync(binary, [root, "0"], { timeout: 2000 }).status, 1);
  for (const suffix of [
    "/",
    "/v1/sessions",
    route + "/images/round.json",
    route + "/images/unknown.png",
    route + "/images/%2fetc",
    route + "/messages",
  ]) {
    assert.equal((await get(suffix)).status, 404);
  }
  assert.equal((await get(route, { method: "DELETE" })).status, 405);
  assert.equal(
    (await get(route, { headers: { origin: "https://example.com" } })).status,
    403,
  );
  assert.equal(
    (await get(route + "/messages", { method: "POST", body: "{}" })).status,
    415,
  );
  fs.symlinkSync(root, join(path, "messages"));
  assert.equal((await send(payload())).status, 404);
  fs.unlinkSync(join(path, "1-page.png"));
  fs.symlinkSync(join(root, "1-page.png"), join(path, "1-page.png"));
  assert.equal((await get(route + "/images/1-page.png")).status, 409);
  const feed = await (await get("/v1/timeline")).json();
  assert.equal(feed.skipped, 1);
});

test("streaming upload accepts escaped slashes and metadata last, cleans up broken streams", async (t) => {
  const { path, route, get, payload, send } = await fixture(t);
  const pngData = png(255);
  const bad = Buffer.from(pngData);
  bad[bad.length - 1] ^= 1;
  assert.equal((await send(payload({ "ink.png": bad }))).status, 400);
  const { message, attachments } = payload({
    "ink.png": pngData,
    "note.txt": Buffer.from("late"),
  });
  const json = JSON.stringify({ attachments, message }).replaceAll("/", "\\/");
  const raw = (body) =>
    get(route + "/messages", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body,
    });
  assert.equal((await raw(json.slice(0, 60))).status, 400);
  assert.ok(!fs.readdirSync(path).some((n) => n.startsWith(".upload-")));
  assert.equal((await raw(json)).status, 201);
  assert.deepEqual(
    fs.readFileSync(join(path, "messages", message.id, "ink.png")),
    pngData,
  );
});

test("registered roots isolate posts and replies, with a stable default for old clients", async (t) => {
  const a = await fixture(t),
    b = await fixture(t);
  const identify = (f) =>
    JSON.parse(fs.readFileSync(join(f.root, ".feedback/project.json")));
  const first = identify(a),
    second = identify(b);
  const config = join(a.root, "projects.json");
  const register = (projects) =>
    fs.writeFileSync(config, JSON.stringify({ projects }));
  register([{ root: a.root }, { root: a.root }]);
  assert.equal(spawnSync(binary, [config, "check"]).status, 1);
  register([{ root: a.root }, { root: b.root, name: "Second" }]);
  const server = spawn(binary, [config, "0"], {
    stdio: ["ignore", "pipe", "inherit"],
  });
  t.after(() => server.kill());
  const [line] = await once(server.stdout, "data");
  const get = (path, opts) =>
    fetch("http://127.0.0.1:" + Number(line) + path, opts);
  const catalog = await (await get("/v1/projects")).json();
  assert.deepEqual(catalog.projects, [
    { id: first.id, name: first.name },
    { id: second.id, name: "Second" },
  ]);
  assert(!JSON.stringify(catalog).includes(a.root));
  const prefix = "/projects/" + second.id;
  assert.equal(
    (await get("/projects/" + randomUUID() + "/v1/timeline")).status,
    404,
  );
  assert.equal((await get(b.route)).status, 404);
  assert.equal((await get(prefix + a.route)).status, 404);
  const reply = {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(b.payload()),
  };
  assert.equal(
    (await get("/projects/" + first.id + b.route + "/messages", reply)).status,
    404,
  );
  assert.equal((await get(prefix + b.route + "/messages", reply)).status, 201);
  assert.equal(a.run("pull").new_replies.length, 0);
  assert.equal(b.run("pull").new_replies.length, 1);
  fs.cpSync(a.path, join(b.exchange, a.route.split("/")[3], "r001"), {
    recursive: true,
  });
  const feed = await (await get(prefix + "/v1/timeline")).json();
  assert.equal(feed.skipped, 1);
  assert.equal(feed.turns.length, 1);
  assert.equal(feed.turns[0].post.project.id, second.id);
});

test("iPad topics survive retries and disappear from pull after the first post", async (t) => {
  const { root, get } = await fixture(t);
  const project = (await (await get("/v1/projects")).json()).projects[0].id;
  const route = "/projects/" + project + "/v1/threads";
  const topic = {
    project,
    target: "ipad-" + randomUUID().replaceAll("-", ""),
    created: new Date().toISOString(),
    title: "旅程の地図",
  };
  const send = async (changes) =>
    (
      await get(route, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ ...topic, ...changes }),
      })
    ).status;
  const run = (...args) =>
    JSON.parse(
      execFileSync(process.execPath, [cli, "--json", ...args], { cwd: root }),
    );
  assert.equal(await send({ project: randomUUID() }), 400);
  assert.equal(await send({ target: "../out" }), 400);
  assert.equal(await send({ title: "\n" }), 400);
  assert.equal(await send({}), 200);
  assert.equal(await send({}), 200);
  assert.equal(await send({ title: "changed" }), 409);
  assert.deepEqual(await (await get(route)).json(), [topic]);
  assert.deepEqual(run("pull").thread_requests, [topic]);
  assert.deepEqual(run("pull").thread_requests, [topic]);
  run("push", "-s", topic.target, "-m", "地図案");
  assert.equal(run("pull").thread_requests, undefined);
  assert.deepEqual(await (await get(route)).json(), [topic]);
});

test("sparse post derives PNG facts, remains readable and accepts replies", async (t) => {
  const { path, original, get, route, send, payload } = await fixture(t);
  const file = join(path, "round.json");
  const minimal = {
    images: [{ id: "page", name: "icon.png" }],
    future: [1, 2],
    created: { futureClock: 1 },
  };
  fs.renameSync(join(path, "1-page.png"), join(path, "icon.png"));
  fs.writeFileSync(file, JSON.stringify(minimal));
  const { post } = await (await get(route)).json();
  assert.equal(post.images[0].hash, digest(original));
  assert.equal(post.images[0].width, 10);
  assert.equal(post.images[0].height, 12);
  assert.equal((await get(route + "/images/icon.png")).status, 200);
  const body = payload();
  body.message.token = post.token;
  assert.equal((await send(body)).status, 201);
  assert.deepEqual(JSON.parse(fs.readFileSync(file)), minimal);
  fs.writeFileSync(
    file,
    JSON.stringify({ images: [...minimal.images, ...minimal.images] }),
  );
  assert.equal((await get(route)).status, 409);
});

test("only a map overview can use a canvas-shaped PNG", async (t) => {
  const { send, payload, get, run } = await fixture(t);
  const id = randomUUID();
  const meta = {
    id,
    part: 0,
    total: 1,
    kind: "overview",
    targets: [],
    groups: [],
    versions: [],
  };
  const body = payload({
    "ink.png": png(44, 72),
    "note.txt": Buffer.from(
      "DFMAP1 " + JSON.stringify(meta) + "\nマップ全体図",
    ),
  });
  assert.equal((await send(body)).status, 400);
  body.message.map = { id, part: 0, total: 1, kind: "overview" };
  assert.equal((await send(body)).status, 201);
  assert.equal((await send(body)).status, 200);
  const feed = await (await get("/v1/timeline")).json();
  assert.equal(feed.mapOverview, true);
  assert.equal(feed.turns[0].messages[0].map.id, id);
  const result = run("pull");
  assert.equal(result.new_replies.length, 1);
  assert.deepEqual(result.conversations[0].timeline.at(-1).screens, []);
});
