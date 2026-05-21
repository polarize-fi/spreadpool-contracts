// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {SpreadPoolMath} from "../src/SpreadPoolMath.sol";

/// @dev Wrapper to call library functions externally (needed for vm.expectRevert).
contract MathHarness {
    function computeMintA(uint256 D, uint256 V, uint256 sA, uint256 fR) external pure returns (uint256) {
        return SpreadPoolMath.computeMintA(D, V, sA, fR);
    }

    function computeMintB(uint256 D, uint256 V, uint256 sB, uint256 fR) external pure returns (uint256) {
        return SpreadPoolMath.computeMintB(D, V, sB, fR);
    }
}

/// @title SpreadPoolMathTest
/// @notice Exhaustive unit and fuzz tests for SpreadPoolMath.
contract SpreadPoolMathTest is Test {
    uint256 constant WAD = 1e18;
    int256 constant LN2_WAD = 693_147_180_559_945_309;

    // Tolerance for comparing WAD values: 1e6 = 12 digits of precision
    uint256 constant TOLERANCE = 1e6;

    MathHarness harness;

    function setUp() public {
        harness = new MathHarness();
    }

    // ------------------------------------------------------------------
    // Helper: approximate equality for WAD values
    // ------------------------------------------------------------------

    function assertApproxEqWad(uint256 a, uint256 b, string memory label) internal pure {
        uint256 diff = a > b ? a - b : b - a;
        require(diff <= TOLERANCE, string.concat(label, ": diff too large"));
    }

    function assertApproxEqWadSigned(int256 a, int256 b, string memory label) internal pure {
        int256 diff = a > b ? a - b : b - a;
        // forge-lint: disable-next-line(unsafe-typecast)
        require(diff <= int256(TOLERANCE), string.concat(label, ": diff too large"));
    }

    // ==================================================================
    // splitFraction tests  [Section 2.2]
    // ==================================================================

    function test_splitFraction_neutral() public pure {
        // r = 1 => lnR = 0 => f(r) = 0.5
        uint256 fR = SpreadPoolMath.splitFraction(0, 6);
        assertEq(fR, WAD / 2, "f(1) should be 0.5");
    }

    function test_splitFraction_r08() public pure {
        // r=0.8, n=6: f(r) ≈ 0.207697
        int256 lnR = -223_143_551_314_209_696; // ln(0.8) * WAD
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertApproxEqWad(fR, 207_697_378_429_085_824, "f(0.8)");
    }

    function test_splitFraction_r12() public pure {
        // r=1.2, n=6: f(r) ≈ 0.749121
        int256 lnR = 182_321_556_793_954_592; // ln(1.2) * WAD
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertApproxEqWad(fR, 749_120_919_702_638_080, "f(1.2)");
    }

    function test_splitFraction_r05() public pure {
        // r=0.5, n=6: f(r) ≈ 0.01538
        int256 lnR = -693_147_180_559_945_344; // ln(0.5) * WAD
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertApproxEqWad(fR, 15_384_615_384_615_386, "f(0.5)");
    }

    function test_splitFraction_r20() public pure {
        // r=2.0, n=6: f(r) ≈ 0.98462
        int256 lnR = 693_147_180_559_945_344; // ln(2.0) * WAD
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertApproxEqWad(fR, 984_615_384_615_384_704, "f(2.0)");
    }

    function test_splitFraction_r105() public pure {
        // r=1.05, n=6: f(r) ≈ 0.572667
        int256 lnR = 48_790_164_169_432_048;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertApproxEqWad(fR, 572_667_038_628_849_920, "f(1.05)");
    }

    function test_splitFraction_r095() public pure {
        // r=0.95, n=6: f(r) ≈ 0.423662
        int256 lnR = -51_293_294_387_550_576;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertApproxEqWad(fR, 423_661_648_467_627_520, "f(0.95)");
    }

    function test_splitFraction_differentN() public pure {
        // n=2, r=1.2: f(r) = 1.2^2 / (1.2^2 + 1) = 1.44 / 2.44 ≈ 0.590164
        int256 lnR = 182_321_556_793_954_592;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 2);
        assertApproxEqWad(fR, 590_163_934_426_229_508, "f(1.2,n=2)");
    }

    function test_splitFraction_n1() public pure {
        // n=1, r=2: f(r) = 2 / 3 ≈ 0.666667
        int256 lnR = 693_147_180_559_945_344;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 1);
        assertApproxEqWad(fR, 666_666_666_666_666_666, "f(2,n=1)");
    }

    // -- Symmetry property --

    function test_splitFraction_symmetry() public pure {
        // f(lnR) + f(-lnR) = 1 since f(1/r) = 1 - f(r)
        int256 lnR = 182_321_556_793_954_592; // ln(1.2)
        uint256 fPos = SpreadPoolMath.splitFraction(lnR, 6);
        uint256 fNeg = SpreadPoolMath.splitFraction(-lnR, 6);
        assertApproxEqWad(fPos + fNeg, WAD, "symmetry at ln(1.2)");
    }

    function testFuzz_splitFraction_symmetry(int64 lnRRaw) public pure {
        // Bound lnR to a reasonable range: |lnR| < 6e18 (r between ~0.002 and ~400)
        // For n=6, n*lnR must stay within expWad domain (~[-42e18, 135e18])
        int256 lnR = int256(lnRRaw) % 6e18;
        uint256 fPos = SpreadPoolMath.splitFraction(lnR, 6);
        uint256 fNeg = SpreadPoolMath.splitFraction(-lnR, 6);
        uint256 sum = fPos + fNeg;
        uint256 diff = sum > WAD ? sum - WAD : WAD - sum;
        assertLe(diff, 1e9, "symmetry must hold within tolerance");
    }

    // -- Edge: extreme values --

    function test_splitFraction_veryLargeLnR() public pure {
        // r very large => f(r) approaches 1
        int256 lnR = 5e18; // r ≈ 148
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertGt(fR, WAD * 99 / 100, "f(very large r) > 0.99");
        assertLt(fR, WAD, "f(r) < 1 always");
    }

    function test_splitFraction_verySmallLnR() public pure {
        // r very small => f(r) approaches 0
        int256 lnR = -5e18;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertLt(fR, WAD / 100, "f(very small r) < 0.01");
        assertGt(fR, 0, "f(r) > 0 always");
    }

    function testFuzz_splitFraction_bounded(int64 lnRRaw) public pure {
        int256 lnR = int256(lnRRaw) % 6e18;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        assertGt(fR, 0, "f(r) > 0");
        assertLt(fR, WAD, "f(r) < 1");
    }

    // -- Edge: n=0 (every input gives f=0.5) --

    function test_splitFraction_n0() public pure {
        // n=0: r^0 = 1, so f = 1/(1+1) = 0.5 regardless of lnR
        uint256 fR = SpreadPoolMath.splitFraction(1e18, 0);
        assertEq(fR, WAD / 2, "n=0 always gives 0.5");
    }

    // ==================================================================
    // computeAlpha tests  [Section 4.2]
    // ==================================================================

    function test_computeAlpha_zero() public pure {
        // dt=0 => alpha=0 (no update)
        int256 alpha = SpreadPoolMath.computeAlpha(0, 604_800);
        assertEq(alpha, 0, "alpha(0) should be 0");
    }

    function test_computeAlpha_oneSecond() public pure {
        // dt=1s, halfLife=604800: alpha ≈ 1.146e-6
        int256 alpha = SpreadPoolMath.computeAlpha(1, 604_800);
        assertApproxEqWadSigned(alpha, 1_146_076_030_633, "alpha(1s)");
    }

    function test_computeAlpha_oneHour() public pure {
        // dt=3600s: alpha ≈ 0.004117
        int256 alpha = SpreadPoolMath.computeAlpha(3600, 604_800);
        assertApproxEqWadSigned(alpha, 4_117_376_341_702_616, "alpha(1h)");
    }

    function test_computeAlpha_oneDay() public pure {
        // dt=86400s: alpha ≈ 0.094276
        int256 alpha = SpreadPoolMath.computeAlpha(86_400, 604_800);
        assertApproxEqWadSigned(alpha, 94_276_335_736_093_280, "alpha(1d)");
    }

    function test_computeAlpha_halfLife() public pure {
        // dt = halfLife => alpha = 0.5
        int256 alpha = SpreadPoolMath.computeAlpha(604_800, 604_800);
        // forge-lint: disable-next-line(unsafe-typecast)
        assertApproxEqWadSigned(alpha, int256(WAD / 2), "alpha(halfLife)");
    }

    function test_computeAlpha_veryLarge() public pure {
        // dt = 10 * halfLife => alpha ≈ 0.999023
        int256 alpha = SpreadPoolMath.computeAlpha(6_048_000, 604_800);
        assertApproxEqWadSigned(alpha, 999_023_437_500_000_000, "alpha(10*halfLife)");
    }

    function testFuzz_computeAlpha_bounded(uint32 dt) public pure {
        // Alpha should be in [0, WAD) for any dt
        int256 alpha = SpreadPoolMath.computeAlpha(uint256(dt), 604_800);
        assertGe(alpha, 0, "alpha >= 0");
        // forge-lint: disable-next-line(unsafe-typecast)
        assertLe(alpha, int256(WAD), "alpha <= WAD");
    }

    // ==================================================================
    // updateEma tests  [Section 4.3]
    // ==================================================================

    function test_updateEma_alphaZero() public pure {
        // alpha=0 => EMA doesn't change
        int256 emaOld = 3e18;
        int256 lnRhoNow = 4e18;
        int256 emaNew = SpreadPoolMath.updateEma(emaOld, lnRhoNow, 0);
        assertEq(emaNew, emaOld, "alpha=0: no change");
    }

    function test_updateEma_alphaWad() public pure {
        // alpha=WAD => EMA jumps to lnRhoNow
        int256 emaOld = 3e18;
        int256 lnRhoNow = 4e18;
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 emaNew = SpreadPoolMath.updateEma(emaOld, lnRhoNow, int256(WAD));
        assertEq(emaNew, lnRhoNow, "alpha=WAD: jump to new");
    }

    function test_updateEma_halfWeight() public pure {
        // alpha=0.5 => EMA = average of old and new
        int256 emaOld = 2e18;
        int256 lnRhoNow = 4e18;
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 emaNew = SpreadPoolMath.updateEma(emaOld, lnRhoNow, int256(WAD / 2));
        assertEq(emaNew, 3e18, "alpha=0.5: average");
    }

    function test_updateEma_negative() public pure {
        // Works with negative values
        int256 emaOld = -1e18;
        int256 lnRhoNow = 1e18;
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 emaNew = SpreadPoolMath.updateEma(emaOld, lnRhoNow, int256(WAD / 2));
        assertEq(emaNew, 0, "negative to positive midpoint");
    }

    function testFuzz_updateEma_interpolation(int64 emaOldRaw, int64 lnRhoRaw, uint64 alphaRaw) public pure {
        // Bound alpha to [0, WAD]
        int256 alpha = int256(uint256(alphaRaw) % (WAD + 1));
        int256 emaOld = int256(emaOldRaw);
        int256 lnRhoNow = int256(lnRhoRaw);
        int256 emaNew = SpreadPoolMath.updateEma(emaOld, lnRhoNow, alpha);

        // Result should be between emaOld and lnRhoNow (or equal to one)
        if (emaOld <= lnRhoNow) {
            assertGe(emaNew, emaOld - 1, "ema >= old (within rounding)");
            assertLe(emaNew, lnRhoNow + 1, "ema <= new (within rounding)");
        } else {
            assertGe(emaNew, lnRhoNow - 1, "ema >= new (within rounding)");
            assertLe(emaNew, emaOld + 1, "ema <= old (within rounding)");
        }
    }

    // ==================================================================
    // computeMintA tests  [Section 6.1]
    // ==================================================================

    function test_computeMintA_neutral() public pure {
        // V=100k, S_A=50k, D=1k, f(r)=0.5
        // d_A = 1000 * 50000 / (101000 * 0.5 - 1000) = 50M / 49500 ≈ 1010.101...
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 D = 1_000e18;
        uint256 fR = WAD / 2;
        uint256 dA = SpreadPoolMath.computeMintA(D, V, sA, fR);
        // Expected: ~1010.101010... tokens
        assertApproxEqWad(dA, 1_010_101_010_101_010_169_856, "mintA neutral");
    }

    function test_computeMintA_biased() public pure {
        // r=1.2: f(r)≈0.749121, more allocated to A side => less dilution
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 D = 1_000e18;
        // Compute fR for r=1.2
        int256 lnR = 182_321_556_793_954_592;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        uint256 dA = SpreadPoolMath.computeMintA(D, V, sA, fR);
        // When f(r) is larger, minting A is cheaper (fewer tokens per D)
        assertApproxEqWad(dA, 669_691_772_536_411_521_024, "mintA r=1.2");
    }

    function test_computeMintA_revert_depositTooLarge() public {
        // Deposit exceeding max: D >= V * f(r) / (1 - f(r))
        // At f(r)=0.5, max D < V = 100000
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 D = 100_000e18; // Equal to V, should revert at neutral
        uint256 fR = WAD / 2;
        vm.expectRevert(SpreadPoolMath.DepositTooLarge.selector);
        harness.computeMintA(D, V, sA, fR);
    }

    function test_computeMintA_revert_depositSlightlyOverMax() public {
        // At neutral f(r)=0.5: denom = (V+D)*0.5 - D = V/2 + D/2 - D = V/2 - D/2
        // Reverts when D >= V
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 D = V + 1; // Just over
        uint256 fR = WAD / 2;
        vm.expectRevert(SpreadPoolMath.DepositTooLarge.selector);
        harness.computeMintA(D, V, sA, fR);
    }

    // ==================================================================
    // computeMintB tests  [Section 6.1]
    // ==================================================================

    function test_computeMintB_neutral() public pure {
        // Symmetric to mintA at neutral
        uint256 V = 100_000e18;
        uint256 sB = 50_000e18;
        uint256 D = 1_000e18;
        uint256 fR = WAD / 2;
        uint256 dB = SpreadPoolMath.computeMintB(D, V, sB, fR);
        assertApproxEqWad(dB, 1_010_101_010_101_010_169_856, "mintB neutral");
    }

    function test_computeMintB_revert_depositTooLarge() public {
        uint256 V = 100_000e18;
        uint256 sB = 50_000e18;
        uint256 D = 100_000e18;
        uint256 fR = WAD / 2;
        vm.expectRevert(SpreadPoolMath.DepositTooLarge.selector);
        harness.computeMintB(D, V, sB, fR);
    }

    // ==================================================================
    // computeBurnA tests  [Section 6.2]
    // ==================================================================

    function test_computeBurnA_neutral() public pure {
        // V=100k, S_A=50k, d=1000, f(r)=0.5
        // usdc_out = 1000 * 100000 * 0.5 / 50000 = 1000
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 d = 1_000e18;
        uint256 fR = WAD / 2;
        uint256 out = SpreadPoolMath.computeBurnA(d, V, sA, fR);
        assertApproxEqWad(out, 1_000e18, "burnA neutral");
    }

    function test_computeBurnA_biased() public pure {
        // r=1.2: f(r)≈0.749121 => A side has more value
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 d = 1_000e18;
        int256 lnR = 182_321_556_793_954_592;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        uint256 out = SpreadPoolMath.computeBurnA(d, V, sA, fR);
        // Should get more than 1000 since A side is overweight
        assertGt(out, 1_000e18, "burnA r=1.2 > neutral");
        assertApproxEqWad(out, 1_498_241_839_405_276_332_032, "burnA r=1.2");
    }

    function test_computeBurnA_fullSupply() public pure {
        // Burning entire supply returns V_A
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 d = sA; // burn all
        uint256 fR = WAD / 2;
        uint256 out = SpreadPoolMath.computeBurnA(d, V, sA, fR);
        // Should return V * f(r) = 50000
        assertApproxEqWad(out, 50_000e18, "burnA full supply");
    }

    // ==================================================================
    // computeBurnB tests  [Section 6.2]
    // ==================================================================

    function test_computeBurnB_neutral() public pure {
        uint256 V = 100_000e18;
        uint256 sB = 50_000e18;
        uint256 d = 1_000e18;
        uint256 fR = WAD / 2;
        uint256 out = SpreadPoolMath.computeBurnB(d, V, sB, fR);
        assertApproxEqWad(out, 1_000e18, "burnB neutral");
    }

    function test_computeBurnB_fullSupply() public pure {
        uint256 V = 100_000e18;
        uint256 sB = 50_000e18;
        uint256 d = sB;
        uint256 fR = WAD / 2;
        uint256 out = SpreadPoolMath.computeBurnB(d, V, sB, fR);
        assertApproxEqWad(out, 50_000e18, "burnB full supply");
    }

    // ==================================================================
    // Mint-then-burn round-trip  [Section 6]
    // ==================================================================

    function test_mintBurn_roundTrip_neutral() public pure {
        // Mint, then immediately burn. Should get back less than deposited
        // due to post-mint NAV pricing.
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 D = 1_000e18;
        uint256 fR = WAD / 2;

        // Mint
        uint256 dA = SpreadPoolMath.computeMintA(D, V, sA, fR);
        uint256 newV = V + D;
        // forge-lint: disable-next-line(mixed-case-variable)
        uint256 newSA = sA + dA;

        // Immediately burn the minted tokens
        uint256 returned = SpreadPoolMath.computeBurnA(dA, newV, newSA, fR);

        // Should get back exactly D (post-mint NAV = D/dA by construction)
        assertApproxEqWad(returned, D, "round-trip returns deposit");
    }

    function testFuzz_mintBurn_roundTrip(uint64 dRaw) public pure {
        // Fuzz: mint then burn should return approximately D
        uint256 V = 100_000e18;
        uint256 sA = 50_000e18;
        uint256 fR = WAD / 2;
        // Bound D to [1e18, V/2] to avoid deposit-too-large
        uint256 D = uint256(dRaw) % (V / 2);
        if (D < 1e18) D = 1e18;

        uint256 dA = SpreadPoolMath.computeMintA(D, V, sA, fR);
        uint256 newV = V + D;
        // forge-lint: disable-next-line(mixed-case-variable)
        uint256 newSA = sA + dA;
        uint256 returned = SpreadPoolMath.computeBurnA(dA, newV, newSA, fR);

        // Allow small rounding error (proportional to D)
        uint256 diff = returned > D ? returned - D : D - returned;
        assertLe(diff, D / 1e12 + 1, "round-trip within rounding");
    }

    // ==================================================================
    // Conservation: V_A + V_B = V  [Section 3.4]
    // ==================================================================

    function testFuzz_conservation(int64 lnRRaw) public pure {
        int256 lnR = int256(lnRRaw) % 6e18;
        uint256 V = 100_000e18;
        uint256 fR = SpreadPoolMath.splitFraction(lnR, 6);
        // V_A = V * f(r), V_B = V * (1 - f(r))
        uint256 vA = (V * fR) / WAD;
        uint256 vB = (V * (WAD - fR)) / WAD;
        uint256 sum = vA + vB;
        uint256 diff = sum > V ? sum - V : V - sum;
        // Rounding error from two divisions by WAD
        assertLe(diff, 2, "V_A + V_B = V within rounding");
    }

    // ==================================================================
    // Monotonicity of splitFraction
    // ==================================================================

    function testFuzz_splitFraction_monotonic(int64 aRaw, int64 bRaw) public pure {
        int256 a = int256(aRaw) % 6e18;
        int256 b = int256(bRaw) % 6e18;
        uint256 fA = SpreadPoolMath.splitFraction(a, 6);
        uint256 fB = SpreadPoolMath.splitFraction(b, 6);
        if (a >= b) {
            assertGe(fA, fB, "monotonic: a >= b => f(a) >= f(b)");
        } else {
            assertLe(fA, fB, "monotonic: a < b => f(a) <= f(b)");
        }
    }
}
