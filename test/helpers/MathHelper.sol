// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {SpreadPoolMath} from "../../src/SpreadPoolMath.sol";
import {FixedPointMathLib} from "solady/utils/FixedPointMathLib.sol";

/// @title MathHelper
/// @notice Exposes SpreadPoolMath and Solady math as external calls for
///         cross-validation against the Python WAD math implementation.
///         Test helper only — not for production use.
contract MathHelper {
    function expWad(int256 x) external pure returns (int256) {
        return FixedPointMathLib.expWad(x);
    }

    function lnWad(int256 x) external pure returns (int256) {
        return FixedPointMathLib.lnWad(x);
    }

    function splitFraction(int256 lnR, uint8 n) external pure returns (uint256) {
        return SpreadPoolMath.splitFraction(lnR, n);
    }

    function computeAlpha(uint256 deltaT, uint256 halfLife) external pure returns (int256) {
        return SpreadPoolMath.computeAlpha(deltaT, halfLife);
    }

    function updateEma(int256 emaLnOld, int256 lnRhoNow, int256 alpha) external pure returns (int256) {
        return SpreadPoolMath.updateEma(emaLnOld, lnRhoNow, alpha);
    }

    function divWad(uint256 a, uint256 b) external pure returns (uint256) {
        return FixedPointMathLib.divWad(a, b);
    }

    function mulWad(uint256 a, uint256 b) external pure returns (uint256) {
        return FixedPointMathLib.mulWad(a, b);
    }
}
