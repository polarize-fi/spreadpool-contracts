// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {SafeTransferLib} from "solady/utils/SafeTransferLib.sol";

import {IV4Router} from "@uniswap/v4-periphery/src/interfaces/IV4Router.sol";
import {Actions} from "@uniswap/v4-periphery/src/libraries/Actions.sol";
import {ActionConstants} from "@uniswap/v4-periphery/src/libraries/ActionConstants.sol";
import {PathKey} from "@uniswap/v4-periphery/src/libraries/PathKey.sol";

/// @title TestStandardRouter
/// @notice Self-contained standard V4 action router for testing.
/// @dev Implements the same action dispatch as V4Router (SWAP_EXACT_IN_SINGLE,
///      SWAP_EXACT_IN, SWAP_EXACT_OUT_SINGLE, SETTLE_ALL, SETTLE, TAKE_ALL, TAKE)
///      without depending on v4-periphery's V4Router (which requires a newer v4-core).
///      Uses abi.decode for parameter deserialization, compatible with Planner encoding.
contract TestV4Router is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;

    IPoolManager public immutable POOL_MANAGER;

    /// @dev Transient storage slot for the locked caller address.
    bytes32 private constant LOCKER_SLOT = 0x0aedd6bde10e3aa2adec092b02a3e3e805795516cda41f27aa145b8f300af87a;

    error ContractLocked();
    error NotPoolManager();

    constructor(IPoolManager _poolManager) {
        POOL_MANAGER = _poolManager;
    }

    // ------------------------------------------------------------------
    // Entry point
    // ------------------------------------------------------------------

    /// @notice Execute a set of V4 actions encoded by Planner.
    function executeActions(bytes calldata data) external payable {
        address locker;
        assembly {
            locker := tload(LOCKER_SLOT)
        }
        if (locker != address(0)) revert ContractLocked();
        assembly {
            tstore(LOCKER_SLOT, caller())
        }

        POOL_MANAGER.unlock(data);

        assembly {
            tstore(LOCKER_SLOT, 0)
        }
    }

    // ------------------------------------------------------------------
    // Unlock callback
    // ------------------------------------------------------------------

    function unlockCallback(bytes calldata data) external override returns (bytes memory) {
        if (msg.sender != address(POOL_MANAGER)) revert NotPoolManager();

        (bytes memory actions, bytes[] memory params) = abi.decode(data, (bytes, bytes[]));
        require(actions.length == params.length, "length mismatch");

        for (uint256 i = 0; i < actions.length; i++) {
            _handleAction(uint8(actions[i]), params[i]);
        }
        return "";
    }

    // ------------------------------------------------------------------
    // Action dispatch
    // ------------------------------------------------------------------

    function _handleAction(uint256 action, bytes memory params) internal {
        if (action == Actions.SWAP_EXACT_IN_SINGLE) {
            _swapExactInputSingle(params);
        } else if (action == Actions.SWAP_EXACT_IN) {
            _swapExactInput(params);
        } else if (action == Actions.SWAP_EXACT_OUT_SINGLE) {
            _swapExactOutputSingle(params);
        } else if (action == Actions.SETTLE_ALL) {
            (Currency currency, uint256 maxAmount) = abi.decode(params, (Currency, uint256));
            uint256 amount = _getFullDebt(currency);
            require(amount <= maxAmount, "too much requested");
            _settle(currency, _msgSender(), amount);
        } else if (action == Actions.SETTLE) {
            (Currency currency, uint256 amount, bool payerIsUser) = abi.decode(params, (Currency, uint256, bool));
            address payer = payerIsUser ? _msgSender() : address(this);
            if (amount == ActionConstants.OPEN_DELTA) {
                amount = _getFullDebt(currency);
            }
            _settle(currency, payer, amount);
        } else if (action == Actions.TAKE_ALL) {
            (Currency currency, uint256 minAmount) = abi.decode(params, (Currency, uint256));
            uint256 amount = _getFullCredit(currency);
            require(amount >= minAmount, "too little received");
            POOL_MANAGER.take(currency, _msgSender(), amount);
        } else if (action == Actions.TAKE) {
            (Currency currency, address recipient, uint256 amount) = abi.decode(params, (Currency, address, uint256));
            if (recipient == ActionConstants.MSG_SENDER) recipient = _msgSender();
            if (amount == ActionConstants.OPEN_DELTA) amount = _getFullCredit(currency);
            POOL_MANAGER.take(currency, recipient, amount);
        } else {
            revert("unsupported action");
        }
    }

    // ------------------------------------------------------------------
    // Swap implementations
    // ------------------------------------------------------------------

    function _swapExactInputSingle(bytes memory params) internal {
        IV4Router.ExactInputSingleParams memory p = abi.decode(params, (IV4Router.ExactInputSingleParams));
        uint128 amountIn = p.amountIn;
        if (amountIn == ActionConstants.OPEN_DELTA) {
            amountIn = uint128(_getFullCredit(p.zeroForOne ? p.poolKey.currency0 : p.poolKey.currency1));
        }

        // forge-lint: disable-next-line(unsafe-typecast)
        int128 reciprocal = _swap(p.poolKey, p.zeroForOne, -int256(uint256(amountIn)), p.hookData);
        require(reciprocal >= 0, "negative swap output");
        // forge-lint: disable-next-line(unsafe-typecast)
        require(uint128(reciprocal) >= p.amountOutMinimum, "too little received");
    }

    function _swapExactInput(bytes memory params) internal {
        IV4Router.ExactInputParams memory p = abi.decode(params, (IV4Router.ExactInputParams));
        uint128 amountIn = p.amountIn;
        Currency currencyIn = p.currencyIn;
        if (amountIn == ActionConstants.OPEN_DELTA) {
            amountIn = uint128(_getFullCredit(currencyIn));
        }

        uint128 amountOut;
        for (uint256 i = 0; i < p.path.length; i++) {
            PathKey memory pathKey = p.path[i];
            (PoolKey memory poolKey, bool zeroForOne) = _getPoolAndSwapDirection(pathKey, currencyIn);

            // forge-lint: disable-next-line(unsafe-typecast)
            amountOut = uint128(_swap(poolKey, zeroForOne, -int256(uint256(amountIn)), pathKey.hookData));
            amountIn = amountOut;
            currencyIn = pathKey.intermediateCurrency;
        }
        require(amountOut >= p.amountOutMinimum, "too little received");
    }

    function _swapExactOutputSingle(bytes memory params) internal {
        IV4Router.ExactOutputSingleParams memory p = abi.decode(params, (IV4Router.ExactOutputSingleParams));
        uint128 amountOut = p.amountOut;
        if (amountOut == ActionConstants.OPEN_DELTA) {
            amountOut = uint128(_getFullDebt(p.zeroForOne ? p.poolKey.currency1 : p.poolKey.currency0));
        }

        // forge-lint: disable-next-line(unsafe-typecast)
        int128 reciprocal = _swap(p.poolKey, p.zeroForOne, int256(uint256(amountOut)), p.hookData);
        // forge-lint: disable-next-line(unsafe-typecast)
        uint128 amountIn = uint128(uint256(-int256(reciprocal)));
        require(amountIn <= p.amountInMaximum, "too much requested");
    }

    // ------------------------------------------------------------------
    // Internal: swap, settle, take
    // ------------------------------------------------------------------

    function _swap(PoolKey memory poolKey, bool zeroForOne, int256 amountSpecified, bytes memory)
        internal
        returns (int128 reciprocalAmount)
    {
        BalanceDelta delta = POOL_MANAGER.swap(
            poolKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            new bytes(0)
        );

        reciprocalAmount = (zeroForOne == amountSpecified < 0) ? delta.amount1() : delta.amount0();
    }

    function _settle(Currency currency, address payer, uint256 amount) internal {
        if (amount == 0) return;
        POOL_MANAGER.sync(currency);
        if (payer == address(this)) {
            SafeTransferLib.safeTransfer(Currency.unwrap(currency), address(POOL_MANAGER), amount);
        } else {
            SafeTransferLib.safeTransferFrom(Currency.unwrap(currency), payer, address(POOL_MANAGER), amount);
        }
        POOL_MANAGER.settle();
    }

    // ------------------------------------------------------------------
    // Internal: delta queries
    // ------------------------------------------------------------------

    function _getFullDebt(Currency currency) internal view returns (uint256) {
        int256 delta = POOL_MANAGER.currencyDelta(address(this), currency);
        require(delta <= 0, "delta not negative");
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint256(-delta);
    }

    function _getFullCredit(Currency currency) internal view returns (uint256) {
        int256 delta = POOL_MANAGER.currencyDelta(address(this), currency);
        require(delta >= 0, "delta not positive");
        // forge-lint: disable-next-line(unsafe-typecast)
        return uint256(delta);
    }

    function _msgSender() internal view returns (address sender) {
        assembly {
            sender := tload(LOCKER_SLOT)
        }
    }

    // ------------------------------------------------------------------
    // Internal: PathKey resolution
    // ------------------------------------------------------------------

    function _getPoolAndSwapDirection(PathKey memory pathKey, Currency currencyIn)
        internal
        pure
        returns (PoolKey memory poolKey, bool zeroForOne)
    {
        Currency currencyOut = pathKey.intermediateCurrency;
        (Currency currency0, Currency currency1) =
            currencyIn < currencyOut ? (currencyIn, currencyOut) : (currencyOut, currencyIn);

        zeroForOne = Currency.unwrap(currencyIn) == Currency.unwrap(currency0);
        poolKey = PoolKey({
            currency0: currency0,
            currency1: currency1,
            fee: pathKey.fee,
            tickSpacing: pathKey.tickSpacing,
            hooks: pathKey.hooks
        });
    }
}
