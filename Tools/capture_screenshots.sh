#!/usr/bin/env bash
#
# Captures App Store-ready PNGs of Zap from iPhone 17 Pro Max and iPad Pro
# 13-inch simulators across the key showcase scenes (menu, category picker,
# live question, results). Output goes to screenshots/<device>/ at native
# resolution. Framing (Monkr) + ASC upload happen in the shared
# update-screenshots.sh pipeline.
#
# Usage: ./Tools/capture_screenshots.sh
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
# shellcheck disable=SC1091
source "$PROJECT_ROOT/../_shared/screenshots/capture-lib.sh"

BUNDLE_ID="com.blainemiller.zap"
SCHEME="Zap"
PROJECT="Zap.xcodeproj"
ROUTE_FLAG="zapScene"
# iPadOS prints the FOREGROUND app's own name in the status bar (e.g. the iPad
# hero shows "9:41 AM Sun Jul 19 Zap"). Name it so the OCR guard treats only
# OTHER apps' names as leaks; without this the clean iPad frames would be
# rejected as false positives.
export CAP_APP_NAME="Zap"

DEVICES=(
    "iPhone 17 Pro Max:iphone-6.9"
    "iPad Pro 13-inch (M4):ipad-13"
)

OUT_DIR="$PROJECT_ROOT/screenshots"

echo "==> Generating Xcode project"
xcodegen generate > /dev/null

for entry in "${DEVICES[@]}"; do
    DEVICE_NAME="${entry%%:*}"
    OUTPUT_KEY="${entry##*:}"
    DEVICE_OUT="$OUT_DIR/$OUTPUT_KEY"
    rm -rf "$DEVICE_OUT"

    echo ""
    echo "==> $DEVICE_NAME"
    UDID="$(cap_resolve_udid "$DEVICE_NAME")"
    cap_boot "$UDID"
    cap_clean_statusbar "$UDID"

    echo "  Building…"
    cap_build_install "$UDID" "$PROJECT" "$SCHEME" "$BUNDLE_ID" \
        "$PROJECT_ROOT/.build-screenshots-$OUTPUT_KEY"

    seed_bool() { cap_seed_bool "$UDID" "$BUNDLE_ID" "$1" "$2"; }
    launch()    { cap_launch    "$UDID" "$BUNDLE_ID" "$1" "$ROUTE_FLAG"; }
    shot()      { cap_screenshot "$UDID" "$SCENE_OUT/$1.png"; }

    # Mute audio for clean, deterministic captures.
    seed_bool zap.soundEnabled false
    seed_bool zap.musicEnabled false

    # Full store scene set, replayable per locale (extra launch args ride
    # via CAP_EXTRA_LAUNCH_ARGS in cap_launch; SCENE_OUT is the output dir).
    capture_scenes() {
    launch "menu";     shot "01-menu"
    launch "category"; shot "02-categories"
    launch "game";     shot "03-question"
    launch "draw";     shot "04-draw"
    launch "results";  shot "05-results"
    }

    SCENE_OUT="$DEVICE_OUT"
    capture_scenes

    # Localized store sets (CAP_LOCALES=big8): the FULL scene list per listing
    # locale into <rawKey>/<locale>/ on every device leg — these become each
    # locale's App Store screenshots after framing.
    if [ -n "$(cap_locales)" ]; then
        for LOCALE in $(cap_locales); do
            echo "  — locale $LOCALE"
            export CAP_EXTRA_LAUNCH_ARGS="$(cap_locale_args "$LOCALE")"
            SCENE_OUT="$DEVICE_OUT/$LOCALE"
            mkdir -p "$SCENE_OUT"
            capture_scenes
        done
        unset CAP_EXTRA_LAUNCH_ARGS
        SCENE_OUT="$DEVICE_OUT"
    fi

    cap_teardown "$UDID" "$BUNDLE_ID"
done

echo ""
echo "==> Raw captures in $OUT_DIR/{iphone-6.9,ipad-13}"
echo "    Frame + upload with: ../_shared/update-screenshots.sh"
