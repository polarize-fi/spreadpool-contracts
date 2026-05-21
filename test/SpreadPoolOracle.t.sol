// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SpreadPoolOracle} from "../src/SpreadPoolOracle.sol";
import {ISpreadPoolOracle} from "../src/interfaces/ISpreadPoolOracle.sol";
import {MockChainlinkFeed} from "./mocks/MockChainlinkFeed.sol";
import {MockPyth} from "./mocks/MockPyth.sol";

/// @title SpreadPoolOracleTest
/// @notice Tests for the dual-oracle adapter (Chainlink primary, Pyth fallback).
contract SpreadPoolOracleTest is Test {
    SpreadPoolOracle oracle;
    MockChainlinkFeed clFeed1;
    MockChainlinkFeed clFeed2;
    MockPyth pyth;

    bytes32 constant PYTH_FEED_1 = bytes32(uint256(1));
    bytes32 constant PYTH_FEED_2 = bytes32(uint256(2));
    uint256 constant STALENESS = 3600;
    uint256 constant DEVIATION = 0.25e18; // 25%

    // Simple 8-decimal prices: $2000 and $1000 → rho = 2, lnRho = ln(2).
    // Typed as int64 to match Pyth's price type and avoid unsafe-typecast warnings.
    int64 constant PRICE_1 = 2000_00000000;
    int64 constant PRICE_2 = 1000_00000000;

    uint256 constant WAD = 1e18;
    int256 constant LN2_WAD = 693_147_180_559_945_309;

    function setUp() public {
        vm.warp(1_000_000);

        clFeed1 = new MockChainlinkFeed(PRICE_1, 8, block.timestamp);
        clFeed2 = new MockChainlinkFeed(PRICE_2, 8, block.timestamp);
        pyth = new MockPyth();

        oracle = new SpreadPoolOracle(
            address(clFeed1),
            address(clFeed2),
            address(pyth),
            PYTH_FEED_1,
            PYTH_FEED_2,
            STALENESS,
            DEVIATION
        );
    }

    // -- Helpers --

    function _setupPythFeeds(int64 p1, int64 p2, int32 expo) internal {
        pyth.setPrice(PYTH_FEED_1, p1, 0, expo, block.timestamp);
        pyth.setPrice(PYTH_FEED_2, p2, 0, expo, block.timestamp);
    }

    function _makeChainlinkStale() internal {
        clFeed1.setUpdatedAt(block.timestamp - STALENESS - 1);
        clFeed2.setUpdatedAt(block.timestamp - STALENESS - 1);
    }

    // ------------------------------------------------------------------
    // Immutable state
    // ------------------------------------------------------------------

    function test_immutables() public view {
        assertEq(address(oracle.CHAINLINK_FEED1()), address(clFeed1));
        assertEq(address(oracle.CHAINLINK_FEED2()), address(clFeed2));
        assertEq(address(oracle.PYTH_ORACLE()), address(pyth));
        assertEq(oracle.PYTH_FEED_ID1(), PYTH_FEED_1);
        assertEq(oracle.PYTH_FEED_ID2(), PYTH_FEED_2);
        assertEq(oracle.STALENESS_THRESHOLD(), STALENESS);
        assertEq(oracle.DEVIATION_THRESHOLD_WAD(), DEVIATION);
    }

    // ------------------------------------------------------------------
    // Happy path: Chainlink fresh
    // ------------------------------------------------------------------

    function test_happyPath_chainlinkFresh() public {
        int256 lnRho = oracle.getRho();
        // rho = 2000/1000 = 2 → lnRho = ln(2)
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "lnRho != ln(2)");
    }

    function test_happyPath_storesLastRhoWad() public {
        oracle.getRho();
        assertEq(oracle.lastRhoWad(), 2e18, "lastRhoWad should be 2 WAD");
    }

    function test_happyPath_equalPrices() public {
        clFeed1 = new MockChainlinkFeed(PRICE_2, 8, block.timestamp); // Both $1000
        oracle = new SpreadPoolOracle(
            address(clFeed1), address(clFeed2), address(pyth),
            PYTH_FEED_1, PYTH_FEED_2, STALENESS, DEVIATION
        );
        int256 lnRho = oracle.getRho();
        assertEq(lnRho, 0, "lnRho should be 0 when prices equal");
    }

    function test_happyPath_consecutiveIdenticalCalls() public {
        int256 lnRho1 = oracle.getRho();
        int256 lnRho2 = oracle.getRho();
        assertEq(lnRho1, lnRho2, "identical consecutive calls");
    }

    function test_happyPath_rhoLessThanOne() public {
        // Feed1 < Feed2 → rho < 1 → lnRho < 0
        clFeed1 = new MockChainlinkFeed(PRICE_2, 8, block.timestamp); // $1000
        clFeed2 = new MockChainlinkFeed(PRICE_1, 8, block.timestamp); // $2000
        oracle = new SpreadPoolOracle(
            address(clFeed1), address(clFeed2), address(pyth),
            PYTH_FEED_1, PYTH_FEED_2, STALENESS, DEVIATION
        );
        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, -LN2_WAD, 1e9, "lnRho != -ln(2)");
    }

    function test_happyPath_differentDecimals() public {
        // Feed1 with 18 decimals, Feed2 with 8 decimals
        MockChainlinkFeed feed18 = new MockChainlinkFeed(int256(2000e18), 18, block.timestamp);
        MockChainlinkFeed feed8 = new MockChainlinkFeed(1000_00000000, 8, block.timestamp);
        oracle = new SpreadPoolOracle(
            address(feed18), address(feed8), address(pyth),
            PYTH_FEED_1, PYTH_FEED_2, STALENESS, DEVIATION
        );
        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "different decimals");
    }

    // ------------------------------------------------------------------
    // Precision cross-validation against Python math.log()
    // ------------------------------------------------------------------

    function test_precision_btcEthRatio() public {
        // BTC = $50,000, ETH = $3,000
        clFeed1 = new MockChainlinkFeed(50000_00000000, 8, block.timestamp);
        clFeed2 = new MockChainlinkFeed(3000_00000000, 8, block.timestamp);
        oracle = new SpreadPoolOracle(
            address(clFeed1), address(clFeed2), address(pyth),
            PYTH_FEED_1, PYTH_FEED_2, STALENESS, DEVIATION
        );

        int256 lnRho = oracle.getRho();
        // Python: math.log(50000/3000) = 2.8134107167600364
        int256 expected = 2_813_410_716_760_036_400;
        assertApproxEqAbs(lnRho, expected, 1e10, "BTC/ETH lnRho precision");
    }

    // ------------------------------------------------------------------
    // Staleness and Pyth fallback  [Section 7.3]
    // ------------------------------------------------------------------

    function test_fallback_chainlinkFeed1Stale() public {
        clFeed1.setUpdatedAt(block.timestamp - STALENESS - 1);
        _setupPythFeeds(PRICE_1, PRICE_2, -8);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "Pyth fallback (feed1 stale)");
    }

    function test_fallback_chainlinkFeed2Stale() public {
        clFeed2.setUpdatedAt(block.timestamp - STALENESS - 1);
        _setupPythFeeds(PRICE_1, PRICE_2, -8);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "Pyth fallback (feed2 stale)");
    }

    function test_fallback_bothChainlinkStale() public {
        _makeChainlinkStale();
        _setupPythFeeds(PRICE_1, PRICE_2, -8);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "Pyth fallback (both stale)");
    }

    function test_revert_bothSourcesStale() public {
        _makeChainlinkStale();
        pyth.setPrice(PYTH_FEED_1, PRICE_1, 0, -8, block.timestamp - STALENESS - 1);
        pyth.setPrice(PYTH_FEED_2, PRICE_2, 0, -8, block.timestamp - STALENESS - 1);

        vm.expectRevert(ISpreadPoolOracle.OracleStale.selector);
        oracle.getRho();
    }

    function test_revert_chainlinkStale_pythFeed1Stale() public {
        _makeChainlinkStale();
        pyth.setPrice(PYTH_FEED_1, PRICE_1, 0, -8, block.timestamp - STALENESS - 1);
        pyth.setPrice(PYTH_FEED_2, PRICE_2, 0, -8, block.timestamp);

        vm.expectRevert(ISpreadPoolOracle.OracleStale.selector);
        oracle.getRho();
    }

    function test_revert_chainlinkStale_pythFeed2Stale() public {
        _makeChainlinkStale();
        pyth.setPrice(PYTH_FEED_1, PRICE_1, 0, -8, block.timestamp);
        pyth.setPrice(PYTH_FEED_2, PRICE_2, 0, -8, block.timestamp - STALENESS - 1);

        vm.expectRevert(ISpreadPoolOracle.OracleStale.selector);
        oracle.getRho();
    }

    function test_revert_chainlinkStale_noPythData() public {
        _makeChainlinkStale();
        // MockPyth returns default PythPrice (price = 0) → OracleInvalidPrice
        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    function test_staleness_exactBoundary_fresh() public {
        // updatedAt = block.timestamp - STALENESS → exactly at boundary
        // block.timestamp <= updatedAt + STALENESS → fresh
        clFeed1.setUpdatedAt(block.timestamp - STALENESS);
        clFeed2.setUpdatedAt(block.timestamp - STALENESS);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "exact boundary should be fresh");
    }

    function test_staleness_oneSecondPast_stale() public {
        // Only feed1 stale, no Pyth data → OracleInvalidPrice (Pyth default price = 0)
        clFeed1.setUpdatedAt(block.timestamp - STALENESS - 1);
        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    // ------------------------------------------------------------------
    // Invalid prices
    // ------------------------------------------------------------------

    function test_revert_chainlinkNegativePrice_feed1() public {
        clFeed1.setPrice(-100);
        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    function test_revert_chainlinkNegativePrice_feed2() public {
        clFeed2.setPrice(-100);
        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    function test_revert_chainlinkZeroPrice_feed1() public {
        clFeed1.setPrice(0);
        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    function test_revert_chainlinkZeroPrice_feed2() public {
        clFeed2.setPrice(0);
        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    function test_revert_pythNegativePrice() public {
        _makeChainlinkStale();
        pyth.setPrice(PYTH_FEED_1, -100, 0, -8, block.timestamp);
        pyth.setPrice(PYTH_FEED_2, PRICE_2, 0, -8, block.timestamp);

        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    function test_revert_pythZeroPrice() public {
        _makeChainlinkStale();
        pyth.setPrice(PYTH_FEED_1, 0, 0, -8, block.timestamp);
        pyth.setPrice(PYTH_FEED_2, PRICE_2, 0, -8, block.timestamp);

        vm.expectRevert(ISpreadPoolOracle.OracleInvalidPrice.selector);
        oracle.getRho();
    }

    // ------------------------------------------------------------------
    // Deviation check  [Section 7.3]
    // ------------------------------------------------------------------

    function test_deviation_firstCall_skipsCheck() public {
        assertEq(oracle.lastRhoWad(), 0, "should start at zero");
        // First call with any valid rho should not revert
        oracle.getRho();
        assertGt(oracle.lastRhoWad(), 0, "lastRhoWad should be set");
    }

    function test_deviation_withinBounds_20pct_increase() public {
        oracle.getRho(); // baseline rho = 2

        // 20% increase: rho = 2.4 → deviation = 0.2 < 0.25
        clFeed1.setPriceAndTimestamp(2400_00000000, block.timestamp);
        int256 lnRho = oracle.getRho();
        assertTrue(lnRho > LN2_WAD, "lnRho should increase");
    }

    function test_deviation_withinBounds_20pct_decrease() public {
        oracle.getRho(); // baseline rho = 2

        // 20% decrease: rho = 1.6 → deviation = 0.2 < 0.25
        clFeed1.setPriceAndTimestamp(1600_00000000, block.timestamp);
        int256 lnRho = oracle.getRho();
        assertTrue(lnRho < LN2_WAD, "lnRho should decrease");
    }

    function test_deviation_exactBoundary_25pct() public {
        oracle.getRho(); // baseline rho = 2

        // Exactly 25%: rho = 2.5 → deviation = 0.5/2 = 0.25 (not > 0.25, passes)
        clFeed1.setPriceAndTimestamp(2500_00000000, block.timestamp);
        oracle.getRho(); // should not revert
    }

    function test_revert_deviation_justOver25pct() public {
        oracle.getRho(); // baseline rho = 2

        // Just over 25%: rho = 2.501 → deviation ≈ 0.2505 > 0.25
        clFeed1.setPriceAndTimestamp(2501_00000000, block.timestamp);
        vm.expectRevert(ISpreadPoolOracle.OracleDeviationTooLarge.selector);
        oracle.getRho();
    }

    function test_revert_deviation_30pct_increase() public {
        oracle.getRho(); // baseline rho = 2

        // 30% increase: rho = 2.6
        clFeed1.setPriceAndTimestamp(2600_00000000, block.timestamp);
        vm.expectRevert(ISpreadPoolOracle.OracleDeviationTooLarge.selector);
        oracle.getRho();
    }

    function test_revert_deviation_30pct_decrease() public {
        oracle.getRho(); // baseline rho = 2

        // 30% decrease: rho = 1.4
        clFeed1.setPriceAndTimestamp(1400_00000000, block.timestamp);
        vm.expectRevert(ISpreadPoolOracle.OracleDeviationTooLarge.selector);
        oracle.getRho();
    }

    function test_deviation_crossSource_withinBounds() public {
        oracle.getRho(); // baseline from Chainlink, rho = 2

        // Switch to Pyth fallback with same rho
        _makeChainlinkStale();
        _setupPythFeeds(PRICE_1, PRICE_2, -8);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "cross-source same rho");
    }

    // ------------------------------------------------------------------
    // Pyth exponent handling
    // ------------------------------------------------------------------

    function test_pyth_expo_minus8() public {
        _makeChainlinkStale();
        _setupPythFeeds(PRICE_1, PRICE_2, -8);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "expo -8");
    }

    function test_pyth_expo_minus6() public {
        _makeChainlinkStale();
        // $2000 at 6 decimals = 2000_000000, $1000 = 1000_000000
        _setupPythFeeds(2000_000000, 1000_000000, -6);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "expo -6");
    }

    function test_pyth_expo_minus18() public {
        _makeChainlinkStale();
        // WAD-native: $2 and $1 (small prices to fit int64)
        int64 p1 = 2_000000000000000000; // 2e18
        int64 p2 = 1_000000000000000000; // 1e18
        _setupPythFeeds(p1, p2, -18);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "expo -18");
    }

    function test_pyth_expo_zero() public {
        _makeChainlinkStale();
        // Whole-number prices: $2000 and $1000
        _setupPythFeeds(2000, 1000, 0);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "expo 0");
    }

    function test_pyth_expo_absGreaterThan18() public {
        _makeChainlinkStale();
        // expo = -20: absExpo > 18, exercises the division branch
        // p1 = 2e14, p2 = 1e14 → WAD prices: 2e14/100 = 2e12, 1e14/100 = 1e12
        // rho = 2e12.divWad(1e12) = 2e18 → ln(2)
        int64 p1 = 200_000_000_000_000; // 2e14
        int64 p2 = 100_000_000_000_000; // 1e14
        _setupPythFeeds(p1, p2, -20);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "expo -20 (absExpo > 18)");
    }

    function test_pyth_expo_positive_nonzero() public {
        _makeChainlinkStale();
        // expo = 2: price in hundreds
        // p1 = 20 (represents 2000), p2 = 10 (represents 1000)
        // priceWad = 20 * 10^(18+2) = 20 * 10^20 = 2e21 = 2000 WAD
        _setupPythFeeds(20, 10, 2);

        int256 lnRho = oracle.getRho();
        assertApproxEqAbs(lnRho, LN2_WAD, 1e9, "expo +2");
    }

    // ------------------------------------------------------------------
    // Fuzz
    // ------------------------------------------------------------------

    /// @notice lnRho sign must match the price ratio direction.
    function testFuzz_lnRhoSignMatchesRatio(uint64 p1Raw, uint64 p2Raw) public {
        // Bound to valid positive prices (avoid zero).
        int256 p1 = int256(uint256(bound(p1Raw, 1, 1e12)));
        int256 p2 = int256(uint256(bound(p2Raw, 1, 1e12)));

        clFeed1 = new MockChainlinkFeed(p1, 8, block.timestamp);
        clFeed2 = new MockChainlinkFeed(p2, 8, block.timestamp);
        // Use max deviation to avoid revert on extreme ratios.
        oracle = new SpreadPoolOracle(
            address(clFeed1), address(clFeed2), address(pyth),
            PYTH_FEED_1, PYTH_FEED_2, STALENESS, type(uint256).max
        );

        int256 lnRho = oracle.getRho();

        if (p1 > p2) {
            assertTrue(lnRho > 0, "p1 > p2 => lnRho > 0");
        } else if (p1 < p2) {
            assertTrue(lnRho < 0, "p1 < p2 => lnRho < 0");
        } else {
            assertEq(lnRho, 0, "p1 == p2 => lnRho == 0");
        }
    }

    /// @notice Swapping feed order negates lnRho (antisymmetry).
    function testFuzz_lnRhoAntisymmetry(uint64 p1Raw, uint64 p2Raw) public {
        // Bound to avoid extreme ratios where divWad rounding accumulates in lnWad.
        int256 p1 = int256(uint256(bound(p1Raw, 1e4, 1e12)));
        int256 p2 = int256(uint256(bound(p2Raw, 1e4, 1e12)));

        // Oracle with p1, p2
        MockChainlinkFeed f1 = new MockChainlinkFeed(p1, 8, block.timestamp);
        MockChainlinkFeed f2 = new MockChainlinkFeed(p2, 8, block.timestamp);
        SpreadPoolOracle o1 = new SpreadPoolOracle(
            address(f1), address(f2), address(pyth),
            PYTH_FEED_1, PYTH_FEED_2, STALENESS, type(uint256).max
        );

        // Oracle with p2, p1 (swapped)
        SpreadPoolOracle o2 = new SpreadPoolOracle(
            address(f2), address(f1), address(pyth),
            PYTH_FEED_1, PYTH_FEED_2, STALENESS, type(uint256).max
        );

        int256 lnRho1 = o1.getRho();
        int256 lnRho2 = o2.getRho();

        // ln(p1/p2) + ln(p2/p1) = 0 → lnRho1 + lnRho2 ≈ 0
        int256 sum = lnRho1 + lnRho2;
        int256 diff = sum > 0 ? sum : -sum;
        // Tolerance for WAD rounding in divWad and lnWad across extreme ratios.
        // forge-lint: disable-next-line(unsafe-typecast)
        assertLe(uint256(diff), 1e10, "antisymmetry: lnRho(p1/p2) + lnRho(p2/p1) ~ 0");
    }
}
