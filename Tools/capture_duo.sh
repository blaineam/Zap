#!/usr/bin/env bash
#
# Captures Zap on the iPhone Duo: the COVER panel (1398x2034) and the INNER panel
# (2853x2007 landscape when unfolded) — App Store slot APP_IPHONE_DUO.
#
# Mirrors ONLY the iPhone app leg of Tools/capture_screenshots.sh (same five scenes, same
# -zapScene routes, same muted-audio seeding, same en-US launch args), but each scene is shot
# ONLY on the panel DUO_PLAN (.local-screenshots.conf) assigns it, so every screen appears
# once — opened (inner) or folded (cover). The iPad and iMessage legs are out of scope.
#
# PRECONDITION: two booted iPhone Duo simulators, one folded (cover live) and one unfolded
# (inner live). A fresh boot always comes up folded and the fold cannot be scripted, so
# unfold one in Xcode's device hub once; this script never boots, reboots or shuts a Duo sim
# down (that would drop the posture). See _shared/screenshots/capture-lib.sh (cap_duo_*).
#
# Differences from the iPhone rig, all forced by the Duo:
#   * NO system-language switch (defaults -g + reboot) — a reboot drops the unfolded posture.
#     Localized sets use cap_locale_args LAUNCH ARGUMENTS only.
#   * No Dynamic Island check and no 01-menu wordmark-crop check: both are pixel boxes
#     measured on the 6.9" iPhone and mean nothing on the Duo panels. The menu's drifting
#     ambient orbs can still cover the "ZAP" wordmark — eyeball 01-menu on the contact sheet.
#
# Output: screenshots/iphone-duo-cover/ and screenshots/iphone-duo-inner/ (+ <locale>/ with
# CAP_LOCALES, via launch arguments only).
#
# Usage: ./Tools/capture_duo.sh
#        CAP_LOCALES=big8 ./Tools/capture_duo.sh
#        ONLY_SCENES="03-question" ./Tools/capture_duo.sh   # retake just these
#        CAP_SKIP_CLEAN=1 ./Tools/capture_duo.sh            # keep existing output dirs
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_ROOT"
# shellcheck disable=SC1091
source "$PROJECT_ROOT/../_shared/screenshots/capture-lib.sh"

BUNDLE_ID="com.blainemiller.zap"
export CAP_APP_NAME="Zap"
# 24-hour locales print the pinned clock as "09:41" (same as the iPhone rig).
export CAP_STATUSBAR_ALLOW="09:41"
export CAP_STATUSBAR_STRIP=0.032   # wide panels: keep the OCR leak band shallow
OUT_DIR="$PROJECT_ROOT/screenshots"

xcodegen generate > /dev/null 2>&1 || true
cap_duo_prepare "Zap.xcodeproj" "Zap" "$BUNDLE_ID" "$HOME/Library/Developer/Xcode/DerivedData/zap-shots-duo"

# shellcheck disable=SC1091
source "$PROJECT_ROOT/.local-screenshots.conf"
plan_posture() { local e; for e in "${DUO_PLAN[@]}"; do [ "${e%%:*}" = "$1" ] && { echo "${e##*:}"; return; }; done; }

# Mute audio for clean, deterministic captures (as prepare_sim does) on both sims.
for POSTURE in cover inner; do
    U="$(cap_duo_udid "$POSTURE")"
    xcrun simctl spawn "$U" defaults write "$BUNDLE_ID" zap.soundEnabled -bool false
    xcrun simctl spawn "$U" defaults write "$BUNDLE_ID" zap.musicEnabled -bool false
done

# Clear only the planned dirs; never wipe existing locale dirs when told to skip.
if [ -z "${CAP_SKIP_CLEAN:-}" ] && [ -z "${ONLY_SCENES:-}" ]; then
    for POSTURE in cover inner; do rm -rf "$OUT_DIR/iphone-duo-$POSTURE"; done
fi
for POSTURE in cover inner; do mkdir -p "$OUT_DIR/iphone-duo-$POSTURE"; done

want() { [ -z "${ONLY_SCENES:-}" ] || [[ " $ONLY_SCENES " == *" $1 "* ]]; }

# "<file slug>|<-zapScene route>" — identical to APP_SCENES in capture_screenshots.sh.
SCENES=(
    "01-menu|menu"
    "02-categories|category"
    "03-question|game"
    "04-draw|draw"
    "05-results|results"
)

capture_locale() {  # capture_locale <locale or "" for the English base>
    local locale="$1" entry slug route nn posture udid dir out tries
    local args="-AppleLanguages (en) -AppleLocale en_US"
    [ -n "$locale" ] && [ "$locale" != "en-US" ] && args="$(cap_locale_args "$locale")"
    echo "  — ${locale:-en-US}"
    for entry in "${SCENES[@]}"; do
        IFS='|' read -r slug route <<<"$entry"
        want "$slug" || continue
        nn="${slug%%-*}"; posture="$(plan_posture "$nn")"
        [ -n "$posture" ] || { echo "  ✗ $slug is not in DUO_PLAN" >&2; return 1; }
        udid="$(cap_duo_udid "$posture")"
        dir="$OUT_DIR/iphone-duo-$posture"; [ -n "$locale" ] && dir="$dir/$locale"; mkdir -p "$dir"
        out="$dir/$slug.png"
        tries=0
        until {
            cap_terminate_foreign "$udid" "$BUNDLE_ID"
            CAP_EXTRA_LAUNCH_ARGS="$args" cap_launch "$udid" "$BUNDLE_ID" "$route" zapScene
            # The first frame after a launch is slow on a loaded Mac; the menu staggers in orbs.
            cap_duo_shot "$posture" "$out" $((4 + tries * 4)) \
                && python3 "$PROJECT_ROOT/Tools/frame_check.py" content "$out"
        }; do
            tries=$((tries + 1)); [ $tries -ge 3 ] && { echo "  ✗ $posture/${locale:-en-US}/$slug gave up" >&2; return 1; }
            echo "  … retaking $slug ($tries)" >&2
        done
        echo "  → iphone-duo-$posture/${locale:+$locale/}$slug.png"
    done
}

capture_locale ""
for LOCALE in $(cap_locales); do capture_locale "$LOCALE"; done
for POSTURE in cover inner; do xcrun simctl terminate "$(cap_duo_udid "$POSTURE")" "$BUNDLE_ID" >/dev/null 2>&1 || true; done
echo "✓ Duo captures: $OUT_DIR/iphone-duo-{cover,inner}"
