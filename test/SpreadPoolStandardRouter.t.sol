// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";
import {SafeCastLib} from "solady/utils/SafeCastLib.sol";

import {IV4Router} from "@uniswap/v4-periphery/src/interfaces/IV4Router.sol";
import {Actions} from "@uniswap/v4-periphery/src/libraries/Actions.sol";
import {ActionConstants} from "@uniswap/v4-periphery/src/libraries/ActionConstants.sol";

import {Plan, Planner} from "@uniswap/v4-periphery/test/shared/Planner.sol";
import {PathKey} from "@uniswap/v4-periphery/src/libraries/PathKey.sol";

import {TestSetup} from "./helpers/TestSetup.sol";

/// @title SpreadPoolStandardRouterTest
/// @notice Phase 2 tests: verify the ERC-6909 refactored hook works with the standard
///         V4Router using the default SWAP → SETTLE_ALL → TAKE_ALL action ordering.
contract SpreadPoolStandardRouterTest is TestSetup {
    using FixedPointMathLib for uint256;

    uint256 constant WAD = 1e18;

    // ---------------------------------------------------------------
    // Helpers: build standard action plans
    // ---------------------------------------------------------------

    /// @dev Build a standard SWAP_EXACT_IN_SINGLE → SETTLE_ALL → TAKE_ALL plan for mint.
    function _buildMintPlan(PoolKey memory key, bool collateralIsCurrency0, uint128 collateralAmount)
        internal
        pure
        returns (bytes memory)
    {
        Currency inputCcy = collateralIsCurrency0 ? key.currency0 : key.currency1;
        Currency outputCcy = collateralIsCurrency0 ? key.currency1 : key.currency0;

        Plan memory plan = Planner.init();
        plan = plan.add(
            Actions.SWAP_EXACT_IN_SINGLE,
            abi.encode(
                IV4Router.ExactInputSingleParams({
                    poolKey: key,
                    zeroForOne: collateralIsCurrency0,
                    amountIn: collateralAmount,
                    amountOutMinimum: 0,
                    minHopPriceX36: 0,
                    hookData: bytes("")
                })
            )
        );
        return plan.finalizeSwap(inputCcy, outputCcy, ActionConstants.MSG_SENDER);
    }

    /// @dev Build a standard SWAP_EXACT_IN_SINGLE → SETTLE_ALL → TAKE_ALL plan for burn.
    function _buildBurnPlan(PoolKey memory key, bool collateralIsCurrency0, uint128 tokenAmount)
        internal
        pure
        returns (bytes memory)
    {
        // For burn: token is input, collateral is output
        Currency inputCcy = collateralIsCurrency0 ? key.currency1 : key.currency0;
        Currency outputCcy = collateralIsCurrency0 ? key.currency0 : key.currency1;

        Plan memory plan = Planner.init();
        plan = plan.add(
            Actions.SWAP_EXACT_IN_SINGLE,
            abi.encode(
                IV4Router.ExactInputSingleParams({
                    poolKey: key,
                    zeroForOne: !collateralIsCurrency0, // token-in direction
                    amountIn: tokenAmount,
                    amountOutMinimum: 0,
                    minHopPriceX36: 0,
                    hookData: bytes("")
                })
            )
        );
        return plan.finalizeSwap(inputCcy, outputCcy, ActionConstants.MSG_SENDER);
    }

    // ===============================================================
    // Standard SWAP → SETTLE_ALL → TAKE_ALL: Mint
    // ===============================================================

    function test_standardRouter_mintA() public {
        uint256 collateralAmount = 100_000e6;
        collateral.mint(address(this), collateralAmount);

        uint256 tokenABefore = tokenA.balanceOf(address(this));
        uint256 vBefore = hook.V();

        v4Router.executeActions(
            _buildMintPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), SafeCastLib.toUint128(collateralAmount))
        );

        uint256 tokenAAfter = tokenA.balanceOf(address(this));

        assertGt(tokenAAfter, tokenABefore, "should receive tokenA");
        assertEq(hook.V(), vBefore + collateralAmount * COLLATERAL_SCALE, "V should increase by collateral");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    function test_standardRouter_mintB() public {
        uint256 collateralAmount = 100_000e6;
        collateral.mint(address(this), collateralAmount);

        uint256 tokenBBefore = tokenB.balanceOf(address(this));

        v4Router.executeActions(
            _buildMintPlan(poolKeyB, hook.COLLATERAL_IS_CURRENCY0_B(), SafeCastLib.toUint128(collateralAmount))
        );

        assertGt(tokenB.balanceOf(address(this)), tokenBBefore, "should receive tokenB");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    // ===============================================================
    // Standard ordering: Burn
    // ===============================================================

    function test_standardRouter_burnA() public {
        uint128 burnAmount = 100_000e18;
        uint256 collateralBefore = collateral.balanceOf(address(this));
        uint256 vBefore = hook.V();

        v4Router.executeActions(_buildBurnPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), burnAmount));

        assertGt(collateral.balanceOf(address(this)), collateralBefore, "should receive collateral");
        assertLt(hook.V(), vBefore, "V should decrease");
        assertEq(hook.pendingBurnA(), burnAmount, "pendingBurnA should be set");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    function test_standardRouter_burnB() public {
        uint128 burnAmount = 100_000e18;
        uint256 collateralBefore = collateral.balanceOf(address(this));

        v4Router.executeActions(_buildBurnPlan(poolKeyB, hook.COLLATERAL_IS_CURRENCY0_B(), burnAmount));

        assertGt(collateral.balanceOf(address(this)), collateralBefore, "should receive collateral");
        assertEq(hook.pendingBurnB(), burnAmount, "pendingBurnB should be set");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    function test_standardRouter_burnThenMintCleanup() public {
        // Burn via standard router
        uint128 burnAmount = 50_000e18;
        v4Router.executeActions(_buildBurnPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), burnAmount));
        assertEq(hook.pendingBurnA(), burnAmount, "pendingBurnA set after burn");

        // Subsequent mint triggers cleanup
        collateral.mint(address(this), 1e6);
        v4Router.executeActions(_buildMintPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), uint128(1e6)));

        assertEq(hook.pendingBurnA(), 0, "pendingBurnA cleared after cleanup");
        // forge-lint: disable-next-line(mixed-case-variable)
        (, uint256 effSA,,,, ) = hook.getVaultState();
        assertEq(tokenA.totalSupply(), effSA, "totalSupply matches sA after cleanup");
    }

    // ===============================================================
    // Exact output
    // ===============================================================

    function test_standardRouter_mintA_exactOutput() public {
        uint128 desiredTokens = 50_000e18;
        collateral.mint(address(this), 200_000e6);

        uint256 tokenABefore = tokenA.balanceOf(address(this));
        bool collateralIsCurrency0 = hook.COLLATERAL_IS_CURRENCY0_A();
        Currency inputCcy = collateralIsCurrency0 ? poolKeyA.currency0 : poolKeyA.currency1;
        Currency outputCcy = collateralIsCurrency0 ? poolKeyA.currency1 : poolKeyA.currency0;

        Plan memory plan = Planner.init();
        plan = plan.add(
            Actions.SWAP_EXACT_OUT_SINGLE,
            abi.encode(
                IV4Router.ExactOutputSingleParams({
                    poolKey: poolKeyA,
                    zeroForOne: collateralIsCurrency0,
                    amountOut: desiredTokens,
                    amountInMaximum: type(uint128).max,
                    minHopPriceX36: 0,
                    hookData: bytes("")
                })
            )
        );

        v4Router.executeActions(plan.finalizeSwap(inputCcy, outputCcy, ActionConstants.MSG_SENDER));

        assertEq(tokenA.balanceOf(address(this)) - tokenABefore, desiredTokens, "exact token amount received");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    function test_standardRouter_burnA_exactOutput() public {
        uint128 desiredCollateral = 50_000e6;
        bool collateralIsCurrency0 = hook.COLLATERAL_IS_CURRENCY0_A();
        // For burn: token is input, collateral is output
        Currency inputCcy = collateralIsCurrency0 ? poolKeyA.currency1 : poolKeyA.currency0;
        Currency outputCcy = collateralIsCurrency0 ? poolKeyA.currency0 : poolKeyA.currency1;

        Plan memory plan = Planner.init();
        plan = plan.add(
            Actions.SWAP_EXACT_OUT_SINGLE,
            abi.encode(
                IV4Router.ExactOutputSingleParams({
                    poolKey: poolKeyA,
                    zeroForOne: !collateralIsCurrency0, // token-in direction
                    amountOut: desiredCollateral,
                    amountInMaximum: type(uint128).max,
                    minHopPriceX36: 0,
                    hookData: bytes("")
                })
            )
        );

        uint256 collateralBefore = collateral.balanceOf(address(this));
        v4Router.executeActions(plan.finalizeSwap(inputCcy, outputCcy, ActionConstants.MSG_SENDER));

        assertEq(
            collateral.balanceOf(address(this)) - collateralBefore,
            desiredCollateral,
            "exact collateral amount received"
        );
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    // ===============================================================
    // Multi-hop side switch: Token A → Collateral → Token B
    // ===============================================================

    function test_standardRouter_multihopSwitch_AtoB() public {
        uint128 switchAmount = 100_000e18;
        uint256 tokenBBefore = tokenB.balanceOf(address(this));
        uint256 vBefore = hook.V();

        Currency tokenACcy = Currency.wrap(address(tokenA));
        Currency tokenBCcy = Currency.wrap(address(tokenB));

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
                    minHopPriceX36: new uint256[](0),
                    amountIn: switchAmount,
                    amountOutMinimum: 0
                })
            )
        );

        v4Router.executeActions(plan.finalizeSwap(tokenACcy, tokenBCcy, ActionConstants.MSG_SENDER));

        // tokenA decreased by switchAmount
        // (initial balance was 500_000e18 from setUp's initialize)
        assertGt(tokenB.balanceOf(address(this)), tokenBBefore, "should receive tokenB");
        // V approximately unchanged (burn removes, mint adds back)
        assertApproxEqAbs(hook.V(), vBefore, COLLATERAL_SCALE, "V approximately unchanged");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
        // pendingBurnA deferred (cleanup skipped during multi-hop)
        assertGt(hook.pendingBurnA(), 0, "pendingBurnA set from multi-hop burn");
    }

    function test_standardRouter_multihopSwitch_BtoA() public {
        uint128 switchAmount = 100_000e18;
        uint256 tokenABefore = tokenA.balanceOf(address(this));

        Currency tokenACcy = Currency.wrap(address(tokenA));
        Currency tokenBCcy = Currency.wrap(address(tokenB));

        PathKey[] memory path = new PathKey[](2);
        path[0] = PathKey({
            intermediateCurrency: Currency.wrap(address(collateral)),
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook)),
            hookData: bytes("")
        });
        path[1] = PathKey({
            intermediateCurrency: tokenACcy,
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
                    currencyIn: tokenBCcy,
                    path: path,
                    minHopPriceX36: new uint256[](0),
                    amountIn: switchAmount,
                    amountOutMinimum: 0
                })
            )
        );

        v4Router.executeActions(plan.finalizeSwap(tokenBCcy, tokenACcy, ActionConstants.MSG_SENDER));

        assertGt(tokenA.balanceOf(address(this)), tokenABefore, "should receive tokenA");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    function test_standardRouter_multihopCleanupOnNextOp() public {
        // Multi-hop switch defers cleanup; verify next operation cleans up
        uint128 switchAmount = 50_000e18;
        Currency tokenACcy = Currency.wrap(address(tokenA));
        Currency tokenBCcy = Currency.wrap(address(tokenB));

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
                    minHopPriceX36: new uint256[](0),
                    amountIn: switchAmount,
                    amountOutMinimum: 0
                })
            )
        );
        v4Router.executeActions(plan.finalizeSwap(tokenACcy, tokenBCcy, ActionConstants.MSG_SENDER));

        uint256 pending = hook.pendingBurnA();
        assertGt(pending, 0, "pendingBurnA deferred from multi-hop");

        // Next single operation triggers cleanup
        collateral.mint(address(this), 1e6);
        v4Router.executeActions(_buildMintPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), uint128(1e6)));

        assertEq(hook.pendingBurnA(), 0, "pendingBurnA cleared on next operation");
    }

    // ===============================================================
    // SETTLE → SWAP → TAKE ordering (backward compatibility)
    // ===============================================================

    function test_preSettlement_mint() public {
        uint256 collateralAmount = 100_000e6;
        collateral.mint(address(this), collateralAmount);

        bool collateralIsCurrency0 = hook.COLLATERAL_IS_CURRENCY0_A();
        Currency inputCcy = collateralIsCurrency0 ? poolKeyA.currency0 : poolKeyA.currency1;
        Currency outputCcy = collateralIsCurrency0 ? poolKeyA.currency1 : poolKeyA.currency0;

        Plan memory plan = Planner.init();
        // 1. Settle input first (pre-settlement)
        plan = plan.add(Actions.SETTLE, abi.encode(inputCcy, collateralAmount, true));
        // 2. Swap using OPEN_DELTA (consumes the settled amount)
        plan = plan.add(
            Actions.SWAP_EXACT_IN_SINGLE,
            abi.encode(
                IV4Router.ExactInputSingleParams({
                    poolKey: poolKeyA,
                    zeroForOne: collateralIsCurrency0,
                    amountIn: uint128(ActionConstants.OPEN_DELTA),
                    amountOutMinimum: 0,
                    minHopPriceX36: 0,
                    hookData: bytes("")
                })
            )
        );
        // 3. Take output
        plan = plan.add(Actions.TAKE_ALL, abi.encode(outputCcy, uint256(0)));

        uint256 tokenABefore = tokenA.balanceOf(address(this));
        v4Router.executeActions(plan.encode());

        assertGt(tokenA.balanceOf(address(this)), tokenABefore, "should receive tokenA");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency: claims match V");
    }

    /// @dev Verify SETTLE → SWAP → TAKE produces identical results to SWAP → SETTLE → TAKE.
    function test_preSettlement_crossValidation() public {
        uint256 collateralAmount = 100_000e6;

        // --- Standard ordering (SWAP → SETTLE → TAKE) ---
        uint256 snap = vm.snapshotState();
        collateral.mint(address(this), collateralAmount);
        v4Router.executeActions(
            _buildMintPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), SafeCastLib.toUint128(collateralAmount))
        );
        uint256 stdTokens = tokenA.balanceOf(address(this));
        uint256 stdV = hook.V();

        // --- Pre-settlement ordering (SETTLE → SWAP → TAKE) ---
        vm.revertToState(snap);
        collateral.mint(address(this), collateralAmount);

        bool collateralIsCurrency0 = hook.COLLATERAL_IS_CURRENCY0_A();
        Currency inputCcy = collateralIsCurrency0 ? poolKeyA.currency0 : poolKeyA.currency1;
        Currency outputCcy = collateralIsCurrency0 ? poolKeyA.currency1 : poolKeyA.currency0;

        Plan memory plan = Planner.init();
        plan = plan.add(Actions.SETTLE, abi.encode(inputCcy, collateralAmount, true));
        plan = plan.add(
            Actions.SWAP_EXACT_IN_SINGLE,
            abi.encode(
                IV4Router.ExactInputSingleParams({
                    poolKey: poolKeyA,
                    zeroForOne: collateralIsCurrency0,
                    amountIn: uint128(ActionConstants.OPEN_DELTA),
                    amountOutMinimum: 0,
                    minHopPriceX36: 0,
                    hookData: bytes("")
                })
            )
        );
        plan = plan.add(Actions.TAKE_ALL, abi.encode(outputCcy, uint256(0)));
        v4Router.executeActions(plan.encode());

        uint256 preTokens = tokenA.balanceOf(address(this));
        uint256 preV = hook.V();

        assertEq(preTokens, stdTokens, "token amounts should match");
        assertEq(preV, stdV, "V should match");
    }

    // ===============================================================
    // Conservation & invariant checks with standard router
    // ===============================================================

    function test_standardRouter_conservationAfterMint() public {
        collateral.mint(address(this), 100_000e6);
        v4Router.executeActions(_buildMintPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), uint128(100_000e6)));

        uint256 v = hook.V();
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();
        // forge-lint: disable-next-line(mixed-case-variable)
        (, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();

        uint256 totalValue = navA.mulWad(effSA) + navB.mulWad(effSB);
        uint256 tolerance = (effSA + effSB) / WAD + 2;
        assertApproxEqAbs(totalValue, v, tolerance, "NAV_A * sA + NAV_B * sB should equal V");
    }

    function test_standardRouter_conservationAfterBurn() public {
        v4Router.executeActions(_buildBurnPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), uint128(100_000e18)));

        uint256 v = hook.V();
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();
        // forge-lint: disable-next-line(mixed-case-variable)
        (, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();

        uint256 totalValue = navA.mulWad(effSA) + navB.mulWad(effSB);
        uint256 tolerance = (effSA + effSB) / WAD + 2;
        assertApproxEqAbs(totalValue, v, tolerance, "NAV_A * sA + NAV_B * sB should equal V");
    }

    function test_standardRouter_routerHoldsNoResidual() public {
        // Mint, burn, and switch through standard router — router should hold nothing
        collateral.mint(address(this), 100_000e6);
        v4Router.executeActions(_buildMintPlan(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), uint128(100_000e6)));
        v4Router.executeActions(_buildBurnPlan(poolKeyB, hook.COLLATERAL_IS_CURRENCY0_B(), uint128(50_000e18)));

        assertEq(collateral.balanceOf(address(v4Router)), 0, "v4Router holds no collateral");
        assertEq(tokenA.balanceOf(address(v4Router)), 0, "v4Router holds no tokenA");
        assertEq(tokenB.balanceOf(address(v4Router)), 0, "v4Router holds no tokenB");
    }
}
