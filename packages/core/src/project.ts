import * as fs from "node:fs";
import { execFileSync } from "node:child_process";
import { randomUUID, createHash } from "node:crypto";
import { join, relative } from "node:path";
import {
  check,
  base,
  directory,
  read,
  json,
  write,
  stat,
  safeId,
  hash,
} from "./files.js";

export function git(root: string, ...args: string[]) {
  return execFileSync("git", ["-C", root, ...args], {
    stdio: ["ignore", "pipe", "pipe"],
    maxBuffer: 128 * 1024 * 1024,
  });
}
function gitRoot(root: string) {
  try {
    return fs.realpathSync(
      git(root, "rev-parse", "--show-toplevel").toString().trimEnd(),
    );
  } catch {
    return undefined;
  }
}
function branch(root: string) {
  if (!gitRoot(root)) return "no-git";
  try {
    return git(root, "symbolic-ref", "--short", "HEAD").toString().trimEnd();
  } catch {
    return "detached:" + git(root, "rev-parse", "HEAD").toString().trim();
  }
}
export function revision(root: string) {
  const sum = createHash("sha256").update(branch(root));
  if (!gitRoot(root)) return "local";
  const paths = [".", ":!.feedback"];
  let ref = "HEAD";
  try {
    sum.update(git(root, "rev-parse", "--verify", "HEAD"));
  } catch {
    ref = "";
  }
  sum.update(
    git(
      root,
      "diff",
      "--no-ext-diff",
      "--binary",
      ...(ref ? [ref] : []),
      "--",
      ...paths,
    ),
  );
  if (!ref)
    sum.update(git(root, "diff", "--cached", "--binary", "--", ...paths));
  const files = git(
    root,
    "ls-files",
    "--others",
    "--exclude-standard",
    "-z",
    "--",
    ...paths,
  )
    .toString()
    .split("\0")
    .filter(Boolean)
    .sort();
  for (const file of files) {
    const path = join(root, file);
    if (stat(path)?.isFile())
      sum.update(file).update(hash(fs.readFileSync(path)));
  }
  return sum.digest("hex");
}
interface Project {
  id: string;
  name: string;
  version: 1;
}
function project(root: string) {
  const home = directory(base(root));
  const data = json<Project>(join(home, "project.json"));
  check(
    data.version === 1 && data.id && data.name,
    "未知の .feedback 形式です。既存データを確認してください。",
  );
  directory(join(home, "sessions"));
  directory(join(home, "exchange"));
  return data;
}
export function init(
  root: string,
  options: { name?: string; agents?: boolean; yes?: boolean },
) {
  const repo = gitRoot(root);
  check(
    !repo || repo === root,
    "Git リポジトリのルートを指定してください: " + repo,
  );
  const home = base(root);
  const existing = stat(home) ? project(root) : undefined;
  const name = options.name?.trim() || existing?.name || root.split("/").pop();
  check(
    name && !/[\r\n]/.test(name),
    "--name でプロジェクト名を指定してください。",
  );
  check(
    !existing || name === existing.name,
    "既存のプロジェクト名と一致しません。",
  );
  const changes: string[] = [];
  if (!existing) changes.push(".feedback/");
  const content = (file: string) => (stat(file) ? read(file).toString() : "");
  const ignore = join(root, ".gitignore"),
    agents = join(root, "AGENTS.md");
  if (repo) {
    check(
      !git(root, "ls-files", "--", ".feedback").length,
      ".feedback が Git で追跡中です。先に追跡状況を確認してください。",
    );
    try {
      git(root, "check-ignore", "-q", ".feedback/exchange/test.png");
      git(root, "check-ignore", "-q", ".feedback/project.json");
    } catch {
      content(ignore);
      changes.push(".gitignore");
    }
  }
  const marker = "<!-- design-feedback:files -->";
  if (options.agents) {
    const before = content(agents);
    check(
      !/\bdfb\s+(push|wait|approve|pull)\b|<!-- dfb:begin/.test(before),
      "AGENTS.md に旧 dfb 指示があります。移行方針を確認してください。",
    );
    if (!before.includes(marker)) changes.push("AGENTS.md");
  }
  if (options.yes) {
    if (changes.includes(".gitignore"))
      fs.appendFileSync(ignore, "\n/.feedback/\n");
    if (!existing) {
      directory(home, true);
      directory(join(home, "sessions"), true);
      directory(join(home, "exchange"), true);
      write(join(home, "project.json"), { version: 1, id: randomUUID(), name });
    }
    if (changes.includes("AGENTS.md"))
      fs.appendFileSync(
        agents,
        "\n" +
          marker +
          "\nPost screenshots with design-feedback push and keep working. On resume, run design-feedback pull --json and read conversations, including replies to earlier posts. Check the original revision before editing.\n<!-- /design-feedback:files -->\n",
      );
  }
  return { root, changes, applied: !!options.yes };
}
interface Session {
  projectId: string;
  branch: string;
  target: string;
  id: string;
}
export function session(
  root: string,
  target: string | undefined,
  create = false,
  savedBranch?: string,
) {
  check(
    stat(base(root)),
    "初期化が必要です。design-feedback init で変更予定を確認してください。",
  );
  const p = project(root),
    b = savedBranch ?? branch(root);
  check(
    target || b !== "no-git",
    "Git 外では --session <対象名> を指定してください。",
  );
  const label = safeId(target ?? "default");
  const id = label + "-" + hash(JSON.stringify([p.id, b, label])).slice(0, 12);
  const folder = join(base(root), "sessions", id);
  const info: Session = { projectId: p.id, branch: b, target: label, id };
  if (!stat(folder)) {
    check(
      create,
      "このブランチと対象にセッションがありません。--session を確認するか push してください。",
    );
    directory(folder, true);
    write(join(folder, "session.json"), info);
  }
  directory(folder);
  const saved = json<Session>(join(folder, "session.json"));
  check(
    saved.projectId === p.id &&
      saved.branch === b &&
      saved.id === id &&
      saved.target === label,
    "セッションの対象が一致しません。",
  );
  const rounds = directory(join(folder, "rounds"), create);
  const shared = join(base(root), "exchange", id);
  const ids = fs
    .readdirSync(rounds)
    .filter((n) => /^r\d{3,}$/.test(n))
    .sort((a, b) => Number(a.slice(1)) - Number(b.slice(1)));
  return {
    root,
    project: p.name,
    projectId: p.id,
    branch: b,
    target: label,
    id,
    folder,
    shared,
    rounds,
    ids,
    closed: !!stat(join(folder, "closed.json")),
  };
}
export type Context = ReturnType<typeof session>;
export function roundPath(s: Context, id: string) {
  return relative(base(s.root), join(s.rounds, id));
}

export function sessions(root: string) {
  const p = project(root),
    dir = join(base(root), "sessions");
  const found: Context[] = [];
  for (const d of fs.readdirSync(dir, { withFileTypes: true })) {
    if (!d.isDirectory() || d.name.startsWith(".")) continue;
    const saved = json<Session>(join(dir, d.name, "session.json"));
    if (saved.projectId !== p.id) continue;
    const s = session(root, saved.target, false, saved.branch);
    check(
      s.id === d.name,
      "会話の対象が変わりました。再度 pull してください。",
    );
    if (s.ids.length) found.push(s);
  }
  return found;
}
