# No DRM — cached license activation with provider revalidation

We ship no phone-home DRM. Protection is: Developer ID + notarization + hardened runtime for direct builds (any binary patch breaks the signature), and a license activated once against the Lemon Squeezy API whose activation record is cached in Keychain. A weekly background revalidation revokes refunded keys; validation failures due to network never lock a licensed user out (grace). The 30-day trial marker also lives in Keychain, so it survives `defaults delete`. Determined pirates can crack any of this — including Mac App Store apps — and were never customers.

## Consequences

- No license server of our own to run; Lemon Squeezy's public license endpoints do activation/validation.
- A cracked binary loses its valid signature; Gatekeeper flags it — that is the only anti-piracy wall, and it is the industry-standard one for indie Mac apps.
- Refund/chargeback and tax burden sit with Lemon Squeezy as Merchant of Record.
