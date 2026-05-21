# SpreadPool (Polarize)

Parimutuel spread-betting protocol implemented as a Uniswap v4 hook.

## Repo layout

```
src/          SpreadPoolHook, SpreadPoolMath, SpreadPoolOracle, SpreadPoolToken
  base/       Custom BaseHook (only declares overridden hooks; all others revert)
  interfaces/ ISpreadPoolHook, ISpreadPoolOracle, IPyth
test/         Forge tests + invariant fuzzing
  helpers/    Test setup, router integration, math helpers
  mocks/      MockChainlinkFeed, MockERC20, MockOracle, MockPyth
script/       Deploy.s.sol (CREATE2 deterministic deploy)
lib/          Pinned dependencies (forge-std, solady, v4-core, v4-periphery)
whitepaper/   Protocol whitepaper (spreadpool.md)
```

## Prerequisites

- [Foundry](https://book.getfoundry.sh/) (`forge` + `cast`)
- Solidity 0.8.26 (managed by Foundry)

## Quickstart

```sh
./setup.sh   # Install pinned dependencies and build
./build.sh   # Compile + lint + size report
./test.sh    # Run tests with coverage summary
```

`via_ir = true` is required — the SpreadPoolHook constructor hits the stack-too-deep limit without it.

## Architecture highlights

- **Custom `BaseHook`** — only declares the 3 hooks SpreadPool overrides; all others revert.
- **ERC-6909 claims model** — collateral held as PoolManager claims, not ERC-20. This enables standard router integration (settlement-order-agnostic).
- **Lazy burns** — token destruction is deferred to the next `beforeSwap`. Effective supply is updated immediately for pricing; `totalSupply()` lags.
- **SpreadPoolMath** — pure math library. `splitFraction(lnR, n)` computes `r^n / (r^n + 1)`.
- **SpreadPoolOracle** — reads Chainlink (primary) + Pyth (fallback), returns `ln(rho)` in WAD.

See the whitepaper (`whitepaper/spreadpool.md`) for the full protocol specification.

## Testnet

A live testnet deployment is available at **[testnet.polarize.fi](https://testnet.polarize.fi/)**.

## License

See [LICENSE](./LICENSE).
