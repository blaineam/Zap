#!/bin/bash
# Regenerate every Game Center badge (4 leaderboards + 12 achievements) as a
# 512×512 PNG into AppStore/gamecenter-images/. Each badge = a distinct SF
# Symbol on the shared Zap storm frame, tinted with an on-theme accent. Re-run
# after editing generate_gc_image.swift; then re-upload the set to App Store
# Connect (Game Center metadata — independent of the app binary).
#
# Theme accents (Shared/Theme.swift): voltYellow FFD400 · voltBlue 1FB6FF ·
# voltPurple BF5AF2 · correct 34C759 · wrong FF375F.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="AppStore/gamecenter-images"
GEN="Tools/generate_gc_image.swift"
mkdir -p "$OUT"

gen() { # id  accentHex  sfsymbol
  echo "  $1  ($3)"
  swift "$GEN" "$OUT/$1.png" "$2" "$3"
}

echo "Leaderboards:"
gen zap.lb.wins        FFD400 trophy.fill
gen zap.lb.soloHigh    1FB6FF scope
gen zap.lb.bigRound    BF5AF2 rectangle.stack.fill
gen zap.lb.luckyStreak 34C759 flame.fill

echo "Achievements:"
gen zap.ach.firstWin       FFD400 sparkles
gen zap.ach.win10          34C759 battery.75percent
gen zap.ach.win25          FF375F exclamationmark.triangle.fill
gen zap.ach.quickDraw      1FB6FF hare.fill
gen zap.ach.highRoller     FFD400 dollarsign.circle.fill
gen zap.ach.liveWire       1FB6FF bolt.horizontal.fill
gen zap.ach.cleanBoard     34C759 square.grid.3x3.fill
gen zap.ach.zapped         FF375F burst.fill
gen zap.ach.comeback       BF5AF2 arrow.uturn.up
gen zap.ach.untouchable    1FB6FF shield.fill
gen zap.ach.categoryMaster BF5AF2 crown.fill
gen zap.ach.brainiac       FF375F brain.head.profile

echo "Done → $OUT"
