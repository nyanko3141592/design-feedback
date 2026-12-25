import * as fs from "node:fs";
import { join } from "node:path";
import {
  check,
  directory,
  hash,
  json,
  png,
  read,
  stat,
  write,
} from "./files.js";
import { type Context, roundPath } from "./project.js";
import type { Manifest, Reply } from "./review.js";

interface Message {
  map?: Pick<MapPart, "id" | "total" | "kind" | "part">;
  schema: number;
  id: string;
  token: string;
  screen: string;
  created: string;
  files: Record<string, string>;
}
export interface MapPart {
  id: string;
  part: number;
  total: number;
  kind: "overview" | "crop";
  targets: string[];
  groups: string[];
  versions?: string[];
}
export interface Entry {
  map?: MapPart;
  id: string;
  created: string;
  source: "ipad";
  decision: null;
  screens: Reply["screens"];
}
const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/;
export function messages(
  s: Context,
  m: Manifest,
  result: Reply,
  record: boolean,
) {
  const local = join(s.rounds, m.round, "messages");
  const entries: Entry[] = [];
  const known = new Set<string>();
  if (stat(local))
    for (const id of fs
      .readdirSync(directory(local))
      .filter((n) => uuid.test(n))) {
      entries.push(json<Entry>(join(directory(join(local, id)), "reply.json")));
      known.add(id);
    }
  const shared = join(s.shared, m.round);
  const load = (id: string, root: string) => {
    check(uuid.test(id), "返信 ID が不正です");
    const dir = directory(join(root, id));
    const receipt = join(dir, "message.json");
    if (!stat(receipt)) {
      result.pending++;
      return;
    }
    const info: Message = JSON.parse(read(receipt, 8192).toString());
    const screen = m.images.find((i) => i.id === info.screen);
    check(
      info.schema === 1 &&
        info.token === m.token &&
        info.id === id &&
        screen &&
        typeof info.created === "string" &&
        new Date(info.created).toISOString() === info.created,
      "投稿と返信が一致しません",
    );
    const target = join(
      record ? roundPath(s, m.round) : join("exchange", s.id, m.round),
      "messages",
      id,
    );
    const original = join(roundPath(s, m.round), "original", screen.name);
    const item: Reply["screens"][number] = {
      id: screen.id,
      original,
      annotated: null,
      comments: [],
      audio: [],
    };
    const files = new Map<string, Buffer>();
    for (const [name, digest] of Object.entries(info.files)) {
      check(
        ["ink.png", "note.txt", "voice.m4a"].includes(name),
        "未知の添付です",
      );
      const bytes = read(
        join(dir, name),
        name === "note.txt" ? 1024 * 1024 : undefined,
      );
      check(hash(bytes) === digest, "返信の同期中か添付が破損しています");
      if (name === "ink.png") {
        const size = png(bytes, name);
        check(
          (info.map?.kind === "overview" ||
            (size.width === screen.width && size.height === screen.height)) &&
            digest !== screen.hash,
          "手書き画像と原画を確認してください",
        );
        item.annotated = join(target, name);
      } else if (name === "note.txt") {
        const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
        check(text.trim(), "空のメモです");
        item.comments.push(text);
      } else {
        check(
          bytes.length > 12 && bytes.toString("ascii", 4, 8) === "ftyp",
          "音声を確認してください",
        );
        item.audio.push(join(target, name));
      }
      files.set(name, bytes);
    }
    check(files.size, "返信に添付がありません");
    // Keep the envelope inside the existing hashed note attachment.
    const note = item.comments[0] ?? "";
    let map: MapPart | undefined;
    if (item.annotated && note.startsWith("DFMAP1 ")) {
      const [header, ...body] = note.split("\n");
      const meta = JSON.parse(header!.slice(7));
      check(
        typeof meta.id === "string" &&
          uuid.test(meta.id) &&
          Number.isSafeInteger(meta.total) &&
          Number.isSafeInteger(meta.part) &&
          meta.part >= 0 &&
          meta.part < meta.total &&
          meta.kind === (meta.part === meta.total - 1 ? "overview" : "crop") &&
          [meta.targets, meta.groups].every(
            (a) => Array.isArray(a) && a.every((x) => typeof x === "string"),
          ),
        "全体図の送信情報を確認してください",
      );
      map = {
        id: meta.id,
        part: meta.part,
        total: meta.total,
        kind: meta.kind,
        targets: meta.targets,
        groups: meta.groups,
        ...(Array.isArray(meta.versions) &&
        meta.versions.every((v: unknown) => typeof v === "string")
          ? { versions: meta.versions }
          : {}),
      };
      item.comments = body.length ? [body.join("\n")] : [];
    }
    if (info.map)
      check(
        map &&
          map.id === info.map.id &&
          map.part === info.map.part &&
          map.kind === info.map.kind &&
          map.total === info.map.total,
        "送信IDと添付が一致しません",
      );
    const entry: Entry = {
      ...(map ? { map } : {}),
      id: s.id + "-" + m.round + "-" + id,
      created: info.created,
      source: "ipad",
      decision: null,
      screens: [item],
    };
    if (record) {
      const temp = fs.mkdtempSync(join(directory(local, true), ".pending-"));
      try {
        for (const [name, data] of files)
          fs.writeFileSync(join(temp, name), data, { flag: "wx" });
        write(join(temp, "reply.json"), entry);
        fs.renameSync(temp, join(local, id));
        if (!map) result.new_ids!.push(entry.id);
      } finally {
        fs.rmSync(temp, { recursive: true, force: true });
      }
    } else if (!map) result.pending++;
    entries.push(entry);
  };
  try {
    if (stat(s.shared) && stat(join(directory(s.shared), m.round))) {
      const root = join(directory(shared), "messages");
      if (stat(root))
        for (const id of fs.readdirSync(directory(root))) {
          if (id.startsWith(".") || known.has(id)) continue;
          try {
            load(id, root);
          } catch (e) {
            result.error = id + ": " + String(e);
            result.warnings.push(result.error);
            result.pending++;
          }
        }
    }
  } catch (e) {
    result.error = String(e);
    result.warnings.push(result.error);
    result.pending++;
  }
  return entries.sort(
    (a, b) => a.created.localeCompare(b.created) || a.id.localeCompare(b.id),
  );
}
