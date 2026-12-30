#!/usr/bin/env bash
# Xcode Cloud runs this after checking out the repo and before the build
# step. We generate the .xcodeproj with xcodegen here because the project
# file is gitignored (source-of-truth is project.yml).
#
# Xcode Cloud ships with Homebrew pre-installed on the build macOS runners,
# so we can install xcodegen via brew. The script is run from ci_scripts/.
set -euo pipefail

# Stop at once when this version is already on sale (shared guard, pinned). Goes on if it can't be fetched.
if guard=$(curl -fsSL --max-time 20 https://raw.githubusercontent.com/blaineam/ark/269cfb610acf7041a0ebe5f9124fed78f88bf99e/ci/xcc-version-guard.sh); then
  bash -c "$guard" xcc-version-guard "${CI_PRIMARY_REPOSITORY_PATH:-.}" || exit 1
fi

# ---- docs-only guard ------------------------------------------------------
# Mirrors the workflow's Files-and-Folders start condition in App Store Connect
# (that filter is the real gate; this is belt-and-braces for what it misses).
# If EVERY file changed in this commit is docs / screenshots / store metadata,
# there is nothing to build.
#
# NOTE: exiting non-zero is the ONLY way to stop an Xcode Cloud run early. A run
# that ends with the banner below is a DELIBERATE SKIP, not a broken build.
__REPO="${CI_PRIMARY_REPOSITORY_PATH:-$(pwd)}"
if ( cd "$__REPO" && git rev-parse HEAD~1 >/dev/null 2>&1 ); then
    __CHANGED="$(cd "$__REPO" && git diff --name-only HEAD~1 HEAD || true)"
    __RELEVANT="$(printf '%s\n' "$__CHANGED" | grep -vE '(^|/)(docs|screenshots|appstore|AppStore|Documentation|\.claude)/|\.(md|monkr)$|(^|/)(\.local-ci\.conf|\.local-screenshots\.conf|knox\.config\.mjs|soren\.config\.mjs|changelog\.txt|build\.log)$' || true)"
    if [ -n "$__CHANGED" ] && [ -z "$__RELEVANT" ]; then
        echo "=============================================================="
        echo "  BUILD SKIPPED — this is NOT a failure."
        echo "  Every file in this commit is docs/screenshots/metadata:"
        printf '%s\n' "$__CHANGED" | sed 's/^/    /'
        echo "  Nothing here affects the app binary, so the run stops now"
        echo "  instead of burning compute minutes and uploading a build."
        echo "=============================================================="
        exit 1
    fi
fi
# ---- end docs-only guard --------------------------------------------------

echo "→ installing xcodegen"
if ! command -v xcodegen >/dev/null 2>&1; then
    brew update
    brew install xcodegen
fi

# ---- sibling local packages ------------------------------------------------
# project.yml pins MillerKit as a local path package:
#   packages.MillerKit.path: ../Libraries/MillerKit
# That path exists in the monorepo checkout developers use locally, but Xcode
# Cloud only clones the Zap repo — so xcodegen fails with:
#   Spec validation error: Invalid local package "MillerKit"
#
# Materialize the private MillerKit repo as that sibling path before
# xcodegen. In App Store Connect → Xcode Cloud → Zap workflow, add
# github.com/blaineam/MillerKit as an *Additional Repository* so this clone
# is authenticated (Zap access alone is not enough).
cd "$CI_PRIMARY_REPOSITORY_PATH"
MILLERKIT_PATH="$(cd .. && pwd)/Libraries/MillerKit"
MILLERKIT_URL="${MILLERKIT_GIT_URL:-https://github.com/blaineam/MillerKit.git}"
MILLERKIT_REF="${MILLERKIT_GIT_REF:-main}"
if [ ! -f "$MILLERKIT_PATH/Package.swift" ]; then
    echo "→ cloning MillerKit into $MILLERKIT_PATH (ref: $MILLERKIT_REF)"
    mkdir -p "$(dirname "$MILLERKIT_PATH")"
    rm -rf "$MILLERKIT_PATH"
    if ! git clone --depth 1 --branch "$MILLERKIT_REF" "$MILLERKIT_URL" "$MILLERKIT_PATH"; then
        echo "✗ failed to clone MillerKit from $MILLERKIT_URL"
        echo "  Grant Xcode Cloud access: App Store Connect → Xcode Cloud → this"
        echo "  workflow → Environment → Additional Repositories → add MillerKit."
        echo "  (Zap-only access does not cover sibling private packages.)"
        exit 1
    fi
else
    echo "→ MillerKit already present at $MILLERKIT_PATH"
fi

# TetherKit (cross-play relay client) is a local path package too: ../Tether/swift/TetherKit.
# A clean Xcode Cloud clone has no sibling Tether checkout, so fetch it pinned for reproducible
# builds. Bump the pin deliberately when Zap needs a newer TetherKit.
TETHER_REF="${TETHER_GIT_REF:-aed5599feb1ecf245f0068e6895514286bcea0d4}"
__SIBLINGS="$(cd "${CI_PRIMARY_REPOSITORY_PATH:-$(pwd)}/.." && pwd)"
rm -rf "$__SIBLINGS/Tether"
git clone --quiet "${TETHER_GIT_URL:-https://github.com/blaineam/Tether.git}" "$__SIBLINGS/Tether"
git -C "$__SIBLINGS/Tether" checkout --quiet "$TETHER_REF"
test -f "$__SIBLINGS/Tether/swift/TetherKit/Package.swift" || { echo "✗ TetherKit missing from Tether@$TETHER_REF"; exit 1; }
echo "→ TetherKit ready at $__SIBLINGS/Tether (ref: $TETHER_REF)"

# MillerSuite (Player Won) is a local path package too: ../_shared/MillerSuite.
# It lives in the open-source ark monorepo; fetch just that folder.
SUITE_PATH="$(cd .. && pwd)/_shared/MillerSuite"
SUITE_URL="${MILLERSUITE_GIT_URL:-https://github.com/blaineam/ark.git}"
SUITE_REF="${MILLERSUITE_GIT_REF:-2c9d45b7a39e5b2f4bbf6e4b737370777a8bf3a6}" # pinned: the registry-injection API
if [ ! -f "$SUITE_PATH/Package.swift" ]; then
    echo "→ fetching MillerSuite into $SUITE_PATH (ref: $SUITE_REF)"
    SUITE_TMP="$(mktemp -d)"
    if ! git clone --filter=blob:none --sparse "$SUITE_URL" "$SUITE_TMP"; then
        echo "✗ failed to clone $SUITE_URL (MillerSuite must be pushed there first)"
        exit 1
    fi
    git -C "$SUITE_TMP" checkout -q "$SUITE_REF"
    git -C "$SUITE_TMP" sparse-checkout set MillerSuite
    mkdir -p "$(dirname "$SUITE_PATH")"
    rm -rf "$SUITE_PATH"
    mv "$SUITE_TMP/MillerSuite" "$SUITE_PATH"
else
    echo "→ MillerSuite already present at $SUITE_PATH"
fi
# The private suite registry (the public package no longer lists the apps): supplied as the
# MILLER_SUITE_REGISTRY_B64 Xcode Cloud secret, never committed.
bash "$CI_PRIMARY_REPOSITORY_PATH/scripts/sync-suite-registry.sh" || true
# ---- end sibling local packages --------------------------------------------

echo "→ generating Zap.xcodeproj from project.yml"
cd "$CI_PRIMARY_REPOSITORY_PATH"
xcodegen

echo "→ xcodegen done; project tree:"
ls -la Zap.xcodeproj | head -5
