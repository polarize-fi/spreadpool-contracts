// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

/// @title ISpreadPoolOracle
/// @notice Interface for the SpreadPool oracle adapter.
/// @dev Returns ln(rho) in WAD, where rho = price1 / price2.
///      See white paper Section 4.1 for the role of rho in the protocol.
interface ISpreadPoolOracle {
    /// @notice Oracle feed is stale beyond the configured threshold.
    error OracleStale();

    /// @notice Price moved more than the allowed deviation from the last reading.
    error OracleDeviationTooLarge();

    /// @notice Chainlink returned a non-positive price.
    error OracleInvalidPrice();

    /// @notice Reads the latest price ratio and returns ln(rho) in WAD.
    /// @dev Updates internal state (lastRhoWad) for deviation tracking.
    ///      Reverts with OracleStale if no fresh data is available.
    ///      Reverts with OracleDeviationTooLarge if the price moved too far.
    /// @return lnRho The natural log of the price ratio, scaled to WAD (1e18).
    function getRho() external returns (int256 lnRho);
}
