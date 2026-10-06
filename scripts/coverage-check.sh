#!/usr/bin/env bash
#
# Zap app-logic coverage gate (ratchet).
#
# Runs the hermetic ZapCore unit suite (`swift test --enable-code-coverage --build-path "$BUILD_PATH"`
# — all of Zap's trivia/match/scoring/content logic lives in the ZapCore SPM
# package; the app target is SwiftUI shell + the ZapMessages iMessage
# extension, which both delegate game logic to ZapCore) and FAILS (exit 1)
# if Sources line coverage drops below MIN_COVERAGE. Raise MIN_COVERAGE as
# coverage grows; never lower it.
#
# APP-LOGIC coverage = covered/executable lines over Sources/ZapCore only.
# Exclusions are explicit by design — never silent:
#   - Tests/ sources and the SwiftPM-generated test runner (everything not
#     under Sources/ in the llvm-cov export)
#   - the app target itself (Zap/, Shared/, ZapMessages/): SwiftUI view
#     bodies + extension chrome, not unit-testable logic — tracked as future
#     work, not silently averaged in
# ContentStore.swift's OTA paths (download/SHA-256 verify/cache-write) are
# covered by ContentStoreRefreshTests via a URLProtocol stub session.
# Note: the suite runs on the macOS host toolchain, so any iOS-only-gated
# source would be invisible here (none exist today; revisit if #if os(iOS)
# files appear in ZapCore).
#
# Env:
#   MIN_COVERAGE   gate threshold, integer percent (default: ratchet below)

set -euo pipefail

# SwiftPM build products OUT of the iCloud-synced tree: in-tree .build grows
# resource-fork/Finder-info xattrs that make codesign refuse the test bundle
# ("detritus not allowed") — the same trap as the DerivedData sweep. Kept under
# ~/Library/Caches (not /tmp or $TMPDIR, which are wiped at reboot) so the
# incremental SwiftPM build survives restarts.
CACHE_DIR="${HOME}/Library/Caches/soren"
BUILD_PATH="${CACHE_DIR}/zap-coverage-build"
mkdir -p "$CACHE_DIR"

# ── The ratchet. Only raise, never lower. ──
# Measured 76.9% Sources coverage on 2026-06-11 (after GameSession tests
# lifted that file from 0%); 96.6% on 2026-10-04 after the ContentStore
# refresh / integrity / compatibility / achievement suites.
MIN_COVERAGE="${MIN_COVERAGE:-96}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PKG="$ROOT/ZapCore"

echo "=== Zap (ZapCore) coverage gate (min ${MIN_COVERAGE}%) ==="

cd "$PKG"
LOG="${CACHE_DIR}/zapcore-coverage-$$.log"
if ! swift test --enable-code-coverage --build-path "$BUILD_PATH" > "$LOG" 2>&1; then
    echo "  UNIT TESTS FAILED — log: $LOG"
    tail -30 "$LOG"
    exit 1
fi
echo "  unit suite passed."

COV_JSON="$(swift test --show-codecov-path --build-path "$BUILD_PATH" 2>/dev/null)"
if [ ! -f "$COV_JSON" ]; then
    echo "  coverage JSON not found at: $COV_JSON"
    exit 1
fi

python3 - "$MIN_COVERAGE" "$COV_JSON" << 'PYEOF'
import json, sys
min_cov = float(sys.argv[1])
d = json.load(open(sys.argv[2]))
files = [f for f in d["data"][0]["files"] if "/Sources/" in f["filename"]]
cov = sum(f["summary"]["lines"]["covered"] for f in files)
ex = sum(f["summary"]["lines"]["count"] for f in files)
pct = 100.0 * cov / ex if ex else 0.0
print(f"  Sources line coverage: {pct:.2f}% ({cov}/{ex} lines, {len(files)} files)")
if pct < min_cov:
    print(f"  FAIL: below MIN_COVERAGE={min_cov:.0f}%")
    worst = sorted(files, key=lambda f: f["summary"]["lines"]["percent"])[:8]
    for f in worst:
        print(f"    {f['summary']['lines']['percent']:5.1f}%  {f['filename'].rsplit('/',1)[-1]}")
    sys.exit(1)
print(f"  OK: >= MIN_COVERAGE={min_cov:.0f}%")
PYEOF

rm -f "$LOG"
echo "=== coverage gate passed ==="
