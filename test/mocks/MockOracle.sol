// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {ISpreadPoolOracle} from "../../src/interfaces/ISpreadPoolOracle.sol";

/// @title MockOracle
/// @notice Configurable mock oracle for hook integration testing.
contract MockOracle is ISpreadPoolOracle {
    int256 public lnRho;

    constructor(int256 _lnRho) {
        lnRho = _lnRho;
    }

    function setLnRho(int256 _lnRho) external {
        lnRho = _lnRho;
    }

    function getRho() external view override returns (int256) {
        return lnRho;
    }
}
