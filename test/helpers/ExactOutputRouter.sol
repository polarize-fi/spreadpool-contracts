// SPDX-License-Identifier: LicenseRef-SEE-LICENSE
// Copyright (c) Christian Felde, 2026. See LICENSE for details.
pragma solidity 0.8.26;

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {IERC20Minimal} from "@uniswap/v4-core/src/interfaces/external/IERC20Minimal.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

/// @title ExactOutputRouter
/// @notice Test-only router for exact-output swaps against SpreadPool.
///         Pre-settles a maximum input, executes the swap, takes output,
///         and refunds unused input to the caller.
contract ExactOutputRouter is IUnlockCallback {
    IPoolManager public immutable MANAGER;

    struct CallbackData {
        address sender;
        PoolKey key;
        bool zeroForOne;
        uint256 amountOut;
        uint256 maxInput;
    }

    constructor(IPoolManager _manager) {
        MANAGER = _manager;
    }

    function swapExactOutput(PoolKey memory key, bool zeroForOne, uint256 amountOut, uint256 maxInput)
        external
        returns (BalanceDelta delta)
    {
        delta = abi.decode(
            MANAGER.unlock(
                abi.encode(
                    CallbackData({sender: msg.sender, key: key, zeroForOne: zeroForOne, amountOut: amountOut, maxInput: maxInput})
                )
            ),
            (BalanceDelta)
        );
    }

    function unlockCallback(bytes calldata rawData) external returns (bytes memory) {
        require(msg.sender == address(MANAGER));
        CallbackData memory data = abi.decode(rawData, (CallbackData));

        Currency inputCurrency = data.zeroForOne ? data.key.currency0 : data.key.currency1;
        Currency outputCurrency = data.zeroForOne ? data.key.currency1 : data.key.currency0;

        // 1. Pre-settle maximum input from caller.
        MANAGER.sync(inputCurrency);
        // forge-lint: disable-next-line(erc20-unchecked-transfer)
        IERC20Minimal(Currency.unwrap(inputCurrency)).transferFrom(data.sender, address(MANAGER), data.maxInput);
        MANAGER.settle();

        // 2. Execute swap with exact-output (amountSpecified > 0).
        BalanceDelta delta = MANAGER.swap(
            data.key,
            SwapParams({
                zeroForOne: data.zeroForOne,
                // forge-lint: disable-next-line(unsafe-typecast)
                amountSpecified: int256(data.amountOut),
                sqrtPriceLimitX96: data.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            new bytes(0)
        );

        // 3. Take output (positive delta = PM owes caller).
        int256 outputRaw = data.zeroForOne ? int256(delta.amount1()) : int256(delta.amount0());
        if (outputRaw > 0) {
            // forge-lint: disable-next-line(unsafe-typecast)
            MANAGER.take(outputCurrency, data.sender, uint256(outputRaw));
        }

        // 4. Refund excess input. The swap's input delta is negative (caller owes PM),
        //    but we pre-settled maxInput. Refund the difference.
        int256 inputRaw = data.zeroForOne ? int256(delta.amount0()) : int256(delta.amount1());
        if (inputRaw < 0) {
            // forge-lint: disable-next-line(unsafe-typecast)
            uint256 actualInput = uint256(-inputRaw);
            if (actualInput < data.maxInput) {
                MANAGER.take(inputCurrency, data.sender, data.maxInput - actualInput);
            }
        }

        return abi.encode(delta);
    }
}
