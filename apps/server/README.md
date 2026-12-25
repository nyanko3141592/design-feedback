# Mac sync API

With Go 1.25+ on macOS, run `pnpm build:server` followed by `apps/server/dist/sync-server "$PROJECT/.feedback/exchange"` from the repository root. The executable uses only the Go standard library. For persistent operation use the [LaunchAgent and Tailscale Serve instructions](../../docs/SETUP.md). The API binds to `127.0.0.1:47831`. Local processes and permitted tailnet clients have the same access. There is no application login. Never enable Funnel.

Pass a local `projects.json` instead of an exchange path to register multiple projects. See [the configuration example](../../docs/SETUP.md). `GET /v1/projects` returns `{"projects":[{"id":"…","name":"…"}]}` without filesystem paths. Prepend `/projects/<id>` to every route below to select a root. Unprefixed routes always use the first registration. Unknown IDs never fall back to another project. All registered roots share the same tailnet permissions. There is no separate database. The CLI remains the only publisher of posts. Let `P` be `/v1/posts/<session>/<round>`.

| Request | Response |
| --- | --- |
| GET /v1/threads | Topic requests including their original titles |
| POST /v1/threads | Create a topic request. Replay returns 200, conflicting titles return 409 |
| GET /v1/timeline | `{turns: [{post, messages, skipped}], skipped, mapOverview: true}` in post order |
| GET P | One entry with schema 1 post and message metadata |
| GET P/images/<name> | Declared original PNG |
| GET P/messages/<uuid>/<file> | Declared attachment with a matching SHA-256 digest |
| POST P/messages | Stored message metadata |

For a topic, send `{project,target,title,created}` as JSON (up to 4096 bytes). Use the registered project UUID, `ipad-` followed by 32 lowercase hex digits, a single-line title up to 512 UTF-8 bytes and an RFC 3339 timestamp. Requests live under `.threads/`. The CLI lists unstarted topics on a project-wide pull.

For a reply, POST JSON with `Content-Type: application/json`. Supply `message` with the existing schema 1 fields `schema, id, screen, token, created, files`. Use a UUID, the target screen ID and post token, an ISO timestamp and a map of filenames to SHA-256 hex digests. Supply `attachments` with the same keys and base64 values. The request limit is 130 MiB. Attach a changed original-size `ink.png`, UTF-8 `note.txt` or `voice.m4a`, alone or together. Notes are limited to 1 MiB and other files to 48 MiB each.

A [map send](../../docs/FORMAT.md) can add a map receipt with the send ID, zero-based part, total and kind. Only the final overview can carry a canvas-sized PNG. Crops retain the original dimensions. Both use the same PNG validation and 24 megapixel limit. Clients group the parts and wait for the complete set before showing the reply.

The server stages a complete reply before renaming it to `messages/<uuid>/`. A new reply returns 201. Replaying the same ID and content returns 200. A conflicting reply returns 409. Retry interrupted sends with the same UUID. No update, delete, arbitrary file access or read-receipt route is provided. See [the executable example](../../scripts/check-sync.mjs).

GET hashes each requested file before streaming it from the same descriptor. POST decodes Base64 directly to a temporary directory in the target round. PNG validation checks CRCs and inflates scanlines through bounded buffers. Two uploads can run at once. See [setup](../../docs/SETUP.md) for the repeatable RSS benchmark.
