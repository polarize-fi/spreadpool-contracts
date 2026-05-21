# SpreadPool User Guide

## 1. Introduction

SpreadPool is a parimutuel spread-bet protocol that lets you take a position on the relative performance of two crypto assets. You deposit USDC into a vault and receive either Token A or Token B. Token A gains value when Asset 1 (e.g. BTC) outperforms Asset 2 (e.g. ETH) relative to recent trend. Token B gains when Asset 2 outperforms.

The vault holds only USDC. It does not buy, sell, or hold the tracked assets. The oracle reports their price ratio, and a split function divides the vault's backing between the two token types based on that ratio's deviation from its recent moving average.

### Key properties

- **Fully collateralised.** The total value of all Token A plus all Token B always equals the vault's USDC holdings. There is no fractional reserve and no external dependency for solvency.

- **No liquidations.** Both tokens always retain positive value regardless of how far the price ratio moves. There are no solvency boundaries, margin calls, or forced closures.

- **No borrowing or lending.** You are not taking on debt or counterparty credit risk. Your exposure comes purely from the vault's split mechanics.

- **Built-in leverage through the split function.** The split function uses an exponent parameter `n` that amplifies price ratio movements. With the recommended `n = 6`, each token has approximately 3x sensitivity at the neutral point: a 1% move in the normalised price ratio produces roughly a 3% change in token value allocation. A 5% deviation produces around 14.5%, and a 10% deviation around 27.8%. This amplification is a structural property of the split curve, not a borrowed position. Unlike margin-based leverage, there is no funding rate, no liquidation risk, and no cost to maintain. The leverage is free in the sense that it is built into the token mechanics, but it cuts both ways: losses are amplified by the same factor as gains.

- **Zero-sum.** Every dollar Token A gains comes from Token B, and vice versa. The vault creates no value and destroys no value. It is a pure redistribution mechanism.

- **Self-balancing.** When more participants pile into one side, that side's per-token claim is diluted. The less popular side always offers a better deal per token, attracting contrarian capital.

### What you are betting on

You are betting on whether one asset will outperform the other relative to recent trend. The protocol maintains an exponential moving average (EMA) of the log price ratio as its reference point. If Asset 1 has been structurally outperforming Asset 2, the EMA absorbs that trend. Token A only gains when Asset 1 outperforms *more than recent history would predict*. This makes the bet genuinely two-sided even when the underlying assets have asymmetric drift.

The EMA updates on every interaction with the protocol using a configurable half-life (recommended: 7 days). There are no fixed epochs, no rollover mechanics, and no discrete resets.

---

## 2. Core Concepts

### The Vault

A single vault holds all USDC collateral. The vault's dollar value is stable by construction because it holds only USDC. The total collateral `V` increases when users mint tokens (deposit USDC) and decreases when users burn tokens (withdraw USDC).

### The Split Function

An oracle reports the prices of two tracked assets and computes their ratio `rho = P1 / P2`. The protocol compares this to the EMA reference to get a normalised ratio `r` that oscillates around 1:

- `r > 1` means Asset 1 is currently outperforming its recent trend relative to Asset 2
- `r < 1` means Asset 2 is outperforming

The split function divides the vault using this normalised ratio:

- Token A's share: `f(r) = r^n / (r^n + 1)`
- Token B's share: `1 - f(r) = 1 / (r^n + 1)`

With `n = 6`, the split responds aggressively to deviations from the mean. The table below shows how Token A's allocation changes from its neutral 50% for various values of `r`:

| r    | Token A share | Token A return from neutral |
|------|---------------|-----------------------------|
| 0.90 | 34.7%         | -30.6%                      |
| 0.95 | 42.4%         | -15.3%                      |
| 1.00 | 50.0%         | 0%                          |
| 1.05 | 57.2%         | +14.5%                      |
| 1.10 | 63.9%         | +27.8%                      |
| 1.20 | 74.9%         | +49.8%                      |

Token B returns are the mirror image. The function is bounded: Token A's share can never reach 100% and Token B's can never reach 0%, which is what guarantees both tokens always retain value.

### NAV (Net Asset Value)

The value of your tokens depends on two factors:

1. **The split fraction** — how the vault is divided between sides, driven by the oracle price ratio
2. **The supply on your side** — how many tokens exist on your side

The NAV per token is:

- `NAV_A = V * f(r) / S_A`
- `NAV_B = V * (1 - f(r)) / S_B`

If more people mint Token A, `S_A` grows, diluting each Token A holder's claim. Meanwhile Token B holders benefit from a larger share of the vault being divided among fewer tokens.

### Parimutuel Dynamics

The dual dependence on split fraction and supply creates self-balancing demand. When one side becomes crowded:

- Per-token value on the crowded side decreases (dilution)
- Per-token value on the uncrowded side increases (concentration)
- The uncrowded side becomes a better deal, attracting contrarian capital

This is the parimutuel structure: payouts are determined by the ratio of winners to losers, not by a fixed odds table. There is no counterparty or market maker on the other side of your trade. The vault itself provides all liquidity.

### EMA Reference

The exponential moving average of `ln(rho)` serves as the reference point. It tracks the recent trend in the price ratio so that the bet is about surprises, not the trend itself.

- A 7-day half-life means an observation from 7 days ago carries 50% weight, 14 days ago 25%, 21 days ago 12.5%
- The EMA updates on every mint, burn, or swap interaction
- Sustained moves in one direction are gradually absorbed into the reference, keeping the split in its responsive central region
- There are no epoch boundaries, no rollover events, and no keeper infrastructure needed

---

## 3. How It Works as a Uniswap v4 Hook

SpreadPool is not a standalone contract you call directly. It is implemented as a **Uniswap v4 hook** — a contract that attaches to the Uniswap v4 PoolManager and intercepts swap operations on specific pools.

### Architecture

The hook manages two Uniswap v4 pools:

- **Pool A:** Collateral (USDC) / Token A
- **Pool B:** Collateral (USDC) / Token B

When you execute a swap on either pool, the hook's `beforeSwap` callback fires. The hook **fully intercepts the swap** using Uniswap v4's `BeforeSwapDelta` mechanism. No AMM curve is involved. The hook computes the mint or burn amounts based on the vault's state and returns the exact token flows to the PoolManager.

### What this means in practice

- **Swaps are mints and burns.** Swapping USDC for Token A on Pool A is a mint (deposit USDC, receive Token A). Swapping Token A for USDC is a burn (return Token A, receive USDC). There is no order book or AMM pricing.

- **No LP positions.** The hook blocks all attempts to add or remove liquidity. The vault is the sole liquidity source. You cannot be an LP on these pools.

- **You interact through swap calls**, routed through the standard Uniswap v4 UniversalRouter (or any V4-compatible router). From a transaction perspective, it looks like a Uniswap swap, but the backend is entirely the parimutuel vault.

- **Standard Uniswap routers work.** The hook uses ERC-6909 claims for collateral accounting, making it compatible with any action ordering. No custom router is needed.

---

## 4. Interacting with SpreadPool

### 4.1 Router Compatibility

SpreadPool works with the standard Uniswap v4 **UniversalRouter** and any V4-compatible router. No custom router is needed.

The hook uses ERC-6909 claims (virtual balances on the PoolManager) for collateral accounting. This means it works correctly regardless of whether the router settles input tokens before or after the swap. Both the standard SDK ordering (`SWAP → SETTLE → TAKE`) and pre-settlement ordering (`SETTLE → SWAP → TAKE`) produce identical results.

Before using a router, you must **approve** it to spend your tokens:

- To mint: approve the router to spend your USDC (collateral)
- To burn: approve the router to spend your Token A or Token B
- To switch sides: approve the router to spend the token you are switching from

### 4.2 Setup

All code examples below assume the following variables have been initialised. These are the deployed contract addresses and pool keys for the SpreadPool instance you are interacting with.

```solidity
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IV4Router} from "@uniswap/v4-periphery/src/interfaces/IV4Router.sol";
import {Actions} from "@uniswap/v4-periphery/src/libraries/Actions.sol";
import {ActionConstants} from "@uniswap/v4-periphery/src/libraries/ActionConstants.sol";
import {Plan, Planner} from "@uniswap/v4-periphery/test/shared/Planner.sol";
import {PathKey} from "@uniswap/v4-periphery/src/libraries/PathKey.sol";

import {SpreadPoolHook} from "./src/SpreadPoolHook.sol";

// --- Deployed addresses (from deployment output) ---
SpreadPoolHook hook = SpreadPoolHook(0x...);   // the hook contract
IV4Router router = IV4Router(0x...);            // UniversalRouter or any V4-compatible router
address collateral = 0x...;                     // collateral token (e.g. USDC)

// --- Retrieve tokens and pool parameters from the hook ---
address tokenA = address(hook.TOKEN_A());
address tokenB = address(hook.TOKEN_B());
uint24 fee = 0;                                 // pool fee is irrelevant: hook consumes full
                                                // amountSpecified via BeforeSwapDelta so Pool.swap
                                                // early-returns before the fee math executes. Any
                                                // future SpreadPool fee is applied inside the hook's
                                                // beforeSwap, not via the Uniswap v4 pool fee.
int24 tickSpacing = 1;                          // also irrelevant: Pool.swap early-returns before tick
                                                // iteration. Minimum valid value (TickMath).

// --- Build pool keys (currency0 < currency1 required by Uniswap v4) ---
PoolKey memory poolKeyA;
if (collateral < tokenA) {
    poolKeyA = PoolKey({
        currency0: Currency.wrap(collateral),
        currency1: Currency.wrap(tokenA),
        fee: fee, tickSpacing: tickSpacing,
        hooks: IHooks(address(hook))
    });
} else {
    poolKeyA = PoolKey({
        currency0: Currency.wrap(tokenA),
        currency1: Currency.wrap(collateral),
        fee: fee, tickSpacing: tickSpacing,
        hooks: IHooks(address(hook))
    });
}
// poolKeyB is constructed the same way using tokenB instead of tokenA.

// --- Approve the router to spend your tokens ---
IERC20(collateral).approve(address(router), type(uint256).max);
IERC20(tokenA).approve(address(router), type(uint256).max);
IERC20(tokenB).approve(address(router), type(uint256).max);
```

### 4.3 Minting (Depositing USDC to Receive Tokens)

Minting is the act of depositing USDC into the vault and receiving Token A or Token B. You execute this as a swap on the appropriate pool, sending USDC as input.

**Exact-input mint** (specify how much USDC to deposit):

```solidity
bool collateralIsCurrency0 = hook.COLLATERAL_IS_CURRENCY0_A();
Currency inputCcy = collateralIsCurrency0 ? poolKeyA.currency0 : poolKeyA.currency1;
Currency outputCcy = collateralIsCurrency0 ? poolKeyA.currency1 : poolKeyA.currency0;

// Build action plan: swap 1000 USDC for Token A
Plan memory plan = Planner.init();
plan = plan.add(
    Actions.SWAP_EXACT_IN_SINGLE,
    abi.encode(
        IV4Router.ExactInputSingleParams({
            poolKey: poolKeyA,
            zeroForOne: collateralIsCurrency0,   // send collateral in, receive tokens out
            amountIn: 1000e6,                     // USDC amount in native decimals
            amountOutMinimum: 0,                  // set a minimum for slippage protection
            hookData: bytes("")
        })
    )
);
router.executeActions(plan.finalizeSwap(inputCcy, outputCcy, ActionConstants.MSG_SENDER));
```

**Exact-output mint** (specify how many tokens you want to receive):

```solidity
plan = plan.add(
    Actions.SWAP_EXACT_OUT_SINGLE,
    abi.encode(
        IV4Router.ExactOutputSingleParams({
            poolKey: poolKeyA,
            zeroForOne: collateralIsCurrency0,
            amountOut: 500e18,                    // token amount in WAD (18 decimals)
            amountInMaximum: type(uint128).max,   // set a cap for slippage protection
            hookData: bytes("")
        })
    )
);
```

**What determines how many tokens you receive:**

When you mint, the vault state updates to include your deposit before computing your token amount. Your tokens are priced at the post-deposit NAV. This means larger deposits receive slightly fewer tokens per USDC than smaller deposits at the same vault state, reflecting the impact of your own deposit on the split.

### 4.4 Burning (Redeeming Tokens for USDC)

Burning is the reverse: you return tokens to the vault and receive USDC. You execute this as a swap in the opposite direction to minting.

**Exact-input burn** (specify how many tokens to return):

```solidity
bool collateralIsCurrency0 = hook.COLLATERAL_IS_CURRENCY0_A();
// For burn: token is input, collateral is output
Currency inputCcy = collateralIsCurrency0 ? poolKeyA.currency1 : poolKeyA.currency0;
Currency outputCcy = collateralIsCurrency0 ? poolKeyA.currency0 : poolKeyA.currency1;

Plan memory plan = Planner.init();
plan = plan.add(
    Actions.SWAP_EXACT_IN_SINGLE,
    abi.encode(
        IV4Router.ExactInputSingleParams({
            poolKey: poolKeyA,
            zeroForOne: !collateralIsCurrency0,  // send token, receive collateral
            amountIn: 500e18,                     // token amount in WAD (18 decimals)
            amountOutMinimum: 0,                  // set a minimum for slippage protection
            hookData: bytes("")
        })
    )
);
router.executeActions(plan.finalizeSwap(inputCcy, outputCcy, ActionConstants.MSG_SENDER));
```

The USDC you receive is determined by your tokens' share of the vault at the time of the burn: `collateral = tokenAmount * V * f(r) / S` (for side A).

### 4.5 Switching Sides

Switching from Token A to Token B (or vice versa) is a two-hop swap routed through the collateral. The collateral flows internally through the PoolManager's delta accounting and is never exposed to you as the caller.

```solidity
Currency tokenACcy = Currency.wrap(address(tokenA));
Currency tokenBCcy = Currency.wrap(address(tokenB));

// Two-hop path: Token A → Collateral → Token B
PathKey[] memory path = new PathKey[](2);
path[0] = PathKey({
    intermediateCurrency: Currency.wrap(address(collateral)),
    fee: FEE,
    tickSpacing: TICK_SPACING,
    hooks: IHooks(address(hook)),
    hookData: bytes("")
});
path[1] = PathKey({
    intermediateCurrency: tokenBCcy,
    fee: FEE,
    tickSpacing: TICK_SPACING,
    hooks: IHooks(address(hook)),
    hookData: bytes("")
});

Plan memory plan = Planner.init();
plan = plan.add(
    Actions.SWAP_EXACT_IN,
    abi.encode(
        IV4Router.ExactInputParams({
            currencyIn: tokenACcy,
            path: path,
            amountIn: 100_000e18,                // Token A amount to switch
            amountOutMinimum: 0                   // set a minimum for slippage protection
        })
    )
);
router.executeActions(plan.finalizeSwap(tokenACcy, tokenBCcy, ActionConstants.MSG_SENDER));
```

The operation is atomic: either both the burn and mint succeed, or neither does. Within a single transaction, both hops read the same oracle value and use the same EMA, so the result is identical to a hypothetical atomic switch function.

---

## 5. Understanding Your Position

### Reading vault state

The hook exposes a view function to query the current vault state:

```solidity
(uint256 V, uint256 sA, uint256 sB, int256 emaLnRho, uint256 tLast, bool paused)
    = hook.getVaultState();
```

- `V` — total USDC collateral in the vault (WAD scale, 18 decimals)
- `sA` — total supply of Token A (WAD scale)
- `sB` — total supply of Token B (WAD scale)
- `emaLnRho` — current EMA of ln(price ratio) (WAD scale, signed)
- `tLast` — timestamp of the last EMA update
- `paused` — whether the vault is paused

### Checking NAV per token

```solidity
uint256 navA = hook.getNavA();  // USDC value per Token A, WAD scale
uint256 navB = hook.getNavB();  // USDC value per Token B, WAD scale
```

These use the last computed split fraction. The NAV updates whenever someone interacts with the vault (which triggers an oracle read and EMA update).

### What moves your token's value

Your token's NAV changes when:

1. **The price ratio moves.** If you hold Token A and Asset 1 outperforms Asset 2 relative to the EMA, the split fraction shifts in your favour and your NAV increases.

2. **Supply changes on your side.** If others mint on your side, your per-token claim is diluted. If others burn on your side, your per-token claim is concentrated.

3. **Supply changes on the other side.** When someone mints on the opposite side, they add USDC to the vault, increasing the total `V`. Your side's allocation `V * f(r)` grows proportionally, increasing your NAV.

### Monitoring events

Every mint and burn emits a `SwapExecuted` event with the full vault state:

```solidity
event SwapExecuted(
    PoolId indexed poolId,
    address indexed sender,
    bool isMint,
    bool isSideA,
    uint256 collateralAmount,
    uint256 tokenAmount,
    uint256 V,
    uint256 sA,
    uint256 sB,
    uint256 fR,
    int256 emaLnRho
);
```

You can index these events to track vault state changes, your position value, and overall protocol activity.

---

## 6. Risks and Considerations

- **Zero-sum.** Your gains come from the other side's losses. If the price ratio does not move in your favour (relative to the EMA), you lose value.

- **Amplified moves.** The split function's exponent (`n = 6`) amplifies price ratio deviations by approximately 3x near the neutral point. This works against you on the losing side just as much as it works for you on the winning side.

- **NAV dilution.** If many participants crowd your side, your per-token claim is diluted. You may hold a winning position in terms of the split but still see reduced returns due to supply imbalance.

- **Oracle dependency.** The protocol relies on Chainlink (primary) and Pyth (fallback) price feeds. Staleness checks and deviation thresholds are enforced, but oracle manipulation or extended downtime could affect the protocol. If both oracle sources are stale, swaps will revert.

- **EMA lag.** The EMA absorbs trends with a half-life delay. During sudden, large moves, the EMA may lag the actual price ratio, temporarily amplifying the split beyond what steady-state conditions would produce.

- **Emergency pause.** The vault owner can pause the contract, preventing all mints and burns. This is a safety mechanism but means your tokens may be temporarily illiquid during a pause.

- **Smart contract risk.** The protocol is implemented as a Uniswap v4 hook and interacts with the PoolManager, oracle contracts, and ERC-20 token contracts. Bugs in any of these components could result in loss of funds.

- **Compression at extremes.** As the split approaches its bounds, marginal gains diminish. A move from 90% to 95% allocation produces less return than a move from 50% to 55%. The EMA mitigates this by pulling the split back toward the centre over time.
