#!/usr/bin/env bash
# Xcode Cloud runs this right before xcodebuild. Gate the build on the
# ZapCore coverage ratchet — the suite is a pure SPM `swift test` on the
# macOS runner, so it needs no simulator runtime.
set -euo pipefail

cd "$CI_PRIMARY_REPOSITORY_PATH"
./scripts/coverage-check.sh
