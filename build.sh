#!/bin/bash
# Builds, signs, and installs BisprBlow to /Applications, then relaunches it.
# Run ./setup-signing.sh once for a stable identity, or TCC grants reset every build.
set -euo pipefail
cd "$(dirname "$0")"

# --disable-keychain: FluidAudio ships a binary xcframework, and with the keychain enabled SwiftPM
# can stop to ask it for credentials the download does not need ("status -128").
swift build -c release --disable-keychain

# `xcrun metal` lives in the Metal Toolchain, which is not part of the command line tools and is a
# separate ~700 MB download. Fetched here rather than left as a README step somebody can skip:
# without it there is no metallib, and MLX aborts the process at first dictation.
if ! xcrun metal --version >/dev/null 2>&1; then
    echo "Metal toolchain missing — fetching it (once, ~700 MB)."
    xcodebuild -downloadComponent MetalToolchain
fi

# MLX aborts the process at first use without mlx.metallib beside the executable, and SwiftPM
# cannot compile .metal sources — so build.sh does, and copies it next to the binary in both places.
METALLIB=.build/release/mlx.metallib
KERNELS=.build/checkouts/mlx-swift/Source/Cmlx/mlx-generated/metal
if [ ! -f "$METALLIB" ] || [ -n "$(find "$KERNELS" -name '*.metal' -newer "$METALLIB" 2>/dev/null)" ]; then
    AIR=$(mktemp -d)
    for f in "$KERNELS"/*.metal; do
        xcrun metal -c "$f" -I"$KERNELS" -o "$AIR/$(basename "${f%.metal}").air"
    done
    xcrun metallib "$AIR"/*.air -o "$METALLIB"
    rm -rf "$AIR"
fi

# A fresh clone has weights in none of LocalEngine.searchRoots, and an app with none falls back to
# rule-based cleanup without ever saying so — it looks like it works and simply stops fixing
# anything. Asking the binary rather than testing a path is what keeps this from drifting away from
# `searchRoots`. Once per machine. SKIP_WEIGHTS=1 for a build meant to have none.
if [ -z "${SKIP_WEIGHTS:-}" ] && [ -z "$(.build/release/BisprBlow --list-models)" ]; then
    echo "No cleanup model on this machine — fetching Fast (once, 335 MB)."
    .build/release/BisprBlow --download-fast
fi

# Staged in .build: a second launchable copy means two fn event taps fighting.
APP=.build/BisprBlow.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/BisprBlow "$APP/Contents/MacOS/"
# Debug symbols are 40% of the binary and nothing in the bundle reads them.
strip -x "$APP/Contents/MacOS/BisprBlow"
# Not beside the executable in the bundle: codesign treats any file in MacOS/ as nested code and
# refuses to seal a metallib. MLX's SwiftPM search path (Resources/mlx-swift_Cmlx.bundle/default
# .metallib) is sealed as a resource instead; the CLI binary keeps the colocated copy.
mkdir -p "$APP/Contents/Resources/mlx-swift_Cmlx.bundle"
cp "$METALLIB" "$APP/Contents/Resources/mlx-swift_Cmlx.bundle/default.metallib"
cp -R .build/release/BisprBlow_BisprBlow.bundle "$APP/Contents/Resources/" 2>/dev/null || true
cp Info.plist "$APP/Contents/"
# The version comes from the newest git tag, so the app and its GitHub release agree by
# construction rather than by remembering to bump a literal — which is what the update check
# compares against. A tree with no tags keeps Info.plist's own value; the update check treats
# anything it cannot parse as "not behind", so an untagged build simply never nags.
VERSION=$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)
if [ -n "$VERSION" ]; then
    BUILD=$(git rev-list --count HEAD)
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
    echo "Version $VERSION (build $BUILD)."
fi
cp AppIcon.icns "$APP/Contents/Resources/"
# Sparkle is a dynamic framework. The binary looks for it in Contents/Frameworks (the rpath
# in Package.swift). ditto keeps the framework's symlinks, which codesign needs.
mkdir -p "$APP/Contents/Frameworks"
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"

# BUNDLE_WEIGHTS=1 puts the Fast weights inside the bundle, which is what dmg.sh needs and what
# a .pkg does not: with them here the app writes nothing outside /Applications, so it can simply be
# dragged out of a disk image. Off by default because it makes every local build 400 MB and the
# weights are already in ~/Library, which searchRoots reads first anyway. It must happen BEFORE
# signing — anything added afterwards breaks the seal.
if [ -n "${BUNDLE_WEIGHTS:-}" ]; then
    FAST_SRC="$HOME/Library/Application Support/BisprBlow/models/Qwen3-0.6B-MLX-4bit"
    [ -d "$FAST_SRC" ] || { echo "Missing weights: $FAST_SRC" >&2; exit 1; }
    mkdir -p "$APP/Contents/Resources/models"
    cp -R "$FAST_SRC" "$APP/Contents/Resources/models/"
    echo "Bundled Fast weights ($(du -sh "$FAST_SRC" | cut -f1))."
fi

# BUNDLE_SPEECH=1 puts the Parakeet weights in the bundle, so neither installer leaves a fresh Mac
# downloading 700 MB before dictation can use it. Parakeet.linkBundledModels finds them. A separate
# flag from BUNDLE_WEIGHTS because the .pkg needs this one and not that: it installs Fast to
# /Library. -L because on this machine the cache folders may themselves be links into a bundle.
if [ -n "${BUNDLE_SPEECH:-}" ]; then
    FLUID="$HOME/Library/Application Support/FluidAudio/Models"
    mkdir -p "$APP/Contents/Resources/models"
    for m in parakeet-ultra parakeet-ctc-110m-coreml; do
        [ -d "$FLUID/$m" ] || .build/release/BisprBlow --download-speech
        cp -RL "$FLUID/$m" "$APP/Contents/Resources/models/"
    done
    echo "Bundled speech weights ($(du -shc "$APP"/Contents/Resources/models/parakeet-* | tail -1 | cut -f1))."
fi

# A Developer ID cert wins when the machine has one: it is the only signature that opens on a
# stranger's Mac, and notarization requires it plus the hardened runtime. Everything else is the
# local-iteration path, where the point of a stable identity is only that TCC keeps its grants.
IDENTITY="${DEV_SIGN_IDENTITY:-BisprBlow Dev}"
HARDEN=()
DEVID=$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)
if [ -n "$DEVID" ]; then
    SIGN_ID="$DEVID"
    # The hardened runtime is what makes the mic need an entitlement; see BisprBlow.entitlements.
    HARDEN=(--options runtime --timestamp)
    echo "Signing with \"$DEVID\" (hardened runtime — notarizable)."
else
    # No Developer ID: make the stable self-signed identity rather than print an instruction. TCC
    # keys its grants to the signing identity, so an ad-hoc signature makes macOS re-prompt for
    # Accessibility and the microphone on every single build. `|| true` because the trust step can
    # need GUI approval, and a build that signs ad-hoc still beats a build that stops.
    security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY" || ./setup-signing.sh || true
    if security find-identity -v -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
        SIGN_ID="$IDENTITY"
        echo "Signing with \"$IDENTITY\" (stable — permissions persist across rebuilds)."
    else
        SIGN_ID="-"
        echo "Signing ad-hoc — the trust step needs GUI approval, so permissions will re-prompt."
    fi
fi
# Sparkle's helpers are nested code. Sign them inside-out, before the app, as Sparkle's docs say.
# Downloader.xpc keeps its own entitlements.
SPK="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
for item in "$SPK/XPCServices/Installer.xpc" "$SPK/XPCServices/Downloader.xpc" \
            "$SPK/Autoupdate" "$SPK/Updater.app" "$APP/Contents/Frameworks/Sparkle.framework"; do
    [ -e "$item" ] || continue
    EXTRA=()
    [[ "$item" == *Downloader.xpc ]] && EXTRA=(--preserve-metadata=entitlements)
    codesign --force -s "$SIGN_ID" "${HARDEN[@]+"${HARDEN[@]}"}" "${EXTRA[@]+"${EXTRA[@]}"}" "$item"
done
codesign --force -s "$SIGN_ID" "${HARDEN[@]+"${HARDEN[@]}"}" \
    ${DEVID:+--entitlements BisprBlow.entitlements} \
    --identifier com.bisprblow.app "$APP"
# CI only needs the signed bundle in .build, not an installed and running copy.
if [ -n "${NO_INSTALL:-}" ]; then
    echo "Built $APP (NO_INSTALL set, so not installed)."
    exit 0
fi
DEST=/Applications/BisprBlow.app
# A .pkg install leaves the bundle root-owned, and the rm below then fails halfway through it.
if [ -e "$DEST" ] && [ ! -w "$DEST" ]; then
    echo "$DEST belongs to root — the installer put it there. Hand it back with:" >&2
    echo "  sudo rm -rf $DEST && sudo pkgutil --forget com.bisprblow.app.app" >&2
    exit 1
fi
pkill -x BisprBlow 2>/dev/null || true
sleep 1
rm -rf "$DEST"
cp -R "$APP" "$DEST"
open "$DEST"
echo "Installed $DEST and relaunched."
