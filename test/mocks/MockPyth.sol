// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {IPyth, PythPrice} from "../../src/interfaces/IPyth.sol";

/// @title MockPyth
/// @notice Configurable mock of the Pyth Network oracle for testing.
contract MockPyth is IPyth {
    mapping(bytes32 => PythPrice) private _prices;

    /// @notice Set the price for a given feed ID.
    function setPrice(bytes32 id, int64 price_, uint64 conf_, int32 expo_, uint256 publishTime_) external {
        _prices[id] = PythPrice({price: price_, conf: conf_, expo: expo_, publishTime: publishTime_});
    }

    /// @notice Update only the publish time for a given feed ID.
    function setPublishTime(bytes32 id, uint256 publishTime_) external {
        _prices[id].publishTime = publishTime_;
    }

    /// @inheritdoc IPyth
    function getPriceUnsafe(bytes32 id) external view override returns (PythPrice memory price) {
        return _prices[id];
    }
}
