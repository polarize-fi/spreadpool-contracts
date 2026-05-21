// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";

/// @title SpreadPoolMath
/// @notice Pure math library for the SpreadPool protocol.
/// @dev All values are WAD-scaled (1e18) unless noted otherwise.
///      References are to whitepaper/spreadpool.md sections.
library SpreadPoolMath {
    using FixedPointMathLib for uint256;
    using FixedPointMathLib for int256;

    /// @dev 1e18 — the WAD unit used throughout.
    uint256 internal constant WAD = 1e18;

    /// @dev ln(2) in WAD scale ≈ 0.693147180559945309  [Section 4.2]
    int256 internal constant LN2_WAD = 693_147_180_559_945_309;

    /// @notice Deposit exceeds the maximum for the given vault state.
    error DepositTooLarge();

    // ------------------------------------------------------------------
    // Split function  [Section 2.2]
    // ------------------------------------------------------------------

    /// @notice Computes the Token-A fraction of the vault.
    /// @dev f(r) = r^n / (r^n + 1), computed as exp(n·lnR) / (exp(n·lnR) + 1).
    ///      The input is lnR = ln(r) so we avoid an unnecessary exp/ln round-trip.
    ///      Equivalent to the logistic sigmoid σ(n·ln(r)).  [Section 2.2]
    /// @param lnR  ln(r) in WAD, where r = exp(ln(ρ) − EMA_ln).
    /// @param n    Split-function exponent (e.g. 6).
    /// @return fR  The fraction V_A / V, in WAD (0 < fR < WAD).
    function splitFraction(int256 lnR, uint8 n) internal pure returns (uint256 fR) {
        // r^n = exp(n · ln(r))
        int256 nLnR = int256(uint256(n)) * lnR;
        // Solady expWad is valid for inputs in ~[-42.14e18, 135.3e18].
        // For n=6 and realistic lnR this is well within range.
        uint256 rN = uint256(FixedPointMathLib.expWad(nLnR));
        // f(r) = rN / (rN + WAD)
        fR = rN.divWad(rN + WAD);
    }

    // ------------------------------------------------------------------
    // EMA  [Section 4.2 – 4.3]
    // ------------------------------------------------------------------

    /// @notice Computes the EMA decay factor α for a given time interval.
    /// @dev α = 1 − exp(−ln(2) · Δt / λ)  [Section 4.2]
    /// @param deltaT   Time elapsed since last update, in seconds.
    /// @param halfLife  EMA half-life λ, in seconds (e.g. 604800 for 7 days).
    /// @return alpha    Decay factor in WAD (0 ≤ α ≤ ~1e18).
    function computeAlpha(uint256 deltaT, uint256 halfLife) internal pure returns (int256 alpha) {
        // Casting safe: deltaT and halfLife are bounded by realistic timestamps (< 2^128).
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 exponent = -(LN2_WAD * int256(deltaT) / int256(halfLife));
        // forge-lint: disable-next-line(unsafe-typecast)
        alpha = int256(WAD) - FixedPointMathLib.expWad(exponent);
    }

    /// @notice Updates the EMA of ln(ρ).
    /// @dev EMA_new = α · ln(ρ_now) + (1 − α) · EMA_old  [Section 4.3]
    /// @param emaLnOld  Previous EMA value (WAD).
    /// @param lnRhoNow  Current ln(ρ) (WAD).
    /// @param alpha     Decay factor from computeAlpha (WAD).
    /// @return emaLnNew Updated EMA value (WAD).
    function updateEma(int256 emaLnOld, int256 lnRhoNow, int256 alpha) internal pure returns (int256 emaLnNew) {
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 oneMinusAlpha = int256(WAD) - alpha;
        // forge-lint: disable-next-line(unsafe-typecast)
        emaLnNew = (alpha * lnRhoNow + oneMinusAlpha * emaLnOld) / int256(WAD);
    }

    // ------------------------------------------------------------------
    // Mint formulas  [Section 6.1]
    // ------------------------------------------------------------------

    /// @notice Computes tokens to mint on side A for a deposit of D.
    /// @dev d_A = D · S_A / ((V + D) · f(r) − D)  [Section 6.1]
    ///      Uses post-mint NAV pricing so the minter pays a price reflecting
    ///      their own deposit's impact on the vault.
    /// @param D   Deposit amount (WAD-scaled).
    /// @param V   Current vault value (WAD-scaled).
    /// @param sA  Current Token-A supply (WAD-scaled, 18 decimals).
    /// @param fR  Current split fraction f(r) (WAD).
    /// @return dA Tokens to mint (WAD-scaled).
    function computeMintA(uint256 D, uint256 V, uint256 sA, uint256 fR) internal pure returns (uint256 dA) {
        // denominator = (V + D) · f(r) − D
        uint256 vPlusD = V + D;
        uint256 numeratorComponent = vPlusD.mulWad(fR);
        if (numeratorComponent <= D) revert DepositTooLarge();
        uint256 denom = numeratorComponent - D;
        dA = D.mulDiv(sA, denom);
    }

    /// @notice Computes tokens to mint on side B for a deposit of D.
    /// @dev d_B = D · S_B / ((V + D) · (1 − f(r)) − D)  [Section 6.1]
    /// @param D   Deposit amount (WAD-scaled).
    /// @param V   Current vault value (WAD-scaled).
    /// @param sB  Current Token-B supply (WAD-scaled, 18 decimals).
    /// @param fR  Current split fraction f(r) (WAD).
    /// @return dB Tokens to mint (WAD-scaled).
    function computeMintB(uint256 D, uint256 V, uint256 sB, uint256 fR) internal pure returns (uint256 dB) {
        // denominator = (V + D) · (1 − f(r)) − D
        uint256 oneMinusFr = WAD - fR;
        uint256 vPlusD = V + D;
        uint256 numeratorComponent = vPlusD.mulWad(oneMinusFr);
        if (numeratorComponent <= D) revert DepositTooLarge();
        uint256 denom = numeratorComponent - D;
        dB = D.mulDiv(sB, denom);
    }

    // ------------------------------------------------------------------
    // Burn formulas  [Section 6.2]
    // ------------------------------------------------------------------

    /// @notice Computes collateral returned when burning d tokens of side A.
    /// @dev collateral_out = d · V · f(r) / S_A  [Section 6.2]
    /// @param d   Tokens to burn (WAD-scaled).
    /// @param V   Current vault value (WAD-scaled).
    /// @param sA  Current Token-A supply (WAD-scaled).
    /// @param fR  Current split fraction f(r) (WAD).
    /// @return collateralOut  Collateral returned (WAD-scaled).
    function computeBurnA(uint256 d, uint256 V, uint256 sA, uint256 fR) internal pure returns (uint256 collateralOut) {
        // d · V · f(r) / S_A
        // = d · (V · f(r)) / S_A
        uint256 vTimesF = V.mulWad(fR);
        collateralOut = d.mulDiv(vTimesF, sA);
    }

    /// @notice Computes collateral returned when burning d tokens of side B.
    /// @dev collateral_out = d · V · (1 − f(r)) / S_B  [Section 6.2]
    /// @param d   Tokens to burn (WAD-scaled).
    /// @param V   Current vault value (WAD-scaled).
    /// @param sB  Current Token-B supply (WAD-scaled).
    /// @param fR  Current split fraction f(r) (WAD).
    /// @return collateralOut  Collateral returned (WAD-scaled).
    function computeBurnB(uint256 d, uint256 V, uint256 sB, uint256 fR) internal pure returns (uint256 collateralOut) {
        uint256 oneMinusFr = WAD - fR;
        uint256 vTimesOneMinusF = V.mulWad(oneMinusFr);
        collateralOut = d.mulDiv(vTimesOneMinusF, sB);
    }
}
