# SubScribe

A macOS menu bar app that shows how much subscription quota remains for your AI coding providers — per window, with reset times — so you never guess whether you're about to hit a limit.

## What it tracks

| Provider | Shape | Credential |
|---|---|---|
| Claude (Claude Code) | Session (5h) + Weekly (7d) windows | Claude Code Keychain sign-in; extra `CLAUDE_CONFIG_DIR` items are picked up automatically |
| Codex (OpenAI) | Session (5h) + Weekly windows | `~/.codex/auth.json` |
| Z.ai (GLM Coding Plan) | Session window (+ weekly when present) | Pasted API key |
| OpenRouter | Credit balance (never resets) | Pasted `sk-or-v1-…` key |
| DataForSEO | Credit balance | Pasted `login:password` |

Each row shows a progress ring plus utilization and reset time for every window ("Session 0% used · resets in 4h 59m"). Credit providers show remaining balance instead of windows.

## Multiple accounts

- **Codex**: capture the CLI's current sign-in into SubScribe's own Keychain copy, then point the CLI at another account — SubScribe keeps metering both. Tokens are refreshed in-app; the CLI's `auth.json` is never written. A snapshot row hides itself while it matches the live CLI sign-in.
- **Claude**: every Claude Code credential item on the Mac gets its own row.
- **OpenRouter / DataForSEO**: paste named keys (e.g. company + personal) side by side.

First launch scans for signed-in tools and offers to meter what it finds — no setup flow beyond that.

## Credentials & privacy

Credentials are read from your existing local sign-ins (Keychain items, `~/.codex/auth.json`) or pasted keys stored in the Keychain. Usage queries go directly from your Mac to each provider's own endpoint; SubScribe has no analytics or usage relay of its own.

## Requirements

macOS 13+. Built with Swift 5.9 / Swift Package Manager (no external dependencies).

## Building

```sh
scripts/build-app.sh            # release build → build/SubScribe.app (Developer ID signed)
scripts/build-app.sh --install  # also replace /Applications/SubScribe.app
scripts/dev-build.sh            # debug build of subscribe-probe, a CLI that dumps provider state
```

The probe (`swift run subscribe-probe`) prints discovered providers, stored Codex account snapshots, and window parses — the fastest way to debug a provider on your machine.

## Architecture

- `Sources/SubScribeCore` — one `ProviderSource` per service: credential discovery → usage endpoint → parse → windows or credits. Adding a provider is one file plus a settings row (`docs/PROVIDERS.md` tracks candidates).
- `Sources/SubScribe` — menu bar app: dropdown, provider settings, usage store.
- `Sources/subscribe-probe` — headless CLI over the same core.

Decisions are recorded in `docs/adr/`: multi-channel distribution (0001), no-DRM signed licenses (0002), universal usage metering (0003).

## Distribution

Proprietary. 30-day trial, then a Direct license key, an App Store unlock, or Setapp.
