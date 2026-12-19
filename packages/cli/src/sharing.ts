import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { join } from "node:path";
import { isIPv4 } from "node:net";

// Only query local state. Never print other shares, peer names or tailnet policy.
function probe(bin: string, args: string[]) {
  const p = spawnSync(bin, args, {
    encoding: "utf8",
    timeout: 4000,
    maxBuffer: 4 * 1024 * 1024,
  });
  return { ok: p.status === 0, stdout: p.stdout ?? "", stderr: p.stderr ?? "" };
}
function parse<T>(text: string): T | undefined {
  try {
    return JSON.parse(text);
  } catch {
    return undefined;
  }
}
interface Share {
  path: string;
  smb_shared: number;
  smb_guest_access: number;
  smb_read_only: number;
  smb_name: string;
}
export function sharing(root: string) {
  const path = join(root, ".feedback", "exchange");
  const name =
    "feedback-" + createHash("sha256").update(path).digest("hex").slice(0, 8);
  const status = probe("tailscale", ["status", "--json"]);
  const ts = status.ok
    ? parse<{ BackendState: string; Self?: { TailscaleIPs?: string[] } }>(
        status.stdout,
      )
    : undefined;
  const running = ts?.BackendState === "Running";
  const address = running ? ts?.Self?.TailscaleIPs?.find(isIPv4) : undefined;
  const list =
    process.platform === "darwin"
      ? probe("/usr/sbin/sharing", ["-l", "-f", "json"])
      : undefined;
  const smb = list?.ok ? parse<Record<string, Share>>(list.stdout) : undefined;
  const shares = smb ? Object.values(smb).filter((s) => s.smb_shared) : [];
  const match = shares.find((s) => s.path === path);
  const guest = shares.some((s) => s.smb_guest_access);
  const drive = probe("tailscale", ["drive", "list"]);
  const gui = /macOS GUI app/i.test(drive.stderr + drive.stdout);
  const mode = gui ? "gui" : drive.ok ? "cli" : "unknown";
  const suggested = match?.smb_name ?? name;
  const steps = [
    "共有するのは次のフォルダだけです。親フォルダと sessions は非公開です。",
    path,
    running
      ? "Tailscale は接続中です。"
      : "Tailscale の起動・ログインと CLI の場所を確認してください。",
    ...(guest
      ? [
          "注意：ゲスト許可のある共有が登録されています。有効化前に共有範囲を確認してください。",
        ]
      : []),
    match
      ? "SMB 登録あり（接続は未検証）: " + suggested
      : "SMB：システム設定 → 一般 → 共有 → ファイル共有で上記フォルダを追加。推奨名 " +
        suggested,
    ...(match?.smb_read_only ? ["SMB は読み取り専用です。"] : []),
    "SMB：本人のみ読み書き、ゲスト不可。iPad の「ファイル」から smb://" +
      (address ?? "<MacのTailscale名>") +
      " に接続。",
    "Taildrive：管理者が Mac に drive:share、iPad に drive:access、選んだ共有だけに rw を許可。",
    gui
      ? "Tailscale → Settings → File Sharing → Choose Shared Folders で追加し、共有名を " +
        name +
        " に変更。"
      : drive.ok
        ? "Taildrive の登録例（同名共有がないことを確認）: tailscale drive share " +
          name +
          " '" +
          path.replaceAll("'", "'\\''") +
          "'"
        : "Taildrive の利用可否を確認できません。GUI または対応 CLI を確認してください。",
    "共有や権限の自動変更は行いません。詳細は docs/SETUP.md を参照してください。",
  ];
  return {
    path,
    name,
    tailscale: running ? "running" : ts ? "stopped" : "unknown",
    smb: {
      registered: smb ? !!match : null,
      guest_enabled: smb ? guest : null,
      read_only: match ? !!match.smb_read_only : null,
    },
    taildrive: mode,
    steps,
  };
}
