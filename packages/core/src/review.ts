import { groups, text, type Group } from "./format.js";
import { messages, type Entry as NativeEntry } from "./messages.js";
import * as fs from "node:fs";
import { join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import {
  check,
  directory,
  digestFile,
  hash,
  json,
  png,
  read,
  stat,
  write,
} from "./files.js";
import { type Context, roundPath, revision } from "./project.js";

export interface Image {
  version?: number;
  revision_number?: number;
  version_id?: string;
  parent_version_id?: string | null;
  id: string;
  name: string;
  caption: string;
  hash: string;
  width: number;
  height: number;
  size: number;
  mtimeMs: number;
  change: "追加" | "変更" | "同一";
}
export interface Diagram {
  edges: { from: string; to: string; label?: string }[];
}
export interface Manifest {
  groups?: Group[];
  diagram?: Diagram;
  branch?: string;
  author?: string;
  round: string;
  session: string;
  revision: string;
  title: string;
  message: string;
  created: string;
  images: Image[];
  removed: string[];
  token: string;
}
export function manifest(s: Context, id?: string) {
  const key = id ?? s.ids.at(-1);
  check(
    key && s.ids.includes(key),
    "投稿が見つかりません。status で対象を確認してください。",
  );
  const dir = directory(join(s.rounds, key));
  const m = json<Manifest>(join(dir, "manifest.json"));
  check(
    m.session === s.id && m.round === key,
    "会話または投稿が一致しません。",
  );
  m.title = text(m.title) ?? s.target;
  m.author = text(m.author);
  m.branch = text(m.branch) ?? (m.branch === "" ? "" : undefined);
  m.message = text(m.message) ?? "";
  m.created = text(m.created) ?? "";
  m.removed = Array.isArray(m.removed) ? m.removed : [];
  for (const image of m.images) {
    image.caption = text(image.caption) ?? image.id;
    image.change ??= "追加";
    if (!Number.isSafeInteger(image.version) || image.version! < 1)
      delete image.version;
  }
  const ids = new Set(m.images.map((i) => i.id));
  m.groups = groups(m.groups, ids);
  if (Array.isArray(m.diagram?.edges)) {
    m.diagram.edges = m.diagram.edges.filter(
      (e) => ids.has(e?.from) && ids.has(e?.to),
    );
    if (!m.diagram.edges.length) delete m.diagram;
  } else delete m.diagram;
  return m;
}
export const stamp = (m: Manifest, decision: string) =>
  [m.session, m.round, m.token, decision].join(" ") + "\n";
type Decision = "approved" | "changes_requested";
interface Attachment {
  id: string;
  original: string;
  annotated: string | null;
  comments: string[];
  audio: string[];
}
export interface Reply {
  project: string;
  session: string;
  round: string;
  revision: string;
  state: "unseen" | "seen" | "feedback";
  decision: Decision | null;
  reply_id: string | null;
  source: string | null;
  screens: Attachment[];
  warnings: string[];
  pending: number;
  closed: boolean;
  fingerprint?: string;
  confirmed_at?: string;
  error?: string;
  fresh: boolean;
  new_ids?: string[];
  messages?: NativeEntry[];
}
function empty(s: Context, m: Manifest): Reply {
  return {
    project: s.project,
    session: s.id,
    round: m.round,
    revision: m.revision,
    state: "unseen",
    decision: null,
    reply_id: null,
    source: null,
    screens: m.images.map((i) => ({
      id: i.id,
      original: join(roundPath(s, m.round), "original", i.name),
      annotated: null,
      comments: [],
      audio: [],
    })),
    warnings: [],
    pending: 0,
    closed: s.closed,
    fresh: false,
  };
}
function committed(s: Context, m: Manifest) {
  const replies = join(s.rounds, m.round, "replies");
  if (!stat(replies)) return;
  const last = fs
    .readdirSync(directory(replies))
    .filter((n) => /^reply-\d+$/.test(n))
    .sort((a, b) => Number(a.slice(6)) - Number(b.slice(6)))
    .at(-1);
  if (!last) return;
  const file = join(directory(join(replies, last)), "reply.json");
  return { ...json<Reply>(file), closed: s.closed, fresh: false };
}
interface Entry {
  data?: Buffer;
  length: number;
  digest: string;
  mtime: number;
}
const marked = (name: string) => name.replace(/\.png$/, "_annotated.png");
const stem = (img: Image) => img.name.slice(0, -4);
function snapshot(s: Context, m: Manifest, probe = false) {
  const dir = directory(join(directory(s.shared), m.round));
  const entries = new Map<string, Entry>();
  const known = new Set([
    "00-index.txt",
    "round.json",
    "seen.txt",
    "approve-template.txt",
    "done-template.txt",
    "done.txt",
    "approved.txt",
  ]);
  for (const img of m.images) {
    for (const name of [
      img.name,
      marked(img.name),
      stem(img) + ".txt",
      stem(img) + ".m4a",
    ])
      known.add(name);
  }
  let total = 0;
  for (const name of fs.readdirSync(dir).sort()) {
    if (
      name === "messages" ||
      name.startsWith(".") ||
      name.endsWith(".tmp") ||
      name.endsWith("~")
    )
      continue;
    check(known.has(name), "未対応の添付を確認してください: " + name);
    const path = join(dir, name),
      data =
        probe && /\.(png|m4a)$/.test(name)
          ? undefined
          : read(path, name.endsWith(".txt") ? 1024 * 1024 : undefined);
    const { length, digest } = data
      ? { length: data.length, digest: hash(data) }
      : digestFile(path);
    total += length;
    check(
      total <= 128 * 1024 * 1024,
      "1回の添付は合計128 MiB以内にしてください。",
    );
    entries.set(name, {
      data,
      digest,
      length,
      mtime: fs.lstatSync(path).mtimeMs,
    });
  }
  const metadata = entries.get("round.json");
  check(
    metadata?.data && JSON.parse(metadata.data.toString()).token === m.token,
    "別の回の round.json、またはファイル不足です。",
  );
  const content = [...entries]
    .filter(
      ([name]) =>
        ![
          "00-index.txt",
          "round.json",
          "seen.txt",
          "approve-template.txt",
          "done-template.txt",
        ].includes(name),
    )
    .map(([name, e]) => [name, e.digest, e.length]);
  return {
    entries,
    fingerprint: hash(JSON.stringify(content)),
    stable: JSON.stringify([
      content,
      [...entries.values()].map((e) => e.mtime),
    ]),
  };
}
// Index only verified, untouched rounds. Never cache a message directory,
// a reply, or an error. In particular a nested write need not touch its parent.
type Index = Record<string, string>;
const manifests = new WeakMap<Reply, Manifest>();
function signature(s: Context, m: Manifest) {
  const dir = directory(join(directory(s.shared), m.round));
  const state = [m.token];
  for (const name of fs.readdirSync(dir).sort()) {
    if (name === "messages") continue;
    const st = fs.lstatSync(join(dir, name), { bigint: true });
    if (!st.isFile() || st.nlink !== 1n || st.ctimeNs <= 0n) return;
    state.push(
      name,
      String(st.dev),
      String(st.ino),
      String(st.size),
      String(st.mtimeNs),
      String(st.ctimeNs),
    );
  }
  return hash(JSON.stringify(state));
}

export async function pullRounds(s: Context) {
  const file = join(s.folder, ".pull-index-v1.json");
  let previous: Index = {};
  try {
    const stored = json<Index>(file);
    if (stored && typeof stored === "object") previous = stored;
  } catch {
    /* A missing or interrupted index is a cache miss. */
  }
  const next: Index = {};
  const results: Reply[] = [];
  for (const id of s.ids) {
    const m = manifest(s, id);
    results.push(
      await inspect(s, m, { record: true, index: { previous, next } }),
    );
  }
  if (JSON.stringify(previous) !== JSON.stringify(next)) {
    try {
      write(file, next);
    } catch {
      /* Archival does not depend on the index. */
    }
  }
  settleMaps(s, results, true);
  return results;
}
type Request = { decision: Decision; source: string; round: string };
async function inspectFlat(
  s: Context,
  m: Manifest,
  options: {
    record?: boolean;
    manual?: Request;
    trustMarker?: boolean;
    index?: { previous: Index; next: Index };
  } = {},
): Promise<Reply> {
  const old = committed(s, m);
  const result = empty(s, m);
  const dir = join(s.rounds, m.round);
  const manual = options.manual;
  if (manual) {
    check(
      !s.closed && manual.round === m.round,
      "対象の回を明示してください。",
    );
    check(manual.source.trim(), "本人の明示連絡の出典を指定してください。");
  }
  try {
    if (old && (!stat(s.shared) || !stat(join(directory(s.shared), m.round))))
      return old;
    let key: string | undefined;
    if (options.index && !old) {
      try {
        key = signature(s, m);
      } catch {
        /* Use the normal diagnostics below. */
      }
      if (key && options.index.previous[m.round] === key) {
        options.index.next[m.round] = key;
        return result;
      }
    }
    // Do not hold two copies of an entire round during the stability check.
    const first = snapshot(s, m, true);
    if (
      old &&
      old.fingerprint === first.fingerprint &&
      (!manual || old.decision === manual.decision) &&
      !(
        options.trustMarker &&
        first.entries.has("approved.txt") &&
        !old.decision &&
        s.ids.at(-1) === m.round
      )
    )
      return old;
    const idle =
      first.entries.size > 0 &&
      m.images.every(
        (img) => first.entries.get(img.name)?.digest === img.hash,
      ) &&
      [...first.entries.keys()].every(
        (name) =>
          [
            "00-index.txt",
            "round.json",
            "seen.txt",
            "done-template.txt",
            "approve-template.txt",
          ].includes(name) || m.images.some((img) => img.name === name),
      );
    if (idle && !manual && !old) {
      const seen = first.entries.get("seen.txt");
      if (seen) {
        check(
          seen.data?.toString().trim() === m.token,
          "seen.txt の対象が異なります。",
        );
        result.state = "seen";
      } else if (options.index && key && signature(s, m) === key) {
        options.index.next[m.round] = key;
      }
      return result;
    }
    const stable = first.stable;
    first.entries.clear();
    await delay(250);
    const current = snapshot(s, m);
    check(
      stable === current.stable,
      "保存中です。完了後に再度 pull してください。",
    );
    const attachments = new Map<string, Buffer>();
    for (const [n, img] of m.images.entries()) {
      const screen = result.screens[n]!;
      const copy = current.entries.get(img.name);
      check(copy, "共有画像がありません: " + img.name);
      const other = current.entries.get(marked(img.name));
      const changed = copy.digest !== img.hash;
      const separate = other && other.digest !== img.hash;
      check(
        !(changed && separate),
        "上書きと別名の両方が変更されています: " + img.name,
      );
      if (changed || separate) {
        const name = changed ? img.name : marked(img.name);
        const data = current.entries.get(name)!.data!;
        const { width, height } = png(data, name);
        check(
          width === img.width && height === img.height,
          "原本と寸法が異なります: " + name,
        );
        attachments.set(marked(img.name), data);
        screen.annotated = join("exchange", s.id, m.round, name);
      }
      const comment = stem(img) + ".txt",
        voice = stem(img) + ".m4a";
      const text = current.entries.get(comment)?.data,
        audio = current.entries.get(voice)?.data;
      if (text) {
        const content = new TextDecoder("utf-8", { fatal: true })
          .decode(text)
          .trim();
        if (content) {
          screen.comments.push(content);
          attachments.set(comment, text);
        }
      }
      if (audio) {
        check(
          audio.length > 12 && audio.toString("ascii", 4, 8) === "ftyp",
          "音声ファイルを確認してください: " + voice,
        );
        screen.audio.push(join("exchange", s.id, m.round, voice));
        attachments.set(voice, audio);
      }
    }
    const done = current.entries.get("done.txt"),
      approved = current.entries.get("approved.txt");
    check(
      !(done && approved),
      "done.txt と approved.txt が競合しています。本人に確認してください。",
    );
    const marker = approved ? "approved" : done ? "changes_requested" : null;
    if (marker)
      check(
        (approved ?? done)!.data?.toString() === stamp(m, marker),
        "別の回または不正な判定ファイルです。正しいテンプレートを使用してください。",
      );
    if (manual && marker)
      check(
        manual.decision === marker,
        "本人の連絡と判定ファイルが一致しません。",
      );
    const seen = current.entries.get("seen.txt");
    if (seen)
      check(
        seen.data?.toString().trim() === m.token,
        "seen.txt の対象が異なります。",
      );
    let decision = manual?.decision ?? marker;
    if (decision === "approved") {
      const reason =
        s.ids.at(-1) !== m.round || revision(s.root) !== m.revision
          ? "対象版が変わっています。現版には承認を適用できません。"
          : options.record && !manual && !options.trustMarker
            ? "本人専用の共有なら --trust-marker、別経路で確認した場合は approve を使用してください。"
            : null;
      if (reason) {
        check(!manual && attachments.size > 0, reason);
        result.warnings.push(reason);
        decision = null;
      }
    }
    result.state =
      attachments.size || decision === "changes_requested"
        ? "feedback"
        : seen || decision
          ? "seen"
          : "unseen";
    if (!decision && !attachments.size)
      return old
        ? {
            ...old,
            warnings: [
              "共有側で添付が取り除かれました。確定履歴を表示します。",
            ],
          }
        : result;
    result.pending = attachments.size || 1;
    if (!options.record) return result;
    if (
      old &&
      old.fingerprint === current.fingerprint &&
      old.decision === decision
    )
      return old;
    const replies = directory(join(dir, "replies"), true);
    const temp = fs.mkdtempSync(join(replies, ".pending-"));
    try {
      const number =
        fs.readdirSync(replies).filter((n) => /^reply-\d+$/.test(n)).length + 1;
      const id = "reply-" + String(number).padStart(3, "0");
      const target = join(roundPath(s, m.round), "replies", id);
      for (const [name, bytes] of attachments) {
        const dest = join(temp, name);
        fs.writeFileSync(dest, bytes, { flag: "wx" });
        check(hash(read(dest)) === hash(bytes), "コピーの検証に失敗しました。");
      }
      check(
        snapshot(s, m).stable === current.stable,
        "取り込み中にファイルが変更されました。再試行してください。",
      );
      for (const [i, screen] of result.screens.entries()) {
        const img = m.images[i]!;
        if (screen.annotated) screen.annotated = join(target, marked(img.name));
        if (screen.audio.length)
          screen.audio = [join(target, stem(img) + ".m4a")];
      }
      const reply: Reply = {
        ...result,
        reply_id: s.id + "-" + m.round + "-" + id,
        decision,
        source:
          manual?.source ??
          (approved ? "approved.txt" : done ? "done.txt" : "files"),
        pending: 0,
        fingerprint: current.fingerprint,
        confirmed_at: new Date().toISOString(),
      };
      write(join(temp, "reply.json"), reply);
      fs.renameSync(temp, join(replies, id));
      return { ...reply, fresh: true };
    } finally {
      fs.rmSync(temp, { recursive: true, force: true });
    }
  } catch (error) {
    const warning = error instanceof Error ? error.message : String(error);
    return {
      ...(old ?? empty(s, m)),
      error: warning,
      warnings: [warning],
      pending: 1,
    };
  }
}

export async function inspect(
  s: Context,
  m: Manifest,
  options: Parameters<typeof inspectFlat>[2] = {},
): Promise<Reply> {
  const result = await inspectFlat(s, m, options);
  manifests.set(result, m);
  result.new_ids =
    result.fresh &&
    result.reply_id &&
    result.screens.some(
      (i) => i.annotated || i.comments.length || i.audio.length,
    )
      ? [result.reply_id]
      : [];
  const history = messages(s, m, result, !!options.record);
  result.messages = history;
  const last = history.filter((entry) => !entry.map).at(-1);
  if (last) {
    result.state = "feedback";
    result.fresh = result.new_ids.length > 0;
    if (!result.confirmed_at || result.confirmed_at < last.created) {
      result.reply_id = last.id;
      result.confirmed_at = last.created;
      result.source = last.source;
      result.screens = result.screens.map(
        (screen) => last.screens.find((i) => i.id === screen.id) ?? screen,
      );
    }
  }
  return result;
}

// A late reply belongs to the post it was drawn on, even if a newer post exists.
export function conversation(s: Context, results: Reply[]) {
  const turns = results.map((result) => {
    const m = manifests.get(result) ?? manifest(s, result.round);
    const folder = join(s.rounds, m.round, "replies");
    const replies = stat(folder)
      ? fs
          .readdirSync(directory(folder))
          .filter((id) => /^reply-\d+$/.test(id))
          .sort((a, b) => a.localeCompare(b, "en", { numeric: true }))
          .map((id) => {
            const reply = json<Reply>(
              join(directory(join(folder, id)), "reply.json"),
            );
            return {
              map: undefined,
              id: reply.reply_id,
              created: reply.confirmed_at,
              source: reply.source,
              decision: reply.decision,
              screens: reply.screens.filter(
                (i) => i.annotated || i.comments.length || i.audio.length,
              ),
            };
          })
      : [];
    return {
      session: s.id,
      ...(m.groups ? { groups: m.groups } : {}),
      ...(m.diagram ? { diagram: m.diagram } : {}),
      branch: m.branch ?? s.branch,
      author: m.author ?? "エージェント",
      round: m.round,
      title: m.title,
      message: m.message,
      created: m.created,
      revision: m.revision,
      state: result.state,
      images: m.images.map((image, i) => ({
        id: image.id,
        revision_number: image.revision_number,
        version_id: image.version_id,
        parent_version_id: image.parent_version_id,
        ...(image.version ? { version: image.version } : {}),
        caption: image.caption,
        change: image.change,
        original: result.screens[i]!.original,
      })),
      replies: [
        ...replies.filter((r) => r.screens.length),
        ...(result.messages ?? []),
      ].sort((a, b) => (a.created ?? "").localeCompare(b.created ?? "")),
    };
  });
  return { project: s.project, session: s.id, turns };
}

type Turn = ReturnType<typeof conversation>["turns"][number];
export function agentMessage(
  turn: { branch?: string; diagram?: Diagram; groups?: Group[] } & Pick<
    Turn,
    "session" | "round" | "message" | "created" | "author"
  > & {
      images: {
        id: string;
        original: string;
        caption: string;
        version?: number;
        revision_number?: number;
        version_id?: string;
        parent_version_id?: string | null;
      }[];
    },
) {
  return {
    id: turn.session + "/" + turn.round,
    ...(turn.groups ? { groups: turn.groups } : {}),
    ...(turn.diagram ? { diagram: turn.diagram } : {}),
    branch: turn.branch,
    session: turn.session,
    round: turn.round,
    created: turn.created,
    role: "agent" as const,
    author: turn.author,
    kind: turn.images.length ? "image" : "text",
    text: turn.message,
    images: turn.images.map((i) => ({
      screen: i.id,
      revision_number: i.revision_number,
      version_id: i.version_id,
      parent_version_id: i.parent_version_id,
      ...(i.version ? { version: i.version } : {}),
      caption: i.caption,
      path: i.original,
    })),
    audio: [] as string[],
    reply_to: null,
  };
}

function humanMessage(turn: Turn, reply: Turn["replies"][number]) {
  const map = reply.map;
  const images = reply.screens.flatMap((i) =>
    i.annotated
      ? [
          {
            screen: map?.kind === "overview" ? null : i.id,
            ...(map ? { map } : {}),
            path: i.annotated,
            caption:
              map?.kind === "overview"
                ? "マップ全体図"
                : (turn.images.find((img) => img.id === i.id)?.caption ?? i.id),
          },
        ]
      : [],
  );
  const text = reply.screens.flatMap((i) => i.comments).join("\n");
  return {
    id: reply.id,
    ...(map ? { map } : {}),
    branch: turn.branch,
    role: "human" as const,
    author: "あなた",
    kind: images.length ? "image" : text ? "text" : "audio",
    text,
    images,
    audio: reply.screens.flatMap((i) => i.audio),
    reply_to: turn.session + "/" + turn.round,
    screens:
      map?.kind === "overview" ? map.targets : reply.screens.map((i) => i.id),
  };
}

export function projectHistory(
  threads: ReturnType<typeof conversation>[],
  required: Set<string>,
  limit?: number,
) {
  const ordered = threads
    .flatMap((thread) => thread.turns)
    .sort(
      (a, b) =>
        a.created.localeCompare(b.created) ||
        a.session.localeCompare(b.session) ||
        a.round.localeCompare(b.round, "en", { numeric: true }),
    );
  // Limit the view only after collecting all replies, including late ones.
  const keep = new Set(ordered.slice(limit === undefined ? 0 : -limit));
  if (limit !== undefined) {
    let latest: (typeof ordered)[number] | undefined;
    let lastTime = "";
    for (const turn of ordered) {
      if (required.has(turn.session + "/" + turn.round)) keep.add(turn);
      for (const reply of turn.replies) {
        const time = reply.created ?? turn.created;
        if (time >= lastTime) {
          lastTime = time;
          latest = turn;
        }
      }
    }
    if (latest) keep.add(latest);
  }
  // A context window must not split one send across two rounds.
  if (limit !== undefined) {
    const selected = new Set<string>();
    for (const turn of keep)
      for (const reply of turn.replies)
        if (reply.map) selected.add(turn.session + "/" + reply.map.id);
    for (const turn of ordered)
      if (
        turn.replies.some(
          (reply) =>
            reply.map && selected.has(turn.session + "/" + reply.map.id),
        )
      )
        keep.add(turn);
  }
  const turns = ordered.filter((turn) => keep.has(turn));
  const timeline = turns
    .flatMap((t, turn_index) => {
      const ref = { turn_index, session: t.session, round: t.round };
      return [
        {
          ...agentMessage(t),
          turn_index,
          reply_id: null,
          reply_index: null,
        },
        ...t.replies.map((r, reply_index) => ({
          reply_index,
          ...ref,
          ...humanMessage(t, r),
          created: r.created && r.created > t.created ? r.created : t.created,
          reply_id: r.id,
        })),
      ];
    })
    .sort(
      (a, b) =>
        a.created.localeCompare(b.created) ||
        Number(a.role === "human") - Number(b.role === "human"),
    );
  return { turns, timeline, omitted_turns: ordered.length - turns.length };
}

// Staging a part is not delivery. Publish once per session only after every
// individually verified message is present, including parts on older rounds.
export function settleMaps(s: Context, results: Reply[], record: boolean) {
  const batches = new Map<string, NativeEntry[]>();
  for (const result of results)
    for (const entry of result.messages ?? []) {
      if (!entry.map) continue;
      const parts = batches.get(entry.map.id) ?? [];
      parts.push(entry);
      batches.set(entry.map.id, parts);
    }
  for (const [id, parts] of batches) {
    if (!/^[0-9a-f-]{36}$/.test(id)) continue;
    const marker = join(s.folder, ".map-" + id + ".json");
    const total = parts[0]!.map!.total;
    const ready =
      parts.length === total &&
      new Set(parts.map((p) => p.map!.part)).size === total &&
      parts.every((p) => p.map!.total === total);
    const prior = stat(marker) ? new Set(json<string[]>(marker)) : undefined;
    const fresh = record && ready && !prior;
    if (fresh)
      write(
        marker,
        parts.map((p) => p.id),
      );
    for (const r of results) {
      r.messages = r.messages?.filter((e) => {
        if (e.map?.id !== id) return true;
        if (!fresh && !prior?.has(e.id)) {
          r.pending++;
          return false;
        }
        if (fresh) {
          r.new_ids!.push(e.id);
          r.fresh = true;
        }
        r.state = "feedback";
        if (!r.confirmed_at || r.confirmed_at < e.created) {
          r.reply_id = e.id;
          r.confirmed_at = e.created;
          r.source = e.source;
          if (e.map.kind === "crop")
            r.screens = r.screens.map(
              (i) => e.screens.find((part) => part.id === i.id) ?? i,
            );
        }
        return true;
      });
    }
  }
}
