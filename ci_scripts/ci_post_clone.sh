#!/usr/bin/env bash
# Xcode Cloud runs this after checking out the repo and before the build
# step. We generate the .xcodeproj with xcodegen here because the project
# file is gitignored (source-of-truth is project.yml).
#
# Xcode Cloud ships with Homebrew pre-installed on the build macOS runners,
# so we can install xcodegen via brew. The script is run from ci_scripts/.
set -euo pipefail

echo "→ installing xcodegen"
if ! command -v xcodegen >/dev/null 2>&1; then
    brew update
    brew install xcodegen
fi

echo "→ generating Zap.xcodeproj from project.yml"
cd "$CI_PRIMARY_REPOSITORY_PATH"
xcodegen

echo "→ xcodegen done; project tree:"
ls -la Zap.xcodeproj | head -5
