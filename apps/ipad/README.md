# Design Feedback for iPad

Join the project timeline by drawing on a screenshot. Text posts, screenshots and your image replies appear in order across branches. No web server or review account is required. The app reads the Mac CLI's exchange folders using the iPadOS document picker.

## Build

Use Xcode with an iOS 17 or later destination, and XcodeGen. From this directory run:

```sh
xcodegen generate
open DesignFeedback.xcodeproj
```

Select the DesignFeedback scheme. For a physical device, select your own signing team and an available bundle identifier. The generated project stays local. Run Product → Test for exchange and drawing tests.

For a signed Release build with an existing profile, run `DEVELOPMENT_TEAM="<Team ID>" scripts/build-ipad.sh` at the repository root. After building the CLI, run `scripts/demo-ipad.sh` to create a disposable simulator and run the unit and seeded UI tests. The ConversationDemo scheme needs the fixture installed by that script. See [setup](../../docs/SETUP.md) for deployment, Taildrive, and diagnostics.

## Connect for an SMB trial

See the [SMB and Taildrive test plan](../../docs/DESIGN.md). Neither route has been verified on a physical device.

1. On the Mac, follow the [CLI walkthrough](../../README.md). Share only the target project's `.feedback/exchange/` over SMB. Use an account with read/write access and restrict the share to your intended devices.
2. On iPad, connect to Tailscale. In Files, connect to the Mac using `smb://<tailnet-name>`. Sign in and verify that the shared folder allows reading and writing.
3. In Design Feedback, tap the folder button and select the shared root containing the session folders. Repeat for other projects. The app stores folder bookmarks locally. If the provider revokes access, reconnect in Files and reselect the folder.
4. Tap a screenshot to mark that post as seen. Draw with Apple Pencil, or enable finger drawing. Use the original toggle to compare. Add text or record a voice note if needed. Tap **画像を送る** to add your drawing to the conversation, or **会話に送る** for a note without ink. The sidebar follows the latest speaker, including your image messages. Tap the original for a fresh drawing or open a previous image reply to draw on top of it.
5. On the Mac, run `design-feedback pull --json` in the same conversation. Inspect `conversations[0].timeline` and `conversations[0].turns` for the image and its replies.

Tap the quoted message above an image reply to jump to the original post. Use **返信に戻る** to return to that reply or **最新へ** to jump to the end of the project timeline.

The app refreshes on launch, foreground entry, manual refresh and every 30 seconds while active. It does not continuously poll in the background. A successful save means the file provider accepted a read-back. Network synchronization can follow later. If a write fails, keep the editor open and retry. Unsaved drawings do not survive app termination. Every send creates a new `messages/<uuid>/` directory under the original post. The app writes the attachment hashes in `message.json` last. Multiple drawings survive between pulls.

## Testing boundaries

Simulator tests cover a local exchange folder, drawing at display scale and exporting at original size, conflict handling and incomplete posts. Bookmark persistence, SMB read/write and rename behavior, actual Pencil latency, pressure, palm rejection and microphone recording need a device check. No provisioning profile, server credentials or personal screenshots ship with this project.
