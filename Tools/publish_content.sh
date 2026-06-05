#!/usr/bin/env bash
#
# Rebuild the Zap content packs and publish them to the portfolio so the app's
# OTA picks them up. Auto-bumps the manifest version (every content change must
# bump it, or clients won't re-download).
#
# Moderation workflow:
#   1. Edit content/<category>.json (curated sources) — to drop/fix a question,
#      bump that file's "version" so OTA clients refresh that pack too.
#      (The raw OpenTDB mirror lives in opentdb-mirror/ for reference.)
#   2. ./Tools/publish_content.sh
#   3. Commit + push BOTH repos (it prints the exact commands).
#
# Override the portfolio path with ZAP_PORTFOLIO=/path ./Tools/publish_content.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PORTFOLIO="${ZAP_PORTFOLIO:-$HOME/Documents/scripts/blaineam.github.io}"
DEST="$PORTFOLIO/apps/zap/content"

[ -d "$PORTFOLIO" ] || { echo "✗ portfolio not found at $PORTFOLIO (set ZAP_PORTFOLIO)"; exit 1; }

CUR=$(python3 -c "import json;print(json.load(open('content/manifest.json'))['version'])" 2>/dev/null || echo 0)
NEXT=$((CUR + 1))
echo "▶ building content (manifest v$CUR → v$NEXT)"
node Tools/build_content.mjs --manifest-version "$NEXT"

echo "▶ publishing → $DEST"
mkdir -p "$DEST/mirror"
cp content/*.pack.json "$DEST/"
cp content/manifest.json "$DEST/"
cp -R opentdb-mirror/. "$DEST/mirror/"

echo ""
echo "✓ published manifest v$NEXT. Commit + push BOTH repos:"
echo "    git -C \"$ROOT\" add content ZapCore/Sources/ZapCore/Content/bundled Zap/Resources/content && git -C \"$ROOT\" commit -m 'content update' && git -C \"$ROOT\" push"
echo "    git -C \"$PORTFOLIO\" add apps/zap/content && git -C \"$PORTFOLIO\" commit -m 'Zap OTA content update' && git -C \"$PORTFOLIO\" push"
echo ""
echo "Note: the new bundled copy ships only in the NEXT app build; existing"
echo "installs get the update over the air from the published manifest."
