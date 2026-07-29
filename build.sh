#!/bin/bash
# Builds BisprBlow.app from the SPM package and signs it.
# Run ./setup-signing.sh once to create a stable "BisprBlow Dev" identity —
# with it, TCC permission grants (Accessibility etc.) survive rebuilds.
# Without it, falls back to ad-hoc signing (permissions reset every build).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=BisprBlow.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/BisprBlow "$APP/Contents/MacOS/"
cp -R .build/release/BisprBlow_BisprBlow.bundle "$APP/Contents/Resources/" 2>/dev/null || true
cp Info.plist "$APP/Contents/"
cp AppIcon.icns "$APP/Contents/Resources/"

IDENTITY="BisprBlow Dev"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
    codesign --force -s "$IDENTITY" --identifier com.bisprblow.app "$APP"
    echo "Signed with \"$IDENTITY\" (stable — permissions persist across rebuilds)."
else
    codesign --force -s - --identifier com.bisprblow.app "$APP"
    echo "Signed ad-hoc (run ./setup-signing.sh once for stable permissions)."
fi
echo "Built $APP — launch with: open $APP"
