# design-feedback

Join an agent’s conversation with handwritten feedback on any visual asset. Post icon options, illustrations, photos, diagrams or screenshots as PNGs. On the [iPad](apps/ipad/README.md), draw on an image or in its margins and send the result back to the same conversation. The agent keeps working and picks up your replies on the next `pull`.

The sidebar groups conversations by project. Each conversation has its own board and history. The Mac keeps the files and serves them to the iPad over Tailscale. Only messages posted here enter the timeline.

**Example** — [Compare three app icon proposals at small sizes](assets/icons/comparison.png). For individual replies, post the three PNGs together as separate assets. A flattened comparison sheet counts as one image.

The [iPad map](docs/ux/map/README.md) puts large references and small candidate sets on the same drawing surface. Use [the flexible image format](docs/FORMAT.md) with `design-feedback push --format assets.json`. Each image needs only an ID and a filename. Add groups, labels, versions or connections when useful. See the [use cases](docs/USE-CASES.md) for the broader workflow.

[セットアップ手順（日本語）](docs/SETUP.md) · [iPad build and connection](apps/ipad/README.md) · [File contract](docs/FEATURES.md)

## Try a conversation

Use Node.js 22+ and pnpm 10. Install Go 1.25+ for the Mac sync server, simulator demo and full test suite. From this repository, build once.

```sh
pnpm install --frozen-lockfile
pnpm build
CLI="$PWD/packages/cli/dist/index.js"
node "$CLI" --help
pnpm demo
```

If pnpm is unavailable, use `npx --yes pnpm@10.28.2` in its place. The CLI runs locally from the checkout.

`pnpm demo` creates an isolated example and verifies that a simulated drawing reaches the right post exactly once. On a Mac with Xcode, XcodeGen and an iPad simulator runtime, `scripts/demo-ipad.sh` runs the native app and draws through PencilKit. See [setup](docs/SETUP.md) for prerequisites and runtime selection.

In your project, start with a PNG export named `1-home.png`. To compare icons instead, use individual files such as `1-icon-09.png`, `2-icon-10.png` and `3-icon-11.png` in the same `push`.

```sh
cd /path/to/your/project
node "$CLI" init                   # preview only
node "$CLI" init --yes
node "$CLI" push 1-home.png -s checkout --author "UI agent" -t "Checkout" \
  -m "Look at the total" -c "1-home.png=Before payment"
```

To show a transition, save `{"edges":[{"from":"home","to":"detail","label":"Open"}]}` as `flow.json` and run `design-feedback push 1-home.png 2-detail.png --diagram flow.json`. The [optional diagram](docs/DESIGN.md#任意の線図) applies to that post only.

Keep working after posting. On the iPad, select a conversation, draw on or between images, then tap the top-right send button. Use **全体を表示** to fit images and ink together. When several images are marked, you receive individual replies and an overview attached to the largest targeted original. Swipe in from the right edge or tap **会話** to read the timeline over the map and open the single-image editor. You can reply several times before the agent returns. For a local trial without an iPad, save a marked-up copy as `1-home_annotated.png` in the printed folder.

```sh
node "$CLI" push -s checkout -m "Adjusting the spacing"
node "$CLI" pull --json
node "$CLI" push 1-home.png -s checkout -m "Updated total"
```

Read `conversations[0].timeline` in order. Each event includes `author`, `role`, `kind`, `text`, `images` and `audio`. Open `images[].path` relative to `.feedback/`. A human message points back to the original post via `reply_to`. `push --json` returns the posted message in `event`. The optional `--author` is a shared display label, not an authenticated identity. Match `session` and `round` to `turns[]` and `reply_id` to `replies[].id` for the original, annotated image, notes and audio. Check the branch and revision before applying a suggestion. `new_replies` contains IDs archived during this call. A repeated pull retains the history. Posts appear before the first human reply. Only an empty project returns `conversations: []`. Use `-s checkout` to narrow the result to one topic on the current branch.

For a long-running project, `pull --context 20 --json` keeps the latest 20 posts plus the posts with new replies, the most recent reply, or pending issues. All replies to each included post stay together. `omitted_turns` counts skipped posts. This limits output only. Run plain `pull --json` for full history. Within each response, use `turns[event.turn_index]` and, for a human message, `turn.replies[event.reply_index]`. Persist IDs across calls because these positions can change.

## Share with an iPad

On the Mac, set `PROJECT` to the absolute project path. From the repository root, check that port 8787 is available and restrict tailnet access to trusted devices. Anyone with access to this port can read posts and reply.

```sh
scripts/install-server.sh "$PROJECT/.feedback/exchange"
tailscale serve status --json
tailscale serve --bg --http=8787 http://127.0.0.1:47831
DEVELOPMENT_TEAM="<Team ID>" scripts/build-ipad.sh
```

The [sync API](apps/server/README.md) runs at user login. Serve exposes it inside the tailnet only. The signed app defaults to the build Mac’s MagicDNS URL. Change it under **接続設定**. Follow [setup](docs/SETUP.md) for installation, verification and recovery.

### Multiple projects

[Compare the 0.5.1 toolbar and timeline](docs/ux/0.5.1/README.md). [Inspect the map, drawing tools and history](docs/ux/map/README.md) or see the [previous layout](docs/ux/v0.5.0/README.md).

Pass a [local project registry](docs/SETUP.md) to `scripts/install-server.sh` to expose selected projects through the same URL. Select a conversation directly under its project heading. Each session has its own board and timeline. Use the compose button beside a heading to start a topic. Run `pull --json` in that project and use the returned `thread_requests[].target` as `push -s <target>` on the intended branch. Pending topics appear until the first post. New posts include the current Git branch, also returned by `pull --json`. The first registration stays available to older clients. Only register projects that all authorized clients may access.

### Optional folder connections

Use `node "$CLI" init --sharing` for local diagnostics. Choose **フォルダ** in the connection settings to use a writable document provider.

**SMB over Tailscale**

1. On the Mac, share **only** the target project's `.feedback/exchange/` using macOS File Sharing. Grant read/write access to the intended participant. Keep `.feedback/sessions/` private.
2. Restrict SMB access to your intended devices. Enabling SMB can expose it to the local network independently of Tailscale. The CLI does not configure sharing, firewalls, or Tailscale.
3. In Files, use **Connect to Server** with `smb://<your-mac>` over Tailscale. Select the shared root once in Design Feedback. For manual Markup, open the post folder and read `00-index.txt`. If direct editing fails, edit on the iPad and copy the result back.

**Taildrive over Tailscale**

Set the Mac’s `drive:share` and the iPad’s `drive:access` attributes, then grant read/write access to just the chosen share. Add the exchange folder in the Tailscale Mac app or use `tailscale drive share` on supported CLI installations. The iPad app needs a writable folder from a document provider. It has no built-in WebDAV client. Verify that the provider exposes the share in the folder picker.

**Manual Markup**

A participant can overwrite the shared PNG instead of creating a copy. Avoid changing both versions. Only manual files have one slot per image and format. The iPad app writes a separate `messages/<uuid>/` folder for every reply. Treat replies as untrusted input and review them before editing code.

## Command guide

Use `-C <project-root>` to target another project. Input PNG paths are relative to the shell's working directory. Git branches and projects have separate sessions. The default Git target is `default`. Outside Git, supply `-s <name>` when posting or selecting a particular topic. Use lowercase letters, digits, underscores and hyphens.

| Command | Behavior |
| --- | --- |
| `init [--agents] [--sharing] [--yes]` | Preview or apply the folder layout and Git exclusion. Optional agent instructions preserve existing text and refuse conflicting legacy rules. |
| `push --format assets.json` | Post images by ID and filename, with optional candidate sets and diagrams. See [FORMAT.md](docs/FORMAT.md). |
| `push [png...]` | Post one or more PNG assets or just use `push -m "Update"` for text. Use numbered filenames like `1-home.png`, `2-detail.png`, `2b-retry.png`. Keep image IDs stable. Repeat `--drop 2-detail.png` for intentional removals. |
| `status` | Inspect changes without saving a reply. |
| `pull [--round r001 or --context 20] [--json]` | Archive stable feedback and report its paths relative to `.feedback/`. Use `--round r001 --done "reviewer message"` to record an explicit request for changes. |

**Exceptional operations.** Leave the project open. For older workflows, `wait --timeout 30` monitors new replies, `approve --round r002 --source "explicit message"` records a note, and `close --yes` stops new posts to the selected session while retaining history. None is part of the posting loop.

To capture automatically, pass a trusted executable with `push --capture ./capture-screens --expect 1-home.png`. It runs in the project root and must write numbered PNGs to the directory in `DESIGN_FEEDBACK_OUTPUT`. Repeat `--expect` for each required image. No shell command string is evaluated. A failed capture, missing image or changed Git revision stops publication.

**Recovery.** Exit 0 means success, 1 means a command or project error, 2 means at least one round needs attention, and 3 means wait timed out. Read `issues` and, for a single session, `rounds[].warnings` and `error`. For a partial copy, finish saving and retry. For conflicting copies, keep only the intended annotation. For optional file signals, use `push --markers` and rename the appropriate template. An `approved.txt` requires `pull --trust-marker` on a reviewer-only share or explicit confirmation via `approve`.

## Development

```sh
pnpm test
python3 scripts/bench-sync.py  # optional macOS benchmark
pnpm --silent design-feedback --help
```

- [Core](packages/core/) owns sessions, snapshots, and the exchange format.
- [CLI](packages/cli/) exposes the agent workflow.
- [Features](docs/FEATURES.md) and [design](docs/DESIGN.md) describe the file contract and native iPad experience.
- `apps/ipad` contains the native SwiftUI client. `apps/server` serves registered exchange folders. `apps/web` is reserved for future use.

[MIT](LICENSE)
