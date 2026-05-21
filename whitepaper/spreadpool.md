**SpreadPool Protocol**

EMA-Referenced Relative Performance Bets from a USDC-Collateralised
Parimutuel Vault

Version 2.0.0 --- Working Paper

March 2026

Christian Felde (cfelde@cfelde.com)

1\. Introduction

Investors routinely hold views on the relative performance of two
crypto assets. Will BTC outperform ETH over the next month, or will
ETH close the gap? Expressing this view on-chain today requires either
constructing a manual pairs trade (go long one asset, short the other
across separate protocols, managing collateral and liquidation risk on
each leg) or using centralised exchanges with their counterparty risk.
Both approaches are operationally complex, capital-inefficient, and
inaccessible to most participants.

We propose SpreadPool, a protocol that creates paired spread-bet
tokens from a single USDC-collateralised vault. The mechanism is
simple: a vault holds USDC, an oracle reports the price ratio between
two assets (e.g. BTC/ETH), and a split function divides the vault's
value between two tokens based on that ratio's deviation from its
recent trend. Token A gains when the first asset outperforms relative
to recent history; Token B gains when the second asset outperforms.
The total value of both tokens always equals the vault's USDC
holdings. No borrowing, no lending, no leverage management, no
liquidation.

The split function is bounded: both tokens always retain positive
value regardless of how far the price ratio moves. There are no
solvency boundaries, no liquidation events, and no emergency
mechanisms. The protocol requires no active management beyond reading
an oracle price feed.

Two design choices distinguish SpreadPool from earlier split-vault
approaches. First, the protocol uses an exponential moving average
(EMA) of the log price ratio as the reference point, rather than a
fixed epoch-start value. The normalised ratio $r$ continuously
mean-reverts toward 1, eliminating the need for discrete epoch
boundaries and the associated rollover mechanics, boundary MEV, and
missed-epoch edge cases. The EMA absorbs structural trends between
the two assets, so the bet is about deviations from recent trend
rather than raw performance. Computing the EMA in log space makes the
bet symmetrically fair even when one asset has a structural advantage,
because the trend is already priced into the reference.

Second, participants choose a side: they deposit USDC to mint either
Token A or Token B, not both. The per-token claim on the vault adjusts
based on supply: when more participants pile into one side, that
side's per-token claim is diluted and the other side's is
concentrated. This parimutuel structure creates self-balancing demand
--- the less popular side is always a better deal, attracting
contrarian capital. The vault itself provides primary liquidity
through minting and burning, eliminating the need for AMM liquidity
providers and their associated impermanent loss.

The protocol is implemented as a Uniswap v4 hook. Two pools (Token A
/ USDC and Token B / USDC) share a single hook contract that manages
the vault, the split function, the EMA, and token supplies. The hook
fully intercepts each swap via the BeforeSwapDelta mechanism, routing
it as a vault mint or burn. From the user's perspective, the
interaction is a standard Uniswap swap; the parimutuel vault is the
backend.

Section 2 describes the vault structure and the split function.
Section 3 analyses sensitivity, the role of the exponent parameter $n$,
and payoff characteristics. Section 4 describes the EMA reference
mechanism. Section 5 describes the parimutuel supply dynamics and
self-balancing properties. Section 6 covers minting, burning, and
lifecycle. Section 7 describes the Uniswap v4 implementation.
Section 8 discusses risks and limitations. Section 9 concludes.

2\. Vault Structure and Split Function

2.1 Vault

A vault is created holding $V$ USDC. The vault's dollar value is stable
by construction: it holds only USDC, not the assets being tracked.
The vault does not buy, sell, or hold BTC, ETH, or any other volatile
asset. It is a pure collateral pool backing the spread-bet tokens.

An oracle reports the prices of two tracked assets: $P_1$ (e.g. BTC in
USD) and $P_2$ (e.g. ETH in USD). The protocol computes their price
ratio:

> $\rho = P_1 / P_2$

The protocol maintains an exponential moving average of $\ln(\rho)$,
denoted $EMA_{ln}$. The normalised ratio is:

> $r = \exp(\ln(\rho) - EMA_{ln})$

$r$ oscillates around 1. $r > 1$ means Asset 1 is currently outperforming
its recent trend relative to Asset 2. $r < 1$ means the reverse. The
EMA continuously absorbs structural trends, so $r$ reflects short-term
deviations from the recent relationship between the two assets, not
the cumulative direction. Section 4 describes the EMA mechanism in
detail.

2.2 The Split Function

The vault's total value $V$ is divided between two token classes using a
split function parameterised by an exponent $n$:

> $V_A = V \cdot r^n / (r^n + 1)$
>
> $V_B = V \cdot 1 / (r^n + 1)$

Verification: $V_A + V_B = V \cdot (r^n + 1) / (r^n + 1) = V$. The
vault is fully collateralised by construction for any $r$ and any $n$.

Both allocations are always strictly positive: since $r > 0$, both $r^n$
and 1 are positive, so $V_A > 0$ and $V_B > 0$ for all finite $r$. There
is no solvency boundary for either token.

Equivalently, the split function is a logistic sigmoid applied to the
log of $r$:

> $V_A / V = \sigma(n \cdot \ln(r))$

where $\sigma$ is the standard logistic function. This framing makes the
connection to log returns explicit: the protocol applies a sigmoid
with steepness $n$ to the log-space deviation of the price ratio from
its EMA.

2.3 Token Design

The vault mints two token classes with supplies $S_A$ and $S_B$. Unlike
traditional split-vault designs where both tokens are minted in equal
proportion, SpreadPool allows participants to mint either Token A or
Token B independently (Section 5). The supplies $S_A$ and $S_B$ evolve
independently based on demand.

The net asset value (NAV) per token is:

> $NAV_A = V_A / S_A = V \cdot f(r) / S_A$
>
> $NAV_B = V_B / S_B = V \cdot (1 - f(r)) / S_B$

where $f(r) = r^n / (r^n + 1)$ is the Token A fraction of the vault.

At deployment ($r = 1$, $S_A = S_B = V/2$): $NAV_A = NAV_B = 1.0$ USDC
per token.

The NAV of each token depends on two factors: the oracle-driven split
$f(r)$, and the supply $S$ on that side. This dual dependence is the
basis of the parimutuel dynamics described in Section 5.

2.4 Economic Motivation

Token A appeals to anyone who believes Asset 1 will outperform Asset 2
relative to recent trend. Token B appeals to those who hold the
opposite view. The bet is zero-sum within the vault: every dollar
Token A gains, Token B loses.

Because the vault holds USDC rather than the tracked assets, the
tokens provide pure relative-performance exposure. If both assets
rally equally ($\rho$ unchanged), neither token moves. If both assets
fall equally, neither token moves. Only relative performance matters.

The EMA reference makes the bet about surprises --- deviations from
the recent trend --- rather than about the trend itself. If Asset 1
has been structurally outperforming Asset 2, the EMA absorbs that
trend. Token A gains only when Asset 1 outperforms more than recent
history would predict. This makes the bet genuinely two-sided even
when the underlying assets have asymmetric drift, addressing the
fundamental bootstrapping challenge of any two-sided market.

The product is suitable for any pair where relative-performance
opinions are genuinely divided. BTC/ETH is an ideal launch pair given
the persistent, well-informed disagreement in the crypto community on
the relative merits of the two assets.

3\. Sensitivity and the Exponent Parameter

3.1 Token Sensitivity

The elasticity of Token A (percentage change in $V_A$ per percentage
change in $r$) at any point $r$ is:

> $(dV_A / V_A) / (dr / r) = n / (r^n + 1)$

At $r = 1$:

> $\text{elasticity}_A = n / 2$

Token B has the mirror elasticity: $-n/2$ at $r = 1$.

The exponent $n$ directly controls the per-token sensitivity when the
split is centred. Higher $n$ means each token responds more aggressively
to spread movements.

3.2 Choosing $n$

The recommended configuration is $n = 6$, giving each token 3x
sensitivity at $r = 1$: a 1% move in the normalised ratio $r$ produces
approximately a 3% move in each token's value allocation. This
provides meaningful exposure to the spread without requiring the
extreme moves that lower-$n$ configurations would need to generate
interesting returns.

Table 1 shows the effect of $n$ on token sensitivity and payoffs.

*Table 1. Token A return for representative spread moves, at different
values of $n$. Returns are measured as percentage change in the Token A
fraction of the vault from the neutral ($r = 1$) state. Token B returns
are the negative mirror image.*

  ----------- ----------- ----------- ----------- -----------
  **r**       **n = 2**   **n = 4**   **n = 6**   **n = 8**

  0.8         -22.0%      -41.9%      -58.5%      -71.3%

  0.9         -10.5%      -20.8%      -30.6%      -39.8%

  0.95        -5.1%       -10.2%      -15.3%      -20.2%

  1.0         0%          0%          0%          0%

  1.05        +4.9%       +9.7%       +14.5%      +19.3%

  1.1         +9.5%       +18.8%      +27.8%      +36.4%

  1.2         +18.0%      +34.9%      +49.8%      +62.3%

  1.5         +38.5%      +67.0%      +83.9%      +92.5%

  2.0         +60.0%      +88.2%      +96.9%      +99.2%
  ----------- ----------- ----------- ----------- -----------

At $n = 6$, a 5% deviation of $\rho$ from its EMA produces a 14.5% token
return --- responsive but not extreme. A 10% deviation produces 27.8%.

The interaction between $n$ and the EMA half-life determines the
effective product character. A shorter half-life keeps $r$ closer to 1,
so a higher $n$ may be appropriate to maintain meaningful returns. A
longer half-life allows wider $r$ excursions, where a lower $n$ avoids
excessive compression. The recommended starting point is $n = 6$ with a
7-day EMA half-life; empirical calibration across different pair
volatility profiles is a direction for future work.

3.3 Compression at Extremes

The split function is bounded: $V_A$ can never exceed $V$, and $V_B$ can
never reach zero. As $r$ grows large, $V_A$ asymptotically approaches $V$
and the marginal gain per additional spread movement diminishes. This
compression is the structural cost of having no solvency boundary.

The EMA provides the structural solution to compression. Because the
EMA continuously tracks the price ratio, the normalised ratio $r$ is
continuously pulled back toward 1. Unlike fixed-epoch designs where
compression within an epoch is only resolved at the next boundary, the
EMA ensures that sustained moves are gradually absorbed, keeping $r$ in
the responsive central region of the split curve. Simulation with a
7-day half-life shows the split function spends over 96% of the time
within the responsive region ($V_A$ between 20% and 80% of $V$) under
realistic BTC/ETH volatility.

3.4 Zero-Sum Property

For every dollar Token A gains, Token B loses the same dollar. This
follows directly from $V_A + V_B = V$ (constant):

> $dV_A = -dV_B$

The vault creates no value and destroys no value. It is a pure
redistribution mechanism between the two sides of the bet. This
zero-sum property holds continuously --- at every instant, every oracle
update, every mint or burn, the total value of all tokens equals
exactly $V$.

3.5 Path Dependence

The normalised ratio $r = \exp(\ln(\rho) - EMA_{ln})$ is path-dependent: the
EMA state depends on the history of price observations, not just the
current price. Two price paths that arrive at the same current $\rho$ but
with different histories will produce different EMA values and
therefore different $r$ values.

This is a deliberate design choice. The EMA encodes the recent trend,
and the bet is about deviations from that trend. The path dependence
IS the trend-absorption mechanism. If the EMA were replaced by a fixed
reference (as in the epoch-based design), the protocol would need
discrete resets to prevent compression, reintroducing the epoch
boundary problems.

In practice, the path dependence is mild. The EMA is a single stored
value that updates on every interaction. Given the current EMA state
and the current oracle price, the split is fully determined. There is
no hidden state, no compounding decay, and no mechanism-specific cost
from price volatility during the holding period. The "path" that
matters is already summarised in the EMA value, which is transparent
and on-chain.

4\. The EMA Reference Mechanism

4.1 Design Rationale

If the tracked ratio moves strongly in one direction over an extended
period, any fixed-reference split function saturates: the winning
token approaches $V$ and the losing token approaches zero. Previous
designs addressed this with fixed-duration epochs that periodically
reset the reference ratio. This introduces several problems:

- Discrete boundary discontinuities in sensitivity and pricing
- MEV opportunities at epoch boundaries (timing the first
  post-boundary transaction)
- Arbitrary epoch duration choice (why 7 days and not 5 or 10?)
- Edge cases when no transaction occurs for multiple epoch durations
- Cumulative multiplier bookkeeping across epochs
- Cumulative dominance: after many one-sided epochs, the losing
  token approaches zero regardless of epoch resets

The EMA reference replaces all of this with a single continuously
updating value.

4.2 EMA Definition

The protocol maintains an exponential moving average of the log price
ratio $\ln(\rho)$, with a configurable half-life $\lambda$:

> $EMA_{ln,new} = \alpha \cdot \ln(\rho_{now}) + (1 - \alpha) \cdot EMA_{ln,old}$

where the decay factor for a time interval $\delta_t$ is:

> $\alpha = 1 - \exp(-\ln(2) \cdot \delta_t / \lambda)$

The normalised ratio is then:

> $r = \exp(\ln(\rho_{now}) - EMA_{ln})$

Computing the EMA in log space produces a weighted geometric mean as
the reference point. This is the natural choice: the split function
operates on $r^n = \exp(n \cdot \ln(r))$, so measuring deviations in log
space ensures the reference is symmetric. An upward deviation and a
downward deviation of equal magnitude in $\ln(\rho)$ produce equal and
opposite effects on the split, with identical decay rates back to
the neutral point.

The half-life $\lambda$ determines how quickly the reference adapts. With
$\lambda = 7$ days, an observation from 7 days ago carries 50% weight;
from 14 days ago, 25%; from 21 days ago, 12.5%.

The recommended half-life is 7 days. This provides a reference that
adapts to weekly-scale trends while remaining stable enough for
meaningful deviations to develop and persist over trading-relevant
time horizons.

4.3 Continuous Refresh

The EMA update executes on every interaction with the protocol (mint,
burn, or oracle read). The update accounts for the time elapsed since
the last interaction:

> $\alpha = 1 - \exp(-\ln(2) \cdot (t_{now} - t_{last}) / \lambda)$
>
> $EMA_{ln} = \alpha \cdot \ln(\rho_{now}) + (1 - \alpha) \cdot EMA_{ln,old}$
>
> $t_{last} = t_{now}$

This handles irregular interaction intervals naturally. If no
transaction occurs for hours, the next transaction computes a larger
$\alpha$ (more weight on the current observation) and the EMA catches up
appropriately. If transactions are frequent, each update applies a
small $\alpha$. The result is the same regardless of transaction timing.

The normalised ratio is then:

> $r = \exp(\ln(\rho_{now}) - EMA_{ln})$

This $r$ is the input to the split function. It measures the deviation
of the current log price ratio from its exponentially weighted
geometric mean.

4.4 Properties

Trend absorption: When one asset structurally outperforms the other,
$\rho$ trends in one direction. The EMA tracks this trend, keeping $r$
near 1. The split remains centred and responsive indefinitely. There
is no cumulative dominance problem --- sustained outperformance is
absorbed into the reference rather than accumulating in the token
values.

No boundaries: The EMA updates continuously. There are no epoch
boundaries, no rollover transactions, no missed-epoch edge cases, and
no keeper infrastructure needed for correctness.

Fair bets: If Asset 1 has been outperforming Asset 2 by 2% per month,
the EMA reference absorbs this trend. The bet becomes: will Asset 1
outperform more than recent history predicts? Because the EMA operates
in log space, the reference is symmetric by construction: an x%
outperformance by Asset 1 produces the same magnitude of split
deviation (in opposite direction) as an x% outperformance by Asset 2.
This is a genuinely fair, two-sided question regardless of which asset
has the structural advantage.

Tunable time horizon: The half-life controls the effective bet
duration. A shorter half-life (e.g. 3 days) creates a product focused
on daily-scale surprises with tighter $r$ distribution and lower returns
per move. A longer half-life (e.g. 14 days) allows wider deviations
and larger returns but increases compression risk. Multiple pools with
different half-lives can coexist on the same pair.

4.5 Log-Space Decomposition

Because the EMA operates on $\ln(\rho)$, the normalised ratio has an exact
decomposition into per-asset deviations. Since
$\ln(\rho) = \ln(P_1) - \ln(P_2)$:

> $\ln(r) = \ln(\rho) - EMA_{ln} = [\ln(P_1) - EMA(\ln(P_1))] - [\ln(P_2) - EMA(\ln(P_2))]$

This is the deviation of Asset 1 from its own log-price trend, minus
the deviation of Asset 2 from its own log-price trend. The split
function captures which asset is currently "running hot" relative to
its own recent trend, compared to the other. This per-asset
decomposition provides a clean intuition for the protocol: each
asset's contribution to the split is its log-return surprise relative
to its own geometric mean.

5\. Parimutuel Supply Dynamics

5.1 Design Rationale

In traditional split-vault designs, a depositor receives both token
classes in proportion to the current split. To gain directional
exposure, the depositor must sell the unwanted token on a secondary
market (AMM), which requires liquidity providers who bear impermanent
loss risk.

SpreadPool replaces this with single-sided minting: a participant
deposits USDC and chooses which token to receive. The vault is the
sole counterparty. This eliminates the need for AMM liquidity
providers for the core mechanism.

The consequence is that token supplies $S_A$ and $S_B$ move independently
based on demand. When more participants bet on one side, that side's
supply grows, diluting the per-token claim. The other side's supply
remains unchanged, concentrating its claim. This is the parimutuel
structure: the crowd sets the odds.

5.2 NAV and the Two-Factor Model

Each token's NAV depends on two factors:

> $NAV_A = V \cdot f(r) / S_A$

Factor 1 (oracle): $f(r)$ determines how the vault's value is split
between the two sides. When $r > 1$, more of $V$ is allocated to Token A.

Factor 2 (crowd): $S_A$ determines how many tokens share the A-side
allocation. When $S_A$ is large relative to $S_B$, each Token A holder
has a smaller claim.

At neutral oracle ($r = 1$, $f(r) = 0.5$):

> $NAV_A = V / (2 \cdot S_A)$
>
> $NAV_B = V / (2 \cdot S_B)$

If $S_A = 2 \cdot S_B$ (twice as many tokens on side A), then
$NAV_A = NAV_B / 2$: each Token A is worth half of each Token B. The
overcrowded side has worse odds. The less popular side has better odds.

5.3 Self-Balancing Incentives

The parimutuel structure creates natural incentives to balance demand:

- When one side is overcrowded, minting on that side offers a poor
  deal (low NAV per USDC deposited). Minting on the other side offers
  a better deal (high NAV per USDC deposited).

- The more lopsided the supply ratio, the stronger the contrarian
  incentive. In the extreme, if $S_A \gg S_B$, Token B's per-token
  claim on $V/2$ becomes very large, making it highly attractive even
  if the bettor is unsure about Asset 2's relative performance.

- Equivalently: betting on the popular side pays less, betting against
  the crowd pays more. This is the same dynamic that governs horse
  racing parimutuel pools and is well understood by participants in
  betting markets.

5.4 Cross-Side Effects

When a participant mints Token A (depositing $D$ USDC):

- $V$ increases by $D$ (the vault grows).
- $S_A$ increases (new tokens minted).
- $NAV_A$ decreases (the A side is diluted, since new tokens share a
  proportionally smaller increase in $V_A$).
- $NAV_B$ increases ($V$ grew but $S_B$ did not, so existing Token B
  holders benefit).

The reverse holds for burning: when Token A is burned, remaining
Token A holders benefit (less dilution) while Token B holders lose
(the pool shrinks).

These cross-side effects are the mechanism through which the odds
adjust. They are proportional to the mint/burn size relative to the
vault: in a large pool, each individual mint has negligible impact. In
a small pool, the effects are significant --- which is precisely when
the odds need to adjust most aggressively to attract the other side.

5.5 Comparison to Traditional Parimutuel

A traditional parimutuel pool (e.g. horse racing) has a discrete
settlement event: the race ends, the winner is declared, and the pool
is distributed. SpreadPool differs in that:

- Settlement is continuous: the oracle continuously reveals which side
  is winning. There is no single resolution event.

- Entry and exit are continuous: participants mint and burn at any
  time at current NAV.

- The outcome is non-binary: the split function provides a continuous
  range of payoffs (not winner-take-all), with the magnitude depending
  on how far $r$ deviates from 1.

The EMA half-life provides a soft analogue of the race duration. When
the oracle moves in one direction, Token A gains. But the EMA
gradually absorbs the move, pulling $r$ back toward 1. The effective
"bet duration" is the time window over which a correct directional
call produces gains before the EMA catches up. Active traders capture
value by entering before a move and exiting before the EMA absorbs it.

6\. Minting, Burning, and Lifecycle

6.1 Minting (Entering a Position)

A participant deposits $D$ USDC and receives tokens on a chosen side.
The mint price is the post-mint NAV, ensuring the new participant
pays a price that reflects the impact of their own deposit:

> $d_A = D \cdot S_A / ((V + D) \cdot f(r) - D)$

The protocol updates state:

- $V = V + D$
- $S_A = S_A + d_A$

The post-mint NAV equals $D / d_A$ by construction. This prevents
immediate dilution of the minter's position and bounds the maximum
single-mint size: $D$ must be less than $V \cdot f(r) / (1 - f(r))$ for
Token A, or $V \cdot (1 - f(r)) / f(r)$ for Token B. At the neutral point
($r = 1$), the maximum single deposit is strictly less than the total
vault value $V$.

For Token B, the formula is symmetric:

> $d_B = D \cdot S_B / ((V + D) \cdot (1 - f(r)) - D)$

Before minting, the hook updates the EMA and computes the current $r$
(Section 7).

6.2 Burning (Exiting a Position)

A holder burns $d$ tokens of Token A and receives USDC:

> $USDC_{out} = d \cdot NAV_A = d \cdot V \cdot f(r) / S_A$

The protocol updates state:

- $V = V - USDC_{out}$
- $S_A = S_A - d$

Any holder may burn any amount at any time. There is no lock-up
period, no proportional-burn constraint, and no need to hold both
token classes to exit. Single-sided exit is the default.

6.3 Switching Sides

A participant who holds Token A and wants to switch to Token B can
burn Token A for USDC, then mint Token B with the proceeds. A router
contract can compose these steps atomically in a single transaction
(Section 7.5).

6.4 Perpetual Lifecycle

The protocol has no scheduled termination. The EMA updates
continuously and indefinitely. Holders enter and exit freely at any
time through minting and burning. There is no convergence schedule, no
expiry, no periodic settlement, and no epoch counter. From the user's
perspective, SpreadPool is a perpetual product.

7\. Uniswap v4 Implementation

7.1 Architecture Overview

SpreadPool is implemented as a Uniswap v4 hook that manages the
vault, the split function, the EMA, and the token supplies. Two
Uniswap v4 pools share a single hook contract:

- Pool 1: Token A / USDC
- Pool 2: Token B / USDC

The hook declares the `BEFORE_SWAP_RETURNS_DELTA_FLAG` permission,
enabling it to fully intercept swaps via the BeforeSwapDelta
mechanism. The pools contain no traditional LP positions; all
liquidity comes from the vault's ability to mint and burn tokens at
NAV.

**State variables:**

- $V$: total USDC in the vault
- $EMA_{ln\rho}$: current exponential moving average of $\ln(\rho)$
- $t_{last}$: timestamp of the last EMA update
- $S_A$, $S_B$: total token supplies
- Token A, Token B: custom ERC-20 contracts deployed and owned by the
  hook

7.2 beforeSwap: Full Swap Interception

When a user initiates a swap on either pool, the hook's beforeSwap
callback executes the following:

1. Read $P_1$ and $P_2$ from the oracle. Compute $\rho = P_1 / P_2$. Check
   staleness; revert if either feed is stale.

2. Update the EMA:
   $\delta_t = \text{block.timestamp} - t_{last}$
   $\alpha = 1 - \exp(-\ln(2) \cdot \delta_t / \lambda)$
   $EMA_{ln\rho} = \alpha \cdot \ln(\rho) + (1 - \alpha) \cdot EMA_{ln\rho}$
   $t_{last} = \text{block.timestamp}$

3. Compute $r = \exp(\ln(\rho) - EMA_{ln\rho})$.

4. Determine mint or burn based on swap direction:
   - USDC -> Token X: this is a mint. Compute the token amount using
     post-mint NAV pricing (Section 6.1).
   - Token X -> USDC: this is a burn. Compute USDC payout using
     current NAV (Section 6.2).

5. Claim the user's input tokens via poolManager.mint() (ERC-6909
   internal accounting). This consumes the full amountSpecified.

6. Transfer the output tokens to the user: either mint new Token A/B
   (for USDC-in swaps) or transfer USDC from the vault (for
   token-in swaps).

7. Return BeforeSwapDelta with deltaSpecified equal to the full input
   amount, causing amountToSwap to reach Pool.swap as zero. The
   pool's AMM math short-circuits and returns zero deltas. The hook
   has handled the entire swap.

**afterSwap:** Emit event with $r$, $EMA_{ln\rho}$, $NAV_A$, $NAV_B$, $V$, $S_A$,
$S_B$ for off-chain monitoring and indexing.

7.3 Oracle Design

The hook derives $\rho$ from two Chainlink price feeds (Asset 1/USD and
Asset 2/USD). Safeguards include:

- Staleness threshold: 3,600 seconds per feed. If either feed is
  stale, the hook reverts all swaps until a fresh reading is
  available.

- Deviation check: a 25% move in $\rho$ from the previous reading
  triggers a pause, protecting against oracle manipulation. The
  threshold is calibrated to be well above the largest single-block
  $\rho$ moves observed for major pairs while catching anomalous
  readings.

- Secondary oracle fallback: Pyth Network price feeds for each asset.
  If the primary Chainlink feed is stale, the hook reads from Pyth
  and uses the more conservative ratio (the one closer to the
  previous reading). This provides genuine oracle redundancy through
  an independent price infrastructure.

The EMA provides an additional layer of oracle manipulation
resistance. A single manipulated reading only partially affects the
EMA value, reducing the attacker's ability to move the split function
with a single observation. The impact of a manipulated reading decays
exponentially over subsequent updates.

7.4 Token Contracts

Token A and Token B are standard ERC-20 contracts deployed by the
hook at initialisation. The hook holds exclusive mint and burn
authority. Tokens are freely transferable, composable with other DeFi
protocols, and can trade on secondary markets.

Because the vault provides primary liquidity through minting and
burning at NAV, secondary market prices are anchored: any significant
deviation from NAV creates an arbitrage opportunity (buy on the
secondary market and burn at the vault, or mint at the vault and sell
on the secondary market).

7.5 Router Composition

A router contract enables atomic side-switching. To switch from
Token A to Token B:

1. Router burns the user's Token A on Pool 1, receiving USDC.
2. Router mints Token B on Pool 2 with the received USDC.
3. User receives Token B.

Both steps execute within a single transaction via Uniswap v4's flash
accounting. The user faces no intermediate exposure. The router is a
stateless helper with no privileged access.

7.6 Gas Efficiency

Normal operation (mint or burn): two oracle reads, one $\ln()$ call
(computing $\ln(\rho)$), one exponentiation (computing
$\exp(-\ln(2) \cdot \delta_t / \lambda)$ for the EMA update), one
exponentiation (computing $r = \exp(\ln(\rho) - EMA_{ln\rho})$), one
exponentiation ($r^n$, computed via repeated squaring for integer $n$),
and the mint/burn state updates. The additional $\exp()$ for the
log-space EMA adds approximately 200 gas. Estimated overhead for a
typical swap: 25,000--35,000 gas.

Storage: five primary state variables ($V$, $EMA_{ln\rho}$, $t_{last}$, $S_A$,
$S_B$). No per-position storage, no epoch counters, no cumulative
multipliers. The state footprint is smaller than the epoch-based
design.

8\. Risks and Limitations

8.1 Oracle Risk

The protocol depends entirely on the oracle for the split computation.
Oracle manipulation could cause the split to favour one side
incorrectly, allowing an attacker to buy the favoured token cheaply
and drain value from the other side.

The vault holds only USDC, so there is no natural arbitrage mechanism
based on underlying asset holdings to correct oracle errors. The
oracle is the sole source of truth for the split. This makes oracle
integrity more critical than in protocols that hold the underlying
assets.

Mitigations include dual-oracle redundancy (Chainlink primary, Pyth
fallback), deviation bounds, staleness checks (Section 7.3), and the
EMA's inherent smoothing of individual manipulated readings.
Governance may additionally impose a maximum single-transaction
position size to limit the damage from a single manipulated oracle
reading.

8.2 USDC Risk

The vault holds USDC as its sole asset. USDC depegging, blacklisting,
or issuer default would affect all token holders equally. The protocol
does not hedge USDC risk. Users who view USDC as a significant risk
should size their positions accordingly.

The protocol could be adapted to use alternative stablecoin collateral
(DAI, USDS, etc.) or a basket of stablecoins to diversify issuer
risk. This is a deployment-time configuration choice that does not
affect the core mechanism.

8.3 Front-Running and MEV

The parimutuel structure creates a front-running vector: an attacker
who observes a large pending mint on one side can mint on the opposite
side first, capturing the cross-side NAV boost when the large mint
executes, then burning for a profit. This is a sandwich attack on the
cross-side effect.

The magnitude of this attack scales with the mint size relative to the
pool. For mature pools ($V$ > \$10M), a typical mint produces basis-point
cross-side effects, making the attack economically insignificant. For
small pools during bootstrapping, the effects are larger.

The recommended mitigation is transaction privacy: private mempools
(Flashbots Protect or similar) prevent attackers from observing
pending transactions. This is a standard, well-understood defence that
requires no protocol-level changes. Additional mitigations include
maximum single-mint size limits and the post-mint NAV pricing
(Section 6.1), which reduces the minter's immediate loss from their
own impact.

8.4 EMA Initialisation

At deployment, the EMA has no history. The initial $EMA_{ln\rho}$ is set
to $\ln(\rho_0)$, the log of the oracle ratio at deployment time, and the
normalised ratio starts at $r = 1$. During the early period
(approximately 2--3 half-lives), the EMA is more sensitive to
individual price movements than it will be at steady state.
Participants should be aware that the first few weeks of operation
have somewhat different dynamics than the long-run steady state.

8.5 Path Dependence

The EMA is path-dependent: the same current $\rho$ can produce different
$r$ values depending on the price history. This means two participants
who enter at the same $\rho$ but at different times (with different EMA
states) face different splits. This is inherent to the trend-following
reference and is the mechanism through which the protocol absorbs
structural trends. The path dependence is transparent --- the EMA
value is on-chain and observable by all participants.

8.6 Smart Contract Risk

Bugs in the hook logic, the exponentiation arithmetic, or the EMA
computation could result in incorrect pricing or incorrect NAV
computation. The exponentiation $r^n$ for large $n$ and extreme $r$ values
requires careful fixed-point arithmetic to avoid overflow or precision
loss. The EMA update involves computing $\ln(\rho)$ and
$\exp(-\ln(2) \cdot \delta_t / \lambda)$, and the normalised ratio requires
$\exp(\ln(\rho) - EMA_{ln\rho})$; all must be implemented with sufficient
precision for small and large input values. All arithmetic should use
high-precision fixed-point representation (e.g. WAD-denominated with
18 decimal places) and be formally verified. Independent audits are a
prerequisite for deployment.

8.7 Demand Imbalance

While the parimutuel structure creates self-balancing incentives, it
does not guarantee balanced demand. In extreme scenarios where
sentiment is overwhelmingly one-directional, one token may have very
few holders. The contrarian incentive (better odds) may not be
sufficient if participants genuinely believe the bet is one-sided.

For pairs where relative performance is strongly consensus-driven
(e.g. a clearly dominant asset versus a clearly declining one), the
parimutuel structure may not generate sufficient two-sided demand.
BTC/ETH is an ideal candidate precisely because opinions are
persistently divided.

8.8 Aggregator Discoverability

Uniswap v4 pools that use hooks to fully intercept swaps (with no
traditional LP positions) may not be automatically discovered by
existing DEX aggregators. Standard routing algorithms index pools by
querying on-chain liquidity, and a hook-only pool appears to have
zero liquidity.

Paths to aggregator integration include: UniswapX fillers who learn
to route through the hook; CowSwap solvers built to understand the
hook's pricing; and direct integration by aggregators who add specific
support. The protocol can launch with a dedicated frontend while
aggregator integration develops over time.

9\. Conclusion

We have presented SpreadPool, a protocol that creates paired
spread-bet tokens on the relative performance of two crypto assets
from a single USDC-collateralised parimutuel vault. The key
contributions are:

**Pure spread exposure.** The vault holds USDC, not the tracked
assets. Token values move only with the relative performance of the
two assets, never with their absolute performance. If both assets
rally or fall equally, neither token moves.

**EMA-referenced pricing.** The exponential moving average of the log
price ratio serves as a continuously updating geometric-mean
reference, replacing fixed-duration epochs. Computing the EMA in log
space ensures the reference is symmetric: equal-magnitude deviations
in either direction produce identical split responses and decay rates.
The EMA absorbs structural trends, making the bet about deviations
from recent history rather than raw performance. This eliminates epoch
boundaries, rollover mechanics, boundary MEV, missed-epoch edge
cases, and cumulative dominance --- while keeping the split function
in its responsive region continuously.

**Parimutuel supply dynamics.** Participants choose a side, and the
per-token claim adjusts based on demand. The overcrowded side has
worse odds; the contrarian side has better odds. This creates
self-balancing demand incentives and eliminates the need for AMM
liquidity providers. The vault itself is the market maker.

**Bounded split function.** The parameterised split function
$r^n / (r^n + 1)$ divides the vault's value between the two tokens.
Both tokens always retain positive value; there are no solvency
boundaries, no liquidation events, and no emergency mechanisms. The
exponent $n$ controls sensitivity: at the recommended $n = 6$, each
token has 3x sensitivity to the spread at $r = 1$.

**Zero-sum, fully collateralised.** $V_A + V_B = V$ at all times.
Every dollar gained by one token is lost by the other. Full
collateralisation is maintained by construction, not by monitoring or
intervention.

**Minimal mechanism.** The entire protocol is one split function, one
EMA, and one vault. There are no epoch counters, no cumulative
multipliers, no allocation parameters to adjust, no inventory to
manage, no rebalancing to perform, and no LP positions to maintain.
The vault holds USDC and divides it by a formula.

**Uniswap v4 native.** The protocol is implemented as a v4 hook using
the BeforeSwapDelta mechanism to fully intercept swaps. Two pools
(Token A / USDC and Token B / USDC) share a single hook. Users
interact through standard Uniswap swaps. The hook handles vault
accounting, EMA updates, and token minting/burning transparently.

**Tunable parameters.** The exponent $n$ and the EMA half-life are
deployment-time parameters. Multiple pools with different parameter
combinations can coexist on the same pair, serving participants with
different time horizons and risk appetites --- all sharing the same
oracle infrastructure.

Future work will address: empirical calibration of $n$ and EMA
half-life across different pair volatility profiles; simulation of
parimutuel dynamics under adversarial demand patterns; formal
verification of the fixed-point arithmetic; integration with UniswapX
fillers for aggregator routing; and testnet deployment with live
spread tracking and return measurement.

References

Adams et al. (2024): Uniswap v4 Core. Uniswap Labs.
app.uniswap.org/whitepaper-v4.pdf
