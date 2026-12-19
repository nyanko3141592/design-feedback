# design-feedback CLI

Run `pnpm build` at the workspace root, then `node packages/cli/dist/index.js --help`. See the [walkthrough](../../README.md#try-a-round) for a complete round.

For agent use, run `pull --json` on resume and inspect every entry in `rounds`. Review images and comments against their recorded revision. Keep working after `push`. Only run `wait` when explicitly monitoring a session.
