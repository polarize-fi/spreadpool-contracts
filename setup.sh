#!/usr/bin/env bash
set -euo pipefail

# Install Foundry dependencies at pinned versions and build the project.

cd "$(dirname "$0")"

echo "==> Cleaning lib/..."
rm -rf lib

echo "==> Installing dependencies..."
forge install \
  Uniswap/v4-core@d153b048868a60c2403a3ef5b2301bb247884d46 \
  Uniswap/v4-periphery@686f621d9b675fc78bf02781f59ec1ad36921706 \
  Vectorized/solady@v0.1.26 \
  foundry-rs/forge-std@v1.15.0 \
  --no-git --shallow

echo "==> Building..."
forge build

echo "==> Done."
