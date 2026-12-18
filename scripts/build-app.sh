#!/bin/bash
# Usager build script — assemble Usager.app (ad-hoc signed). Usage:
#   scripts/build-app.sh            # build only, output at build/Usager.app
#   scripts/build-app.sh --install  # also replace /Applications/Usager.app
set -euo pipefail

GREEN='\033[0;32m'; RED='\033[0;31m'; BLUE='\033[0;34m'; NC='\033[0m'
START_TS=$(date +%s)
echo -e "${BLUE}⏱️ Usager build — start $(date '+%H:%M:%S')${NC}"

trap 'echo -e "${RED}❌ Build failed${NC}"; printf "\a"; /usr/bin/say "build failed" 2>/dev/null || true; exit 1' ERR

cd "$(dirname "$0")/.."

INSTALL=false
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=true ;;
    *) echo "unknown flag: $arg"; exit 2 ;;
  esac
done

echo -e "${BLUE}📊 [1/4] swift build (release)…${NC}"
swift build -c release --product Usager

echo -e "${BLUE}📊 [2/4] Assembling Usager.app…${NC}"
APP=build/Usager.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
BIN=$(swift build -c release --show-bin-path)
cp "$BIN/Usager" "$APP/Contents/MacOS/Usager"
# SwiftPM resource bundle (brand logo SVGs) — Bundle.module looks for this at runtime.
if [ -d "$BIN/Usager_Usager.bundle" ]; then
  cp -R "$BIN/Usager_Usager.bundle" "$APP/Contents/Resources/"
else
  echo -e "${RED}⚠️ resource bundle not found at $BIN/Usager_Usager.bundle${NC}" >&2
  exit 1
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Usager</string>
  <key>CFBundleDisplayName</key><string>Usager</string>
  <key>CFBundleIdentifier</key><string>com.gibtang.usager</string>
  <key>CFBundleExecutable</key><string>Usager</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

echo -e "${BLUE}📊 [3/4] Ad-hoc signing…${NC}"
codesign --force --sign - "$APP"

if [ "$INSTALL" = true ]; then
  echo -e "${BLUE}📊 [4/4] Installing to /Applications…${NC}"
  rm -rf "/Applications/Usager.app"
  ditto "$APP" "/Applications/Usager.app"
else
  echo -e "${BLUE}📊 [4/4] Skipping install (pass --install)${NC}"
fi

END_TS=$(date +%s)
echo -e "${GREEN}✅ Done — end $(date '+%H:%M:%S'), duration $((END_TS - START_TS))s${NC}"
printf '\a'; sleep 0.25; printf '\a'; sleep 0.25; printf '\a'
/usr/bin/say "build complete" 2>/dev/null || true
