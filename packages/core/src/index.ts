import { input, type Asset } from "./format.js";
import * as fs from "node:fs";
import { basename, join } from "node:path";
import { randomUUID } from "node:crypto";
import { execFileSync } from "node:child_process";
import { check, directory, hash, png, read, stat, write } from "./files.js";
import { type Context, git, revision, session, roundPath } from "./project.js";
import {
  type Diagram,
  type Image,
  type Manifest,
  manifest,
  stamp,
  agentMessage,
} from "./review.js";
export { init, session, sessions, revision } from "./project.js";
export {
  pullRounds,
  settleMaps,
  manifest,
  inspect,
  conversation,
  projectHistory,
} from "./review.js";
export { projectRoot, check } from "./files.js";

interface Push {
  format?: string;
  diagram?: string;
  author?: string;
  markers?: boolean;
  title?: string;
  message?: string;
  caption?: string[];
  drop?: string[];
  capture?: string;
  expect?: string[];
}
function line(value: string) {
  check(
    value.trim() && !/[\r\n\x00-\x1f]/.test(value),
    "タイトル・説明には空でない1行を指定してください。",
  );
  return value.trim();
}
function readDiagram(path: string, images: Image[]): Diagram {
  const data = read(path, 64 * 1024);
  let parsed: unknown;
  try {
    parsed = JSON.parse(data.toString("utf8"));
  } catch {
    throw new Error("--diagram の JSON を読み取れません。");
  }
  return diagramData(parsed, images);
}
function diagramData(parsed: unknown, images: Image[]): Diagram {
  const edges = (parsed as { edges?: unknown } | null)?.edges;
  check(
    Array.isArray(edges) && edges.length > 0 && edges.length <= 64,
    "--diagram の edges には接続を1〜64件指定してください。",
  );
  const ids = new Set(images.map((i) => i.id));
  const seen = new Set<string>();
  return {
    edges: edges.map((edge, i) => {
      const { from, to, label } = edge ?? {};
      check(
        ids.has(from) && ids.has(to) && from !== to,
        `接続 ${i + 1} の from と to に今回の異なる画像IDを指定してください。`,
      );
      check(
        label === undefined ||
          (typeof label === "string" && [...label].length <= 40),
        "接続ラベルは40文字以内の1行にしてください。",
      );
      const item = {
        from,
        to,
        ...(label === undefined ? {} : { label: line(label) }),
      };
      const key = JSON.stringify(item);
      check(!seen.has(key), "同じ接続が重複しています。");
      seen.add(key);
      return item;
    }),
  };
}
function collect(
  files: string[],
  opts: Push,
  prev?: Manifest,
  assets?: Asset[],
) {
  check(
    files.length,
    "番号付きの PNG を1枚以上指定してください。例: 1-home.png",
  );
  const captions = new Map<string, string>();
  for (const pair of opts.caption ?? []) {
    const split = pair.indexOf("=");
    check(
      split > 0,
      "キャプションは 1-home.png=一覧 の形式で指定してください。",
    );
    const file = pair.slice(0, split);
    check(!captions.has(file), "説明が重複しています: " + file);
    captions.set(file, line(pair.slice(split + 1)));
  }
  let total = 0;
  const images: Image[] = [];
  const data = new Map<string, Buffer>();
  for (const [index, file] of files.entries()) {
    const asset = assets?.[index];
    const name = asset?.name ?? basename(file);
    const match = /^[1-9]\d*[a-z]?-([a-z0-9][a-z0-9_-]*)\.png$/.exec(name);
    check(
      match && !name.endsWith("_annotated.png"),
      "番号付き PNG を指定してください。例: 2b-login-retry.png → " + name,
    );
    const id = asset?.id ?? match[1]!;
    check(!images.some((i) => i.id === id), "画像 ID が重複しています: " + id);
    const old = prev?.images.find((img) => img.id === id);
    const bytes = read(file),
      digest = hash(bytes);
    total += bytes.length;
    check(total <= 60 * 1024 * 1024, "原本の合計は60 MiB以内にしてください。");
    const caption = captions.get(name) ?? asset?.caption ?? old?.caption ?? id;
    captions.delete(name);
    data.set(name, bytes);
    images.push({
      id,
      ...(asset?.version ? { version: asset.version } : {}),
      name,
      caption,
      hash: digest,
      ...png(bytes, name),
      size: bytes.length,
      mtimeMs: 0,
      change: !old ? "追加" : old.hash === digest ? "同一" : "変更",
    });
  }
  check(
    captions.size === 0,
    "説明の対象画像がありません: " + [...captions.keys()].join(", "),
  );
  for (const expected of opts.expect ?? [])
    check(data.has(expected), "指定された画像がありません: " + expected);
  const removed =
    prev?.images
      .filter((img) => !images.some((i) => i.id === img.id))
      .map((i) => i.name) ?? [];
  for (const name of removed)
    check(
      assets || opts.drop?.includes(name),
      "前回の画像が不足しています: " + name + "。意図した削除は --drop " + name,
    );
  for (const name of opts.drop ?? [])
    check(removed.includes(name), "削除対象を確認してください: " + name);
  images.sort((a, b) => a.name.localeCompare(b.name, "en", { numeric: true }));
  return { images, removed, data };
}
export async function push(s: Context, files: string[], opts: Push = {}) {
  check(
    !s.closed,
    "終了したセッションです。--session で新しい対象名を指定してください。",
  );
  const previous = s.ids.length ? manifest(s) : undefined;
  const round =
    "r" + String(Number(previous?.round.slice(1) ?? 0) + 1).padStart(3, "0");
  const rev = revision(s.root);
  const temp = fs.mkdtempSync(join(s.folder, ".capture-"));
  try {
    const spec = opts.format !== undefined ? input(opts.format) : undefined;
    if (spec) {
      check(
        !files.length && !opts.capture,
        "--format と入力画像・--capture は同時に指定できません。",
      );
      files = spec.assets.map((a) => a.path);
    }
    if (opts.capture) {
      check(!files.length, "--capture と入力画像は同時に指定できません。");
      execFileSync(opts.capture, [], {
        cwd: s.root,
        env: { ...process.env, DESIGN_FEEDBACK_OUTPUT: temp },
        stdio: ["ignore", 2, 2],
      });
      files = fs
        .readdirSync(temp)
        .filter((n) => n.endsWith(".png"))
        .map((n) => join(temp, n));
    }
    const textOnly =
      !files.length &&
      opts.message &&
      !opts.capture &&
      !opts.expect &&
      !opts.drop &&
      !opts.caption &&
      !opts.markers;
    let reference = previous;
    if (!textOnly) {
      for (
        let i = s.ids.length - 2;
        reference && !reference.images.length && i >= 0;
        i--
      )
        reference = manifest(s, s.ids[i]);
    }
    const { images, removed, data } = textOnly
      ? {
          images: [] as Image[],
          removed: [] as string[],
          data: new Map<string, Buffer>(),
        }
      : collect(files, opts, reference, spec?.assets);
    // Usually just one lookup. Walk past text, omitted IDs and legacy manifests
    // until each image has a known ancestor or its history is exhausted.
    const unresolved = new Set(images.map((image) => image.id));
    const prior = new Map<string, { round: string; image: Image }[]>();
    for (let j = s.ids.length - 1; unresolved.size && j >= 0; j--) {
      const past = manifest(s, s.ids[j]);
      for (const image of past.images) {
        if (!unresolved.has(image.id)) continue;
        const stack = prior.get(image.id) ?? [];
        stack.push({ round: past.round, image });
        prior.set(image.id, stack);
        if (image.version_id && image.revision_number)
          unresolved.delete(image.id);
      }
    }
    for (const image of images) {
      let last: Image | undefined;
      for (const item of [
        ...(prior.get(image.id) ?? []).reverse(),
        { round, image },
      ]) {
        const next = item.image;
        if (!next.version_id || !next.revision_number) {
          const same = last?.hash === next.hash;
          next.revision_number = (last?.revision_number ?? 0) + (same ? 0 : 1);
          next.version_id = same
            ? last!.version_id
            : item.round + "/" + image.id;
          next.parent_version_id =
            (same ? last?.parent_version_id : last?.version_id) ?? null;
        }
        last = next;
      }
    }
    const author = line(opts.author ?? spec?.author ?? "エージェント");
    check(author.length <= 80, "表示名は80文字以内にしてください。");
    const branch =
      spec?.branch ??
      (rev === "local"
        ? ""
        : git(s.root, "branch", "--show-current").toString().trimEnd());
    const m: Manifest = {
      ...(opts.diagram !== undefined
        ? { diagram: readDiagram(opts.diagram, images) }
        : spec?.diagram
          ? { diagram: diagramData(spec.diagram, images) }
          : {}),
      ...(spec?.groups ? { groups: spec.groups } : {}),
      branch,
      author,
      round,
      session: s.id,
      revision: rev,
      title: line(opts.title ?? spec?.title ?? previous?.title ?? s.target),
      message: opts.message
        ? line(opts.message)
        : (spec?.message ?? "画像を投稿しました"),
      images,
      removed,
      token: randomUUID(),
      created: new Date().toISOString(),
    };
    const bundle = directory(join(temp, "bundle"), true);
    const originals = directory(join(bundle, "original"), true);
    const exchange = directory(join(temp, "exchange"), true);
    for (const img of images) {
      const file = data.get(img.name)!;
      fs.writeFileSync(join(originals, img.name), file, {
        flag: "wx",
        mode: 0o400,
      });
      fs.writeFileSync(join(exchange, img.name), file, { flag: "wx" });
      img.mtimeMs = fs.statSync(join(exchange, img.name)).mtimeMs;
    }
    const list = [
      author + " · " + m.title + " / " + round,
      m.message,
      "",
      ...images.map((i) => "[" + i.change + "] " + i.name + " — " + i.caption),
      ...removed.map((n) => "[削除] " + n),
      "",
      ...(textOnly
        ? []
        : [
            "iPad で画像に描き込み、画像メッセージとして会話に参加できます。",
            "返信は任意です。画像と同じ名前の .txt や .m4a も添えられます。",
          ]),
    ];
    fs.writeFileSync(join(exchange, "00-index.txt"), list.join("\n") + "\n");
    if (opts.markers) {
      fs.writeFileSync(
        join(exchange, "done-template.txt"),
        stamp(m, "changes_requested"),
      );
      fs.writeFileSync(
        join(exchange, "approve-template.txt"),
        stamp(m, "approved"),
      );
    }
    write(join(exchange, "round.json"), {
      schema: 1,
      ...(m.groups ? { groups: m.groups } : {}),
      ...(m.diagram ? { diagram: m.diagram } : {}),
      branch,
      author,
      project: { id: s.projectId, name: s.project },
      session: s.id,
      round,
      created: m.created,
      title: m.title,
      message: m.message,
      token: m.token,
      removed,
      images: images.map(
        ({
          id,
          name,
          caption,
          width,
          height,
          hash,
          change,
          version,
          revision_number,
          version_id,
          parent_version_id,
        }) => ({
          revision_number,
          version_id,
          parent_version_id,
          ...(version ? { version } : {}),
          id,
          name,
          caption,
          width,
          height,
          hash,
          change,
        }),
      ),
    });
    write(join(bundle, "manifest.json"), m);
    check(
      revision(s.root) === rev && session(s.root, s.target).id === s.id,
      "画像の準備中に対象版が変わりました。画像を再出力してください。",
    );
    check(!stat(join(s.folder, "closed.json")), "セッションは終了しています。");
    const dest = join(directory(s.shared, true), round);
    check(!stat(dest), "同じ回が共有先にあります。status で確認してください。");
    const local = join(s.rounds, round);
    fs.renameSync(bundle, local);
    try {
      fs.renameSync(exchange, dest);
    } catch (error) {
      fs.renameSync(local, bundle);
      throw error;
    }
    return {
      manifest: m,
      path: dest,
      event: agentMessage({
        ...m,
        author,
        images: images.map((i) => ({
          ...i,
          original: join(roundPath(s, round), "original", i.name),
        })),
      }),
      notice:
        s.project +
        " の会話に" +
        (images.length
          ? "画像 " + images.length + " 枚とメッセージ"
          : "メッセージ") +
        "を投稿しました。\n" +
        author +
        " · " +
        m.message,
    };
  } finally {
    fs.rmSync(temp, { recursive: true, force: true });
  }
}
export function close(s: Context) {
  if (!s.closed)
    write(join(s.folder, "closed.json"), {
      closedAt: new Date().toISOString(),
    });
  return { session: s.id, closed: true };
}
