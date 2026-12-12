#!/bin/bash
# Copies the private Miller Suite app registry into the Zap bundle resources.
# The registry lists the owner's apps; it is private and gitignored. Without it Player Won
# fails closed (never unlocks). Sources, first found wins:
#   $MILLER_SUITE_REGISTRY_B64 (Xcode Cloud secret env var), then ../_private/miller-suite-registry.json
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="Zap/Resources/miller-suite-registry.json"
if [ -n "${MILLER_SUITE_REGISTRY_B64:-}" ]; then
    printf '%s' "$MILLER_SUITE_REGISTRY_B64" | base64 --decode > "$DEST"
    echo "→ registry written from MILLER_SUITE_REGISTRY_B64"
elif [ -f "../_private/miller-suite-registry.json" ]; then
    cp "../_private/miller-suite-registry.json" "$DEST"
    echo "→ registry copied from ../_private"
else
    echo "! no Miller Suite registry found: Player Won will fail closed in this build" >&2
fi
