// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {ERC20} from "solady/tokens/ERC20.sol";

/// @title SpreadPoolToken
/// @notice ERC-20 token with mint/burn restricted to the SpreadPool hook.
/// @dev Two instances are deployed per vault: Token A and Token B.  [Section 7.4]
///      The hook holds exclusive mint and burn authority. Tokens are freely
///      transferable and composable with other DeFi protocols.
contract SpreadPoolToken is ERC20 {
    // ------------------------------------------------------------------
    // Errors
    // ------------------------------------------------------------------

    /// @notice Caller is not the authorised hook contract.
    error OnlyHook();

    // ------------------------------------------------------------------
    // Immutables
    // ------------------------------------------------------------------

    /// @notice The SpreadPool hook contract that controls minting and burning.
    address public immutable HOOK;

    /// @dev Stored name, returned by name().
    string private _name;

    /// @dev Stored symbol, returned by symbol().
    string private _symbol;

    // ------------------------------------------------------------------
    // Constructor
    // ------------------------------------------------------------------

    /// @param name_   Token name (e.g. "SpreadPool BTC>ETH A").
    /// @param symbol_ Token symbol (e.g. "spBTCETH-A").
    /// @param hook_   Address of the SpreadPool hook that may mint/burn.
    constructor(string memory name_, string memory symbol_, address hook_) {
        _name = name_;
        _symbol = symbol_;
        HOOK = hook_;
    }

    // ------------------------------------------------------------------
    // ERC-20 metadata overrides
    // ------------------------------------------------------------------

    /// @inheritdoc ERC20
    function name() public view override returns (string memory) {
        return _name;
    }

    /// @inheritdoc ERC20
    function symbol() public view override returns (string memory) {
        return _symbol;
    }

    // ------------------------------------------------------------------
    // Hook-only mint / burn  [Section 7.4]
    // ------------------------------------------------------------------

    /// @notice Mint tokens to `to`. Only callable by the hook.
    /// @param to     Recipient address.
    /// @param amount Amount to mint (18-decimal WAD scale).
    function mint(address to, uint256 amount) external {
        if (msg.sender != HOOK) revert OnlyHook();
        _mint(to, amount);
    }

    /// @notice Burn tokens from `from`. Only callable by the hook.
    /// @param from   Address to burn from.
    /// @param amount Amount to burn (18-decimal WAD scale).
    function burn(address from, uint256 amount) external {
        if (msg.sender != HOOK) revert OnlyHook();
        _burn(from, amount);
    }
}
