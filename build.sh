#!/usr/bin/env bash
set -euo pipefail

# Compile contracts, run lints, and report sizes.

cd "$(dirname "$0")"

echo "==> Compiling..."
forge build

echo ""
echo "==> Linting..."
forge lint

# forge lint's screaming-snake-case-immutable rule does not reliably catch all
# violations (e.g. single-character names), so we supplement with a grep check.
violations=$(grep -rn '\bimmutable [a-z]' src/ --include='*.sol' | grep -v '^\s*//' || true)

if [ -n "$violations" ]; then
    echo ""
    echo "ERROR: Immutable variables must use SCREAMING_CASE:"
    echo "$violations"
    exit 1
fi

echo ""
echo "==> Contract sizes:"
forge build --sizes 2>&1 | grep -E "SpreadPool|Deploy" || true
