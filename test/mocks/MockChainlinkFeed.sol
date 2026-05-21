// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

/// @title MockChainlinkFeed
/// @notice Configurable mock of Chainlink's AggregatorV3Interface for testing.
contract MockChainlinkFeed {
    int256 public price;
    uint256 public updatedAt;
    uint8 public decimals_;
    uint80 public roundId;

    // forge-lint: disable-next-line(mixed-case-variable)
    constructor(int256 price_, uint8 decimals__, uint256 updatedAt_) {
        price = price_;
        decimals_ = decimals__;
        updatedAt = updatedAt_;
        roundId = 1;
    }

    function decimals() external view returns (uint8) {
        return decimals_;
    }

    function latestRoundData()
        external
        view
        returns (uint80 roundId_, int256 answer, uint256 startedAt, uint256 updatedAt_, uint80 answeredInRound)
    {
        return (roundId, price, updatedAt, updatedAt, roundId);
    }

    // -- Test helpers --

    function setPrice(int256 price_) external {
        price = price_;
        roundId++;
    }

    function setUpdatedAt(uint256 updatedAt_) external {
        updatedAt = updatedAt_;
    }

    function setPriceAndTimestamp(int256 price_, uint256 updatedAt_) external {
        price = price_;
        updatedAt = updatedAt_;
        roundId++;
    }
}
