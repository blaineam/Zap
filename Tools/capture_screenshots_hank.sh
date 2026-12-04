#!/usr/bin/env bash
#
# The same captures as capture_screenshots.sh, driven by Hank (see _shared/screenshots/hank-capture.sh): the five app
# scenes and the four iMessage drawer states, on the iPhone and iPad, all nine listing locales, in Tools/zap.shots.json.
# The iMessage scenes run the UI-test harness (Tools/iMessageHarness) while the frame is taken.
# Same environment: ONLY_LOCALES="de-DE ja", ONLY_DEVICES="iphone", SKIP_IMESSAGE=1, SKIP_APP=1, SKIP_BUILD=1, ZAP_SHOT_WORK.
# (ONLY_SCENES retakes stay in the shell script.)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_ROOT="$ROOT"
cd "$ROOT"
SHARED=""; d="$ROOT"
while [ "$d" != "/" ]; do [ -d "$d/_shared/screenshots" ] && { SHARED="$d/_shared"; break; }; d="$(dirname "$d")"; done
[ -n "$SHARED" ] || { echo "could not locate _shared" >&2; exit 1; }
# shellcheck disable=SC1091
source "$SHARED/screenshots/hank-capture.sh"

BUNDLE_ID="com.blainemiller.zap"
PROJECT="Zap.xcodeproj"
SCHEME="Zap"
WORK="${ZAP_SHOT_WORK:-${TMPDIR:-/tmp}/zap-shots}"   # outside iCloud
APP_DD="$WORK/dd-app"
HARNESS_DIR="$ROOT/Tools/iMessageHarness"
HARNESS_DD="$WORK/dd-harness"
export ZAP_HARNESS_PROJECT="$HARNESS_DIR/ZapShotHarness.xcodeproj" ZAP_HARNESS_DD="$HARNESS_DD"
DEVICES=(
    "Zap Shots iPhone 18 Pro Max|com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max:iphone-6.9"
    "Zap Shots iPad Pro 13-inch (M5)|com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB:ipad-13"
)
SCENES_FILE="Tools/zap.shots.json"
OUT_DIR="$ROOT/screenshots"
HANK_SHOTS_ARGS="--allow-commands"
CAP_SKIP_BASE=1; export CAP_SKIP_BASE
case "${ONLY_DEVICES:-}" in *iphone*ipad*|*ipad*iphone*|"") ;; *iphone*) export CAP_DEVICES="iphone-6.9" ;; *ipad*) export CAP_DEVICES="ipad-13" ;; esac

# Locale sets: English is the base set, the others go to <key>/<locale>/ (the app sets and the iMessage sets are separate targets).
read -r -a WANT <<<"${ONLY_LOCALES:-en-US de-DE es-ES fr-FR it ja ko pt-BR zh-Hans}"
LOC=""; BASE=false
for l in "${WANT[@]}"; do if [ "$l" = en-US ]; then BASE=true; else LOC="$LOC $l"; fi; done
if [ "${SKIP_APP:-0}" = 1 ]; then export HANK_APP_BASE=false HANK_APP_LOCALES=""; else export HANK_APP_BASE=$BASE HANK_APP_LOCALES="$LOC"; fi
if [ "${SKIP_IMESSAGE:-0}" = 1 ]; then export HANK_IM_BASE=false HANK_IM_LOCALES=""; else export HANK_IM_BASE=$BASE HANK_IM_LOCALES="$LOC"; fi

# One build of the app (and of the iMessage harness) serves both simulators.
HANK_BUILT=0
hank_build_install() {  # udid key
    if [ "$HANK_BUILT" = 0 ] && [ "${SKIP_BUILD:-0}" != 1 ]; then
        mkdir -p "$WORK" "$APP_DD"
        xcodegen generate >/dev/null
        xcodebuild -project "$PROJECT" -scheme "$SCHEME" -sdk iphonesimulator -configuration Debug \
            -destination 'generic/platform=iOS Simulator' -derivedDataPath "$APP_DD" CODE_SIGNING_ALLOWED=NO build >"$WORK/app-build.log" 2>&1 \
            || { echo "app build failed — see $WORK/app-build.log" >&2; return 1; }
        if [ "${SKIP_IMESSAGE:-0}" != 1 ]; then
            ( cd "$HARNESS_DIR" && xcodegen generate --spec project.yml >/dev/null )
            xcodebuild build-for-testing -project "$HARNESS_DIR/ZapShotHarness.xcodeproj" -scheme ZapShotHarness \
                -destination 'generic/platform=iOS Simulator' -derivedDataPath "$HARNESS_DD" CODE_SIGNING_ALLOWED=NO >"$WORK/harness-build.log" 2>&1 \
                || { echo "harness build failed — see $WORK/harness-build.log" >&2; return 1; }
        fi
        HANK_BUILT=1
    fi
    xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 || true
    xcrun simctl uninstall "$1" "$BUNDLE_ID" >/dev/null 2>&1 || true
    xcrun simctl install "$1" "$APP_DD/Build/Products/Debug-iphonesimulator/Zap.app"
}
rc=0
hank_capture || rc=$?
# the English set is also the base set the .monkr designs embed (the shell script mirrors en-US both ways)
MIRROR="${HANK_SHOTS_OUT:-$OUT_DIR}"
for key in iphone-6.9 ipad-13 imessage-iphone imessage-ipad; do
    if ls "$MIRROR/$key"/*.png >/dev/null 2>&1; then mkdir -p "$MIRROR/$key/en-US" && cp "$MIRROR/$key"/*.png "$MIRROR/$key/en-US/"; fi
done
exit $rc
