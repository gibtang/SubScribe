# Universal usage metering, not only AI coding plans

Usager meters any metered service a developer pays for. Today that means subscription AI coding plans (Claude, Codex, Z.ai — time-windowed quotas); the committed expansion is per-usage credit services such as OpenRouter and DataForSEO (balances and burn, not windows), and later other cloud/SaaS quotas. This is the deliberate differentiator against AI-coding-only trackers like QuotaBar (free OSS, 21 AI providers, no credit services, no App Store, no Setapp).

## Consequences

- The Provider abstraction must admit two usage shapes: **Usage Windows** (resetting quotas) and **Credit Balances** (monotonic depletion, no reset; display is remaining + burn rate). Credit providers authenticate by pasted API key, never by borrowing CLI credentials.
- Positioning, website, and naming lean on "every metered service," not "AI limits."
- Beating free OSS on features is not the strategy; breadth across categories, Apple polish, Setapp, and the App Store are.
