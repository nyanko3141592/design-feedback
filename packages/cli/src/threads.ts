import { existsSync, lstatSync, readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";

// A request remains visible until an agent actually publishes its first turn.
export function openings(root: string, posted: Set<string>) {
  const base = join(root, ".feedback");
  const exchange = join(base, "exchange");
  const dir = join(exchange, ".threads");
  if (
    !existsSync(dir) ||
    ![base, exchange, dir].every((p) => lstatSync(p).isDirectory())
  )
    return [];
  const { id } = JSON.parse(readFileSync(join(base, "project.json"), "utf8"));
  const requests: {
    target: string;
    title: string;
    created: string;
    project: string;
  }[] = [];
  for (const file of readdirSync(dir)) {
    if (!/^ipad-[a-f0-9]{32}\.json$/.test(file)) continue;
    const target = file.slice(0, -5);
    if (posted.has(target)) continue;
    const path = join(dir, file);
    const stat = lstatSync(path);
    if (!stat.isFile() || stat.size > 4096) continue;
    try {
      const o = JSON.parse(readFileSync(path, "utf8"));
      if (
        o.project === id &&
        o.target === target &&
        typeof o.title === "string" &&
        o.title.trim() &&
        Buffer.byteLength(o.title) <= 512 &&
        !/\p{Cc}/u.test(o.title) &&
        typeof o.created === "string" &&
        Number.isFinite(Date.parse(o.created))
      )
        requests.push({
          project: id,
          target,
          title: o.title,
          created: o.created,
        });
    } catch (err) {
      if (!(err instanceof SyntaxError)) throw err;
    }
  }
  return requests.sort((a, b) => a.created.localeCompare(b.created));
}
