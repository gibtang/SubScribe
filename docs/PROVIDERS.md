# Providers

SubScribe's provider mechanism (one `ProviderSource` per service: credential
discovery → usage endpoint → parse → windows or credits) supports two shapes:
**Usage Windows** (resetting quotas) and **Credit Balances** (prepaid, never
resets). The table lists every service QuotaBar supports (their README +
`Sources/QuotaCore/Providers/`) and where we stand.

## Supported in SubScribe today

| Provider | Shape | Credential |
|---|---|---|
| Claude | windows (5h + 7d) | Claude Code keychain item; opt-in browser fallback |
| Codex | windows (5h + weekly) | `~/.codex/auth.json` |
| Z.ai | windows (5h; weekly when present) | pasted GLM Coding Plan key |
| OpenRouter | credits | pasted `sk-or-v1-…` key |
| DataForSEO | credits (not in QuotaBar — our ADR-0003 direction) | pasted `login:password` |

## QuotaBar's remaining services (mechanism ready, each needs its endpoint wired + a signed-in account to verify)

Auto-read from signed-in CLIs/apps: Cursor, Grok, Antigravity, OpenCode, Kimi
Code, MiniMax, Qoder, GitHub Copilot, Windsurf, Kiro, Trae CN, Cline, Kilo
Code, Zed, JetBrains AI, Augment, Amp, Factory Droid, Gemini app (browser
sign-in), Command Code, Nous.

Paste-a-key: DeepSeek, Manus, Qwen, Alibaba, Volcengine, Zhipu GLM, Xiaomi
MiMo, SiliconFlow, Warp, Claude Platform (console credits), OpenAI API.

Each addition is one file following `CreditProviders.swift` /
`ZaiUsageSource.swift`: key store entry, endpoint call, parse, `KeySetupSpec`
row. Verification needs the user's account for that service — endpoints are
undocumented internals and must be tested live before shipping.
