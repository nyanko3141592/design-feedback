# design-feedback

Open-source design feedback for AI-assisted app development — no proprietary service required.

When an AI coding agent changes a UI, it captures screenshots on your own machine, shares them over **Tailscale**, and you reply by **handwriting directly on the images** (e.g. iPad + Apple Pencil). The annotated images come back as files the agent can read and act on.

## Why

Existing design-feedback tools route your screenshots and comments through a third-party service and a proprietary companion app. This project replaces that flow with:

- Your own machine as the source of truth (local files, local-first)
- Tailscale as the only network layer (Taildrop / shared folder / local HTTP, TBD in design)
- A browser-based annotation UI — no dedicated review app to install
- A generic CLI + folder convention any project can adopt

## Flow (planned)

```
UI change -> detect -> screenshot -> share via Tailscale -> handwritten feedback -> collect -> agent applies fixes -> approved
```

## Status

Design phase. The design document is being written in `docs/DESIGN.md`.
Implementation has not started yet.

## License

MIT
