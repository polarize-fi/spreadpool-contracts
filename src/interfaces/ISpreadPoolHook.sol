// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";

/// @title ISpreadPoolHook
/// @notice Interface for the SpreadPool Uniswap v4 hook contract.
/// @dev See white paper Sections 7.1-7.2 for the swap interception logic.
interface ISpreadPoolHook {
    // ------------------------------------------------------------------
    // Events
    // ------------------------------------------------------------------

    /// @notice Emitted when the vault is bootstrapped.
    event VaultInitialized(uint256 V, int256 emaLnRho, uint256 sA, uint256 sB);

    /// @notice Emitted after each swap for off-chain monitoring.  [Section 7.2]
    event SwapExecuted(
        PoolId indexed poolId,
        address indexed sender,
        bool isMint,
        bool isSideA,
        uint256 collateralAmount,
        uint256 tokenAmount,
        uint256 V,
        uint256 sA,
        uint256 sB,
        uint256 fR,
        int256 emaLnRho
    );

    /// @notice Emitted when the vault is paused.
    event Paused();

    /// @notice Emitted when the vault is unpaused.
    event Unpaused();

    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    /// @notice Vault has not been initialised yet.
    error NotInitialized();

    /// @notice Vault is already initialised.
    error AlreadyInitialized();

    /// @notice The incoming swap targets a pool not registered with this hook.
    error InvalidPool();

    /// @notice Vault is paused; swaps are blocked.
    error VaultPaused();

    /// @notice Traditional LP positions are not allowed on SpreadPool pools.
    error NoLiquidityPositions();

    // ------------------------------------------------------------------
    // View functions
    // ------------------------------------------------------------------

    /// @notice Returns the full vault state snapshot.
    function getVaultState()
        external
        view
        returns (uint256 V, uint256 sA, uint256 sB, int256 emaLnRho, uint256 tLast, bool paused);

    /// @notice Returns the current NAV per Token A in WAD.
    function getNavA() external view returns (uint256);

    /// @notice Returns the current NAV per Token B in WAD.
    function getNavB() external view returns (uint256);
}
