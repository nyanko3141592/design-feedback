import { createServer } from "node:http";
import { createHash } from "node:crypto";
import { join, resolve, basename } from "node:path";
import { pathToFileURL } from "node:url";
import * as fs from "node:fs";
import { isDeepStrictEqual } from "node:util";
import { PNG } from "pngjs";

const MiB = 1024 * 1024;
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
const sessionName = /^[a-z0-9][a-z0-9_-]{0,79}-[a-f0-9]{12}$/;
const roundName = /^r[0-9]{3,}$/;
const parts = ["ink.png", "note.txt", "voice.m4a"];
const hash = (data) => createHash("sha256").update(data).digest("hex");
class Failure extends Error {
  constructor(status) {
    super();
    this.status = status;
  }
}
function requireOK(ok, status = 400) {
  if (!ok) throw new Failure(status);
}
function stat(p) {
  return fs.lstatSync(p, { throwIfNoEntry: false });
}
function dir(p) {
  requireOK(stat(p)?.isDirectory(), 404);
  return p;
}
function read(p, limit = 48 * MiB) {
  const s = stat(p);
  requireOK(s?.isFile() && s.nlink === 1 && s.size <= limit, 404);
  const fd = fs.openSync(p, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
  try {
    const current = fs.fstatSync(fd);
    requireOK(current.ino === s.ino && current.dev === s.dev, 409);
    return fs.readFileSync(fd);
  } finally {
    fs.closeSync(fd);
  }
}
function json(data) {
  try {
    return JSON.parse(data.toString("utf8"));
  } catch {
    throw new Failure(400);
  }
}
function postAt(root, session, round) {
  requireOK(sessionName.test(session) && roundName.test(round), 404);
  const folder = dir(join(dir(join(dir(root), session)), round));
  const post = json(read(join(folder, "round.json"), 4 * MiB));
  requireOK(
    post?.schema === 1 &&
      post.session === session &&
      post.round === round &&
      typeof post.token === "string" &&
      post.token &&
      post.project?.id &&
      Array.isArray(post.images),
    409,
  );
  for (const i of post.images) {
    requireOK(
      /^[1-9][0-9]*[a-z]?-[a-z0-9][a-z0-9_-]*\.png$/.test(i.name) &&
        typeof i.id === "string" &&
        stat(join(folder, i.name))?.isFile(),
      409,
    );
  }
  return { post, folder };
}
function receipt(folder, post, id) {
  requireOK(uuid.test(id), 404);
  const path = dir(join(dir(join(folder, "messages")), id));
  const message = json(read(join(path, "message.json"), 8192));
  requireOK(
    message?.schema === 1 &&
      message.id === id &&
      message.token === post.token &&
      post.images.some((i) => i.id === message.screen) &&
      Object.keys(message.files).length &&
      Object.keys(message.files).every(
        (key) => parts.includes(key) && stat(join(path, key))?.isFile(),
      ),
    409,
  );
  return { path, message };
}
function describe({ folder, post }) {
  const messages = [];
  let skipped = 0;
  const base = join(folder, "messages");
  if (stat(base))
    for (const id of fs.readdirSync(dir(base)).filter((id) => uuid.test(id))) {
      try {
        messages.push(receipt(folder, post, id).message);
      } catch {
        skipped++;
      }
    }
  return {
    post,
    messages: messages.sort((a, b) =>
      String(a.created).localeCompare(String(b.created)),
    ),
    skipped,
  };
}
function timeline(root) {
  const turns = [];
  let skipped = 0;
  for (const session of fs
    .readdirSync(dir(root))
    .filter((name) => sessionName.test(name))) {
    if (!stat(join(root, session))?.isDirectory()) {
      skipped++;
      continue;
    }
    for (const round of fs
      .readdirSync(join(root, session))
      .filter((name) => roundName.test(name))) {
      try {
        const turn = describe(postAt(root, session, round));
        turns.push(turn);
        skipped += turn.skipped;
      } catch {
        skipped++;
      }
    }
  }
  turns.sort((a, b) =>
    String(a.post.created).localeCompare(String(b.post.created)),
  );
  return { turns, skipped };
}
function original(folder, image) {
  const data = read(join(folder, image.name));
  requireOK(hash(data) === image.hash, 409);
  return data;
}
function validatePart(name, bytes, image) {
  requireOK(
    bytes.length > 0 && bytes.length <= (name === "note.txt" ? MiB : 48 * MiB),
    413,
  );
  if (name === "ink.png") {
    requireOK(
      bytes.length >= 24 &&
        bytes.readUInt32BE(16) === image.width &&
        bytes.readUInt32BE(20) === image.height &&
        image.width * image.height <= 24000000 &&
        hash(bytes) !== image.hash,
    );
    try {
      PNG.sync.read(bytes, { checkCRC: true });
    } catch {
      throw new Failure(400);
    }
  } else if (name === "note.txt") {
    try {
      requireOK(new TextDecoder("utf8", { fatal: true }).decode(bytes).trim());
    } catch {
      throw new Failure(400);
    }
  } else
    requireOK(bytes.length > 12 && bytes.toString("ascii", 4, 8) === "ftyp");
}
function append({ post, folder }, body) {
  const m = body?.message,
    attachments = body?.attachments;
  requireOK(
    m?.schema === 1 &&
      typeof m.id === "string" &&
      uuid.test(m.id) &&
      typeof m.created === "string" &&
      Number.isFinite(Date.parse(m.created)) &&
      new Date(m.created).toISOString() === m.created,
  );
  const image = post.images.find((i) => i.id === m.screen);
  requireOK(image && post.token === m.token, 409);
  requireOK(
    m.files &&
      attachments &&
      typeof attachments === "object" &&
      typeof m.files === "object",
  );
  const names = Object.keys(attachments);
  requireOK(
    names.length > 0 &&
      names.length === Object.keys(m.files).length &&
      names.every((n) => parts.includes(n)),
  );
  const data = new Map();
  for (const name of names) {
    requireOK(typeof attachments[name] === "string");
    const bytes = Buffer.from(attachments[name], "base64");
    requireOK(hash(bytes) === m.files[name]);
    validatePart(name, bytes, image);
    data.set(name, bytes);
  }
  const message = {
    schema: 1,
    id: m.id,
    screen: m.screen,
    token: m.token,
    created: m.created,
    files: m.files,
  };
  original(folder, image);
  const base = join(folder, "messages");
  if (!stat(base)) fs.mkdirSync(base, { mode: 0o700 });
  const target = join(dir(base), m.id);
  if (stat(target)) {
    const old = receipt(folder, post, m.id);
    requireOK(
      old.message.screen === m.screen &&
        isDeepStrictEqual(old.message.files, m.files),
      409,
    );
    for (const [name, bytes] of data)
      requireOK(read(join(old.path, name)).equals(bytes), 409);
    return { status: 200, message: old.message };
  }
  const tmp = fs.mkdtempSync(join(base, ".upload-"));
  try {
    for (const [name, bytes] of data)
      fs.writeFileSync(join(tmp, name), bytes, { flag: "wx", mode: 0o600 });
    fs.writeFileSync(join(tmp, "message.json"), JSON.stringify(message), {
      flag: "wx",
      mode: 0o600,
    });
    fs.renameSync(tmp, target);
  } finally {
    fs.rmSync(tmp, { recursive: true, force: true });
  }
  return { status: 201, message };
}
async function body(req) {
  requireOK(
    req.headers["content-type"]?.split(";")[0] === "application/json",
    415,
  );
  const max = 130 * MiB;
  requireOK(Number(req.headers["content-length"] ?? 0) <= max, 413);
  let length = 0;
  const chunks = [];
  for await (const chunk of req) {
    length += chunk.length;
    requireOK(length <= max, 413);
    chunks.push(chunk);
  }
  return json(Buffer.concat(chunks));
}
export function serve(root, port = 47831, log = () => {}) {
  root = resolve(root);
  requireOK(
    basename(root) === "exchange" && basename(join(root, "..")) === ".feedback",
  );
  dir(join(root, ".."));
  dir(root);
  const server = createServer({ requestTimeout: 60000 }, async (req, res) => {
    let action = "unknown";
    res.on("finish", () => log(action, res.statusCode));
    function send(status, value, type = "application/json") {
      res.writeHead(status, {
        "Content-Type": type,
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
        "Cross-Origin-Resource-Policy": "same-origin",
      });
      res.end(Buffer.isBuffer(value) ? value : JSON.stringify(value));
    }
    try {
      requireOK(!req.headers.origin && !req.headers["sec-fetch-site"], 403);
      const path = req.url.split("/");
      requireOK(
        path[0] === "" &&
          path[1] === "v1" &&
          !req.url.includes("%") &&
          !req.url.includes("?"),
        404,
      );
      const get = req.method === "GET";
      if (get && req.url === "/v1/timeline") {
        action = "timeline";
        return send(200, timeline(root));
      }
      requireOK(path[2] === "posts" && path.length >= 5, 404);
      const [, , , session, round, kind, key, file] = path;
      if (req.method === "POST" && kind === "messages" && path.length === 6) {
        action = "reply";
        const input = await body(req);
        const result = append(postAt(root, session, round), input);
        return send(result.status, result.message);
      }
      requireOK(get, 405);
      const entry = postAt(root, session, round);
      if (path.length === 5) {
        action = "post";
        return send(200, describe(entry));
      }
      if (kind === "images" && path.length === 7) {
        action = "original";
        const image = entry.post.images.find((i) => i.name === key);
        requireOK(image, 404);
        return send(200, original(entry.folder, image), "image/png");
      }
      if (kind === "messages" && path.length === 8 && parts.includes(file)) {
        action = "attachment";
        const { path: folder, message } = receipt(
          entry.folder,
          entry.post,
          key,
        );
        requireOK(Object.hasOwn(message.files, file), 404);
        const bytes = read(join(folder, file));
        requireOK(hash(bytes) === message.files[file], 409);
        return send(
          200,
          bytes,
          file === "note.txt"
            ? "text/plain; charset=utf-8"
            : file === "ink.png"
              ? "image/png"
              : "audio/mp4",
        );
      }
      throw new Failure(404);
    } catch (e) {
      const code = e instanceof Failure ? e.status : 500;
      send(code, { error: code });
    }
  });
  return server.listen(port, "127.0.0.1");
}
if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  if (!process.argv[2])
    throw new Error(
      "Usage: node server.mjs <project>/.feedback/exchange [port]",
    );
  serve(process.argv[2], Number(process.argv[3] ?? 47831), (action, status) =>
    console.log(new Date().toISOString(), action, status),
  );
}
