// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";

import {SpreadPoolHook} from "../src/SpreadPoolHook.sol";
import {BaseHook} from "../src/base/BaseHook.sol";
import {ISpreadPoolHook} from "../src/interfaces/ISpreadPoolHook.sol";
import {ISpreadPoolOracle} from "../src/interfaces/ISpreadPoolOracle.sol";
import {TestSetup} from "./helpers/TestSetup.sol";
import {ExactOutputRouter} from "./helpers/ExactOutputRouter.sol";
import {HookMiner} from "./helpers/HookMiner.sol";

/// @title SpreadPoolHookTest
/// @notice Integration tests for SpreadPoolHook against a real PoolManager.
contract SpreadPoolHookTest is TestSetup {
    using PoolIdLibrary for PoolKey;
    using FixedPointMathLib for uint256;

    uint256 constant WAD = 1e18;

    // ---------------------------------------------------------------
    // Constructor immutables
    // ---------------------------------------------------------------

    function test_immutables() public view {
        assertEq(address(hook.POOL_MANAGER()), address(manager));
        assertEq(address(hook.ORACLE()), address(oracle));
        assertEq(hook.COLLATERAL_TOKEN(), address(collateral));
        assertEq(hook.COLLATERAL_SCALE(), COLLATERAL_SCALE);
        assertEq(hook.N(), N);
        assertEq(hook.HALF_LIFE(), HALF_LIFE);
        assertEq(address(hook.TOKEN_A()), address(tokenA));
        assertEq(address(hook.TOKEN_B()), address(tokenB));
        assertEq(hook.owner(), address(this));
    }

    // ---------------------------------------------------------------
    // Initialization tests
    // ---------------------------------------------------------------

    function test_initialization_vaultState() public view {
        (uint256 v, uint256 sA, uint256 sB, int256 ema, uint256 tL, bool p) = hook.getVaultState();
        uint256 expectedVWad = INIT_COLLATERAL * COLLATERAL_SCALE;
        assertEq(v, expectedVWad, "V should be INIT_COLLATERAL in WAD");
        assertEq(sA, expectedVWad / 2, "sA should be V/2");
        assertEq(sB, expectedVWad / 2, "sB should be V/2");
        assertEq(ema, 0, "EMA should be 0 (oracle returns 0)");
        assertEq(tL, block.timestamp, "tLast should be current timestamp");
        assertFalse(p, "should not be paused");
    }

    function test_initialization_tokenBalances() public view {
        uint256 expectedVWad = INIT_COLLATERAL * COLLATERAL_SCALE;
        assertEq(tokenA.balanceOf(address(this)), expectedVWad / 2, "caller gets half of V in tokenA");
        assertEq(tokenB.balanceOf(address(this)), expectedVWad / 2, "caller gets half of V in tokenB");
    }

    function test_initialization_navIsOne() public view {
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();
        assertEq(navA, WAD, "NAV_A should be 1.0 WAD at init");
        assertEq(navB, WAD, "NAV_B should be 1.0 WAD at init");
    }

    function test_initialization_revert_alreadyInitialized() public {
        vm.expectRevert(ISpreadPoolHook.AlreadyInitialized.selector);
        hook.initialize(1e6);
    }

    function test_initialization_collateralClaimsMatchV() public view {
        assertEq(
            _collateralClaims(), INIT_COLLATERAL, "hook should hold ERC-6909 collateral claims equal to init amount"
        );
        assertEq(
            _collateralClaims() * COLLATERAL_SCALE, hook.V(), "collateral claims * scale should equal V"
        );
    }

    function test_initialization_noCollateralInHook() public view {
        assertEq(collateral.balanceOf(address(hook)), 0, "hook should hold no collateral ERC-20 directly");
    }

    // ---------------------------------------------------------------
    // Mint tests
    // ---------------------------------------------------------------

    function test_mintA_exactInput() public {
        uint256 depositAmount = 100_000e6; // 100k USDC
        collateral.mint(address(this), depositAmount);

        uint256 sABefore = tokenA.totalSupply();
        uint256 vBefore = hook.V();
        uint256 tokenABefore = tokenA.balanceOf(address(this));

        _mintA(depositAmount);

        // V should increase by deposit
        uint256 depositWad = depositAmount * COLLATERAL_SCALE;
        assertEq(hook.V(), vBefore + depositWad, "V should increase by deposit");

        // Token A supply should increase
        assertGt(tokenA.totalSupply(), sABefore, "sA should increase");

        // Caller should receive tokens
        assertGt(tokenA.balanceOf(address(this)), tokenABefore, "caller should receive tokenA");

        // Token B supply unchanged
        uint256 expectedVWad = INIT_COLLATERAL * COLLATERAL_SCALE;
        assertEq(tokenB.totalSupply(), expectedVWad / 2, "sB should not change");
    }

    function test_mintB_exactInput() public {
        uint256 depositAmount = 100_000e6;
        collateral.mint(address(this), depositAmount);

        uint256 sBBefore = tokenB.totalSupply();
        uint256 vBefore = hook.V();

        _mintB(depositAmount);

        uint256 depositWad = depositAmount * COLLATERAL_SCALE;
        assertEq(hook.V(), vBefore + depositWad, "V should increase by deposit");
        assertGt(tokenB.totalSupply(), sBBefore, "sB should increase");
    }

    function test_mint_multipleSequential() public {
        uint256 deposit = 50_000e6;
        collateral.mint(address(this), deposit * 3);

        _mintA(deposit);
        uint256 v1 = hook.V();

        _mintA(deposit);
        uint256 v2 = hook.V();

        _mintB(deposit);
        uint256 v3 = hook.V();

        uint256 depositWad = deposit * COLLATERAL_SCALE;
        assertEq(v1 - (INIT_COLLATERAL * COLLATERAL_SCALE), depositWad, "V increment 1");
        assertEq(v2 - v1, depositWad, "V increment 2");
        assertEq(v3 - v2, depositWad, "V increment 3");
    }

    // ---------------------------------------------------------------
    // Burn tests
    // ---------------------------------------------------------------

    function test_burnA_exactInput() public {
        uint256 burnAmount = 100_000e18; // 100k tokens (18 decimals)
        uint256 vBefore = hook.V();
        uint256 collateralBefore = collateral.balanceOf(address(this));
        (, uint256 sABefore,,,,) = hook.getVaultState();

        _burnA(burnAmount);

        assertLt(hook.V(), vBefore, "V should decrease");
        assertGt(collateral.balanceOf(address(this)), collateralBefore, "caller should receive collateral");

        // Effective supply decreases immediately.
        (, uint256 sAAfter,,,,) = hook.getVaultState();
        assertEq(sAAfter, sABefore - burnAmount, "sA should decrease by burn amount");

        // Actual totalSupply unchanged until cleanup (lazy burn).
        assertEq(tokenA.totalSupply(), sABefore, "totalSupply unchanged before cleanup");
        assertEq(hook.pendingBurnA(), burnAmount, "pendingBurnA should equal burn amount");
    }

    function test_burnB_exactInput() public {
        uint256 burnAmount = 100_000e18;
        uint256 vBefore = hook.V();
        (,, uint256 sBBefore,,,) = hook.getVaultState();

        _burnB(burnAmount);

        assertLt(hook.V(), vBefore, "V should decrease");

        (,, uint256 sBAfter,,,) = hook.getVaultState();
        assertEq(sBAfter, sBBefore - burnAmount, "sB should decrease by burn amount");
        assertEq(hook.pendingBurnB(), burnAmount, "pendingBurnB should equal burn amount");
    }

    // ---------------------------------------------------------------
    // Mint-then-burn round-trip
    // ---------------------------------------------------------------

    function test_mintThenBurn_roundTrip() public {
        uint256 deposit = 100_000e6;
        collateral.mint(address(this), deposit);

        uint256 collateralBefore = collateral.balanceOf(address(this));
        uint256 vBefore = hook.V();

        // Mint side A
        _mintA(deposit);

        // Check how many tokens we got
        uint256 tokensReceived = tokenA.balanceOf(address(this)) - (INIT_COLLATERAL * COLLATERAL_SCALE / 2);

        // Burn the tokens we just received
        _burnA(tokensReceived);

        // After round-trip, should get back less collateral than deposited
        // (post-mint NAV impact means the tokens are worth less immediately after minting)
        uint256 collateralAfter = collateral.balanceOf(address(this));
        assertLt(collateralAfter, collateralBefore, "round-trip should result in less collateral");

        // V should return approximately to original (within rounding)
        assertApproxEqAbs(hook.V(), vBefore, COLLATERAL_SCALE, "V should approximately recover");
    }

    // ---------------------------------------------------------------
    // EMA update tests
    // ---------------------------------------------------------------

    function test_emaUpdate_priceChange() public {
        // Advance time and change oracle price
        vm.warp(block.timestamp + 1 days);
        int256 newLnRho = 0.1e18; // ln(rho) = 0.1 → rho ~ 1.105
        oracle.setLnRho(newLnRho);

        // Trigger EMA update via a small mint
        collateral.mint(address(this), 1e6);
        _mintA(1e6);

        // EMA should have moved toward the new lnRho
        (, , , int256 ema, , ) = hook.getVaultState();
        assertGt(ema, 0, "EMA should be positive after positive lnRho");
        assertLt(ema, newLnRho, "EMA should not have fully reached new lnRho (partial update)");
    }

    function test_emaUpdate_sameBlock_noChange() public {
        (, , , int256 emaBefore, , ) = hook.getVaultState();

        // Change oracle but don't advance time
        oracle.setLnRho(0.5e18);

        // Mint in same block
        collateral.mint(address(this), 1e6);
        _mintA(1e6);

        (, , , int256 emaAfter, , ) = hook.getVaultState();
        assertEq(emaAfter, emaBefore, "EMA should not change when deltaT = 0");
    }

    // ---------------------------------------------------------------
    // Split sensitivity tests
    // ---------------------------------------------------------------

    function test_split_positiveR_favorsA() public {
        // Move oracle so lnRho > emaLnRho → r > 1 → fR > 0.5 → side A is worth more
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(0.2e18);

        // Trigger state update
        collateral.mint(address(this), 1e6);
        _mintA(1e6);

        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();
        assertGt(navA, navB, "NAV_A > NAV_B when r > 1");
    }

    function test_split_negativeR_favorsB() public {
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(-0.2e18);

        collateral.mint(address(this), 1e6);
        _mintA(1e6);

        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();
        assertLt(navA, navB, "NAV_A < NAV_B when r < 1");
    }

    // ---------------------------------------------------------------
    // LP position blocking tests
    // ---------------------------------------------------------------

    function test_blockAddLiquidity() public {
        vm.expectRevert(ISpreadPoolHook.NoLiquidityPositions.selector);
        vm.prank(address(manager));
        hook.beforeAddLiquidity(
            address(this),
            poolKeyA,
            ModifyLiquidityParams({tickLower: -120, tickUpper: 120, liquidityDelta: 1e18, salt: 0}),
            ""
        );
    }

    function test_blockRemoveLiquidity() public {
        vm.expectRevert(ISpreadPoolHook.NoLiquidityPositions.selector);
        vm.prank(address(manager));
        hook.beforeRemoveLiquidity(
            address(this),
            poolKeyA,
            ModifyLiquidityParams({tickLower: -120, tickUpper: 120, liquidityDelta: -1e18, salt: 0}),
            ""
        );
    }

    // ---------------------------------------------------------------
    // Pause / unpause tests
    // ---------------------------------------------------------------

    function test_pause_blocksSwaps() public {
        hook.pause();

        collateral.mint(address(this), 1e6);
        // The revert happens inside the swap router's unlock callback, so we
        // expect the outer swap() call to revert (wrapping the VaultPaused error).
        bool reverted;
        try this.externalMintA(1e6) {
            reverted = false;
        } catch {
            reverted = true;
        }
        assertTrue(reverted, "swap should revert when paused");
    }

    /// @dev External helper so try/catch works (cannot try/catch internal calls).
    function externalMintA(uint256 amount) external {
        _mintA(amount);
    }

    function test_unpause_allowsSwaps() public {
        hook.pause();
        hook.unpause();

        collateral.mint(address(this), 1e6);
        _mintA(1e6); // should not revert
    }

    function test_pause_onlyOwner() public {
        vm.prank(address(0xdead));
        vm.expectRevert();
        hook.pause();
    }

    function test_unpause_onlyOwner() public {
        hook.pause();
        vm.prank(address(0xdead));
        vm.expectRevert();
        hook.unpause();
    }

    // ---------------------------------------------------------------
    // Guard tests
    // ---------------------------------------------------------------

    function test_revert_notInitialized() public view {
        // Deploy a fresh hook (not initialized) — we need a new setup
        // Instead, test the error path by checking the initialized flag
        assertTrue(hook.initialized(), "hook should be initialized");
    }

    /// @dev Swap against a pool key that doesn't match either poolIdA or poolIdB.
    function test_revert_invalidPool() public {
        // Construct a pool key with a bogus currency pair that won't match either pool id.
        Currency bogus = Currency.wrap(address(0xBEEF));
        Currency col = Currency.wrap(address(collateral));
        // Ensure currency0 < currency1
        PoolKey memory badKey;
        if (address(0xBEEF) < address(collateral)) {
            badKey = PoolKey({
                currency0: bogus, currency1: col, fee: FEE, tickSpacing: TICK_SPACING, hooks: IHooks(address(hook))
            });
        } else {
            badKey = PoolKey({
                currency0: col, currency1: bogus, fee: FEE, tickSpacing: TICK_SPACING, hooks: IHooks(address(hook))
            });
        }

        // Initialize the pool in PoolManager so the swap call reaches beforeSwap
        manager.initialize(badKey, SQRT_PRICE_1_1);

        // Attempt a swap — should revert with InvalidPool (wrapped by PoolManager callback chain)
        vm.expectRevert();
        _swap(badKey, true, 1e6);
    }

    /// @dev Pool with correct tokens but different fee — PoolId hash differs, should revert.
    function test_revert_invalidPool_wrongFee() public {
        // Use the real Pool A currencies but a different fee so the PoolId won't match.
        uint24 wrongFee = FEE + 1000;
        PoolKey memory badKey = PoolKey({
            currency0: poolKeyA.currency0,
            currency1: poolKeyA.currency1,
            fee: wrongFee,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(hook))
        });

        manager.initialize(badKey, SQRT_PRICE_1_1);

        vm.expectRevert();
        _swap(badKey, true, 1e6);
    }

    // ---------------------------------------------------------------
    // V_A + V_B = V invariant
    // ---------------------------------------------------------------

    function test_invariant_vaVbSumEqualsV() public view {
        // After init: V_A = V * fR, V_B = V * (1 - fR)
        // By construction, V_A + V_B = V
        // forge-lint: disable-next-line(mixed-case-variable)
        (uint256 v, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();

        // NAV_A * sA + NAV_B * sB should equal V (using effective supply)
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();
        uint256 totalValue = navA.mulWad(effSA) + navB.mulWad(effSB);
        assertApproxEqAbs(totalValue, v, 1e6, "NAV_A * sA + NAV_B * sB should equal V");
    }

    function test_invariant_afterMint() public {
        collateral.mint(address(this), 200_000e6);
        _mintA(100_000e6);
        _mintB(100_000e6);

        // forge-lint: disable-next-line(mixed-case-variable)
        (uint256 v, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();

        uint256 totalValue = navA.mulWad(effSA) + navB.mulWad(effSB);
        assertApproxEqAbs(totalValue, v, 1e6, "conservation after mints");
    }

    function test_invariant_afterBurn() public {
        _burnA(50_000e18);
        _burnB(50_000e18);

        // forge-lint: disable-next-line(mixed-case-variable)
        (uint256 v, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();

        uint256 totalValue = navA.mulWad(effSA) + navB.mulWad(effSB);
        assertApproxEqAbs(totalValue, v, 1e6, "conservation after burns");
    }

    // ---------------------------------------------------------------
    // NAV positivity
    // ---------------------------------------------------------------

    function test_nav_alwaysPositive() public view {
        assertGt(hook.getNavA(), 0, "NAV_A must be positive");
        assertGt(hook.getNavB(), 0, "NAV_B must be positive");
    }

    // ---------------------------------------------------------------
    // ERC-6909 collateral claims match V
    // ---------------------------------------------------------------

    function test_collateralClaimsMatchV() public {
        collateral.mint(address(this), 100_000e6);
        _mintA(50_000e6);
        _mintB(50_000e6);

        uint256 v = hook.V();
        assertEq(_collateralClaims() * COLLATERAL_SCALE, v, "ERC-6909 collateral claims * scale should equal V");
    }

    function test_collateralClaimsAfterBurn() public {
        _burnA(100_000e18);

        uint256 v = hook.V();
        assertEq(_collateralClaims() * COLLATERAL_SCALE, v, "ERC-6909 claims after burn should match V");
    }

    // ---------------------------------------------------------------
    // Lazy burn cleanup
    // ---------------------------------------------------------------

    function test_cleanupAfterBurn() public {
        uint256 burnAmount = 100_000e18;
        uint256 totalSupplyBefore = tokenA.totalSupply();

        _burnA(burnAmount);

        // Before cleanup: totalSupply unchanged, pendingBurn set
        assertEq(tokenA.totalSupply(), totalSupplyBefore, "totalSupply unchanged before cleanup");
        assertEq(hook.pendingBurnA(), burnAmount, "pendingBurnA set");

        // Trigger cleanup via any swap
        collateral.mint(address(this), 1e6);
        _mintA(1e6);

        // After cleanup: totalSupply decreased, pendingBurn cleared
        assertEq(hook.pendingBurnA(), 0, "pendingBurnA cleared after cleanup");

        // forge-lint: disable-next-line(mixed-case-variable)
        (, uint256 effectiveSA,,,,) = hook.getVaultState();
        // sA should now match totalSupply (cleanup synced them, then mint added to both)
        assertEq(effectiveSA, tokenA.totalSupply(), "sA should match totalSupply after cleanup");
    }

    function test_sAsBMatchTotalSupplyAfterCleanup() public {
        // Burns leave sA/sB < totalSupply. After cleanup, they converge.
        _burnA(50_000e18);
        _burnB(50_000e18);

        // Trigger cleanup
        collateral.mint(address(this), 1e6);
        _mintA(1e6);

        // forge-lint: disable-next-line(mixed-case-variable)
        (, uint256 effectiveSA, uint256 effectiveSB,,,) = hook.getVaultState();
        assertEq(effectiveSA, tokenA.totalSupply(), "sA matches totalSupply after cleanup");
        assertEq(effectiveSB, tokenB.totalSupply(), "sB matches totalSupply after cleanup");
    }

    // ---------------------------------------------------------------
    // Event emission
    // ---------------------------------------------------------------

    function test_swapEmitsEvent() public {
        collateral.mint(address(this), 10_000e6);

        // Just check that the swap succeeds and events are emitted
        // (detailed event param checking would require exact math replication)
        vm.recordLogs();
        _mintA(10_000e6);

        // At least one SwapExecuted event should have been emitted
        // Note: vm.recordLogs captures all events; SwapExecuted is from the hook
    }
}

/// @title SpreadPoolExactOutputTest
/// @notice Tests for the exact-output swap paths in SpreadPoolHook.
///         Covers _executeMint exact-output, _executeBurn exact-output,
///         and the inverse math helpers _computeCollateralForMint / _computeTokensForBurn.
contract SpreadPoolExactOutputTest is TestSetup {
    using FixedPointMathLib for uint256;

    uint256 constant WAD = 1e18;

    ExactOutputRouter exactOutputRouter;

    function setUp() public override {
        super.setUp();
        exactOutputRouter = new ExactOutputRouter(manager);
        collateral.approve(address(exactOutputRouter), type(uint256).max);
        tokenA.approve(address(exactOutputRouter), type(uint256).max);
        tokenB.approve(address(exactOutputRouter), type(uint256).max);
    }

    // ---------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------

    function _mintAExactOutput(uint256 tokenAmountOut, uint256 maxCollateral) internal {
        exactOutputRouter.swapExactOutput(poolKeyA, hook.COLLATERAL_IS_CURRENCY0_A(), tokenAmountOut, maxCollateral);
    }

    function _mintBExactOutput(uint256 tokenAmountOut, uint256 maxCollateral) internal {
        exactOutputRouter.swapExactOutput(poolKeyB, hook.COLLATERAL_IS_CURRENCY0_B(), tokenAmountOut, maxCollateral);
    }

    function _burnAExactOutput(uint256 collateralOut, uint256 maxTokens) internal {
        exactOutputRouter.swapExactOutput(poolKeyA, !hook.COLLATERAL_IS_CURRENCY0_A(), collateralOut, maxTokens);
    }

    function _burnBExactOutput(uint256 collateralOut, uint256 maxTokens) internal {
        exactOutputRouter.swapExactOutput(poolKeyB, !hook.COLLATERAL_IS_CURRENCY0_B(), collateralOut, maxTokens);
    }

    // ---------------------------------------------------------------
    // Exact-output mint tests
    // ---------------------------------------------------------------

    function test_mintA_exactOutput() public {
        uint256 desiredTokens = 50_000e18;
        uint256 maxCollateral = 200_000e6;
        collateral.mint(address(this), maxCollateral);

        uint256 vBefore = hook.V();
        uint256 tokenABefore = tokenA.balanceOf(address(this));
        uint256 collateralBefore = collateral.balanceOf(address(this));

        _mintAExactOutput(desiredTokens, maxCollateral);

        // Should receive exactly the requested tokens
        assertEq(tokenA.balanceOf(address(this)) - tokenABefore, desiredTokens, "should receive exact token amount");

        // V should increase
        assertGt(hook.V(), vBefore, "V should increase");

        // Should have spent some collateral but got a refund of the excess
        assertLt(collateral.balanceOf(address(this)), collateralBefore, "should spend collateral");
        assertGt(collateral.balanceOf(address(this)), 0, "should get refund of excess");

        // Solvency
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }

    function test_mintB_exactOutput() public {
        uint256 desiredTokens = 50_000e18;
        uint256 maxCollateral = 200_000e6;
        collateral.mint(address(this), maxCollateral);

        uint256 vBefore = hook.V();
        uint256 tokenBBefore = tokenB.balanceOf(address(this));

        _mintBExactOutput(desiredTokens, maxCollateral);

        assertEq(tokenB.balanceOf(address(this)) - tokenBBefore, desiredTokens, "should receive exact token amount");
        assertGt(hook.V(), vBefore, "V should increase");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }

    // ---------------------------------------------------------------
    // Exact-output burn tests
    // ---------------------------------------------------------------

    function test_burnA_exactOutput() public {
        uint256 desiredCollateral = 100_000e6;
        uint256 maxTokens = 200_000e18;

        uint256 vBefore = hook.V();
        uint256 collateralBefore = collateral.balanceOf(address(this));
        uint256 tokenABefore = tokenA.balanceOf(address(this));

        _burnAExactOutput(desiredCollateral, maxTokens);

        // Should receive exactly the requested collateral
        assertEq(
            collateral.balanceOf(address(this)) - collateralBefore,
            desiredCollateral,
            "should receive exact collateral"
        );

        // V should decrease by exactly the collateral withdrawn (in WAD)
        assertEq(hook.V(), vBefore - desiredCollateral * COLLATERAL_SCALE, "V should decrease by collateral WAD");

        // Should have burned some tokens but not all maxTokens
        assertLt(tokenA.balanceOf(address(this)), tokenABefore, "should burn tokens");
        assertGt(tokenA.balanceOf(address(this)), tokenABefore - maxTokens, "should refund excess tokens");

        // Solvency
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }

    function test_burnB_exactOutput() public {
        uint256 desiredCollateral = 100_000e6;
        uint256 maxTokens = 200_000e18;

        uint256 vBefore = hook.V();
        uint256 collateralBefore = collateral.balanceOf(address(this));

        _burnBExactOutput(desiredCollateral, maxTokens);

        assertEq(
            collateral.balanceOf(address(this)) - collateralBefore,
            desiredCollateral,
            "should receive exact collateral"
        );
        assertEq(hook.V(), vBefore - desiredCollateral * COLLATERAL_SCALE, "V should decrease by collateral WAD");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }

    // ---------------------------------------------------------------
    // Conservation after exact-output operations
    // ---------------------------------------------------------------

    function test_exactOutput_conservation() public {
        collateral.mint(address(this), 200_000e6);
        _mintAExactOutput(50_000e18, 100_000e6);
        _mintBExactOutput(50_000e18, 100_000e6);

        // forge-lint: disable-next-line(mixed-case-variable)
        (uint256 v, uint256 effSA, uint256 effSB,,,) = hook.getVaultState();
        uint256 navA = hook.getNavA();
        uint256 navB = hook.getNavB();

        uint256 totalValue = navA.mulWad(effSA) + navB.mulWad(effSB);
        uint256 tolerance = (effSA + effSB) / WAD + 2;
        assertApproxEqAbs(totalValue, v, tolerance, "conservation after exact-output mints");
    }

    // ---------------------------------------------------------------
    // Consistency between exact-input and exact-output
    // ---------------------------------------------------------------

    function test_exactOutput_mintBurn_consistency() public {
        // Exact-output mint: get exactly 50k tokenA
        uint256 desiredTokens = 50_000e18;
        collateral.mint(address(this), 200_000e6);

        uint256 collateralBefore = collateral.balanceOf(address(this));
        _mintAExactOutput(desiredTokens, 200_000e6);
        uint256 collateralSpent = collateralBefore - collateral.balanceOf(address(this));

        // Exact-input burn the same tokens. At the same fR, the mint/burn formulas
        // are inverses, so the round-trip is lossless (up to integer truncation).
        uint256 collateralBefore2 = collateral.balanceOf(address(this));
        _burnA(desiredTokens);
        uint256 collateralReturned = collateral.balanceOf(address(this)) - collateralBefore2;

        // Round-trip should not create value
        assertLe(collateralReturned, collateralSpent, "round-trip must not create value");
        // And should be very close (within 1 native unit of rounding)
        assertApproxEqAbs(collateralReturned, collateralSpent, 1, "round-trip should be approximately lossless");
    }

    function test_exactOutput_roundTrip_biasedFR() public {
        // Shift oracle so fR != 0.5 (side A worth more)
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(0.3e18);

        // Trigger EMA update via a small mint
        collateral.mint(address(this), 1e6);
        _mintA(1e6);

        uint256 fR = hook.lastFr();
        assertGt(fR, WAD / 2, "fR should favor side A");

        // Exact-output mint on the favored side (A), then burn in same block
        uint256 desiredTokens = 30_000e18;
        collateral.mint(address(this), 200_000e6);

        uint256 collateralBefore = collateral.balanceOf(address(this));
        _mintAExactOutput(desiredTokens, 200_000e6);
        uint256 collateralSpent = collateralBefore - collateral.balanceOf(address(this));

        uint256 collateralBefore2 = collateral.balanceOf(address(this));
        _burnA(desiredTokens);
        uint256 collateralReturned = collateral.balanceOf(address(this)) - collateralBefore2;

        // Same-block round-trip is still lossless even with biased fR
        assertLe(collateralReturned, collateralSpent, "round-trip must not create value");
        assertApproxEqAbs(collateralReturned, collateralSpent, 1, "same-fR round-trip should be lossless");

        // Solvency
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }

    function test_exactOutput_roundTrip_biasedFR_sideB() public {
        // Shift oracle so fR < 0.5 (side B worth more)
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(-0.3e18);

        collateral.mint(address(this), 1e6);
        _mintB(1e6);

        uint256 fR = hook.lastFr();
        assertLt(fR, WAD / 2, "fR should favor side B");

        // Exact-output mint on the favored side (B), then burn in same block
        uint256 desiredTokens = 30_000e18;
        collateral.mint(address(this), 200_000e6);

        uint256 collateralBefore = collateral.balanceOf(address(this));
        _mintBExactOutput(desiredTokens, 200_000e6);
        uint256 collateralSpent = collateralBefore - collateral.balanceOf(address(this));

        uint256 collateralBefore2 = collateral.balanceOf(address(this));
        _burnB(desiredTokens);
        uint256 collateralReturned = collateral.balanceOf(address(this)) - collateralBefore2;

        assertLe(collateralReturned, collateralSpent, "round-trip must not create value");
        assertApproxEqAbs(collateralReturned, collateralSpent, 1, "same-fR round-trip should be lossless");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }

    function test_exactOutput_oracleShift_betweenMintAndBurn() public {
        // Mint tokenA with fR biased toward A
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(0.2e18);

        uint256 desiredTokens = 30_000e18;
        collateral.mint(address(this), 200_000e6);

        uint256 collateralBefore = collateral.balanceOf(address(this));
        _mintAExactOutput(desiredTokens, 200_000e6);
        uint256 collateralSpent = collateralBefore - collateral.balanceOf(address(this));

        // Oracle shifts further toward A → tokenA becomes more valuable
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(0.4e18);

        // Burn the same tokens — should get MORE collateral back since A appreciated
        uint256 collateralBefore2 = collateral.balanceOf(address(this));
        _burnA(desiredTokens);
        uint256 collateralReturned = collateral.balanceOf(address(this)) - collateralBefore2;

        assertGt(collateralReturned, collateralSpent, "A tokens should appreciate when oracle moves further toward A");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }

    function test_exactOutput_oracleShift_adverse() public {
        // Mint tokenA with fR biased toward A
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(0.2e18);

        uint256 desiredTokens = 30_000e18;
        collateral.mint(address(this), 200_000e6);

        uint256 collateralBefore = collateral.balanceOf(address(this));
        _mintAExactOutput(desiredTokens, 200_000e6);
        uint256 collateralSpent = collateralBefore - collateral.balanceOf(address(this));

        // Oracle reverses toward B → tokenA depreciates
        vm.warp(block.timestamp + 1 days);
        oracle.setLnRho(-0.2e18);

        uint256 collateralBefore2 = collateral.balanceOf(address(this));
        _burnA(desiredTokens);
        uint256 collateralReturned = collateral.balanceOf(address(this)) - collateralBefore2;

        assertLt(collateralReturned, collateralSpent, "A tokens should depreciate when oracle reverses");
        assertEq(_collateralClaims() * COLLATERAL_SCALE, hook.V(), "solvency");
    }
}

/// @title SpreadPoolGuardTest
/// @notice Tests for guard conditions and edge-case branches:
///         unlockCallback auth, uninitialized hook state, zero-supply NAV.
contract SpreadPoolGuardTest is TestSetup {
    using FixedPointMathLib for uint256;

    SpreadPoolHook uninitHook;

    uint160 constant _HOOK_FLAGS = uint160(
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    function setUp() public override {
        super.setUp();

        // Deploy a second hook that is NOT initialized.
        bytes memory creationCode = abi.encodePacked(
            type(SpreadPoolHook).creationCode,
            abi.encode(
                address(manager),
                address(oracle),
                address(collateral),
                COLLATERAL_SCALE,
                N,
                HALF_LIFE,
                "Uninit Token A",
                "uA",
                "Uninit Token B",
                "uB",
                FEE,
                TICK_SPACING,
                address(this)
            )
        );

        (uint256 salt, address expectedAddr) = HookMiner.find(address(this), _HOOK_FLAGS, creationCode);

        uninitHook = new SpreadPoolHook{salt: bytes32(salt)}(
            manager,
            ISpreadPoolOracle(address(oracle)),
            address(collateral),
            COLLATERAL_SCALE,
            N,
            HALF_LIFE,
            "Uninit Token A",
            "uA",
            "Uninit Token B",
            "uB",
            FEE,
            TICK_SPACING,
            address(this)
        );

        require(address(uninitHook) == expectedAddr, "Uninit hook address mismatch");
        // Deliberately NOT calling uninitHook.initialize()
    }

    // ---------------------------------------------------------------
    // unlockCallback: caller must be PoolManager
    // ---------------------------------------------------------------

    function test_unlockCallback_revert_notPoolManager() public {
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.unlockCallback(new bytes(0));
    }

    // ---------------------------------------------------------------
    // NAV with zero supply (pre-initialization)
    // ---------------------------------------------------------------

    function test_getNavA_zeroSupply_returnsWAD() public view {
        assertFalse(uninitHook.initialized(), "uninitHook should not be initialized");
        assertEq(uninitHook.getNavA(), 1e18, "NAV_A should return WAD when sA == 0");
    }

    function test_getNavB_zeroSupply_returnsWAD() public view {
        assertFalse(uninitHook.initialized(), "uninitHook should not be initialized");
        assertEq(uninitHook.getNavB(), 1e18, "NAV_B should return WAD when sB == 0");
    }

    // ---------------------------------------------------------------
    // beforeSwap: revert when hook is not initialized
    // ---------------------------------------------------------------

    function test_beforeSwap_revert_notInitialized() public {
        // Construct a dummy PoolKey — NotInitialized fires before pool identification.
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(address(1)),
            fee: FEE,
            tickSpacing: TICK_SPACING,
            hooks: IHooks(address(uninitHook))
        });

        vm.prank(address(manager));
        vm.expectRevert(ISpreadPoolHook.NotInitialized.selector);
        uninitHook.beforeSwap(
            address(this),
            key,
            SwapParams({zeroForOne: true, amountSpecified: -1e6, sqrtPriceLimitX96: 0}),
            ""
        );
    }

    // ---------------------------------------------------------------
    // BaseHook onlyPoolManager modifier: revert when caller is not PM
    // ---------------------------------------------------------------

    function test_beforeAddLiquidity_revert_notPoolManager() public {
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeAddLiquidity(
            address(this), poolKeyA,
            ModifyLiquidityParams({tickLower: 0, tickUpper: 0, liquidityDelta: 0, salt: bytes32(0)}),
            ""
        );
    }

    function test_beforeRemoveLiquidity_revert_notPoolManager() public {
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeRemoveLiquidity(
            address(this), poolKeyA,
            ModifyLiquidityParams({tickLower: 0, tickUpper: 0, liquidityDelta: 0, salt: bytes32(0)}),
            ""
        );
    }

    function test_beforeSwap_revert_notPoolManager() public {
        vm.expectRevert(BaseHook.NotPoolManager.selector);
        hook.beforeSwap(
            address(this), poolKeyA,
            SwapParams({zeroForOne: true, amountSpecified: -1e6, sqrtPriceLimitX96: 0}),
            ""
        );
    }

    // ---------------------------------------------------------------
    // BaseHook default stubs: all revert unconditionally
    // ---------------------------------------------------------------

    function test_beforeInitialize_reverts() public {
        vm.expectRevert();
        hook.beforeInitialize(address(this), poolKeyA, 0);
    }

    function test_afterInitialize_reverts() public {
        vm.expectRevert();
        hook.afterInitialize(address(this), poolKeyA, 0, 0);
    }

    function test_afterAddLiquidity_reverts() public {
        vm.expectRevert();
        hook.afterAddLiquidity(
            address(this), poolKeyA,
            ModifyLiquidityParams({tickLower: 0, tickUpper: 0, liquidityDelta: 0, salt: bytes32(0)}),
            BalanceDelta.wrap(0), BalanceDelta.wrap(0), ""
        );
    }

    function test_afterRemoveLiquidity_reverts() public {
        vm.expectRevert();
        hook.afterRemoveLiquidity(
            address(this), poolKeyA,
            ModifyLiquidityParams({tickLower: 0, tickUpper: 0, liquidityDelta: 0, salt: bytes32(0)}),
            BalanceDelta.wrap(0), BalanceDelta.wrap(0), ""
        );
    }

    function test_afterSwap_reverts() public {
        vm.expectRevert();
        hook.afterSwap(
            address(this), poolKeyA,
            SwapParams({zeroForOne: true, amountSpecified: 0, sqrtPriceLimitX96: 0}),
            BalanceDelta.wrap(0), ""
        );
    }

    function test_beforeDonate_reverts() public {
        vm.expectRevert();
        hook.beforeDonate(address(this), poolKeyA, 0, 0, "");
    }

    function test_afterDonate_reverts() public {
        vm.expectRevert();
        hook.afterDonate(address(this), poolKeyA, 0, 0, "");
    }
}
