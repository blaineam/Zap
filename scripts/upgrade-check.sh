#!/usr/bin/env bash
# The new build must open over what the build before the paywall change left behind.
set -euo pipefail
base=d6c3b41dcfbfa668ff9e8cd15ba66744fecaf881
app="$(cd "$(dirname "$0")/.." && pwd)"
old="$app/../Zap-old"
git -C "$app" fetch -q --depth 1 origin "$base"
rm -rf "$old"; mkdir -p "$old"; git -C "$app" archive "$base" | tar -x -C "$old"
dd="$(mktemp -d)"
sim="$(xcrun simctl create "Upgrade $$" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro)"
trap 'xcrun simctl shutdown "$sim" >/dev/null 2>&1 || true; xcrun simctl delete "$sim" || true; rm -rf "$dd" "$old"' EXIT
xcrun simctl bootstatus "$sim" -b >/dev/null
build() { (cd "$1" && xcodegen generate -q && xcodebuild build -quiet -project Zap.xcodeproj -scheme Zap -destination "platform=iOS Simulator,id=$sim" -derivedDataPath "$2" CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=); }
build "$old" "$dd/old"
build "$app" "$dd/new"
id=com.blainemiller.zap
xcrun simctl install "$sim" "$dd/old/Build/Products/Debug-iphonesimulator/Zap.app"
xcrun simctl launch "$sim" "$id"; sleep 15; xcrun simctl terminate "$sim" "$id"
xcrun simctl install "$sim" "$dd/new/Build/Products/Debug-iphonesimulator/Zap.app"
xcrun simctl launch "$sim" "$id"; sleep 20
xcrun simctl spawn "$sim" launchctl list | grep "$id" >/dev/null || { echo "the new build did not stay running over the old data"; exit 1; }
echo "opened over the old data"
