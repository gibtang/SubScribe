# SubScribe

macOS menu-bar app tracking AI subscription usage quotas. Swift Package (`swift build`); release via `scripts/build-app.sh --install` (signs Developer ID, notarizes via `subscribe-notary` keychain profile, staples, installs).

## Adding a provider

Before adding a manual name/email field: check if the API key itself can return the account identity (email, login, key label). Test the provider's "who am I" endpoint with a real key.

- API returns identity → no text field. Derive account name from response (see `OpenRouterUsageSource.keyLabel`, `DataForSEOUsageSource.loginName`).
- API doesn't → optional text field for email/account name, never required. Blank = placeholder name (`account-N`), auto-named later if possible.

## Conventions

- All secrets via `Keychain` enum (`SubScribeCore/Credentials.swift`). Never call Sec* directly — it routes through `SecretStore` (dev file store, `~/Library/Application Support/SubScribe/dev-secrets.json`; Keychain in production).
- Validate keys against the provider API before storing (`MenuContentView.KeySetupView`).
- Multi-account: `APIKeyStore` instances; base provider `default`, extras named. `renameInstance` moves keychain item + registry.
- Provider usage sources: actor per provider, conform `ProviderSource` (SubScribeCore). Probe CLI `subscribe-probe` (debug) exercises them headless.
- No tests; verify via probe + build. No analytics; licensing phones home only (Lemon Squeezy, ADR-0002).
