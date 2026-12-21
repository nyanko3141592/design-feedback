import { basename, dirname, join } from "node:path";
import { check, read, hash } from "./files.js";

export interface Group {
  id: string;
  title: string;
  members: string[];
  layout: string;
}
export interface Asset {
  id: string;
  name: string;
  path: string;
  caption?: string;
  version?: number;
}
export function text(value: unknown) {
  return typeof value === "string" && value.trim() ? value.trim() : undefined;
}
export function groups(value: unknown, ids: Set<string>): Group[] | undefined {
  if (!Array.isArray(value)) return;
  const result: Group[] = [];
  const used = new Set<string>();
  for (const g of value) {
    if (!Array.isArray(g?.members)) continue;
    const members = [
      ...new Set<string>(
        g.members.filter((id: string) => ids.has(id) && !used.has(id)),
      ),
    ];
    const id = text(g.id) ?? "group-" + (result.length + 1);
    if (!members.length || result.some((group) => group.id === id)) continue;
    result.push({
      id,
      members,
      title: text(g.title) ?? text(g.label) ?? id,
      layout: text(g.layout) ?? "row",
    });
    members.forEach((member) => used.add(member));
  }
  return result.length ? result : undefined;
}

// Only the image references are input paths. Never interpret arbitrary metadata as paths.
export function input(file: string) {
  const contents = read(file, 1024 * 1024).toString("utf8");
  let raw;
  try {
    raw = JSON.parse(contents);
  } catch {
    throw new Error(
      `--format の ${file} を JSON として読めません。引用符・カンマ・括弧を確認してください。最小例: {"images":[{"id":"a","name":"a.png"}]}`,
    );
  }
  check(
    Array.isArray(raw?.images) && raw.images.length,
    "--format には images 配列を指定してください。",
  );
  const ids = new Set<string>();
  const assets: Asset[] = raw.images.map(
    (entry: Record<string, unknown>, i: number) => {
      const id = text(entry?.id);
      const src = entry?.name;
      check(
        id &&
          !ids.has(id.normalize()) &&
          !/[\x00-\x1f]/.test(id) &&
          Buffer.byteLength(id) <= 512,
        "画像IDが空、不正、または重複しています。",
      );
      ids.add(id.normalize());
      check(
        typeof src === "string" &&
          basename(src) === src &&
          !["", ".", ".."].includes(src),
        "name は JSON と同じディレクトリにある画像のファイル名にしてください。",
      );
      const slug =
        /^[a-z0-9][a-z0-9_-]{0,79}$/.test(id) && !id.endsWith("_annotated")
          ? id
          : "asset-" + hash(id).slice(0, 16);
      return {
        id,
        name: i + 1 + "-" + slug + ".png",
        path: join(dirname(file), src),
        caption: text(entry.caption) ?? text(entry.label),
        version:
          typeof entry.version === "number" &&
          Number.isSafeInteger(entry.version) &&
          entry.version > 0
            ? entry.version
            : undefined,
      };
    },
  );
  return {
    assets,
    groups: groups(raw.groups, new Set(assets.map((a) => a.id))),
    diagram: raw.diagram as unknown,
    message: text(raw.message) ?? text(raw.text),
    title: text(raw.title),
    author: text(raw.author),
    branch: text(raw.branch),
  };
}
