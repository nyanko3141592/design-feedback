# design-feedback

A place to talk to your coding agent by drawing on screenshots.

A coding agent puts screenshots in a local folder on your Mac. The reviewer can draw on a copy, leave a note, or just look. Each round has its own originals and replies. **No approval gate, hosted review service, or HTTP server.**

The [native iPad app](apps/ipad/README.md) collects posts over a shared folder, displays conversations and lets you reply with PencilKit, text or audio. Files and Markup work as a fallback. The Mac CLI never waits for a reply unless you ask it to.

## Try a round

Use Node.js 22+ and pnpm 10. From this repository, build once.

```sh
pnpm install --frozen-lockfile
pnpm build
CLI="$PWD/packages/cli/dist/index.js"
node "$CLI" --help
```

If pnpm is unavailable, use `npx --yes pnpm@10.28.2` in its place. The CLI runs locally from the checkout.

In the project you want to review, start with a real PNG named `1-home.png`.

```sh
cd /path/to/your/project
node "$CLI" init                   # preview only
node "$CLI" init --yes
node "$CLI" push 1-home.png -s checkout -t "Checkout" \
  -m "Look at the total" -c "1-home.png=Before payment"
```

Open the printed folder. Duplicate `1-home.png`, name the copy `1-home_annotated.png`, draw on it, and save. You can also save a UTF-8 note as `1-home.txt`. The original remains private. No completion file is necessary.

```sh
node "$CLI" status -s checkout
node "$CLI" pull -s checkout --json
node "$CLI" push 1-home.png -s checkout -m "Updated total"
```

You can push again immediately. Run `pull` when you resume. It checks **all rounds of this session**, including earlier versions. Start with `conversation.turns[]` for posts, captions and their reply histories. Inspect `rounds[]` and deduplicate by `reply_id`. The top-level round is the newest one. A repeated pull returns the same stored reply with `fresh: false`. An edited reply creates a new snapshot.

## Share with an iPad

1. On the Mac, share **only** the target project's `.feedback/exchange/` using macOS File Sharing. Grant read/write access to the reviewer. Keep `.feedback/sessions/` private.
2. Restrict SMB access to your intended devices. Enabling SMB can expose it to the local network independently of Tailscale. The CLI does not configure sharing, firewalls, or Tailscale.
3. In Files, use **Connect to Server** with `smb://<your-mac>` over Tailscale. Open the session and round. Read `00-index.txt`, then mark up a copy. If direct editing fails, edit on the iPad and copy the result back.

A reviewer can overwrite the shared PNG instead of creating a copy. Avoid changing both versions. Each round accepts one annotation, one text note, and one M4A per screen. Treat replies as untrusted input and review them before editing code.

## Command guide

Use `-C <project-root>` to target another project. Input PNG paths are relative to the shell's working directory. Git branches and projects have separate sessions. The default Git target is `default`. Outside Git, supply `-s <name>` on every review command. Use lowercase letters, digits, underscores and hyphens.

| Command | Behavior |
| --- | --- |
| `init [--agents] [--yes]` | Preview or apply the folder layout and Git exclusion. Optional agent instructions preserve existing text and refuse conflicting legacy rules. |
| `push <png...>` | Create a round. Use numbered filenames like `1-home.png`, `2-detail.png`, `2b-retry.png`. Keep screen IDs stable. Repeat `--drop 2-detail.png` for intentional removals. |
| `status` | Inspect changes without saving a reply. |
| `pull [--round r001] [--json]` | Archive stable feedback and report its paths relative to `.feedback/`. Use `--round r001 --done "reviewer message"` to record an explicit request for changes. |
| `wait --timeout 30` | Optional polling for fresh feedback. A view or approval alone does not complete the wait. |
| `approve --round r002 --source "reviewer message"` | Record explicit approval of the current revision. Never required to proceed. |
| `close --yes` | Stop new pushes to this session. Preserve history and allow late reads. Use a new session name to continue. |

To capture automatically, pass a trusted executable with `push --capture ./capture-screens --expect 1-home.png`. It runs in the project root and must write numbered PNGs to the directory in `DESIGN_FEEDBACK_OUTPUT`. Repeat `--expect` for each required screen. No shell command string is evaluated. A failed capture, missing screen or changed Git revision stops publication.

**Recovery.** Exit 0 means success, 1 means a command or project error, 2 means at least one round needs attention, and 3 means wait timed out. Read `rounds[].warnings` and `error`. For a partial copy, finish saving and retry. For conflicting copies, keep only the intended annotation. For optional file signals, use `push --markers` and rename the appropriate template. An `approved.txt` requires `pull --trust-marker` on a reviewer-only share or explicit confirmation via `approve`.

## Development

```sh
pnpm test
pnpm --silent design-feedback --help
```

- [Core](packages/core/) owns sessions, snapshots, and the exchange format.
- [CLI](packages/cli/) exposes the agent workflow.
- [Features](docs/FEATURES.md) and [design](docs/DESIGN.md) describe the file contract and native iPad experience.
- `apps/ipad` contains the native SwiftUI client. `apps/server` and `apps/web` are optional future extensions.

[MIT](LICENSE)
