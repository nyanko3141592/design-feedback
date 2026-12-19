# design-feedback CLI

Run `pnpm build` at the workspace root, then `node packages/cli/dist/index.js --help`. See the [walkthrough](../../README.md#try-a-conversation) for a complete conversation.

For agent use, run `pull --json` on resume and read `conversations[].timeline` alongside `turns[]` and check `issues`. Review images and comments against their recorded revision. Keep working after `push`. Only run `wait` when explicitly monitoring a session.
