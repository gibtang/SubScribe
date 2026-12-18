# Multi-channel distribution: direct, Mac App Store, Setapp

Usager sells through three channels with different licensing mechanics: direct from the website (lifetime license keys via Lemon Squeezy, Ed25519-signed license file verified offline, 30-day full-feature trial ending in a hard stop), the Mac App Store (free download + non-consumable Unlock IAP via StoreKit 2, trial inside the free app), and Setapp (Setapp Framework + per-app public key, active subscription = unlocked). One codebase, compile-time channel flavors behind a single licensing abstraction.

## Considered Options

- **Direct-only** — rejected: leaves App Store and Setapp discovery on the table; channels are explicitly non-exclusive (Setapp allows parallel sales).
- **Mac App Store with the current credential-borrowing architecture** — rejected as impossible: App Sandbox blocks reading other apps' Keychain items (`Claude Code-credentials`, `Claude Code`) and `~/.codex/auth.json`; also review-risky. The MAS build is a fork where users sign in inside the app: own Claude OAuth flow (PKCE, localhost callback, own Keychain item) plus paste-a-key fields for Codex and Z.ai.

## Consequences

- Three build flavors to test per release; the licensing abstraction (`isUnlocked`) must stay the only compile-time seam.
- Direct + Setapp keep full credential-borrowing parity; MAS has in-app auth only.
- Setapp requires Developer ID signing (no sandbox); MAS requires sandbox entitlements including `network.server` for the OAuth localhost callback listener.
