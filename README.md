<p align="center"><img src="assets/icons/pattern-12a/preview.png" width="80" alt="Design Feedback app icon, 12A"></p>

<h1 align="center">Design Feedback</h1>

<p align="center"><strong>Join an agent’s conversation by drawing on the images it posts.</strong><br>
Write with Apple Pencil on iPad. Your agent keeps working and gets the reply on its next <code>pull</code>.</p>

<p align="center"><a href="docs/ux/0.5.1/after-18-panel.png"><img src="docs/ux/0.5.1/after-18-panel.png" width="41%" alt="An iPad board with a travel design, icon options, a drawn arrow and the conversation panel"></a>　<a href="docs/ux/0.5.1/after-06-reply.png"><img src="docs/ux/0.5.1/after-06-reply.png" width="41%" alt="A handwritten check mark returned to the original conversation on iPad"></a><br>
<sub>iPad app 0.5.1 · Comparing designs on the map (left) and reading a reply (right)</sub></p>

<p align="center"><a href="#quick-start">Quick start</a> · <a href="docs/FORMAT.md">Image format</a> · <a href="docs/SETUP.md">Mac + iPad setup</a> · <a href="#faq">FAQ</a> · <a href="#日本語の要約">日本語の要約</a></p>

## 日本語の要約

**会話に入り込んで画像でフィードバックする。** Design Feedback は、エージェントとの手書きコミュニケーションの場所です。レビューや承認を管理するツールではありません。

たとえば、エージェントが並べたアイコン案の一つを丸で囲み、別の案から借りたい部分を矢印で示せます。返信は元の投稿と一緒に残ります。エージェントは作業を続け、次の `pull` で手書きの意図を読み取ります。

[セットアップ](docs/SETUP.md) · [自由フォーマット](docs/FORMAT.md) · [使い方の例](docs/USE-CASES.md) · [ポータルサイト](site/index.html)（ローカルで開く） · [サイトマップ](docs/SITEMAP.md)

## Works with

**Claude Code · Codex · Gemini CLI · any agent with shell access to the project**

The interface is two CLI commands, `push` and `pull`. The agent needs image input to interpret handwriting. These are examples of the shell workflow, with no agent-specific plugins required.

## Keep the conversation moving

| ① Agent · `push` → | ② iPad · Draw and send → | ③ Agent · `pull --json` |
| --- | --- | --- |
| Post PNGs and a question in a conversation. | Draw over the images or between them with Apple Pencil. Tap **送信** at the top right. | Read the new reply alongside the original, then post the next iteration in the same conversation. |

There is no review queue or approval gate. Only messages posted here enter the timeline.

- **One map per conversation.** Pan and zoom across photos, drawings, app screens and icon options. Fit the entire drawing with **全体を表示**. Open **会話** to read the timeline alongside the map.
- **Replies in context.** Each map send includes one overview and a crop per marked image. A note in shared space can stand alone. Write on a group heading to address the whole set. The Mac keeps the originals and replies in the project’s `.feedback/` folder. Projects and branches stay separate.
- **Flexible input.** With [the image format](docs/FORMAT.md), each PNG needs just an ID and filename. Add labels, groups, versions or connections when useful. Post separate images for individual replies. A flattened [comparison sheet](assets/icons/comparison.png) counts as one image.

## FAQ

**What is Design Feedback?** A local-first space for handwritten conversations with coding agents. The native [iPad app](apps/ipad/README.md) puts the project’s images on a shared map where you can draw with Apple Pencil.

**Is it open source?** Yes. The iPad client, Mac sync server and CLI are included under the [MIT license](LICENSE). Build the app with Xcode.

**How does my feedback get back?** Sending saves a reply linked to the original post. On the next `pull --json`, the agent reads the timeline and opens the returned image paths relative to `.feedback/`.

**Why use it instead of chat attachments or a review queue?** Draw a single arrow across two proposals and keep the overview with the individual replies. You can return later, and work continues without waiting for approval.

**Where do my images go?** The iPad connects to your Mac’s sync API over Tailscale. No third-party application relay stores or forwards your feedback. Tailscale can relay encrypted traffic when a direct network path is unavailable. Your agent’s own settings determine what it sends to a model provider.

## Returning to a conversation

The iPad restores your last view. Use **その他 → 変更へ** to find a changed image, or tap the round number to browse [read-only history](docs/ux/0.6.0/README.md). Each agent post starts a round, including text. A new version appears only when the original bytes change.

If a map send is interrupted, reopen that conversation and tap **不足分を再送**. On the Mac, run a full `pull --json`. Group entries by `map.id` and check `map.kind` for the overview and crops. Incomplete sets remain pending. See [the exchange format](docs/FORMAT.md).

## Quick start

### 1. Try a local round trip without an iPad

From the repository root, use Node.js 22+ and pnpm 10. If pnpm is unavailable, replace `pnpm` with `npx --yes pnpm@10.28.2`.

```sh
pnpm install --frozen-lockfile
pnpm demo
```

Look for **PASS**. The demo builds the CLI, posts sample images in a temporary project and verifies that a simulated drawing reaches the right post exactly once. No server or Tailscale configuration is needed.

### 2. Start a real conversation

In the same shell, set `PROJECT` to an existing project containing `1-home.png`. Preview the local changes before applying them.

```sh
CLI="$PWD/packages/cli/dist/index.js"
PROJECT="/path/to/your/project"
node "$CLI" -C "$PROJECT" init
node "$CLI" -C "$PROJECT" init --yes
node "$CLI" -C "$PROJECT" push "$PROJECT/1-home.png" -s checkout -m "Where should the total go?"
```

Prefer your own filenames? Place `assets.json` next to the PNGs as shown in [FORMAT.md](docs/FORMAT.md), then run `node "$CLI" -C "$PROJECT" push -s icons --format "$PROJECT/assets.json"`.

### 3. Draw a reply and pick it up

[Connect the iPad](docs/SETUP.md) to the Mac serving this project, select **checkout**, draw and send. To try this locally instead, save a marked-up copy as `1-home_annotated.png` in the post folder printed by the CLI.

```sh
node "$CLI" -C "$PROJECT" pull -s checkout --json
```

Open the reply image under `$PROJECT/.feedback/` using the returned path. Post the next change with the same `-s checkout`. Run the examples below from your project directory unless a repository path is specified.

<details>
<summary>Reading the JSON timeline and limiting context</summary>

Read `conversations[0].timeline` in order. Each event includes `author`, `role`, `kind`, `text`, `images` and `audio`. Open `images[].path` relative to `.feedback/`. A human message points back to the original post via `reply_to`. `push --json` returns the posted message in `event`. The optional `--author` is a shared display label, not an authenticated identity. Match `session` and `round` to `turns[]` and `reply_id` to `replies[].id` for the original, annotated image, notes and audio. Check the branch and revision before applying a suggestion. `new_replies` contains IDs archived during this call. A repeated pull retains the history. Posts appear before the first human reply. Only an empty project returns `conversations: []`. Use `-s checkout` to narrow the result to one topic on the current branch.

For a long-running project, `pull --context 20 --json` keeps the latest 20 posts plus the posts with new replies, the most recent reply, or pending issues. All replies to each included post stay together. `omitted_turns` counts skipped posts. This limits output only. Run plain `pull --json` for full history. Within each response, use `turns[event.turn_index]` and, for a human message, `turn.replies[event.reply_index]`. Persist IDs across calls because these positions can change.

</details>

## Share with an iPad

For the standard connection, use macOS, Go 1.25+, Python 3, Tailscale, Xcode and XcodeGen. See [the complete setup guide](docs/SETUP.md) for signing and device installation. For a simulator round trip, run `scripts/demo-ipad.sh` with an iPad simulator runtime.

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

Run from the repository root with Go 1.25+ for the sync server and full test suite.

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
