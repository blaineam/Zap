#!/usr/bin/env bash
#
# capture_screenshots.sh — Zap App Store capture rig (all 9 listing locales ×
# iPhone, iPad, iMessage-iPhone, iMessage-iPad).
#
# Writes screenshots/<key>/<locale>/NN-scene.png — each locale dir is that
# locale's COMPLETE set (the uploader deletes before it uploads) — and mirrors
# en-US into screenshots/<key>/ as the base set the .monkr designs embed.
#
# Why it looks like this (each line is a scar, most of them from sibling rigs):
#   * DEDICATED simulators named for this app — a shared stock sim once
#     captured another app's UI. Nothing else is installed on them.
#   * The simulator's SYSTEM language is switched per locale (defaults -g +
#     reboot), not just the app's: the iPad status bar prints the date, and
#     Messages' own chrome must match the listing language. Light appearance
#     is forced so Messages never renders dark.
#   * A frame is kept only once two consecutive captures agree (ambient sparks
#     aside), it is not a blank/splash frame, and (iPhone) the Dynamic Island
#     is not mid-animation.
#   * simctl writes screenshots from the CoreSimulator daemon, which cannot
#     write into ~/Documents — every capture goes to TMPDIR and is mv'd.
#   * The iMessage legs run a standalone UI-test harness (Tools/iMessageHarness)
#     that opens the simulator's SAMPLE thread and taps Zap in the app drawer;
#     the extension renders the state named by `zapIMessageScreenshotMode`.
#     Bubble-insert scenes are impossible on iOS 27 sims (insert stages nothing
#     in the sample SMS thread), so all four iMessage scenes are drawer states.
#   * Every simulator this rig boots is shut down before it exits (trap).
#
# Usage:
#   ./Tools/capture_screenshots.sh                     # everything
#   ONLY_LOCALES="de-DE ja" ./Tools/capture_screenshots.sh
#   ONLY_DEVICES="iphone" SKIP_IMESSAGE=1 ./Tools/capture_screenshots.sh
#   SKIP_APP=1 ./Tools/capture_screenshots.sh          # iMessage only
#   SKIP_BUILD=1 …                                     # reuse the last build
#   ONLY_SCENES="01-menu" SKIP_IMESSAGE=1 …            # retake app scenes only

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SHARED=""; d="$ROOT"
while [ "$d" != "/" ]; do [ -d "$d/_shared/screenshots" ] && { SHARED="$d/_shared"; break; }; d="$(dirname "$d")"; done
[ -n "$SHARED" ] || { echo "could not locate _shared" >&2; exit 1; }
# shellcheck disable=SC1091
source "$SHARED/screenshots/capture-lib.sh"

BUNDLE_ID="com.blainemiller.zap"
EXT_BUNDLE="com.blainemiller.zap.messages"
STUB_KEY="zapIMessageScreenshotMode"
OUT="${SHOTS_OUT:-$ROOT/screenshots}"
WORK="${ZAP_SHOT_WORK:-${TMPDIR:-/tmp}/zap-shots}"   # outside iCloud
APP_DD="$WORK/dd-app"
HARNESS_DIR="$ROOT/Tools/iMessageHarness"
HARNESS_DD="$WORK/dd-harness"
RUNTIME="${ZAP_SHOT_RUNTIME:-com.apple.CoreSimulator.SimRuntime.iOS-27-0}"
export CAP_APP_NAME="Zap"
# 24-hour locales print the pinned clock as "09:41".
export CAP_STATUSBAR_ALLOW="09:41"

LOCALES="${ONLY_LOCALES:-en-US de-DE es-ES fr-FR it ja ko pt-BR zh-Hans}"

# "<device-type id>|<sim name>|<app key>|<imessage key>|<short>"
DEVICES=(
  "com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro-Max|Zap Shots iPhone 18 Pro Max|iphone-6.9|imessage-iphone|iphone"
  "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB|Zap Shots iPad Pro 13-inch (M5)|ipad-13|imessage-ipad|ipad"
)

# "<file slug>|<-zapScene route>"
APP_SCENES=(
  "01-menu|menu"
  "02-categories|category"
  "03-question|game"
  "04-draw|draw"
  "05-results|results"
)

# The menu's ambient orbs drift across the "ZAP" wordmark now and then. The
# 01-menu frame must match a verified-clean crop of the wordmark
# (Tools/shot-refs/<key>-wordmark.png) inside this box.
wordmark_box() {
  case "$1" in
    iphone-6.9) echo "380 1050 950 1260" ;;
    ipad-13)    echo "840 940 1240 1090" ;;
  esac
}

# "<file slug>|<extension stub mode>"  ("none" = the real new-challenge drawer)
IMESSAGE_SCENES=(
  "01-challenge|none"
  "02-answer|expanded-question"
  "03-draw|expanded-draw"
  "04-turn|landing-take-turn"
)

log() { printf '\033[36m▶\033[0m %s\n' "$*"; }

BOOTED=()
cleanup() {
  for u in ${BOOTED[@]+"${BOOTED[@]}"}; do xcrun simctl shutdown "$u" >/dev/null 2>&1 || true; done
}
trap cleanup EXIT

sim_udid() {  # name devicetype -> udid (creates the dedicated sim if missing)
  local name="$1" dtype="$2" udid
  udid=$(xcrun simctl list devices -j | python3 -c "
import json,sys
for devs in json.load(sys.stdin)['devices'].values():
    for d in devs:
        if d['name']=='''$name''' and d.get('isAvailable',True): print(d['udid']); sys.exit()")
  [ -n "$udid" ] || udid=$(xcrun simctl create "$name" "$dtype" "$RUNTIME")
  echo "$udid"
}

lang_of() {  # ASC locale -> AppleLanguages value / AppleLocale value
  case "$1" in
    en-US) echo "en en_US" ;;
    zh-Hans) echo "zh-Hans zh_CN" ;;
    pt-BR) echo "pt-BR pt_BR" ;;
    it) echo "it it_IT" ;;
    ja) echo "ja ja_JP" ;;
    ko) echo "ko ko_KR" ;;
    *) echo "${1%%-*} ${1//-/_}" ;;
  esac
}

boot_ready() {  # udid
  xcrun simctl boot "$1" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$1" -b >/dev/null
  xcrun simctl ui "$1" appearance light >/dev/null 2>&1 || true
}

set_system_language() {  # udid locale — needs a reboot to reach SpringBoard
  local udid="$1" lang locale
  read -r lang locale <<<"$(lang_of "$2")"
  xcrun simctl spawn "$udid" defaults write -g AppleLanguages -array "$lang"
  xcrun simctl spawn "$udid" defaults write -g AppleLocale -string "$locale"
  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  boot_ready "$udid"
  sleep 3
  cap_clean_statusbar "$udid" "$BUNDLE_ID"
}

build_app() {
  log "building Zap for the simulator"
  mkdir -p "$APP_DD"
  xcodegen generate >/dev/null
  xcodebuild -project Zap.xcodeproj -scheme Zap -sdk iphonesimulator \
    -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$APP_DD" CODE_SIGNING_ALLOWED=NO build >"$WORK/app-build.log" 2>&1 \
    || { echo "app build failed — see $WORK/app-build.log" >&2; exit 1; }
}

build_harness() {
  log "building the iMessage UI-test harness"
  ( cd "$HARNESS_DIR" && xcodegen generate --spec project.yml >/dev/null )
  xcodebuild build-for-testing -project "$HARNESS_DIR/ZapShotHarness.xcodeproj" \
    -scheme ZapShotHarness -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$HARNESS_DD" CODE_SIGNING_ALLOWED=NO >"$WORK/harness-build.log" 2>&1 \
    || { echo "harness build failed — see $WORK/harness-build.log" >&2; exit 1; }
}

prepare_sim() {  # udid — clean install of THIS app only
  local udid="$1"
  boot_ready "$udid"
  BOOTED+=("$udid")
  xcrun simctl uninstall "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl install "$udid" "$APP_DD/Build/Products/Debug-iphonesimulator/Zap.app"
  # Mute audio for clean, deterministic captures.
  xcrun simctl spawn "$udid" defaults write "$BUNDLE_ID" zap.soundEnabled -bool false
  xcrun simctl spawn "$udid" defaults write "$BUNDLE_ID" zap.musicEnabled -bool false
}

# stable_shot udid out [settle] [check_island] — keep a frame only when two
# consecutive captures agree and it carries real content.
stable_shot() {
  local udid="$1" out="$2" settle="${3:-3}" island="${4:-1}"
  local a="${TMPDIR:-/tmp}/.zap-shot-a-$$.png" b="${TMPDIR:-/tmp}/.zap-shot-b-$$.png" n=0
  sleep "$settle"
  xcrun simctl io "$udid" screenshot "$a" >/dev/null 2>&1 || { echo "  ✗ simctl screenshot failed" >&2; return 1; }
  while [ $n -lt 12 ]; do
    sleep 1.5
    xcrun simctl io "$udid" screenshot "$b" >/dev/null 2>&1 || { echo "  ✗ simctl screenshot failed" >&2; return 1; }
    if python3 "$ROOT/Tools/frame_check.py" same "$a" "$b" \
       && python3 "$ROOT/Tools/frame_check.py" content "$b" \
       && { [ "$island" = 0 ] || python3 "$ROOT/Tools/island_check.py" "$b"; }; then
      # Settled. Take a short burst and keep the frame most like the others,
      # so a transient spark/flash over the logo never becomes the store shot.
      local burst=() i
      for i in 1 2 3 4 5; do
        sleep 0.8
        local f="${TMPDIR:-/tmp}/.zap-burst-$$-$i.png"
        # every burst frame must pass the same gates as the settled one
        xcrun simctl io "$udid" screenshot "$f" >/dev/null 2>&1 \
          && python3 "$ROOT/Tools/frame_check.py" content "$f" \
          && { [ "$island" = 0 ] || python3 "$ROOT/Tools/island_check.py" "$f"; } \
          && burst+=("$f")
      done
      burst+=("$b")
      mkdir -p "$(dirname "$out")"
      python3 "$ROOT/Tools/frame_check.py" pick "$out.tmp.png" "${burst[@]}"
      mv -f "$out.tmp.png" "$out"; rm -f "$a" "${burst[@]}" "${TMPDIR:-/tmp}"/.zap-burst-$$-*.png
      cap_verify_statusbar "$out" || { echo "  ✗ $(basename "$out") — status bar leak" >&2; return 1; }
      return 0
    fi
    mv -f "$b" "$a"; n=$((n + 1))
  done
  rm -f "$a" "$b"
  echo "  ✗ $(basename "$out") never settled (blank, animating, or island mid-flight)" >&2
  return 1
}

capture_app_scenes() {  # udid key locale
  local udid="$1" key="$2" loc="$3" slug route
  local dir="$OUT/$key/$loc"
  [ -n "${ONLY_SCENES:-}" ] || rm -rf "$dir"
  mkdir -p "$dir"
  export CAP_EXTRA_LAUNCH_ARGS="$(cap_locale_args "$loc")"
  [ "$loc" = "en-US" ] && export CAP_EXTRA_LAUNCH_ARGS="-AppleLanguages (en) -AppleLocale en_US"
  xcrun simctl terminate "$udid" com.apple.MobileSMS >/dev/null 2>&1 || true
  # The OCR guard knows English status-bar text only; the iPad bar spells out
  # the localized weekday/date, which it rejects. Those frames are checked by
  # eye on the contact sheet instead.
  if [ "$key" = "ipad-13" ] && [ "$loc" != "en-US" ]; then export CAP_STATUSBAR_GUARD=0; else unset CAP_STATUSBAR_GUARD; fi
  # warm-up: the first launch after a language switch is slow
  cap_launch "$udid" "$BUNDLE_ID" menu zapScene; sleep 8
  for sc in "${APP_SCENES[@]}"; do
    IFS='|' read -r slug route <<<"$sc"
    [ -n "${ONLY_SCENES:-}" ] && [[ " $ONLY_SCENES " != *" $slug "* ]] && continue
    local tries=0 max=3 ref="$ROOT/Tools/shot-refs/$key-wordmark.png"
    [ "$slug" = "01-menu" ] && [ -f "$ref" ] && max=10
    until { cap_launch "$udid" "$BUNDLE_ID" "$route" zapScene && stable_shot "$udid" "$dir/$slug.png" 4 \
            && { [ "$slug" != "01-menu" ] || [ ! -f "$ref" ] \
                 || python3 "$ROOT/Tools/frame_check.py" region "$ref" "$dir/$slug.png" $(wordmark_box "$key") \
                 || { echo "  … orb over the wordmark" >&2; false; }; }; }; do
      tries=$((tries + 1)); [ $tries -ge $max ] && { echo "  ✗ $key/$loc/$slug gave up" >&2; return 1; }
      echo "  … retaking $slug ($tries)" >&2
    done
    echo "  → $key/$loc/$slug.png"
  done
  xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  unset CAP_EXTRA_LAUNCH_ARGS CAP_STATUSBAR_GUARD
}

imessage_one() {  # udid key locale slug mode -> 0 when a frame was kept
  local udid="$1" key="$2" loc="$3" slug="$4" mode="$5"
  local log="$WORK/imsg-$key-$loc-$slug.log" out="$OUT/$key/$loc/$slug.png"
  # A still-running extension process keeps its cached defaults and renders
  # the PREVIOUS scene's stub (seen: "answer" showing the challenge drawer,
  # "turn" showing the draw grid). Kill Messages and this sim's extension
  # process so the next activation re-reads the mode. Simulator processes
  # are host processes; the UDID in the path scopes the kill to this sim.
  xcrun simctl terminate "$udid" com.apple.MobileSMS >/dev/null 2>&1 || true
  pkill -9 -f "Devices/$udid/.*ZapMessages\.appex" >/dev/null 2>&1 || true
  sleep 1
  if [ "$mode" = "none" ]; then
    xcrun simctl spawn "$udid" defaults delete "$EXT_BUNDLE" "$STUB_KEY" >/dev/null 2>&1 || true
  else
    xcrun simctl spawn "$udid" defaults write "$EXT_BUNDLE" "$STUB_KEY" -string "$mode"
  fi
  xcodebuild test-without-building -project "$HARNESS_DIR/ZapShotHarness.xcodeproj" \
    -scheme ZapShotHarness -destination "platform=iOS Simulator,id=$udid" \
    -only-testing:ZapShotUITests/IMessageCaptureUITests/testOpenZapInMessages \
    -derivedDataPath "$HARNESS_DD" CODE_SIGNING_ALLOWED=NO >"$log" 2>&1 &
  local testpid=$! waited=0 ok=1
  while [ $waited -lt 150 ] && kill -0 "$testpid" 2>/dev/null; do
    grep -q ZAP-OPENED "$log" 2>/dev/null && break
    sleep 2; waited=$((waited + 2))
  done
  if grep -q ZAP-OPENED "$log" 2>/dev/null; then
    # iPadOS prints the FOREGROUND app's (localized) name in the status bar —
    # here that is Messages, which the guard reads as a leak. Eyeball instead.
    local guard=1; [ "$key" = "imessage-ipad" ] && guard=0
    CAP_STATUSBAR_GUARD=$guard stable_shot "$udid" "$out" 6 && ok=0
  fi
  kill "$testpid" >/dev/null 2>&1 || true; wait "$testpid" 2>/dev/null || true
  return $ok
}

capture_imessage_scenes() {  # udid key locale
  local udid="$1" key="$2" loc="$3" slug mode n
  rm -rf "$OUT/$key/$loc"; mkdir -p "$OUT/$key/$loc"
  xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  for sc in "${IMESSAGE_SCENES[@]}"; do
    IFS='|' read -r slug mode <<<"$sc"
    log "  iMessage $slug ($mode)"
    n=0
    until imessage_one "$udid" "$key" "$loc" "$slug" "$mode"; do
      n=$((n + 1))
      [ $n -ge 3 ] && { echo "  ✗ $key/$loc/$slug — gave up after 3 tries" >&2; return 1; }
      echo "  … retry $n ($key/$loc/$slug)" >&2
    done
    echo "  → $key/$loc/$slug.png"
  done
  xcrun simctl spawn "$udid" defaults delete "$EXT_BUNDLE" "$STUB_KEY" >/dev/null 2>&1 || true
  xcrun simctl terminate "$udid" com.apple.MobileSMS >/dev/null 2>&1 || true
}

mkdir -p "$WORK"
[ "${SKIP_BUILD:-0}" = "1" ] || build_app
[ "${SKIP_IMESSAGE:-0}" = "1" ] || [ "${SKIP_BUILD:-0}" = "1" ] || build_harness

for entry in "${DEVICES[@]}"; do
  IFS='|' read -r dtype name appkey imkey short <<<"$entry"
  [ -n "${ONLY_DEVICES:-}" ] && [[ " $ONLY_DEVICES " != *" $short "* ]] && continue
  udid="$(sim_udid "$name" "$dtype")"
  log "==== $name ($udid)"
  prepare_sim "$udid"
  for loc in $LOCALES; do
    log "[$short] $loc"
    set_system_language "$udid" "$loc"
    [ "${SKIP_APP:-0}" = "1" ] || capture_app_scenes "$udid" "$appkey" "$loc"
    [ "${SKIP_IMESSAGE:-0}" = "1" ] || capture_imessage_scenes "$udid" "$imkey" "$loc"
  done
  # leave the sim in English so the next run starts from a known state
  set_system_language "$udid" en-US
  cap_clear_statusbar "$udid"
  xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
done

# base (en-US) sets = what the .monkr designs embed
for key in iphone-6.9 ipad-13 imessage-iphone imessage-ipad; do
  [ -d "$OUT/$key/en-US" ] || continue
  find "$OUT/$key" -maxdepth 1 -name '*.png' -delete
  cp "$OUT/$key/en-US/"*.png "$OUT/$key/"
done
log "done — raw sets under $OUT/<key>/<locale>/"
