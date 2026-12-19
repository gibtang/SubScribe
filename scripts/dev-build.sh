#!/bin/bash
# Dev workflow: build the debug probe. Ad-hoc by design — Apple Development
# signing makes Gatekeeper flag standalone dev-signed binaries as malware;
# Keychain grants re-prompt per rebuild until the Developer ID cert exists.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
echo "probe built (ad-hoc): .build/debug/subscribe-probe"
