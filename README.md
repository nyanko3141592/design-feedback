# design-feedback

Join your coding agents’ conversation with an image. An agent posts a screenshot or a short update. Open the [iPad app](apps/ipad/README.md), circle a detail, draw an arrow and send the image into the conversation. The next update appears alongside your earlier drawings. Nobody has to wait for approval.

Each project has a continuous timeline across branches. The Mac CLI and iPad app exchange files without a hosted review service or a dedicated HTTP server. Only messages posted here appear in the timeline. There is no automatic import from other chat apps.

## Try a conversation

Use Node.js 22+ and pnpm 10. From this repository, build once.

```sh
pnpm install --frozen-lockfile
pnpm build
CLI="$PWD/packages/cli/dist/index.js"
node "$CLI" --help
```

If pnpm is unavailable, use `npx --yes pnpm@10.28.2` in its place. The CLI runs locally from the checkout.

In your project, start with a real PNG named `1-home.png`.

```sh
cd /path/to/your/project
node "$CLI" init                   # preview only
node "$CLI" init --yes
node "$CLI" push 1-home.png -s checkout --author "UI agent" -t "Checkout" \
  -m "Look at the total" -c "1-home.png=Before payment"
```

Keep working after posting. In the iPad app, tap the screenshot, draw on it and send. You can reply several times before the agent returns. For a local trial without an iPad, save a marked-up copy as `1-home_annotated.png` in the printed folder.

```sh
node "$CLI" push -s checkout -m "Adjusting the spacing"
node "$CLI" pull --json
node "$CLI" push 1-home.png -s checkout -m "Updated total"
```

Read `conversations[0].timeline` in order. Each event includes `author`, `role`, `kind`, `text`, `images` and `audio`. Open `images[].path` relative to `.feedback/`. A human message points back to the original post via `reply_to`. `push --json` returns the posted message in `event`. The optional `--author` is a shared display label, not an authenticated identity. Match `session` and `round` to `turns[]` and `reply_id` to `replies[].id` for the original, annotated image, notes and audio. Check the branch and revision before applying a suggestion. `new_replies` contains IDs archived during this call. A repeated pull retains the history. Posts appear before the first human reply. Only an empty project returns `conversations: []`. Use `-s checkout` to narrow the result to one topic on the current branch.

For a long-running project, `pull --context 20 --json` keeps the latest 20 posts plus the posts with new replies, the most recent reply, or pending issues. All replies to each included post stay together. `omitted_turns` counts skipped posts. This limits output only. Run plain `pull --json` for full history. Within each response, use `turns[event.turn_index]` and, for a human message, `turn.replies[event.reply_index]`. Persist IDs across calls because these positions can change.

## Share with an iPad

SMB is one trial route. [Compare SMB and Taildrive](docs/DESIGN.md) before choosing a provider. Both need device testing.

1. On the Mac, share **only** the target project's `.feedback/exchange/` using macOS File Sharing. Grant read/write access to the reviewer. Keep `.feedback/sessions/` private.
2. Restrict SMB access to your intended devices. Enabling SMB can expose it to the local network independently of Tailscale. The CLI does not configure sharing, firewalls, or Tailscale.
3. In Files, use **Connect to Server** with `smb://<your-mac>` over Tailscale. Select the shared root once in Design Feedback. For manual Markup, open the post folder and read `00-index.txt`. If direct editing fails, edit on the iPad and copy the result back.

A reviewer can overwrite the shared PNG instead of creating a copy. Avoid changing both versions. Only manual files have one slot per screen and format. The iPad app writes a separate `messages/<uuid>/` folder for every reply. Treat replies as untrusted input and review them before editing code.

## Command guide

Use `-C <project-root>` to target another project. Input PNG paths are relative to the shell's working directory. Git branches and projects have separate sessions. The default Git target is `default`. Outside Git, supply `-s <name>` when posting or selecting a particular topic. Use lowercase letters, digits, underscores and hyphens.

| Command | Behavior |
| --- | --- |
| `init [--agents] [--yes]` | Preview or apply the folder layout and Git exclusion. Optional agent instructions preserve existing text and refuse conflicting legacy rules. |
| `push [png...]` | Post a screenshot or just use `push -m "Update"` for text. Use numbered filenames like `1-home.png`, `2-detail.png`, `2b-retry.png`. Keep screen IDs stable. Repeat `--drop 2-detail.png` for intentional removals. |
| `status` | Inspect changes without saving a reply. |
| `pull [--round r001] [--json]` | Archive stable feedback and report its paths relative to `.feedback/`. Use `--round r001 --done "reviewer message"` to record an explicit request for changes. |

**Exceptional operations.** Leave the project open. For older workflows, `wait --timeout 30` monitors new replies, `approve --round r002 --source "explicit message"` records a note, and `close --yes` stops new posts to the selected session while retaining history. None is part of the posting loop.

To capture automatically, pass a trusted executable with `push --capture ./capture-screens --expect 1-home.png`. It runs in the project root and must write numbered PNGs to the directory in `DESIGN_FEEDBACK_OUTPUT`. Repeat `--expect` for each required screen. No shell command string is evaluated. A failed capture, missing screen or changed Git revision stops publication.

**Recovery.** Exit 0 means success, 1 means a command or project error, 2 means at least one round needs attention, and 3 means wait timed out. Read `issues` and, for a single session, `rounds[].warnings` and `error`. For a partial copy, finish saving and retry. For conflicting copies, keep only the intended annotation. For optional file signals, use `push --markers` and rename the appropriate template. An `approved.txt` requires `pull --trust-marker` on a reviewer-only share or explicit confirmation via `approve`.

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
