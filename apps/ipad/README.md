# Design Feedback for iPad

Join the project timeline by drawing on a visual asset. Text posts, images and your image replies appear in order within each thread. The default connection uses the [Mac sync API](../server/README.md) over Tailscale Serve.

## Build

Use Xcode with an iOS 17 or later destination, and XcodeGen. From this directory run:

```sh
xcodegen generate
open DesignFeedback.xcodeproj
```

Select the DesignFeedback scheme. For a physical device, select your own signing team and an available bundle identifier. The generated project stays local. Run Product → Test for exchange and drawing tests.

For a signed Release build with an existing profile, run `DEVELOPMENT_TEAM="<Team ID>" scripts/build-ipad.sh` at the repository root. After building the CLI, run `scripts/demo-ipad.sh` to create a disposable simulator and run the unit and seeded UI tests. The ConversationDemo scheme needs the fixture installed by that script. See [setup](../../docs/SETUP.md) for deployment, Taildrive, and diagnostics.

## Connect

1. Set up the Mac LaunchAgent and Serve as described in [setup](../../docs/SETUP.md). Connect both devices to your tailnet.
2. The signed build uses the build Mac’s MagicDNS name by default. Set `DF_SERVER_HOST` to the server FQDN when building elsewhere. Under **接続設定**, select **Tailscale Serve** and use `http://<mac>.<tailnet>.ts.net:8787`. Tap **接続**. Redirects are disabled.
3. Optionally select **フォルダ** to register writable SMB or Taildrive provider folders. Folder mode stores bookmarks locally and records views in `seen.txt`.
4. Select a conversation to collapse the sidebar and open its [map](../../docs/ux/map/README.md). **新着** marks unseen replies. The compose button beside a project starts a topic. Its first agent post opens the map. Pan in any direction, pinch to zoom and use **全体を表示** to fit all images and ink. The map opens at the start, then remembers the center and zoom per conversation. Use **その他 → 変更へ** to jump to a revision. Tap the round number for read-only history by post or image version. Text-only posts advance the round, while image versions track changes to the original bytes. Use **その他 → グリッドを表示** to toggle the alignment grid. It starts on and remembers your choice on this iPad. Grid lines never appear in individual replies or map snapshots. **その他** also holds finger input and the shortcut to the latest post.
   Draw across images and margins, then send at the top right. Each marked image receives a reply scaled to its original dimensions. Every map send includes one overview. Ink in shared space can travel on its own. Write on a candidate heading to include a group note next to individual annotations, or tap the heading before drawing for a group-only reply. Swipe left from the right edge or tap **会話** to open the current timeline over the map. Drag the panel header right or tap × to dismiss it. The left sidebar selects conversations. Optional transition arrows come from the agent’s post and stay separate from your ink.
5. In **会話**, tap an image to open the single-image editor. Draw with Apple Pencil, or enable finger drawing. Use the original toggle to compare. Add text or record a voice note if needed. Tap **画像を送る** to add your drawing to the conversation, or **会話に送る** for a note without ink. The sidebar follows the latest speaker, including your image messages. Tap the original for a fresh drawing or open a previous image reply to draw on top of it.
6. On the Mac, run `design-feedback pull --json` in the same conversation. Inspect `conversations[0].timeline` and `conversations[0].turns` for the image and its replies.

Tap the quoted message above an image reply to jump to the original post. Use **返信に戻る** to return to that reply or **最新へ** to jump to the end of the project timeline.

The app refreshes on launch, foreground entry, manual refresh and every 30 seconds while active. It does not continuously poll in the background. The API confirms the reply after publishing its attachments and `message.json` together under `messages/<uuid>/`. In folder mode, provider synchronization can follow local read-back. If a write fails, keep the editor open and retry. Once a map send starts, the iPad journals the drawing, recipients and message IDs. Reopen the conversation and tap **不足分を再送** after reconnecting. Drafts that have never been sent are held in memory only.

The simulator demo exercises HTTP by default. Use `DF_DEMO_MODE=folder scripts/demo-ipad.sh` for the folder path. Simulator drawing uses a finger gesture. Confirm Apple Pencil input on the device.

## Design pass for every release

Capture the same demo conversation before and after polishing the iPad UI. Check light and dark appearances, enlarged Dynamic Type, and the split and full board layouts. Check spacing, alignment, type hierarchy and tap targets. Keep the map dominant, the tools at the top, Send at the top right, Fit always available, and the gaps between images compact. Remove visual clutter. Fix small issues during the pass and repeat the affected checks.

Save paired screenshots under [docs/ux](../../docs/ux/) and record the changes, results and image paths in the project progress log under **自動ブラッシュアップ**. Changes to the core concept, navigation structure or feature set require an explicit product decision.
