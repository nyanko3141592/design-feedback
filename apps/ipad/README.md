# Design Feedback for iPad

Join the project timeline by drawing on a screenshot. Text posts, screenshots and your image replies appear in order within each thread. The default connection uses the [Mac sync API](../server/README.md) over Tailscale Serve.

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
4. Pick a conversation under its project in the sidebar. **新着** marks replies unseen on this device. Use the compose button next to a project to start a new topic. The first agent post on that topic opens the board. **ボード** and **会話** display the project and branch recorded at posting time. Pan to earlier cards and pinch to zoom. Draw on or around the screenshots. Each column extends to the dotted divider. Check the number on the send button, then send all marked cards. A line across a divider contributes to both replies. The original and its notes are scaled together to fit the original PNG dimensions.
5. In **会話**, tap a screenshot to open the single-image editor. Draw with Apple Pencil, or enable finger drawing. Use the original toggle to compare. Add text or record a voice note if needed. Tap **画像を送る** to add your drawing to the conversation, or **会話に送る** for a note without ink. The sidebar follows the latest speaker, including your image messages. Tap the original for a fresh drawing or open a previous image reply to draw on top of it.
6. On the Mac, run `design-feedback pull --json` in the same conversation. Inspect `conversations[0].timeline` and `conversations[0].turns` for the image and its replies.

Tap the quoted message above an image reply to jump to the original post. Use **返信に戻る** to return to that reply or **最新へ** to jump to the end of the project timeline.

The app refreshes on launch, foreground entry, manual refresh and every 30 seconds while active. It does not continuously poll in the background. The API confirms the reply after publishing its attachments and `message.json` together under `messages/<uuid>/`. In folder mode, provider synchronization can follow local read-back. If a write fails, keep the editor open and retry. Unsaved drawings do not survive app termination.

The simulator demo exercises HTTP by default. Use `DF_DEMO_MODE=folder scripts/demo-ipad.sh` for the folder path. Simulator drawing uses a finger gesture. Confirm Apple Pencil input on the device.
