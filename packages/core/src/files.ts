import * as fs from "node:fs";
import { join, resolve } from "node:path";
import { createHash, randomUUID } from "node:crypto";
import { PNG } from "pngjs";

export function check(condition: unknown, message: string): asserts condition {
  if (!condition) throw new Error(message);
}
export function safeId(id: string) {
  check(
    /^[a-z0-9][a-z0-9_-]{0,79}$/.test(id),
    "ID は英小文字・数字で始め、英小文字・数字・_・- の80文字以内にしてください: " +
      id,
  );
  return id;
}
export function hash(bytes: Buffer | string) {
  return createHash("sha256").update(bytes).digest("hex");
}
export function stat(path: string) {
  return fs.lstatSync(path, { throwIfNoEntry: false });
}
export function directory(path: string, create = false) {
  if (create && !stat(path)) fs.mkdirSync(path, { mode: 0o700 });
  check(
    stat(path)?.isDirectory(),
    "通常のフォルダが必要です（リンク不可）: " + path,
  );
  return path;
}
function withFile<T>(path: string, max: number, body: (fd: number) => T) {
  const info = stat(path);
  check(
    info && info.isFile() && info.nlink === 1 && info.size <= max,
    "通常ファイルでないか、上限を超えています: " + path,
  );
  const fd = fs.openSync(path, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW);
  try {
    const actual = fs.fstatSync(fd);
    check(
      actual.ino === info.ino && actual.dev === info.dev,
      "読み取り中に変更されました: " + path,
    );
    return body(fd);
  } finally {
    fs.closeSync(fd);
  }
}
export function read(path: string, max = 48 * 1024 * 1024) {
  return withFile(path, max, (fd) => fs.readFileSync(fd));
}
// The first stability pass needs only the content digest of binary files.
const block = Buffer.allocUnsafe(128 * 1024);
export function digestFile(path: string) {
  const limit = 48 * 1024 * 1024;
  return withFile(path, limit, (fd) => {
    const h = createHash("sha256");
    let length = 0;
    for (;;) {
      const n = fs.readSync(fd, block, 0, block.length, null);
      if (!n) break;
      length += n;
      check(length <= limit, "読み取り中に上限を超えました: " + path);
      h.update(block.subarray(0, n));
    }
    return { length, digest: h.digest("hex") };
  });
}
export function json<T>(file: string): T {
  return JSON.parse(read(file).toString());
}
export function write(file: string, value: unknown) {
  const temp = file + "." + randomUUID() + ".tmp";
  fs.writeFileSync(temp, JSON.stringify(value, null, 2) + "\n", {
    flag: "wx",
    mode: 0o600,
  });
  fs.renameSync(temp, file);
}
export function png(bytes: Buffer, name: string) {
  const width = bytes.length >= 24 ? bytes.readUInt32BE(16) : 0;
  const height = bytes.length >= 24 ? bytes.readUInt32BE(20) : 0;
  check(
    width > 0 && height > 0 && width * height <= 24_000_000,
    "PNG の寸法を確認してください: " + name,
  );
  try {
    PNG.sync.read(bytes, { checkCRC: true });
  } catch {
    throw new Error(
      "PNG を読み込めません。保存完了後に再試行してください: " + name,
    );
  }
  return { width, height };
}
export function projectRoot(path: string) {
  return directory(fs.realpathSync(resolve(path)));
}
export const base = (root: string) => join(root, ".feedback");
