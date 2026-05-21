// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

/// @notice Minimal Pyth price struct (matches pyth-sdk-solidity).
struct PythPrice {
    int64 price;
    uint64 conf;
    int32 expo;
    uint256 publishTime;
}

/// @title IPyth
/// @notice Minimal interface for the Pyth Network oracle.
interface IPyth {
    /// @notice Returns the latest price for a given feed, without staleness checks.
    function getPriceUnsafe(bytes32 id) external view returns (PythPrice memory price);
}
