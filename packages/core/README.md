# @design-feedback/core

Local TypeScript API for project initialization, branch-scoped sessions, numbered screenshot rounds, and immutable feedback snapshots. See [the file contract](../../docs/FEATURES.md).

Use `projectRoot` and `init` before resolving a `session`. Resolve it again after each push or branch change. Pass a round's `manifest` to `inspect` with `record: true` to archive stable attachments. The default inspection is read-only.
