#!/usr/bin/env bash
set -euo pipefail

# Run the full test suite with verbosity, then print coverage summary.

cd "$(dirname "$0")"

echo "==> Running tests..."
forge test -vv

echo ""
echo "==> Coverage summary:"
# --ir-minimum enables viaIR with minimal optimization to avoid "stack too deep"
# errors in SpreadPoolHook.sol (many local variables in the constructor). Forge
# disables the optimizer for accurate coverage source maps, which triggers the
# stack limit. --ir-minimum resolves this with negligible source-map impact.
forge coverage --report summary --ir-minimum 2>&1 || echo "(coverage requires lcov; install with 'brew install lcov')"
